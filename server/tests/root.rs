mod common;

use axum::http::StatusCode;

// The root is the app itself, so a browser tab opened at "/" reaches the frontend without a
// redirect. An API path answered with a method no endpoint serves keeps the method answer the
// API documents.
#[tokio::test]
async fn the_root_serves_the_app_without_taking_over_an_api_path() {
    let test = common::setup().await;

    let reply = common::get(&test, "/", "").await;
    assert_eq!(reply.status, StatusCode::OK, "GET / -> {} ({})", reply.status, reply.body);
    assert!(
        common::header(&reply, "content-type").contains("text/html"),
        "GET / served as {:?}, wanted text/html",
        common::header(&reply, "content-type")
    );
    assert!(reply.body.contains("<title>"), "GET / did not serve the page: {}", reply.body);

    let reply = common::get(&test, "/api/register", "").await;
    assert_eq!(reply.status, StatusCode::METHOD_NOT_ALLOWED, "GET /api/register -> {} ({})", reply.status, reply.body);
    assert!(common::header(&reply, "allow").contains("POST"), "405 must say which method the path serves: {:?}", reply.headers);

    // The page itself still answers.
    let reply = common::get(&test, "/static/", "").await;
    assert_eq!(reply.status, StatusCode::OK, "GET /static/ -> {} ({})", reply.status, reply.body);
}

// A path no endpoint owns is not an endpoint, so it cannot fail one: it gets the plain text 404
// the page folder gives for a missing file. These two answers are built by the router without a
// handler, so the header the API documents for every answer has to come from the layer rather
// than from a handler.
#[tokio::test]
async fn an_answer_without_a_handler_keeps_the_documented_shape() {
    let test = common::setup().await;

    let reply = common::get(&test, "/api/nothing", "").await;
    assert_eq!(reply.status, StatusCode::NOT_FOUND, "GET /api/nothing -> {} ({})", reply.status, reply.body);
    assert!(
        common::header(&reply, "content-type").contains("text/plain"),
        "a path that is not an endpoint answers as text, not as the JSON error shape: {:?}",
        reply.headers
    );
    assert_eq!(reply.body, "404 page not found", "unexpected body for an unknown path: {}", reply.body);

    for path in ["/api/nothing", "/api/register"] {
        let reply = common::get(&test, path, "").await;
        assert_eq!(
            common::header(&reply, "x-content-type-options"),
            "nosniff",
            "{path} answered without the header the API documents for every answer: {:?}",
            reply.headers
        );
    }
}

// A JSON answer belongs to the caller it was made for. A shared cache that kept it could hand
// one person's playlists or queue to the next, so no API answer may be stored.
#[tokio::test]
async fn an_api_answer_is_not_cacheable() {
    let test = common::setup().await;

    let reply = common::post(
        &test,
        "/api/register",
        r#"{"username": "cacheuser", "password": "geheim123"}"#,
        "",
    )
    .await;
    assert_eq!(reply.status, StatusCode::CREATED, "register -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::header(&reply, "cache-control"),
        "no-store",
        "a JSON answer without no-store: {:?}",
        reply.headers
    );

    let reply = common::get(&test, "/api/session", "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "session without a token -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::header(&reply, "cache-control"),
        "no-store",
        "an error answer without no-store: {:?}",
        reply.headers
    );
}
