mod common;

use axum::http::StatusCode;

// The CORS layer is part of the app, so the preflight and the real request are tested through
// the same combination the server runs with.
#[tokio::test]
async fn a_preflight_answers_the_permission_and_names_the_origin_it_reflected() {
    let test = common::setup().await;

    let reply = common::call(
        &test,
        "OPTIONS",
        "/api/register",
        b"",
        &[
            ("origin", "http://localhost:53736"),
            ("access-control-request-method", "POST"),
        ],
    )
    .await;

    assert_eq!(reply.status, StatusCode::NO_CONTENT, "preflight -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::header(&reply, "access-control-allow-origin"),
        "http://localhost:53736",
        "origin not reflected: {:?}",
        reply.headers
    );
    assert!(
        common::header(&reply, "access-control-allow-methods").contains("POST"),
        "preflight must allow POST: {:?}",
        reply.headers
    );
    // DELETE is not a simple method, so a browser asks first. A preflight that does not allow
    // it blocks every delete the client makes, even though the API serves those routes.
    assert!(
        common::header(&reply, "access-control-allow-methods").contains("DELETE"),
        "preflight must allow the methods the API serves: {:?}",
        reply.headers
    );
    assert!(
        common::header(&reply, "access-control-allow-headers").contains("Content-Type"),
        "preflight must allow the JSON content type: {:?}",
        reply.headers
    );
    assert_eq!(
        common::header(&reply, "vary"),
        "Origin",
        "reflected origins need Vary: Origin so caches do not mix them: {:?}",
        reply.headers
    );
    assert_eq!(
        common::header(&reply, "x-content-type-options"),
        "nosniff",
        "the preflight is answered by this layer, so the header the API documents for every answer belongs on it: {:?}",
        reply.headers
    );
}

// The real request needs its own header too; the preflight alone does not let the browser read
// the answer.
#[tokio::test]
async fn the_real_request_answers_the_origin_it_was_sent_with() {
    let test = common::setup().await;

    let reply = common::call(
        &test,
        "POST",
        "/api/register",
        r#"{"username": "testuser", "password": "geheim123"}"#.as_bytes(),
        &[("origin", "http://localhost:53736")],
    )
    .await;
    assert_eq!(reply.status, StatusCode::CREATED, "register through the CORS layer -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::header(&reply, "access-control-allow-origin"),
        "http://localhost:53736",
        "a real request without the origin header would be blocked in the browser: {:?}",
        reply.headers
    );

    // A non-browser client sends no Origin: then no CORS headers belong on the answer, and the
    // endpoint must still work.
    let reply = common::post(
        &test,
        "/api/register",
        r#"{"username": "otheruser", "password": "geheim123"}"#,
        "",
    )
    .await;
    assert_eq!(reply.status, StatusCode::CREATED, "register without an origin -> {} ({})", reply.status, reply.body);
    assert_eq!(common::header(&reply, "access-control-allow-origin"), "", "no origin was sent, so none should be answered: {:?}", reply.headers);
}

// The page is served by this server, so its own origin needs no grant at all; a browser client
// of another site must not get one. The development client (`flutter run -d chrome`) is on
// localhost and is the one exception.
#[tokio::test]
async fn only_the_pages_own_origin_and_local_dev_clients_are_granted() {
    let test = common::setup().await;

    let cases = [
        // A website somewhere else.
        ("https://evil.example", "", ""),
        // The page's own origin: Host matches the Origin's authority.
        ("http://127.0.0.1:8080", "127.0.0.1:8080", "http://127.0.0.1:8080"),
        // The development client on this machine.
        ("http://localhost:53736", "127.0.0.1:8080", "http://localhost:53736"),
        // A look-alike host must not pass for localhost.
        ("http://localhost.evil.example", "127.0.0.1:8080", ""),
        ("https://127.0.0.1.evil.example", "127.0.0.1:8080", ""),
    ];

    for (origin, host, want) in cases {
        let mut headers = vec![("origin", origin)];
        if !host.is_empty() {
            headers.push(("host", host));
        }

        let reply = common::call(&test, "GET", "/api/session", b"", &headers).await;
        assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "GET with origin {origin} -> {} ({})", reply.status, reply.body);
        assert_eq!(
            common::header(&reply, "access-control-allow-origin"),
            want,
            "origin {origin} with host {host:?} answered {:?}",
            reply.headers
        );
    }
}
