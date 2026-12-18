mod common;

use std::sync::Arc;
use std::time::Duration;

use axum::http::StatusCode;
use saphire_server::{app, db, ratelimit, respond::Failure, user};

#[tokio::test]
async fn register_answers_by_the_documented_rules() {
    // Big capacity so only the request bodies decide the status.
    let test = common::setup().await;

    let cases = [
        (
            r#"{"username": "lukas", "password": "secure-pass-123"}"#,
            StatusCode::CREATED,
        ),
        // Case-insensitive uniqueness: the same name in another spelling is the same user.
        (
            r#"{"username": "LUKAS", "password": "another-password"}"#,
            StatusCode::CONFLICT,
        ),
        (r#"{"username": "nina", "password": "short"}"#, StatusCode::BAD_REQUEST),
        // 72 bytes are the last value bcrypt still reads; a longer input is rejected, not
        // truncated, and an unknown field is not accepted either.
        (
            r#"{"username": "nina", "password": "exactly-72-characters-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "extra": true}"#,
            StatusCode::BAD_REQUEST,
        ),
        (r#"{"username": "ma ria", "password": "valid-password"}"#, StatusCode::BAD_REQUEST),
        (r#"{"username": "ab", "password": "valid-password"}"#, StatusCode::BAD_REQUEST),
        ("not json", StatusCode::BAD_REQUEST),
    ];

    for (body, want) in cases {
        let reply = common::post(&test, "/api/register", body, "").await;
        assert_eq!(reply.status, want, "POST {body} -> {} ({})", reply.status, reply.body);
    }

    // The client form shows the id, so the answer has to carry it — but never the hash.
    let reply = common::post(&test, "/api/register", r#"{"username": "Nina.", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::CREATED, "wanted 201 ({})", reply.body);

    let created = common::json(&reply.body);
    assert!(created["id"].as_i64().unwrap_or(0) > 0, "answer has no id: {}", reply.body);
    assert_eq!(
        created["username"].as_str(),
        Some("nina."),
        "username was not normalized to lowercase: {}",
        reply.body
    );
    assert!(
        !reply.body.contains("password"),
        "answer must not contain the password hash: {}",
        reply.body
    );
}

// The 409 says what the client can act on, not what the database enforces. The wording here is
// the one api-docs.md documents, so the client form can show it under the field.
#[tokio::test]
async fn a_taken_username_is_named_without_naming_the_constraint() {
    let test = common::setup().await;

    let reply = common::post(&test, "/api/register", r#"{"username": "lukas", "password": "secure-pass-123"}"#, "").await;
    assert_eq!(reply.status, StatusCode::CREATED, "wanted 201 ({})", reply.body);

    let reply = common::post(&test, "/api/register", r#"{"username": "LUKAS", "password": "another-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::CONFLICT, "wanted 409 ({})", reply.body);
    assert_eq!(
        common::json(&reply.body)["error"].as_str(),
        Some("username is not available"),
        "the 409 must answer the documented wording, not a driver string: {}",
        reply.body
    );
}

// Trailing content is its own answer, and it has to be seen as what is left over rather than
// as something that can be parsed: text that is not a JSON value is still more than the one
// object the body was asked for.
#[tokio::test]
async fn a_body_that_continues_after_the_object_is_refused() {
    let test = common::setup().await;

    let body = r#"{"username": "nina", "password": "valid-password"}"#;
    for case in [format!("{body} trailing"), format!("{body} {body}")] {
        let reply = common::post(&test, "/api/register", &case, "").await;
        assert_eq!(reply.status, StatusCode::BAD_REQUEST, "wanted 400 ({})", reply.body);
        assert_eq!(
            common::json(&reply.body)["error"].as_str(),
            Some("body must contain exactly one JSON object"),
            "the body held more than the one object, the answer must say so: {}",
            reply.body
        );
    }
}

// A struct can also be written as a JSON array, and serde accepts that form. The documentation
// promises one object, and anything that reads the request before the server does (a proxy, a
// WAF) may see a different shape, so the array form is refused like any other body.
#[tokio::test]
async fn a_body_that_is_an_array_instead_of_an_object_is_refused() {
    let test = common::setup().await;

    for path in ["/api/register", "/api/login"] {
        let reply = common::post(&test, path, r#"["nina", "valid-password"]"#, "").await;
        assert_eq!(reply.status, StatusCode::BAD_REQUEST, "POST {path} -> {} ({})", reply.status, reply.body);
        assert_eq!(
            common::json(&reply.body)["error"].as_str(),
            Some("body must be one JSON object with \"username\" and \"password\""),
            "an array body answered {:?}",
            reply.body
        );
    }

    // An object with the same values is still accepted, so the rule is the shape, not the data.
    let reply = common::post(&test, "/api/register", r#"{"username": "nina", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::CREATED, "the object form -> {} ({})", reply.status, reply.body);
}

// Two keys with the same name are not one object either: a parser that keeps the last value and a
// proxy that keeps the first would act on different names, so the duplicate is refused.
#[tokio::test]
async fn a_body_with_a_repeated_key_is_refused() {
    let test = common::setup().await;

    let body = r#"{"username": "firstuser", "username": "seconduser", "password": "valid-password"}"#;
    let reply = common::post(&test, "/api/register", body, "").await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "register with a repeated key -> {} ({})", reply.status, reply.body);

    // Neither name was taken, which is what "nothing was stored" means here.
    let login = common::post(&test, "/api/login", r#"{"username": "seconduser", "password": "valid-password"}"#, "").await;
    assert_eq!(login.status, StatusCode::UNAUTHORIZED, "the duplicate was stored: {} ({})", login.status, login.body);
}

// The 4 KiB limit belongs to the body as it is read, so the boundary is the documented one:
// exactly 4 KiB is still read, one more byte is not.
#[tokio::test]
async fn a_body_of_exactly_the_documented_limit_is_still_read() {
    let test = common::setup().await;

    let body = r#"{"username": "nina", "password": "valid-password"}"#;
    let padding = " ".repeat(4096 - body.len());

    let reply = common::post(&test, "/api/register", &format!("{body}{padding}"), "").await;
    assert_eq!(reply.status, StatusCode::CREATED, "a body of exactly 4 KiB must be read ({})", reply.body);

    let reply = common::post(&test, "/api/register", &format!("{body}{padding} "), "").await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "one byte over the limit must be refused ({})", reply.body);
}

// The rate limiter buckets per address, so the peer address must be read for IPv6 too — a
// bracketed address must not fall into the shared unknown bucket, and a port is not part of
// an address.
#[test]
fn a_peer_key_is_the_address_without_the_port() {
    let cases = [
        ("127.0.0.1:8080", "127.0.0.1"),
        ("[::1]:8080", "::1"),
        ("[2001:db8::1]:443", "2001:db8::1"),
        // A zone belongs to the address, so it belongs to the key.
        ("[fe80::1%eth0]:8080", "fe80::1"),
        ("[::1]", "::1"), // bracketed without a port
        // A proxy header carries the address with no port, so it is the key as it is. Cutting
        // at the last colon would cut an unbracketed IPv6 address instead of a port.
        ("2001:db8::1", "2001:db8::1"),
        ("10.0.0.1", "10.0.0.1"),
    ];

    for (remote, want) in cases {
        assert_eq!(ratelimit::peer_key(remote), want, "peer_key({remote})");
    }
}

// A client could otherwise send a fresh X-Forwarded-For on every request and never meet a
// limit. Only this machine is trusted by default: a LAN client, and in Docker every client
// behind the published port, also has a private address, so "private" cannot mean "proxy".
#[test]
fn x_forwarded_for_is_only_read_from_a_trusted_peer() {
    use axum::body::Body;
    use axum::extract::{ConnectInfo, Request};
    use std::net::SocketAddr;

    let request = |peer: &str, forwarded: &str| {
        let mut request = Request::builder()
            .uri("/")
            .header("x-forwarded-for", forwarded)
            .body(Body::empty())
            .expect("build the request");
        request
            .extensions_mut()
            .insert(ConnectInfo(peer.parse::<SocketAddr>().expect("the peer is a socket address")));
        request
    };
    let key = |peer: &str, forwarded: &str| ratelimit::client_ip(&request(peer, forwarded));

    assert_eq!(key("127.0.0.1:5000", "10.0.0.7"), "10.0.0.7");
    assert_eq!(key("[::1]:5000", "10.0.0.7"), "10.0.0.7");
    assert_eq!(key("[::ffff:127.0.0.1]:5000", "10.0.0.7"), "10.0.0.7");

    // A private peer is a client like any other unless the operator named it.
    assert_eq!(key("10.1.2.3:5000", "10.0.0.7, 10.0.0.8"), "10.1.2.3");
    assert_eq!(key("[fd00::1]:5000", "10.0.0.7"), "fd00::1");
    assert_eq!(key("[fe80::1]:5000", "10.0.0.7"), "fe80::1");

    // A client on the internet cannot choose its bucket either.
    assert_eq!(key("8.8.8.8:5000", "10.0.0.7"), "8.8.8.8");
    assert_eq!(key("[2001:db8::1]:5000", "10.0.0.7"), "2001:db8::1");
}

// The one way a real proxy can hand the caller through: it is named in the environment, and
// then — and only then — its header decides the bucket.
#[test]
fn a_configured_proxy_may_name_the_caller() {
    use axum::body::Body;
    use axum::extract::{ConnectInfo, Request};
    use std::net::SocketAddr;

    let key = |peer: &str, forwarded: &str, trusted: &[std::net::IpAddr]| {
        let mut request = Request::builder()
            .uri("/")
            .header("x-forwarded-for", forwarded)
            .body(Body::empty())
            .expect("build the request");
        request
            .extensions_mut()
            .insert(ConnectInfo(peer.parse::<SocketAddr>().expect("the peer is a socket address")));
        ratelimit::client_ip_with(&request, trusted)
    };

    let trusted = ["10.1.2.3".parse().expect("an address")];
    assert_eq!(key("10.1.2.3:5000", "203.0.113.5", &trusted), "203.0.113.5");
    assert_eq!(key("[fd00::99]:5000", "203.0.113.5", &trusted), "fd00::99");

    // A proxy that appends puts the address it saw at the end; the rest is what the client sent,
    // so only the last entry may name the bucket or the client picks its own again.
    assert_eq!(
        key("10.1.2.3:5000", "1.2.3.4, 203.0.113.5", &trusted),
        "203.0.113.5",
        "a spoofed first entry must not become the bucket"
    );

    // A proxy that appends a second header line instead of extending the value: the client's own
    // line comes first, the proxy's last, and the last line wins.
    let request = |lines: &[&str]| {
        let mut builder = Request::builder().uri("/");
        for line in lines {
            builder = builder.header("x-forwarded-for", *line);
        }
        let mut request = builder.body(Body::empty()).expect("build the request");
        request
            .extensions_mut()
            .insert(ConnectInfo("10.1.2.3:5000".parse::<SocketAddr>().expect("an address")));
        request
    };
    assert_eq!(
        ratelimit::client_ip_with(&request(&["1.2.3.4", "203.0.113.5"]), &trusted),
        "203.0.113.5",
        "a second header line must not push the client's line in front"
    );

    // Two proxies in front: both are skipped and the client behind them names the bucket, so the
    // limit stays per client instead of per inner proxy.
    let chain = ["10.1.2.3".parse().expect("an address"), "10.1.2.4".parse().expect("an address")];
    assert_eq!(
        ratelimit::client_ip_with(&request(&["203.0.113.5, 10.1.2.4"]), &chain),
        "203.0.113.5",
        "a trusted hop must not become the caller"
    );
}

// A typo in the list must not widen the trust: it is dropped, not guessed at.
#[test]
fn the_proxy_list_keeps_only_addresses() {
    let parsed = ratelimit::parse_trusted_proxies(" 10.1.2.3 , ::ffff:10.9.9.9 , nope ,, ");
    assert_eq!(parsed, vec![
        "10.1.2.3".parse::<std::net::IpAddr>().expect("an address"),
        "::ffff:10.9.9.9".parse::<std::net::IpAddr>().expect("an address"),
    ]);
}

#[tokio::test]
async fn a_non_username_unique_collision_is_not_a_taken_username() {
    let test = common::setup().await;
    common::token(&test, "lukas", "valid-password").await;
    let user_id = common::run(&test, |conn| user::get_by_username(conn, "lukas")).await.id;
    let result = db::call(&test.db, move |conn| {
        for _ in 0..2 {
            conn.execute(
                "INSERT INTO track (user_id, title, stored_name, size, content_type, uploaded_at)
                 VALUES (?1, 't', 'same.wav', 1, 'audio/wav', 0)",
                (user_id,),
            )
            .map_err(db::failure)?;
        }
        Ok(())
    })
    .await;

    assert!(
        matches!(result, Err(Failure::Db(_))),
        "a stored-name collision must be a database failure, not a taken username: {result:?}",
    );
}

#[tokio::test]
async fn register_is_rate_limited_per_address() {
    // A wide refill window on purpose: every registration hashes a password, which takes
    // noticeable time, so with a one second window the tokens between two requests would
    // depend on how fast this machine hashes. A long window makes the test measure the limit,
    // not the hash.
    let mut limiters = app::test_limiters();
    limiters.register = Arc::new(ratelimit::new(2, Duration::from_secs(60)));
    let test = common::setup_with(&limiters).await;

    for name in ["usera", "userb"] {
        let reply = common::post(
            &test,
            "/api/register",
            &format!(r#"{{"username": "{name}", "password": "valid-password"}}"#),
            "",
        )
        .await;
        assert_eq!(reply.status, StatusCode::CREATED, "{name} -> {} ({})", reply.status, reply.body);
    }

    let reply = common::post(&test, "/api/register", r#"{"username": "userzz", "password": "valid-password"}"#, "").await;
    assert_eq!(
        reply.status,
        StatusCode::TOO_MANY_REQUESTS,
        "third request -> {} ({})",
        reply.status,
        reply.body
    );
    common::check_retry_after(&reply, 60);
    assert_eq!(
        common::header(&reply, "cache-control"),
        "no-store",
        "a rate-limited answer without no-store: {:?}",
        reply.headers
    );
}
