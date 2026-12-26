import { icon } from "./icons.js";
import { colorFieldHTML } from "./colorfield.js";
import {
  albumOf,
  artistOf,
  clock,
  eqMarkup,
  esc,
  fmtDuration,
  monogram,
  plural,
} from "./ui.js";

const UNKNOWN_FILTER = "Unbekannt";

// The logo as inline SVG so the tile follows the picked accent through var(--accent) and
// the S flips to ink on a pale tile through var(--logo-glyph) — accent.js sets that
// variable, the stylesheet's cream is the fallback. The geometry mirrors
// assets/saphire_logo.svg, which stays the source for the favicon and the Flutter client.
export function logoSVG(size) {
  return `<svg viewBox="0 0 1200 1200" width="${size}" height="${size}" aria-hidden="true" focusable="false">
    <rect width="1200" height="1200" rx="218" fill="var(--accent)"/>
    <path fill="var(--logo-glyph, #FAF9F5)" d="M700 262L836 398L470 398A67 67 0 0 0 470 532L730 532A203 203 0 0 1 730 938L500 938L364 802L730 802A67 67 0 0 0 730 668L470 668A203 203 0 0 1 470 262Z"/>
  </svg>`;
}

export function sidebarHTML(app) {
  const state = app.state;
  const playlists = state.playlists;
  return `
    <div class="sidebar-top">
      <button class="logo-button" data-route="#/home" aria-label="Startseite">
        ${logoSVG(38)}
        <span class="logo-name">Saphire</span>
      </button>
    </div>
    <nav class="side-nav" aria-label="Hauptnavigation">
      ${navButton("home", "Home", "#/home", state.route === "home")}
      ${navButton("search", "Suche", "#/search", state.route === "search")}
      ${navButton("library", "Deine Bibliothek", "#/library", state.route === "library" || state.route === "playlist")}
    </nav>
    <div class="sidebar-library">
      <h2>Playlists</h2>
      <button class="btn-icon" data-action="create-playlist" title="Playlist erstellen" aria-label="Playlist erstellen">${icon("plus")}</button>
    </div>
    <div class="playlist-list">
      ${
        playlists.length
          ? playlists.map((playlist) => `
            <button class="sidebar-playlist${state.route === "playlist" && Number(state.playlistId) === playlist.id ? " active" : ""}"
                    data-action="open-playlist" data-id="${playlist.id}">
              ${monogram(playlist.name, "", 34)}
              <span style="min-width:0">
                <span class="name">${esc(playlist.name)}</span>
                <span class="meta">${plural(playlist.song_count, "Song", "Songs")}</span>
              </span>
            </button>`).join("")
          : `<p class="sidebar-empty">Noch keine Playlists.</p>`
      }
    </div>
    <div class="sidebar-foot">
      <button class="account-button" data-action="account" aria-label="Konto und Einstellungen">
        <span class="avatar">${esc((state.user?.username || "?").slice(0, 1).toUpperCase())}</span>
        <span style="min-width:0; flex:1; text-align:left">
          <span class="name" style="display:block; font-size:13.5px; font-weight:600; overflow:hidden; text-overflow:ellipsis; white-space:nowrap">${esc(state.user?.username || "")}</span>
          <span class="meta" style="display:block; font-size:11.5px; color:var(--muted)">Konto</span>
        </span>
        ${icon("more-horizontal", "sm")}
      </button>
      <button class="btn-icon" data-action="shortcuts" title="Tastenkürzel" aria-label="Tastenkürzel">${icon("keyboard")}</button>
    </div>`;
}

function navButton(name, label, route, active) {
  return `<button class="nav-item${active ? " active" : ""}" data-route="${route}" ${active ? 'aria-current="page"' : ""}>
    ${icon(name)}<span>${esc(label)}</span>
  </button>`;
}

export function mobileNavHTML(app) {
  const state = app.state;
  return `
    ${navButton("home", "Home", "#/home", state.route === "home")}
    ${navButton("search", "Suche", "#/search", state.route === "search")}
    ${navButton("library", "Bibliothek", "#/library", state.route === "library" || state.route === "playlist")}`;
}

export function topbarHTML(app) {
  const state = app.state;
  const user = state.user?.username || "";
  return `
    <button class="topbar-mobile-logo" data-route="#/home" aria-label="Startseite">
      ${logoSVG(30)}
    </button>
    <div class="search-field" role="search">
      ${icon("search", "sm")}
      <input id="global-search" type="search" placeholder="Was möchtest du wiedergeben?" autocomplete="off"
             spellcheck="false" aria-label="Suche" value="${esc(state.searchQuery)}">
      <button class="clear" data-action="clear-search" aria-label="Suche leeren" ${state.searchQuery ? "" : "hidden"}>${icon("close", "sm")}</button>
    </div>
    <div class="topbar-spacer"></div>
    <button class="btn-icon" data-action="cycle-theme" title="Darstellung wechseln" aria-label="Darstellung wechseln">${themeIcon(app)}</button>
    <span class="divider"></span>
    <button class="avatar-button" data-action="account" title="Konto" aria-label="Konto">${esc(user.slice(0, 1).toUpperCase())}</button>`;
}

export function themeIcon(app) {
  const choice = app.state.themeChoice;
  if (choice === "light") return icon("sun");
  if (choice === "dark") return icon("moon");
  return icon("monitor");
}

export function playerHTML(app) {
  const state = app.state;
  const entry = app.currentEntry();
  const track = app.currentTrack();
  if (!entry && !track) {
    const playable = state.queue.length > 0;
    return `
      <div class="player-main">
        ${monogram("Saphire", "", 52)}
        <div class="player-text">
          <div class="player-title">Nichts wird abgespielt</div>
          <div class="player-sub">Suche ein Lied.</div>
        </div>
      </div>
      <div class="player-center">
        <div class="player-controls">
          <button class="btn-icon" disabled title="Zufällige Wiedergabe">${icon("shuffle")}</button>
          <button class="btn-icon" disabled title="Vorheriges Lied">${icon("skip-back")}</button>
          <button class="btn-round play" data-action="toggle-play" ${playable ? "" : "disabled"} title="Abspielen" aria-label="Abspielen">
            ${icon("play-filled", "fill")}
          </button>
          <button class="btn-icon" disabled title="Nächstes Lied">${icon("skip-forward")}</button>
          <button class="btn-icon" disabled title="Wiederholen">${icon("repeat")}</button>
        </div>
      </div>
      <div class="player-right">
        <button class="btn-icon" data-action="open-queue" title="Warteschlange" aria-label="Warteschlange">${icon("queue")}</button>
      </div>
      <button class="btn-icon mini-play" data-action="toggle-play" title="Abspielen" aria-label="Abspielen" ${playable ? "" : "disabled"}>
        ${icon("play-filled", "fill")}
      </button>
      <div class="player-progress"><i style="width:0%"></i></div>`;
  }

  const liked = app.isLikedCurrent();
  const title = track?.title || entry?.title || "";
  const artist = track ? artistOf(track) : entry?.artist || "";
  const duration = state.duration || (track?.duration_ms || entry?.duration_ms || 0) / 1000;
  const progress = duration > 0 ? Math.min(100, (state.position / duration) * 100) : 0;
  const canSkip = state.queue.length > 0 || state.queueIndex >= 0;
  return `
    <div class="player-main">
      ${monogram(title, "", 52)}
      <div class="player-text" data-action="open-full" role="button" tabindex="0" aria-label="Player öffnen">
        <div class="player-title">${esc(title)}</div>
        <div class="player-sub">${esc(artist)}</div>
      </div>
      <button class="btn-icon${liked ? " active" : ""}" data-action="like" title="Gefällt mir" aria-label="Gefällt mir" aria-pressed="${liked}">
        ${icon(liked ? "heart-filled" : "heart")}
      </button>
      <button class="btn-icon mini-play" data-action="toggle-play" title="${state.playing ? "Pause" : "Abspielen"}" aria-label="${state.playing ? "Pause" : "Abspielen"}">
        ${icon(state.playing ? "pause-filled" : "play-filled", "fill")}
      </button>
    </div>
    <div class="player-center">
      <div class="player-controls">
        <button class="btn-icon${state.shuffle ? " active" : ""}" data-action="shuffle" title="Zufällige Wiedergabe" aria-label="Zufällige Wiedergabe" aria-pressed="${state.shuffle}">
          ${icon("shuffle")}
        </button>
        <button class="btn-icon" data-action="prev" title="Vorheriges Lied" aria-label="Vorheriges Lied" ${canSkip ? "" : "disabled"}>${icon("skip-back")}</button>
        <button class="btn-round play" data-action="toggle-play" title="${state.playing ? "Pause" : "Abspielen"}" aria-label="${state.playing ? "Pause" : "Abspielen"}">
          ${icon(state.playing ? "pause-filled" : "play-filled", "fill")}
        </button>
        <button class="btn-icon" data-action="next" title="Nächstes Lied" aria-label="Nächstes Lied" ${canSkip ? "" : "disabled"}>${icon("skip-forward")}</button>
        <button class="btn-icon${state.repeat ? " active" : ""}" data-action="repeat" title="Wiederholen" aria-label="Wiederholen" aria-pressed="${state.repeat}">
          ${icon(state.repeat ? "repeat-one" : "repeat")}
        </button>
      </div>
      <div class="player-seek">
        <span class="time" data-role="elapsed">${clock(state.position)}</span>
        <input type="range" data-role="seek" min="0" max="${Math.max(1, duration)}" value="${Math.min(state.position, duration)}" aria-label="Position">
        <span class="time" data-role="duration">${duration ? clock(duration) : "0:00"}</span>
      </div>
    </div>
    <div class="player-right">
      <button class="btn-icon" data-action="mute" title="${state.volume === 0 ? "Ton an" : "Stumm"}" aria-label="Stummschalten">
        ${icon(state.volume === 0 ? "volume-x" : state.volume < 0.5 ? "volume-1" : "volume")}
      </button>
      <input class="volume" type="range" data-role="volume" min="0" max="1" step="0.01" value="${state.volume}" aria-label="Lautstärke">
      <button class="btn-icon" data-action="open-queue" title="Warteschlange" aria-label="Warteschlange">${icon("queue")}</button>
    </div>
    <div class="player-progress"><i style="width:${progress.toFixed(2)}%"></i></div>`;
}

export function fullPlayerHTML(app) {
  const state = app.state;
  const entry = app.currentEntry();
  const track = app.currentTrack();
  const title = track?.title || entry?.title || "Nichts wird abgespielt";
  const artist = track ? artistOf(track) : entry?.artist || "Suche ein Lied.";
  const liked = app.isLikedCurrent();
  const duration = state.duration || (track?.duration_ms || entry?.duration_ms || 0) / 1000;
  return `
    <div class="full-player-inner">
      <div class="full-player-head">
        <button class="btn-icon" data-action="close-full" title="Schließen" aria-label="Player schließen">${icon("chevron-down")}</button>
        <span class="eyebrow">Gerade läuft</span>
        <button class="btn-icon" data-action="open-queue" title="Warteschlange" aria-label="Warteschlange">${icon("queue")}</button>
      </div>
      <div class="full-player-art">${monogram(title, "art")}</div>
      <div style="display:flex; align-items:flex-start; gap:12px">
        <div style="min-width:0; flex:1">
          <h2>${esc(title)}</h2>
          <div class="artist">${esc(artist)}</div>
        </div>
        <button class="btn-icon${liked ? " active" : ""}" data-action="like" title="Gefällt mir" aria-label="Gefällt mir" aria-pressed="${liked}">
          ${icon(liked ? "heart-filled" : "heart")}
        </button>
      </div>
      <div class="fp-seek">
        <input type="range" data-role="seek" min="0" max="${Math.max(1, duration)}" value="${Math.min(state.position, duration)}" aria-label="Position">
        <div class="fp-times"><span data-role="elapsed">${clock(state.position)}</span><span data-role="duration">${clock(duration)}</span></div>
      </div>
      <div class="full-player-controls">
        <button class="btn-icon${state.shuffle ? " active" : ""}" data-action="shuffle" title="Zufällige Wiedergabe" aria-label="Zufällige Wiedergabe">${icon("shuffle")}</button>
        <button class="btn-icon" data-action="prev" title="Vorheriges Lied" aria-label="Vorheriges Lied">${icon("skip-back")}</button>
        <button class="btn-round play" data-action="toggle-play" title="${state.playing ? "Pause" : "Abspielen"}" aria-label="${state.playing ? "Pause" : "Abspielen"}">
          ${icon(state.playing ? "pause-filled" : "play-filled", "fill")}
        </button>
        <button class="btn-icon" data-action="next" title="Nächstes Lied" aria-label="Nächstes Lied">${icon("skip-forward")}</button>
        <button class="btn-icon${state.repeat ? " active" : ""}" data-action="repeat" title="Wiederholen" aria-label="Wiederholen">${icon(state.repeat ? "repeat-one" : "repeat")}</button>
      </div>
      <div class="full-player-foot">
        <button class="btn" data-action="open-queue">${icon("queue")} Warteschlange</button>
      </div>
    </div>`;
}

export function homeHTML(app) {
  const state = app.state;
  if (state.loading) return `<div class="view-inner">${loadingHTML("Bibliothek wird geladen …")}</div>`;
  if (state.libraryError && !state.tracks.length) return `<div class="view-inner">${errorHTML(state.libraryError, "load-library")}</div>`;
  const tracks = state.tracks;
  const albums = app.albums().slice(0, 6);
  const recent = [...tracks]
    .sort((a, b) => (b.uploaded_at || 0) - (a.uploaded_at || 0))
    .slice(0, 6);
  const history = state.history.slice(0, 4);
  return `
    <div class="view-inner">
      <h1 class="greeting">${greeting()}${
        state.user ? `, <span class="name">${esc(state.user.username)}</span>` : ""
      }</h1>
      ${libraryHero(app)}
      ${
        albums.length
          ? `<div class="section-title"><h2>Deine Alben</h2><div class="actions"><button class="btn btn-ghost btn-sm" data-route="#/library?view=albums">Alle anzeigen ${icon("chevron-right", "sm")}</button></div></div>
             <div class="home-albums">${albums.map((album) => albumTile(app, album)).join("")}</div>`
          : ""
      }
      ${
        recent.length
          ? `<div class="section-title"><h2>Zuletzt hinzugefügt</h2><div class="actions"><button class="btn btn-ghost btn-sm" data-route="#/library">Alle Songs ${icon("chevron-right", "sm")}</button></div></div>
             <div class="tile-grid">${recent.map((track) => trackTile(app, track)).join("")}</div>`
          : ""
      }
      ${
        history.length
          ? `<div class="section-title"><h2>Zuletzt gespielt</h2></div>
             <div class="tile-grid">${history.map((entry) => trackTile(app, app.trackForEntry(entry), entry)).join("")}</div>`
          : ""
      }
    </div>`;
}

function libraryHero(app) {
  const state = app.state;
  const count = state.tracks.length;
  const albums = app.albums().length;
  const tooLarge = count > app.queueLimit;
  return `
    <section class="hero">
      ${monogram("Saphire", "", 96)}
      <div class="hero-text">
        <h2>Deine Bibliothek</h2>
        <p>${plural(count, "Song", "Songs")} · ${plural(albums, "Album", "Alben")}</p>
        ${tooLarge ? `<p class="muted">Mehr als ${app.queueLimit} Songs: Spiele eine Playlist oder einen einzelnen Song.</p>` : ""}
        <div class="hero-actions">
          <button class="btn btn-primary" data-action="play-library" aria-label="Bibliothek abspielen" ${count && !tooLarge ? "" : "disabled"}>${icon("play-filled", "fill")} <span class="label">Abspielen</span></button>
          <button class="btn btn-outline" data-action="shuffle-library" aria-label="Bibliothek zufällig abspielen" ${count && !tooLarge ? "" : "disabled"}>${icon("shuffle")} <span class="label">Zufällig</span></button>
          <button class="btn btn-ghost" data-action="pick-upload" aria-label="Song hochladen" title="Song hochladen">${icon("upload")} <span class="label">Hochladen</span></button>
        </div>
      </div>
    </section>`;
}

export function albumTile(app, album) {
  return `
    <button class="tile" data-action="open-album" data-name="${esc(album.name)}">
      <div class="art-wrap">
        ${monogram(album.name, "art")}
        <span class="tile-play">${icon("arrow-out", "sm")}</span>
      </div>
      <div class="tile-title">${esc(album.name)}</div>
      <div class="tile-meta">${esc(album.artist || UNKNOWN_FILTER)} · ${plural(album.count, "Song", "Songs")}</div>
    </button>`;
}

export function artistTile(app, artist) {
  return `
    <button class="tile artist" data-action="open-artist" data-name="${esc(artist.name)}">
      <div class="art-wrap">
        ${monogram(artist.name, "art round")}
        <span class="tile-play">${icon("arrow-out", "sm")}</span>
      </div>
      <div class="tile-title">${esc(artist.name)}</div>
      <div class="tile-meta">${plural(artist.count, "Song", "Songs")}</div>
    </button>`;
}

export function trackTile(app, track, entry = null) {
  if (!track) return "";
  const current = app.isCurrentTrack(track, entry);
  return `
    <button class="tile${current ? " current" : ""}" data-action="play-track" data-id="${track.id}">
      <div class="art-wrap">
        ${monogram(track.title, "art")}
        <span class="tile-play">${icon("play-filled", "fill sm")}</span>
      </div>
      <div class="tile-title" style="${current ? "color:var(--accent-text)" : ""}">${esc(track.title)}</div>
      <div class="tile-meta">${esc(artistOf(track))}</div>
    </button>`;
}

export function songRow(app, track, { position = null, menu = true } = {}) {
  const current = app.isCurrentTrack(track);
  return `
    <div class="song-row${current ? " current" : ""}" data-action="play-track" data-id="${track.id}" role="button" tabindex="0">
      ${monogram(track.title, "", 44)}
      <div class="song-text">
        <div class="title">${current ? eqMarkup() : ""}${esc(track.title)}</div>
        <div class="meta">${esc(artistOf(track))}${position !== null ? ` · ${esc(albumOf(track) || "")}` : ""}</div>
      </div>
      <div class="dur">${fmtDuration(track.duration_ms)}</div>
      ${menu ? `<button class="btn-icon row-menu" data-action="track-menu" data-id="${track.id}" title="Aktionen" aria-label="Aktionen für ${esc(track.title)}">${icon("more-horizontal")}</button>` : "<span></span>"}
    </div>`;
}

export function libraryHTML(app) {
  const state = app.state;
  const lib = state.library;
  return `
    <div class="view-inner">
      <div class="view-head">
        <div>
          <h1>Bibliothek</h1>
          <div class="sub" id="library-count">${libraryCount(app)}</div>
          ${lib.view === "songs" && state.tracks.length > app.queueLimit
            ? `<div class="sub">Mehr als ${app.queueLimit} Songs: Spiele eine Playlist oder einen einzelnen Song.</div>`
            : ""}
        </div>
        <div class="head-actions">
          ${canPlayLibrary(app) ? `
            <button class="btn btn-primary" data-action="play-library" aria-label="Bibliothek abspielen" title="Bibliothek abspielen">${icon("play-filled", "fill")} <span class="label">Abspielen</span></button>
            <button class="btn btn-outline" data-action="shuffle-library" aria-label="Bibliothek zufällig abspielen" title="Bibliothek zufällig abspielen">${icon("shuffle")} <span class="label">Zufällig</span></button>` : ""}
          <button class="btn btn-outline" data-action="pick-upload" title="Song hochladen">${icon("upload")} <span class="label">Song hochladen</span></button>
          <button class="btn btn-tonal" data-action="add-menu" title="Hinzufügen" aria-label="Hinzufügen">${icon("plus")}</button>
        </div>
      </div>

      ${lib.view === "songs" ? `
      <div class="library-toolbar">
        <div class="search-field" role="search">
          ${icon("search", "sm")}
          <input id="library-search" type="search" placeholder="Songs suchen" autocomplete="off" spellcheck="false" value="${esc(lib.query)}" aria-label="Songs suchen">
          <button class="clear" data-action="clear-library-search" aria-label="Suche leeren" ${lib.query ? "" : "hidden"}>${icon("close", "sm")}</button>
        </div>
        <button class="btn btn-outline" data-action="toggle-filters" aria-expanded="${lib.filtersOpen}">${icon("filter")} Filter${app.activeFilterCount() ? ` (${app.activeFilterCount()})` : ""}</button>
        <div class="toolbar-buttons">
          <button class="btn-icon" data-action="toggle-grid" title="${lib.grid ? "Liste" : "Raster"}" aria-label="${lib.grid ? "Liste" : "Raster"}">${icon(lib.grid ? "list" : "grid")}</button>
        </div>
      </div>` : ""}

      <div class="view-chips">
        ${["songs", "playlists", "albums", "artists"].map((view) => `
          <button class="chip${lib.view === view ? " selected" : ""}" data-action="library-view" data-view="${view}">
            ${lib.view === view ? icon("check", "sm") : ""}${viewLabel(view)}
          </button>`).join("")}
        ${lib.view === "songs" ? sortChips(app) : ""}
      </div>
      ${lib.view === "songs" && app.activeFilterCount() ? activeFiltersHTML(app) : ""}
      ${lib.filtersOpen ? filterPanelHTML(app) : ""}
      <div id="library-results">
        ${libraryResultsHTML(app)}
      </div>
    </div>`;
}

function sortChips(app) {
  const lib = app.state.library;
  return `
    ${["title", "artist", "uploaded"].map((sort) => `
      <button class="chip${lib.sort === sort ? " selected" : ""}" data-action="library-sort" data-sort="${sort}">
        ${sortLabel(sort)}
      </button>`).join("")}
    <button class="btn-icon" data-action="toggle-sort-direction" title="Sortierung umdrehen" aria-label="Sortierung umdrehen">${icon("sort")}</button>`;
}

function viewLabel(view) {
  return { songs: "Songs", playlists: "Playlists", albums: "Alben", artists: "Künstler*innen" }[view] || view;
}

function sortLabel(sort) {
  return { title: "Titel", artist: "Interpret", uploaded: "Hinzugefügt am" }[sort] || sort;
}

export function libraryCount(app) {
  const state = app.state;
  const lib = state.library;
  if (lib.view === "playlists") return plural(state.playlists.length, "Playlist", "Playlists");
  if (lib.view === "albums") return plural(app.albums().length, "Album", "Alben");
  if (lib.view === "artists") return plural(app.artists().length, "Künstler*in", "Künstler*innen");
  const total = state.tracks.length;
  const shown = app.visibleTracks().length;
  const filtered = lib.query.trim() || app.activeFilterCount();
  return filtered ? `${shown} von ${total} Songs` : plural(total, "Song", "Songs");
}

export function canPlayLibrary(app) {
  const lib = app.state.library;
  return app.state.tracks.length > 0
    && app.state.tracks.length <= app.queueLimit
    && lib.view === "songs"
    && !lib.query.trim()
    && !app.activeFilterCount();
}

export function libraryResultsHTML(app) {
  const state = app.state;
  const lib = state.library;
  if (state.loading) return loadingHTML("Bibliothek wird geladen …");
  if (state.libraryError) return errorHTML(state.libraryError, "load-library");
  if (lib.view === "playlists") return playlistResultsHTML(app);
  if (lib.view === "albums" || lib.view === "artists") {
    const items = lib.view === "albums" ? app.albums() : app.artists();
    if (!items.length) return emptyHTML("Die Bibliothek ist noch leer.", "Lade einen Song hoch, um anzufangen.", "upload");
    return `<div class="tile-grid">${items.map((item) => lib.view === "albums" ? albumTile(app, item) : artistTile(app, item)).join("")}</div>`;
  }
  const rows = app.visibleTracks();
  if (!rows.length) {
    return lib.query.trim() || app.activeFilterCount()
      ? emptyHTML("Keine Songs gefunden.", "Passe die Suche oder den Filter an.", "search")
      : emptyHTML("Die Bibliothek ist noch leer.", "Lade deinen ersten Song hoch.", "upload");
  }
  if (lib.grid) {
    return `<div class="tile-grid">${rows.map((track) => trackTile(app, track)).join("")}</div>`;
  }
  return `<div class="song-list">${rows.map((track) => songRow(app, track)).join("")}</div>`;
}

function playlistResultsHTML(app) {
  const playlists = app.state.playlists;
  if (!playlists.length) {
    return emptyHTML("Noch keine Playlist.", "Lege eine Playlist an und fülle sie mit Songs.", "create-playlist", "Playlist erstellen");
  }
  return `
    <div class="playlist-grid">
      ${playlists.map((playlist) => `
        <button class="tile" data-action="open-playlist" data-id="${playlist.id}">
          <div class="art-wrap">
            ${monogram(playlist.name, "art")}
            <span class="tile-play">${icon("chevron-right", "sm")}</span>
          </div>
          <div class="tile-title">${esc(playlist.name)}</div>
          <div class="tile-meta">Playlist · ${plural(playlist.song_count, "Song", "Songs")}</div>
        </button>`).join("")}
    </div>`;
}

export function activeFiltersHTML(app) {
  const filters = app.state.library.filters;
  const chips = [];
  for (const [key, values] of Object.entries(filters)) {
    for (const value of values) {
      chips.push(`<button class="chip selected" data-action="remove-filter" data-key="${key}" data-value="${esc(value)}">
        ${esc(filterLabel(key))}: ${esc(value)} ${icon("close", "sm")}
      </button>`);
    }
  }
  return `<div class="applied-filters">${chips.join("")}<button class="btn btn-ghost btn-sm" data-action="reset-filters">Filter zurücksetzen</button></div>`;
}

function filterLabel(key) {
  return { artist: "Interpret", album: "Album", genre: "Genre", year: "Jahr" }[key] || key;
}

function filterPanelHTML(app) {
  const options = app.filterOptions();
  return `
    <div class="filter-panel">
      ${Object.entries(options).map(([key, values]) => `
        <div class="filter-group">
          <strong>${esc(filterLabel(key))}</strong>
          <div class="filter-values">
            ${values.length
              ? values.map((value) => `<button class="chip${app.isFilterSelected(key, value) ? " selected" : ""}" data-action="toggle-filter" data-key="${key}" data-value="${esc(value)}">${esc(value)}</button>`).join("")
              : `<span class="muted" style="font-size:12px;padding-top:6px">Keine Werte</span>`}
          </div>
        </div>`).join("")}
      <div class="filter-foot"><button class="btn btn-ghost btn-sm" data-action="reset-filters">Zurücksetzen</button></div>
    </div>`;
}

export function searchHTML(app) {
  if (app.state.loading) return `<div class="view-inner">${loadingHTML("Bibliothek wird geladen …")}</div>`;
  if (app.state.libraryError && !app.state.tracks.length) return `<div class="view-inner">${errorHTML(app.state.libraryError, "load-library")}</div>`;
  const query = app.state.searchQuery.trim();
  const results = app.searchResults();
  return `
    <div class="view-inner">
      <div class="view-head">
        <div>
          <h1>Suche</h1>
          <div class="sub">${query ? `${plural(results.length, "Treffer", "Treffer")} für „${esc(query)}“` : "Titel, Interpret oder Album"}</div>
        </div>
      </div>
      ${query ? (results.length ? searchResultsHTML(app) : emptyHTML(`Keine Treffer für „${query}“.`, "Prüfe die Schreibweise oder suche nach Interpret oder Album.", "search")) : searchHintHTML()}
    </div>`;
}

function searchHintHTML() {
  return `<div class="search-hint">${icon("search")}<p>Suche nach Titel, Interpret oder Album.</p></div>`;
}

export function searchResultsHTML(app) {
  const results = app.searchResults();
  const albums = app.searchAlbums(results);
  const artists = app.searchArtists(results);
  const shown = app.state.searchShowAll ? results : results.slice(0, 8);
  return `
    <div class="section-title"><h2>Songs</h2></div>
    <div class="search-songs">${shown.map((track) => songRow(app, track)).join("")}</div>
    ${results.length > shown.length ? `<div class="show-all"><button class="btn btn-ghost btn-sm" data-action="show-all-songs">Alle ${results.length} Songs anzeigen</button></div>` : ""}
    ${albums.length ? `
      <div class="section-title"><h2>Alben</h2></div>
      <div class="search-strip">${albums.map((album) => albumTile(app, album)).join("")}</div>` : ""}
    ${artists.length ? `
      <div class="section-title"><h2>Künstler*innen</h2></div>
      <div class="search-strip">${artists.map((artist) => artistTile(app, artist)).join("")}</div>` : ""}
    <div style="height:16px"></div>`;
}

export function playlistHTML(app) {
  const state = app.state;
  const playlist = state.playlistDetail;
  if (state.playlistLoading) return `<div class="view-inner">${loadingHTML("Playlist wird geladen …")}</div>`;
  if (!playlist) {
    const retry = state.playlistErrorStatus !== 404;
    return `<div class="view-inner">${errorHTML(
      state.playlistError || "Diese Playlist wurde nicht gefunden.",
      retry ? "load-playlist" : "back-playlists",
      retry ? "Erneut versuchen" : "Zurück zu den Playlists",
    )}</div>`;
  }
  const songs = playlist.songs || [];
  const rows = songs.map((song) => {
    const track = app.trackById(song.track_id) || { id: song.track_id, title: song.title, artist: "", duration_ms: 0 };
    const current = app.isCurrentTrack(track);
    return `
      <div class="playlist-song-row${current ? " current" : ""}" data-action="play-playlist-song" data-id="${song.track_id}" data-position="${song.position}" role="button" tabindex="0">
        <div class="pos">${song.position}</div>
        ${monogram(track.title, "", 40)}
        <div style="min-width:0">
          <div class="title">${current ? eqMarkup() : ""}${esc(track.title)}</div>
          <div class="meta">${esc(artistOf(track))}</div>
        </div>
        <div class="dur muted" style="font-size:12.5px">${fmtDuration(track.duration_ms)}</div>
        <button class="btn-icon row-menu" data-action="remove-playlist-song" data-position="${song.position}" title="Aus Playlist entfernen" aria-label="Aus Playlist entfernen">${icon("trash")}</button>
      </div>`;
  }).join("");
  return `
    <div class="view-inner">
      <div class="playlist-detail-head">
        ${monogram(playlist.name, "", 140)}
        <div class="detail-text">
          <p class="eyebrow">Playlist</p>
          <h1>${esc(playlist.name)}</h1>
          <div class="meta">${plural(songs.length, "Song", "Songs")}</div>
          <div class="playlist-detail-actions">
            <button class="btn btn-primary" data-action="play-playlist" data-id="${playlist.id}" ${songs.length ? "" : "disabled"}>${icon("play-filled", "fill")} Playlist starten</button>
            <button class="btn btn-outline" data-action="shuffle-playlist" data-id="${playlist.id}" ${songs.length ? "" : "disabled"}>${icon("shuffle")} Zufällig</button>
            <button class="btn btn-ghost" data-action="add-playlist-songs" data-id="${playlist.id}">${icon("plus")} Songs hinzufügen</button>
            <button class="btn-icon" data-action="playlist-menu" data-id="${playlist.id}" title="Playlist-Aktionen" aria-label="Playlist-Aktionen">${icon("more-horizontal")}</button>
          </div>
        </div>
      </div>
      ${songs.length ? `<div class="playlist-song-list">${rows}</div>` : `<div class="playlist-empty">Diese Playlist hat noch keine Lieder.<br><button class="btn btn-outline" style="margin-top:12px" data-action="add-playlist-songs" data-id="${playlist.id}">${icon("plus")} Songs hinzufügen</button></div>`}
    </div>`;
}

export function queueHTML(app) {
  const state = app.state;
  return `
    <div class="queue-head">
      <div class="queue-tabs" role="tablist">
        <button class="queue-tab${state.queueTab === "queue" ? " active" : ""}" data-action="queue-tab" data-tab="queue" role="tab" aria-selected="${state.queueTab === "queue"}">${icon("queue", "sm")} Warteschlange</button>
        <button class="queue-tab${state.queueTab === "history" ? " active" : ""}" data-action="queue-tab" data-tab="history" role="tab" aria-selected="${state.queueTab === "history"}">${icon("clock", "sm")} Verlauf</button>
      </div>
      <button class="btn-icon" data-action="close-queue" title="Warteschlange schließen" aria-label="Warteschlange schließen">${icon("close")}</button>
    </div>
    <div class="queue-search" id="queue-search" ${state.queueTab === "history" ? "hidden" : ""}>
      <div class="search-field" role="search">
        ${icon("search", "sm")}
        <input id="queue-search-input" type="search" placeholder="Song suchen oder hinzufügen" autocomplete="off" value="${esc(state.queueQuery)}" aria-label="Song suchen oder hinzufügen">
        <button class="clear" data-action="clear-queue-search" aria-label="Suche leeren" ${state.queueQuery ? "" : "hidden"}>${icon("close", "sm")}</button>
      </div>
    </div>
    <div class="queue-body" id="queue-body">${queueBodyHTML(app)}</div>
    <div class="queue-foot" id="queue-foot" ${state.manualPositions.size ? "" : "hidden"}>
      <button class="btn btn-ghost btn-sm" data-action="clear-own-queue">${icon("trash", "sm")} Eigene Songs entfernen</button>
    </div>`;
}

export function queueBodyHTML(app) {
  const state = app.state;
  if (state.queueTab === "history") {
    if (!state.history.length) return `<div class="queue-empty">Noch nichts gespielt.</div>`;
    return `<div class="queue-list">${state.history.map((entry, index) => queueRowHTML(app, entry, { history: true, index, position: null })).join("")}</div>`;
  }

  const entries = state.queue;
  const current = app.currentEntry();
  const query = state.queueQuery.trim().toLowerCase();
  const suggestions = app.queueSuggestions().filter((track) => !query || app.trackTitle(track).toLowerCase().includes(query));
  const currentIndex = state.queueIndex;
  const upcoming = entries
    .map((entry, index) => ({ entry, index }))
    .filter(({ index }) => index !== currentIndex);
  const own = upcoming.filter(({ entry }) => entry.manual);
  const rest = upcoming.filter(({ entry }) => !entry.manual);
  const section = (title, sub = "") => `<div class="queue-section">${esc(title)}${sub ? ` <span class="muted">${esc(sub)}</span>` : ""}</div>`;
  return `
    ${query && suggestions.length ? `${section("Suchergebnisse")}${suggestions.map((track) => suggestionHTML(app, track)).join("")}` : ""}
    ${!entries.length ? `<div class="queue-empty">Füge Songs zur Warteschlange hinzu.</div>` : ""}
    ${current ? `${section("Wird gerade gespielt")}${queueRowHTML(app, current, { index: currentIndex, position: current.position })}` : ""}
    ${own.length ? `${section("Als Nächstes in der Warteschlange")}${own.map(({ entry, index }) => queueRowHTML(app, entry, { index, position: entry.position })).join("")}` : ""}
    ${rest.length ? `${section("Als Nächstes", state.queueOrigin ? `aus: ${state.queueOrigin.label}` : "")}${rest.map(({ entry, index }) => queueRowHTML(app, entry, { index, position: entry.position })).join("")}` : ""}
    ${!query && suggestions.length ? `${section("Vorschläge")}${suggestions.map((track) => suggestionHTML(app, track)).join("")}` : ""}`;
}

function suggestionHTML(app, track) {
  return `
    <div class="queue-suggestion" data-action="queue-suggest" data-id="${track.id}" role="button" tabindex="0">
      ${monogram(track.title, "", 32)}
      <div class="grow"><div class="name">${esc(track.title)}</div><div class="q-meta">${esc(artistOf(track))}</div></div>
      ${icon("plus", "sm")}
    </div>`;
}

function queueRowHTML(app, entry, { history = false, index = -1, position = null } = {}) {
  const track = app.trackForEntry(entry);
  const title = track?.title || entry.title || "";
  const artist = track ? artistOf(track) : entry.artist || "";
  const current = app.isCurrentEntry(entry);
  return `
    <div class="queue-row${current ? " current" : ""}" data-action="${history ? "queue-history-play" : "queue-play"}" data-index="${index}" data-track="${entry.track_id}" draggable="${history ? "false" : "true"}" data-q-index="${index}" role="button" tabindex="0">
      <span class="drag" data-drag-handle title="Ziehen">${history ? "" : icon("more-vertical", "sm")}</span>
      ${monogram(title, "", 40)}
      <div class="q-text">
        <div class="q-title">${current ? eqMarkup() : ""}${esc(title)}</div>
        <div class="q-meta">${esc(artist)}</div>
      </div>
      <span class="q-dur">${fmtDuration(track?.duration_ms || entry.duration_ms)}</span>
      ${history
        ? `<span></span>`
        : `<button class="btn-icon row-menu" data-action="queue-menu" data-index="${index}" data-position="${position ?? ""}" data-track="${entry.track_id}" title="Aktionen" aria-label="Aktionen für ${esc(title)}">${icon("more-horizontal")}</button>`}
    </div>`;
}

export function adminHTML(app) {
  const users = app.state.adminUsers || [];
  if (!users.length) return '<p class="muted">Keine Konten gefunden.</p>';
  return `<div style="display:grid;gap:10px">${users.map((user) => `
    <div style="display:flex;align-items:center;gap:12px;padding:10px 0;border-bottom:1px solid var(--border)">
      <div style="min-width:0;flex:1">
        <strong>${esc(user.username)}</strong>
        <div class="muted" style="font-size:12.5px">${user.role === "admin" ? "Administrator" : "Benutzer"}</div>
      </div>
      <button class="btn btn-ghost btn-sm" data-action="toggle-user-role" data-id="${user.id}">
        ${user.role === "admin" ? "Zu Benutzer machen" : "Zu Admin machen"}
      </button>
    </div>`).join("")}</div>`;
}

export function accountHTML(app) {
  const choice = app.state.themeChoice;
  const item = (value, label, iconName) => `
    <button class="chip${choice === value ? " selected" : ""}" data-action="theme-choice" data-theme="${value}">
      ${icon(iconName, "sm")} ${esc(label)}
    </button>`;
  return `
    <div style="display:flex;align-items:center;gap:12px;margin-bottom:16px">
      <span class="avatar" style="width:46px;height:46px;font-size:18px">${esc((app.state.user?.username || "?").slice(0, 1).toUpperCase())}</span>
      <div><strong style="font-size:16px">${esc(app.state.user?.username || "")}</strong><div class="muted" style="font-size:12.5px">Angemeldet auf diesem Server</div></div>
    </div>
    <p class="eyebrow" style="margin-bottom:8px">Darstellung</p>
    <div class="view-chips" style="margin-bottom:16px">
      ${item("system", "System", "monitor")}
      ${item("light", "Hell", "sun")}
      ${item("dark", "Dunkel", "moon")}
    </div>
    <div class="cf-label">
      <span>Akzentfarbe</span>
      <span class="muted" data-cf-hex style="font-size:12.5px"></span>
    </div>
    ${colorFieldHTML()}
    <p class="notice warn" data-cf-hint hidden>Hinweis: Diese Farbe hat wenig Kontrast zum Hintergrund. Texte, Knöpfe und dünne Linien bekommen deshalb einen besser lesbaren Ton.</p>
    <button class="btn btn-outline" data-action="accent-reset" style="margin-top:12px">${icon("refresh", "sm")} Zurücksetzen</button>
    ${app.state.user?.role === "admin" ? `<button class="btn btn-outline btn-block" data-action="open-admin" style="justify-content:flex-start;margin-top:8px">${icon("settings")} Administration</button>` : ""}
    <p class="eyebrow" style="margin:16px 0 8px">Hilfe</p>
    <button class="btn btn-outline btn-block" data-action="shortcuts" style="justify-content:flex-start">${icon("keyboard")} Tastenkürzel anzeigen</button>
    <button class="btn btn-outline btn-block" data-action="logout" style="justify-content:flex-start;margin-top:8px">${icon("arrow-left")} Abmelden</button>`;
}

const SHORTCUTS = [
  ["Leertaste", "Abspielen oder pausieren"],
  ["← / →", "5 Sekunden zurück oder vor"],
  ["Umschalt + ← / →", "Vorheriges oder nächstes Lied"],
  ["↑ / ↓", "Lauter oder leiser"],
  ["M", "Stumm schalten"],
  ["L", "Gefällt mir"],
  ["Q", "Warteschlange öffnen oder schließen"],
  ["P", "Player öffnen"],
  ["Strg/Cmd + K", "Suche fokussieren"],
  ["Esc", "Overlay schließen"],
  ["F1", "Diese Übersicht"],
];

export function shortcutsHTML() {
  return `
    <div style="display:grid;gap:8px">
      ${SHORTCUTS.map(([keys, action]) => `
        <div style="display:flex;gap:12px;align-items:center">
          <span class="badge" style="min-width:150px;justify-content:flex-start">${esc(keys)}</span>
          <span>${esc(action)}</span>
        </div>`).join("")}
    </div>
    <p class="muted" style="font-size:12.5px;margin-top:12px">Gelten, wenn kein Textfeld aktiv ist.</p>`;
}

export function addMenuHTML() {
  return `
    <div style="display:grid;gap:8px">
      <button class="btn btn-outline btn-block" data-action="create-playlist" style="justify-content:flex-start">${icon("playlist")} Playlist erstellen</button>
      <button class="btn btn-outline btn-block" data-action="pick-upload" style="justify-content:flex-start">${icon("upload")} Songs hochladen</button>
    </div>`;
}

export function loadingHTML(message) {
  return `<div class="loading-state">${message || "Wird geladen …"}</div>`;
}

export function emptyHTML(title, message, action = "", label = "") {
  const iconName = action === "upload" ? "upload" : action === "search" ? "search" : "library";
  return `
    <div class="empty-state">
      ${icon(iconName)}
      <h2>${esc(title)}</h2>
      <p>${esc(message)}</p>
      ${action ? `<button class="btn btn-outline" data-action="${action}">${icon(action === "upload" ? "upload" : action === "create-playlist" ? "plus" : "search")} ${esc(label || (action === "upload" ? "Song hochladen" : "Los"))}</button>` : ""}
    </div>`;
}

export function errorHTML(message, action = "", label = "Erneut versuchen") {
  return `
    <div class="empty-state">
      ${icon("alert")}
      <h2>Das hat nicht geklappt.</h2>
      <p>${esc(message)}</p>
      ${action ? `<button class="btn btn-outline" data-action="${action}">${esc(label)}</button>` : ""}
    </div>`;
}

function greeting() {
  const hour = new Date().getHours();
  if (hour < 11) return "Guten Morgen";
  if (hour < 18) return "Guten Nachmittag";
  return "Guten Abend";
}

export { clock };
