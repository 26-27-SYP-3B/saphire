use axum::body::Body;
use http_body_util::{BodyExt, Limited};
use serde::de::DeserializeOwned;

pub const MAX_BODY_BYTES: usize = 4 << 10;

/// How long a client may take to send its 4 KiB. A body that arrives this slowly is not a slow
/// phone, it is a connection kept open on purpose; without a bound one client could hold a task
/// for every request it starts.
pub const BODY_TIMEOUT_SECONDS: u64 = 10;

/// Reads one strict JSON object of at most `MAX_BODY_BYTES`. `expected` is the field this
/// endpoint wants, so the answer names it. Every endpoint that takes a body reads it this
/// way, so they all reject the same things: a second object, an unknown field, a body over
/// the limit.
pub async fn read_object<T: DeserializeOwned>(body: Body, expected: &str) -> Result<T, String> {
    // The limit is enforced while reading, not after: a body over it is refused the same
    // way one that cannot be parsed is.
    let read = tokio::time::timeout(
        std::time::Duration::from_secs(BODY_TIMEOUT_SECONDS),
        Limited::new(body, MAX_BODY_BYTES).collect(),
    )
    .await;

    let collected = match read {
        Ok(Ok(collected)) => collected.to_bytes(),
        // Too slow, too large or broken: all three are "this body is not one object", and the
        // caller learns nothing about the difference that a retry would not tell it.
        Ok(Err(_)) | Err(_) => return Err(one_object(expected)),
    };

    let text = match std::str::from_utf8(&collected) {
        Ok(text) => text,
        Err(_) => return Err(one_object(expected)),
    };

    // One object, not one value: a struct can also be written as a JSON array, and that form is
    // accepted by the parser while the documentation promises an object. Anything that reads
    // the request before this server does (a proxy, a WAF) may see a different shape than the
    // server does. The shape is pinned from the text and not from a `Value`: a `Value` is a map,
    // so two keys with the same name silently collapse to the last one, while the struct rejects
    // the duplicate. A WAF that keeps the first key would then act on another value than this
    // server.
    if !text.trim_start().starts_with('{') {
        return Err(one_object(expected));
    }

    let mut deserializer = serde_json::Deserializer::from_str(text);
    let value = match T::deserialize(&mut deserializer) {
        Ok(value) => value,
        Err(_) => return Err(one_object(expected)),
    };

    // Anything after the object is a separate answer, so the caller knows the body held more
    // than the one object it was asked for. `end` is what decides it: trailing text that is not
    // a JSON value is still trailing content, so parsing what is left would accept
    // `{"name":"x"} garbage`. Trailing whitespace is not content.
    if deserializer.end().is_err() {
        return Err("body must contain exactly one JSON object".to_string());
    }

    Ok(value)
}

fn one_object(expected: &str) -> String {
    format!("body must be one JSON object with {expected}")
}
