use axum::extract::{Request, State};
use axum::http::StatusCode;
use axum::response::Response;
use axum::routing::{get, patch};
use axum::Router;
use serde::Deserialize;

use crate::{db, jsonbody, pathvalue, ratelimit, respond, respond::Failure, session, state::AppState, user};

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RoleRequest {
    pub role: String,
}

pub async fn handle_list(State(state): State<AppState>, req: Request) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many requests from this address, try again later", retry);
    }

    let caller = match session::caller(&state, session::bearer(&req)).await {
        Ok(caller) => caller,
        Err(response) => return response,
    };
    if !user::is_admin(&caller) {
        return respond::answer(&Failure::Forbidden, "could not list users");
    }

    match db::call(&state.db, |conn| user::list(conn)).await {
        Ok(users) => respond::json(StatusCode::OK, &users),
        Err(err) => respond::answer(&err, "could not list users"),
    }
}

pub async fn handle_update(
    State(state): State<AppState>,
    id: pathvalue::PathText,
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
    if !user::is_admin(&caller) {
        return respond::answer(&Failure::Forbidden, "could not update user");
    }

    let id = match pathvalue::parse_positive(&id.0, "user id") {
        Ok(id) => id,
        Err(message) => return respond::error(StatusCode::BAD_REQUEST, &message),
    };
    let body = match jsonbody::read_object::<RoleRequest>(req.into_body(), "\"role\"").await {
        Ok(body) => body,
        Err(message) => return respond::error(StatusCode::BAD_REQUEST, &message),
    };
    let role = match body.role.as_str() {
        user::ROLE_ADMIN | user::ROLE_USER => body.role.clone(),
        _ => {
            return respond::error(
                StatusCode::BAD_REQUEST,
                "role must be \"admin\" or \"user\"",
            )
        }
    };

    let updated = db::call(&state.db, move |conn| {
        let tx = conn.transaction().map_err(db::failure)?;
        let target = user::get_by_id(&tx, id).map_err(|error| match error {
            Failure::NoRows => Failure::UserNotFound,
            other => other,
        })?;
        if target.role.as_str() == user::ROLE_ADMIN
            && role == user::ROLE_USER
            && user::admin_count(&tx)? <= 1
        {
            return Err(Failure::LastAdmin);
        }
        let updated = user::set_role(&tx, id, &role)?;
        tx.commit().map_err(db::failure)?;
        Ok(updated)
    })
    .await;

    match updated {
        Ok(updated) => respond::json(StatusCode::OK, &updated),
        Err(err) => respond::answer(&err, "could not update user"),
    }
}

pub fn routes(state: AppState) -> Router {
    Router::new()
        .route("/api/admin/users", get(handle_list))
        .route("/api/admin/users/{id}", patch(handle_update))
        .with_state(state)
}
