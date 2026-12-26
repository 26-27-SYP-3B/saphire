use axum::extract::{Request, State};
use axum::http::StatusCode;
use axum::response::Response;
use axum::routing::post;
use axum::Router;
use serde::Deserialize;
use std::sync::{Arc, LazyLock};
use tokio::sync::Semaphore;

use crate::{db, jsonbody, ratelimit, respond, respond::Failure, sanitize, state::AppState, user};

pub const MIN_USERNAME_LEN: usize = 3;
pub const MAX_USERNAME_LEN: usize = 32;
pub const MIN_PASSWORD_LEN: usize = 8;
/// 72 is the bcrypt limit. Longer input is truncated silently by the hash, so it is refused
/// here instead of stored as a shorter password than the one that was typed. The count is
/// bytes, because that is what bcrypt truncates at.
pub const MAX_PASSWORD_LEN: usize = 72;
pub const BCRYPT_COST: u32 = 12;

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RegistrationRequest {
    pub username: String,
    pub password: String,
}

/// Trims and lowercases a username so `Lukas` and `lukas` are the same account.
pub fn normalize_username(name: &str) -> String {
    name.trim().to_lowercase()
}

pub fn allowed_username(name: &str) -> bool {
    name.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, '_' | '.' | '-'))
}

/// How many bcrypt operations may run at the same time. Cost 12 is about 300 ms of CPU on
/// purpose, so an unbounded number of them — a burst of logins — would saturate every core and
/// slow down the whole server, not only the login. Two keep a small machine responsive while a
/// normal login still finishes without waiting.
pub const HASH_CONCURRENCY: usize = 2;

static HASH_PERMITS: LazyLock<Arc<Semaphore>> =
    LazyLock::new(|| Arc::new(Semaphore::new(HASH_CONCURRENCY)));

/// Hashes a password off the request thread. bcrypt on the runtime thread would block one worker
/// for those 300 ms, and a few parallel logins would stall every other request on the server.
///
/// The permit is moved into the blocking task, not held by the request: a client that disconnects
/// drops the handler future, and a permit released then would let another hash start while the
/// first one still runs — the cap would only hold for requests that stay connected.
pub async fn hash_password(password: String) -> Result<String, Failure> {
    let permit = HASH_PERMITS
        .clone()
        .acquire_owned()
        .await
        .map_err(|_| Failure::Db("hashing is not available".to_string()))?;
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        bcrypt::hash(&password, BCRYPT_COST)
    })
    .await
    .map_err(|_| Failure::Db("hashing failed".to_string()))?
    .map_err(|_| Failure::Db("hashing failed".to_string()))
}

/// The other half: comparing a password against a stored hash, also off the request thread and
/// under the same cap, so an unknown user and a wrong password cost the same.
pub async fn verify_password(password: String, hash: String) -> bool {
    let Ok(permit) = HASH_PERMITS.clone().acquire_owned().await else {
        return false;
    };
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        bcrypt::verify(&password, &hash).unwrap_or(false)
    })
    .await
    .unwrap_or(false)
}

/// Reports the first problem with the input, or nothing if it is acceptable. This is the
/// trust boundary: the client form only checks the fields roughly, here the values become
/// valid or the request is rejected.
pub fn validate(username: &str, password: &str) -> Option<String> {
    let length = username.chars().count();
    if !(MIN_USERNAME_LEN..=MAX_USERNAME_LEN).contains(&length) {
        return Some("username must be 3-32 characters".to_string());
    }
    if !allowed_username(username) {
        return Some("username may only contain letters, digits, underscore, dot and hyphen".to_string());
    }
    if password.len() < MIN_PASSWORD_LEN {
        return Some("password must be at least 8 bytes".to_string());
    }
    if password.len() > MAX_PASSWORD_LEN {
        return Some("password must be at most 72 bytes".to_string());
    }
    if password.chars().any(sanitize::is_control) {
        return Some("password must not contain control characters".to_string());
    }
    None
}

pub async fn handle(State(state): State<AppState>, req: Request) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many registrations from this address, try again later", retry);
    }

    let body = match jsonbody::read_object::<RegistrationRequest>(req.into_body(), "\"username\" and \"password\"").await {
        Ok(body) => body,
        Err(message) => return respond::error(StatusCode::BAD_REQUEST, &message),
    };

    let username = normalize_username(&body.username);
    if let Some(message) = validate(&username, &body.password) {
        return respond::error(StatusCode::BAD_REQUEST, &message);
    }

    // Hashed before the insert is attempted, so the time an answer takes does not reveal
    // whether the username exists. The plain password is never stored or returned.
    let hash = match hash_password(body.password).await {
        Ok(hash) => hash,
        Err(_) => return respond::error(StatusCode::INTERNAL_SERVER_ERROR, "could not hash password"),
    };

    let mut created = user::User {
        id: 0,
        username,
        password_hash: hash,
        role: user::ROLE_USER.to_string(),
    };

    // The insert takes the model by reference, so the row that was stored is what comes back
    // and what the answer shows.
    let saved = db::call(&state.db, move |conn| {
        user::insert(conn, &mut created)?;
        Ok(created)
    })
    .await;

    match saved {
        // The hash is skipped by the model, so it cannot reach the answer.
        Ok(created) => respond::json(StatusCode::CREATED, &created),
        Err(err) => respond::answer(&err, "could not save user"),
    }
}

pub fn routes(state: AppState) -> Router {
    Router::new().route("/api/register", post(handle)).with_state(state)
}
