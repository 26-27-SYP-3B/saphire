# Saphire Client

The Flutter app for Saphire: it streams the songs of a Saphire server and plays the audio files
on the device. The layout follows Spotify, in the warm paper-and-terracotta palette of the house
style: a page, one accent colour, and no gradients.

## Running

```bash
flutter pub get
flutter run
```

The server address is asked for on the first start and kept on the device. For a phone the default
`127.0.0.1` is the phone itself, so enter the LAN address of the development machine in the setup
(for the Android emulator that is `10.0.2.2`). The same address can be changed later under
Einstellungen. The first start also offers "Weiter ohne Server": the app then opens without an
account and plays only the files on the device.

```bash
flutter analyze
flutter test
flutter build apk --release
```

## What the app does

- **Home** – a greeting that names the account only when there is one, "Zuletzt gespielte Songs"
  (the songs the player opened, newest first, a tap puts one back on), "Deine Alben", and a search
  over the library the app read. Adding songs is the library's job, so it is not repeated here.
- **Suche** – one field over the server library and the songs on this device.
- **Bibliothek** – the Spotify library: filter chips (Playlists, Alben, Künstler*innen, Lokal), the
  list/grid switch, sort and metadata filters, a right-click menu on a row, and a "+" that creates
  a playlist or adds local files.
- **Playlists** – the create sheet Spotify opens from "+", a detail header with a large cover,
  play and shuffle, "Songs hinzufügen", and a three-dot menu per song (queue, another playlist,
  remove). Playlist covers are kept on the device: the server stores only a name and positions.
- **Warteschlange** – the sections "Wird gerade gespielt", "Als Nächstes in der Warteschlange" and
  "Als Nächstes aus: <Quelle>", with drag and drop to reorder and swipe or the menu to remove.
- **Player** – a mini player above the phone navigation and a desktop bar across the bottom, both
  over one shared queue and one audio player. The full player has a cover, heart, seek line,
  shuffle/previous/play/next/repeat and a compact queue; swiping down closes it. The desktop bar
  adds volume; on a phone the device's volume buttons set it.
- **Einstellungen** – the server address, and the design: system/light/dark and one accent
  colour picked in a colour field, logo included. The choice applies at once and is kept on the
  device.
- **Lokale Songs** – mp3, flac, m4a and the other formats `audio_metadata_reader` understands are
  read with their title, artist, album, genre, year, length and cover. The file stays where it is;
  the app stores its path and metadata, never a copy. They are added in the library's "+" sheet.

## Layout

- One `AppShell` draws the frame: a sidebar with `Deine Bibliothek` and a resizable width from
  800 px, the bottom navigation on a phone, the queue column or drop-up, and the player.
- `PlayerBar` and `PlayerView` are two views of the same `QueuePlayer`; the app creates exactly one
  queue and one player in `main.dart`.
- Colors live in `lib/app/theme.dart`. Anything pressable is painted in the one action colour,
  with a hover that brightens it and a wash under it; body text uses the text colours. A widget
  must not hard-code a button's colours — the button themes carry them.
- One `Track` (`lib/shared/domain/track.dart`) represents a server song and a device song; its
  `source` says which. `QueueEntry` adds the queue position and is what the player reads.

## Known limits

- Likes (the heart) are kept for the running session only: there is no favourites endpoint yet.
- The queue order move is device state until the server has a reorder endpoint (api-docs.md,
  Upcoming).
- There is no device selection endpoint: playback always happens on the device that sends the
  request.
- Server songs use the paginated search endpoint; local device songs are still filtered on
  the device. A library change made elsewhere is only seen when the library is read again.
- Server-song edit/delete and admin role management are available. Folder scanning and
  transcoding are not implemented yet; playback progress is saved per user, not as a global
  now-playing device.
- A local file's tags are read once when the song is added and stored with it; a later tag edit
  is not picked up.
- The design is kept on the device: there is no account setting for it yet, so a second device
  starts with the house colours.
