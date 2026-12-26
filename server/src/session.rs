use axum::extract::{Request, State};
use axum::routing::{get, post};
use axum::{http::StatusCode, response::Response, Router};
use serde::{Deserialize, Serialize};

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StreamTokenRequest {
    pub stream_token: String,
}
use sha2::{Digest, Sha256};
use tokio_rusqlite::rusqlite;

use crate::{clock, db, hex, jsonbody, ratelimit, respond, respond::Failure, state::AppState, user};

/// How long a login stays valid. Short enough that a stolen token does not live forever,
/// long enough for a normal school day.
pub const SESSION_TTL_SECONDS: i64 = 24 * 60 * 60;

/// A row of the "session" table. The token itself is never stored, only its SHA-256 hash: a
/// leaked database must not hand out usable sessions. Lookups go through the hash as the
/// primary key, so there is no string-comparison timing signal either.
#[derive(Debug, PartialEq, Serialize, Deserialize)]
pub struct Session {
    #[serde(skip)]
    pub token_hash: String,
    #[serde(skip)]
    pub user_id: i64,
    pub created_at: i64,
    pub expires_at: i64,
}

pub fn ensure_table(conn: &rusqlite::Connection) -> rusqlite::Result<()> {
    conn.execute(
        "CREATE TABLE IF NOT EXISTS session (
            token_hash TEXT PRIMARY KEY,
            user_id INTEGER NOT NULL REFERENCES user(id),
            created_at INTEGER NOT NULL,
            expires_at INTEGER NOT NULL
        )",
        (),
    )?;
    conn.execute(
        "CREATE INDEX IF NOT EXISTS session_expires_at ON session(expires_at)",
        (),
    )?;
    Ok(())
}

/// The token a browser player may use in a URL. It is a separate secret from the session
/// token, so a URL that leaks into a log or a referrer cannot read playlists, the queue or
/// the account. The stream endpoint is the only one that accepts it.
pub fn ensure_stream_table(conn: &rusqlite::Connection) -> rusqlite::Result<()> {
    conn.execute(
        "CREATE TABLE IF NOT EXISTS stream_session (
            token_hash TEXT PRIMARY KEY,
            user_id INTEGER NOT NULL REFERENCES user(id),
            session_hash TEXT NOT NULL DEFAULT '',
            expires_at INTEGER NOT NULL
        )",
        (),
    )?;
    ensure_stream_session_column(conn)?;
    // Rows created before the session link existed cannot be revoked by a logout, so they
    // are dropped instead of staying valid until their TTL runs out.
    conn.execute("DELETE FROM stream_session WHERE session_hash = ''", ())?;
    conn.execute(
        "CREATE INDEX IF NOT EXISTS stream_session_expires_at ON stream_session(expires_at)",
        (),
    )?;
    conn.execute(
        "CREATE INDEX IF NOT EXISTS stream_session_session_hash ON stream_session(session_hash)",
        (),
    )?;
    Ok(())
}

/// Adds the session link to a stream table created before logout revoked stream tokens.
fn ensure_stream_session_column(conn: &rusqlite::Connection) -> rusqlite::Result<()> {
    let mut statement = conn.prepare("PRAGMA table_info(stream_session)")?;
    let names = statement.query_map((), |row| row.get::<_, String>(1))?;
    let mut have = Vec::new();
    for name in names {
        have.push(name?);
    }
    if !have.iter().any(|name| name == "session_hash") {
        conn.execute(
            "ALTER TABLE stream_session ADD COLUMN session_hash TEXT NOT NULL DEFAULT ''",
            (),
        )?;
    }
    Ok(())
}

/// A row of `stream_session`: the hash of a stream token, the session login it belongs to and
/// when it stops working.
#[derive(Debug, PartialEq)]
pub struct StreamSession {
    pub token_hash: String,
    pub user_id: i64,
    pub session_hash: String,
    pub expires_at: i64,
}

pub fn insert_stream(conn: &rusqlite::Connection, row: &StreamSession) -> Result<(), Failure> {
    conn.execute(
        "INSERT INTO stream_session (token_hash, user_id, session_hash, expires_at) VALUES (?1, ?2, ?3, ?4)",
        (&row.token_hash, row.user_id, &row.session_hash, row.expires_at),
    )
    .map_err(db::failure)?;
    Ok(())
}

/// Accepts a stream token and drops it when it has expired. The token grants audio only; the
/// caller does not learn which user it belonged to.
pub fn find_stream(conn: &rusqlite::Connection, token: &str) -> Result<(), Failure> {
    let row = conn
        .query_row(
            "SELECT token_hash, session_hash, expires_at FROM stream_session WHERE token_hash = ?1",
            (hash_token(token),),
            |row| {
                Ok((
                    row.get::<_, String>(0)?,
                    row.get::<_, String>(1)?,
                    row.get::<_, i64>(2)?,
                ))
            },
        )
        .map_err(db::failure);

    let (token_hash, session_hash, expires_at) = match row {
        Ok(row) => row,
        Err(Failure::NoRows) => return Err(Failure::SessionNotFound),
        Err(Failure::Db(_)) => return Err(Failure::SessionDb),
        Err(err) => return Err(err),
    };

    if session_hash.is_empty() || clock::unix_now() >= expires_at {
        conn.execute("DELETE FROM stream_session WHERE token_hash = ?1", (&token_hash,))
            .map_err(db::failure)?;
        return Err(Failure::SessionNotFound);
    }

    Ok(())
}

/// The stream endpoint's caller: a Bearer session or a stream token from the query. Both are
/// answered with the same wording, so a client cannot tell which one was wrong.
// The error side is a whole Response, which clippy counts as large; boxing it would only add
// noise to a path that answers as it is.
#[allow(clippy::result_large_err)]
pub async fn stream_caller(state: &AppState, token: &str) -> Result<(), Response> {
    let token = token.to_string();
    db::call(&state.db, move |conn| find_stream(conn, &token))
        .await
        .map_err(|err| respond::answer(&err, "could not load session"))
}

/// Turns a raw token into its SHA-256 hex form, which is the primary key.
pub fn hash_token(token: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(token.as_bytes());
    hex::hex(&hasher.finalize())
}

/// 32 bytes from the operating system's random source, as 64 hex characters. Not from a
/// seeded generator: tokens must not be predictable.
pub fn new_token() -> Result<String, Failure> {
    let mut buffer = [0u8; 32];
    getrandom::fill(&mut buffer).map_err(|error| Failure::Db(error.to_string()))?;
    Ok(hex::hex(&buffer))
}

pub fn insert(conn: &rusqlite::Connection, row: &Session) -> Result<(), Failure> {
    conn.execute(
        "INSERT INTO session (token_hash, user_id, created_at, expires_at) VALUES (?1, ?2, ?3, ?4)",
        (&row.token_hash, row.user_id, row.created_at, row.expires_at),
    )
    .map_err(db::failure)?;
    Ok(())
}

/// Looks a raw token up by its hash and drops the row when it is expired, so an expired
/// session never answers. The session and its user are read in one query, under the one
/// connection, so an authenticated request does not take the database lock twice.
pub fn find_user(conn: &rusqlite::Connection, token: &str) -> Result<user::User, Failure> {
    let token_hash = hash_token(token);
    let row = conn
        .query_row(
            "SELECT u.id, u.username, u.password_hash, u.role, s.expires_at
             FROM session s JOIN user u ON u.id = s.user_id
             WHERE s.token_hash = ?1",
            (&token_hash,),
            |row| {
                Ok((
                    user::User {
                        id: row.get(0)?,
                        username: row.get(1)?,
                        password_hash: row.get(2)?,
                        role: row.get(3)?,
                    },
                    row.get::<_, i64>(4)?,
                ))
            },
        )
        .map_err(|error| match db::failure(error) {
            Failure::NoRows => Failure::SessionNotFound,
            Failure::Db(_) => Failure::SessionDb,
            other => other,
        })?;

    let (found, expires_at) = row;
    if clock::unix_now() >= expires_at {
        conn.execute("DELETE FROM session WHERE token_hash = ?1", (&token_hash,))
            .map_err(|error| match db::failure(error) {
                Failure::Db(_) => Failure::SessionDb,
                other => other,
            })?;
        return Err(Failure::SessionNotFound);
    }

    Ok(found)
}

/// The raw token of `Authorization: Bearer <token>`, copied out as its own String.
///
/// Reading a header is deliberately a plain (non-async) call that hands back an owned value: a
/// request body may be moved between threads but not shared between them, so a borrow of the
/// request held across an `.await` would make the handler future non-`Send` and axum would
/// refuse the handler. This is the same rule the `Arc<Mutex<_>>` in `db` solves for the
/// connection.
pub fn bearer(req: &Request) -> Option<String> {
    let auth = req.headers().get("authorization")?.to_str().ok()?;
    // The scheme is case-insensitive in HTTP, and a client that writes `bearer` means the same
    // thing. Only the token itself is exact.
    let (scheme, token) = auth.split_once(' ')?;
    if !scheme.eq_ignore_ascii_case("Bearer") {
        return None;
    }
    let token = token.trim();
    if token.is_empty() {
        return None;
    }
    Some(token.to_string())
}

/// Resolves a session token to the user the session belongs to. Every protected endpoint answers
/// with these same messages, so a client learns the same thing here as from the library or a
/// playlist.
pub async fn authenticate(database: &db::Db, token: &str) -> Result<user::User, Failure> {
    let token = token.to_string();
    db::call(database, move |conn| find_user(conn, &token)).await
}

/// The authenticated caller, or the answer this request gets when it is not one. Every
/// protected endpoint resolves the caller through here, so a missing header or an expired
/// session reads the same from the library, a playlist and the queue as from this endpoint.
///
/// The token comes in as its own value, never as a borrow of the request: a request body can be
/// moved between threads but not shared between them, so an async function that holds `&Request`
/// across an `.await` is not a `Send` future and axum refuses such a handler. Reading the header
/// is therefore a plain call, and only the copied token is carried into the async part.
// The error side is a whole Response, which clippy counts as large; boxing it would only add
// noise to a path that answers as it is.
#[allow(clippy::result_large_err)]
pub async fn caller(state: &AppState, token: Option<String>) -> Result<user::User, Response> {
    let token = match token {
        Some(token) => token,
        None => return Err(respond::answer(&Failure::MissingAuthHeader, "could not load session")),
    };

    authenticate(&state.db, &token)
        .await
        .map_err(|err| respond::answer(&err, "could not load session"))
}

pub async fn handle(State(state): State<AppState>, req: Request) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many requests from this address, try again later", retry);
    }

    match caller(&state, bearer(&req)).await {
        Ok(found) => respond::json(StatusCode::OK, &found),
        Err(response) => response,
    }
}

/// Issues a replacement stream token only when the presented one is stale. A valid token is
/// returned unchanged so another open tab keeps playing; logout still deletes the replacement.
pub async fn handle_stream_token(State(state): State<AppState>, req: Request)  -> Response  {
    let  (ok, retry)  = ratelimit::allow(&state.limiter,  &ratelimit::client_ip(&req));
    if  !ok  {
        return respond::rate_limited("too many requests from this address, try again later", retry);
     }

    let token  = match bearer(&req)  {
        Some(token)  => token,
        None  => return respond::answer(&Failure::MissingAuthHeader,  "could not load session"),
     };
    let body  = match jsonbody::read_object::<StreamTokenRequest>(req.into_body(),  "\"stream_token\"").await  {
        Ok(body)  => body,
        Err(message)  => return respond::error(StatusCode::BAD_REQUEST,  &message),
     };
    let session_hash  = hash_token(&token);
    let current_hash  = hash_token(&body.stream_token);
    let stream_token  = match new_token()  {
        Ok(token)  => token,
        Err(error)  => return respond::answer(&error,  "could not create session"),
     };
    let stream_hash  = hash_token(&stream_token);
    let now  = clock::unix_now();
    let saved  = db::call(&state.db, move  |conn|  {
        let tx  = conn.transaction().map_err(db::failure)?;
        let  (user_id, expires_at):  (i64, i64)  = tx
            .query_row(
                "SELECT user_id, expires_at FROM session WHERE token_hash  =  ?1",
                (&session_hash,),
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .map_err(|error| match db::failure(error)  {
                Failure::NoRows  => Failure::SessionNotFound,
                Failure::Db(_)  => Failure::SessionDb,
                other  => other,
            })?;
        if clock::unix_now()  >= expires_at  {
            tx.execute("DELETE FROM session WHERE token_hash  =  ?1",  (&session_hash,))
                .map_err(db::failure)?;
            tx.execute("DELETE FROM stream_session WHERE session_hash  =  ?1",  (&session_hash,))
                .map_err(db::failure)?;
            // The cleanup belongs to the expired row, so commit it before returning the 401.
            // Dropping the transaction here would roll both deletes back.
            tx.commit().map_err(db::failure)?;
            return Err(Failure::SessionNotFound);
         }
        let current_valid: bool = match tx
            .query_row(
                "SELECT 1 FROM stream_session WHERE token_hash  =  ?1 AND session_hash  =  ?2 AND expires_at  >  ?3",
                (&current_hash,  &session_hash, now),
                |_| Ok(true),
            )
            .map_err(db::failure)
        {
            Ok(valid) => valid,
            Err(Failure::NoRows) => false,
            Err(err) => return Err(err),
        };
        if current_valid  {
            tx.commit().map_err(db::failure)?;
            return Ok((expires_at, body.stream_token.clone()));
         }
        // Never delete a token that belongs to another login. Only this session's stale row
        // may be removed; other devices keep their own stream sessions.
        tx.execute(
            "DELETE FROM stream_session WHERE token_hash  =  ?1 AND session_hash  =  ?2",
            (&current_hash, &session_hash),
        )
        .map_err(db::failure)?;
        tx.execute("DELETE FROM stream_session WHERE expires_at  <=  ?1",  (now,))
            .map_err(db::failure)?;
        insert_stream(&tx,  &StreamSession  {
            token_hash: stream_hash,
            user_id,
            session_hash: session_hash.clone(),
            expires_at,
        })?;
        tx.commit().map_err(db::failure)?;
        Ok((expires_at, stream_token.clone()))
    })
    .await;

    match saved  {
        Ok((expires_at, token))  => respond::json(StatusCode::OK,  &serde_json::json!({
            "stream_token": token,
            "expires_at": expires_at,
        })),
        Err(error)  => respond::answer(&error,  "could not create session"),
     }
}

/// Ends the session the presented token belongs to. Without this a token that leaked out of a
/// client would stay usable for its whole 24 h, because nothing on the server could take it
/// back: the client dropping it is not a revocation.
///
/// The stream token is a separate secret with the same lifetime and the same login: its row
/// names the session token hash, so logout deletes both and an audio URL that already leaked
/// stops working too.
pub async fn handle_logout(State(state): State<AppState>, req: Request) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many requests from this address, try again later", retry);
    }

    // The caller is resolved first, so a missing or unknown token answers the same 401 a
    // protected endpoint gives instead of pretending the session ended.
    let token = match bearer(&req) {
        Some(token) => token,
        None => return respond::answer(&Failure::MissingAuthHeader, "could not load session"),
    };
    if let Err(response) = caller(&state, Some(token.clone())).await {
        return response;
    }

    let hash = hash_token(&token);
    let ended = db::call(&state.db, move |conn| {
        let tx = conn.transaction().map_err(db::failure)?;
        // The session and the stream token minted by the same login go together, so a URL
        // that already leaked cannot keep playing after logout.
        tx.execute("DELETE FROM stream_session WHERE session_hash = ?1", (&hash,))
            .map_err(db::failure)?;
        tx.execute("DELETE FROM session WHERE token_hash = ?1", (&hash,))
            .map_err(db::failure)?;
        tx.commit().map_err(db::failure)?;
        Ok(())
    })
    .await;

    match ended {
        Ok(()) => respond::no_content(),
        Err(err) => respond::answer(&err, "could not end session"),
    }
}

pub fn routes(state: AppState) -> Router {
    Router::new()
        .route("/api/session", get(handle))
        .route("/api/session/stream-token", post(handle_stream_token))
        .route("/api/logout", post(handle_logout))
        .with_state(state)
}
