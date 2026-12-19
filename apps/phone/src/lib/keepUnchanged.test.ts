import assert from "node:assert/strict";
import test from "node:test";
import { keepUnchanged } from "./keepUnchanged.ts";

const view = (title: string, syncedAt: number) => ({
  syncedAt,
  devices: [{ id: "mac", name: "Mac" }],
  profiles: [
    { syncId: "work", deviceTabs: [{ deviceId: "mac", tabs: [{ url: "https://a.example/", title }] }], bookmarks: [{ key: "1", url: "https://b.example/", children: null }] },
    { syncId: "home", deviceTabs: [], bookmarks: [] },
  ],
});

test("a sync update keeps every part that did not change, so only what changed re-renders", () => {
  const before = view("A", 1);
  const after = keepUnchanged(before, view("A changed", 2));
  assert.deepEqual(after, view("A changed", 2));
  assert.notEqual(after, before);
  assert.equal(after.devices, before.devices);
  assert.equal(after.profiles[1], before.profiles[1]);
  assert.equal(after.profiles[0]!.bookmarks, before.profiles[0]!.bookmarks);
  assert.notEqual(after.profiles[0]!.deviceTabs, before.profiles[0]!.deviceTabs);
  assert.notEqual(after.profiles, before.profiles);
});

test("an identical update gives back the old value itself", () => {
  const before = view("A", 1);
  assert.equal(keepUnchanged(before, view("A", 1)), before);
});

test("added, removed and retyped fields and items are never kept from before", () => {
  assert.deepEqual(keepUnchanged({ a: 1, b: [1, 2] } as Record<string, unknown>, { a: 1 }), { a: 1 });
  assert.deepEqual(keepUnchanged({ a: 1 } as Record<string, unknown>, { a: 1, b: null }), { a: 1, b: null });
  assert.deepEqual(keepUnchanged([1, 2, 3], [1, 2]), [1, 2]);
  assert.deepEqual(keepUnchanged<unknown>({ a: [1] }, { a: { 0: 1 } }), { a: { 0: 1 } });
  assert.deepEqual(keepUnchanged<unknown>(null, { a: 1 }), { a: 1 });
});
