use axum::extract::{Request, State};
use axum::http::StatusCode;
use axum::response::Response;
use axum::routing::get;
use axum::Router;
use serde::{Deserialize, Serialize};
use tokio_rusqlite::rusqlite;

use crate::{clock, db, jsonbody, pathvalue, ratelimit, respond, respond::Failure, session, state::AppState};

/// A format without a readable duration still gets a bounded resume value. This is far longer
/// than a song, while preventing an invalid client from storing an arbitrary i64 position.
pub const MAX_POSITION_MS: i64 = 24 * 60 * 60 * 1000;

#[derive(Debug, PartialEq, Serialize, Deserialize)]
pub struct Progress {
    pub track_id: i64,
    pub position_ms: i64,
    pub updated_at: i64,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProgressRequest {
    pub position_ms: i64,
}

pub fn ensure_table(conn: &rusqlite::Connection) -> rusqlite::Result<()> {
    conn.execute(
        "CREATE TABLE IF NOT EXISTS playback_progress  (
            user_id INTEGER NOT NULL REFERENCES user(id),
            track_id INTEGER NOT NULL REFERENCES track(id),
            position_ms INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (user_id, track_id)
        )",
        (),
    )?;
    conn.execute(
        "CREATE INDEX IF NOT EXISTS playback_progress_track ON playback_progress(track_id)",
        (),
    )?;
    Ok(())
}

fn require_track(conn: &rusqlite::Connection, track_id: i64) -> Result<i64, Failure> {
    conn.query_row("SELECT duration_ms FROM track WHERE id = ?1", (track_id,), |row| row.get(0))
        .map_err(|error| match db::failure(error) {
            Failure::NoRows => Failure::SongNotInLibrary,
            other => other,
        })
}

/// Returns the saved position, or zero when this user has not saved one yet. The track must
/// still exist, so a deleted song cannot produce a phantom resume entry.
pub fn get_progress(conn: &rusqlite::Connection, user_id: i64, track_id: i64) -> Result<Progress, Failure> {
    require_track(conn, track_id)?;
    let saved = conn
        .query_row(
            "SELECT position_ms, updated_at FROM playback_progress WHERE user_id = ?1 AND track_id = ?2",
            (user_id, track_id),
            |row| Ok((row.get::<_, i64>(0)?, row.get::<_, i64>(1)?)),
        )
        .map_err(db::failure);
    match saved {
        Ok((position_ms, updated_at)) => Ok(Progress { track_id, position_ms, updated_at }),
        Err(Failure::NoRows) => Ok(Progress { track_id, position_ms: 0, updated_at: 0 }),
        Err(err) => Err(err),
    }
}

pub fn save(
    conn: &rusqlite::Connection,
    user_id: i64,
    track_id: i64,
    position_ms: i64,
) -> Result<Progress, Failure> {
    let duration = require_track(conn, track_id)?;
    if !(0..=MAX_POSITION_MS).contains(&position_ms) || (duration > 0 && position_ms > duration) {
        return Err(Failure::InvalidPosition);
    }
    let updated_at = clock::unix_now();
    conn.execute(
        "INSERT INTO playback_progress(user_id, track_id, position_ms, updated_at)
         VALUES (?1, ?2, ?3, ?4)
         ON CONFLICT(user_id, track_id) DO UPDATE SET
             position_ms = excluded.position_ms,
             updated_at = excluded.updated_at",
        (user_id, track_id, position_ms, updated_at),
    )
    .map_err(db::failure)?;
    Ok(Progress { track_id, position_ms, updated_at })
}

pub fn delete_for_track(conn: &rusqlite::Connection, track_id: i64) -> Result<(), Failure> {
    conn.execute("DELETE FROM playback_progress WHERE track_id = ?1", (track_id,))
        .map_err(db::failure)?;
    Ok(())
}

pub async fn handle_get(
    State(state): State<AppState>,
    track: pathvalue::PathText,
    req: Request,
) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many requests from this address, try again later", retry);
    }
    let caller = match session::caller(&state, session::bearer(&req)).await {
        Ok(caller) => caller,
        Err(response) => return response,
    };
    let track_id = match pathvalue::parse_positive(&track.0, "song id") {
        Ok(id) => id,
        Err(message) => return respond::error(StatusCode::BAD_REQUEST, &message),
    };

    match db::call(&state.db, move |conn| get_progress(conn, caller.id, track_id)).await {
        Ok(progress) => respond::json(StatusCode::OK, &progress),
        Err(err) => respond::answer(&err, "could not load playback progress"),
    }
}

pub async fn handle_put(
    State(state): State<AppState>,
    track: pathvalue::PathText,
    req: Request,
) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many requests from this address, try again later", retry);
    }
    let caller = match session::caller(&state, session::bearer(&req)).await {
        Ok(caller) => caller,
        Err(response) => return response,
    };
    let track_id = match pathvalue::parse_positive(&track.0, "song id") {
        Ok(id) => id,
        Err(message) => return respond::error(StatusCode::BAD_REQUEST, &message),
    };
    let body = match jsonbody::read_object::<ProgressRequest>(req.into_body(), "\"position_ms\"").await {
        Ok(body) => body,
        Err(message) => return respond::error(StatusCode::BAD_REQUEST, &message),
    };

    let saved = db::call(&state.db, move |conn| save(conn, caller.id, track_id, body.position_ms)).await;
    match saved {
        Ok(progress) => respond::json(StatusCode::OK, &progress),
        Err(err) => respond::answer(&err, "could not save playback progress"),
    }
}

pub fn routes(state: AppState) -> Router {
    Router::new()
        .route("/api/playback/progress/{track_id}", get(handle_get).put(handle_put))
        .with_state(state)
}
