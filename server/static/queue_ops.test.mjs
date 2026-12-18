import assert from "node:assert/strict";
import test from "node:test";

import { carryManualPositions, serverRemovalTarget } from "./queue_ops.js";

test("manual marks follow the same slot and do not mark both copies of a song", () => {
  const fetched = [
    { position: 1, track_id: 8 },
    { position: 2, track_id: 4 },
    { position: 3, track_id: 8 },
  ];
  const manual = carryManualPositions([{ position: 3, trackId: 8 }], fetched);
  assert.deepEqual([...manual], [3]);
});

test("manual marks fall back to the next unclaimed copy after a renumber", () => {
  const fetched = [
    { position: 1, track_id: 8 },
    { position: 2, track_id: 8 },
    { position: 3, track_id: 4 },
  ];
  const manual = carryManualPositions(
    [
      { position: 2, trackId: 8 },
      { position: 1, trackId: 8 },
    ],
    fetched,
  );
  assert.deepEqual([...manual].sort(), [1, 2]);
});

test("a removal addresses the exact slot before falling back to the same song", () => {
  const server = [
    { position: 1, track_id: 8 },
    { position: 2, track_id: 4 },
    { position: 3, track_id: 8 },
  ];
  assert.equal(serverRemovalTarget(server, { position: 3, track_id: 8 }, 0).position, 3);
  assert.equal(serverRemovalTarget(server, { position: 9, track_id: 8 }, 1).position, 3);
  assert.equal(serverRemovalTarget(server, { position: 9, track_id: 7 }, 0), undefined);
});
