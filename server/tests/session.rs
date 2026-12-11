mod common;

use axum::http::StatusCode;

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
