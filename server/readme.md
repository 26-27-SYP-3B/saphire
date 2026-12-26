# Saphire Server


Compile the server for your Arch. / OS
```bash
cargo build --release
```
Run the server

```bash
./target/release/saphire-server
```

From `server/` the same is `just build` and `just run`; `just check` and `just test`
run clippy and the test suite. For a clean container rebuild and start, run
`./setup.sh` from this directory; it uses the Compose file in the project root and
preserves the named data/library volumes.

## Endpoints

`POST /api/register` — register a user with username + password only:

```bash
curl -X POST localhost:8080/api/register \
  -d '{"username": "lukas", "password": "secure-pass-123"}'
```

Returns `201 Created` with `{"id": 1, "username": "lukas", "role": "admin"}`, `400` for invalid
input, `409` if the username is taken, `429` when rate limited. Passwords are
stored as bcrypt hashes (cost 12) and never returned. Note: the database schema
changed (username/password instead of name/email); delete an old `saphire.db`
before running.

`POST /api/login` — verifies the password and creates two secrets: a session
token and a `stream_token`, each 32 random bytes stored only as its SHA-256 hash
with a 24 h TTL. `GET /api/session` with `Authorization: Bearer <token>` returns
the user the token belongs to; `POST /api/logout` ends that session, so the session
token that leaked out of a client stops working before its 24 h are over. The
`stream_token` is for the browser player: an audio element cannot send an
`Authorization` header, so `GET /api/music/{id}?token=…` accepts it and no other
endpoint does. Full API documentation: `api-docs.md` in the project root.

`POST /api/music/upload` — only a logged-in user may upload. The file goes into
the shared library folder (`SAPHIRE_LIBRARY_PATH`, default `library`, created on
startup) and a row in the `track` table, so the library is the same for every
user. Send the file as a form field named `file`:

```bash
curl -X POST localhost:8080/api/music/upload \
  -H "Authorization: Bearer <token>" \
  -F "file=@song.mp3"
```

Returns `201 Created` with the track record, `401` for anonymous requests,
`400` for a non-audio or empty file, `413` above 100 MiB, `507` when the account's 4 GiB or the server's 20 GiB are full, `429`
when rate limited.
An MP3's title, artist, album, genre, year and length come from its tags and frame
headers (`src/metadata.rs`), and the waveform is measured from the decoded audio;
what a file does not say keeps an empty value (`0` for numbers). The client shows
`Unbekannter Künstler` for a missing artist, `Unbekannt` for the other missing
metadata and a dash for a missing length.

Reading the library is the other half of this feature (`src/music.rs`):

```bash
curl localhost:8080/api/music -H "Authorization: Bearer <token>"      # the list
curl localhost:8080/api/music/4 -H "Authorization: Bearer <token>"    # one stored file
```

Both need authentication, and each has its own rate-limit bucket (10 requests per 12 s
for the list, 10 per 10 s for a streamed file), so polling the library cannot
starve playback. Every error decided before the first byte answers the JSON error
shape, except a `Range` that cannot be served, which is plain text. The file route
answers the file itself on success and supports `Range`, so a player can start a
song before the whole file is read.

`GET /api/music` — the library as the full track row for any logged-in user, ordered by
id. `GET /api/music/{id}` — one song, streamed in 32 KiB pieces, so a player gets the
start of a file before the rest is read; a `Range` header answers just that part with
`206` and `Content-Range`. Both need the `Authorization: Bearer` rule of
`GET /api/session`; the file route also accepts the login's `stream_token` in the query
(`?token=…`) for the browser player.

`GET /api/music/search` — server-side, paginated search over title, artist, album and genre.
`PATCH /api/music/{id}` edits metadata and `DELETE /api/music/{id}` removes a song for its
uploader or an admin, including its playlist/queue references and stored file.
`GET /api/playback/progress/{track_id}` and `PUT /api/playback/progress/{track_id}` save and
restore one user's resume position. `GET /api/admin/users` and
`PATCH /api/admin/users/{id}` let administrators list accounts and change roles; the first
account is the initial admin and the last admin cannot be demoted.

`POST /api/playlists` and `GET /api/playlists` — playlists belong to the user who
created them, unlike the shared library. `GET /api/playlists/{id}` shows one playlist
with its songs, `POST /api/playlists/{id}/songs` adds one,
`DELETE /api/playlists/{id}/songs/{position}` removes one,
`DELETE /api/playlists/{id}` deletes the playlist. Positions are 1..n and
stay contiguous, so a client can address a slot directly. Deleting a playlist leaves the
songs in the library.

`POST /api/queue` fills one user's queue from a source and answers it; `GET /api/queue`
reads it, `POST /api/queue/songs` adds one song, `DELETE /api/queue/{position}` removes
one, `DELETE /api/queue` clears it. A queue stores only which songs in which order and
nothing about what filled it — `playlist`, `library` and `track` are the sources, and a
new source is one branch in `queue::song_ids`. Starting a playlist means filling the queue
from it; `POST /api/queue/songs` is the same queue with no source at all. What a device
is currently playing is not stored on the server, because that is device state.

## Frontend

Run the server from `server/` and open <http://localhost:8080/> — `src/main.rs` serves
the web client in `static/`, a complete app (library, playlists, queue, player) with no
build step. It is served at the root and under `/static/`, so an API path keeps the
answers documented in `api-docs.md`; the path is relative to the folder the server is
started from.

The page answers `Referrer-Policy: no-referrer` (a song URL carries a stream token) and
`X-Frame-Options: DENY` (its buttons change data). Every JSON answer carries
`Cache-Control: no-store`, because playlists, the queue and the account belong to one
caller.

## Deployment

The server bounds how long a body may take to arrive (10 s for a JSON request, 5 minutes
for an upload), but it does not time out a client that never finishes its request
headers. Behind anything reachable from the internet, the proxy should set
`client_header_timeout` and `client_body_timeout` and cap concurrent connections; the
server itself has no such knob and no connection limit.

The server speaks plain HTTP: passwords and session tokens are protected by bcrypt and
hashed tokens, not by the transport. Before it is reachable beyond a trusted network,
put it behind a TLS reverse proxy and name that proxy in `SAPHIRE_TRUSTED_PROXY` — that
is also what makes per-client rate limiting work behind one. See `server/.env.template`
for the details, including why a published Docker port shares one address for every
client.
