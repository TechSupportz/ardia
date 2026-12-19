import assert from "node:assert/strict";
import test from "node:test";
import { bookmarkMatches, bookmarkSections, type BookmarkLike } from "./bookmarkSearch.ts";
import { forgettingHidden, hidingEntry, historyDays, historyDayTitle, historyHost, keepingHidden } from "./historyTimeline.ts";
import { fileSizeText } from "./libraryText.ts";

const now = new Date(2026, 10, 16, 15, 0).getTime();
const at = (daysAgo: number, hour = 10) => new Date(2026, 10, 16 - daysAgo, hour, 0).getTime();

test("a hidden address's list forgets what left the Mac's history or was cleared", () => {
  const hidden = hidingEntry({ url: "https://a.example/", title: "A", visitedAt: at(0, 9), source: "otherDevice" }, {});
  assert.deepEqual(keepingHidden(hidden, []), {});
  assert.deepEqual(forgettingHidden(hidden, at(0, 8)), {});
  assert.deepEqual(forgettingHidden(hidden, at(0, 10)), hidden);
  assert.deepEqual(forgettingHidden(hidden, null), {});
});

test("history groups by day and titles days as main does", () => {
  const entries = [at(0), at(3), at(9)].map((visitedAt, index) => ({ url: `https://${index}.example/`, title: "", visitedAt, source: "thisDevice" as const }));
  const days = historyDays(entries);
  assert.equal(days.length, 3);
  assert.deepEqual(days.map((day) => historyDayTitle(day.day, now, "en-US")), ["Today", "Friday", "Saturday, November 7"]);
  assert.equal(historyDayTitle(at(1), now, "en-US"), "Yesterday");
  assert.equal(historyHost("https://www.Example.com/path"), "example.com");
});

test("bookmarks split into the bar and the rest, and search finds links at any depth", () => {
  const item = (key: string, title: string, url: string | null, root: string | null, children: BookmarkLike[] | null = null): BookmarkLike => ({ key, title, url, root, children });
  const tree = [item("1", "News", "https://news.example/", "bar"), item("2", "Folder", null, "other", [item("3", "Deep Docs", "https://docs.example/", null)])];
  assert.deepEqual(bookmarkSections(tree).map((section) => [section.title, section.items.length]), [["Bookmarks Bar", 1], ["Other Bookmarks", 1]]);
  assert.deepEqual(bookmarkMatches(tree, "deep docs").map((found) => found.key), ["3"]);
});

test("file sizes read as Apple's file byte counts", () => {
  assert.equal(fileSizeText(0), "Zero KB");
  assert.equal(fileSizeText(512), "512 bytes");
  assert.equal(fileSizeText(12_400), "12 KB");
  assert.equal(fileSizeText(1_234_567), "1.2 MB");
  assert.equal(fileSizeText(3_456_000_000), "3.46 GB");
});
