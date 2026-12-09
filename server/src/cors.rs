use axum::body::Body;
use axum::extract::Request;
use axum::http::{HeaderValue, Method, StatusCode, Uri};
use axum::middleware::Next;
use axum::response::Response;

/// Lets the browser client (`flutter run -d chrome`) talk to the API. A browser sends an
/// OPTIONS preflight before a JSON POST and blocks the answer without Access-Control headers,
/// so the preflight is answered here rather than by a route: the routes serve the methods the
/// API documents, and OPTIONS belongs to the transport.
///
/// The Origin is reflected instead of wildcarded: that is safer (a wildcard grants every site
/// access) and it is what a browser accepts when credentials are involved. `Vary: Origin` keeps
/// caches correct when different origins reflect different answers.
pub async fn middleware(req: Request, next: Next) -> Response {
    let origin = req
        .headers()
        .get("origin")
        .and_then(|value| value.to_str().ok())
        .unwrap_or_default()
        .to_string();
    // Read before the request is moved on, and used to recognise the page's own origin.
    let host = req
        .headers()
        .get("host")
        .and_then(|value| value.to_str().ok())
        .map(|host| host.to_string());

    let mut response = if req.method() == Method::OPTIONS {
        preflight()
    } else {
        next.run(req).await
    };

    // `X-Content-Type-Options` belongs on every answer from this server. The JSON, file and
    // redirect answers carry it from `respond`; this layer is what covers the ones the router
    // answers without a handler — a wrong method and a path no endpoint owns — and the
    // preflight, which is answered here.
    //
    // `Vary` is set before the origin is looked at, because the decision below depends on the
    // Origin even when no grant is given: a cache that kept the "no grant" answer could hand it
    // to an allowed origin and block it.
    response.headers_mut().insert("x-content-type-options", HeaderValue::from_static("nosniff"));
    response.headers_mut().append("vary", HeaderValue::from_static("Origin"));

    if origin.is_empty() || !allowed_origin(&origin, host.as_deref()) {
        // A client that is not a browser sends no Origin; then nothing belongs on the answer,
        // and the endpoint still works. An Origin that is not the page's own and not a
        // development client on this machine gets no grant either.
        return response;
    }

    // An Origin a header value cannot hold is not a browser request; answer without CORS.
    if let Ok(value) = HeaderValue::from_str(&origin) {
        response.headers_mut().insert("access-control-allow-origin", value);
    }

    response
}

/// The permission to send the real request: no body, no content type. The methods are the ones
/// the API serves, and DELETE is one of them — it is not a simple method, so a browser asks
/// first and a list without it blocks every delete the client makes.
fn preflight() -> Response {
    Response::builder()
        .status(StatusCode::NO_CONTENT)
        .header("access-control-allow-methods", "GET, POST, DELETE, OPTIONS")
        .header("access-control-allow-headers", "Content-Type, Authorization")
        .header("access-control-max-age", "600")
        .body(Body::empty())
        .expect("a response with only a status and known header names")
}

/// The origins a browser may call this API from: the page's own origin (this server serves it)
/// and a development client on this machine (`flutter run -d chrome` picks a random localhost
/// port). Reflecting every origin would grant every website the ability to read the answers it
/// can ask for; a bearer token still has to be sent by the caller, so this is the second lock,
/// not the first — but it costs nothing to keep it closed.
fn allowed_origin(origin: &str, host: Option<&str>) -> bool {
    let Ok(uri) = origin.parse::<Uri>() else {
        return false;
    };
    let Some(origin_host) = uri.host() else {
        return false;
    };
    if matches!(origin_host, "localhost" | "127.0.0.1" | "[::1]" | "::1") {
        return true;
    }
    match (uri.authority(), host) {
        (Some(authority), Some(host)) => authority.as_str().eq_ignore_ascii_case(host),
        _ => false,
    }
}
