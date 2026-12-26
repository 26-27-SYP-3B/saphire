mod common;

use axum::http::StatusCode;
use saphire_server::{db, user};

#[tokio::test]
async fn the_first_account_is_an_admin_and_admins_manage_roles() {
    let test = common::setup().await;
    let admin = common::token(&test, "lukas", "valid-password").await;
    let ordinary = common::token(&test, "nina", "valid-password").await;

    let reply = common::get(&test, "/api/admin/users", &admin).await;
    assert_eq!(reply.status, StatusCode::OK, "admin list -> {} ({})", reply.status, reply.body);
    let users = common::json(&reply.body);
    let rows = users.as_array().expect("a user list");
    assert_eq!(rows.len(), 2, "wrong user count: {users}");
    assert_eq!(rows[0]["username"].as_str(), Some("lukas"));
    assert_eq!(rows[0]["role"].as_str(), Some("admin"));
    assert_eq!(rows[1]["role"].as_str(), Some("user"));
    assert!(rows[0].get("password_hash").is_none(), "the password hash leaked: {users}");

    let reply = common::get(&test, "/api/admin/users", &ordinary).await;
    assert_eq!(reply.status, StatusCode::FORBIDDEN, "ordinary user list -> {} ({})", reply.status, reply.body);

    let nina_id = rows[1]["id"].as_i64().expect("nina id");
    let reply = common::patch(
        &test,
        &format!("/api/admin/users/{nina_id}"),
        r#"{"role":"admin"}"#,
        &admin,
    )
    .await;
    assert_eq!(reply.status, StatusCode::OK, "promote -> {} ({})", reply.status, reply.body);
    assert_eq!(common::json(&reply.body)["role"].as_str(), Some("admin"));

    // There are two admins now, so the original admin may be demoted. Demoting the last one
    // must still be refused.
    let lukas_id = rows[0]["id"].as_i64().expect("lukas id");
    let reply = common::patch(
        &test,
        &format!("/api/admin/users/{lukas_id}"),
        r#"{"role":"user"}"#,
        &admin,
    )
    .await;
    assert_eq!(reply.status, StatusCode::OK, "demote with another admin -> {} ({})", reply.status, reply.body);
    let reply = common::patch(
        &test,
        &format!("/api/admin/users/{nina_id}"),
        r#"{"role":"user"}"#,
        &ordinary,
    )
    .await;
    assert_eq!(reply.status, StatusCode::CONFLICT, "last admin -> {} ({})", reply.status, reply.body);
}

#[tokio::test]
async fn admin_updates_validate_the_role_and_target() {
    let test = common::setup().await;
    let admin = common::token(&test, "lukas", "valid-password").await;
    let ordinary = common::token(&test, "nina", "valid-password").await;

    let reply = common::patch(&test, "/api/admin/users/2", r#"{"role":"owner"}"#, &admin).await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "invalid role -> {} ({})", reply.status, reply.body);
    let reply = common::patch(&test, "/api/admin/users/999", r#"{"role":"user"}"#, &admin).await;
    assert_eq!(reply.status, StatusCode::NOT_FOUND, "unknown user -> {} ({})", reply.status, reply.body);
    let reply = common::patch(&test, "/api/admin/users/2", r#"{"role":"admin"}"#, &ordinary).await;
    assert_eq!(reply.status, StatusCode::FORBIDDEN, "ordinary update -> {} ({})", reply.status, reply.body);
    let reply = common::get(&test, "/api/admin/users", "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "anonymous list -> {} ({})", reply.status, reply.body);
}

#[tokio::test]
async fn an_old_user_table_is_migrated_with_an_initial_admin() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;
    common::run(&test, |conn| {
        conn.execute("ALTER TABLE user DROP COLUMN role", ()).map_err(db::failure)?;
        Ok(())
    })
    .await;
    common::run(&test, |conn| {
        user::ensure_table(conn).map_err(db::failure)?;
        Ok(())
    })
    .await;

    let reply = common::get(&test, "/api/session", &token).await;
    assert_eq!(reply.status, StatusCode::OK, "migrated session -> {} ({})", reply.status, reply.body);
    assert_eq!(common::json(&reply.body)["role"].as_str(), Some("admin"));
}
