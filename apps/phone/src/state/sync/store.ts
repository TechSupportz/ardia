import { create } from "zustand";
import { sync, type SyncedView, type SyncEvent, type SyncStatus } from "../../platform/sync";

export type { PinnedTile, SyncedProfile } from "../../platform/sync";
import { settled } from "../pages/store";
import { history } from "../history/store";
import { historyCuts, type HistoryCut } from "../tabs/received";
import { applyTabSpaces, setTabProfile } from "../tabs/store";
import { tabSpacesFor } from "../tabs/spaces";
import type { Design } from "../../lib/design";
import { pinKey, pinsStillOnTheirWay } from "./spaces";
import { keepUnchanged } from "../../lib/keepUnchanged";
import { launchSpace, pickAfterView, spacePickSequence, spaceSwipeConfirmation, startupPatch, syncViewLoaded } from "./syncRules";

export const notePinSent = (profileSyncId: string | null, url: string) =>
  useSync.setState((state) => ({ pinsOnTheirWay: [...state.pinsOnTheirWay, pinKey(profileSyncId, url)] }));

export const OFF_STATUS: SyncStatus = {
  phase: "off",
  statusText: "Off",
  stalledMessage: null,
  attention: "none",
  isEnabled: false,
  isSyncing: false,
  isDemo: false,
  pendingDownloads: 0,
  lastSynced: null,
  folderName: null,
  deviceName: "",
  selectedProfileId: null,
  showsResetNotice: false,
  inboxProblem: null,
};

export const EMPTY_VIEW: SyncedView = { devices: [], profiles: [], search: null, syncedAt: null, selectedProfileId: null, receivers: [] };

type SyncData = {
  available: boolean;
  loaded: boolean;
  status: SyncStatus;
  view: SyncedView;
  revision: number;
  historyRemovals: ReadonlyMap<string | null, ReadonlySet<string>>;
  pinsOnTheirWay: string[];
  pickedProfileId: string | null;
};

export const useSync = create<SyncData>()(() => ({
  available: false,
  loaded: false,
  status: OFF_STATUS,
  view: EMPTY_VIEW,
  revision: 0,
  historyRemovals: new Map(),
  pinsOnTheirWay: [],
  pickedProfileId: null,
}));

export const syncData = () => useSync.getState();

const LOCAL_CHANGE_DELAY_MS = 1000;

let started = false;
let fetched = false;
const seen = { status: false, view: false };
let localTimer: ReturnType<typeof setTimeout> | null = null;
const inboxListeners = new Set<() => void>();
const shareFailureListeners = new Set<() => void>();

export const shownSpace = (state: Pick<SyncData, "view" | "status" | "pickedProfileId">) => launchSpace(state.view, state.status, state.pickedProfileId);

export function selectedProfileId(): string | null {
  return shownSpace(syncData())?.syncId ?? null;
}

export const selectedProfile = () => shownSpace(syncData());

let spacesDesign: Design = "original";

let followed: { design: Design; enabled: boolean; profiles: SyncedView["profiles"]; shown: string | null } | null = null;

function followSpaces() {
  const { status, view } = syncData();
  const shown = selectedProfileId();
  if (followed && followed.design === spacesDesign && followed.enabled === status.isEnabled && followed.profiles === view.profiles && followed.shown === shown) return;
  followed = { design: spacesDesign, enabled: status.isEnabled, profiles: view.profiles, shown };
  setTabProfile(shown);
  applyTabSpaces(tabSpacesFor(spacesDesign, status.isEnabled, view.profiles, shown));
}

useSync.subscribe(followSpaces);

export function setSpacesDesign(design: Design) {
  spacesDesign = design;
  followSpaces();
}

const swipeConfirmation = spaceSwipeConfirmation();
const pickSequence = spacePickSequence();

export function pickSpace(profileSyncId: string, swipeConfirmed?: () => void) {
  const pick = pickSequence.start(syncData().view);
  const recover = () => {
    if (!pickSequence.isLatest(pick) || syncData().pickedProfileId !== profileSyncId) return;
    swipeConfirmation.cancel();
    useSync.setState({ pickedProfileId: null });
  };
  swipeConfirmation.wait(profileSyncId, pick, swipeConfirmed, recover);
  useSync.setState({ pickedProfileId: profileSyncId });
  void settled(() => sync.selectProfile(profileSyncId, pick).then(() => true), false).then((done) => {
    pickSequence.settle(pick, done);
    if (!done) recover();
  });
}

function publish(patch: Partial<SyncData>) {
  const state = syncData();
  const kept = keepUnchanged(state, { ...state, ...patch });
  if (kept === state) return;
  useSync.setState({ ...kept, revision: state.revision + 1 });
}

function publishView(view: SyncedView) {
  const state = syncData();
  if (!pickSequence.accepts(view, state.view)) return;
  seen.view = true;
  publish({
    view,
    pinsOnTheirWay: pinsStillOnTheirWay(state.pinsOnTheirWay, view),
    pickedProfileId: pickAfterView(state.pickedProfileId, view),
    loaded: fetched && syncViewLoaded(view, true),
  });
  swipeConfirmation.observe(view);
}

function publishHistoryRemovals(historyRemovals: ReadonlyMap<string | null, ReadonlySet<string>>) {
  const view = syncData().view;
  const profiles = view.profiles.map((profile) => {
    const urls = historyRemovals.get(profile.syncId);
    return urls ? { ...profile, history: profile.history.filter((entry) => !urls.has(entry.url)) } : profile;
  });
  publish({ view: { ...view, profiles }, historyRemovals });
  const before = syncData().view;
  void settled(() => sync.view(), null).then((fresh) => {
    if (fresh && syncData().view === before && syncData().historyRemovals === historyRemovals) publishView(fresh);
  });
}

export function applyInboxHistoryRemovals(removals: readonly HistoryCut[]) {
  const applied = new Map<string | null, Set<string>>();
  try {
    for (const { urls, profileSyncId } of removals.flatMap(historyCuts)) {
      if (!urls.length) continue;
      history().removeVisits(urls, profileSyncId);
      const known = applied.get(profileSyncId) ?? new Set<string>();
      for (const url of urls) known.add(url);
      applied.set(profileSyncId, known);
    }
  } finally {
    if (applied.size) publishHistoryRemovals(applied);
  }
}

function onEvent(event: SyncEvent) {
  if (event.name === "sync.status") {
    seen.status = true;
    publish({ status: event.status });
  } else if (event.name === "sync.view") {
    publishView(event.view);
  }
  else if (event.name === "sync.inbox" && event.count > 0) for (const listener of inboxListeners) listener();
  else if (event.name === "sync.shareFailed") for (const listener of shareFailureListeners) listener();
}

export function startSyncSources(onInbox: () => void, onShareFailed?: () => void) {
  inboxListeners.add(onInbox);
  if (onShareFailed) shareFailureListeners.add(onShareFailed);
  if (started) return;
  started = true;
  try {
    sync.addListener(onEvent);
  } catch {
    useSync.setState({ loaded: true });
    return;
  }
  useSync.setState({ available: true });
  void Promise.all([settled(() => sync.status(), null), settled(() => sync.view(), null)]).then(([status, view]) => {
    fetched = true;
    const state = syncData();
    const initial = view && pickSequence.accepts(view, state.view) ? view : null;
    const patch = startupPatch(status, initial, seen);
    publish({
      ...patch,
      pickedProfileId: patch.view ? pickAfterView(state.pickedProfileId, patch.view) : state.pickedProfileId,
      loaded: syncViewLoaded(patch.view ?? state.view, seen.view || patch.view !== undefined),
    });
    if (patch.view) swipeConfirmation.observe(patch.view);
    onInbox();
  });
}

export function flushLocalChange() {
  if (!localTimer) return;
  clearTimeout(localTimer);
  localTimer = null;
  if (!syncData().status.isEnabled) return;
  try {
    sync.localDidChange();
  } catch {
    return;
  }
}

export function noteLocalChange() {
  if (!syncData().status.isEnabled) return;
  if (localTimer) clearTimeout(localTimer);
  localTimer = setTimeout(() => {
    localTimer = null;
    try {
      sync.localDidChange();
    } catch {
      return;
    }
  }, LOCAL_CHANGE_DELAY_MS);
}

export const setStatus = (status: SyncStatus) => publish({ status });
