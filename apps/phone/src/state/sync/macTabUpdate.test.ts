import assert from "node:assert/strict";
import test from "node:test";
import { keepUnchanged } from "../../lib/keepUnchanged.ts";
import { spacesByName } from "./spaces.ts";
import { launchSpace } from "./syncRules.ts";
import { status, view } from "../../../test/syncFixture.ts";

const withMacTab = (before: ReturnType<typeof view>, title: string) => {
  const next = structuredClone(before);
  next.profiles[0]!.deviceTabs = [{ deviceId: "mac", deviceName: "Mac", kind: "mac", tabs: [{ url: "https://a.example/", title }] } as never];
  return keepUnchanged(before, next);
};

test("a Mac tab change in a sync update keeps the spaces a card can move to, so the cards do not redraw", () => {
  const first = view();
  assert.ok(first.profiles.length > 0);
  const shown = spacesByName(first.profiles);
  const changed = withMacTab(first, "Changed");
  assert.notEqual(changed.profiles, first.profiles);
  assert.equal(spacesByName(changed.profiles), shown);
});

test("renaming a space or changing its icon gives the cards the new spaces", () => {
  const first = view();
  const shown = spacesByName(first.profiles);
  const renamed = structuredClone(first);
  renamed.profiles[0]!.name = `${first.profiles[0]!.name} renamed`;
  const named = spacesByName(renamed.profiles);
  assert.notEqual(named, shown);
  assert.equal(named[0]!.name, renamed.profiles[0]!.name);
  const iconed = structuredClone(renamed);
  iconed.profiles[0]!.icon = "star";
  assert.equal(spacesByName(iconed.profiles)[0]!.icon, "star");
});

test("a Mac tab change keeps the shown space's colour and theme, so the app's look is not rebuilt", () => {
  const first = view({ shownProfileId: "work" });
  first.profiles[0]!.theme = { colors: ["#123456"], darkColors: null };
  const changed = withMacTab(first, "Changed");
  const showing = status({ selectedProfileId: "work" });
  const picked = first.profiles[0]!.syncId;
  const before = launchSpace(first, showing, picked)!;
  const after = launchSpace(changed, showing, picked)!;
  assert.equal(before.syncId, picked);
  assert.equal(after.syncId, picked);
  assert.notEqual(after, before);
  assert.equal(after.theme, before.theme);
  assert.equal(after.color, before.color);
});
