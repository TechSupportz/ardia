import { create } from "zustand";
import { downloads } from "../../platform/downloads";
import { openTab } from "../browse/store";
import { history } from "../history/store";
import { settled } from "../pages/store";
import { dismissSearch } from "../search/store";
import { openRemote } from "../sync/actions";
import { readPreferences, writePreference } from "../store/browserDatabase";
import { browserDatabase } from "../store/database";
import { selectedProfile, shownSpace, syncData, useSync } from "../sync/store";
import { belongsToSpace } from "../tabs/spaces";
import { openNewTab, useTabs } from "../tabs/store";
import { countUsage, usageCountingWindow } from "../telemetry/telemetry";
import { markFailuresSeen } from "../downloads/outcomes";
import { forgettingHidden, hidingEntry, keepingHidden, type HiddenHistory, type HistoryEntry, type HistoryVisitInput } from "./historyTimeline";
import { createHistoryFeed } from "./historyFeed";
import { createHistoryLoader } from "./historyLoader";
import { destinationWords } from "../../lib/sharedWords";

export type DownloadedFile = Awaited<ReturnType<typeof downloads.files>>[number];

export type LibrarySection = "history" | "bookmarks" | "downloads";

export const LIBRARY_SECTIONS: readonly LibrarySection[] = ["history", "bookmarks", "downloads"];

export const LIBRARY_NAMES: Record<LibrarySection, string> = { history: destinationWords.history, bookmarks: destinationWords.bookmarks, downloads: destinationWords.downloads };

export const LIBRARY_SYMBOLS: Record<LibrarySection, string> = { history: "clock", bookmarks: "book", downloads: "arrow.down.circle" };

export const LIBRARY_SEARCH_PROMPTS: Record<LibrarySection, string | null> = { history: "Search History", bookmarks: "Search Bookmarks", downloads: null };
export const LIBRARY_CLEAR_DATA = "clearData";

export const HIDDEN_HISTORY_KEY = "library.hiddenHistory";

type LibraryState = {
  open: boolean;
  section: LibrarySection;
  alone: boolean;
  path: string[];
  historyScope: number;
  history: readonly HistoryEntry[];
  historyLoaded: boolean;
  historyQuery: string;
  historyComplete: boolean;
  historyFailed: boolean;
  historyPending: boolean;
  files: DownloadedFile[];
  filesLoaded: boolean;
};

const emptyHistory = { history: [], historyLoaded: false, historyQuery: "", historyComplete: false, historyFailed: false, historyPending: false };

export const useLibrary = create<LibraryState>()(() => ({ open: false, section: "history", alone: false, path: [], historyScope: 0, ...emptyHistory, files: [], filesLoaded: false }));

export function openLibrary(section: LibrarySection, { alone = false }: { alone?: boolean } = {}) {
  useLibrary.setState({ open: true, section, alone, path: [] });
  if (section === "downloads") markFailuresSeen();
  if (!useTabs.getState().incognito) countUsage("library_opened");
}

const DECK_MENU_COUNTS = { history: "deck_menu_history_opened", bookmarks: "deck_menu_bookmarks_opened", downloads: "deck_menu_downloads_opened" } as const;

export function openLibraryFromDeck(section: keyof typeof DECK_MENU_COUNTS) {
  if (!useTabs.getState().incognito) countUsage(DECK_MENU_COUNTS[section]);
  openLibrary(section);
}

export const closeLibrary = () => useLibrary.setState({ open: false });

export function libraryBack(): boolean {
  const { open, path } = useLibrary.getState();
  if (!open) return false;
  if (path.length) popLibraryPage();
  else closeLibrary();
  return true;
}

export function openFromLibrary(url: string, title: string) {
  const incognito = useTabs.getState().incognito;
  closeLibrary();
  dismissSearch();
  if (!incognito) openRemote(url, title, null);
  else if (/^https?:\/\//i.test(url)) openTab(openNewTab({ url, title, origin: "link", isPrivate: true }).id);
}

export function showLibrarySection(section: LibrarySection) {
  const { section: shown, alone } = useLibrary.getState();
  if (shown === section || alone) return;
  useLibrary.setState({ section, path: [] });
  if (section === "downloads") markFailuresSeen();
}

export const pushLibraryPage = (page: string) => useLibrary.setState((state) => ({ path: [...state.path, page] }));

export const followLibraryPath = (path: string[]) => useLibrary.setState({ path });

export const popLibraryPage = () => useLibrary.setState((state) => ({ path: state.path.slice(0, -1) }));

type StoredHidden = Record<string, Record<string, number>>;

function storedHidden(): StoredHidden {
  const raw = readPreferences(browserDatabase())[HIDDEN_HISTORY_KEY];
  if (!raw) return {};
  try {
    const parsed: unknown = JSON.parse(raw);
    return parsed && typeof parsed === "object" ? (parsed as StoredHidden) : {};
  } catch {
    return {};
  }
}

function writeHidden(spaces: StoredHidden) {
  const kept = Object.fromEntries(Object.entries(spaces).filter(([, hidden]) => Object.keys(hidden).length > 0));
  writePreference(browserDatabase(), HIDDEN_HISTORY_KEY, Object.keys(kept).length ? JSON.stringify(kept) : null);
}

const loadHidden = (space: string | null): HiddenHistory => (space ? (storedHidden()[space] ?? {}) : {});

function saveHidden(hidden: HiddenHistory, space: string | null) {
  if (!space) return;
  writeHidden({ ...storedHidden(), [space]: { ...hidden } });
}

export function clearHistory(since: number | null) {
  history().clear(since);
  try {
    const spaces = storedHidden();
    writeHidden(Object.fromEntries(Object.entries(spaces).map(([space, hidden]) => [space, forgettingHidden(hidden, since)])));
  } finally {
    invalidateHistory();
  }
}

function historyIsOpen() {
  const { open, section } = useLibrary.getState();
  return open && section === "history";
}

function invalidateHistory() {
  const query = historyLoader.invalidate();
  useLibrary.setState(emptyHistory);
  if (historyIsOpen()) void loadHistory(query);
}

const settledHidden = (hidden: HiddenHistory, synced: readonly HistoryVisitInput[]) => (syncData().status.isSyncing ? hidden : keepingHidden(hidden, synced));

type HistoryInputs = { space: string | null; synced: readonly HistoryVisitInput[]; hidden: HiddenHistory };

function historyInputs(): HistoryInputs {
  const profile = selectedProfile();
  const space = profile?.syncId ?? null;
  const synced = (profile?.history ?? []).map((item) => ({ url: item.url, title: item.title, visitedAt: item.lastVisit }));
  const stored = loadHidden(space);
  const hidden = settledHidden(stored, synced);
  if (JSON.stringify(hidden) !== JSON.stringify(stored)) saveHidden(hidden, space);
  return { space, synced, hidden };
}

const historyLoader = createHistoryLoader({
  open(words) {
    const { synced, hidden } = historyInputs();
    const spaces = useTabs.getState().spaces;
    const belongs = (profileSyncId: string | null) => belongsToSpace(spaces, profileSyncId);
    return createHistoryFeed({ read: history().readBefore, synced, hidden, belongs, words });
  },
  deletion() {
    const { space, synced } = historyInputs();
    const spaces = useTabs.getState().spaces;
    return (entry) => {
      const nextHidden = settledHidden(hidingEntry(entry, loadHidden(space)), synced);
      saveHidden(nextHidden, space);
      history().removeVisitsInSpace(entry.url, (profile) => belongsToSpace(spaces, profile));
    };
  },
  publish: (state) => useLibrary.setState(state),
  onFailure() {
    const count = usageCountingWindow();
    const privateTab = useTabs.getState().incognito;
    return () => {
      if (!privateTab && !useTabs.getState().incognito) count("history_load_failures");
    };
  },
});

function invalidateHistoryScope() {
  historyLoader.invalidate();
  useLibrary.setState((state) => ({ ...emptyHistory, historyScope: state.historyScope + 1 }));
}

useTabs.subscribe((state, previous) => {
  if (state.spaces !== previous.spaces) invalidateHistoryScope();
});

useSync.subscribe((state, previous) => {
  const profile = shownSpace(state);
  const before = shownSpace(previous);
  if (profile?.syncId !== before?.syncId) {
    invalidateHistoryScope();
    return;
  }
  if (state.historyRemovals !== previous.historyRemovals) {
    const spaces = useTabs.getState().spaces;
    const local = new Set<string>();
    for (const [id, urls] of state.historyRemovals) {
      if (belongsToSpace(spaces, id)) for (const url of urls) local.add(url);
    }
    const synced = profile && state.historyRemovals.get(profile.syncId);
    if (local.size || synced?.size) {
      void historyLoader.refresh(historyIsOpen(), (entry) => entry.source === "thisDevice" ? local.has(entry.url) : synced?.has(entry.url) === true);
      return;
    }
  }
  if (profile?.history === before?.history) return;
  const urls = new Set(profile?.history.map((entry) => entry.url));
  if (before?.history.some((entry) => !urls.has(entry.url))) invalidateHistory();
  else void historyLoader.refresh(historyIsOpen());
});

export const loadHistory = historyLoader.load;

export const loadMoreHistory = historyLoader.more;

export const retryHistory = historyLoader.retry;

export function deleteHistoryEntries(scope: number, entries: readonly HistoryEntry[]) {
  if (scope === useLibrary.getState().historyScope) return historyLoader.remove(entries);
}

export async function loadDownloads() {
  const files = await settled(() => downloads.files(), [] as DownloadedFile[]);
  useLibrary.setState({ files, filesLoaded: true });
}

export function deleteDownload(file: DownloadedFile) {
  useLibrary.setState((state) => ({ files: state.files.filter((shown) => shown.uri !== file.uri) }));
  void settled(() => downloads.delete(file.uri), false);
}

export function deleteAllDownloads() {
  useLibrary.setState({ files: [] });
  void settled(() => downloads.deleteAll(), 0);
}

export const previewDownload = (file: DownloadedFile) => void settled(() => downloads.preview(file.uri), false);

export const shareDownload = (file: DownloadedFile) => void settled(() => downloads.share(file.uri), false);
