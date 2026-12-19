import { useCallback, useEffect, useState } from "react";
import { ARCHIVE_SEARCH_DELAY_MS } from "../../lib/archiveDay";
import type { HistoryEntry } from "./historyTimeline";
import { deleteHistoryEntries, loadHistory, retryHistory, useLibrary } from "./store";

function useSettledQuery(query: string) {
  const [settled, setSettled] = useState("");
  useEffect(() => {
    const trimmed = query.trim();
    if (!trimmed) {
      setSettled("");
      return;
    }
    const wait = setTimeout(() => setSettled(trimmed), ARCHIVE_SEARCH_DELAY_MS);
    return () => clearTimeout(wait);
  }, [query]);
  return settled;
}

export function useHistoryList(query: string) {
  const open = useLibrary((s) => s.open);
  const entries = useLibrary((s) => s.history);
  const loaded = useLibrary((s) => s.historyLoaded);
  const shownQuery = useLibrary((s) => s.historyQuery);
  const complete = useLibrary((s) => s.historyComplete);
  const failed = useLibrary((s) => s.historyFailed);
  const pending = useLibrary((s) => s.historyPending);
  const scope = useLibrary((s) => s.historyScope);
  const remove = useCallback((rows: readonly HistoryEntry[]) => { void deleteHistoryEntries(scope, rows); }, [scope]);
  const settled = useSettledQuery(query);
  useEffect(() => {
    if (open) void loadHistory(settled);
  }, [open, scope, settled]);
  return { entries, loaded, complete, failed, pending, query: shownQuery, retry: retryHistory, remove };
}
