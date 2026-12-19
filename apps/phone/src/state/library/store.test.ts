import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import test from "node:test";
import type { PhoneInbox, SyncedProfile, SyncedView } from "../../platform/sync.ts";
import { dismissToast, useToasts, watchToastOutcomes } from "../toasts/store.ts";
import { launchTabs, openTab } from "../tabs/tabsState.ts";
import type { TabSpaces } from "../tabs/spaces.ts";
import type { FeedVisit } from "./historyFeed.ts";

const dependency = `data:text/javascript,${encodeURIComponent(`
  import { createStore } from ${JSON.stringify(import.meta.resolve("zustand/vanilla"))};
  export const AppState = {}, Platform = { OS: "ios" };
  export const state = { counts: [], read: null, visits: [], reads: 0, inbox: [], applied: [], view: null, preferences: {}, preferenceError: null, deleteError: null, clearWebsiteError: null, hapticEvents: [], sendResult: null };
  export const useTabs = createStore(() => ({ incognito: false, spaces: { current: null, defaultId: null, known: [] } }));
  export const sync = {
    deviceId: () => null,
    send: async () => state.sendResult !== null,
    status: async () => ({ phase: "updated", isDemo: false }),
    syncNow: async () => {},
    sendState: async () => state.sendResult,
    inbox: async () => state.inbox,
    inboxApplied: async (ids) => { state.applied.push(...ids); },
    view: async () => state.view,
  };
  export const history = () => ({
    readBefore: (before, limit) => {
      state.reads++;
      return state.read ?? Promise.resolve(state.visits
        .filter((visit) => !before || visit.visitedAt < before.visitedAt || (visit.visitedAt === before.visitedAt && visit.id < before.id))
        .slice(0, limit));
    },
    removeVisits: (urls, profile) => {
      state.visits = state.visits.filter((visit) => visit.profileSyncId !== profile || !urls.includes(visit.url));
    },
    removeVisitsInSpace: (url, belongs) => {
      if (state.deleteError) throw state.deleteError;
      state.visits = state.visits.filter((visit) => visit.url !== url || !belongs(visit.profileSyncId));
    },
    clear: (since) => {
      state.visits = state.visits.filter((visit) => since !== null && visit.visitedAt < since);
    },
  });
  export const usageCountingWindow = () => (event) => state.counts.push(event);
  export const browserDatabase = () => null;
  export const readPreferences = () => state.preferences;
  export const writePreference = (_db, key, value) => {
    if (state.preferenceError) throw state.preferenceError;
    if (value === null) delete state.preferences[key];
    else state.preferences[key] = value;
  };
  export const settled = async (call, fallback) => {
    try { return await call(); } catch { return fallback; }
  };
  export const pages = {
    forgetNightShadeVerdicts: async () => {},
    clearWebsiteData: async () => { if (state.clearWebsiteError) throw state.clearWebsiteError; },
    clearsWebsiteDataSince: () => true,
  };
  export const haptic = (event) => state.hapticEvents.push(event);
  export const downloads = {}, blocking = {}, searchEngines = [];
  export const appVersion = () => "", openTab = () => {}, dismissSearch = () => {}, openRemote = () => {},
    openNewTab = () => {}, countUsage = () => {}, countPublicUsage = () => {}, markFailuresSeen = () => {},
    nightShadeDefaultChanged = () => {}, openExternal = () => {}, shareLinkList = () => {}, openPage = () => {},
    applySearchEngine = () => {}, clearArchivedTabs = () => {}, currentTabs = () => {},
    setAutoArchiveInterval = () => {}, refreshAppIcon = () => {}, closeSettings = () => {}, currentPreferences = () => {},
    savePreference = () => {}, setPreference = () => {}, showPreference = () => {},
    applyTabSpaces = () => {}, setTabProfile = () => {}, showDeck = () => {}, useBrowse = {},
    isDemoSession = () => false, pasteText = () => {}, useOnboarding = {}, feedSources = () => {},
    noteStopSyncing = () => {}, labTrace = () => {}, receiveSentTabs = () => [], setIncognito = () => {},
    updateTabById = () => {};
`)}`;

const stubbed = new Set([
  "../../platform/downloads", "../browse/store", "../history/store", "../pages/store", "../search/store",
  "../store/browserDatabase", "../store/database", "../tabs/store", "../telemetry/telemetry", "../downloads/outcomes",
  "../app/launchFlags", "../../platform/sync", "../onboarding/store", "../settings/passwords", "../../platform/lab",
  "../page/actions", "../../platform/appInfo", "../app/haptics", "../../platform/blocking", "../../platform/pages",
  "../../platform/system", "../search/omnibox", "../settings/appIcon", "../settings/nav", "../settings/store",
].map((path) => new URL(path, import.meta.url).href));

const storeUrl = new URL("./store.ts", import.meta.url).href;
const settingsUrl = new URL("../settings/actions.ts", import.meta.url).href;
const syncActionsUrl = new URL("../sync/actions.ts", import.meta.url).href;
const syncStoreUrl = new URL("../sync/store.ts", import.meta.url).href;
const hookedParents = new Set([storeUrl, settingsUrl, syncActionsUrl, syncStoreUrl]);
const hook = registerHooks({
  resolve(specifier, context, nextResolve) {
    const parent = context.parentURL;
    if (parent === syncActionsUrl && specifier === "react-native") return { url: dependency, shortCircuit: true };
    if (!parent || !hookedParents.has(parent) || !specifier.startsWith(".") || specifier.endsWith(".ts")) return nextResolve(specifier, context);
    if (stubbed.has(new URL(specifier, parent).href)) return { url: dependency, shortCircuit: true };
    return nextResolve(`${specifier}.ts`, context);
  },
});

const { state, useTabs } = await import(dependency) as {
  state: {
    counts: string[];
    visits: FeedVisit[];
    read: Promise<readonly FeedVisit[]> | null;
    reads: number;
    inbox: PhoneInbox[];
    applied: number[];
    view: SyncedView | Promise<SyncedView> | null;
    preferences: Record<string, string>;
    preferenceError: Error | null;
    deleteError: Error | null;
    clearWebsiteError: Error | null;
    hapticEvents: string[];
    sendResult: "oversized" | null;
  };
  useTabs: { setState(patch: { incognito?: boolean; spaces?: TabSpaces }): void };
};
const { closeLibrary, deleteHistoryEntries, HIDDEN_HISTORY_KEY, loadHistory, loadMoreHistory, openLibrary, useLibrary } = await import("./store.ts");
const { clearBrowsingData } = await import("../settings/actions.ts");
const { applyInbox, sendTab } = await import("../sync/actions.ts");
const { EMPTY_VIEW, OFF_STATUS, useSync } = await import("../sync/store.ts");
hook.deregister();

const urls = () => useLibrary.getState().history.map((entry) => entry.url);
const visit = (id: number, profileSyncId: string | null): FeedVisit => ({
  id,
  profileSyncId,
  url: `https://site-${id}.example/`,
  title: `Site ${id}`,
  visitedAt: id,
});

function syncedView(syncId: string, history: SyncedProfile["history"] = []): SyncedView {
  return {
    ...EMPTY_VIEW,
    selectedProfileId: syncId,
    profiles: [{ syncId, name: syncId, color: null, icon: null, isDefault: true, theme: null, deviceTabs: [], pinned: { tiles: [], sections: [] }, bookmarks: [], history, sendTargets: null }],
  };
}

function deferred<T>() {
  let resolve: (value: T) => void = () => {};
  let reject: (error: Error) => void = () => {};
  const promise = new Promise<T>((done, fail) => {
    resolve = done;
    reject = fail;
  });
  return { promise, resolve, reject };
}

function whenHistoryLoads(query: string) {
  const loaded = deferred<void>();
  const unsubscribe = useLibrary.subscribe((next) => {
    if (next.historyLoaded && next.historyQuery === query) {
      unsubscribe();
      loaded.resolve();
    }
  });
  return loaded.promise;
}

test.beforeEach(() => {
  state.read = null;
  state.preferences = {};
  state.preferenceError = null;
  state.deleteError = null;
  useSync.setState({ view: EMPTY_VIEW, status: OFF_STATUS });
});

test("a history read that fails after entering Incognito does not count usage", async () => {
  const read = deferred<readonly FeedVisit[]>();
  state.read = read.promise;
  openLibrary("history");
  const loading = loadHistory();
  closeLibrary();
  useTabs.setState({ incognito: true });
  read.reject(new Error("read failed"));
  await loading;
  assert.equal(useLibrary.getState().historyFailed, true);
  assert.deepEqual(state.counts, []);
  useTabs.setState({ incognito: false });
  await loadHistory();
  assert.deepEqual(state.counts, ["history_load_failures"]);
  state.read = null;
});

test("clearing History from Library or Settings immediately drops cached rows and pre-clear reads", async () => {
  for (const libraryOpen of [true, false]) {
    const row = visit(1, null);
    state.visits = [row];
    openLibrary("history");
    await loadHistory();
    assert.deepEqual(urls(), [row.url]);
    if (!libraryOpen) closeLibrary();

    const beforeClear = deferred<readonly FeedVisit[]>();
    state.read = beforeClear.promise;
    const loading = loadHistory("site");
    const replacement = deferred<readonly FeedVisit[]>();
    state.read = replacement.promise;
    const reads = state.reads;
    const clearing = clearBrowsingData({ history: true, cache: false, cookies: false, archive: false }, "allTime");
    assert.deepEqual(urls(), []);
    assert.equal(useLibrary.getState().historyLoaded, false);
    await clearing;
    assert.equal(state.reads, reads + Number(libraryOpen));

    beforeClear.resolve([row]);
    await loading;
    assert.deepEqual(urls(), []);
    if (libraryOpen) {
      const failed = deferred<void>();
      const unsubscribe = useLibrary.subscribe((next) => {
        if (next.historyFailed) failed.resolve();
      });
      replacement.reject(new Error("read failed"));
      await failed.promise;
      unsubscribe();
      assert.deepEqual(urls(), []);
    }

    state.read = null;
    openLibrary("history");
    await loadHistory("");
    assert.deepEqual(urls(), []);
    closeLibrary();
  }
});

test("a hidden History preference write failure still drops cleared rows and invalidates a pending search", async () => {
  const row = visit(1, null);
  state.visits = [row];
  openLibrary("history");
  await loadHistory("");
  assert.deepEqual(urls(), [row.url]);
  closeLibrary();

  const stale = deferred<readonly FeedVisit[]>();
  state.read = stale.promise;
  const searching = loadHistory("site");
  state.preferenceError = new Error("preference write failed");
  await assert.rejects(clearBrowsingData({ history: true, cache: false, cookies: false, archive: false }, "allTime"), state.preferenceError);
  assert.deepEqual(state.visits, []);
  assert.deepEqual(urls(), []);
  stale.resolve([row]);
  await searching;
  assert.deepEqual(urls(), []);
});

test("switching Spaces or changing membership drops cached History before the next read", async () => {
  const a = visit(1, "a");
  const b = visit(2, "b");
  const local = visit(3, null);
  const aScope = { current: "a", defaultId: "a", known: ["a", "b"] };
  useTabs.setState({ spaces: aScope });
  state.visits = [local, b, a];
  openLibrary("history");
  await loadHistory();
  assert.deepEqual(urls(), [local.url, a.url]);
  closeLibrary();

  const beforeSwitch = deferred<readonly FeedVisit[]>();
  state.read = beforeSwitch.promise;
  const loading = loadHistory("site");
  useTabs.setState({ spaces: { ...aScope, current: "b" } });
  openLibrary("history");
  assert.deepEqual(urls(), []);
  beforeSwitch.resolve(state.visits);
  await loading;
  assert.deepEqual(urls(), []);

  const bRead = deferred<readonly FeedVisit[]>();
  state.read = bRead.promise;
  const loadingB = loadHistory("");
  assert.deepEqual(urls(), []);
  bRead.reject(new Error("read failed"));
  await loadingB;
  assert.equal(useLibrary.getState().historyFailed, true);
  assert.deepEqual(urls(), []);

  state.read = null;
  await loadHistory("");
  assert.deepEqual(urls(), [b.url]);
  const search = deferred<readonly FeedVisit[]>();
  state.read = search.promise;
  const searching = loadHistory("site");
  search.reject(new Error("search failed"));
  await searching;
  assert.deepEqual(urls(), [b.url]);

  useTabs.setState({ spaces: { ...aScope, current: "b", defaultId: "b" } });
  assert.deepEqual(urls(), []);
  assert.equal(useLibrary.getState().historyFailed, false);
  state.read = null;
  await loadHistory("");
  assert.deepEqual(urls(), [local.url, b.url]);
  useSync.setState({ view: syncedView("a"), status: { ...OFF_STATUS, isEnabled: true } });
  assert.deepEqual(urls(), []);
  closeLibrary();
});

test("Mac History inbox removals update open and closed caches and discard reads started before deletion", async () => {
  const removed = visit(4, "a");
  const unassigned = { ...removed, id: 3, profileSyncId: null };
  const otherSpace = { ...removed, id: 2, profileSyncId: "b" };
  const remaining = visit(1, "a");
  useTabs.setState({ spaces: { current: "a", defaultId: "a", known: ["a", "b"] } });
  const view = syncedView("a");
  useSync.setState({ view, status: { ...OFF_STATUS, isEnabled: true } });
  state.view = view;
  for (const open of [true, false]) {
    state.visits = [removed, unassigned, otherSpace, remaining];
    openLibrary("history");
    await loadHistory();
    assert.deepEqual(urls(), [removed.url, remaining.url]);
    if (!open) closeLibrary();

    const stale = deferred<readonly FeedVisit[]>();
    state.read = stale.promise;
    const loading = loadHistory("site");
    const replacement = deferred<readonly FeedVisit[]>();
    state.read = replacement.promise;
    const reloaded = open ? whenHistoryLoads("site") : null;
    const reads = state.reads;
    const id = Number(open) + 1;
    const viewRead = deferred<SyncedView>();
    state.view = viewRead.promise;
    state.inbox = [{ id, received: [], removals: [{ profileSyncId: "a", urls: [removed.url], includesUnassigned: true }] }];
    const applying = applyInbox();
    const beforeView = await Promise.race([applying, new Promise((resolve) => setImmediate(resolve))]);
    assert.equal(beforeView, 0);
    assert.deepEqual(state.visits, [otherSpace, remaining]);
    assert.deepEqual(urls(), [remaining.url]);
    assert.equal(state.applied.at(-1), id);
    assert.equal(state.reads, reads + Number(open));

    stale.resolve([removed, unassigned, otherSpace, remaining]);
    await loading;
    assert.deepEqual(urls(), [remaining.url]);
    viewRead.resolve(view);

    state.read = null;
    if (open) {
      replacement.resolve([otherSpace, remaining]);
      await reloaded;
    } else {
      openLibrary("history");
      await loadHistory();
    }
    assert.deepEqual(urls(), [remaining.url]);
    closeLibrary();
  }
});

test("a Mac History removal from another Space leaves the open paged list mounted", async () => {
  const rows = Array.from({ length: 1100 }, (_, index) => {
    const id = 1100 - index;
    return { ...visit(id, "a"), visitedAt: id * 3000 };
  });
  const other = { ...rows[0]!, profileSyncId: "b", visitedAt: 0 };
  useTabs.setState({ spaces: { current: "a", defaultId: "a", known: ["a", "b"] } });
  const a = syncedView("a").profiles[0]!;
  const b = syncedView("b", [{ url: other.url, title: other.title, lastVisit: other.visitedAt, visits: 1 }]).profiles[0]!;
  const view = { ...syncedView("a"), profiles: [a, b] };
  useSync.setState({ view, status: { ...OFF_STATUS, isEnabled: true } });
  state.visits = [...rows, other];
  state.view = { ...view, profiles: [a, { ...b, history: [] }] };
  openLibrary("history");
  await loadHistory("");
  await loadMoreHistory();
  const shown = useLibrary.getState();
  assert.equal(shown.history.length, 999);
  const reads = state.reads;
  state.inbox = [{ id: 3, received: [], removals: [{ profileSyncId: "b", urls: [other.url], includesUnassigned: false }] }];
  const unsubscribe = useLibrary.subscribe((next) => assert.equal(next.history, shown.history));
  try {
    await applyInbox();
    assert.equal(state.applied.at(-1), 3);
    assert.equal(state.reads, reads);
    assert.equal(useLibrary.getState(), shown);
    assert.deepEqual(state.visits, rows);
  } finally {
    unsubscribe();
    closeLibrary();
  }
});

test("Mac-only rows follow sync snapshots even when no local visits changed", async () => {
  const mac = visit(1, "a");
  const previous = syncedView("a", [{ url: mac.url, title: mac.title, lastVisit: mac.visitedAt, visits: 1 }]);
  const removed = syncedView("a");
  state.visits = [];
  useSync.setState({ view: previous, status: { ...OFF_STATUS, isEnabled: true } });
  openLibrary("history");
  await loadHistory();
  assert.deepEqual(urls(), [mac.url]);
  closeLibrary();

  const stale = deferred<readonly FeedVisit[]>();
  state.read = stale.promise;
  const loading = loadHistory();
  useSync.setState({ view: removed });
  assert.deepEqual(urls(), []);
  stale.resolve([]);
  await loading;
  assert.deepEqual(urls(), []);

  state.read = null;
  useSync.setState({ view: previous });
  openLibrary("history");
  await loadHistory();
  assert.deepEqual(urls(), [mac.url]);
  state.view = removed;
  state.inbox = [{ id: 100, received: [], removals: [{ profileSyncId: "a", urls: [mac.url], includesUnassigned: false }] }];
  const reads = state.reads;
  await applyInbox();
  assert.equal(state.reads, reads + 1);
  assert.deepEqual(urls(), []);
  closeLibrary();
});

test("a History Delete callback survives a refresh in its Space and is rejected in another Space", async () => {
  const a = visit(1, "a");
  const b = { ...a, id: 2, profileSyncId: "b" };
  const spaces = { current: "a", defaultId: "a", known: ["a", "b"] };
  useTabs.setState({ spaces });
  const view = syncedView("a");
  useSync.setState({ view, status: { ...OFF_STATUS, isEnabled: true } });
  state.visits = [b, a];
  openLibrary("history");
  await loadHistory("");
  const { historyScope: scope } = useLibrary.getState();
  const rows = useLibrary.getState().history;
  const deleteFromA = () => deleteHistoryEntries(scope, rows);
  assert.deepEqual(urls(), [a.url]);

  const refreshing = deferred<readonly FeedVisit[]>();
  state.read = refreshing.promise;
  const mac = visit(3, "a");
  useSync.setState({ view: syncedView("a", [{ url: mac.url, title: mac.title, lastVisit: mac.visitedAt, visits: 1 }]) });
  assert.deepEqual(urls(), [a.url]);
  state.read = null;
  await deleteFromA();
  assert.deepEqual(state.visits, [b]);
  refreshing.resolve([b, a]);
  await refreshing.promise;
  assert.deepEqual(urls(), [mac.url]);

  state.visits = [b, a];
  useTabs.setState({ spaces: { ...spaces, current: "b" } });
  useSync.setState({ view: syncedView("b") });
  await loadHistory();
  assert.deepEqual(urls(), [b.url]);
  await deleteFromA();
  assert.deepEqual(state.visits, [b, a]);
  assert.deepEqual(urls(), [b.url]);

  await deleteHistoryEntries(useLibrary.getState().historyScope, useLibrary.getState().history);
  assert.deepEqual(state.visits, [a]);
  assert.deepEqual(urls(), []);
  closeLibrary();
});

test("making the selected Space the default invalidates an existing History Delete callback", async () => {
  const a = visit(1, "a");
  const unassigned = { ...a, id: 2, profileSyncId: null };
  const spaces = { current: "a", defaultId: "b", known: ["a", "b"] };
  useTabs.setState({ spaces });
  useSync.setState({ view: syncedView("a"), status: { ...OFF_STATUS, isEnabled: true } });
  state.visits = [unassigned, a];
  openLibrary("history");
  await loadHistory("");
  const { historyScope: scope } = useLibrary.getState();
  const rows = useLibrary.getState().history;
  const remove = () => deleteHistoryEntries(scope, rows);
  assert.deepEqual(urls(), [a.url]);

  useTabs.setState({ spaces: { ...spaces, defaultId: "a" } });
  await loadHistory("");
  await remove();
  assert.deepEqual(state.visits, [unassigned, a]);
  await deleteHistoryEntries(useLibrary.getState().historyScope, useLibrary.getState().history);
  assert.deepEqual(state.visits, []);
  closeLibrary();
});

test("a failed local History delete drops the hidden row and fences pending reads", async () => {
  const removed = visit(2, "a");
  const remaining = visit(1, "a");
  useTabs.setState({ spaces: { current: "a", defaultId: "a", known: ["a"] } });
  const view = syncedView("a", [{ url: removed.url, title: removed.title, lastVisit: removed.visitedAt, visits: 1 }]);
  useSync.setState({ view, status: { ...OFF_STATUS, isEnabled: true } });
  state.visits = [removed, remaining];
  openLibrary("history");
  await loadHistory("");
  const rows = useLibrary.getState().history.filter((entry) => entry.url === removed.url);
  assert.deepEqual(urls(), [removed.url, remaining.url]);

  const stale = deferred<readonly FeedVisit[]>();
  state.read = stale.promise;
  const loading = loadHistory("site");
  const replacement = deferred<readonly FeedVisit[]>();
  state.read = replacement.promise;
  const reloaded = whenHistoryLoads("site");
  state.deleteError = new Error("SQLite delete failed");
  assert.throws(() => deleteHistoryEntries(useLibrary.getState().historyScope, rows), state.deleteError);
  assert.deepEqual(JSON.parse(state.preferences[HIDDEN_HISTORY_KEY]!), { a: { [removed.url]: removed.visitedAt } });
  assert.deepEqual(state.visits, [removed, remaining]);
  assert.deepEqual(urls(), [remaining.url]);

  stale.resolve(state.visits);
  await loading;
  assert.deepEqual(urls(), [remaining.url]);
  replacement.resolve(state.visits);
  await reloaded;
  assert.deepEqual(urls(), [remaining.url]);
  closeLibrary();
});

test("same-Space History additions replace the page without clearing its visible rows", async () => {
  const rows = Array.from({ length: 1600 }, (_, index) => {
    const id = 1600 - index;
    return { ...visit(id, "a"), visitedAt: id * 3000 };
  });
  const added = { ...visit(1601, "a"), visitedAt: 1601 * 3000 };
  useTabs.setState({ spaces: { current: "a", defaultId: "a", known: ["a"] } });
  useSync.setState({ view: syncedView("a"), status: { ...OFF_STATUS, isEnabled: true } });
  state.visits = rows;
  openLibrary("history");
  await loadHistory("");
  await loadMoreHistory();
  const shown = useLibrary.getState().history;
  assert.equal(shown.length, 999);

  const stale = deferred<readonly FeedVisit[]>();
  state.read = stale.promise;
  const paging = loadMoreHistory();
  const replacement = deferred<readonly FeedVisit[]>();
  state.read = replacement.promise;
  useSync.setState({ view: syncedView("a", [{ url: added.url, title: added.title, lastVisit: added.visitedAt, visits: 1 }]) });
  assert.equal(useLibrary.getState().history, shown);
  stale.resolve(rows.slice(1000, 1500));
  await paging;
  assert.equal(useLibrary.getState().history, shown);

  const reloaded = whenHistoryLoads("");
  state.read = null;
  replacement.resolve(rows.slice(0, 500));
  await reloaded;
  assert.deepEqual(urls(), [added.url, ...rows.slice(0, shown.length).map((row) => row.url)]);
  closeLibrary();
});

test("a native website clear failure shows an error and skips the success haptic", async () => {
  const choice = { history: false, cache: true, cookies: true, archive: false };
  state.hapticEvents.length = 0;
  state.clearWebsiteError = new Error("native clear failed");
  try {
    await clearBrowsingData(choice, "allTime");
    assert.deepEqual(state.hapticEvents, []);
    assert.equal(useToasts.getState().toast?.outcome, "error");

    state.clearWebsiteError = null;
    await clearBrowsingData(choice, "allTime");
    assert.deepEqual(state.hapticEvents, ["success"]);
    assert.equal(useToasts.getState().toast?.title, "Cleared Browsing Data");
  } finally {
    state.clearWebsiteError = null;
    dismissToast();
  }
});

test("a failed send retried while its toast is visible gets a fresh error toast", async () => {
  const { tab } = openTab(launchTabs([], 0), { url: "https://example.com/", origin: "typed", isPrivate: false }, 0, "retry");
  const mac = { id: "mac", name: "Mac", kind: "mac", lastSeen: null, isCurrent: false, canReceiveTabs: true };
  try {
    await sendTab(tab, mac);
    const first = useToasts.getState().toast;
    assert.equal(first?.outcome, "error");

    await sendTab(tab, mac);
    const retry = useToasts.getState().toast;
    assert.equal(retry?.outcome, "error");
    assert.equal(retry?.title, first?.title);
    assert.notEqual(retry?.id, first?.id);
  } finally {
    dismissToast();
  }
});

test("an oversized send fires error feedback when its sending toast updates in place", async () => {
  const { tab } = openTab(launchTabs([], 0), { url: "https://example.com/oversized", origin: "typed", isPrivate: false }, 0, "oversized");
  const mac = { id: "mac", name: "Mac", kind: "mac", lastSeen: null, isCurrent: false, canReceiveTabs: true };
  const feedback: string[] = [];
  const stages: string[] = [];
  const stopFeedback = watchToastOutcomes((event) => feedback.push(event));
  const stopStages = useToasts.subscribe(({ toast }) => { if (toast) stages.push(toast.stage); });
  state.sendResult = "oversized";
  try {
    await sendTab(tab, mac);
    assert.equal(useToasts.getState().toast?.stage, "sending");
    const sendingId = useToasts.getState().toast?.id;
    assert.deepEqual(feedback, []);

    await new Promise<void>((resolve) => setImmediate(resolve));
    assert.deepEqual(stages, ["sending", "failed"]);
    assert.equal(useToasts.getState().toast?.id, sendingId);
    assert.deepEqual(feedback, ["error"]);
  } finally {
    stopFeedback();
    stopStages();
    state.sendResult = null;
    dismissToast();
  }
});
