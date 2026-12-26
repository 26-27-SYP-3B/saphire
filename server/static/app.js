import { ApiError, createApi } from "./api.js";
import { mountColorField } from "./colorfield.js";
import { icon } from "./icons.js";
import { carryManualPositions, serverRemovalTarget } from "./queue_ops.js";
import * as ui from "./ui.js";
import * as views from "./views.js";

const SESSION_KEY = "saphire.session";
const LIKES_KEY = "saphire.likes";
const VOLUME_KEY = "saphire.volume";
// The server refuses a queue with more entries; the page offers no action it knows will fail.
const QUEUE_LIMIT = 200;

const state = {
  session: loadSession(),
  user: null,
  tracks: [],
  playlists: [],
  queue: [],
  queueIndex: -1,
  queueOrigin: null,
  originTracks: [],
  manualPositions: new Set(),
  history: [],
  loading: false,
  libraryError: null,
  library: {
    view: "songs",
    query: "",
    sort: "title",
    asc: true,
    grid: false,
    filtersOpen: false,
    filters: { artist: [], album: [], genre: [], year: [] },
  },
  searchQuery: "",
  searchShowAll: false,
  searchRemote: [],
  searchReady: false,
  searchFailed: false,
  searchGeneration: 0,
  searchTimer: null,
  adminUsers: [],
  route: "home",
  playlistId: null,
  playlistDetail: null,
  playlistLoading: false,
  playlistError: null,
  playlistErrorStatus: 0,
  queueOpen: false,
  queueTab: "queue",
  queueLocal: false,
  queueQuery: "",
  playing: false,
  position: 0,
  duration: 0,
  volume: loadVolume(),
  shuffle: false,
  repeat: false,
  liked: loadLikes(),
  themeChoice: ui.themeChoice(),
  topbarBuilt: false,
  authMode: "login",
  authError: "",
  authBusy: false,
  authChecking: false,
  seeking: false,
  audioTrackId: null,
  uploads: [],
  pickerQuery: "",
  pickerPlaylistId: null,
  lastVolume: loadVolume() || 0.8,
};

const api = createApi(() => state.session);
// A response that started before a logout or a newer intent must not write into the page:
// the generations make that late answer a no-op instead of another user's data.
let playbackGeneration = 0;
let playlistGeneration = 0;
let sessionGeneration = 0;
// Only a newer fill (or a logout) cancels an older fill. A selection is handled by reconciling
// with the server queue instead, because the fill already replaced that queue.
let fillGeneration = 0;
// The library filters the address owns are cleared when the next library visit follows one
// that named an album or artist. The flags survive a detour through Home or Search.
let lastLibraryNarrowed = false;
// Bumped whenever the queue actually changes, so a refresh that started earlier cannot apply a
// pre-fill snapshot over the new queue.
let queueGeneration = 0;
// A read must not apply while a remove/clear write is in flight, or the same row could be
// taken out twice after a refresh that already saw the delete.
let queueWrites = 0;
let progressGeneration = 0;
let progressRestorePending = false;
let lastProgressSave = 0;
const audio = new Audio();
audio.preload = "metadata";
audio.volume = state.volume;

const app = {
  state,
  albums,
  artists,
  trackById,
  trackForEntry,
  trackTitle,
  isCurrentTrack,
  isCurrentEntry,
  isLikedTrack,
  isLikedCurrent,
  currentEntry,
  currentTrack,
  visibleTracks,
  filterOptions,
  isFilterSelected,
  activeFilterCount,
  searchResults,
  searchAlbums,
  searchArtists,
  queueSuggestions,
  playlistTracks,
  queueLimit: QUEUE_LIMIT,
};

window.saphireApp = app;

/* ======================================================================
   Boot and session
   ====================================================================== */

function boot() {
  ui.applyTheme(state.themeChoice);
  repaintFavicon();
  bindStaticEvents();
  watchSystemTheme();
  setAuthMode("login", { focus: false });
  if (!state.session) {
    showAuth();
    return;
  }
  restoreSession();
}

async function restoreSession() {
  const token = state.session?.token;
  state.authChecking = true;
  state.authError = "";
  showAuth();
  try {
    const user = await api.me();
    if (state.session?.token !== token) return;
    state.user = user;
    let refreshWarning = "";
    try {
      const refreshed = await api.refreshStreamToken(state.session?.streamToken || "");
      if (state.session?.token !== token) return;
      state.session.streamToken = refreshed.stream_token;
      state.session.expiresAt = Number(refreshed.expires_at || state.session.expiresAt);
      saveSession(state.session);
    } catch (refreshError) {
      if (refreshError.status === 401) throw refreshError;
      // A valid session is still useful when only the optional stream-token refresh fails.
      refreshWarning = refreshError.message;
    }
    state.authChecking = false;
    showApp();
    if (refreshWarning) ui.toast(refreshWarning, { tone: "error" });
    await loadData();
    applyRoute({ initial: true });
  } catch (error) {
    state.authChecking = false;
    if (error.status === 401) {
      saveSession(null);
      state.session = null;
      state.authError = "Deine Sitzung ist abgelaufen. Bitte melde dich erneut an.";
    } else {
      state.authError = error.message;
    }
    showAuth();
  }
}

async function loadData() {
  if (!state.user) return;
  const generation = sessionGeneration;
  const queueVersion = queueGeneration;
  state.loading = true;
  state.libraryError = null;
  renderAll();
  try {
    const [tracks, playlists, queue] = await Promise.all([
      api.tracks(),
      api.playlists(),
      api.queue(),
    ]);
    if (generation !== sessionGeneration || !state.user) return;
    state.tracks = Array.isArray(tracks) ? tracks : [];
    state.playlists = Array.isArray(playlists) ? playlists : [];
    if (queueVersion === queueGeneration && queueWrites === 0) {
      // The loaded queue is not the one the player may still be following; start clean.
      stopAudio();
      state.manualPositions.clear();
      state.queue = (Array.isArray(queue) ? queue : []).map(withManual);
      state.queueIndex = -1;
      state.queueOrigin = null;
      state.originTracks = [];
      state.queueLocal = false;
      queueGeneration += 1;
    }
  } catch (error) {
    if (generation !== sessionGeneration) return;
    if (error.status === 401) {
      logout("Deine Sitzung ist abgelaufen. Bitte melde dich erneut an.");
      return;
    }
    state.libraryError = error.message;
    ui.toast(error.message, { tone: "error" });
  } finally {
    if (generation === sessionGeneration) {
      state.loading = false;
      if (state.user) renderAll();
    }
  }
}

async function authenticate(event) {
  event?.preventDefault();
  if (state.authBusy) return;
  const username = document.getElementById("auth-username").value.trim().toLowerCase();
  const password = document.getElementById("auth-password").value;
  if (username.length < 3 || username.length > 32) {
    state.authError = "Der Benutzername muss 3 bis 32 Zeichen haben.";
    renderAuth();
    return;
  }
  if (password.length < 8) {
    state.authError = "Das Passwort muss mindestens 8 Zeichen haben.";
    renderAuth();
    return;
  }

  state.authBusy = true;
  state.authError = "";
  renderAuth();
  try {
    if (state.authMode === "register") {
      await api.register(username, password);
    }
    const login = await api.login(username, password);
    if (!login || !login.token || !login.stream_token) {
      throw new ApiError("Der Server hat keine Sitzung zurückgegeben.");
    }
    state.session = {
      token: login.token,
      streamToken: login.stream_token,
      expiresAt: Number(login.expires_at || 0),
    };
    saveSession(state.session);
    sessionGeneration += 1;
    state.user = await api.me();
    state.authBusy = false;
    state.authChecking = false;
    state.authError = "";
    document.getElementById("auth-password").value = "";
    showApp();
    await loadData();
    if (state.user) applyRoute({ initial: true });
  } catch (error) {
    state.authBusy = false;
    state.authError = error.message;
    if (error.status === 401 || error.status === 409) {
      // The server's message is exact enough; keep the form the user just filled.
    }
    renderAuth();
  }
}

function showAuth() {
  document.getElementById("app").hidden = true;
  document.getElementById("auth").hidden = false;
  state.topbarBuilt = false;
  closeQueue();
  closeFullPlayer();
  renderAuth();
}

function showApp() {
  document.getElementById("auth").hidden = true;
  document.getElementById("app").hidden = false;
  state.topbarBuilt = false;
  renderAll();
}

// Ends the session on the server before the token is dropped here, so a token that leaked out
// of this browser stops working instead of living on for the rest of its 24 h. Best effort: a
// browser that is offline still logs out, and the token expires on its own.
function revokeSession() {
  const token = state.session?.token;
  if (!token) return;
  fetch("/api/logout", { method: "POST", headers: { Authorization: `Bearer ${token}` } }).catch(() => {});
}

function logout(message = "", { resetRoute = false } = {}) {
  revokeSession();
  playbackGeneration += 1;
  playlistGeneration += 1;
  sessionGeneration += 1;
  state.searchGeneration += 1;
  if (state.searchTimer) clearTimeout(state.searchTimer);
  state.searchRemote = [];
  state.searchReady = false;
  state.searchFailed = false;
  state.adminUsers = [];
  progressGeneration += 1;
  queueGeneration += 1;
  fillGeneration += 1;
  saveSession(null);
  state.session = null;
  state.user = null;
  state.tracks = [];
  state.playlists = [];
  state.queue = [];
  state.queueIndex = -1;
  state.queueOrigin = null;
  state.originTracks = [];
  state.manualPositions.clear();
  state.queueLocal = false;
  state.history = [];
  state.libraryError = null;
  state.playlistDetail = null;
  state.playlistId = null;
  state.playlistErrorStatus = 0;
  state.loading = false;
  state.authMode = "login";
  state.authBusy = false;
  state.authChecking = false;
  state.authError = message || "";
  state.searchQuery = "";
  state.searchShowAll = false;
  state.library = {
    view: "songs",
    query: "",
    sort: "title",
    asc: true,
    grid: false,
    filtersOpen: false,
    filters: { artist: [], album: [], genre: [], year: [] },
  };
  stopAudio();
  closeQueue();
  closeFullPlayer();
  ui.closeDialog();
  closePopover();
  if (resetRoute) {
    // The next person on this browser starts at home, not on the previous person's playlist.
    state.route = "home";
    lastLibraryNarrowed = false;
    history.replaceState(null, "", `${location.pathname}${location.search}#/home`);
  }
  showAuth();
}

function renderAuth() {
  const title = document.getElementById("auth-title");
  const sub = document.getElementById("auth-sub");
  const form = document.getElementById("auth-form");
  const toggleWrap = document.querySelector(".auth-switch");
  const toggle = document.getElementById("auth-toggle");
  const switchText = document.getElementById("auth-switch-text");
  const submit = document.getElementById("auth-submit");
  const error = document.getElementById("auth-error");
  const username = document.getElementById("auth-username");
  const password = document.getElementById("auth-password");
  if (!title) return;

  if (state.authChecking) {
    title.textContent = "Willkommen zurück";
    sub.textContent = "Deine Sitzung wird geprüft …";
    form.hidden = true;
    toggleWrap.hidden = true;
    error.hidden = true;
    return;
  }

  form.hidden = false;
  toggleWrap.hidden = false;
  const register = state.authMode === "register";
  title.textContent = register ? "Konto anlegen" : "Anmelden";
  sub.textContent = register
    ? "Ein Benutzername, ein Passwort, mehr braucht Saphire nicht."
    : "Deine Bibliothek, Warteschlange und Playlists auf jedem Gerät.";
  submit.textContent = state.authBusy
    ? (register ? "Konto wird angelegt …" : "Wird angemeldet …")
    : (register ? "Registrieren" : "Anmelden");
  submit.disabled = state.authBusy;
  username.disabled = state.authBusy;
  password.disabled = state.authBusy;
  password.autocomplete = register ? "new-password" : "current-password";
  switchText.textContent = register ? "Schon ein Konto?" : "Noch kein Konto?";
  toggle.textContent = register ? "Anmelden" : "Registrieren";
  error.hidden = !state.authError;
  error.textContent = state.authError;

  if (register) {
    password.setAttribute("minlength", "8");
  }
}

function setAuthMode(mode, { focus = true } = {}) {
  state.authMode = mode;
  state.authError = "";
  renderAuth();
  if (focus) {
    const input = document.getElementById(mode === "register" ? "auth-username" : "auth-username");
    input?.focus();
  }
}

/* ======================================================================
   Routing
   ====================================================================== */

function parseRoute() {
  let raw = location.hash.replace(/^#/, "");
  if (!raw || raw === "/") raw = "/home";
  const [path, queryString] = raw.split("?");
  const params = new URLSearchParams(queryString || "");
  const parts = path.split("/").filter(Boolean);
  if (!parts.length) return { name: "home", params };
  if (parts[0] === "search") return { name: "search", params };
  if (parts[0] === "library") return { name: "library", params };
  if (parts[0] === "playlists") {
    const id = Number(parts[1]);
    if (Number.isFinite(id) && id > 0) return { name: "playlist", id, params };
    return { name: "library", params, view: "playlists" };
  }
  return { name: "home", params };
}

function libraryHash(view) {
  return view === "songs" ? "#/library" : `#/library?view=${view}`;
}

function clearUrlNarrowing(key = "") {
  const raw = location.hash.replace(/^#/, "");
  if (!raw.startsWith("/library")) return;
  const [path, queryString] = raw.split("?");
  const params = new URLSearchParams(queryString || "");
  if (!params.has("album") && !params.has("artist")) return;
  if (key === "album" || key === "artist") params.delete(key);
  else {
    params.delete("album");
    params.delete("artist");
  }
  const suffix = params.toString();
  history.replaceState(
    null,
    "",
    `${location.pathname}${location.search}#${path}${suffix ? `?${suffix}` : ""}`,
  );
  lastLibraryNarrowed = params.has("album") || params.has("artist");
}

function navigate(path, { replace = false } = {}) {
  const target = path.startsWith("#") ? path : `#${path}`;
  if (location.hash === target) {
    applyRoute();
    return;
  }
  if (replace) {
    history.replaceState(null, "", `${location.pathname}${location.search}${target}`);
    applyRoute();
  } else {
    location.hash = target;
  }
}

function applyRoute({ initial = false } = {}) {
  if (!state.user) return;
  // A fresh login has no hash yet; give the app one address so a reload lands in the same view.
  if (!location.hash) {
    history.replaceState(null, "", `${location.pathname}${location.search}#/home`);
  }
  const route = parseRoute();
  state.route = route.name;
  state.playlistId = route.name === "playlist" ? route.id : null;

  if (route.name === "library") {
    const view = route.params.get("view");
    const album = route.params.get("album");
    const artist = route.params.get("artist");
    const known = ["songs", "playlists", "albums", "artists"].includes(view);
    const narrowed = Boolean(album || artist);
    const leftNarrowedView = lastLibraryNarrowed;
    state.library.view = narrowed
      ? "songs"
      : route.view === "playlists"
        ? "playlists"
        : known
          ? view
          : "songs";
    // The address owns the album/artist narrowing and the tab. The panel filters (genre,
    // year) and the song search are not in the address, so navigating the library must not
    // throw them away; only opening one album or artist starts a fresh narrowed view, and
    // only an address that named an album/artist clears that filter on the way back.
    state.library.filters = {
      ...state.library.filters,
      artist: narrowed ? (artist ? [artist] : []) : leftNarrowedView ? [] : state.library.filters.artist,
      album: narrowed ? (album ? [album] : []) : leftNarrowedView ? [] : state.library.filters.album,
      ...(narrowed ? { genre: [], year: [] } : {}),
    };
    if (narrowed) state.library.query = "";
    state.library.filtersOpen = false;
    lastLibraryNarrowed = narrowed;
  }

  closePopover();
  const viewElement = document.getElementById("view");
  if (viewElement) viewElement.scrollTop = 0;
  if (route.name === "playlist") {
    const loaded = state.playlistDetail && state.playlistDetail.id === route.id;
    if (loaded && !state.playlistLoading) {
      renderAll();
    } else {
      loadPlaylist(route.id);
    }
    return;
  }

  state.playlistDetail = null;
  state.playlistError = null;
  renderAll();

  if (route.name === "search" && !initial) {
    // A route change into search should put the cursor where the person will type.
    const input = document.getElementById("global-search");
    input?.focus();
  }
  if (initial) {
    const input = document.getElementById("global-search");
    if (route.name === "search") input?.focus();
  }
}

async function loadPlaylist(id) {
  const generation = ++playlistGeneration;
  const session = sessionGeneration;
  state.playlistId = id;
  state.playlistLoading = true;
  state.playlistDetail = null;
  state.playlistError = null;
  state.playlistErrorStatus = 0;
  renderAll();
  try {
    const detail = await api.playlist(id);
    if (generation !== playlistGeneration || session !== sessionGeneration) return;
    state.playlistDetail = detail;
  } catch (error) {
    if (generation !== playlistGeneration || session !== sessionGeneration) return;
    if (error.status === 401) {
      logout("Deine Sitzung ist abgelaufen. Bitte melde dich erneut an.");
      return;
    }
    state.playlistError = error.message;
    state.playlistErrorStatus = error.status || 0;
  }
  state.playlistLoading = false;
  renderAll();
}

function refreshPlaylistDetail() {
  if (state.playlistId) loadPlaylist(state.playlistId);
}

/* ======================================================================
   Derived data
   ====================================================================== */

function trackById(id) {
  const numeric = Number(id);
  return state.tracks.find((track) => track.id === numeric) || null;
}

function trackForEntry(entry) {
  const library = trackById(entry.track_id);
  if (!library) {
    return {
      id: entry.track_id,
      title: entry.title || `Song ${entry.track_id}`,
      artist: entry.artist || "",
      album: entry.album || "",
      duration_ms: entry.duration_ms || 0,
      uploaded_at: 0,
    };
  }
  return {
    ...library,
    title: entry.title || library.title,
    artist: entry.artist || library.artist,
    duration_ms: entry.duration_ms || library.duration_ms,
  };
}

function trackTitle(track) {
  return track?.title || "";
}

function currentEntry() {
  return state.queue[state.queueIndex] || null;
}

function currentTrack() {
  const entry = currentEntry();
  return entry ? trackForEntry(entry) : null;
}

function isCurrentEntry(entry) {
  const current = currentEntry();
  if (!current || !entry) return false;
  return current === entry || (
    current.track_id === entry.track_id &&
    current.position === entry.position
  );
}

function isCurrentTrack(track, entry = null) {
  if (!track) return false;
  if (entry) {
    return state.queueIndex >= 0 && entry.track_id === track.id && isCurrentEntry(entry);
  }
  const current = currentEntry();
  return Boolean(current && current.track_id === track.id);
}

function likeKey(track) {
  return track?.id != null ? `server:${track.id}` : "";
}

function isLikedTrack(track) {
  return Boolean(track && state.liked.has(likeKey(track)));
}

function isLikedCurrent() {
  return isLikedTrack(currentTrack());
}

function albums() {
  const groups = new Map();
  for (const track of state.tracks) {
    const name = (track.album || "").trim() || "Unbekannt";
    const known = groups.get(name);
    if (!known) {
      groups.set(name, {
        name,
        artist: ui.artistOf(track),
        count: 1,
        first: track,
      });
    } else {
      known.count += 1;
    }
  }
  return [...groups.values()].sort((a, b) => a.name.localeCompare(b.name, "de"));
}

function artists() {
  const groups = new Map();
  for (const track of state.tracks) {
    const name = ui.artistOf(track);
    const known = groups.get(name);
    if (known) known.count += 1;
    else groups.set(name, { name, count: 1 });
  }
  return [...groups.values()].sort((a, b) => a.name.localeCompare(b.name, "de"));
}

function libraryFilterValue(track, key) {
  if (key === "artist") return ui.artistOf(track);
  if (key === "album") return (track.album || "").trim() || "Unbekannt";
  if (key === "genre") return (track.genre || "").trim() || "Unbekannt";
  return track.year ? String(track.year) : "Unbekannt";
}

function matchesFilters(track) {
  for (const [key, values] of Object.entries(state.library.filters)) {
    if (!values.length) continue;
    if (!values.includes(libraryFilterValue(track, key))) return false;
  }
  return true;
}

function sortedTracks(tracks) {
  return [...tracks].sort((a, b) => {
    const byTitle = a.title.localeCompare(b.title, "de", { sensitivity: "base" });
    return byTitle || a.id - b.id;
  });
}

function visibleTracks() {
  const query = state.library.query.trim().toLowerCase();
  let rows = state.tracks.filter((track) => {
    if (query) {
      const haystack = `${track.title} ${track.artist || ""} ${track.album || ""}`.toLowerCase();
      if (!haystack.includes(query)) return false;
    }
    return matchesFilters(track);
  });
  rows = [...rows];
  const direction = state.library.asc ? 1 : -1;
  rows.sort((a, b) => {
    let result = 0;
    if (state.library.sort === "artist") {
      result = ui.artistOf(a).localeCompare(ui.artistOf(b), "de", { sensitivity: "base" });
      if (!result) result = a.title.localeCompare(b.title, "de", { sensitivity: "base" });
    } else if (state.library.sort === "uploaded") {
      result = (b.uploaded_at || 0) - (a.uploaded_at || 0);
      if (!result) result = b.id - a.id;
    } else {
      result = a.title.localeCompare(b.title, "de", { sensitivity: "base" });
      if (!result) result = a.id - b.id;
    }
    return result * direction;
  });
  return rows;
}

function filterOptions() {
  const result = { artist: new Set(), album: new Set(), genre: new Set(), year: new Set() };
  for (const track of state.tracks) {
    for (const key of Object.keys(result)) result[key].add(libraryFilterValue(track, key));
  }
  return Object.fromEntries(
    Object.entries(result).map(([key, values]) => [key, [...values].sort((a, b) => a.localeCompare(b, "de"))]),
  );
}

function isFilterSelected(key, value) {
  return state.library.filters[key]?.includes(value) || false;
}

function activeFilterCount() {
  return Object.values(state.library.filters).reduce((sum, values) => sum + values.length, 0);
}

function localSearchResults() {
  const query = state.searchQuery.trim().toLowerCase();
  if (!query) return [];
  return state.tracks.filter((track) => (
    track.title.toLowerCase().includes(query) ||
    (track.artist || "").toLowerCase().includes(query) ||
    (track.album || "").toLowerCase().includes(query)
  ));
}

function searchResults() {
  const query = state.searchQuery.trim().toLowerCase();
  if (!query) return [];
  if (state.searchReady && !state.searchFailed && state.searchQuery.trim().toLowerCase() === query) {
    return state.searchRemote;
  }
  return localSearchResults();
}

function scheduleServerSearch() {
  state.searchGeneration += 1;
  const generation = state.searchGeneration;
  if (state.searchTimer) clearTimeout(state.searchTimer);
  state.searchRemote = [];
  state.searchReady = false;
  state.searchFailed = false;
  const query = state.searchQuery.trim();
  if (!query) {
    renderSearchOnly();
    return;
  }
  state.searchTimer = setTimeout(async () => {
    try {
      const result = await api.searchTracks(query);
      if (generation !== state.searchGeneration || query !== state.searchQuery.trim()) return;
      state.searchRemote = Array.isArray(result?.items) ? result.items : [];
      state.searchReady = true;
      state.searchFailed = false;
    } catch (_) {
      if (generation !== state.searchGeneration) return;
      // The loaded library remains a fallback for older servers and rate limits.
      state.searchFailed = true;
      state.searchReady = false;
    }
    renderSearchOnly();
  }, 350);
}

function searchAlbums(results) {
  const matched = new Map();
  for (const track of results) {
    const name = (track.album || "").trim();
    if (!name) continue;
    const known = matched.get(name);
    if (known) known.count += 1;
    else matched.set(name, { name, artist: ui.artistOf(track), count: 1 });
  }
  const totals = new Map(albums().map((album) => [album.name, album.count]));
  return [...matched.values()].map((album) => ({
    ...album,
    count: totals.get(album.name) || album.count,
  }));
}

function searchArtists(results) {
  const matched = new Map();
  for (const track of results) {
    const name = ui.artistOf(track);
    const known = matched.get(name);
    if (known) known.count += 1;
    else matched.set(name, { name, count: 1 });
  }
  const totals = new Map(artists().map((artist) => [artist.name, artist.count]));
  return [...matched.values()].map((artist) => ({
    ...artist,
    count: totals.get(artist.name) || artist.count,
  }));
}

function queueSuggestions() {
  // A playlist is the list the queue came from while it is playing; every other source
  // (the library, a single track) is offered the library.
  const source = state.queueOrigin?.source === "playlist" && state.originTracks.length
    ? state.originTracks
    : state.tracks;
  return source.slice(0, 40);
}

function playlistTracks(playlist) {
  if (!playlist?.songs) return [];
  return playlist.songs.map((song) => trackById(song.track_id) || {
    id: song.track_id,
    title: song.title,
    artist: "",
    album: "",
    duration_ms: 0,
  });
}

function clearQueueMarks() {
  // The queue is about to be replaced by a fill; marks and the source label from the old
  // queue do not describe the new rows.
  state.manualPositions.clear();
  for (const entry of state.queue) entry.manual = false;
  state.queueLocal = false;
  state.queueOrigin = null;
  state.originTracks = [];
  queueGeneration += 1;
}

function withManual(entry) {
  // Keyed by position: appending a song that is already in the queue marks only the new copy,
  // not the copy the fill brought in.
  return state.manualPositions.has(Number(entry.position))
    ? { ...entry, manual: true }
    : { ...entry, manual: false };
}

/* ======================================================================
   Playback
   ====================================================================== */

async function restorePlaybackProgress(trackId) {
  const generation = ++progressGeneration;
  progressRestorePending = true;
  try {
    const progress = await api.playbackProgress(trackId);
    if (generation !== progressGeneration || state.audioTrackId !== trackId) return;
    const apply = () => {
      if (generation !== progressGeneration || state.audioTrackId !== trackId) return;
      const target = Math.max(0, Number(progress.position_ms || 0) / 1000);
      if (target > 0 && (!Number.isFinite(audio.duration) || target < audio.duration)) {
        try { audio.currentTime = target; } catch (_) {}
      }
      progressRestorePending = false;
    };
    if (audio.readyState >= 1) apply();
    else audio.addEventListener("loadedmetadata", apply, { once: true });
  } catch (_) {
    // Progress is an enhancement; a failed restore must not prevent playback.
    if (generation === progressGeneration) progressRestorePending = false;
  }
}

function savePlaybackProgress(force = false) {
  const trackId = state.audioTrackId;
  if (!trackId || !state.session || progressRestorePending) return;
  const now = Date.now();
  if (!force && now - lastProgressSave < 5000) return;
  lastProgressSave = now;
  const positionMs = Math.max(0, Math.round((audio.currentTime || 0) * 1000));
  api.savePlaybackProgress(trackId, positionMs).catch(() => {});
}

async function playCurrent() {
  const entry = currentEntry();
  if (!entry || !state.session || !state.user) {
    stopAudio();
    return;
  }
  const track = trackForEntry(entry);
  state.duration = (track?.duration_ms || entry.duration_ms || 0) / 1000;
  state.position = 0;
  if (state.audioTrackId !== entry.track_id) {
    state.audioTrackId = entry.track_id;
    audio.src = api.streamUrl(entry.track_id);
    audio.load();
    lastProgressSave = 0;
    restorePlaybackProgress(entry.track_id);
  }
  try {
    await audio.play();
  } catch (error) {
    // A newer track replaced audio.src while this play() was pending; that is not a failure.
    if (error?.name === "AbortError") return;
    if (error?.name === "NotAllowedError") {
      ui.toast("Der Browser blockiert die Wiedergabe. Drücke noch einmal auf Abspielen.");
    } else {
      ui.toast("Das Lied konnte nicht abgespielt werden.", { tone: "error" });
    }
  }
  renderPlayer();
  renderView();
  renderQueueBody();
  renderFullPlayerIfOpen();
  updateMediaSession(track);
}

function stopAudio() {
  progressGeneration += 1;
  progressRestorePending = false;
  audio.pause();
  audio.removeAttribute("src");
  audio.load();
  state.audioTrackId = null;
  state.playing = false;
  state.position = 0;
  state.duration = 0;
  renderPlayer();
  updateProgressUI();
}

function togglePlay() {
  if (!currentEntry()) {
    if (state.queue.length) {
      state.queueIndex = 0;
      playCurrent();
    } else {
      ui.toast("Die Warteschlange ist leer.");
    }
    return;
  }
  if (!state.audioTrackId) {
    // The row is selected but its source was cleared (for example after removing the previous
    // current row); starting playback means loading it first, not calling play() on nothing.
    playCurrent();
    return;
  }
  if (state.playing) {
    audio.pause();
    return;
  }
  const duration = state.duration || audio.duration || 0;
  if (duration > 0 && (audio.ended || (audio.currentTime || 0) >= duration - 0.05)) {
    seekTo(0);
  }
  audio.play().catch((error) => {
    if (error?.name !== "AbortError") {
      ui.toast("Das Lied konnte nicht abgespielt werden.", { tone: "error" });
    }
  });
}

function pauseIfPlaying() {
  if (state.playing) audio.pause();
}

function seekTo(seconds) {
  if (!currentEntry()) return;
  const duration = state.duration || audio.duration || 0;
  const target = ui.clamp(Number(seconds) || 0, 0, duration);
  try {
    audio.currentTime = target;
  } catch (_) {}
  state.position = target;
  updateProgressUI();
}

function setVolume(value, { persist = true } = {}) {
  const next = ui.clamp(Number(value) || 0, 0, 1);
  state.volume = next;
  audio.volume = next;
  if (next > 0) state.lastVolume = next;
  if (persist) {
    try {
      localStorage.setItem(VOLUME_KEY, String(next));
    } catch (_) {}
  }
  updateVolumeUI();
}

function toggleMute() {
  if (state.volume === 0) setVolume(state.lastVolume || 0.8);
  else {
    state.lastVolume = state.volume;
    setVolume(0);
  }
  renderPlayer();
}

function remember(entry) {
  if (!entry) return;
  const first = state.history[0];
  if (first && first.track_id === entry.track_id && first.position === entry.position) return;
  state.history.unshift({ ...entry });
  state.history = state.history.slice(0, 50);
}

async function nextTrack({ automatic = false } = {}) {
  if (!state.queue.length) return;
  if (automatic && state.repeat) {
    seekTo(0);
    audio.play().catch(() => {});
    return;
  }
  remember(currentEntry());
  let nextIndex = state.queueIndex + 1;
  if (state.shuffle) {
    nextIndex = randomIndex();
  }
  if (nextIndex < 0 || nextIndex >= state.queue.length) {
    audio.pause();
    state.playing = false;
    state.position = state.duration;
    renderPlayer();
    updateProgressUI();
    ui.toast("Die Warteschlange ist zu Ende.");
    return;
  }
  playbackGeneration += 1;
  state.queueIndex = nextIndex;
  await playCurrent();
}

function previousTrack() {
  if (!currentEntry()) return;
  if ((audio.currentTime || 0) > 3) {
    seekTo(0);
    return;
  }
  if (state.queueIndex <= 0) {
    seekTo(0);
    return;
  }
  playbackGeneration += 1;
  remember(currentEntry());
  state.queueIndex -= 1;
  playCurrent();
}

function randomIndex() {
  if (state.queue.length <= 1) return state.queueIndex;
  let index = state.queueIndex;
  while (index === state.queueIndex) {
    index = Math.floor(Math.random() * state.queue.length);
  }
  return index;
}

function toggleLike() {
  const track = currentTrack();
  if (!track) return;
  const key = likeKey(track);
  if (state.liked.has(key)) state.liked.delete(key);
  else state.liked.add(key);
  saveLikes();
  renderPlayer();
  renderView();
  renderQueueBody();
  renderFullPlayerIfOpen();
}

function updateMediaSession(track) {
  if (!("mediaSession" in navigator)) return;
  try {
    navigator.mediaSession.metadata = new MediaMetadata({
      title: track.title || "",
      artist: ui.artistOf(track),
      album: track.album || "",
    });
    navigator.mediaSession.setActionHandler("play", () => togglePlay());
    navigator.mediaSession.setActionHandler("pause", () => pauseIfPlaying());
    navigator.mediaSession.setActionHandler("previoustrack", () => previousTrack());
    navigator.mediaSession.setActionHandler("nexttrack", () => nextTrack());
    navigator.mediaSession.setActionHandler("seekto", (details) => seekTo(details.seekTime));
  } catch (_) {}
}

/* ---------- Queue fills ---------- */

async function playTrack(trackId) {
  const fill = ++fillGeneration;
  const generation = ++playbackGeneration;
  remember(currentEntry());
  try {
    const entries = await api.fillQueue("track", Number(trackId));
    if (fill !== fillGeneration) return;
    if (generation !== playbackGeneration) {
      clearQueueMarks();
      await refreshQueue();
      return;
    }
    const track = trackById(trackId);
    state.manualPositions.clear();
    state.queueLocal = false;
    state.queue = (entries || []).map(withManual);
    state.queueOrigin = { source: "track", id: Number(trackId), label: track?.title || "ein Lied" };
    state.originTracks = track ? [track] : (entries || []).map(trackForEntry);
    state.queueIndex = state.queue.length ? 0 : -1;
    queueGeneration += 1;
    if (state.queueIndex >= 0) await playCurrent();
    else renderPlayer();
    renderQueue();
    renderView();
  } catch (error) {
    if (generation === playbackGeneration) handleError(error);
  }
}

async function playLibrary({ shuffle = false } = {}) {
  if (state.tracks.length > QUEUE_LIMIT) {
    ui.toast(`Die Warteschlange fasst höchstens ${QUEUE_LIMIT} Songs. Spiele eine Playlist oder einen einzelnen Song.`, { tone: "error" });
    return;
  }
  const fill = ++fillGeneration;
  const generation = ++playbackGeneration;
  remember(currentEntry());
  try {
    const entries = await api.fillQueue("library");
    if (fill !== fillGeneration) return;
    if (generation !== playbackGeneration) {
      clearQueueMarks();
      await refreshQueue();
      return;
    }
    // The library header only offers Play on an unfiltered list; the home hero always
    // means the whole library, even after a filter was used and the page changed.
    const order = state.route === "home" ? sortedTracks(state.tracks) : visibleTracks();
    const byId = new Map((entries || []).map((entry) => [entry.track_id, entry]));
    const ordered = [];
    for (const track of order) {
      const entry = byId.get(track.id);
      if (entry) {
        ordered.push(entry);
        byId.delete(track.id);
      }
    }
    ordered.push(...byId.values());
    if (shuffle) shuffleArray(ordered);
    state.manualPositions.clear();
    state.queueLocal = false;
    state.queue = ordered.map(withManual);
    state.queueOrigin = { source: "library", id: null, label: "die ganze Bibliothek" };
    state.originTracks = order.length ? order : state.tracks;
    state.shuffle = shuffle;
    state.queueIndex = state.queue.length ? 0 : -1;
    queueGeneration += 1;
    if (state.queueIndex >= 0) await playCurrent();
    renderQueue();
    renderView();
    renderPlayer();
  } catch (error) {
    if (generation === playbackGeneration) handleError(error);
  }
}

async function playPlaylist(playlistId, { shuffle = false, startPosition = 0 } = {}) {
  const fill = ++fillGeneration;
  const generation = ++playbackGeneration;
  remember(currentEntry());
  try {
    const detail = state.playlistDetail?.id === Number(playlistId) ? state.playlistDetail : null;
    const playlist = state.playlists.find((item) => item.id === Number(playlistId)) || detail;
    const entries = await api.fillQueue("playlist", Number(playlistId));
    if (fill !== fillGeneration) return;
    if (generation !== playbackGeneration) {
      clearQueueMarks();
      await refreshQueue();
      return;
    }
    if (shuffle) shuffleArray(entries);
    state.manualPositions.clear();
    state.queueLocal = false;
    state.queue = (entries || []).map(withManual);
    state.queueOrigin = { source: "playlist", id: Number(playlistId), label: playlist?.name || "Playlist" };
    state.originTracks = (entries || []).map(trackForEntry);
    state.shuffle = shuffle;
    state.queueIndex = state.queue.length
      ? ui.clamp(shuffle ? 0 : startPosition, 0, state.queue.length - 1)
      : -1;
    queueGeneration += 1;
    if (state.queueIndex >= 0) await playCurrent();
    renderQueue();
    renderView();
    renderPlayer();
  } catch (error) {
    if (generation === playbackGeneration) handleError(error);
  }
}

function playQueueIndex(index) {
  if (index < 0 || index >= state.queue.length) return;
  playbackGeneration += 1;
  if (state.queueIndex !== index) remember(currentEntry());
  state.queueIndex = index;
  playCurrent();
}

async function playHistoryEntry(entry) {
  if (!entry) return;
  const inQueue = state.queue.findIndex((item) => item.track_id === entry.track_id);
  if (inQueue >= 0) {
    playQueueIndex(inQueue);
    return;
  }
  if (queueWrites > 0) {
    ui.toast("Die Warteschlange wird gerade bearbeitet.");
    return;
  }
  const generation = ++playbackGeneration;
  const queueVersion = queueGeneration;
  queueWrites += 1;
  try {
    const added = await api.appendQueue(entry.track_id);
    if (!state.user) return;
    if (generation !== playbackGeneration) {
      await refreshQueue({ fromWrite: true });
      markManualPosition(added.position, added.track_id);
      return;
    }
    if (queueVersion !== queueGeneration) {
      // The append itself may have landed; adopt the server queue instead of pushing a row
      // whose position belongs to a queue the page no longer has.
      await refreshQueue({ fromWrite: true });
      markManualPosition(added.position, added.track_id);
      const index = state.queue.findIndex((item) => item.track_id === added.track_id);
      if (index >= 0) playQueueIndex(index);
      return;
    }
    const row = { ...added, manual: true };
    state.manualPositions.add(Number(added.position));
    state.queue.push(row);
    queueGeneration += 1;
    state.queueIndex = state.queue.length - 1;
    await playCurrent();
    renderQueue();
    renderQueueFoot();
  } catch (error) {
    if (generation === playbackGeneration && state.user) handleError(error);
  } finally {
    queueWrites -= 1;
  }
}

async function appendToQueue(trackId, { play = false } = {}) {
  if (queueWrites > 0) {
    ui.toast("Die Warteschlange wird gerade bearbeitet.");
    return null;
  }
  const generation = play ? ++playbackGeneration : playbackGeneration;
  const queueVersion = queueGeneration;
  queueWrites += 1;
  try {
    const entry = await api.appendQueue(Number(trackId));
    if (!state.user) return null;
    if (play && generation !== playbackGeneration) {
      await refreshQueue({ fromWrite: true });
      markManualPosition(entry.position, entry.track_id);
      return entry;
    }
    if (queueVersion !== queueGeneration) {
      await refreshQueue({ fromWrite: true });
      const marked = markManualPosition(entry.position, entry.track_id);
      if (play) {
        const index = state.queue.findIndex((item) => item.track_id === entry.track_id);
        if (index >= 0) {
          playQueueIndex(index);
          ui.toast("Wird gespielt.", { tone: "ok" });
        }
      } else if (marked) {
        ui.toast("Zur Warteschlange hinzugefügt.", { tone: "ok" });
      }
      return entry;
    }
    state.manualPositions.add(Number(entry.position));
    state.queue.push({ ...entry, manual: true });
    queueGeneration += 1;
    if (play) {
      state.queueIndex = state.queue.length - 1;
      await playCurrent();
    }
    renderQueueBody();
    renderQueueFoot();
    renderPlayer();
    ui.toast(play ? "Wird gespielt." : "Zur Warteschlange hinzugefügt.", { tone: "ok" });
    return entry;
  } catch (error) {
    if ((!play || generation === playbackGeneration) && state.user) handleError(error);
    return null;
  } finally {
    queueWrites -= 1;
  }
}

async function refreshQueue({ preserveCurrent = true, fromWrite = false } = {}) {
  if (!fromWrite && queueWrites > 0) return;
  const session = sessionGeneration;
  const queueVersion = queueGeneration;
  const writes = queueWrites;
  try {
    const entries = await api.queue();
    if (!fromWrite && (queueWrites > 0 || writes !== queueWrites)) return;
    if (session !== sessionGeneration || queueVersion !== queueGeneration || !state.user) return;
    const previous = currentEntry();
    const previousId = previous?.track_id;
    const previousIndex = state.queueIndex;
    // Keep the own-song markers attached to their rows even when another client shifted
    // positions: prefer the old position, then the same song elsewhere in the queue.
    const manualBefore = state.queue
      .filter((entry) => entry.manual)
      .map((entry) => ({ position: Number(entry.position), trackId: Number(entry.track_id) }));
    const fetched = (entries || []).map((entry) => ({ ...entry, position: Number(entry.position) }));
    const manual = carryManualPositions(manualBefore, fetched);
    state.manualPositions = manual;
    state.queue = fetched.map((entry) => ({ ...entry, manual: manual.has(Number(entry.position)) }));
    queueGeneration += 1;
    if (preserveCurrent && previousId != null) {
      let index = state.queue.findIndex((entry, i) => entry.track_id === previousId && i === previousIndex);
      if (index < 0) index = state.queue.findIndex((entry) => entry.track_id === previousId);
      state.queueIndex = index;
      if (index < 0) stopAudio();
    } else if (!preserveCurrent) {
      state.queueIndex = -1;
    }
    state.queueLocal = false;
    renderQueueFoot();
    renderQueueBody();
    renderView();
    renderPlayer();
  } catch (error) {
    if (session === sessionGeneration && state.user) handleError(error);
  }
}

async function removeQueueEntry(index) {
  if (queueWrites > 0) {
    ui.toast("Die Warteschlange wird gerade bearbeitet.");
    return;
  }
  const entry = state.queue[index];
  if (!entry) return;
  const session = sessionGeneration;
  const version = queueGeneration;
  queueWrites += 1;
  try {
    const server = await api.queue();
    if (session !== sessionGeneration || version !== queueGeneration || !state.user) return;
    const occurrence = state.queue
      .slice(0, index)
      .filter((row) => row.track_id === entry.track_id)
      .length;
    const target = serverRemovalTarget(server, entry, occurrence);
    if (!target) {
      await refreshQueue({ fromWrite: true });
      return;
    }
    await api.removeQueue(target.position);
    if (session !== sessionGeneration || !state.user) return;
    if (version !== queueGeneration) {
      // A fill or another change replaced the queue while this delete was in flight; adopt
      // the server's queue instead of mutating a list that no longer matches it.
      await refreshQueue({ fromWrite: true });
      return;
    }
    queueGeneration += 1;
    state.manualPositions.delete(Number(target.position));
    state.manualPositions = new Set(
      [...state.manualPositions].map((position) => position > target.position ? position - 1 : position),
    );
    // Apply the removal locally before asking the server again: a failed refresh must not
    // leave a row that the server already deleted. The index is the row the person chose,
    // which stays correct even while the local order differs from the server order.
    const removedPosition = Number(target.position);
    const removingCurrent = state.queueIndex === index;
    state.queue.splice(index, 1);
    for (const row of state.queue) {
      // The local order may differ, but every row still names its server position; deleting
      // one row shifts all later positions, so the next local operation finds the right row.
      if (Number(row.position) > removedPosition) row.position = Number(row.position) - 1;
      row.manual = state.manualPositions.has(Number(row.position));
    }
    if (removingCurrent) {
      stopAudio();
      state.queueIndex = state.queue.length ? Math.min(index, state.queue.length - 1) : -1;
      if (state.queueIndex >= 0) await playCurrent();
    } else if (state.queueIndex > index) {
      state.queueIndex -= 1;
    }
    renderQueueFoot();
    renderQueueBody();
    renderView();
    renderPlayer();
    if (!state.queueLocal) await refreshQueue({ fromWrite: true });
    ui.toast("Song entfernt.", { tone: "ok" });
  } catch (error) {
    if (session === sessionGeneration && state.user) handleError(error);
  } finally {
    queueWrites -= 1;
  }
}

async function clearOwnQueue() {
  if (queueWrites > 0) {
    ui.toast("Die Warteschlange wird gerade bearbeitet.");
    return;
  }
  const session = sessionGeneration;
  let version = queueGeneration;
  queueWrites += 1;
  try {
    const server = await api.queue();
    if (session !== sessionGeneration || version !== queueGeneration || !state.user) return;
    const current = currentEntry();
    const own = server.filter((entry) => (
      state.manualPositions.has(Number(entry.position)) &&
      !(current && entry.track_id === current.track_id && entry.position === current.position)
    ));
    if (!own.length) {
      ui.toast(state.manualPositions.size
        ? "Der laufende Song bleibt in der Warteschlange."
        : "Es sind keine eigenen Songs in der Warteschlange.");
      return;
    }
    for (const entry of [...own].sort((a, b) => b.position - a.position)) {
      const nowCurrent = currentEntry();
      if (nowCurrent
        && Number(nowCurrent.position) === Number(entry.position)
        && nowCurrent.track_id === entry.track_id) {
        // The person started a row that was computed as removable before this loop began.
        continue;
      }
      if (session !== sessionGeneration || version !== queueGeneration || !state.user) {
        await refreshQueue({ fromWrite: true });
        return;
      }
      await api.removeQueue(entry.position);
      if (session !== sessionGeneration || !state.user) return;
      if (version !== queueGeneration) {
        await refreshQueue({ fromWrite: true });
        return;
      }
      const position = Number(entry.position);
      queueGeneration += 1;
      version = queueGeneration;
      // Remove each row right after its DELETE: if the next request is rate-limited, the page
      // still matches what the server has already deleted, and the markers stay truthful.
      state.manualPositions.delete(position);
      state.manualPositions = new Set(
        [...state.manualPositions].map((other) => other > position ? other - 1 : other),
      );
      const live = currentEntry();
      state.queue = state.queue.filter((row) => Number(row.position) !== position);
      for (const row of state.queue) {
        if (Number(row.position) > position) row.position = Number(row.position) - 1;
        row.manual = state.manualPositions.has(Number(row.position));
      }
      if (live && !state.queue.includes(live)) {
        // A click landed on the row while its DELETE was in flight; it is gone now, so do not
        // leave the player pointing at a row that is no longer in the list.
        stopAudio();
        state.queueIndex = state.queue.length ? 0 : -1;
      } else {
        state.queueIndex = live ? state.queue.indexOf(live) : -1;
      }
      renderQueueFoot();
      renderQueueBody();
      renderView();
      renderPlayer();
    }
    if (!state.queueLocal) await refreshQueue({ fromWrite: true });
    ui.toast("Eigene Songs entfernt.", { tone: "ok" });
  } catch (error) {
    if (session === sessionGeneration && state.user) handleError(error);
  } finally {
    queueWrites -= 1;
  }
}

function moveQueueLocal(from, to) {
  if (from === to || from < 0 || to < 0 || from >= state.queue.length || to >= state.queue.length) return;
  const currentObject = currentEntry();
  const row = state.queue.splice(from, 1)[0];
  state.queue.splice(to, 0, row);
  if (currentObject) state.queueIndex = state.queue.indexOf(currentObject);
  state.queueLocal = true;
  queueGeneration += 1;
  renderQueueBody();
  ui.toast("Reihenfolge nur auf diesem Gerät.");
}

function playNextLocal(index) {
  const current = state.queueIndex;
  if (index === current || current < 0 || index < 0 || index >= state.queue.length) return;
  const currentObject = currentEntry();
  const row = state.queue.splice(index, 1)[0];
  const currentAfter = state.queue.indexOf(currentObject);
  state.queue.splice(currentAfter + 1, 0, row);
  state.queueIndex = state.queue.indexOf(currentObject);
  state.queueLocal = true;
  queueGeneration += 1;
  renderQueueBody();
  ui.toast("Wird als Nächstes gespielt – nur auf diesem Gerät.");
}

/* ---------- Audio events ---------- */

audio.addEventListener("play", () => {
  state.playing = true;
  renderPlayer();
  renderFullPlayerIfOpen();
});
audio.addEventListener("pause", () => {
  savePlaybackProgress(true);
  state.playing = false;
  renderPlayer();
  renderFullPlayerIfOpen();
});
audio.addEventListener("timeupdate", () => {
  state.position = audio.currentTime || 0;
  if (Number.isFinite(audio.duration) && audio.duration > 0) state.duration = audio.duration;
  updateProgressUI();
  savePlaybackProgress();
});
audio.addEventListener("loadedmetadata", () => {
  if (Number.isFinite(audio.duration) && audio.duration > 0) state.duration = audio.duration;
  updateProgressUI();
});
audio.addEventListener("ended", () => {
  savePlaybackProgress(true);
  nextTrack({ automatic: true });
});
audio.addEventListener("error", () => {
  if (!state.audioTrackId) return;
  state.playing = false;
  renderPlayer();
  renderFullPlayerIfOpen();
  ui.toast("Das Lied konnte nicht abgespielt werden.", { tone: "error" });
});

/* ======================================================================
   Rendering
   ====================================================================== */

function renderAll() {
  if (!state.user) return;
  renderSidebar();
  renderTopbar();
  renderMobileNav();
  renderView();
  renderQueue();
  renderPlayer();
  updateProgressUI();
}

function renderSidebar() {
  const target = document.getElementById("sidebar");
  if (target) target.innerHTML = views.sidebarHTML(app);
}

function renderTopbar(force = false) {
  const target = document.getElementById("topbar");
  if (!target) return;
  if (!state.topbarBuilt || force) {
    target.innerHTML = views.topbarHTML(app);
    state.topbarBuilt = true;
  } else {
    const themeButton = target.querySelector('[data-action="cycle-theme"]');
    if (themeButton) themeButton.innerHTML = views.themeIcon(app);
    const avatar = target.querySelector(".avatar-button");
    if (avatar) avatar.textContent = (state.user?.username || "?").slice(0, 1).toUpperCase();
  }
  syncSearchField();
}

function renderMobileNav() {
  const target = document.getElementById("mobile-nav");
  if (target) target.innerHTML = views.mobileNavHTML(app);
}

function renderView() {
  if (!state.user) return;
  const target = document.getElementById("view");
  if (!target) return;
  if (state.route === "playlist") target.innerHTML = views.playlistHTML(app);
  else if (state.route === "library") target.innerHTML = views.libraryHTML(app);
  else if (state.route === "search") target.innerHTML = views.searchHTML(app);
  else target.innerHTML = views.homeHTML(app);
}

function renderSearchOnly() {
  if (!state.user || state.route !== "search") return;
  const target = document.getElementById("view");
  if (target) target.innerHTML = views.searchHTML(app);
}

function renderLibraryResultsOnly() {
  if (!state.user || state.route !== "library") return;
  const target = document.getElementById("library-results");
  if (target) target.innerHTML = views.libraryResultsHTML(app);
  const count = document.getElementById("library-count");
  if (count) count.textContent = views.libraryCount(app);
  updateLibrarySearchChrome();
}

function renderQueue() {
  const panel = document.getElementById("queue-panel");
  const scrim = document.getElementById("queue-scrim");
  if (!panel || !scrim) return;
  if (!state.queueOpen) {
    panel.hidden = true;
    scrim.hidden = true;
    return;
  }
  panel.hidden = false;
  panel.innerHTML = views.queueHTML(app);
  scrim.hidden = window.matchMedia("(min-width: 1500px)").matches;
}

function renderQueueBody() {
  const panel = document.getElementById("queue-panel");
  if (!panel || panel.hidden) return;
  const body = document.getElementById("queue-body");
  if (body) body.innerHTML = views.queueBodyHTML(app);
  const search = document.getElementById("queue-search");
  if (search) search.hidden = state.queueTab === "history";
  const input = document.getElementById("queue-search-input") || document.querySelector("#queue-search input");
  if (input && input.value !== state.queueQuery && document.activeElement !== input) {
    input.value = state.queueQuery;
  }
  const clear = document.querySelector("#queue-search [data-action='clear-queue-search']");
  if (clear) clear.hidden = !state.queueQuery;
  const tabs = document.querySelectorAll(".queue-tab");
  tabs.forEach((tab) => {
    const active = tab.dataset.tab === state.queueTab;
    tab.classList.toggle("active", active);
    tab.setAttribute("aria-selected", active ? "true" : "false");
  });
}

function renderQueueFoot() {
  const foot = document.getElementById("queue-foot");
  if (foot) foot.hidden = state.manualPositions.size === 0;
}

function markManualPosition(position, trackId) {
  const row = state.queue.find((entry) => (
    Number(entry.position) === Number(position) && Number(entry.track_id) === Number(trackId)
  ));
  if (!row) return false;
  state.manualPositions.add(Number(row.position));
  row.manual = true;
  renderQueueFoot();
  renderQueueBody();
  return true;
}

function renderPlayer() {
  const target = document.getElementById("player");
  if (!target) return;
  target.innerHTML = views.playerHTML(app);
  updateProgressUI();
  updateVolumeUI();
}

function renderFullPlayerIfOpen() {
  const dialog = document.getElementById("full-player");
  if (dialog?.open) {
    dialog.innerHTML = views.fullPlayerHTML(app);
    updateProgressUI();
  }
}

function openFullPlayer() {
  if (!currentEntry()) {
    ui.toast("Wähle zuerst ein Lied.");
    return;
  }
  const dialog = document.getElementById("full-player");
  if (!dialog) return;
  dialog.innerHTML = views.fullPlayerHTML(app);
  if (!dialog.open) dialog.showModal();
  updateProgressUI();
}

function closeFullPlayer() {
  const dialog = document.getElementById("full-player");
  if (dialog?.open) dialog.close();
}

function updateProgressUI() {
  const duration = state.duration || 0;
  if (!state.seeking) {
    document.querySelectorAll("[data-role='seek']").forEach((input) => {
      const max = Math.max(1, duration);
      input.max = String(max);
      input.value = String(Math.min(state.position, max));
      ui.rangeFill(input);
    });
  }
  document.querySelectorAll("[data-role='elapsed']").forEach((node) => {
    node.textContent = ui.clock(state.position);
  });
  document.querySelectorAll("[data-role='duration']").forEach((node) => {
    node.textContent = ui.clock(duration);
  });
  const progress = duration > 0 ? Math.min(100, (state.position / duration) * 100) : 0;
  document.querySelectorAll(".player-progress i").forEach((bar) => {
    bar.style.width = `${progress.toFixed(2)}%`;
  });
}

function updateVolumeUI() {
  const volume = state.volume;
  document.querySelectorAll("[data-role='volume']").forEach((input) => {
    input.value = String(volume);
    ui.rangeFill(input);
  });
  document.querySelectorAll("[data-action='mute']").forEach((button) => {
    button.innerHTML = icon(volume === 0 ? "volume-x" : volume < 0.5 ? "volume-1" : "volume");
    button.title = volume === 0 ? "Ton an" : "Stumm";
  });
}

function syncSearchField() {
  const input = document.getElementById("global-search");
  if (!input) return;
  if (document.activeElement !== input && input.value !== state.searchQuery) {
    input.value = state.searchQuery;
  }
  const clear = document.querySelector(".topbar [data-action='clear-search']");
  if (clear) clear.hidden = !state.searchQuery;
}

function updateLibrarySearchChrome() {
  const input = document.getElementById("library-search");
  if (!input) return;
  if (document.activeElement !== input && input.value !== state.library.query) {
    input.value = state.library.query;
  }
  const clear = document.querySelector("[data-action='clear-library-search']");
  if (clear) clear.hidden = !state.library.query;
}

/* ======================================================================
   Views actions
   ====================================================================== */

async function handleAction(action, element, event) {
  switch (action) {
    case "account":
      openAccount();
      return;
    case "shortcuts":
      ui.openDialog({
        title: "Tastenkürzel",
        body: views.shortcutsHTML(),
        actions: `<button class="btn" data-dialog-close>Schließen</button>`,
      });
      return;
    case "theme-choice": {
      const choice = element.dataset.theme;
      state.themeChoice = choice;
      ui.setThemeChoice(choice);
      ui.closeDialog();
      renderTopbar(true);
      ui.toast(`Darstellung: ${choice === "system" ? "System" : choice === "light" ? "Hell" : "Dunkel"}.`);
      return;
    }
    case "cycle-theme": {
      const order = ["system", "light", "dark"];
      const next = order[(order.indexOf(state.themeChoice) + 1) % order.length];
      state.themeChoice = next;
      ui.setThemeChoice(next);
      renderTopbar(true);
      return;
    }
    case "accent-reset": {
      // The client's reset goes back to system brightness and the house terracotta
      // (SettingsStore.resetTheme); this reset does the same, so both front ends answer
      // "Zurücksetzen" alike. The dialog is re-rendered so the chips and the field show it.
      window.SaphireAccent.write(null);
      state.themeChoice = "system";
      ui.setThemeChoice("system");
      renderTopbar(true);
      openAccount();
      await repaintFavicon();
      return;
    }
    case "logout": {
      const confirmed = await ui.confirmDialog({
        title: "Abmelden?",
        message: "Die Wiedergabe stoppt und du landest wieder auf der Anmeldung.",
        confirmLabel: "Abmelden",
        danger: false,
      });
      if (confirmed) logout("", { resetRoute: true });
      return;
    }
    case "navigate":
      navigate(element.dataset.route || "#/home");
      return;
    case "play-track":
      await playTrack(element.dataset.id);
      return;
    case "play-library":
      await playLibrary();
      return;
    case "shuffle-library":
      await playLibrary({ shuffle: true });
      return;
    case "play-playlist":
      await playPlaylist(element.dataset.id);
      return;
    case "shuffle-playlist":
      await playPlaylist(element.dataset.id, { shuffle: true });
      return;
    case "play-playlist-song": {
      const position = Number(element.dataset.position || 1);
      await playPlaylist(state.playlistId || element.dataset.playlist, { startPosition: position - 1 });
      return;
    }
    case "open-playlist":
      navigate(`#/playlists/${element.dataset.id}`);
      return;
    case "open-album":
      navigate(`#/library?album=${encodeURIComponent(element.dataset.name)}`);
      return;
    case "open-artist":
      navigate(`#/library?artist=${encodeURIComponent(element.dataset.name)}`);
      return;
    case "library-view":
      state.library.filtersOpen = false;
      navigate(libraryHash(element.dataset.view), { replace: true });
      return;
    case "library-sort":
      state.library.sort = element.dataset.sort;
      renderAll();
      return;
    case "toggle-sort-direction":
      state.library.asc = !state.library.asc;
      renderAll();
      return;
    case "toggle-grid":
      state.library.grid = !state.library.grid;
      renderAll();
      return;
    case "toggle-filters":
      state.library.filtersOpen = !state.library.filtersOpen;
      renderAll();
      return;
    case "toggle-filter": {
      const key = element.dataset.key;
      const value = element.dataset.value;
      const values = state.library.filters[key] || [];
      state.library.filters[key] = values.includes(value)
        ? values.filter((item) => item !== value)
        : [...values, value];
      if (key === "album" || key === "artist") clearUrlNarrowing(key);
      renderAll();
      return;
    }
    case "remove-filter": {
      const key = element.dataset.key;
      const value = element.dataset.value;
      state.library.filters[key] = (state.library.filters[key] || []).filter((item) => item !== value);
      if (key === "album" || key === "artist") clearUrlNarrowing(key);
      renderAll();
      return;
    }
    case "reset-filters":
      state.library.filters = { artist: [], album: [], genre: [], year: [] };
      state.library.filtersOpen = false;
      clearUrlNarrowing();
      renderAll();
      return;
    case "clear-library-search":
      state.library.query = "";
      renderLibraryResultsOnly();
      document.getElementById("library-search")?.focus();
      return;
    case "clear-search":
      state.searchQuery = "";
      scheduleServerSearch();
      syncSearchField();
      if (state.route === "search") renderSearchOnly();
      document.getElementById("global-search")?.focus();
      return;
    case "show-all-songs":
      state.searchShowAll = true;
      renderSearchOnly();
      return;
    case "create-playlist":
      closePopover();
      await createPlaylist(element.dataset.track ? Number(element.dataset.track) : null);
      return;
    case "add-menu": {
      const rect = element.getBoundingClientRect();
      openPopover(views.addMenuHTML(), rect.left, rect.bottom + 6);
      return;
    }
    case "pick-upload":
      closePopover();
      document.getElementById("upload-input").click();
      return;
    case "add-playlist-songs":
      closePopover();
      openPlaylistPicker(Number(element.dataset.id));
      return;
    case "playlist-menu": {
      const rect = element.getBoundingClientRect();
      openPopover(`
        <button class="danger" data-action="delete-playlist" data-id="${element.dataset.id}">
          ${icon("trash", "sm")} Playlist löschen
        </button>`, rect.left, rect.bottom + 6);
      return;
    }
    case "delete-playlist":
      closePopover();
      await deletePlaylist(Number(element.dataset.id));
      return;
    case "remove-playlist-song":
      await removePlaylistSong(Number(element.dataset.position));
      return;
    case "playlist-add-target":
      await addToPlaylist(Number(element.dataset.playlist), Number(element.dataset.track), { close: true });
      return;
    case "playlist-add-song":
      await addToPlaylist(state.pickerPlaylistId, Number(element.dataset.track), { close: false });
      return;
    case "track-menu": {
      const track = trackById(element.dataset.id);
      if (!track) return;
      const rect = element.getBoundingClientRect();
      openTrackMenu(track, rect.left, rect.bottom + 6);
      return;
    }
    case "edit-track":
      closePopover();
      openTrackEditor(Number(element.dataset.id));
      return;
    case "delete-track":
      closePopover();
      await removeTrack(Number(element.dataset.id));
      return;
    case "save-track":
      await saveTrackChanges(Number(element.dataset.id));
      return;
    case "open-admin":
      await openAdmin();
      return;
    case "toggle-user-role":
      await toggleUserRole(Number(element.dataset.id));
      return;
    case "menu-queue":
      closePopover();
      await appendToQueue(Number(element.dataset.id));
      return;
    case "menu-playlist": {
      closePopover();
      const track = trackById(element.dataset.id);
      if (track) openAddToPlaylist(track);
      return;
    }
    case "menu-album": {
      closePopover();
      if (element.dataset.name) {
        navigate(`#/library?album=${encodeURIComponent(element.dataset.name)}`);
      }
      return;
    }
    case "menu-play-next":
      closePopover();
      playNextLocal(Number(element.dataset.index));
      return;
    case "menu-move-up": {
      closePopover();
      const index = Number(element.dataset.index);
      moveQueueLocal(index, index - 1);
      return;
    }
    case "menu-move-down": {
      closePopover();
      const index = Number(element.dataset.index);
      moveQueueLocal(index, index + 1);
      return;
    }
    case "menu-remove":
      closePopover();
      await removeQueueEntry(Number(element.dataset.index));
      return;
    case "open-queue":
      openQueue();
      return;
    case "close-queue":
      closeQueue();
      return;
    case "queue-tab":
      setQueueTab(element.dataset.tab);
      return;
    case "queue-play":
      playQueueIndex(Number(element.dataset.index));
      return;
    case "queue-history-play":
      await playHistoryEntry(state.history[Number(element.dataset.index)]);
      return;
    case "queue-menu": {
      const index = Number(element.dataset.index);
      const entry = state.queue[index];
      if (!entry) return;
      const rect = element.getBoundingClientRect();
      openQueueMenu(entry, index, rect.left, rect.bottom + 6);
      return;
    }
    case "queue-suggest": {
      const trackId = Number(element.dataset.id);
      const existing = state.queue.findIndex((entry) => entry.track_id === trackId);
      if (existing >= 0) playQueueIndex(existing);
      else await appendToQueue(trackId, { play: true });
      return;
    }
    case "clear-queue-search":
      state.queueQuery = "";
      const queueInput = document.querySelector("#queue-search input");
      if (queueInput) queueInput.value = "";
      renderQueueBody();
      return;
    case "clear-own-queue":
      await clearOwnQueue();
      return;
    case "toggle-play":
      togglePlay();
      return;
    case "next":
      await nextTrack();
      return;
    case "prev":
      previousTrack();
      return;
    case "shuffle":
      state.shuffle = !state.shuffle;
      renderPlayer();
      renderFullPlayerIfOpen();
      ui.toast(state.shuffle ? "Zufällige Wiedergabe an." : "Zufällige Wiedergabe aus.");
      return;
    case "repeat":
      state.repeat = !state.repeat;
      renderPlayer();
      renderFullPlayerIfOpen();
      ui.toast(state.repeat ? "Lied wird wiederholt." : "Wiederholen aus.");
      return;
    case "like":
      toggleLike();
      return;
    case "mute":
      toggleMute();
      return;
    case "open-full":
      if (window.matchMedia("(max-width: 799px)").matches) openFullPlayer();
      else openQueue();
      return;
    case "close-full":
      closeFullPlayer();
      return;
    case "load-library":
      await loadData();
      return;
    case "search":
      state.searchQuery = "";
      navigate("#/search");
      document.getElementById("global-search")?.focus();
      return;
    case "back-playlists":
      navigate("#/library?view=playlists", { replace: true });
      return;
    case "load-playlist":
      refreshPlaylistDetail();
      return;
    default:
      return;
  }
}

function canManageTrack(track) {
  return state.user?.role === "admin" || track.uploaded_by === state.user?.username;
}

function openTrackMenu(track, x, y) {
  const album = (track.album || "").trim();
  openPopover(`
    <button data-action="menu-queue" data-id="${track.id}">${icon("queue", "sm")} Zur Warteschlange hinzufügen</button>
    <button data-action="menu-playlist" data-id="${track.id}">${icon("playlist", "sm")} Zur Playlist hinzufügen</button>
    ${canManageTrack(track) ? `<hr>
      <button data-action="edit-track" data-id="${track.id}">${icon("settings", "sm")} Metadaten bearbeiten</button>
      <button class="danger" data-action="delete-track" data-id="${track.id}">${icon("trash", "sm")} Song löschen</button>` : ""}
    ${album ? `<hr><button data-action="menu-album" data-name="${ui.esc(album)}">${icon("disc", "sm")} Album öffnen</button>` : ""}`,
  x, y);
}

function openQueueMenu(entry, index, x, y) {
  const canUp = index > 0;
  const canDown = index < state.queue.length - 1;
  openPopover(`
    <button data-action="menu-play-next" data-index="${index}">${icon("playlist", "sm")} Als Nächstes abspielen</button>
    <button data-action="menu-move-up" data-index="${index}" ${canUp ? "" : "disabled"}>${icon("arrow-up", "sm")} Nach oben</button>
    <button data-action="menu-move-down" data-index="${index}" ${canDown ? "" : "disabled"}>${icon("arrow-down", "sm")} Nach unten</button>
    <button data-action="menu-playlist" data-id="${entry.track_id}">${icon("plus", "sm")} Zur Playlist hinzufügen</button>
    <hr>
    <button class="danger" data-action="menu-remove" data-index="${index}">${icon("trash", "sm")} Aus Warteschlange entfernen</button>`,
  x, y);
}

function openAddToPlaylist(track) {
  if (!state.playlists.length) {
    ui.openDialog({
      title: "Noch keine Playlist",
      body: `<p>Lege zuerst eine Playlist an. Der Song wird direkt hineingelegt.</p>`,
      actions: `<button class="btn" data-dialog-close>Abbrechen</button>
        <button class="btn btn-primary" data-action="create-playlist" data-track="${track.id}">Playlist erstellen</button>`,
    });
    return;
  }
  const rows = state.playlists.map((playlist) => `
    <button class="picker-row" data-action="playlist-add-target" data-playlist="${playlist.id}" data-track="${track.id}">
      ${monogramHtml(playlist.name, 34)}
      <span class="grow"><span class="name">${ui.esc(playlist.name)}</span><span class="meta">${playlist.song_count} Songs</span></span>
      ${icon("plus", "sm")}
    </button>`).join("");
  ui.openDialog({
    title: "Zur Playlist hinzufügen",
    sub: track.title,
    body: `<div class="picker-list">${rows}</div>`,
    actions: `<button class="btn" data-dialog-close>Schließen</button>
      <button class="btn btn-outline" data-action="create-playlist" data-track="${track.id}">Neue Playlist</button>`,
  });
}

function monogramHtml(name, size) {
  return ui.monogram(name, "", size);
}

async function createPlaylist(trackId = null) {
  const name = await ui.promptDialog({
    title: "Playlist erstellen",
    label: "Titel der Playlist",
    confirmLabel: "Anlegen",
    placeholder: "Meine Playlist",
    maxLength: 100,
  });
  if (!name) return;
  try {
    const playlist = await api.createPlaylist(name);
    state.playlists.push(playlist);
    state.playlists.sort((a, b) => a.id - b.id);
    if (trackId) await addToPlaylist(playlist.id, trackId);
    else ui.toast(`Playlist „${playlist.name}“ angelegt.`, { tone: "ok" });
    renderAll();
  } catch (error) {
    handleError(error);
  }
}

async function addToPlaylist(playlistId, trackId, { close = true } = {}) {
  try {
    const song = await api.addSong(playlistId, trackId);
    const playlist = state.playlists.find((item) => item.id === playlistId);
    if (playlist) playlist.song_count = (playlist.song_count || 0) + 1;
    if (close) ui.closeDialog();
    ui.toast(`Song an Position ${song.position} zur Playlist hinzugefügt.`, { tone: "ok" });
    if (state.route === "playlist" && state.playlistId === playlistId) {
      await loadPlaylist(playlistId);
    } else {
      renderAll();
    }
  } catch (error) {
    handleError(error);
  }
}

async function removePlaylistSong(position) {
  if (!state.playlistId) return;
  try {
    await api.removeSong(state.playlistId, position);
    const playlist = state.playlists.find((item) => item.id === state.playlistId);
    if (playlist) playlist.song_count = Math.max(0, (playlist.song_count || 1) - 1);
    await loadPlaylist(state.playlistId);
    ui.toast("Song aus der Playlist entfernt.");
  } catch (error) {
    handleError(error);
  }
}

async function deletePlaylist(id) {
  const playlist = state.playlists.find((item) => item.id === id);
  const confirmed = await ui.confirmDialog({
    title: "Playlist löschen?",
    message: `„${playlist?.name || "Diese Playlist"}“ wird entfernt. Die Songs bleiben in der Bibliothek.`,
    confirmLabel: "Löschen",
  });
  if (!confirmed) return;
  try {
    await api.deletePlaylist(id);
    state.playlists = state.playlists.filter((item) => item.id !== id);
    if (state.playlistId === id) {
      state.playlistId = null;
      state.playlistDetail = null;
      navigate("#/library?view=playlists", { replace: true });
    } else {
      renderAll();
    }
    ui.toast(`Playlist „${playlist?.name || ""}“ gelöscht.`, { tone: "ok" });
  } catch (error) {
    handleError(error);
  }
}

function openPlaylistPicker(playlistId) {
  state.pickerPlaylistId = playlistId;
  state.pickerQuery = "";
  ui.openDialog({
    title: "Songs hinzufügen",
    sub: "Aus der Bibliothek",
    body: `
      <div class="search-field" style="margin-bottom:10px">
        ${icon("search", "sm")}
        <input id="picker-search" type="search" placeholder="Songs suchen" autocomplete="off">
      </div>
      <div class="picker-list" id="picker-list">${playlistPickerRows()}</div>`,
    actions: `<button class="btn" data-dialog-close>Schließen</button>`,
  });
  setTimeout(() => document.getElementById("picker-search")?.focus(), 30);
}

function playlistPickerRows() {
  const query = state.pickerQuery.trim().toLowerCase();
  const rows = state.tracks.filter((track) => (
    !query || `${track.title} ${track.artist || ""} ${track.album || ""}`.toLowerCase().includes(query)
  ));
  if (!rows.length) return `<div class="queue-empty">Keine Songs gefunden.</div>`;
  return rows.map((track) => `
    <button class="picker-row" data-action="playlist-add-song" data-track="${track.id}">
      ${ui.monogram(track.title, "", 34)}
      <span class="grow"><span class="name">${ui.esc(track.title)}</span><span class="meta">${ui.esc(ui.artistOf(track))}</span></span>
      ${icon("plus", "sm")}
    </button>`).join("");
}

function renderPlaylistPicker() {
  const list = document.getElementById("picker-list");
  if (list) list.innerHTML = playlistPickerRows();
}

/* ======================================================================
   Uploads
   ====================================================================== */

function uploadRowsHTML() {
  if (!state.uploads.length) return "";
  return state.uploads.map((upload) => `
    <div class="upload-item${upload.error ? " error" : ""}">
      ${icon(upload.error ? "alert" : upload.done ? "check" : "music")}
      <div class="grow">
        <div class="upload-name">${ui.esc(upload.name)}</div>
        <div class="upload-state">${ui.esc(upload.error || (upload.done ? "Fertig" : upload.progress > 0 ? `${Math.round(upload.progress * 100)} %` : "Wartet …"))}</div>
        ${!upload.done && !upload.error ? `<div class="progress-line" style="--p:${Math.round(upload.progress * 100)}%"><i></i></div>` : ""}
      </div>
    </div>`).join("");
}

function renderUploads() {
  const target = document.getElementById("upload-rows");
  if (target) target.innerHTML = uploadRowsHTML();
}

async function handleFiles(files) {
  const list = [...files];
  if (!list.length) return;
  document.getElementById("upload-input").value = "";
  state.uploads = list.map((file) => ({ name: file.name, progress: 0, done: false, error: "" }));
  ui.openDialog({
    title: "Uploads",
    sub: `${list.length} ${list.length === 1 ? "Datei" : "Dateien"}`,
    body: `<div class="upload-list" id="upload-rows">${uploadRowsHTML()}</div>`,
    actions: `<button class="btn" data-dialog-close>Schließen</button>`,
  });

  let uploaded = 0;
  let stopped = false;
  for (let index = 0; index < list.length; index += 1) {
    if (stopped) {
      state.uploads[index].error = "Nicht gesendet.";
      renderUploads();
      continue;
    }
    const upload = state.uploads[index];
    try {
      const track = await api.upload(list[index], (progress) => {
        upload.progress = progress;
        renderUploads();
      });
      upload.done = true;
      upload.progress = 1;
      renderUploads();
      if (!state.tracks.some((item) => item.id === track.id)) {
        state.tracks.push(track);
      }
      uploaded += 1;
    } catch (error) {
      upload.error = error.message;
      renderUploads();
      if (error.status === 401) {
        logout("Deine Sitzung ist abgelaufen. Bitte melde dich erneut an.");
        return;
      }
      if (error.status === 429) {
        stopped = true;
        ui.toast("Das Upload-Limit ist erreicht. Warte kurz und versuche es dann erneut.", { tone: "error" });
      }
    }
  }
  state.uploads.sort((a, b) => Number(a.error) - Number(b.error));
  renderUploads();
  if (uploaded) {
    ui.toast(`${uploaded} ${uploaded === 1 ? "Song" : "Songs"} hochgeladen.`, { tone: "ok" });
    renderSidebar();
    renderView();
  }
}

/* ======================================================================
   Queue panel lifecycle
   ====================================================================== */

function openQueue() {
  closeFullPlayer();
  state.queueOpen = true;
  renderQueue();
  if (!state.queueLocal) refreshQueue();
}

function closeQueue() {
  state.queueOpen = false;
  const panel = document.getElementById("queue-panel");
  const scrim = document.getElementById("queue-scrim");
  if (panel) panel.hidden = true;
  if (scrim) scrim.hidden = true;
}

function setQueueTab(tab) {
  state.queueTab = tab === "history" ? "history" : "queue";
  renderQueueBody();
}

/* ======================================================================
   Popover
   ====================================================================== */

function openPopover(html, x, y) {
  const popover = document.getElementById("popover");
  if (!popover) return;
  popover.innerHTML = html;
  popover.hidden = false;
  const width = popover.offsetWidth;
  const height = popover.offsetHeight;
  const left = ui.clamp(x, 8, window.innerWidth - width - 8);
  const top = ui.clamp(y, 8, window.innerHeight - height - 8);
  popover.style.left = `${left}px`;
  popover.style.top = `${top}px`;
  popover.querySelector("button")?.focus();
}

function closePopover() {
  const popover = document.getElementById("popover");
  if (popover) popover.hidden = true;
}

/* ======================================================================
   Dialogs
   ====================================================================== */

function openTrackEditor(id) {
  const track = trackById(id);
  if (!track || !canManageTrack(track)) return;
  const field = (name, label, value, type = "text") => `
    <label class="field"><span>${ui.esc(label)}</span>
      <input id="track-${name}" type="${type}" value="${ui.esc(value)}" ${type === "number" ? 'min="0" max="9999"' : "maxlength=\"200\""}>
    </label>`;
  ui.openDialog({
    title: "Metadaten bearbeiten",
    body: `<div style="display:grid;gap:12px">
      ${field("title", "Titel", track.title)}
      ${field("artist", "Interpret", track.artist || "")}
      ${field("album", "Album", track.album || "")}
      ${field("genre", "Genre", track.genre || "")}
      ${field("year", "Jahr", track.year || 0, "number")}
    </div>`,
    actions: `<button class="btn" data-dialog-close>Abbrechen</button>
      <button class="btn btn-primary" data-action="save-track" data-id="${id}">Speichern</button>`,
  });
}

async function saveTrackChanges(id) {
  const changes = {
    title: document.getElementById("track-title")?.value.trim() || "",
    artist: document.getElementById("track-artist")?.value || "",
    album: document.getElementById("track-album")?.value || "",
    genre: document.getElementById("track-genre")?.value || "",
    year: Number(document.getElementById("track-year")?.value || 0),
  };
  if (!changes.title) throw new ApiError("Der Titel darf nicht leer sein.");
  const updated = await api.updateTrack(id, changes);
  state.tracks = state.tracks.map((track) => track.id === id ? updated : track);
  ui.closeDialog();
  renderAll();
  ui.toast("Metadaten gespeichert.");
}

async function removeTrack(id) {
  const track = trackById(id);
  if (!track || !canManageTrack(track)) return;
  const confirmed = await ui.confirmDialog({
    title: "Song löschen?",
    message: `„${track.title}“ wird aus der Bibliothek, Playlists und Warteschlangen entfernt.`,
    confirmLabel: "Löschen",
  });
  if (!confirmed) return;
  await api.deleteTrack(id);
  await loadData();
  ui.toast("Song gelöscht.");
}

async function openAdmin() {
  if (state.user?.role !== "admin") {
    ui.toast("Diese Seite ist nur für Administratoren.", { tone: "error" });
    return;
  }
  const dialog = ui.openDialog({ title: "Administration", body: "<p>Konten werden geladen …</p>" });
  try {
    const users = await api.adminUsers();
    if (!dialog?.open) return;
    state.adminUsers = users;
    const body = dialog.querySelector(".modal-body");
    if (body) body.innerHTML = views.adminHTML(app);
  } catch (error) {
    if (dialog?.open) {
      const body = dialog.querySelector(".modal-body");
      if (body) body.innerHTML = `<p class="error">${ui.esc(error.message)}</p>`;
    }
  }
}

async function toggleUserRole(id) {
  const user = state.adminUsers.find((entry) => entry.id === id);
  if (!user) return;
  const role = user.role === "admin" ? "user" : "admin";
  const updated = await api.setUserRole(id, role);
  state.adminUsers = state.adminUsers.map((entry) => entry.id === id ? updated : entry);
  const dialog = document.getElementById("dialog");
  const body = dialog?.querySelector(".modal-body");
  if (body) body.innerHTML = views.adminHTML(app);
}

function openAccount() {
  const dialog = ui.openDialog({
    title: "Konto",
    body: views.accountHTML(app),
  });
  const body = dialog?.querySelector(".modal-body");
  if (body) mountColorField(body, { onCommit: repaintFavicon });
}

/* ======================================================================
   Static event wiring
   ====================================================================== */

function bindStaticEvents() {
  document.getElementById("auth-form")?.addEventListener("submit", authenticate);
  document.getElementById("auth-toggle")?.addEventListener("click", () => {
    setAuthMode(state.authMode === "login" ? "register" : "login");
  });
  document.getElementById("upload-input")?.addEventListener("change", (event) => {
    handleFiles(event.target.files);
  });

  document.addEventListener("click", async (event) => {
    const scrim = event.target.closest("#queue-scrim");
    if (scrim) {
      closeQueue();
      return;
    }
    const route = event.target.closest("[data-route]");
    if (route) {
      event.preventDefault();
      closePopover();
      navigate(route.dataset.route);
      return;
    }
    const actionElement = event.target.closest("[data-action]");
    if (!actionElement) {
      if (!event.target.closest("#popover")) closePopover();
      return;
    }
    const insidePopover = Boolean(actionElement.closest("#popover"));
    event.preventDefault();
    try {
      await handleAction(actionElement.dataset.action, actionElement, event);
    } catch (error) {
      handleError(error);
    }
    if (insidePopover) closePopover();
  });

  document.addEventListener("input", (event) => {
    const target = event.target;
    if (target.id === "global-search") {
      state.searchQuery = target.value;
      state.searchShowAll = false;
      updateSearchClearButton();
      scheduleServerSearch();
      if (state.route !== "search") {
        navigate("#/search");
      } else {
        renderSearchOnly();
      }
      return;
    }
    if (target.id === "library-search") {
      state.library.query = target.value;
      renderLibraryResultsOnly();
      return;
    }
    if (target.id === "queue-search-input" || target.id === "queue-search") {
      state.queueQuery = target.value;
      renderQueueBody();
      return;
    }
    if (target.id === "picker-search") {
      state.pickerQuery = target.value;
      renderPlaylistPicker();
      return;
    }
    if (target.dataset.role === "seek") {
      state.seeking = true;
      const max = Number(target.max) || state.duration || 0;
      state.position = Math.min(Math.max(0, Number(target.value) || 0), max);
      updateProgressUI();
      return;
    }
    if (target.dataset.role === "volume") {
      setVolume(target.value);
      return;
    }
  });

  document.addEventListener("change", (event) => {
    const target = event.target;
    if (target.dataset.role === "seek") {
      state.seeking = false;
      seekTo(target.value);
    }
    if (target.dataset.role === "volume") {
      setVolume(target.value);
      renderPlayer();
    }
  });

  document.addEventListener("keydown", onKeydown);

  document.addEventListener("contextmenu", (event) => {
    const queueRow = event.target.closest(".queue-row[data-action='queue-play']");
    if (queueRow) {
      event.preventDefault();
      const index = Number(queueRow.dataset.qIndex);
      const entry = state.queue[index];
      if (entry) openQueueMenu(entry, index, event.clientX, event.clientY);
      return;
    }
    const trackButton = event.target.closest("[data-action='play-track']");
    const tileButton = event.target.closest(".tile[data-action='play-track']");
    const element = trackButton || tileButton;
    if (element) {
      const track = trackById(element.dataset.id);
      if (track) {
        event.preventDefault();
        openTrackMenu(track, event.clientX, event.clientY);
      }
    }
  });

  document.addEventListener("scroll", () => closePopover(), true);
  window.addEventListener("hashchange", () => {
    closePopover();
    applyRoute();
  });
  window.addEventListener("resize", () => {
    renderQueue();
    updateProgressUI();
  });
  window.matchMedia("(min-width: 1500px)").addEventListener("change", () => {
    if (state.queueOpen) renderQueue();
  });

  const fullPlayer = document.getElementById("full-player");
  fullPlayer?.addEventListener("click", (event) => {
    if (event.target === fullPlayer) closeFullPlayer();
  });

  document.querySelectorAll("#queue-scrim").forEach((node) => {
    node.addEventListener("click", closeQueue);
  });

  bindQueueDrag();
}

function updateSearchClearButton() {
  const clear = document.querySelector(".topbar [data-action='clear-search']");
  if (clear) clear.hidden = !state.searchQuery;
}

function onKeydown(event) {
  if (event.defaultPrevented) return;
  const target = event.target;
  const typing = target instanceof HTMLElement && (
    target.matches("input, textarea, select") ||
    target.isContentEditable
  );
  if ((event.key === "Enter" || event.key === " ") && target instanceof HTMLElement && target.matches("[role='button'][data-action]")) {
    event.preventDefault();
    target.click();
    return;
  }
  if (event.key === "Enter" && target instanceof HTMLElement && target.id === "global-search") {
    event.preventDefault();
    const results = searchResults();
    if (results.length) playTrack(results[0].id);
    else if (state.route !== "search") navigate("#/search");
    return;
  }
  if (event.key === "Enter" && target instanceof HTMLElement && target.id === "library-search") {
    event.preventDefault();
    const rows = state.library.view === "songs" ? visibleTracks() : [];
    if (rows.length) playTrack(rows[0].id);
    return;
  }

  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
    event.preventDefault();
    navigate("#/search");
    document.getElementById("global-search")?.focus();
    return;
  }

  if (event.key === "F1") {
    event.preventDefault();
    handleAction("shortcuts", document.body, event);
    return;
  }

  if (document.querySelector("dialog[open]")) {
    return;
  }

  if (event.key === "Escape") {
    if (!document.getElementById("popover").hidden) {
      closePopover();
      return;
    }
    if (state.queueOpen) {
      closeQueue();
      return;
    }
    return;
  }

  if (typing) return;
  if (!state.user) return;
  if (event.key === " " && target instanceof HTMLElement && target.closest("button")) {
    // A focused native button handles Space itself; the global shortcut must not steal it.
    return;
  }
  if (event.ctrlKey || event.metaKey || event.altKey) return;

  switch (event.key) {
    case " ":
      event.preventDefault();
      togglePlay();
      break;
    case "ArrowLeft":
      event.preventDefault();
      if (event.shiftKey) previousTrack();
      else seekTo((audio.currentTime || 0) - 5);
      break;
    case "ArrowRight":
      event.preventDefault();
      if (event.shiftKey) nextTrack();
      else seekTo((audio.currentTime || 0) + 5);
      break;
    case "ArrowUp":
      event.preventDefault();
      setVolume(state.volume + 0.05);
      break;
    case "ArrowDown":
      event.preventDefault();
      setVolume(state.volume - 0.05);
      break;
    case "m":
    case "M":
      toggleMute();
      break;
    case "l":
    case "L":
      toggleLike();
      break;
    case "q":
    case "Q":
      if (state.queueOpen) closeQueue();
      else openQueue();
      break;
    case "p":
    case "P":
      if (window.matchMedia("(max-width: 799px)").matches) openFullPlayer();
      else if (state.queueOpen) closeQueue();
      else openQueue();
      break;
    case "f":
    case "F":
      if (window.matchMedia("(max-width: 799px)").matches) openFullPlayer();
      break;
    default:
      break;
  }
}

function bindQueueDrag() {
  document.addEventListener("dragstart", (event) => {
    const row = event.target.closest(".queue-row[draggable='true']");
    if (!row) return;
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("text/plain", row.dataset.qIndex);
  });
  document.addEventListener("dragover", (event) => {
    const row = event.target.closest(".queue-row[draggable='true']");
    if (!row) return;
    event.preventDefault();
    row.classList.add("dragover");
  });
  document.addEventListener("dragleave", (event) => {
    const row = event.target.closest(".queue-row");
    if (row) row.classList.remove("dragover");
  });
  document.addEventListener("drop", (event) => {
    const row = event.target.closest(".queue-row[draggable='true']");
    if (!row) return;
    event.preventDefault();
    document.querySelectorAll(".queue-row.dragover").forEach((node) => node.classList.remove("dragover"));
    const from = Number(event.dataTransfer.getData("text/plain"));
    const to = Number(row.dataset.qIndex);
    if (Number.isFinite(from) && Number.isFinite(to)) moveQueueLocal(from, to);
  });
}

/* ======================================================================
   Errors and helpers
   ====================================================================== */

function handleError(error) {
  if (error instanceof ApiError && error.status === 401) {
    logout("Deine Sitzung ist abgelaufen. Bitte melde dich erneut an.");
    return;
  }
  const suffix = error?.retryAfter ? ` Versuche es in ${error.retryAfter} s.` : "";
  ui.toast(`${error?.message || "Das hat nicht geklappt."}${suffix}`, { tone: "error" });
}

function shuffleArray(list) {
  for (let index = list.length - 1; index > 0; index -= 1) {
    const other = Math.floor(Math.random() * (index + 1));
    [list[index], list[other]] = [list[other], list[index]];
  }
  return list;
}

function saveSession(session) {
  try {
    if (!session) localStorage.removeItem(SESSION_KEY);
    else localStorage.setItem(SESSION_KEY, JSON.stringify(session));
  } catch (_) {}
}

function loadSession() {
  try {
    const parsed = JSON.parse(localStorage.getItem(SESSION_KEY) || "null");
    if (!parsed || !parsed.token) return null;
    if (parsed.expiresAt && parsed.expiresAt * 1000 <= Date.now()) {
      localStorage.removeItem(SESSION_KEY);
      return null;
    }
    return parsed;
  } catch (_) {
    return null;
  }
}

function loadLikes() {
  try {
    const parsed = JSON.parse(localStorage.getItem(LIKES_KEY) || "[]");
    return new Set(Array.isArray(parsed) ? parsed : []);
  } catch (_) {
    return new Set();
  }
}

function saveLikes() {
  try {
    localStorage.setItem(LIKES_KEY, JSON.stringify([...state.liked]));
  } catch (_) {}
}

function loadVolume() {
  try {
    const raw = localStorage.getItem(VOLUME_KEY);
    if (raw === null) return 0.8;
    const saved = Number(raw);
    return Number.isFinite(saved) && saved >= 0 && saved <= 1 ? saved : 0.8;
  } catch (_) {
    return 0.8;
  }
}

function watchSystemTheme() {
  window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
    if (state.themeChoice === "system") {
      ui.applyTheme("system");
      renderTopbar(true);
    }
  });
}

// The favicon is a file request, so a picked accent can only reach it as a data URI of the
// asset with both fills swapped — the inline logos take the accent through CSS variables.
let logoAsset = null;
async function repaintFavicon() {
  const link = document.querySelector('link[rel="icon"]');
  if (!link) return;
  const accent = window.SaphireAccent.read();
  if (!accent) {
    link.href = "assets/saphire_logo.svg";
    return;
  }
  try {
    if (logoAsset === null) {
      const response = await fetch("assets/saphire_logo.svg");
      if (!response.ok) throw new Error("logo asset");
      logoAsset = await response.text();
    }
    const A = window.SaphireAccent;
    // The glyph rule of saphire_logo.dart: cream while white clears the tile 3:1, ink on a pale pick.
    const glyph = A.contrastRatio([255, 255, 255], A.hexToRgb(accent)) >= 3 ? "#FAF9F5" : "#1F1E1D";
    // One pass, not two replaceAll calls: a pick of the cream #FAF9F5 would otherwise be
    // swallowed by the second pass, which then also repaints the tile the first pass created.
    const svg = logoAsset.replace(/#D97757|#FAF9F5/g, (m) => (m === "#D97757" ? accent : glyph));
    link.href = "data:image/svg+xml," + encodeURIComponent(svg);
  } catch (_) {
    link.href = "assets/saphire_logo.svg";
  }
}

/* Start. */
boot();
