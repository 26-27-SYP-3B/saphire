mod common;

use axum::http::StatusCode;

#[tokio::test]
async fn playback_progress_is_per_user_and_survives_until_the_song_is_deleted() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;
    let reply = common::upload(&test, &token, "file", "song.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload -> {} ({})", reply.status, reply.body);
    let id = common::json(&reply.body)["id"].as_i64().expect("song id");

    let reply = common::get(&test, &format!("/api/playback/progress/{id}"), &token).await;
    assert_eq!(reply.status, StatusCode::OK, "empty progress -> {} ({})", reply.status, reply.body);
    assert_eq!(common::json(&reply.body)["position_ms"].as_i64(), Some(0));

    let reply = common::put(
        &test,
        &format!("/api/playback/progress/{id}"),
        r#"{"position_ms":1234}"#,
        &token,
    )
    .await;
    assert_eq!(reply.status, StatusCode::OK, "save progress -> {} ({})", reply.status, reply.body);
    assert_eq!(common::json(&reply.body)["position_ms"].as_i64(), Some(1234));

    let other = common::token(&test, "nina", "valid-password").await;
    let reply = common::get(&test, &format!("/api/playback/progress/{id}"), &other).await;
    assert_eq!(common::json(&reply.body)["position_ms"].as_i64(), Some(0), "progress leaked to another user");

    let reply = common::put(
        &test,
        &format!("/api/playback/progress/{id}"),
        r#"{"position_ms":-1}"#,
        &token,
    )
    .await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "negative position -> {} ({})", reply.status, reply.body);
    let reply = common::put(
        &test,
        &format!("/api/playback/progress/{id}"),
        r#"{"position_ms":9223372036854775807}"#,
        &token,
    )
    .await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "unbounded position -> {} ({})", reply.status, reply.body);
    let reply = common::get(&test, "/api/playback/progress/999", &token).await;
    assert_eq!(reply.status, StatusCode::NOT_FOUND, "unknown song -> {} ({})", reply.status, reply.body);
    let reply = common::get(&test, &format!("/api/playback/progress/{id}"), "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "anonymous progress -> {} ({})", reply.status, reply.body);

    let reply = common::delete(&test, &format!("/api/music/{id}"), &token).await;
    assert_eq!(reply.status, StatusCode::NO_CONTENT, "delete song -> {} ({})", reply.status, reply.body);
    assert_eq!(common::count(&test, "playback_progress").await, 0, "delete left progress behind");
    let reply = common::get(&test, &format!("/api/playback/progress/{id}"), &token).await;
    assert_eq!(reply.status, StatusCode::NOT_FOUND, "deleted song progress -> {} ({})", reply.status, reply.body);
}
