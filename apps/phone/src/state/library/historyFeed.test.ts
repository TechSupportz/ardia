import assert from "node:assert/strict";
import test from "node:test";
import { nodeDatabase } from "../../../test/nodeDatabase.ts";
import { insertVisit, type Visit } from "../store/browserDatabase.ts";
import { migrate } from "../store/schema.ts";
import { createHistoryLog } from "../history/historyLog.ts";
import { createHistoryFeed, FEED_PAGE_VISITS, type HistoryFeedSource, type ReadVisits, type VisitCursor } from "./historyFeed.ts";
import { createHistoryLoader } from "./historyLoader.ts";
import { belongsToSpace, type TabSpaces } from "../tabs/spaces.ts";
import { hidingEntry, SAME_VISIT_TOLERANCE_MS, type HiddenHistory, type HistoryEntry, type HistoryVisitInput } from "./historyTimeline.ts";

const at = (daysAgo: number, hour = 10) => new Date(2026, 10, 16 - daysAgo, hour, 0).getTime();

function oracle(local: readonly HistoryVisitInput[], synced: readonly HistoryVisitInput[], hidden: HiddenHistory): HistoryEntry[] {
  const shows = (visit: HistoryVisitInput) => hidden[visit.url] === undefined || visit.visitedAt > hidden[visit.url]! + SAME_VISIT_TOLERANCE_MS;
  const byUrl = new Map<string, HistoryEntry>();
  for (const visit of local) {
    if (!shows(visit)) continue;
    const existing = byUrl.get(visit.url);
    if (existing) {
      if (!existing.title && visit.title) existing.title = visit.title;
      continue;
    }
    byUrl.set(visit.url, { url: visit.url, title: visit.title, visitedAt: visit.visitedAt, source: "thisDevice" });
  }
  for (const visit of synced) {
    if (!shows(visit)) continue;
    const existing = byUrl.get(visit.url);
    if (!existing) byUrl.set(visit.url, { url: visit.url, title: visit.title, visitedAt: visit.visitedAt, source: "otherDevice" });
    else if (visit.visitedAt <= existing.visitedAt + SAME_VISIT_TOLERANCE_MS) existing.title ||= visit.title;
    else byUrl.set(visit.url, { url: visit.url, title: visit.title || existing.title, visitedAt: visit.visitedAt, source: "otherDevice" });
  }
  return [...byUrl.values()].sort((a, b) => (a.visitedAt === b.visitedAt ? (a.url < b.url ? -1 : a.url > b.url ? 1 : 0) : b.visitedAt - a.visitedAt));
}

function world(visits: readonly Omit<Visit, "id" | "transition">[]) {
  const db = nodeDatabase();
  migrate(db);
  visits.forEach((visit, index) => insertVisit(db, { ...visit, id: index + 1, transition: "link" }));
  const log = createHistoryLog(db);
  let reads = 0;
  const feed = (synced: readonly HistoryVisitInput[] = [], hidden: HiddenHistory = {}, options: { page?: number; read?: ReadVisits; belongs?: HistoryFeedSource["belongs"]; words?: readonly string[] } = {}) =>
    createHistoryFeed(
      {
        read: (before, limit) => {
          reads += 1;
          return (options.read ?? log.readBefore)(before, limit);
        },
        synced,
        hidden,
        belongs: options.belongs ?? (() => true),
        words: options.words,
      },
      options.page,
    );
  const newestFirst = () => [...visits].sort((a, b) => b.visitedAt - a.visitedAt || visits.indexOf(b) - visits.indexOf(a));
  return { feed, newestFirst, reads: () => reads, log };
}

const visit = (url: string, title: string, visitedAt: number, profileSyncId: string | null = null) => ({ url, title, visitedAt, profileSyncId });

test("history merges this phone's and the Mac's visits by address, the newest wins, and the same visit within 2 s stays this phone's", async () => {
  const { feed } = world([visit("https://a.example/", "A", at(0, 8)), visit("https://a.example/", "", at(0, 9)), visit("https://b.example/", "B", at(0, 11))]);
  const entries = await feed(
    [
      { url: "https://b.example/", title: "B Mac", visitedAt: at(0, 11) + 1500 },
      { url: "https://c.example/", title: "C", visitedAt: at(1) },
      { url: "https://a.example/", title: "A Mac", visitedAt: at(0, 12) },
    ],
    {},
    { page: 1 },
  ).fill(Infinity);
  assert.deepEqual(
    entries.map((entry) => [entry.url, entry.title, entry.source]),
    [
      ["https://a.example/", "A Mac", "otherDevice"],
      ["https://b.example/", "B", "thisDevice"],
      ["https://c.example/", "C", "otherDevice"],
    ],
  );
});

test("a hidden address stays hidden until a newer visit", async () => {
  const seen = { url: "https://a.example/", title: "A", visitedAt: at(0, 9) };
  const hidden = hidingEntry({ ...seen, source: "otherDevice" }, {});
  const { feed } = world([visit(seen.url, "A", at(0, 9)), visit(seen.url, "A", at(1))]);
  assert.deepEqual(await feed([seen], hidden).fill(Infinity), []);
  assert.equal((await feed([{ ...seen, visitedAt: at(0, 10) }], hidden).fill(Infinity)).length, 1);
});

function seeded(seed: number) {
  let state = seed >>> 0;
  return (n: number) => {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return state % n;
  };
}

test("read page by page, the history is a growing prefix of the whole merged history and ends equal to it, at any page size", async () => {
  for (let seed = 1; seed <= 40; seed++) {
    const random = seeded(seed);
    const base = at(5);
    const urls = Array.from({ length: 12 }, (_, index) => `https://site${index}.example/`);
    const spaces = [null, "work", "home"];
    const local = Array.from({ length: 60 }, () => visit(urls[random(urls.length)]!, random(3) ? `T${random(5)}` : "", base + random(40) * 1000, spaces[random(3)]!));
    const synced = urls.filter(() => random(2)).map((url) => ({ url, title: random(3) ? `M${random(5)}` : "", visitedAt: base + random(44) * 1000 }));
    const hidden: Record<string, number> = random(2) ? { [urls[random(urls.length)]!]: base + random(40) * 1000 } : {};
    const belongs = (profileSyncId: string | null) => profileSyncId !== "home";
    const { feed, newestFirst } = world(local);
    const expected = oracle(newestFirst().filter((v) => belongs(v.profileSyncId)), synced, hidden);
    const shape = (entries: readonly HistoryEntry[]) => entries.map((entry) => `${entry.url} ${entry.visitedAt} ${entry.source}`);
    for (const page of [1, 3, 7, 500]) {
      const paged = feed(synced, hidden, { page, belongs });
      for (let want = 1; !paged.exhausted(); want += 2) {
        const partial = await paged.fill(want);
        assert.deepEqual(shape(partial), shape(expected).slice(0, partial.length), `seed ${seed} page ${page} want ${want}`);
      }
      assert.deepEqual(await paged.fill(Infinity), expected, `seed ${seed} page ${page}`);
    }
  }
});

test("opening history reads only the newest page, not every visit", async () => {
  const many = Array.from({ length: 5000 }, (_, index) => visit(`https://p${index}.example/`, `Page ${index}`, at(0) - index * 1000));
  const { feed, reads } = world(many);
  const shown = await feed([], {}, { page: 200 }).fill(120);
  assert.ok(shown.length >= 120);
  assert.equal(shown[0]!.url, "https://p0.example/");
  assert.equal(reads(), 1);
});

test("equal timestamps span pages without repeatedly inspecting deferred URLs", async () => {
  const visits = Array.from({ length: 5000 }, (_, index) => visit(`https://tied${index}.example/`, "", at(0)));
  let inspected = 0;
  const synced = visits.map(({ url, visitedAt }) => ({
    url,
    title: "Mac title",
    get visitedAt() {
      inspected += 1;
      return visitedAt;
    },
  }));
  const { feed, reads } = world(visits);
  const shown = await feed(synced).fill(120);
  assert.ok(inspected <= visits.length * 7, `inspected ${inspected} timestamps for ${visits.length} tied URLs`);
  assert.equal(reads(), visits.length / FEED_PAGE_VISITS + 1);
  assert.deepEqual(shown, oracle(visits, synced, {}));
});

function library(open: Parameters<typeof createHistoryLoader>[0]["open"], deleteEntry: (entry: HistoryEntry) => void = () => {}) {
  let state = { history: [] as readonly HistoryEntry[], historyLoaded: false, historyQuery: "", historyComplete: false, historyFailed: false, historyPending: false };
  let failures = 0;
  const loader = createHistoryLoader({
    open,
    deletion: () => deleteEntry,
    publish: (update) => { state = { ...state, ...update }; },
    onFailure: () => () => { failures += 1; },
  });
  return { ...loader, state: () => state, failures: () => failures };
}

test("search matches the canonical merged title and preserves the winner's date and source", async () => {
  const news = "https://example.com/";
  const cafe = "https://example.net/";
  const accent = "https://example.org/";
  const { feed } = world([
    visit(news, "Morning News", at(2)),
    visit(cafe, "", at(1)),
    visit(cafe, "CAFE", at(3)),
    visit(accent, "CAFÉ", at(4)),
    visit("https://50%.example/", "Half_off", at(5)),
  ]);
  const synced = [{ url: news, title: "Other", visitedAt: at(0) }];
  const loader = library((words) => feed(synced, {}, { page: 1, words }));
  await loader.load("Morning NEWS");
  assert.deepEqual(loader.state().history, []);
  await loader.load("OTHER");
  assert.deepEqual(loader.state().history, [{ ...synced[0], source: "otherDevice" }]);
  await loader.load("cafe");
  assert.deepEqual(loader.state().history, [{ url: cafe, title: "CAFE", visitedAt: at(1), source: "thisDevice" }]);
  await loader.load("café");
  assert.deepEqual(loader.state().history, [{ url: accent, title: "CAFÉ", visitedAt: at(4), source: "thisDevice" }]);
  await loader.load("50% h_lf");
  assert.deepEqual(loader.state().history, []);
  await loader.load("50% half_off");
  assert.equal(loader.state().history.length, 1);
});

test("search fills older titles across 20,000 visits with bounded copying and matches the canonical Unicode title", async () => {
  const unique = 10_000;
  const newest = at(0);
  const address = (index: number) => `https://site${index}.example/`;
  const visits = Array.from({ length: unique * 2 }, (_, index) => {
    const title = index < unique ? "" : index < unique + 2 ? "CAFÉ" : "Other";
    return visit(address(index % unique), title, newest - index * 3000);
  });
  const mac = { url: address(1), title: "Mac title", visitedAt: newest + 3000 };
  const { feed, reads } = world(visits);
  const loader = library((words) => feed([mac], {}, { words }));
  let copied = 0;
  const slice = Array.prototype.slice;
  Array.prototype.slice = function (this: unknown[], start?: number, end?: number) {
    const result = slice.call(this, start, end);
    copied += result.length;
    return result;
  };
  try {
    await loader.load("café");
  } finally {
    Array.prototype.slice = slice;
  }
  assert.equal(reads(), visits.length / FEED_PAGE_VISITS + 1);
  assert.ok(copied <= visits.length, `copied ${copied} array elements for ${visits.length} visits`);
  assert.deepEqual(loader.state().history, [{ url: address(0), title: "CAFÉ", visitedAt: newest, source: "thisDevice" }]);
  await loader.load("CAFÉ");
  assert.deepEqual(loader.state().history, [{ url: address(0), title: "CAFÉ", visitedAt: newest, source: "thisDevice" }]);
});

test("deleting while a replacement search reads cannot restore the entry or lose the pending query", async () => {
  const synced = [{ url: "https://news.example/", title: "News", visitedAt: at(0) }];
  const { feed, log } = world([visit(synced[0]!.url, "News", at(2))]);
  let releaseStale = () => {};
  let signalRestarted = () => {};
  const stale = new Promise<void>((resolve) => { releaseStale = resolve; });
  const restarted = new Promise<void>((resolve) => { signalRestarted = resolve; });
  let hidden: HiddenHistory = {};
  let opens = 0;
  const loader = library((words) => {
    const loading = ++opens;
    return feed(synced, hidden, { words, read: async (before, limit) => {
      const rows = await log.readBefore(before, limit);
      if (loading === 2) await stale;
      if (loading === 3) signalRestarted();
      return rows;
    } });
  }, (entry) => {
    hidden = hidingEntry(entry, hidden);
    log.removeVisitsInSpace(entry.url, () => true);
  });
  await loader.load();
  const searching = loader.load("news");
  const deleting = loader.remove([loader.state().history[0]!]);
  assert.deepEqual(loader.state().history, []);
  await restarted;
  releaseStale();
  await Promise.all([searching, deleting]);
  assert.equal(loader.state().historyQuery, "news");
  assert.deepEqual(loader.state().history, []);
});

test("deleting a synced entry removes unread local visits within the selected space", async () => {
  const url = "https://news.example/";
  const synced = [{ url, title: "News", visitedAt: at(0) }];
  const { feed, log, reads } = world([
    visit(url, "This Space", at(4), "work"),
    visit(url, "Unassigned", at(4)),
    visit(url, "Other Space", at(4), "home"),
    ...Array.from({ length: 122 }, (_, index) => visit(`https://page${index}.example/`, "Filler", at(1) - index * 3000, "work")),
  ]);
  const spaces: TabSpaces = { current: "work", defaultId: "work", known: ["work", "home"] };
  const belongs = (profile: string | null) => belongsToSpace(spaces, profile);
  let hidden: HiddenHistory = {};
  const loader = library(() => feed(synced, hidden, { page: 122, belongs }), (entry) => {
    hidden = hidingEntry(entry, hidden);
    log.removeVisitsInSpace(entry.url, belongs);
  });
  await loader.load();
  assert.equal(reads(), 1);
  const entry = loader.state().history[0]!;
  assert.equal(entry.source, "otherDevice");
  await loader.remove([entry]);
  assert.deepEqual(log.search(url).map((row) => row.profileSyncId), ["home"]);
  await loader.more();
  assert.equal(loader.state().history.some((row) => row.url === url), false);
});

test("a failed search keeps the displayed query and rows together and can be retried", async () => {
  const { feed, log } = world([visit("https://cats.example/", "Cats", at(1)), visit("https://dogs.example/", "Dogs", at(0))]);
  let fail = false;
  const loader = library((words) => feed([], {}, { words, read: (before, limit) => fail ? Promise.reject(new Error("read failed")) : log.readBefore(before, limit) }));
  await loader.load("cats");
  const cats = loader.state();
  fail = true;
  const searching = loader.load("dogs");
  assert.deepEqual(loader.state(), { ...cats, historyPending: true });
  await searching;
  assert.deepEqual(loader.state(), { ...cats, historyFailed: true });
  assert.equal(loader.failures(), 1);
  fail = false;
  await loader.retry();
  assert.equal(loader.state().historyQuery, "dogs");
  assert.deepEqual(loader.state().history.map((row) => row.title), ["Dogs"]);
  assert.equal(loader.state().historyFailed, false);
});

test("a replacement search shows pending over an empty result and clears it on completion", async () => {
  const { feed, log } = world([visit("https://dogs.example/", "Dogs", at(0))]);
  let release = () => {};
  const wait = new Promise<void>((resolve) => { release = resolve; });
  const loader = library((words) => feed([], {}, { words, read: async (before, limit) => {
    if (words.includes("dogs")) await wait;
    return log.readBefore(before, limit);
  } }));
  await loader.load("cats");
  assert.deepEqual(loader.state().history, []);
  const searching = loader.load("dogs");
  assert.equal(loader.state().historyPending, true);
  assert.equal(loader.state().historyQuery, "cats");
  release();
  await searching;
  assert.equal(loader.state().historyPending, false);
  assert.equal(loader.state().historyQuery, "dogs");
  assert.deepEqual(loader.state().history.map((row) => row.title), ["Dogs"]);
});

test("a failed next page keeps the published rows and Retry resumes the same page target", async () => {
  const visits = Array.from({ length: 750 }, (_, index) => visit(`https://site${index}.example/`, "Page", at(0) - index * 3000));
  const { feed, log } = world(visits);
  const cursors: (VisitCursor | null)[] = [];
  const loader = library(() => feed([], {}, { page: 150, read: (before, limit) => {
    cursors.push(before);
    if (cursors.length === 3) return Promise.reject(new Error("read failed"));
    return log.readBefore(before, limit);
  } }));
  await loader.load();
  const first = loader.state();
  assert.equal(first.history.length, 149);
  await loader.more();
  assert.equal(loader.state().history.length, 149);
  assert.deepEqual(loader.state(), { ...first, historyFailed: true });
  assert.equal(loader.failures(), 1);
  await loader.more();
  assert.equal(cursors.length, 3);
  await loader.retry();
  assert.deepEqual(cursors[3], cursors[2]);
  assert.equal(loader.state().historyFailed, false);
  assert.deepEqual(loader.state().history.map(({ url }) => url), visits.slice(0, 599).map(({ url }) => url));
});

test("reloading with changed space membership reassigns visits even when the selected Space is unchanged", async () => {
  const { feed } = world([visit("https://b.example/", "Other Space", at(0), "B"), visit("https://local.example/", "Unassigned", at(1))]);
  let spaces: TabSpaces = { current: "A", defaultId: "A", known: ["A"] };
  const loader = library(() => {
    const scoped = spaces;
    return feed([], {}, { belongs: (profile) => belongsToSpace(scoped, profile) });
  });
  await loader.load();
  assert.equal(loader.state().history.length, 2);
  spaces = { ...spaces, known: ["A", "B"] };
  await loader.load();
  assert.deepEqual(loader.state().history.map((row) => row.title), ["Unassigned"]);
  spaces = { ...spaces, defaultId: "B" };
  await loader.load();
  assert.deepEqual(loader.state().history, []);
});

test("row and group deletion clear page errors and rebuild the cursor while an old retry is outstanding", async () => {
  const visits = Array.from({ length: 430 }, (_, index) => visit(`https://site${index}.example/`, "Page", at(0) - index * 3000));
  for (const count of [1, 2]) {
    const { feed, log } = world(visits);
    const cursors: (VisitCursor | null)[] = [];
    let release = () => {};
    const stale = new Promise<void>((resolve) => { release = resolve; });
    const loader = library(() => feed([], {}, { page: 150, read: async (before, limit) => {
      cursors.push(before);
      if (cursors.length === 2) throw new Error("Page read failed");
      const rows = await log.readBefore(before, limit);
      if (cursors.length === 3) await stale;
      return rows;
    } }), (entry) => log.removeVisitsInSpace(entry.url, () => true));
    await loader.load();
    await loader.more();
    assert.equal(loader.state().historyFailed, true);
    const retrying = loader.retry();
    assert.deepEqual(cursors[2], cursors[1]);

    const selected = loader.state().history.slice(-count);
    const remaining = visits.filter((row) => selected.every((entry) => entry.url !== row.url));
    const deleting = loader.remove(selected);
    assert.equal(loader.state().historyFailed, false);
    assert.ok(selected.every((entry) => !loader.state().history.some((row) => row.url === entry.url)));
    assert.equal(cursors[3], null);
    await deleting;
    const rebuilt = loader.state();
    assert.deepEqual(rebuilt.history.map(({ url }) => url), remaining.slice(0, 149).map(({ url }) => url));

    release();
    await retrying;
    assert.equal(loader.state(), rebuilt);
    await loader.retry();
    assert.equal(cursors.length, 4);
    await loader.more();
    assert.equal(loader.state().historyComplete, true);
    assert.deepEqual(loader.state().history.map(({ url }) => url), remaining.map(({ url }) => url));
  }
});
