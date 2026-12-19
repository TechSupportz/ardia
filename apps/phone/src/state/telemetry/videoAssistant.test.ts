import assert from "node:assert/strict";
import { test } from "node:test";
import { createGate, DAILY_KEY } from "../../lib/telemetryGate.ts";
import { COUNTED, EVENT_FIELDS, parseDaily } from "../../lib/telemetrySchema.ts";
import { countVideoAssistant, VIDEO_ASSISTANT_COUNTS } from "./videoAssistant.ts";

test("assistant usage admits only fixed counts for non-private sessions and honors consent", () => {
  const stored = new Map<string, string>();
  const gate = createGate({
    store: { read: (key) => stored.get(key) ?? null, write: (key, value) => { if (value === null) stored.delete(key); else stored.set(key, value); } },
    post: async () => 200,
    canPost: () => true,
    newId: () => "00000000-0000-4000-8000-000000000001",
    device: () => ({ platform: "android", appVersion: "1.0.0", osVersion: "15", environment: "test" }),
    now: () => Date.parse("2026-12-09T12:00:00Z"),
    setTimer: () => 0,
    clearTimer: () => {},
  });
  gate.load();
  const note = (action: string, isPrivate = false) => countVideoAssistant({ action, isPrivate }, gate.count);
  note("opened");
  assert.equal(stored.has(DAILY_KEY), false);
  gate.setSharing(true, "settings");
  for (const [action, field] of Object.entries(VIDEO_ASSISTANT_COUNTS)) {
    note(action);
    note(action, true);
    assert.ok((COUNTED as readonly string[]).includes(field));
    assert.equal(EVENT_FIELDS.usage_counts[field].kind, "count");
    assert.equal(parseDaily(stored.get(DAILY_KEY)!)![field], 1);
  }
  const before = stored.get(DAILY_KEY);
  for (const action of ["https://private.example/video", "42", "toString", "__proto__", ""]) note(action);
  countVideoAssistant({ action: "opened", isPrivate: undefined as unknown as boolean }, gate.count);
  assert.equal(stored.get(DAILY_KEY), before);
  gate.setSharing(false, "settings");
  note("gesture");
  assert.equal(stored.has(DAILY_KEY), false);
});
