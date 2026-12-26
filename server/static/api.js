// Thin client for the Saphire API. Everything is same-origin, so no base URL is needed.
// Responses are the documented JSON shape; a non-2xx answer becomes an ApiError carrying the
// server's message, which the pages show instead of inventing their own reason.

export class ApiError extends Error {
  constructor(message, status = 0, retryAfter = 0) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.retryAfter = retryAfter;
  }
}

export function createApi(getSession) {
  async function request(path, { method = "GET", body, auth = true, headers = {} } = {}) {
    const finalHeaders = { Accept: "application/json", ...headers };
    const session = getSession();
    if (auth && session?.token) finalHeaders.Authorization = `Bearer ${session.token}`;
    let payload = body;
    if (body !== undefined && !(body instanceof FormData) && typeof body !== "string") {
      finalHeaders["Content-Type"] = "application/json";
      payload = JSON.stringify(body);
    }
    let response;
    try {
      response = await fetch(path, { method, headers: finalHeaders, body: payload });
    } catch (_) {
      throw new ApiError("Der Server antwortet nicht. Läuft er noch?");
    }
    const text = await response.text();
    let data = null;
    if (text) {
      try {
        data = JSON.parse(text);
      } catch (_) {
        data = null;
      }
    }
    if (!response.ok) {
      const retryAfter = Number(response.headers.get("Retry-After") || 0);
      const message = data && typeof data.error === "string"
        ? data.error
        : `Der Server antwortet mit ${response.status}.`;
      throw new ApiError(message, response.status, retryAfter);
    }
    return data;
  }

  function upload(file, onProgress) {
    return new Promise((resolve, reject) => {
      const session = getSession();
      const form = new FormData();
      form.append("file", file, file.name);
      const xhr = new XMLHttpRequest();
      xhr.open("POST", "/api/music/upload");
      if (session?.token) xhr.setRequestHeader("Authorization", `Bearer ${session.token}`);
      xhr.upload.addEventListener("progress", (event) => {
        if (event.lengthComputable && onProgress) onProgress(event.loaded / event.total);
      });
      xhr.addEventListener("load", () => {
        let data = null;
        try {
          data = JSON.parse(xhr.responseText);
        } catch (_) {}
        if (xhr.status >= 200 && xhr.status < 300 && data) {
          resolve(data);
          return;
        }
        const retryAfter = Number(xhr.getResponseHeader("Retry-After") || 0);
        reject(new ApiError(
          data && typeof data.error === "string" ? data.error : `Upload fehlgeschlagen (${xhr.status}).`,
          xhr.status,
          retryAfter,
        ));
      });
      xhr.addEventListener("error", () => reject(new ApiError("Der Upload konnte nicht gesendet werden.")));
      xhr.addEventListener("abort", () => reject(new ApiError("Der Upload wurde abgebrochen.")));
      xhr.send(form);
    });
  }

  return {
    request,
    me: () => request("/api/session"),
    refreshStreamToken: (streamToken) => request("/api/session/stream-token", { method: "POST", body: { stream_token: streamToken } }),
    login: (username, password) => request("/api/login", { method: "POST", body: { username, password }, auth: false }),
    register: (username, password) => request("/api/register", { method: "POST", body: { username, password }, auth: false }),
    tracks: () => request("/api/music"),
    searchTracks: (query, { limit = 100, offset = 0 } = {}) => request(
      `/api/music/search?q=${encodeURIComponent(query)}&limit=${limit}&offset=${offset}`,
    ),
    updateTrack: (id, changes) => request(`/api/music/${id}`, { method: "PATCH", body: changes }),
    deleteTrack: (id) => request(`/api/music/${id}`, { method: "DELETE" }),
    adminUsers: () => request("/api/admin/users"),
    setUserRole: (id, role) => request(`/api/admin/users/${id}`, { method: "PATCH", body: { role } }),
    playbackProgress: (trackId) => request(`/api/playback/progress/${trackId}`),
    savePlaybackProgress: (trackId, positionMs) => request(`/api/playback/progress/${trackId}`, {
      method: "PUT",
      body: { position_ms: positionMs },
    }),
    upload,
    playlists: () => request("/api/playlists"),
    playlist: (id) => request(`/api/playlists/${id}`),
    createPlaylist: (name) => request("/api/playlists", { method: "POST", body: { name } }),
    deletePlaylist: (id) => request(`/api/playlists/${id}`, { method: "DELETE" }),
    addSong: (id, trackId) => request(`/api/playlists/${id}/songs`, { method: "POST", body: { track_id: trackId } }),
    removeSong: (id, position) => request(`/api/playlists/${id}/songs/${position}`, { method: "DELETE" }),
    queue: () => request("/api/queue"),
    fillQueue: (source, sourceId) => request("/api/queue", {
      method: "POST",
      body: source === "library" ? { source } : { source, source_id: sourceId },
    }),
    appendQueue: (trackId) => request("/api/queue/songs", { method: "POST", body: { track_id: trackId } }),
    removeQueue: (position) => request(`/api/queue/${position}`, { method: "DELETE" }),
    clearQueue: () => request("/api/queue", { method: "DELETE" }),
    streamUrl(trackId) {
      const session = getSession();
      const token = session?.streamToken || "";
      return `/api/music/${trackId}?token=${encodeURIComponent(token)}`;
    },
  };
}
