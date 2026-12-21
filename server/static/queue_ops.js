// Pure queue helpers for the web client, separated so node --test can check them without a
// browser DOM. The app still owns all requests and rendering.

// Carries the "own song" marks across a queue refresh. Prefer the exact position and track;
// if another device moved the list, fall back to the next unclaimed copy of the same track.
// One track id must never mark every copy of a duplicate song.
export function carryManualPositions(manualBefore, fetched) {
  const claimed = new Set();
  const manual = new Set();
  for (const old of manualBefore) {
    let candidate = fetched.find((entry) => (
      Number(entry.track_id) === old.trackId &&
      Number(entry.position) === old.position &&
      !claimed.has(Number(entry.position))
    ));
    if (!candidate) {
      candidate = fetched.find((entry) => (
        Number(entry.track_id) === old.trackId &&
        !claimed.has(Number(entry.position))
      ));
    }
    if (candidate) {
      claimed.add(Number(candidate.position));
      manual.add(Number(candidate.position));
    }
  }
  return manual;
}

// Which row of the server queue a click on a local mirror row names. The exact slot wins;
// when another device renumbered the list, the matching occurrence of the same song is the
// closest honest answer, and never a different song's slot.
export function serverRemovalTarget(server, entry, occurrence) {
  const matches = server.filter((row) => row.track_id === entry.track_id);
  return server.find((row) => (
    Number(row.position) === Number(entry.position) && row.track_id === entry.track_id
  )) || matches[occurrence] || matches[matches.length - 1];
}
