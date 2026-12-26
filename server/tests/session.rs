mod common;

use axum::http::StatusCode;
use saphire_server::{db, session};

// A logout has to take the token back on the server. Dropping it on the client only is not a
// revocation: a token that leaked out of a client would stay usable for its whole lifetime.
#[tokio::test]
async fn a_logout_ends_the_session_it_was_called_with() {
    let test = common::setup().await;

    let token = common::token(&test, "lukas", "secure-pass-123").await;

    // The session works before the logout.
    let reply = common::get(&test, "/api/session", &token).await;
    assert_eq!(reply.status, StatusCode::OK, "session before logout -> {} ({})", reply.status, reply.body);

    let reply = common::post(&test, "/api/logout", "", &token).await;
    assert_eq!(reply.status, StatusCode::NO_CONTENT, "logout -> {} ({})", reply.status, reply.body);
    assert!(reply.body.is_empty(), "204 must have no body: {:?}", reply.body);
    assert_eq!(common::header(&reply, "x-content-type-options"), "nosniff", "204 without nosniff: {:?}", reply.headers);

    // The same token is refused afterwards, with the wording an expired session gets.
    let reply = common::get(&test, "/api/session", &token).await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "session after logout -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::json(&reply.body)["error"], "session is not valid or expired",
        "logout did not end the session: {}",
        reply.body
    );

    // A second logout with the same token is a missing session, not a second success.
    let reply = common::post(&test, "/api/logout", "", &token).await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "second logout -> {} ({})", reply.status, reply.body);
}

// A logout without a token names the header, like every protected endpoint.
#[tokio::test]
async fn a_logout_without_a_token_is_refused() {
    let test = common::setup().await;

    let reply = common::post(&test, "/api/logout", "", "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "logout without a token -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::json(&reply.body)["error"], "authorization header with a Bearer token is missing",
        "logout answered {:?}",
        reply.body
    );

    // A token that never existed answers like an expired one: nothing to tell apart.
    let reply = common::post(&test, "/api/logout", "", &"a".repeat(64)).await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "logout with a made-up token -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::json(&reply.body)["error"], "session is not valid or expired",
        "a made-up token answered {:?}",
        reply.body
    );
}

// A logout revokes both secrets minted by that login: the session token and the stream token
// that sits in a browser audio URL. Another login's stream token keeps working.
#[tokio::test]
async fn a_logout_also_ends_the_stream_token_of_that_login() {
    let test = common::setup().await;
    let reply = common::post(&test, "/api/register", r#"{"username": "lukas", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::CREATED, "register -> {} ({})", reply.status, reply.body);
    let reply = common::post(&test, "/api/login", r#"{"username": "lukas", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::OK, "first login -> {} ({})", reply.status, reply.body);
    let first = common::json(&reply.body);
    let session_token = first["token"].as_str().expect("a session token").to_string();
    let stream_token = first["stream_token"].as_str().expect("a stream token").to_string();

    let reply = common::post(&test, "/api/login", r#"{"username": "lukas", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::OK, "second login -> {} ({})", reply.status, reply.body);
    let second = common::json(&reply.body);
    let other_session = second["token"].as_str().expect("a session token").to_string();
    let other_stream = second["stream_token"].as_str().expect("a stream token").to_string();

    let reply = common::upload(&test, &session_token, "file", "song.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload -> {} ({})", reply.status, reply.body);
    let id = common::json(&reply.body)["id"].as_i64().expect("a song id");

    let reply = common::get(&test, &format!("/api/music/{id}?token={stream_token}"), "").await;
    assert_eq!(reply.status, StatusCode::OK, "stream before logout -> {}", reply.status);

    let reply = common::post(&test, "/api/logout", "", &session_token).await;
    assert_eq!(reply.status, StatusCode::NO_CONTENT, "logout -> {} ({})", reply.status, reply.body);

    let reply = common::get(&test, &format!("/api/music/{id}?token={stream_token}"), "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "stream after logout -> {}", reply.status);

    let reply = common::get(&test, &format!("/api/music/{id}?token={other_stream}"), "").await;
    assert_eq!(reply.status, StatusCode::OK, "another login's stream token was ended -> {}", reply.status);
    let reply = common::get(&test, "/api/session", &other_session).await;
    assert_eq!(reply.status, StatusCode::OK, "another login's session was ended -> {}", reply.status);
}

// A valid session can replace a stream token revoked by a server update. The replacement is
// tied to the same login, so logout still revokes it and another login is untouched.
#[tokio::test]
async fn a_session_can_refresh_its_stream_token()  {
    let test  = common::setup().await;
    let reply  = common::post(&test,  "/api/register", r#"{"username": "lukas", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::CREATED, "register  ->  {}  ({})", reply.status, reply.body);
    let reply  = common::post(&test,  "/api/login", r#"{"username": "lukas", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::OK, "login  ->  {}  ({})", reply.status, reply.body);
    let login  = common::json(&reply.body);
    let session_token  = login["token"].as_str().expect("a session token").to_string();
    let old_stream  = login["stream_token"].as_str().expect("a stream token").to_string();
    let expires_at  = login["expires_at"].as_i64().expect("an expiry");

    // A current token is idempotent: refreshing it must not rotate or duplicate it.
    let reply = common::post(
        &test,
        "/api/session/stream-token",
        &format!(r#"{{"stream_token":"{old_stream}"}}"#),
        &session_token,
    )
    .await;
    assert_eq!(reply.status, StatusCode::OK, "valid refresh -> {} ({})", reply.status, reply.body);
    assert_eq!(common::json(&reply.body)["stream_token"].as_str(), Some(old_stream.as_str()));
    assert_eq!(common::count(&test, "stream_session").await, 1);

    let reply  = common::upload(&test,  &session_token,  "file",  "song.wav",  &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload  ->  {}  ({})", reply.status, reply.body);
    let id  = common::json(&reply.body)["id"].as_i64().expect("a song id");

    // Simulate the old migration deleting the stream row while leaving the session valid.
    common::run(&test, move |conn| {
        conn.execute("DELETE FROM stream_session", ()).map_err(db::failure)?;
        Ok(())
    })
    .await;
    let reply  = common::post(&test,  "/api/session/stream-token",  &format!(r#"{{"stream_token":"{old_stream}"}}"#),  &session_token).await;
    assert_eq!(reply.status, StatusCode::OK, "refresh  ->  {}  ({})", reply.status, reply.body);
    let refreshed  = common::json(&reply.body);
    let new_stream  = refreshed["stream_token"].as_str().expect("a new stream token").to_string();
    assert_ne!(new_stream, old_stream, "refresh returned the old token");
    assert_eq!(refreshed["expires_at"].as_i64(), Some(expires_at), "refresh extended the session");

    let reply  = common::get(&test,  &format!("/api/music/{id}?token={old_stream}"),  "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "the old token survived rotation");
    let reply  = common::get(&test,  &format!("/api/music/{id}?token={new_stream}"),  "").await;
    assert_eq!(reply.status, StatusCode::OK, "the replacement token cannot play:  {}", reply.body);

    let reply  = common::post(&test,  "/api/logout",  "",  &session_token).await;
    assert_eq!(reply.status, StatusCode::NO_CONTENT, "logout  ->  {}  ({})", reply.status, reply.body);
    let reply  = common::get(&test,  &format!("/api/music/{id}?token={new_stream}"),  "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "logout left the replacement token valid");
    let reply  = common::post(&test,  "/api/session/stream-token",  "",  "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "refresh without a session was accepted");
}

// The logout removes the row, not the user or anything else the account owns.
#[tokio::test]
async fn a_logout_leaves_the_account_and_its_data_alone() {
    let test = common::setup().await;

    let token = common::token(&test, "lukas", "secure-pass-123").await;

    // A playlist made before the logout must still be there after logging in again.
    let reply = common::post(&test, "/api/playlists", r#"{"name": "Fokus"}"#, &token).await;
    assert_eq!(reply.status, StatusCode::CREATED, "create playlist -> {} ({})", reply.status, reply.body);

    common::post(&test, "/api/logout", "", &token).await;

    // Logging in again works and the data is the same account's. A new token, not the same one:
    // a login mints a session, it does not restore the old one.
    let reply = common::post(&test, "/api/login", r#"{"username": "lukas", "password": "secure-pass-123"}"#, "").await;
    assert_eq!(reply.status, StatusCode::OK, "login after logout -> {} ({})", reply.status, reply.body);
    let again = common::json(&reply.body)["token"].as_str().expect("a token").to_string();
    assert_ne!(again, token, "a login after a logout handed the old token back");
    let reply = common::get(&test, "/api/playlists", &again).await;
    assert_eq!(reply.status, StatusCode::OK, "playlists after a new login -> {} ({})", reply.status, reply.body);
    assert!(reply.body.contains("Fokus"), "the playlist did not survive the logout: {}", reply.body);

    // The old token stayed dead.
    let reply = common::get(&test, "/api/playlists", &token).await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "old token after a new login -> {} ({})", reply.status, reply.body);
}

#[tokio::test]
async fn expired_refresh_commits_its_cleanup() {
    let test = common::setup().await;
    let reply = common::post(
        &test,
        "/api/register",
        r#"{"username":"lukas","password":"valid-password"}"#,
        "",
    )
    .await;
    assert_eq!(reply.status, StatusCode::CREATED);
    let reply = common::post(
        &test,
        "/api/login",
        r#"{"username":"lukas","password":"valid-password"}"#,
        "",
    )
    .await;
    assert_eq!(reply.status, StatusCode::OK);
    let login = common::json(&reply.body);
    let token = login["token"].as_str().expect("session token").to_string();
    let stream = login["stream_token"].as_str().expect("stream token").to_string();
    let session_hash = session::hash_token(&token);

    common::run(&test, move |conn| {
        conn.execute("UPDATE session SET expires_at = 0 WHERE token_hash = ?1", (&session_hash,))
            .map_err(db::failure)?;
        conn.execute("UPDATE stream_session SET expires_at = 0 WHERE session_hash = ?1", (&session_hash,))
            .map_err(db::failure)?;
        Ok(())
    })
    .await;

    let reply = common::post(
        &test,
        "/api/session/stream-token",
        &format!(r#"{{"stream_token":"{stream}"}}"#),
        &token,
    )
    .await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "expired refresh -> {} ({})", reply.status, reply.body);
    let remaining = common::run(&test, move |conn| {
        let session_hash = session::hash_token(&token);
        let sessions: i64 = conn
            .query_row("SELECT COUNT(*) FROM session WHERE token_hash = ?1", (&session_hash,), |row| row.get(0))
            .map_err(db::failure)?;
        let streams: i64 = conn
            .query_row("SELECT COUNT(*) FROM stream_session WHERE session_hash = ?1", (&session_hash,), |row| row.get(0))
            .map_err(db::failure)?;
        Ok(sessions + streams)
    })
    .await;
    assert_eq!(remaining, 0, "expired rows were rolled back");
}
