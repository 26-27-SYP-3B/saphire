/// A path value that must be a plain positive number, the same rule as a song id. Digits only,
/// no sign, no leading zeros: `0` and `-1` are not ids, and `0004` would be the same slot
/// under two names. `label` is what the answer calls it.
pub fn parse_positive(value: &str, label: &str) -> Result<i64, String> {
    let digits = !value.is_empty() && value.bytes().all(|byte| byte.is_ascii_digit());
    if !digits || value.starts_with('0') {
        return Err(format!("the {label} must be a positive number"));
    }

    // The characters are digits, so a failure here can only be a value too large to be an id,
    // and the answer must say that instead of "not a number".
    match value.parse::<i64>() {
        Ok(number) => Ok(number),
        Err(_) => Err(format!("the {label} is too large")),
    }
}

/// The path value as text, or the API's own JSON error.
///
/// `Path<String>` on its own is rejected by axum with a plain-text 400 and the extractor's
/// wording ("Invalid URL: Invalid UTF-8 in `id`") before the handler runs. That breaks the one
/// error shape this API documents, so the rejection is turned into that shape here.
pub struct PathText(pub String);

impl<S: Send + Sync> axum::extract::FromRequestParts<S> for PathText {
    type Rejection = axum::response::Response;

    async fn from_request_parts(
        parts: &mut axum::http::request::Parts,
        state: &S,
    ) -> Result<Self, Self::Rejection> {
        match axum::extract::Path::<String>::from_request_parts(parts, state).await {
            Ok(axum::extract::Path(value)) => Ok(PathText(value)),
            Err(_) => Err(crate::respond::error(
                axum::http::StatusCode::BAD_REQUEST,
                "the path value must be valid UTF-8",
            )),
        }
    }
}

/// Two path values as text, for the routes with an id and a position. The same rule as
/// [PathText]: a value that is not UTF-8 answers the API's JSON error instead of the
/// extractor's plain-text one.
pub struct PathTextPair(pub String, pub String);

impl<S: Send + Sync> axum::extract::FromRequestParts<S> for PathTextPair {
    type Rejection = axum::response::Response;

    async fn from_request_parts(
        parts: &mut axum::http::request::Parts,
        state: &S,
    ) -> Result<Self, Self::Rejection> {
        match axum::extract::Path::<(String, String)>::from_request_parts(parts, state).await {
            Ok(axum::extract::Path((first, second))) => Ok(PathTextPair(first, second)),
            Err(_) => Err(crate::respond::error(
                axum::http::StatusCode::BAD_REQUEST,
                "the path value must be valid UTF-8",
            )),
        }
    }
}
