import assert from "node:assert/strict";
import { test } from "node:test";
import { closeSettings, closeSettingsFrom, followSettingsPath, offerAppIconPage, offerBrowseForMePage, offerSyncPages, openSettings, popSettings, popSettingsIf, pushSettings, requestCloseSettings, selectSettingsCategory, setSettingsLeaveGuard, settingsCategoryFor, settingsDestinationKeys, settingsNav, settingsPath, settingsRouteFromKey, settingsRouteKey, type SettingsRoute } from "./nav.ts";

test("every settings route turns into a path key and back, a filter list keeping its id", () => {
  const routes: SettingsRoute[] = [{ page: "appearance" }, { page: "siteSettings" }, { page: "filterList", id: "easylist:v2" }, { page: "syncConnect" }, { page: "whatsSent" }];
  for (const route of routes) assert.deepEqual(settingsRouteFromKey(settingsRouteKey(route)), route);
  assert.equal(settingsRouteFromKey("nowhere"), null);
});

test("switching sidebar categories replaces the detail history within the same Settings opening", () => {
  openSettings();
  const generation = settingsNav().generation;
  assert.equal(settingsCategoryFor(settingsNav().stack), null);
  selectSettingsCategory("search");
  pushSettings({ page: "searchEngine" });
  assert.equal(settingsCategoryFor(settingsNav().stack), "search");
  selectSettingsCategory("appearance");
  assert.equal(settingsNav().generation, generation);
  assert.deepEqual(settingsPath(settingsNav().stack), ["appearance"]);
  pushSettings({ page: "theme" });
  popSettings();
  assert.deepEqual(settingsPath(settingsNav().stack), ["appearance"]);
  popSettings();
  assert.equal(settingsCategoryFor(settingsNav().stack), null);
  closeSettings();
});

test("a direct settings link highlights its category and selecting a new category restores the list as the back destination", () => {
  openSettings({ page: "filterList", id: "easylist" }, { direct: true });
  assert.equal(settingsCategoryFor(settingsNav().stack), "siteSettings");
  selectSettingsCategory("general");
  assert.deepEqual(settingsPath(settingsNav().stack), ["general"]);
  popSettings();
  assert.equal(settingsNav().open, true);
  assert.deepEqual(settingsNav().stack, [{ page: "root" }]);
  closeSettings();
});

test("the native stack's path is the store's stack under the root, and a native pop leaves the store where the stack is", () => {
  openSettings();
  pushSettings({ page: "siteSettings" });
  pushSettings({ page: "filterLists" });
  assert.deepEqual(settingsPath(settingsNav().stack), ["siteSettings", "filterLists"]);
  followSettingsPath(["siteSettings"]);
  assert.deepEqual(settingsNav().stack, [{ page: "root" }, { page: "siteSettings" }]);
  assert.equal(settingsNav().popping, true);
  followSettingsPath([]);
  assert.deepEqual(settingsNav().stack, [{ page: "root" }]);
  closeSettings();
  followSettingsPath(["about"]);
  assert.equal(settingsNav().open, false);
});

test("where sync isn't offered, the sync pages are never opened or pushed, and the rest of Settings is untouched", () => {
  offerSyncPages(() => false);
  closeSettings();
  openSettings({ page: "sync" });
  assert.equal(settingsNav().open, false);
  openSettings({ page: "appearance" });
  assert.deepEqual(settingsNav().stack.map((route) => route.page), ["root", "appearance"]);
  for (const page of ["sync", "syncConnect", "syncWords", "syncScan"] as const) pushSettings({ page });
  assert.deepEqual(settingsNav().stack.map((route) => route.page), ["root", "appearance"]);
  offerSyncPages(() => true);
  pushSettings({ page: "sync" });
  assert.deepEqual(settingsNav().stack.map((route) => route.page), ["root", "appearance", "sync"]);
  closeSettings();
});

test("Browse for Me's page opens only where the phone offers it, as on iPhone, and never on Android", () => {
  closeSettings();
  assert.deepEqual(settingsRouteFromKey("browseForMe"), { page: "browseForMe" });
  offerBrowseForMePage(() => false);
  openSettings({ page: "browseForMe" });
  assert.equal(settingsNav().open, false);
  openSettings();
  pushSettings({ page: "browseForMe" });
  assert.deepEqual(settingsNav().stack.map((route) => route.page), ["root"]);
  offerBrowseForMePage(() => true);
  pushSettings({ page: "browseForMe" });
  assert.deepEqual(settingsNav().stack.map((route) => route.page), ["root", "browseForMe"]);
  closeSettings();
  offerBrowseForMePage(() => false);
});

test("the pages a Settings screen links to are mounted before the tap, so a pushed pane has its title from its first frame", () => {
  offerSyncPages(() => true);
  offerBrowseForMePage(() => false);
  assert.deepEqual(settingsDestinationKeys([{ page: "root" }]), ["sync", "general", "passwords", "tabs", "appearance", "search", "siteSettings", "experimental"]);
  assert.deepEqual(settingsDestinationKeys([{ page: "root" }, { page: "general" }]), ["general", "defaultBrowser", "clearData", "whatsSent", "about"]);
  assert.deepEqual(settingsDestinationKeys([{ page: "root" }, { page: "passwords" }]), ["passwords", "sync"]);
  assert.deepEqual(settingsDestinationKeys([{ page: "root" }, { page: "siteSettings" }, { page: "filterLists" }, { page: "filterList", id: "easylist" }]), ["siteSettings", "filterLists", "filterList:easylist"]);
  assert.deepEqual(settingsDestinationKeys([{ page: "root" }, { page: "experimental" }]), ["experimental"]);
  offerSyncPages(() => false);
  assert.equal(settingsDestinationKeys([{ page: "root" }]).includes("sync"), false);
  assert.equal(settingsDestinationKeys([{ page: "root" }]).includes("passwords"), true);
  assert.deepEqual(settingsDestinationKeys([{ page: "root" }, { page: "passwords" }]), ["passwords"]);
  offerSyncPages(() => true);
});

test("a late dismissal or path change from an earlier Settings sheet leaves a newer Settings as it is", () => {
  openSettings({ page: "siteSettings" });
  const earlier = settingsNav().generation;
  openSettings({ page: "appearance" });
  const newer = settingsNav().generation;
  assert.notEqual(earlier, newer);
  followSettingsPath(["filterLists"], earlier);
  assert.deepEqual(settingsNav().stack, [{ page: "root" }, { page: "appearance" }]);
  closeSettingsFrom(earlier);
  assert.equal(settingsNav().open, true);
  followSettingsPath([], newer);
  assert.deepEqual(settingsNav().stack, [{ page: "root" }]);
  closeSettingsFrom(newer);
  assert.equal(settingsNav().open, false);
});

test("the App Icon page opens from Appearance only where the phone offers icons to choose, and is mounted with Appearance's other links", () => {
  closeSettings();
  assert.deepEqual(settingsRouteFromKey(settingsRouteKey({ page: "appIcon" })), { page: "appIcon" });
  offerAppIconPage(() => false);
  openSettings({ page: "appearance" });
  pushSettings({ page: "appIcon" });
  assert.deepEqual(settingsNav().stack.map((route) => route.page), ["root", "appearance"]);
  assert.deepEqual(settingsDestinationKeys(settingsNav().stack), ["appearance", "theme"]);
  offerAppIconPage(() => true);
  assert.deepEqual(settingsDestinationKeys(settingsNav().stack), ["appearance", "theme", "appIcon"]);
  pushSettings({ page: "appIcon" });
  assert.deepEqual(settingsPath(settingsNav().stack), ["appearance", "appIcon"]);
  closeSettings();
  offerAppIconPage(() => false);
});

test("category switching and sidebar dismissal defer to an active leave guard, and stale page pops leave another detail intact", () => {
  openSettings({ page: "siteSettings" });
  pushSettings({ page: "filterLists" });
  pushSettings({ page: "myFilters" });
  let pending: (() => void) | null = null;
  setSettingsLeaveGuard((proceed) => {
    pending = proceed;
    return true;
  });
  selectSettingsCategory("appearance");
  assert.deepEqual(settingsPath(settingsNav().stack), ["siteSettings", "filterLists", "myFilters"]);
  requestCloseSettings();
  assert.equal(settingsNav().open, true);
  assert.notEqual(pending, null);
  setSettingsLeaveGuard(null);
  pending!();
  assert.equal(settingsNav().open, false);

  openSettings({ page: "search" });
  pushSettings({ page: "searchEngine" });
  assert.equal(popSettingsIf("syncConnect"), false);
  assert.equal(popSettingsIf("clearData"), false);
  assert.deepEqual(settingsPath(settingsNav().stack), ["search", "searchEngine"]);
  assert.equal(popSettingsIf("searchEngine"), true);
  assert.deepEqual(settingsPath(settingsNav().stack), ["search"]);
  closeSettings();
});
