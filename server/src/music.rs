use std::io;
use std::sync::{Arc, LazyLock};

use tokio::sync::Semaphore;

use axum::body::{Body, Bytes};
use axum::extract::{Request, State};
use axum::http::StatusCode;
use axum::response::Response;
use axum::routing::{get, post};
use axum::Router;
use futures_util::stream::{self, Stream};
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncReadExt, AsyncSeekExt};
use tokio_rusqlite::rusqlite;

use crate::{clock, db, hex, metadata, pathvalue, ratelimit, respond, respond::Failure, sanitize, session, state::AppState};

/// The largest file one upload may store. It is the file's size, not the body's: the framing
/// around it has its own allowance ([`UPLOAD_FRAMING_SLACK`]).
///
/// The bytes go to disk while they arrive, so this is not the memory an upload costs. 100 MiB
/// covers a long lossless song; the quotas below keep many of them from filling the disk.
pub const MAX_UPLOAD_BYTES: usize = 100 << 20;

/// How much the multipart framing may add on top of the file limit: boundary lines and part
/// headers. A file of exactly `MAX_UPLOAD_BYTES` must still be accepted.
pub const UPLOAD_FRAMING_SLACK: u64 = 64 << 10;

/// How much of an upload the sniffer reads. Enough for every signature and a tag header, and
/// small enough that it costs nothing to keep while the rest goes to disk.
pub const MAX_SNIFF_PREFIX: usize = 64 << 10;

/// What one account may store in the shared library. The library belongs to the server, not to
/// a user, so without a cap a single account could fill the disk; the cap is per uploader, not
/// per folder, so one person cannot take the space of everyone else.
pub const MAX_LIBRARY_BYTES: i64 = 4 << 30;

/// What the whole library may hold. A per-account cap alone still lets many accounts add up to
/// more than the disk has, and a full disk takes the database down with it. This is the last
/// line: uploading stops with a message instead of the server failing.
pub const MAX_LIBRARY_TOTAL_BYTES: i64 = 20 << 30;

static UPLOAD_SLOTS: LazyLock<Semaphore> = LazyLock::new(|| Semaphore::new(MAX_CONCURRENT_UPLOADS));

/// How long a request may wait for the one upload slot before it is asked to retry.
pub const UPLOAD_SLOT_WAIT_SECONDS: u64 = 30;

/// How long an upload may take to arrive. A 100 MiB song on a slow line needs minutes, but a
/// connection that is only kept open must not live forever.
pub const UPLOAD_TIMEOUT_SECONDS: u64 = 300;

/// How many uploads one server handles at a time. Each one holds its file in memory, so this is
/// what keeps a burst of parallel uploads from adding up to more memory than the machine has.
pub const MAX_CONCURRENT_UPLOADS: usize = 1;

pub const MAX_TITLE_LEN: usize = 200;

/// How much of a file goes out at a time. Small enough that a player starts playing before
/// the whole file is read, large enough that a long song is not sent in tiny pieces.
pub const CHUNK_BYTES: usize = 32 << 10;

/// Audio extensions the server does not list with a type, but which are still audio by name.
/// Their file is stored as `audio/<extension>`, because a player that asks for it expects an
/// audio type and not an opaque download. A suffix that is not here (`.html`, `.svg`, `.exe`)
/// is never allowed to name a content type — see `detect_audio_type`.
pub const AUDIO_NAME_EXTENSIONS: [&str; 25] = [
    ".aiff", ".aif", ".aifc", ".wma", ".amr", ".awb", ".mid", ".midi", ".mka", ".ape", ".wv",
    ".mpc", ".tta", ".dts", ".ac3", ".eac3", ".mp2", ".spx", ".oga", ".alac", ".au", ".snd",
    ".caf", ".ra", ".rm",
];

/// The audio formats whose extension alone names their content type, for the files whose bytes
/// say nothing (most containers have no signature the sniffer can read). Any other audio file is
/// still accepted — see `detect_audio_type`.
pub const AUDIO_EXTENSIONS: [(&str, &str); 7] = [
    (".mp3", "audio/mpeg"),
    (".wav", "audio/wav"),
    (".m4a", "audio/mp4"),
    (".ogg", "audio/ogg"),
    (".opus", "audio/ogg"),
    (".flac", "audio/flac"),
    (".aac", "audio/aac"),
];

/// A row of the "track" table: one song in the shared library. The library folder belongs to
/// the server, not to a user, so a row stores who uploaded it and under which name the file
/// lives. `uploaded_by` is not a column; it is filled for the answer so the shared library
/// shows a name instead of a bare user id.
///
/// `artist`, `album`, `genre`, `year` and `duration_ms` are what the file itself said (see
/// `metadata`). A file that does not say them stays empty or zero, and the client filters and
/// shows them as "Unbekannt". Field order is the order `api-docs.md` documents, so the answer
/// and the documentation read the same.
#[derive(Debug, PartialEq, Serialize, Deserialize)]
pub struct Track {
    pub id: i64,
    #[serde(skip)]
    pub user_id: i64,
    pub uploaded_by: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub genre: String,
    /// 0 when the tags name no year.
    pub year: i64,
    pub duration_ms: i64,
    /// The song's shape as [`metadata::WAVEFORM_BARS`] peaks, empty when the file could not be
    /// decoded. The player draws it behind the seek bar.
    #[serde(default)]
    pub waveform: Vec<u8>,
    pub stored_name: String,
    pub size: i64,
    pub content_type: String,
    pub uploaded_at: i64,
}

/// The columns a track is read with, in the order `scan_track` expects. The uploader is joined
/// from the user table because the library answer shows a name, not a bare id.
const TRACK_COLUMNS: &str = "track.id, track.user_id, track.title, track.artist, track.album, \
    track.genre, track.year, track.duration_ms, track.waveform, track.stored_name, track.size, \
    track.content_type, track.uploaded_at, user.username";

/// Reads one row into a track. A single lookup and a list both use this, so they cannot
/// disagree about what a row contains.
fn scan_track(row: &rusqlite::Row<'_>) -> rusqlite::Result<Track> {
    Ok(Track {
        id: row.get(0)?,
        user_id: row.get(1)?,
        title: row.get(2)?,
        artist: row.get(3)?,
        album: row.get(4)?,
        genre: row.get(5)?,
        year: row.get(6)?,
        duration_ms: row.get(7)?,
        waveform: row.get(8)?,
        stored_name: row.get(9)?,
        size: row.get(10)?,
        content_type: row.get(11)?,
        uploaded_at: row.get(12)?,
        uploaded_by: row.get(13)?,
    })
}

pub fn ensure_table(conn: &rusqlite::Connection) -> rusqlite::Result<()> {
    conn.execute(
        "CREATE TABLE IF NOT EXISTS track (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL REFERENCES user(id),
            title TEXT NOT NULL,
            artist TEXT NOT NULL DEFAULT '',
            album TEXT NOT NULL DEFAULT '',
            genre TEXT NOT NULL DEFAULT '',
            year INTEGER NOT NULL DEFAULT 0,
            duration_ms INTEGER NOT NULL DEFAULT 0,
            waveform BLOB NOT NULL DEFAULT X'',
            stored_name TEXT UNIQUE NOT NULL,
            size INTEGER NOT NULL,
            content_type TEXT NOT NULL,
            uploaded_at INTEGER NOT NULL
        )",
        (),
    )?;
    ensure_columns(conn)
}

/// Adds the metadata columns to a table that was created before they existed: `CREATE TABLE IF
/// NOT EXISTS` never changes a table that is already there, so an existing `saphire.db` needs
/// each missing column on its own. Existing rows get the default, which is what an untagged
/// file has anyway.
///
/// The column names here are fixed literals, not user input, so building the statement is safe
/// even though every other query in this server is parameterized. `ALTER TABLE` has no
/// `IF NOT EXISTS`, so only the columns that are missing are added.
pub fn ensure_columns(conn: &rusqlite::Connection) -> rusqlite::Result<()> {
    let mut statement = conn.prepare("PRAGMA table_info(track)")?;
    let names = statement.query_map((), |row| row.get::<_, String>(1))?;

    let mut have: Vec<String> = Vec::new();
    for name in names {
        have.push(name?);
    }

    for (name, definition) in [
        ("artist", "artist TEXT NOT NULL DEFAULT ''"),
        ("album", "album TEXT NOT NULL DEFAULT ''"),
        ("genre", "genre TEXT NOT NULL DEFAULT ''"),
        ("year", "year INTEGER NOT NULL DEFAULT 0"),
        ("duration_ms", "duration_ms INTEGER NOT NULL DEFAULT 0"),
        ("waveform", "waveform BLOB NOT NULL DEFAULT X''"),
    ] {
        if have.iter().any(|column| column == name) {
            continue;
        }
        conn.execute(&format!("ALTER TABLE track ADD COLUMN {definition}"), ())?;
    }

    Ok(())
}

/// Creates the shared music library folder and returns its path. Every uploaded song is saved
/// there, so the library is the same for all users.
pub fn library_path() -> String {
    match std::env::var("SAPHIRE_LIBRARY_PATH") {
        Ok(path) if !path.is_empty() => path,
        _ => "library".to_string(),
    }
}

/// Creates the folder songs are stored in. The folder is taken as an argument so a test can
/// check that it is created without changing the environment of the whole process.
pub fn open_library_in(dir: &str) -> Result<String, Failure> {
    std::fs::create_dir_all(dir).map_err(|error| Failure::Db(error.to_string()))?;
    Ok(dir.to_string())
}

pub fn open_library() -> Result<String, Failure> {
    open_library_in(&library_path())
}

pub fn insert(conn: &rusqlite::Connection, track: &mut Track) -> Result<(), Failure> {
    conn.execute(
        "INSERT INTO track (user_id, title, artist, album, genre, year, duration_ms, waveform, stored_name, size, content_type, uploaded_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)",
        (
            track.user_id,
            &track.title,
            &track.artist,
            &track.album,
            &track.genre,
            track.year,
            track.duration_ms,
            &track.waveform,
            &track.stored_name,
            track.size,
            &track.content_type,
            track.uploaded_at,
        ),
    )
    .map_err(db::failure)?;

    track.id = conn.last_insert_rowid();
    Ok(())
}

pub fn get_by_id(conn: &rusqlite::Connection, id: i64) -> Result<Track, Failure> {
    conn.query_row(
        &format!("SELECT {TRACK_COLUMNS} FROM track JOIN user ON user.id = track.user_id WHERE track.id = ?1"),
        (id,),
        scan_track,
    )
    .map_err(db::failure)
}

/// The whole library ordered by id, as one full row per song. The library is shared, so the
/// list shows who added a song and what the file said about itself; a row without tags reads as
/// empty metadata and a length of 0, which the client shows as a dash and filters as "Unbekannt"
/// rather than guessing.
/// An empty library answers as an empty list, not as nothing, so a client does not have to tell
/// the two apart.
pub fn list(conn: &rusqlite::Connection) -> Result<Vec<Track>, Failure> {
    let mut statement = conn
        .prepare(&format!("SELECT {TRACK_COLUMNS} FROM track JOIN user ON user.id = track.user_id ORDER BY track.id"))
        .map_err(db::failure)?;

    let rows = statement.query_map((), scan_track).map_err(db::failure)?;

    let mut tracks = Vec::new();
    for row in rows {
        tracks.push(row.map_err(db::failure)?);
    }
    Ok(tracks)
}

/// Turns an uploaded name into a name inside the library. It is generated here from random
/// bytes, so a client name like `../evil.mp3` cannot escape the library folder or overwrite
/// another user's file — the shared library has no per-user path.
pub fn stored_file_name(extension: &str) -> Result<String, Failure> {
    let mut buffer = [0u8; 16];
    getrandom::fill(&mut buffer).map_err(|error| Failure::Db(error.to_string()))?;
    Ok(hex::hex(&buffer) + extension)
}

/// The base name of an uploaded file, so a name cannot climb out of the library folder.
pub fn base_name(name: &str) -> String {
    name.rsplit('/').next().unwrap_or(name).to_string()
}

pub fn sanitize_title(name: &str) -> String {
    sanitize::without_control_chars(&base_name(name), MAX_TITLE_LEN)
}

pub fn extension_of(name: &str) -> String {
    match name.rfind('.') {
        Some(dot) => name[dot..].to_lowercase(),
        None => String::new(),
    }
}

/// What an uploaded file is.
///
/// Every audio file is accepted, not only the containers listed in `AUDIO_EXTENSIONS`: there are
/// more formats than a table can keep up with (AIFF, WMA, AMR, MIDI, …), and a song refused for
/// its extension is a song the person cannot upload.
///
/// The bytes still decide what they can. A file whose content is provably not audio — text, an
/// image, a PDF, an archive — is refused under any name, and a content type the sniffer names wins
/// over the extension. When the bytes are just binary, the extension is taken at its word: the
/// listed formats get their documented type, everything else is served as `audio/<extension>`.
pub fn detect_audio_type(extension: &str, data: &[u8]) -> Result<String, String> {
    let sniffed = normalize_audio_type(&sniff(data));

    if is_audio(&sniffed) {
        return Ok(sniffed);
    }
    if sniffed != "application/octet-stream" {
        return Err(format!("the uploaded file is not audio, its content reads as {sniffed}"));
    }

    match AUDIO_EXTENSIONS.iter().find(|(ext, _)| *ext == extension) {
        Some((_, media_type)) => Ok((*media_type).to_string()),
        // A name without a usable extension cannot say what the file is, and the bytes did not
        // either.
        None if audio_subtype(extension).is_none() => {
            Err("the uploaded file has no extension that says what it is".to_string())
        }
        // An extension known to be audio keeps an audio type, so a player accepts it.
        None if AUDIO_NAME_EXTENSIONS.contains(&extension) => {
            Ok(format!("audio/{}", extension.trim_start_matches('.')))
        }
        // Everything else is kept as an opaque download. It must not become a content type:
        // `song.html` stored as `audio/html` is one browser bug away from being rendered, and
        // the file was only accepted because its bytes said "some binary".
        None => Ok("application/octet-stream".to_string()),
    }
}

/// The subtype of a client extension, when it can be one: ASCII letters and digits, at most ten.
fn audio_subtype(extension: &str) -> Option<&str> {
    let subtype = extension.trim_start_matches('.');
    let usable = !subtype.is_empty() && subtype.len() <= 10 && subtype.bytes().all(|byte| byte.is_ascii_alphanumeric());
    usable.then_some(subtype)
}

/// The sniffer reports WAV as `audio/wave` and Ogg as `application/ogg`. Both are audio, and
/// both are stored under the name this server uses for that format, so one format always has
/// one name.
fn normalize_audio_type(media_type: &str) -> String {
    match media_type {
        "audio/wave" => "audio/wav".to_string(),
        "application/ogg" => "audio/ogg".to_string(),
        other => other.to_string(),
    }
}

fn is_audio(media_type: &str) -> bool {
    media_type.starts_with("audio/")
}

/// The signatures the sniffer can name, reduced to what this endpoint needs: text, the audio
/// containers it recognizes, and the formats a file renamed `.mp3` turns out to be. Unknown
/// bytes answer as plain binary, which is what lets an extension decide.
fn sniff(data: &[u8]) -> String {
    // A BOM and leading whitespace are not part of a song or a picture, so a signature behind
    // them is still the same format. shortcut: only those prefixes are skipped; a file with an
    // arbitrary byte in front is classified by its extension.
    let data = data.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(data);
    let start = data.iter().take_while(|byte| byte.is_ascii_whitespace()).count();
    let data = &data[start..];

    // A UTF-16 text file is text, not binary. Neither a WAV nor an MP3 starts with this mark.
    if data.starts_with(&[0xFF, 0xFE]) || data.starts_with(&[0xFE, 0xFF]) {
        return "text/plain; charset=utf-16".to_string();
    }

    // RIFF is a container, not a format: WAVE is audio, but WebP and AVI are not, and a
    // picture renamed .mp3 must not pass as one.
    if data.len() >= 12 && &data[..4] == b"RIFF" {
        return match &data[8..12] {
            b"WAVE" => "audio/wave",
            b"WEBP" => "image/webp",
            b"AVI " => "video/x-msvideo",
            _ => "application/x-riff",
        }
        .to_string();
    }

    // HEIF and M4A share the ISO base media header; only the brand says which one this is.
    if data.len() >= 12 && &data[4..8] == b"ftyp" {
        return match &data[8..12] {
            b"heic" | b"heix" | b"hevc" | b"hevx" | b"mif1" | b"msf1" => "image/heic",
            _ => "application/octet-stream",
        }
        .to_string();
    }

    // A tar archive has no signature at byte 0; its header names the format at byte 257.
    if data.len() >= 262 && &data[257..262] == b"ustar" {
        return "application/x-tar".to_string();
    }

    const SIGNATURES: [(&[u8], &str); 22] = [
        (b"ID3", "audio/mpeg"),
        (b"ID2", "audio/mpeg"),
        (b"Ogg", "audio/ogg"),
        (b"\x89PNG\r\n\x1a\n", "image/png"),
        (b"\xff\xd8\xff", "image/jpeg"),
        (b"GIF8", "image/gif"),
        (b"%PDF", "application/pdf"),
        (b"PK\x03\x04", "application/zip"),
        (b"PK\x05\x06", "application/zip"),
        (b"PK\x07\x08", "application/zip"),
        (b"\x1f\x8b", "application/gzip"),
        (b"\x7fELF", "application/x-elf"),
        (b"MZ", "application/x-msdownload"),
        (b"Rar!", "application/vnd.rar"),
        (b"7z\xbc\xaf", "application/x-7z-compressed"),
        (b"BM", "image/bmp"),
        (b"II*\0", "image/tiff"),
        (b"MM\0*", "image/tiff"),
        (b"\x00\x00\x01\x00", "image/x-icon"),
        (b"\xfd7zXZ\x00", "application/x-xz"),
        (b"BZh", "application/x-bzip2"),
        (b"\x28\xb5\x2f\xfd", "application/zstd"),
    ];

    for (signature, media_type) in SIGNATURES {
        if data.len() >= signature.len() && &data[..signature.len()] == signature {
            return media_type.to_string();
        }
    }

    if data.iter().all(|byte| byte.is_ascii_graphic() || byte.is_ascii_whitespace()) {
        return "text/plain; charset=utf-8".to_string();
    }

    "application/octet-stream".to_string()
}

/// One upload as it arrived. The file is written to the library while its bytes come in, so the
/// server never holds a whole song in memory just to find out what it is.
struct ReceivedUpload {
    file_name: String,
    stored_name: String,
    size: usize,
    media_type: String,
    /// The bytes, read back once for the tags and the waveform. A song is at most
    /// `MAX_UPLOAD_BYTES` and one upload runs at a time, so this is the one copy that remains.
    data: Bytes,
    /// Removes the file if the request ends without storing a row for it — including a timeout
    /// that drops this value before the handler ever sees it.
    file: PendingFile,
}

/// A file that is only worth keeping once its row is stored. Every refusal after the bytes
/// arrived — a full account, an unusable name, a failed insert — drops this value, and the
/// folder does not collect files nothing points at.
struct PendingFile {
    path: std::path::PathBuf,
    keep: bool,
}

impl PendingFile {
    fn new(path: std::path::PathBuf) -> Self {
        Self { path, keep: false }
    }

    /// The row was stored, so the file belongs to the library now.
    fn keep(&mut self) {
        self.keep = true;
    }
}

impl Drop for PendingFile {
    fn drop(&mut self) {
        if self.keep {
            return;
        }
        // `drop` cannot await, and `tokio::spawn` would leave the removal to a task that may not
        // run before a shutdown. The file is local and already closed, so one unlink is a
        // microsecond — cheaper than a file that stays behind.
        let _ = std::fs::remove_file(&self.path);
    }
}

/// A refused upload: the status and the documented message.
struct Refusal(StatusCode, String);

impl Refusal {
    fn answer(self) -> Response {
        respond::error(self.0, &self.1)
    }
}

fn refused(status: StatusCode, message: &str) -> Refusal {
    Refusal(status, message.to_string())
}

/// The uploader's used bytes and the whole library's used bytes.
fn usage(conn: &rusqlite::Connection, user_id: i64) -> Result<(i64, i64), Failure> {
    conn.query_row(
        "SELECT COALESCE(SUM(CASE WHEN user_id = ?1 THEN size END), 0), COALESCE(SUM(size), 0) FROM track",
        (user_id,),
        |row| Ok((row.get(0)?, row.get(1)?)),
    )
    .map_err(db::failure)
}

/// Reads the multipart body and writes the file field to the library folder entry by entry.
/// The limit is checked on every chunk, so a body that is too large is stopped while it arrives
/// instead of after it is in memory. A refusal removes the half-written file.
async fn receive_upload(
    multipart: &mut multer::Multipart<'_>,
    library: &str,
) -> Result<ReceivedUpload, Refusal> {
    let field = match multipart.next_field().await {
        Ok(Some(field)) => field,
        Ok(None) => return Err(refused(StatusCode::BAD_REQUEST, "no file was uploaded")),
        // The multipart layer's own limit: the body passed the documented size while the parts
        // were being read.
        Err(multer::Error::StreamSizeExceeded { .. }) | Err(multer::Error::FieldSizeExceeded { .. }) => {
            return Err(refused(StatusCode::PAYLOAD_TOO_LARGE, "upload is larger than 100 MiB"))
        }
        Err(_) => return Err(refused(StatusCode::BAD_REQUEST, "the upload could not be read")),
    };

    if field.name() != Some("file") || field.file_name().is_none() {
        return Err(refused(StatusCode::BAD_REQUEST, "the file must be sent in a form field named \"file\""));
    }

    let file_name = field.file_name().unwrap_or_default().to_string();

    // The base name only: a name like `Album.2024/track` would otherwise make the extension
    // `.2024/track`, and the stored name would carry a folder separator.
    let extension = extension_of(&base_name(&file_name));
    let suffix = if audio_subtype(&extension).is_some() { extension.as_str() } else { "" };
    let stored_name = match stored_file_name(suffix) {
        Ok(stored) => stored,
        Err(_) => return Err(refused(StatusCode::INTERNAL_SERVER_ERROR, "could not name the file")),
    };

    let path = std::path::Path::new(library).join(&stored_name);
    let mut file = match tokio::fs::File::create(&path).await {
        Ok(file) => file,
        Err(_) => return Err(refused(StatusCode::INTERNAL_SERVER_ERROR, "could not save the file")),
    };
    // From here on the file exists. The guard removes it when this function or the handler ends
    // without keeping it, and the explicit removals below only make the reason visible.
    let guard = PendingFile::new(path.clone());

    // The first bytes are what the sniffer reads; everything after them goes to disk only.
    let mut prefix = Vec::with_capacity(MAX_SNIFF_PREFIX);
    let mut size = 0usize;

    // The deadline for the whole upload is the one in `handle_upload`, which also covers the
    // multipart headers; here only the writing itself is left.
    let written = write_field(field, &mut file, &mut prefix, &mut size).await;

    // A file that was cut off or refused is not a song; nothing of it stays.
    if let Some(refusal) = written.err() {
        let _ = tokio::fs::remove_file(&path).await;
        return Err(refusal);
    }

    if size == 0 {
        let _ = tokio::fs::remove_file(&path).await;
        return Err(refused(StatusCode::BAD_REQUEST, "the uploaded file is empty"));
    }

    let media_type = match detect_audio_type(&extension, &prefix) {
        Ok(media_type) => media_type,
        Err(message) => {
            let _ = tokio::fs::remove_file(&path).await;
            return Err(refused(StatusCode::BAD_REQUEST, &message));
        }
    };

    // Read back once: the tags and the waveform both work on the whole file, and the upload
    // itself is done by now.
    let data = match tokio::fs::read(&path).await {
        Ok(data) => Bytes::from(data),
        Err(_) => {
            let _ = tokio::fs::remove_file(&path).await;
            return Err(refused(StatusCode::INTERNAL_SERVER_ERROR, "could not save the file"));
        }
    };

    // Armed: the handler keeps it only after the row is stored.
    Ok(ReceivedUpload { file_name, stored_name, size, media_type, data, file: guard })
}

/// Copies the field into the file, keeping only the prefix the sniffer needs. The size limit is
/// enforced per chunk, so a body that is too large stops arriving.
async fn write_field(
    mut field: multer::Field<'_>,
    file: &mut tokio::fs::File,
    prefix: &mut Vec<u8>,
    size: &mut usize,
) -> Result<(), Refusal> {
    use tokio::io::AsyncWriteExt;

    while let Some(chunk) = match field.chunk().await {
        Ok(chunk) => chunk,
        Err(multer::Error::StreamSizeExceeded { .. }) | Err(multer::Error::FieldSizeExceeded { .. }) => {
            return Err(refused(StatusCode::PAYLOAD_TOO_LARGE, "upload is larger than 100 MiB"))
        }
        Err(_) => return Err(refused(StatusCode::BAD_REQUEST, "the upload could not be read")),
    } {
        *size += chunk.len();
        if *size > MAX_UPLOAD_BYTES {
            return Err(refused(StatusCode::PAYLOAD_TOO_LARGE, "upload is larger than 100 MiB"));
        }
        if prefix.len() < MAX_SNIFF_PREFIX {
            let take = (MAX_SNIFF_PREFIX - prefix.len()).min(chunk.len());
            prefix.extend_from_slice(&chunk[..take]);
        }
        if file.write_all(&chunk).await.is_err() {
            return Err(refused(StatusCode::INTERNAL_SERVER_ERROR, "could not save the file"));
        }
    }

    if file.flush().await.is_err() {
        return Err(refused(StatusCode::INTERNAL_SERVER_ERROR, "could not save the file"));
    }
    Ok(())
}

pub async fn handle_upload(State(state): State<AppState>, req: Request) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many uploads from this address, try again later", retry);
    }

    // Auth before the body is read, so an anonymous caller cannot make the server read
    // 100 MiB it will throw away.
    let uploader = match session::caller(&state, session::bearer(&req)).await {
        Ok(uploader) => uploader,
        Err(response) => return response,
    };

    let content_type = req
        .headers()
        .get("content-type")
        .and_then(|value| value.to_str().ok())
        .unwrap_or_default()
        .to_string();

    if !content_type.starts_with("multipart/form-data") {
        return respond::error(StatusCode::BAD_REQUEST, "body must be a multipart/form-data request with a \"file\" field");
    }

    let boundary = match multer::parse_boundary(&content_type) {
        Ok(boundary) => boundary,
        Err(_) => {
            return respond::error(StatusCode::BAD_REQUEST, "body must be a multipart/form-data request with a \"file\" field")
        }
    };

    let content_length = req
        .headers()
        .get("content-length")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.parse::<u64>().ok());

    // A client that says up front how much it is sending is refused before it sends it. The
    // body would otherwise stop at the limit mid-stream, and the client sees a broken connection
    // instead of this answer.
    if let Some(length) = content_length
        && length > MAX_UPLOAD_BYTES as u64 + UPLOAD_FRAMING_SLACK
    {
        return respond::error(StatusCode::PAYLOAD_TOO_LARGE, "upload is larger than 100 MiB");
    }

    // Check the quotas before the body arrives too: an account that is already full must not
    // make the server write and decode 100 MiB just to refuse it afterwards. The final check
    // inside the insert transaction still decides races.
    let uploader_id = uploader.id;
    let (used, total) = match db::call(&state.db, move |conn| usage(conn, uploader_id)).await {
        Ok(usage) => usage,
        Err(err) => return respond::answer(&err, "could not save the upload"),
    };
    let declared_file = content_length
        .map(|length| length.saturating_sub(UPLOAD_FRAMING_SLACK) as i64);
    let account_left = (MAX_LIBRARY_BYTES - used).max(0);
    let server_left = (MAX_LIBRARY_TOTAL_BYTES - total).max(0);
    if used >= MAX_LIBRARY_BYTES || declared_file.is_some_and(|size| size > account_left) {
        return respond::answer(&Failure::QuotaAccount, "could not save the upload");
    }
    if total >= MAX_LIBRARY_TOTAL_BYTES || declared_file.is_some_and(|size| size > server_left) {
        return respond::answer(&Failure::QuotaServer, "could not save the upload");
    }

    // One upload at a time: a song is read while it arrives, and the decode afterwards needs
    // its memory too, so two at once would double what the process needs for no gain.
    let _slot = match tokio::time::timeout(
        std::time::Duration::from_secs(UPLOAD_SLOT_WAIT_SECONDS),
        UPLOAD_SLOTS.acquire(),
    )
    .await
    {
        Ok(Ok(slot)) => slot,
        // One upload runs at a time. A request that cannot even get in line says so and asks for
        // a retry instead of holding a connection (and its unread body) for minutes.
        Ok(Err(_)) => return respond::error(StatusCode::INTERNAL_SERVER_ERROR, "could not start the upload"),
        Err(_) => {
            return respond::error(
                StatusCode::TOO_MANY_REQUESTS,
                "another upload is in progress, try again shortly",
            )
        }
    };

    // The multipart layer gets the same limit as the file: without it, a body that never contains
    // the boundary would be buffered and re-scanned without end while it arrives. The request
    // deadline alone does not stop that from eating the memory of a hundred and more seconds.
    let constraints = multer::Constraints::new().size_limit(
        multer::SizeLimit::new()
            .whole_stream(MAX_UPLOAD_BYTES as u64 + UPLOAD_FRAMING_SLACK)
            .per_field(MAX_UPLOAD_BYTES as u64),
    );
    let mut multipart = multer::Multipart::with_constraints(
        req.into_body().into_data_stream(),
        boundary,
        constraints,
    );

    // The whole upload is one deadline: a file that arrives too slowly is refused instead of
    // holding this slot forever.
    let outcome = tokio::time::timeout(
        std::time::Duration::from_secs(UPLOAD_TIMEOUT_SECONDS),
        receive_upload(&mut multipart, &state.library),
    )
    .await;

    // A file that was being written when the deadline passed is not a song; `receive_upload`
    // cleans up after itself, and the timeout only has to name the reason.
    let mut upload = match outcome {
        Ok(Ok(upload)) => upload,
        Ok(Err(refusal)) => return refusal.answer(),
        Err(_) => return respond::error(StatusCode::REQUEST_TIMEOUT, "the upload took too long"),
    };

    // The quotas are checked in the same database call as the insert (see below), so two uploads
    // cannot both read the old sizes and both pass. The file was already written while it
    // arrived; the guard removes it again when the answer is 507.
    let data = upload.data.clone();
    let file_name = upload.file_name.clone();

    let media_type = upload.media_type.clone();

    // The tags and the playing time come from the file itself. They are read before anything
    // is stored, so the row and the answer show the same values. Only MP3 has a length that can
    // be worked out from the bytes, and only MP3 tags are read; the other containers keep empty
    // values, which the client shows and filters as "Unbekannt".
    let meta = if media_type == "audio/mpeg" {
        let prefix = data.clone();
        tokio::task::spawn_blocking(move || metadata::read_audio_meta(&prefix))
            .await
            .unwrap_or_default()
    } else {
        metadata::AudioMeta::default()
    };
    // The waveform is decoded here so every client gets the same bars without downloading the
    // song twice. Decoding is CPU work, so it runs on a blocking worker instead of holding the
    // async request thread for a whole song. A song the decoder does not know keeps an empty
    // list and the player falls back to its neutral bars.
    let data = Arc::new(data);
    let waveform = {
        let data = Arc::clone(&data);
        tokio::task::spawn_blocking(move || metadata::read_waveform(&data))
            .await
            .unwrap_or_default()
    };

    // The title is what the file names itself when its tags do, otherwise the name the client
    // sent.
    let title = if meta.title.is_empty() {
        sanitize_title(&file_name)
    } else {
        meta.title.clone()
    };
    if title.is_empty() {
        return respond::error(StatusCode::BAD_REQUEST, "the uploaded file has no usable name");
    }

    // The row first would leave a library entry pointing at a file that is not there; the file
    // was written while it arrived, so only the row is left. If the insert fails, the file is
    // removed again so nothing is left half-saved.
    let stored = upload.stored_name.clone();

    let mut track = Track {
        id: 0,
        user_id: uploader.id,
        uploaded_by: uploader.username,
        title,
        artist: meta.artist,
        album: meta.album,
        genre: meta.genre,
        year: meta.year,
        duration_ms: meta.duration_ms,
        waveform,
        stored_name: stored,
        size: upload.size as i64,
        content_type: media_type,
        uploaded_at: clock::unix_now(),
    };

    // The row is written through `db::call`, so the id the insert fills in comes back with the
    // row; the answer is the row that was actually stored.
    let saved = db::call(&state.db, move |conn| {
        // One transaction: reading the sizes and inserting the row cannot be split by another
        // upload, so the caps hold even without the one-upload-at-a-time slot in front of them.
        let tx = conn.transaction().map_err(db::failure)?;
        let (used, total) = usage(&tx, track.user_id)?;
        if used + track.size > MAX_LIBRARY_BYTES {
            return Err(Failure::QuotaAccount);
        }
        if total + track.size > MAX_LIBRARY_TOTAL_BYTES {
            return Err(Failure::QuotaServer);
        }
        insert(&tx, &mut track)?;
        tx.commit().map_err(db::failure)?;
        Ok(track)
    })
    .await;

    match saved {
        Ok(saved) => {
            // The row is stored, so the file is the library's; the guard must not remove it.
            upload.file.keep();
            respond::json(StatusCode::CREATED, &saved)
        }
        // A failed insert leaves a file nothing points at; the guard removes it.
        Err(err) => respond::answer(&err, "could not save the upload"),
    }
}


pub async fn handle_list(State(state): State<AppState>, req: Request) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many requests from this address, try again later", retry);
    }

    if let Err(response) = session::caller(&state, session::bearer(&req)).await {
        return response;
    }

    match db::call(&state.db, |conn| list(conn)).await {
        Ok(entries) => respond::json(StatusCode::OK, &entries),
        Err(err) => respond::answer(&err, "could not list the library"),
    }
}

pub async fn handle_stream(State(state): State<AppState>, id: crate::pathvalue::PathText, req: Request) -> Response {
    let (ok, retry) = ratelimit::allow(&state.limiter, &ratelimit::client_ip(&req));
    if !ok {
        return respond::rate_limited("too many requests from this address, try again later", retry);
    }

    // Auth before the file is opened, as in the upload endpoint: an anonymous caller must not
    // make the server read a whole song it will not send. A browser player cannot set a header
    // on its <audio> element, so it sends its stream token in the URL instead; that token is
    // accepted here and nowhere else. A stale URL token must not throw away a valid
    // Authorization header in the same request, so the header is the fallback.
    let authorized = match query_token(&req) {
        Some(token) => match session::stream_caller(&state, &token).await {
            Ok(()) => Ok(()),
            Err(query_error) => match session::caller(&state, session::bearer(&req)).await {
                Ok(_) => Ok(()),
                Err(_) => Err(query_error),
            },
        },
        None => session::caller(&state, session::bearer(&req)).await.map(|_| ()),
    };
    if let Err(response) = authorized {
        return response;
    }

    let id = match pathvalue::parse_positive(&id.0, "song id") {
        Ok(id) => id,
        Err(message) => return respond::error(StatusCode::BAD_REQUEST, &message),
    };

    let track = match db::call(&state.db, move |conn| get_by_id(conn, id)).await {
        Ok(track) => track,
        Err(Failure::NoRows) => return respond::error(StatusCode::NOT_FOUND, "song is not in the library"),
        Err(err) => return respond::answer(&err, "could not load the song"),
    };

    // The stored name is generated here, so it cannot name anything outside the library folder.
    let target = std::path::Path::new(&state.library).join(&track.stored_name);
    let file_info = match tokio::fs::metadata(&target).await {
        Ok(file_info) => file_info,
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            // The file is written before the row, so this should not happen; it is a broken
            // library, and the client needs to know the song cannot be played.
            return respond::error(StatusCode::NOT_FOUND, "the file for this song is not in the library folder");
        }
        Err(_) => return respond::error(StatusCode::INTERNAL_SERVER_ERROR, "could not read the file"),
    };

    // Everything that can still be answered with the JSON error shape is decided here: after
    // the status line the status is fixed, and a later failure can only end the body.
    let mut file = match tokio::fs::File::open(&target).await {
        Ok(file) => file,
        Err(_) => return respond::error(StatusCode::INTERNAL_SERVER_ERROR, "could not read the file"),
    };

    let size = file_info.len() as i64;
    let range = req
        .headers()
        .get("range")
        .and_then(|value| value.to_str().ok())
        .unwrap_or_default()
        .to_string();

    // The part that is sent, as an inclusive range. An empty file has no part, so its
    // `Content-Length` is 0 rather than a length that cannot be sent.
    let mut from = 0i64;
    let mut to = size - 1;
    if !range.is_empty() {
        let Some((start, end)) = parse_byte_range(&range, size) else {
            // A range that cannot be read as bytes, or one outside the file, is answered as
            // plain text: the caller here is a player, and this error is about the transport,
            // not about the API. It still names the size the caller asked about.
            let content_range = format!("bytes */{size}");
            return respond::plain_text(
                StatusCode::RANGE_NOT_SATISFIABLE,
                &[("content-range", content_range.as_str())],
                "invalid range",
            );
        };
        from = start;
        to = end;
    }

    if from > 0 && file.seek(std::io::SeekFrom::Start(from as u64)).await.is_err() {
        return respond::error(StatusCode::INTERNAL_SERVER_ERROR, "could not read the file");
    }

    // The stored name is what the file is called inside the library folder, and it is what the
    // upload answer reported, so a player that saved the row can name the file it is fetching.
    // An audio file plays in place; anything the server kept as an opaque download is handed
    // over as one, so a browser does not get the idea to display it.
    let name = base_name(&track.stored_name);
    let disposition = if track.content_type.starts_with("audio/") {
        format!("inline; filename=\"{name}\"")
    } else {
        format!("attachment; filename=\"{name}\"")
    };
    let content_range = format!("bytes {from}-{to}/{size}");
    let part = to - from + 1;
    let content_length = part.to_string();

    let mut headers = vec![
        ("content-type", track.content_type.as_str()),
        // The URL carries the stream token. A shared cache that kept this answer could hand one
        // listener's audio to another; the browser may keep it for itself.
        ("cache-control", "private"),
        ("accept-ranges", "bytes"),
        ("content-disposition", disposition.as_str()),
        ("content-length", content_length.as_str()),
    ];
    if !range.is_empty() {
        headers.push(("content-range", content_range.as_str()));
    }

    // A player that asked for part of the file gets 206, even for a range that starts at the
    // beginning of the file, because the answer describes a part and not the whole song.
    let status = if from > 0 || !range.is_empty() {
        StatusCode::PARTIAL_CONTENT
    } else {
        StatusCode::OK
    };

    respond::with_body(status, &headers, Body::from_stream(chunk_stream(file, part as u64)))
}

/// Reads one `bytes=<from>-<to>` range for a file of the given size and says whether it can be
/// served. A range that names nothing inside the file is not satisfiable, and a range with two
/// parts (`bytes=0-10,20-30`) is not read here: an audio player sends one range. An open end
/// (`bytes=900-`) means the rest of the file, and a leading dash (`bytes=-500`) means the last
/// 500 bytes. A start past the last byte, a suffix larger than the file, or an end past the last
/// byte is refused rather than clamped, as `api-docs.md` documents; a range that ends at the last
/// byte is the whole file and is served.
pub fn parse_byte_range(header: &str, size: i64) -> Option<(i64, i64)> {
    let value = header.strip_prefix("bytes=")?;
    if value.is_empty() || value.contains(',') || size == 0 {
        return None;
    }

    let (from_text, to_text) = match value.split_once('-') {
        Some((start, end)) => (start, end),
        // No dash is not a byte range an audio player can send.
        None => return None,
    };

    if from_text.is_empty() {
        // bytes=-<n>: the last n bytes
        let count = to_text.parse::<i64>().ok()?;
        if count <= 0 || count > size {
            return None;
        }
        return Some((size - count, size - 1));
    }

    let start = from_text.parse::<i64>().ok()?;
    if start < 0 || start >= size {
        return None;
    }

    // An open end means the rest of the file.
    if to_text.is_empty() {
        return Some((start, size - 1));
    }

    let end = to_text.parse::<i64>().ok()?;
    if end < 0 || end >= size || start > end {
        return None;
    }
    Some((start, end))
}

/// Reads the file piece by piece, at most `remaining` bytes of it. Each piece is written as its
/// own frame, which is what a flush was in the Go version: a player gets the start of a song
/// before the rest of the file is read, and a song is never held in memory as a whole.
pub fn chunk_stream(file: tokio::fs::File, remaining: u64) -> impl Stream<Item = Result<Bytes, io::Error>> + Send + 'static {
    stream::unfold((file, remaining), move |(mut file, remaining)| async move {
        if remaining == 0 {
            return None;
        }
        let want = remaining.min(CHUNK_BYTES as u64) as usize;
        let mut buffer = vec![0u8; want];
        match file.read(&mut buffer).await {
            Ok(0) => None,
            Ok(read) => Some((Ok(Bytes::copy_from_slice(&buffer[..read])), (file, remaining - read as u64))),
            // A read error after the status line cannot become a JSON error, so the body
            // simply stops here.
            Err(_) => None,
        }
    })
}

/// The `token` part of the query, when there is one. Only the stream endpoint reads it; the
/// stream token is hex, so no percent-decoding is needed.
fn query_token(req: &Request) -> Option<String> {
    req.uri()
        .query()?
        .split('&')
        .find_map(|part| part.strip_prefix("token="))
        .filter(|token| !token.is_empty())
        .map(str::to_string)
}

pub fn list_routes(state: AppState) -> Router {
    Router::new().route("/api/music", get(handle_list)).with_state(state)
}

pub fn stream_routes(state: AppState) -> Router {
    Router::new().route("/api/music/{id}", get(handle_stream)).with_state(state)
}

pub fn upload_routes(state: AppState) -> Router {
    Router::new().route("/api/music/upload", post(handle_upload)).with_state(state)
}
