mod common;

use std::sync::Arc;
use std::time::Duration;

use axum::body::Body;
use axum::extract::{ConnectInfo, Request};
use axum::http::{HeaderMap, StatusCode};
use http_body_util::BodyExt;
use saphire_server::{app, clock, db, music, ratelimit, session, user};
use tower::ServiceExt;

/// A real WAV header with enough padding to span several stream chunks.
fn big_wav() -> Vec<u8> {
    let mut big = common::tiny_wav();
    big.extend_from_slice(&vec![0u8; 3 * music::CHUNK_BYTES]);
    big
}

// The MP3 fixtures are built by hand, the same way tests/metadata.rs builds them, so the numbers
// this test states are its own and not what the code under test calculated. MPEG 1, Layer III,
// bitrate index 9 = 128 kbps, sample index 2 = 32000 Hz: a frame is 144 * 128000 / 32000 = 576
// bytes and 1152 / 32000 s = 36 ms long, so ten frames are 360 ms.
fn mp3_frame_header(version: u32, layer: u32, bitrate_index: u32, sample_index: u32, padding: u32) -> [u8; 4] {
    let mut head: u32 = 0xFFE0_0000;
    head |= version << 19;
    head |= layer << 17;
    head |= 1 << 16; // no CRC
    head |= bitrate_index << 12;
    head |= sample_index << 10;
    head |= padding << 9;
    head.to_be_bytes()
}

fn syncsafe_bytes(value: usize) -> [u8; 4] {
    [
        ((value >> 21) & 0x7f) as u8,
        ((value >> 14) & 0x7f) as u8,
        ((value >> 7) & 0x7f) as u8,
        (value & 0x7f) as u8,
    ]
}

fn text_frame(encoding: u8, text: &str) -> Vec<u8> {
    let mut payload = vec![encoding];
    payload.extend_from_slice(text.as_bytes());
    payload
}

/// An ID3v2.3 tag, whose frame sizes are plain numbers. The reader has to tell this apart from the
/// syncsafe sizes of ID3v2.4, so the fixture is written the way a tagged file is written.
fn build_id3_tag(frames: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let mut body = Vec::new();
    for (id, payload) in frames {
        body.extend_from_slice(id.as_bytes());
        body.extend_from_slice(&(payload.len() as u32).to_be_bytes());
        body.extend_from_slice(&[0, 0]); // frame flags
        body.extend_from_slice(payload);
    }

    let mut tag = vec![b'I', b'D', b'3', 3, 0, 0];
    tag.extend_from_slice(&syncsafe_bytes(body.len()));
    tag.extend_from_slice(&body);
    tag
}

fn audio_of(count: usize) -> Vec<u8> {
    let mut data = Vec::new();
    for _ in 0..count {
        data.extend_from_slice(&mp3_frame_header(3, 1, 9, 2, 0));
        data.extend_from_slice(&[0u8; 572]);
    }
    data
}

/// A whole MP3 an upload can send: a tag that names a title, an artist, an album, a genre and a
/// year, and ten frames.
fn tagged_mp3() -> Vec<u8> {
    let tag = build_id3_tag(&[
        ("TIT2", text_frame(0, "Neutrone (Remix)")),
        ("TPE1", text_frame(0, "Kraftwerk")),
        ("TALB", text_frame(0, "Trans Europa Express")),
        ("TCON", text_frame(0, "Elektronik")),
        ("TDRC", text_frame(0, "1977-03-01")),
    ]);
    [tag, audio_of(10)].concat()
}

/// One GET read piece by piece. `common::call` collects the whole body into a string, so it
/// cannot show the delivery in pieces that this endpoint exists for.
struct Stream {
    status: StatusCode,
    headers: HeaderMap,
    body: Vec<u8>,
    /// Bytes that arrived with each piece, in the order they arrived.
    pieces: Vec<usize>,
}

async fn read_stream(test: &common::Test, path: &str, token: &str) -> Stream {
    let mut builder = Request::builder().method("GET").uri(path);
    if !token.is_empty() {
        builder = builder.header("authorization", format!("Bearer {token}"));
    }

    // The same peer the other helpers use, so the request is measured against its own bucket.
    let mut request = builder.body(Body::empty()).expect("build the request");
    request.extensions_mut().insert(ConnectInfo(common::peer()));

    let response = test.app.clone().oneshot(request).await.expect("send the request");
    let (parts, mut body) = response.into_parts();

    let mut pieces = Vec::new();
    let mut content = Vec::new();
    while let Some(frame) = body.frame().await {
        let frame = frame.expect("read the frame");
        if let Ok(data) = frame.into_data() {
            pieces.push(data.len());
            content.extend_from_slice(&data);
        }
    }

    Stream {
        status: parts.status,
        headers: parts.headers,
        body: content,
        pieces,
    }
}

fn header_value(headers: &HeaderMap, name: &str) -> String {
    headers
        .get(name)
        .and_then(|value| value.to_str().ok())
        .unwrap_or_default()
        .to_string()
}

/// One GET with a `Range` header. The body has to be read as bytes, because a range of a binary
/// file is compared against the file itself and `common::call` turns a body into a String.
async fn read_range(test: &common::Test, path: &str, token: &str, range: &str) -> Stream {
    let mut builder = Request::builder().method("GET").uri(path);
    if !token.is_empty() {
        builder = builder.header("authorization", format!("Bearer {token}"));
    }
    builder = builder.header("range", range);

    let mut request = builder.body(Body::empty()).expect("build the request");
    request.extensions_mut().insert(ConnectInfo(common::peer()));

    let response = test.app.clone().oneshot(request).await.expect("send the request");
    let (parts, mut body) = response.into_parts();

    let mut pieces = Vec::new();
    let mut content = Vec::new();
    while let Some(frame) = body.frame().await {
        let frame = frame.expect("read the frame");
        if let Ok(data) = frame.into_data() {
            pieces.push(data.len());
            content.extend_from_slice(&data);
        }
    }

    Stream {
        status: parts.status,
        headers: parts.headers,
        body: content,
        pieces,
    }
}

/// The fields `api-docs.md` documents for a track, in the documented order. `user_id` is not one
/// of them, so the two ways of reading a row can only be compared on the fields that are answered.
// A tuple is the point: it is the documented order, and a struct would hide that it is a test
// comparison rather than a second shape the server could answer.
#[allow(clippy::type_complexity)]
fn documented(track: &music::Track) -> (i64, &str, &str, &str, &str, &str, i64, i64, &str, i64, &str, i64) {
    (
        track.id,
        &track.uploaded_by,
        &track.title,
        &track.artist,
        &track.album,
        &track.genre,
        track.year,
        track.duration_ms,
        &track.stored_name,
        track.size,
        &track.content_type,
        track.uploaded_at,
    )
}

/// The server creates the folder it saves songs in. The folder is passed as an argument, so
/// this does not change the environment of the whole process.
#[tokio::test]
async fn open_library_creates_the_library_folder() {
    let temp = tempfile::TempDir::new().expect("create the test library");
    let dir = temp.path().join("library").to_string_lossy().to_string();

    let opened = music::open_library_in(&dir).expect("open library");
    assert_eq!(opened, dir, "open_library_in must answer with the folder it uses");

    let info = std::fs::metadata(&opened).expect("the library folder must exist");
    assert!(info.is_dir(), "{opened} is not a folder");

    // A second call on an existing folder is fine, the server starts repeatedly.
    music::open_library_in(&opened).expect("open the library again");
}

/// The rule this endpoint exists for: nobody who is not logged in may put anything into the
/// shared library.
#[tokio::test]
async fn upload_requires_auth() {
    let test = common::setup().await;

    let reply = common::upload(&test, "", "file", "song.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "anonymous upload -> {} ({})", reply.status, reply.body);
    assert!(
        reply.body.contains("authorization header"),
        "missing header must use the missing-header message: {}",
        reply.body
    );

    let reply = common::upload(&test, "not-a-known-token", "file", "song.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "unknown token -> {} ({})", reply.status, reply.body);
    assert!(
        reply.body.contains("session is not valid or expired"),
        "unknown token must use the session message: {}",
        reply.body
    );

    // Nothing was stored for the refused requests.
    let entries: Vec<_> = std::fs::read_dir(&test.library).expect("read the library").collect();
    assert!(entries.is_empty(), "a refused upload wrote a file: {entries:?}");
    assert_eq!(common::count(&test, "track").await, 0, "a refused upload saved a track row");
}

#[tokio::test]
async fn upload_saves_to_the_shared_library() {
    let test = common::setup().await;
    let lukas = common::token(&test, "lukas", "valid-password").await;

    let reply = common::upload(&test, &lukas, "file", "mein lied.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    let id = track["id"].as_i64().unwrap_or(0);
    assert!(id > 0, "answer has no id: {}", reply.body);
    assert_eq!(track["title"].as_str(), Some("mein lied.wav"), "answer is incomplete: {}", reply.body);
    assert_eq!(track["uploaded_by"].as_str(), Some("lukas"), "answer is incomplete: {}", reply.body);
    assert_eq!(track["size"].as_i64(), Some(common::tiny_wav().len() as i64), "wrong size: {}", reply.body);
    assert_eq!(track["content_type"].as_str(), Some("audio/wav"), "wrong content type: {}", reply.body);
    assert_eq!(track["album"].as_str(), Some(""), "a WAV must not invent an album: {}", reply.body);
    assert_eq!(track["genre"].as_str(), Some(""), "a WAV must not invent a genre: {}", reply.body);
    assert_eq!(track["year"].as_i64(), Some(0), "a WAV must not invent a year: {}", reply.body);

    // The file is in the shared library folder under the generated name.
    let stored = track["stored_name"].as_str().expect("the answer has a stored_name").to_string();
    let saved = std::fs::read(test.library.join(&stored)).expect("the song is not in the library folder");
    assert_eq!(saved, common::tiny_wav(), "the saved file does not match what was uploaded");

    // The library is shared: another user reads the same track and the same file.
    let seen = common::run(&test, move |conn| music::get_by_id(conn, id)).await;
    assert_eq!(seen.stored_name, stored, "the row does not point at the file in the library");
    assert!(seen.user_id > 0, "the track does not record who uploaded it");

    // The same title from someone else is a second file, never an overwrite.
    let nina = common::token(&test, "nina", "valid-password").await;
    let reply = common::upload(&test, &nina, "file", "mein lied.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "second upload -> {} ({})", reply.status, reply.body);

    let other = common::json(&reply.body);
    assert_ne!(
        other["stored_name"].as_str(),
        Some(stored.as_str()),
        "the second upload overwrote the first file: {}",
        reply.body
    );
    assert_eq!(other["uploaded_by"].as_str(), Some("nina"), "the second upload is not attributed to its uploader: {}", reply.body);
}

/// The input rules: only real audio, never empty, never over the size limit, always in the
/// "file" field.
#[tokio::test]
async fn upload_rejects_bad_uploads() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let cases = [
        ("plain text named like audio", "file", "notes.txt", b"just text".to_vec(), StatusCode::BAD_REQUEST),
        ("plain text renamed .mp3", "file", "notes.mp3", b"just text".to_vec(), StatusCode::BAD_REQUEST),
        (
            "an image named like audio",
            "file",
            "cover.mp3",
            b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            // RIFF starts both WAV and WebP; the subtype decides which one it is.
            "a WebP named like audio",
            "file",
            "cover.mp3",
            b"RIFF\x1a\x00\x00\x00WEBPVP8 ".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a RIFF video named like audio",
            "file",
            "clip.wav",
            b"RIFF\x10\x00\x00\x00AVI LIST".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        // An archive is refused for its content under every name, so the extension cannot make
        // one acceptable.
        (
            "an archive named like audio",
            "file",
            "song.zip",
            b"PK\x03\x04\x14\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "an archive renamed .mp3",
            "file",
            "song.mp3",
            b"PK\x03\x04\x14\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "an executable renamed .wav",
            "file",
            "song.wav",
            b"MZ\x90\x00\x03\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        ("a name without an extension", "file", "song", common::not_audio(), StatusCode::BAD_REQUEST),
        ("a name that ends in a dot", "file", "track.", common::not_audio(), StatusCode::BAD_REQUEST),
        (
            "an extension that cannot be a content type",
            "file",
            "lied.äöü",
            common::not_audio(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a BMP named like audio",
            "file",
            "cover.mp3",
            b"BM\x00\x00\x00\x00\x00\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a TIFF named like audio",
            "file",
            "cover.wav",
            b"II*\x00\x08\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "an icon named like audio",
            "file",
            "cover.m4a",
            b"\x00\x00\x01\x00\x01\x00\x10\x10".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a HEIC image named like audio",
            "file",
            "cover.flac",
            b"\x00\x00\x00\x18ftypheic\x00\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a tar archive named like audio",
            "file",
            "song.ogg",
            {
                let mut tar = vec![0u8; 257];
                tar.extend_from_slice(b"ustar\x0000");
                tar
            },
            StatusCode::BAD_REQUEST,
        ),
        (
            "a gzip archive named like audio",
            "file",
            "song.mp3",
            b"\x1f\x8b\x08\x00\x00\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "an ELF binary named like audio",
            "file",
            "song.wav",
            b"\x7fELF\x02\x01\x01\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a RAR archive named like audio",
            "file",
            "song.m4a",
            b"Rar!\x1a\x07\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a 7z archive named like audio",
            "file",
            "song.aac",
            b"7z\xbc\xaf\x27\x1c".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "an XZ archive named like audio",
            "file",
            "song.flac",
            b"\xfd7zXZ\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a bzip2 archive named like audio",
            "file",
            "song.opus",
            b"BZh9\x31\x41\x59\x26".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a zstd archive named like audio",
            "file",
            "song.aiff",
            b"\x28\xb5\x2f\xfd\x00\x00\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "UTF-16 text named like audio",
            "file",
            "notes.mp3",
            b"\xff\xfeh\x00i\x00".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        (
            "a picture behind a leading newline",
            "file",
            "cover.mp3",
            b"\n\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR".to_vec(),
            StatusCode::BAD_REQUEST,
        ),
        ("empty file", "file", "empty.wav", Vec::new(), StatusCode::BAD_REQUEST),
        ("field is not a file", "file", "", common::not_audio(), StatusCode::BAD_REQUEST),
        ("wrong field name", "upload", "song.flac", common::not_audio(), StatusCode::BAD_REQUEST),
        ("no file at all", "", "", Vec::new(), StatusCode::BAD_REQUEST),
        (
            "larger than the limit",
            "file",
            "big.wav",
            vec![0u8; music::MAX_UPLOAD_BYTES + 1],
            StatusCode::PAYLOAD_TOO_LARGE,
        ),
    ];

    for (name, field, file, content, want) in cases {
        let reply = common::upload(&test, &token, field, file, &content).await;
        assert_eq!(reply.status, want, "{name} -> {} ({})", reply.status, reply.body);
    }

    // The refusal names what the bytes are, so an archive is refused for its content and not for
    // its extension: any other audio name over the same bytes is refused too.
    let reply = common::upload(&test, &token, "file", "song.mp3", b"PK\x03\x04\x14\x00\x00\x00").await;
    assert!(reply.body.contains("not audio"), "an archive was refused for another reason: {}", reply.body);

    // A request that is not multipart at all is refused before anything is read. `common::call`
    // passes header values verbatim, so the Bearer prefix has to be written out here.
    let auth = format!("Bearer {token}");
    let reply = common::call(&test, "POST", "/api/music/upload", b"not multipart", &[("authorization", auth.as_str())]).await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "not multipart -> {} ({})", reply.status, reply.body);

    // A client name that tries to climb out of the folder is stored inside it.
    let reply = common::upload(&test, &token, "file", "../escape.flac", &common::not_audio()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload with ../ in the name -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    let stored = track["stored_name"].as_str().expect("the answer has a stored_name").to_string();
    assert!(!stored.contains('/'), "stored name is not a plain library file name: {stored}");
    assert_eq!(track["title"].as_str(), Some("escape.flac"), "title was not reduced to the base name: {}", reply.body);
    assert_eq!(
        track["content_type"].as_str(),
        Some("audio/flac"),
        "an unsniffable audio container is stored with its extension type, got {:?}",
        track["content_type"].as_str()
    );

    let info = std::fs::metadata(test.library.join(&stored)).expect("the file is not inside the library folder");
    assert!(info.is_file(), "the file is not inside the library folder: {stored}");

    // A dot in the folder part of a name is not an extension: the file is saved under a plain
    // name instead of the write failing on a folder that is not there.
    let reply = common::upload(&test, &token, "file", "Album.2024/track", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "a dotted folder in the name -> {} ({})", reply.status, reply.body);

    let stored = common::json(&reply.body)["stored_name"].as_str().unwrap_or_default().to_string();
    assert!(!stored.contains('/'), "stored name is not a plain library file name: {stored}");
}

/// The bytes win over the extension when they name a format: the stored content type is what the
/// file really is, not what it was called.
#[tokio::test]
async fn the_bytes_name_the_format_when_the_extension_disagrees() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let ogg = b"OggS\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00".to_vec();
    let reply = common::upload(&test, &token, "file", "song.mp3", &ogg).await;
    assert_eq!(reply.status, StatusCode::CREATED, "ogg bytes named .mp3 -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    assert_eq!(
        track["content_type"].as_str(),
        Some("audio/ogg"),
        "the extension won over the bytes: {}",
        reply.body
    );
}

/// A client name can carry a suffix the filesystem cannot take, or one that cannot be a media
/// subtype. The bytes still name the format, so the file is stored under a plain generated name
/// instead of answering a server error or building a broken content type.
#[tokio::test]
async fn a_name_that_cannot_be_a_suffix_is_stored_without_one() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    for name in [format!("song.{}", "a".repeat(300)), "lied.äöü".to_string(), "track.".to_string()] {
        let reply = common::upload(&test, &token, "file", &name, &common::tiny_wav()).await;
        assert_eq!(reply.status, StatusCode::CREATED, "{name} -> {} ({})", reply.status, reply.body);

        let track = common::json(&reply.body);
        let stored = track["stored_name"].as_str().unwrap_or_default();
        assert_eq!(stored.len(), 32, "{name} was stored as {stored}, wanted a plain generated name");
        assert_eq!(
            track["content_type"].as_str(),
            Some("audio/wav"),
            "{name} was not stored with the type the bytes name: {}",
            reply.body
        );
    }
}

/// What the Go version refused: its sniffer reported `application/ogg`, which is not an
/// `audio/` type, so a real Ogg file was refused even though `.ogg` is an allowed extension.
/// This server keeps one name per format, so the sniffed Ogg is stored as `audio/ogg`, which is
/// what `api-docs.md` documents.
#[tokio::test]
async fn an_ogg_file_is_accepted_as_audio() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let ogg = b"OggS\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00".to_vec();
    let reply = common::upload(&test, &token, "file", "song.ogg", &ogg).await;
    assert_eq!(reply.status, StatusCode::CREATED, "ogg upload -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    assert_eq!(track["content_type"].as_str(), Some("audio/ogg"), "Ogg is not stored as the documented type: {}", reply.body);
}

/// A format the table does not list is still a song: `AIFF` has no signature the sniffer reads, so
/// the extension decides, and the file is kept under the extension it came with.
#[tokio::test]
async fn an_audio_format_the_table_does_not_list_is_accepted() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let aiff = b"FORM\x00\x00\x00\x00AIFFCOMM\x00\x00\x00\x00".to_vec();
    let reply = common::upload(&test, &token, "file", "song.aiff", &aiff).await;
    assert_eq!(reply.status, StatusCode::CREATED, "aiff upload -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    assert_eq!(track["content_type"].as_str(), Some("audio/aiff"), "the extension does not name the type: {}", reply.body);
    let stored = track["stored_name"].as_str().unwrap_or_default();
    assert!(stored.ends_with(".aiff"), "the extension is not kept: {stored}");
}

// A binary file whose name is not an audio format must not become a content type: `song.html`
// stored as `audio/html` is one browser bug away from being rendered. It is accepted (the bytes
// said "some binary") but kept and served as an opaque download.
#[tokio::test]
async fn a_binary_file_with_a_non_audio_suffix_is_kept_as_a_download() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    // No signature the sniffer knows, so the bytes answer as plain binary and the name decides.
    let blob = [0x01u8, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x41, 0x42];

    for name in ["song.html", "cover.svg", "virus.exe", "song.aiff"] {
        let reply = common::upload(&test, &token, "file", name, &blob).await;
        assert_eq!(reply.status, StatusCode::CREATED, "{name} upload -> {} ({})", reply.status, reply.body);

        let track = common::json(&reply.body);
        let want = if name.ends_with(".aiff") { "audio/aiff" } else { "application/octet-stream" };
        assert_eq!(track["content_type"].as_str(), Some(want), "{name} was stored as {:?}", track["content_type"]);

        let id = track["id"].as_i64().expect("an id");
        let stream = common::get(&test, &format!("/api/music/{id}"), &token).await;
        assert_eq!(stream.status, StatusCode::OK, "stream {name} -> {} ({})", stream.status, stream.body);

        let disposition = common::header(&stream, "content-disposition");
        let want_disposition = if name.ends_with(".aiff") { "inline" } else { "attachment" };
        assert!(
            disposition.starts_with(want_disposition),
            "{name} was served with {disposition:?}, wanted {want_disposition}"
        );
        assert_eq!(common::header(&stream, "x-content-type-options"), "nosniff", "stream {name} without nosniff");
    }
}

// A path value that is not UTF-8 is refused by the extractor, and it has to be refused in the
// shape this API documents: a plain-text 400 with the framework's wording is not that shape.
#[tokio::test]
async fn a_path_that_is_not_utf8_answers_the_json_shape() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    for path in ["/api/music/%FF", "/api/music/1%FF", "/api/music/%C3"] {
        let reply = common::get(&test, path, &token).await;
        assert_eq!(reply.status, StatusCode::BAD_REQUEST, "GET {path} -> {} ({})", reply.status, reply.body);
        assert!(
            common::header(&reply, "content-type").contains("application/json"),
            "GET {path} answered {:?}",
            common::header(&reply, "content-type")
        );
        assert_eq!(
            common::json(&reply.body)["error"].as_str(),
            Some("the path value must be valid UTF-8"),
            "GET {path} answered {:?}",
            reply.body
        );
    }

    // The two-value route (id + position) answers the same way; it uses its own extractor.
    let path = "/api/playlists/1/songs/%FF";
    let reply = common::delete(&test, path, &token).await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "DELETE {path} -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::json(&reply.body)["error"].as_str(),
        Some("the path value must be valid UTF-8"),
        "DELETE {path} answered {:?}",
        reply.body
    );
}

// A refused upload must not leave anything in the library folder: the bytes are written while
// they arrive, so every refusal after that point has to remove the file again.
#[tokio::test]
async fn a_refused_upload_leaves_no_file_in_the_library() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let refusals = [
        ("not audio", "song.mp3", b"<html>hello</html>".to_vec(), "file"),
        ("empty", "empty.mp3", Vec::new(), "file"),
        ("wrong field", "song.flac", common::not_audio(), "upload"),
    ];

    for (name, file, content, field) in refusals {
        let reply = common::upload(&test, &token, field, file, &content).await;
        assert_eq!(reply.status, StatusCode::BAD_REQUEST, "{name} -> {} ({})", reply.status, reply.body);
    }

    // The folder is what the answer promised: nothing was kept.
    let left: Vec<_> = std::fs::read_dir(&test.library)
        .expect("read the library folder")
        .map(|entry| entry.expect("a folder entry").file_name())
        .collect();
    assert!(left.is_empty(), "a refused upload left files behind: {left:?}");
}

// A refusal that only happens after the file was written has to remove it as well: the name is
// cleaned after the bytes are stored, and a name of only spaces leaves no title. This is the
// path the guard exists for — the earlier refusals happen before or inside the write.
#[tokio::test]
async fn a_refusal_after_the_file_was_written_removes_it() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    // Valid audio, so the bytes pass; the name cleans to nothing, which the handler refuses
    // only after the file exists.
    let reply = common::upload(&test, &token, "file", "   ", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "blank name -> {} ({})", reply.status, reply.body);
    assert_eq!(
        common::json(&reply.body)["error"].as_str(),
        Some("the uploaded file has no usable name"),
        "blank name answered {:?}",
        reply.body
    );

    let left: Vec<_> = std::fs::read_dir(&test.library)
        .expect("read the library folder")
        .map(|entry| entry.expect("a folder entry").file_name())
        .collect();
    assert!(left.is_empty(), "the refused upload left files behind: {left:?}");
}

// A full account is refused before a body is decoded or a file is left behind.
#[tokio::test]
async fn an_upload_from_a_full_account_is_refused_without_leaving_a_file() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;
    let user_id = common::run(&test, |conn| user::get_by_username(conn, "lukas")).await.id;
    common::run(&test, move |conn| {
        conn.execute(
            "INSERT INTO track (user_id, title, stored_name, size, content_type, uploaded_at)
             VALUES (?1, 'full', 'existing.wav', ?2, 'audio/wav', 0)",
            (user_id, music::MAX_LIBRARY_BYTES),
        )
        .map_err(db::failure)?;
        Ok(())
    })
    .await;

    // Not audio: the old code would answer 400 after writing and decoding it, so a 507 here
    // proves the quota check happened before the body was processed.
    let reply = common::upload(&test, &token, "file", "new.wav", &common::not_audio()).await;
    assert_eq!(reply.status, StatusCode::INSUFFICIENT_STORAGE, "upload to a full account -> {} ({})", reply.status, reply.body);
    let left: Vec<_> = std::fs::read_dir(&test.library)
        .expect("read the library folder")
        .map(|entry| entry.expect("a folder entry").file_name())
        .collect();
    assert!(left.is_empty(), "a refused upload left files behind: {left:?}");
}

// Both caps are answered with a 507 and a sentence that says what to do; the test is here
// because reaching them through the API would need four gigabytes.
#[tokio::test]
async fn a_full_library_is_answered_as_the_docs_say() {
    for (failure, message) in [
        (
            saphire_server::respond::Failure::QuotaAccount,
            "this account's library is full: delete one of your uploads or ask an admin to free space",
        ),
        (
            saphire_server::respond::Failure::QuotaServer,
            "the server's library is full: an admin has to free space before more songs can be uploaded",
        ),
    ] {
        let reply = saphire_server::respond::answer(&failure, "");
        assert_eq!(reply.status(), StatusCode::INSUFFICIENT_STORAGE, "quota answer -> {}", reply.status());

        let body = reply.into_body().collect().await.expect("read the body").to_bytes();
        let body = String::from_utf8_lossy(&body);
        assert!(body.contains(message), "quota answer body: {body}");
    }
}

#[tokio::test]
async fn upload_is_rate_limited_per_address() {
    // A wide refill window on purpose: with a one second window the tokens between two requests
    // would depend on how fast this machine reads a 500 MiB body. A long window makes the test
    // measure the limit, not the machine.
    let mut limiters = app::test_limiters();
    limiters.upload = Arc::new(ratelimit::new(2, Duration::from_secs(60)));
    let test = common::setup_with(&limiters).await;
    let token = common::token(&test, "lukas", "valid-password").await;

    for upload in 1..=2 {
        let reply = common::upload(&test, &token, "file", "song.wav", &common::tiny_wav()).await;
        assert_eq!(reply.status, StatusCode::CREATED, "upload {upload} -> {} ({})", reply.status, reply.body);
    }

    let reply = common::upload(&test, &token, "file", "song.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::TOO_MANY_REQUESTS, "third upload -> {} ({})", reply.status, reply.body);
    common::check_retry_after(&reply, 60);

    // The upload bucket is its own: a full bucket answers before the token is looked up, so a
    // flood of anonymous uploads cannot starve the session checks.
    let reply = common::upload(&test, "", "file", "song.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::TOO_MANY_REQUESTS, "upload bucket must be separate -> {} ({})", reply.status, reply.body);
}

/// What the endpoint does with what a file says about itself. The title is what the file names
/// itself when its tags do; the name the client sent is the fallback, not the fallback for a file
/// that has tags. The values are read before anything is stored, so the answer and the row must
/// show the same ones.
#[tokio::test]
async fn upload_titles_a_file_by_its_tags_and_falls_back_to_the_name() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let reply = common::upload(&test, &token, "file", "Mein Song.mp3", &tagged_mp3()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "tagged upload -> {} ({})", reply.status, reply.body);

    let tagged = common::decode::<music::Track>(&reply.body);
    assert_eq!(tagged.title, "Neutrone (Remix)", "the answer does not show what the file says: {}", reply.body);
    assert_eq!(tagged.artist, "Kraftwerk", "the answer does not show what the file says: {}", reply.body);
    assert_eq!(tagged.album, "Trans Europa Express", "the answer does not show the album: {}", reply.body);
    assert_eq!(tagged.genre, "Elektronik", "the answer does not show the genre: {}", reply.body);
    assert_eq!(tagged.year, 1977, "the answer does not show the year: {}", reply.body);
    // Ten frames of 1152 samples at 32000 Hz.
    assert_eq!(tagged.duration_ms, 10 * 1152 * 1000 / 32000, "the answer does not show the length the frames give: {}", reply.body);

    // The row holds the same values the answer shows.
    let stored = common::run(&test, move |conn| music::get_by_id(conn, tagged.id)).await;
    assert_eq!(documented(&stored), documented(&tagged), "the row does not hold what the answer shows: {stored:?}");

    // An untagged file is measured but not named, so the name the client sent stays the title and
    // the artist stays empty. The same name is sent so the two paths are compared with each other
    // and not with two different files.
    let reply = common::upload(&test, &token, "file", "Mein Song.mp3", &audio_of(10)).await;
    assert_eq!(reply.status, StatusCode::CREATED, "untagged upload -> {} ({})", reply.status, reply.body);

    let plain = common::decode::<music::Track>(&reply.body);
    assert_eq!(plain.title, "Mein Song.mp3", "an untagged file is not titled by the name it was sent with: {}", reply.body);
    assert_eq!(plain.artist, "", "a file that does not name an artist must not report one: {}", reply.body);
    assert_eq!(plain.album, "", "a file that does not name an album must not report one: {}", reply.body);
    assert_eq!(plain.genre, "", "a file that does not name a genre must not report one: {}", reply.body);
    assert_eq!(plain.year, 0, "a file that does not name a year must not report one: {}", reply.body);
    assert_eq!(plain.duration_ms, 10 * 1152 * 1000 / 32000, "an untagged file is not measured: {}", reply.body);
}

/// Reading the shared library needs an account, with the same two 401 messages as
/// `GET /api/session`.
#[tokio::test]
async fn list_requires_auth() {
    let test = common::setup().await;

    let reply = common::get(&test, "/api/music", "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "anonymous list -> {} ({})", reply.status, reply.body);
    assert!(reply.body.contains("authorization header"), "missing header must use the missing-header message: {}", reply.body);

    let reply = common::get(&test, "/api/music", "not-a-known-token").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "unknown token -> {} ({})", reply.status, reply.body);
    assert!(reply.body.contains("session is not valid or expired"), "unknown token must use the session message: {}", reply.body);
}

#[tokio::test]
async fn list_answers_the_full_row_ordered_by_id() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    // An empty library answers [], not null.
    let reply = common::get(&test, "/api/music", &token).await;
    assert_eq!(reply.status, StatusCode::OK, "list -> {} ({})", reply.status, reply.body);
    assert_eq!(reply.body.trim(), "[]", "empty library answered {}, wanted []", reply.body);

    // Rows are inserted out of insertion order. This cannot prove the sort: for INTEGER PRIMARY
    // KEY the id is the rowid, so a plain scan already returns rows in id order. It is tested
    // because ORDER BY id is what the answer promises, and the promise must hold if the schema
    // ever changes.
    let user = common::run(&test, move |conn| user::get_by_username(conn, "lukas")).await;
    let now = clock::unix_now();
    for id in [5, 2] {
        common::run(&test, move |conn| {
            conn.execute(
                "INSERT INTO track (id, user_id, title, artist, album, genre, year, stored_name, size, content_type, uploaded_at)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
                (
                    id,
                    user.id,
                    format!("song-{id}.wav"),
                    format!("artist-{id}"),
                    format!("album-{id}"),
                    format!("genre-{id}"),
                    1900 + id,
                    format!("file-{id}.wav"),
                    1,
                    "audio/wav",
                    now,
                ),
            )
            .map_err(db::failure)?;
            Ok(())
        })
        .await;
    }

    let reply = common::get(&test, "/api/music", &token).await;
    assert_eq!(reply.status, StatusCode::OK, "list -> {} ({})", reply.status, reply.body);

    let entries = common::json(&reply.body).as_array().expect("the answer is a list").clone();
    assert_eq!(entries.len(), 2, "list has {} entries, wanted 2 ({})", entries.len(), reply.body);
    assert_eq!(entries[0]["id"].as_i64(), Some(2), "the list is not ordered by id: {}", reply.body);
    assert_eq!(entries[1]["id"].as_i64(), Some(5), "the list is not ordered by id: {}", reply.body);
    assert_eq!(entries[0]["title"].as_str(), Some("song-2.wav"), "the titles do not match the ids: {}", reply.body);
    assert_eq!(entries[1]["title"].as_str(), Some("song-5.wav"), "the titles do not match the ids: {}", reply.body);

    // Every row is the full track as the upload answer shows it, including who added it: the
    // library is shared, so a bare user id would show nothing. Distinct album and genre values
    // prove the two columns are read under the names they are stored in, not only that both are
    // present.
    for (entry, id) in entries.iter().zip([2, 5]) {
        let object = entry.as_object().expect("an entry is an object");
        assert_eq!(object.len(), 13, "an entry does not carry the documented row: {entry}");
        assert_eq!(entry["uploaded_by"].as_str(), Some("lukas"), "an entry does not name who added it: {entry}");
        assert_eq!(entry["artist"].as_str(), Some(format!("artist-{id}").as_str()), "an entry lost its artist: {entry}");
        assert_eq!(entry["album"].as_str(), Some(format!("album-{id}").as_str()), "an entry lost its album: {entry}");
        assert_eq!(entry["genre"].as_str(), Some(format!("genre-{id}").as_str()), "an entry lost its genre: {entry}");
        assert_eq!(entry["year"].as_i64(), Some(1900 + id), "an entry lost its year: {entry}");
        assert_eq!(entry["duration_ms"].as_i64(), Some(0), "an entry without a length does not read as 0: {entry}");
        assert_eq!(entry["waveform"].as_array().map(Vec::len), Some(0), "a row with no decoded audio has bars: {entry}");
    }
}

/// A single lookup and the list read the same columns, so the two answers cannot disagree about
/// what a row contains. The client reads the answer; `get_by_id` is the lookup the stream endpoint
/// uses, and `user_id` only exists in that one — the answer shows the name it joined.
#[tokio::test]
async fn a_single_lookup_and_the_list_read_the_same_columns() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let uploaded = common::upload(&test, &token, "file", "mein lied.wav", &common::tiny_wav()).await;
    assert_eq!(uploaded.status, StatusCode::CREATED, "upload -> {} ({})", uploaded.status, uploaded.body);
    let from_answer = common::decode::<music::Track>(&uploaded.body);

    let list = common::get(&test, "/api/music", &token).await;
    assert_eq!(list.status, StatusCode::OK, "list -> {} ({})", list.status, list.body);
    let entries = common::decode::<Vec<music::Track>>(&list.body);
    assert_eq!(entries.len(), 1, "the list does not answer the row the upload created: {}", list.body);
    assert_eq!(documented(&entries[0]), documented(&from_answer), "the list answers other fields than the upload answer");

    let from_row = common::run(&test, move |conn| music::get_by_id(conn, from_answer.id)).await;
    assert_eq!(documented(&entries[0]), documented(&from_row), "the list and a single lookup disagree about the same row");
    assert!(from_row.user_id > 0, "the row does not record who uploaded the song");
}

/// What a player asks for: one part of the file, with the headers that say which part. A range
/// does not turn this endpoint into a whole-file read.
#[tokio::test]
async fn stream_answers_one_part_of_the_file_with_range_headers() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let big = big_wav();
    let reply = common::upload(&test, &token, "file", "song.wav", &big).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    let id = track["id"].as_i64().expect("the answer has an id");
    let stored = track["stored_name"].as_str().expect("the answer has a stored_name").to_string();
    let size = big.len();

    // Without a Range the whole file is still sent, and the caller is told it can ask for parts.
    // The download name is the stored name, which is what the upload answer reported.
    let whole = read_stream(&test, &format!("/api/music/{id}"), &token).await;
    assert_eq!(whole.status, StatusCode::OK, "whole file -> {}", whole.status);
    assert_eq!(whole.body, big, "the whole file was not sent, only {} bytes", whole.body.len());
    assert_eq!(header_value(&whole.headers, "accept-ranges"), "bytes", "a player needs to know the file can be read in parts");
    assert_eq!(
        header_value(&whole.headers, "content-disposition"),
        format!("inline; filename=\"{stored}\""),
        "Content-Disposition names something other than the file in the library folder",
    );

    // The first bytes, the part from an offset to the end, and the last bytes.
    let last = size - 1;
    let suffix_start = size - 4;
    for (range, wanted, content_range) in [
        ("bytes=0-3", big[..4].to_vec(), format!("bytes 0-3/{size}")),
        ("bytes=100-", big[100..].to_vec(), format!("bytes 100-{last}/{size}")),
        ("bytes=-4", big[suffix_start..].to_vec(), format!("bytes {suffix_start}-{last}/{size}")),
    ] {
        let part = read_range(&test, &format!("/api/music/{id}"), &token, range).await;
        assert_eq!(part.status, StatusCode::PARTIAL_CONTENT, "{range} -> {}, wanted 206", part.status);
        assert_eq!(part.body, wanted, "{range} sent {} bytes, wanted {}", part.body.len(), wanted.len());

        // A part is still an answer with the same headers, so the player is told what it got.
        assert_eq!(header_value(&part.headers, "accept-ranges"), "bytes", "{range} -> the caller must still be told that parts are possible");
        assert_eq!(
            header_value(&part.headers, "content-disposition"),
            format!("inline; filename=\"{stored}\""),
            "{range} -> Content-Disposition must name the file inside the library folder",
        );

        let answer_range = header_value(&part.headers, "content-range");
        assert_eq!(answer_range, content_range, "{range} answered Content-Range {answer_range}");

        let answer_length = header_value(&part.headers, "content-length");
        assert_eq!(answer_length, wanted.len().to_string(), "{range} answered Content-Length {answer_length}, wanted the length of the part");
    }

    // A range that ends at the last byte is the whole file, and it is served rather than refused:
    // the refusal rule is about a range that names nothing inside the file, not about a range that
    // happens to cover all of it.
    let whole = read_range(&test, &format!("/api/music/{id}"), &token, &format!("bytes=0-{last}")).await;
    assert_eq!(whole.status, StatusCode::PARTIAL_CONTENT, "the range that ends at the last byte was refused");
    assert_eq!(whole.body, big, "the range that ends at the last byte sent {} bytes, wanted the whole file", whole.body.len());

    // A range that spans more than one chunk still leaves piece by piece, which is why a player
    // can start playing before the end of the file is read.
    let part = read_range(&test, &format!("/api/music/{id}"), &token, "bytes=100-").await;
    assert!(
        part.pieces.len() >= 2,
        "a range over several chunks was sent in {} piece(s), not in chunks",
        part.pieces.len(),
    );
    for (number, piece) in part.pieces.iter().enumerate() {
        assert!(*piece > 0, "piece {number} added no bytes: {:?}", part.pieces);
        assert!(*piece <= music::CHUNK_BYTES, "piece {} sent {} bytes, more than the chunk size", number + 1, piece);
    }
}

/// A range that cannot be read as bytes, a list of ranges, or one that names nothing inside the
/// file. This is the one answer on this route that is not the JSON error shape, because the caller
/// here is a player and the error is about the transport.
///
/// The rest are the bounds `api-docs.md` claims: a range outside the file, a list of ranges, a
/// start past the last byte, a suffix larger than the file, and ends past the last byte. They are
/// refused rather than clamped, which is the difference from RFC 9110 the docs name, so a player
/// that sends `bytes=0-2147483647` gets 416 here. A range that ends at the last byte is the whole
/// file and is served, so it is not in this list.
#[tokio::test]
async fn stream_refuses_ranges_that_are_not_inside_the_file() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let big = big_wav();
    let reply = common::upload(&test, &token, "file", "song.wav", &big).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    let id = track["id"].as_i64().expect("the answer has an id");
    let size = big.len();
    let auth = format!("Bearer {token}");

    for range in [
        "bytes=abc".to_string(),
        "bytes=99999-100000".to_string(),
        "bytes=0-1,4-5".to_string(),
        format!("bytes={size}-"),
        format!("bytes=-{}", size + 1),
        format!("bytes=0-{size}"),
        "bytes=0-2147483647".to_string(),
    ] {
        let reply = common::call(&test, "GET", &format!("/api/music/{id}"), b"", &[("authorization", auth.as_str()), ("range", range.as_str())]).await;
        assert_eq!(reply.status, StatusCode::RANGE_NOT_SATISFIABLE, "{range} -> {}, wanted 416 ({})", reply.status, reply.body);

        let content_type = common::header(&reply, "content-type");
        assert!(content_type.starts_with("text/plain"), "{range} answered {content_type}, but api-docs.md says plain text");

        let content_range = common::header(&reply, "content-range");
        assert_eq!(content_range, format!("bytes */{size}"), "{range} answered Content-Range {content_range}, which does not name the whole size");

        // The plain text body is what api-docs.md documents for this one answer, so the JSON
        // error shape must not appear here.
        assert_eq!(reply.body, "invalid range", "{range} answered {}, wanted the documented plain text", reply.body);
    }
}

/// A file of 0 bytes has no part inside it, so no range can name bytes in it. `api-docs.md` does
/// not document an answer for a 0-byte file, because the upload endpoint refuses an empty file — a
/// row like that only exists when it is inserted directly — so the rule is checked where the code
/// decides it. The range is `i64` because the length of such a file is 0: with an unsigned
/// inclusive end the answer would claim 1 byte for a file that has none.
#[test]
fn no_range_can_be_read_from_an_empty_file() {
    for range in ["bytes=0-3", "bytes=0-", "bytes=-1", "bytes=0-0"] {
        assert_eq!(music::parse_byte_range(range, 0), None, "{range} names bytes that are not in an empty file");
    }
}

/// A table created before the metadata columns existed is not changed by `CREATE TABLE IF NOT
/// EXISTS`, so the columns have to be added for an existing `saphire.db`.
#[tokio::test]
async fn ensure_columns_adds_the_missing_columns_to_an_old_track_table() {
    let test = common::setup().await;

    common::run(&test, |conn| {
        conn.execute("DROP TABLE track", ()).map_err(db::failure)?;
        conn.execute(
            "CREATE TABLE track (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL REFERENCES user(id),
                title TEXT NOT NULL,
                stored_name TEXT NOT NULL UNIQUE,
                size INTEGER NOT NULL,
                content_type TEXT NOT NULL,
                uploaded_at INTEGER NOT NULL
            )",
            (),
        )
        .map_err(db::failure)?;
        Ok(())
    })
    .await;

    // An old row must survive and read as an untagged file, not fail. The id comes from the insert,
    // not from the assumption that both rows happened to be the first ones.
    let track_id = common::run(&test, |conn| {
        conn.execute("INSERT INTO user (username, password_hash) VALUES (?1, ?2)", ("lukas", "not-a-bcrypt-hash"))
            .map_err(db::failure)?;
        let user_id = conn.last_insert_rowid();

        conn.execute(
            "INSERT INTO track (user_id, title, stored_name, size, content_type, uploaded_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            (user_id, "alt.mp3", "old", 1, "audio/mpeg", 0),
        )
        .map_err(db::failure)?;

        music::ensure_columns(conn).map_err(db::failure)?;
        Ok(conn.last_insert_rowid())
    })
    .await;

    let track = common::run(&test, move |conn| music::get_by_id(conn, track_id)).await;
    assert_eq!(track.artist, "", "an old row read as {track:?}, wanted the empty defaults");
    assert_eq!(track.album, "", "an old row read as {track:?}, wanted the empty defaults");
    assert_eq!(track.genre, "", "an old row read as {track:?}, wanted the empty defaults");
    assert_eq!(track.year, 0, "an old row read as {track:?}, wanted the empty defaults");
    assert_eq!(track.duration_ms, 0, "an old row read as {track:?}, wanted the empty defaults");
    assert!(track.waveform.is_empty(), "an old row read as {track:?}, wanted no waveform");

    // Running it again does not add a column twice, which is why it checks what is already there.
    common::run(&test, |conn| music::ensure_columns(conn).map_err(db::failure)).await;

    for column in ["artist", "album", "genre", "year", "duration_ms", "waveform"] {
        let times = common::run(&test, move |conn| {
            let times: i64 = conn
                .query_row("SELECT COUNT(*) FROM pragma_table_info('track') WHERE name = ?1", (column,), |row| row.get(0))
                .map_err(db::failure)?;
            Ok(times)
        })
        .await;

        assert_eq!(times, 1, "column {column} is present {times} times after the migration ran twice");
    }
}

/// The point of this endpoint: the file goes out piece by piece, so a player gets the beginning
/// of a song before the rest is read.
#[tokio::test]
async fn stream_sends_the_file_in_pieces() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let big = big_wav();
    let reply = common::upload(&test, &token, "file", "song.wav", &big).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    let id = track["id"].as_i64().expect("the answer has an id");

    let stream = read_stream(&test, &format!("/api/music/{id}"), &token).await;
    assert_eq!(stream.status, StatusCode::OK, "stream -> {}", stream.status);

    assert_eq!(header_value(&stream.headers, "content-type"), "audio/wav", "the stored content type must be the response content type");
    assert_eq!(
        header_value(&stream.headers, "content-length"),
        big.len().to_string(),
        "Content-Length {}, wanted {}",
        header_value(&stream.headers, "content-length"),
        big.len()
    );
    assert_eq!(
        header_value(&stream.headers, "x-content-type-options"),
        "nosniff",
        "the stream answer must carry nosniff like every other answer: {:?}",
        stream.headers
    );
    assert_eq!(stream.body, big, "streamed {} bytes, wanted {}", stream.body.len(), big.len());

    // The body must arrive as several pieces, each no larger than the chunk size, and the first
    // piece must be smaller than the whole file. The Go test measured the length present at each
    // flush; here the piece sizes are read directly, which is the same statement.
    assert!(stream.pieces.len() >= 2, "the body was sent in {} piece(s), not in chunks", stream.pieces.len());
    for (number, size) in stream.pieces.iter().enumerate() {
        assert!(*size > 0, "piece {number} added no bytes: {:?}", stream.pieces);
        assert!(
            *size <= music::CHUNK_BYTES,
            "piece {} sent {} bytes, more than the {} byte chunk size",
            number + 1,
            size,
            music::CHUNK_BYTES
        );
    }
    assert!(stream.pieces[0] < big.len(), "the whole file was sent at once, so nothing was streamed");

    // A file smaller than one chunk is still one piece, not zero.
    let small = common::upload(&test, &token, "file", "small.wav", &common::tiny_wav()).await;
    assert_eq!(small.status, StatusCode::CREATED, "small upload -> {} ({})", small.status, small.body);

    let small_json = common::json(&small.body);
    let small_id = small_json["id"].as_i64().expect("the answer has an id");

    let small_stream = read_stream(&test, &format!("/api/music/{small_id}"), &token).await;
    assert_eq!(small_stream.pieces.len(), 1, "a small file was sent in {} piece(s), wanted one", small_stream.pieces.len());
}

/// The browser player cannot set an Authorization header on its audio element. A login also
/// returns a stream token, and only the stream endpoint accepts it from the query.
#[tokio::test]
async fn a_stream_token_plays_a_song_without_a_session_header() {
    let test = common::setup().await;

    let reply = common::post(&test, "/api/register", r#"{"username": "lukas", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::CREATED, "register -> {} ({})", reply.status, reply.body);
    let reply = common::post(&test, "/api/login", r#"{"username": "lukas", "password": "valid-password"}"#, "").await;
    assert_eq!(reply.status, StatusCode::OK, "login -> {} ({})", reply.status, reply.body);

    let login = common::json(&reply.body);
    let session_token = login["token"].as_str().expect("the answer has a token").to_string();
    let stream_token = login["stream_token"].as_str().expect("the answer has a stream token").to_string();
    assert!(
        stream_token.len() == 64 && stream_token.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f')),
        "stream token is not 64 hex characters: {stream_token}",
    );
    assert_ne!(stream_token, session_token, "the stream token must not be the session token");

    let reply = common::upload(&test, &session_token, "file", "song.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload -> {} ({})", reply.status, reply.body);
    let track = common::json(&reply.body);
    let id = track["id"].as_i64().expect("the answer has an id");

    // No Authorization header at all: the query token is the whole credential.
    let stream = read_stream(&test, &format!("/api/music/{id}?token={stream_token}"), "").await;
    assert_eq!(stream.status, StatusCode::OK, "stream with a query token -> {}", stream.status);
    assert_eq!(stream.body, common::tiny_wav(), "the query token did not deliver the file");
    assert_eq!(header_value(&stream.headers, "content-type"), "audio/wav");

    // A session token is not a stream token, even though both are 64 hex characters.
    let stream = read_stream(&test, &format!("/api/music/{id}?token={session_token}"), "").await;
    assert_eq!(stream.status, StatusCode::UNAUTHORIZED, "a session token in the query was accepted");

    // A token that is not a stream token is refused like an expired session.
    let reply = read_stream(&test, &format!("/api/music/{id}?token={}", "0".repeat(64)), "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "unknown query token -> {}", reply.status);
    assert!(
        String::from_utf8_lossy(&reply.body).contains("session is not valid or expired"),
        "unknown query token did not answer with the session message",
    );

    // A stale URL token must not take a valid session header down with it.
    let stream = read_stream(&test, &format!("/api/music/{id}?token={}", "0".repeat(64)), &session_token).await;
    assert_eq!(stream.status, StatusCode::OK, "a valid header with a stale query token was refused");

    // The stream token grants audio only: the session endpoint still wants its own header.
    let reply = common::get(&test, &format!("/api/session?token={stream_token}"), "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "stream token on /api/session -> {} ({})", reply.status, reply.body);
    assert!(reply.body.contains("authorization header"), "the stream token must not replace the session header: {}", reply.body);

    // An expired stream token is refused and dropped, like an expired session.
    let user_id = common::run(&test, |conn| user::get_by_username(conn, "lukas")).await.id;
    let now = clock::unix_now();
    let expired_token = "e".repeat(64);
    let token_hash = session::hash_token(&expired_token);
    common::run(&test, move |conn| {
        conn.execute(
            "INSERT INTO stream_session (token_hash, user_id, session_hash, expires_at) VALUES (?1, ?2, ?3, ?4)",
            (&token_hash, user_id, "some-session-hash", now - 1),
        )
        .map_err(db::failure)?;
        Ok(())
    })
    .await;

    let reply = read_stream(&test, &format!("/api/music/{id}?token={expired_token}"), "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "expired query token -> {}", reply.status);

    // A stream row from an older schema (no session link) must not bypass logout revocation;
    // it is refused and dropped as well.
    let legacy_token = "d".repeat(64);
    let legacy_hash = session::hash_token(&legacy_token);
    common::run(&test, move |conn| {
        conn.execute(
            "INSERT INTO stream_session (token_hash, user_id, expires_at) VALUES (?1, ?2, ?3)",
            (&legacy_hash, user_id, now + 3600),
        )
        .map_err(db::failure)?;
        Ok(())
    })
    .await;
    let reply = read_stream(&test, &format!("/api/music/{id}?token={legacy_token}"), "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "legacy stream token without session link -> {}", reply.status);
    assert_eq!(common::count(&test, "stream_session").await, 1, "expired or legacy stream tokens were not dropped");
}

/// The answers before the first byte, which are the only ones that can still use the JSON error
/// shape.
#[tokio::test]
async fn stream_rejects_bad_requests() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;

    let reply = common::upload(&test, &token, "file", "song.wav", &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload -> {} ({})", reply.status, reply.body);

    let track = common::json(&reply.body);
    let id = track["id"].as_i64().expect("the answer has an id");
    let stored = track["stored_name"].as_str().expect("the answer has a stored_name").to_string();

    let cases = [
        ("no header", "/api/music/1", "", StatusCode::UNAUTHORIZED, "authorization header"),
        ("unknown token", "/api/music/1", "not-a-known-token", StatusCode::UNAUTHORIZED, "session is not valid or expired"),
        ("id is not a number", "/api/music/abc", token.as_str(), StatusCode::BAD_REQUEST, "the song id must be a positive number"),
        ("id is negative", "/api/music/-1", token.as_str(), StatusCode::BAD_REQUEST, "the song id must be a positive number"),
        ("id is zero", "/api/music/0", token.as_str(), StatusCode::BAD_REQUEST, "the song id must be a positive number"),
        ("id has leading zeros", "/api/music/0004", token.as_str(), StatusCode::BAD_REQUEST, "the song id must be a positive number"),
        ("id has a plus sign", "/api/music/+4", token.as_str(), StatusCode::BAD_REQUEST, "the song id must be a positive number"),
        ("id is digits but too large", "/api/music/9223372036854775808", token.as_str(), StatusCode::BAD_REQUEST, "the song id is too large"),
        ("id is not in the library", "/api/music/999", token.as_str(), StatusCode::NOT_FOUND, "song is not in the library"),
    ];

    for (name, path, caller, want, message) in cases {
        let reply = common::get(&test, path, caller).await;
        assert_eq!(reply.status, want, "{name} -> {} ({}), wanted {} with {message:?}", reply.status, reply.body, want);
        assert!(reply.body.contains(message), "{name} -> {} ({}), wanted the message {message:?}", reply.status, reply.body);
    }

    // A row whose file is gone is a broken library: the song is listed but cannot be played, and
    // the answer must say which.
    std::fs::remove_file(test.library.join(&stored)).expect("remove the file");
    let reply = common::get(&test, &format!("/api/music/{id}"), &token).await;
    assert_eq!(reply.status, StatusCode::NOT_FOUND, "row with a missing file -> {} ({})", reply.status, reply.body);
    assert!(
        reply.body.contains("is not in the library folder"),
        "row with a missing file -> {}, wanted 404 naming the missing file ({})",
        reply.status,
        reply.body
    );
}

/// The two read buckets are separate: a client that polls the list cannot starve playback, and a
/// player that opens several songs cannot starve the list. A shared instance would fail here, so
/// each direction needs its own wiring.
#[tokio::test]
async fn stream_and_list_have_their_own_buckets() {
    // A wide refill window on purpose: reading a file and hashing a token take noticeable time,
    // so with a one second window the tokens between two requests would depend on how fast this
    // machine is. A long window makes the test measure the limit, not the machine.
    let mut stream_full = app::test_limiters();
    stream_full.stream = Arc::new(ratelimit::new(2, Duration::from_secs(60)));
    let test = common::setup_with(&stream_full).await;
    let token = common::token(&test, "lukas", "valid-password").await;

    // A full stream bucket must not stop the list.
    for request in 1..=2 {
        let reply = common::get(&test, "/api/music/1", &token).await;
        assert_eq!(reply.status, StatusCode::NOT_FOUND, "stream {request} -> {}, wanted the 404 for an empty library ({})", reply.status, reply.body);
    }

    let reply = common::get(&test, "/api/music/1", &token).await;
    assert_eq!(reply.status, StatusCode::TOO_MANY_REQUESTS, "third stream -> {} ({})", reply.status, reply.body);
    assert!(reply.body.contains("too many requests from this address"), "third stream -> {} ({})", reply.status, reply.body);
    common::check_retry_after(&reply, 60);

    let reply = common::get(&test, "/api/music", &token).await;
    assert_eq!(reply.status, StatusCode::OK, "a full stream bucket stopped the list -> {} ({})", reply.status, reply.body);

    // The other way round: a full list bucket must not stop playback.
    let mut list_full = app::test_limiters();
    list_full.library = Arc::new(ratelimit::new(2, Duration::from_secs(60)));
    let test = common::setup_with(&list_full).await;
    let token = common::token(&test, "lukas", "valid-password").await;

    for request in 1..=3 {
        let reply = common::get(&test, "/api/music", &token).await;
        if request < 3 {
            assert_eq!(reply.status, StatusCode::OK, "list {request} -> {} ({})", reply.status, reply.body);
        } else {
            assert_eq!(reply.status, StatusCode::TOO_MANY_REQUESTS, "third list -> {} ({})", reply.status, reply.body);
        }
    }

    let reply = common::get(&test, "/api/music/1", &token).await;
    assert_eq!(reply.status, StatusCode::NOT_FOUND, "a full list bucket stopped playback -> {} ({})", reply.status, reply.body);
}

async fn upload_song(test: &common::Test, token: &str, name: &str) -> i64 {
    let reply = common::upload(test, token, "file", name, &common::tiny_wav()).await;
    assert_eq!(reply.status, StatusCode::CREATED, "upload {name} -> {} ({})", reply.status, reply.body);
    common::json(&reply.body)["id"].as_i64().expect("song id")
}

#[tokio::test]
async fn search_is_server_side_escaped_and_paginated() {
    let test = common::setup().await;
    let token = common::token(&test, "lukas", "valid-password").await;
    for name in ["alpha.wav", "beta.wav", "gamma.wav", "100%.wav"] {
        upload_song(&test, &token, name).await;
    }

    let reply = common::get(&test, "/api/music/search?q=ALPHA", &token).await;
    assert_eq!(reply.status, StatusCode::OK, "search -> {} ({})", reply.status, reply.body);
    let result = common::json(&reply.body);
    assert_eq!(result["total"].as_i64(), Some(1), "case-insensitive search: {result}");
    assert_eq!(result["items"][0]["title"].as_str(), Some("alpha.wav"));

    // A percent in the query is data, not a wildcard that matches every song.
    let reply = common::get(&test, "/api/music/search?q=%25", &token).await;
    assert_eq!(reply.status, StatusCode::OK, "escaped search -> {} ({})", reply.status, reply.body);
    let result = common::json(&reply.body);
    assert_eq!(result["total"].as_i64(), Some(1), "percent was not escaped: {result}");
    assert_eq!(result["items"][0]["title"].as_str(), Some("100%.wav"));

    let reply = common::get(&test, "/api/music/search?q=.wav&limit=2&offset=1", &token).await;
    assert_eq!(reply.status, StatusCode::OK, "page -> {} ({})", reply.status, reply.body);
    let result = common::json(&reply.body);
    assert_eq!(result["total"].as_i64(), Some(4));
    assert_eq!(result["limit"].as_i64(), Some(2));
    assert_eq!(result["offset"].as_i64(), Some(1));
    assert_eq!(result["items"].as_array().expect("items").len(), 2);

    let reply = common::get(&test, "/api/music/search?q=.wav&offset=99", &token).await;
    assert_eq!(reply.status, StatusCode::OK);
    let result = common::json(&reply.body);
    assert_eq!(result["total"].as_i64(), Some(4));
    assert!(result["items"].as_array().expect("items").is_empty(), "offset past total returned rows");

    for path in ["/api/music/search?q=_", "/api/music/search?q=%5C"] {
        let reply = common::get(&test, path, &token).await;
        assert_eq!(reply.status, StatusCode::OK, "literal wildcard search -> {} ({})", reply.status, reply.body);
        assert_eq!(common::json(&reply.body)["total"].as_i64(), Some(0), "wildcard was not literal: {path}");
    }

    for path in [
        "/api/music/search?q=",
        "/api/music/search?q=alpha&limit=0",
        "/api/music/search?q=alpha&limit=101",
        "/api/music/search?q=alpha&offset=-1",
    ] {
        let reply = common::get(&test, path, &token).await;
        assert_eq!(reply.status, StatusCode::BAD_REQUEST, "{path} -> {} ({})", reply.status, reply.body);
    }
    let reply = common::get(&test, "/api/music/search?q=alpha", "").await;
    assert_eq!(reply.status, StatusCode::UNAUTHORIZED, "anonymous search -> {} ({})", reply.status, reply.body);
}

#[tokio::test]
async fn library_changes_enforce_permissions_and_clean_references() {
    let test = common::setup().await;
    let lukas = common::token(&test, "lukas", "valid-password").await;
    let nina = common::token(&test, "nina", "valid-password").await;
    let first = upload_song(&test, &lukas, "first.wav").await;
    let second = upload_song(&test, &nina, "second.wav").await;

    let reply = common::patch(&test, &format!("/api/music/{first}"), r#"{"title":"no"}"#, &nina).await;
    assert_eq!(reply.status, StatusCode::FORBIDDEN, "other uploader edit -> {} ({})", reply.status, reply.body);
    let reply = common::delete(&test, &format!("/api/music/{first}"), &nina).await;
    assert_eq!(reply.status, StatusCode::FORBIDDEN, "other uploader delete -> {} ({})", reply.status, reply.body);

    // The first account is an administrator and may manage another user's song.
    let reply = common::patch(
        &test,
        &format!("/api/music/{second}"),
        r#"{"title":"Renamed","artist":"Artist","album":"Album","genre":"Genre","year":2024}"#,
        &lukas,
    )
    .await;
    assert_eq!(reply.status, StatusCode::OK, "admin edit -> {} ({})", reply.status, reply.body);
    let updated = common::json(&reply.body);
    assert_eq!(updated["title"].as_str(), Some("Renamed"));
    assert_eq!(updated["artist"].as_str(), Some("Artist"));
    assert_eq!(updated["year"].as_i64(), Some(2024));
    let reply = common::patch(&test, &format!("/api/music/{second}"), r#"{"title":""}"#, &lukas).await;
    assert_eq!(reply.status, StatusCode::BAD_REQUEST, "empty title -> {} ({})", reply.status, reply.body);

    // Put both songs in a playlist and the queue, then remove the first one. The remaining
    // references must be renumbered instead of leaving position 2 behind.
    let reply = common::post(&test, "/api/playlists", r#"{"name":"Cleanup"}"#, &lukas).await;
    assert_eq!(reply.status, StatusCode::CREATED, "playlist -> {} ({})", reply.status, reply.body);
    let playlist = common::json(&reply.body)["id"].as_i64().expect("playlist id");
    for id in [first, second] {
        let reply = common::post(
            &test,
            &format!("/api/playlists/{playlist}/songs"),
            &format!(r#"{{"track_id":{id}}}"#),
            &lukas,
        )
        .await;
        assert_eq!(reply.status, StatusCode::CREATED, "add song -> {} ({})", reply.status, reply.body);
    }
    let reply = common::post(&test, "/api/queue", r#"{"source":"library"}"#, &lukas).await;
    assert_eq!(reply.status, StatusCode::OK, "fill queue -> {} ({})", reply.status, reply.body);
    let reply = common::put(
        &test,
        &format!("/api/playback/progress/{first}"),
        r#"{"position_ms":10}"#,
        &lukas,
    )
    .await;
    assert_eq!(reply.status, StatusCode::OK, "save progress -> {} ({})", reply.status, reply.body);
    let first_name = common::run(&test, move |conn| music::get_by_id(conn, first)).await.stored_name;

    let reply = common::delete(&test, &format!("/api/music/{first}"), &lukas).await;
    assert_eq!(reply.status, StatusCode::NO_CONTENT, "delete -> {} ({})", reply.status, reply.body);
    assert!(!test.library.join(first_name).exists(), "the stored file was not removed");
    assert_eq!(common::count(&test, "playback_progress").await, 0);
    let reply = common::get(&test, &format!("/api/playlists/{playlist}"), &lukas).await;
    let detail = common::json(&reply.body);
    assert_eq!(detail["songs"].as_array().expect("songs").len(), 1, "playlist cleanup: {detail}");
    assert_eq!(detail["songs"][0]["position"].as_i64(), Some(1));
    assert_eq!(detail["songs"][0]["track_id"].as_i64(), Some(second));
    let reply = common::get(&test, "/api/queue", &lukas).await;
    let queue = common::json(&reply.body);
    assert_eq!(queue.as_array().expect("queue").len(), 1, "queue cleanup: {queue}");
    assert_eq!(queue[0]["position"].as_i64(), Some(1));
    assert_eq!(queue[0]["track_id"].as_i64(), Some(second));
}

#[tokio::test]
async fn an_admin_can_delete_another_users_song() {
    let test = common::setup().await;
    let admin = common::token(&test, "lukas", "valid-password").await;
    let ordinary = common::token(&test, "nina", "valid-password").await;
    let id = upload_song(&test, &ordinary, "owned-by-nina.wav").await;
    let reply = common::delete(&test, &format!("/api/music/{id}"), &admin).await;
    assert_eq!(reply.status, StatusCode::NO_CONTENT, "admin delete -> {} ({})", reply.status, reply.body);
}
