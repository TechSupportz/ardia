import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join, relative } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const SRC = fileURLToPath(new URL("../..", import.meta.url));

const OWNED_ELSEWHERE = ["components/search/", "components/tabs/", "components/browsing/HostPill", "components/browsing/TabPager", "components/browsing/BrowsingScreen", "components/browsing/FindBar", "components/browsing/ReaderView", "components/browsing/MaterialPageMenu"];

function sources(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) return sources(path);
    return /\.tsx?$/.test(entry.name) && !entry.name.includes(".test.") ? [path] : [];
  });
}

function offending(pattern: RegExp, keeps: RegExp): string[] {
  return sources(SRC)
    .map((path) => relative(SRC, path))
    .filter((path) => !OWNED_ELSEWHERE.some((owner) => path.startsWith(owner)))
    .flatMap((path) =>
      readFileSync(join(SRC, path), "utf8")
        .split("\n")
        .flatMap((line, index) => (pattern.test(line) && !keeps.test(line) ? [`${path}:${index + 1}`] : [])),
    );
}

test("a Reduce Motion branch that animates keeps its fade: Reanimated skips any timing that follows the system setting", () => {
  assert.deepEqual(offending(/reduce[A-Za-z.]*\s*\?\s*with(Timing|Spring)\(/i, /reducedFade\(|ReduceMotion\.Never/), []);
});

test("fade entrances and exits still fade with Reduce Motion on instead of popping in", () => {
  assert.deepEqual(offending(/\bFade(In|Out)\.duration\(/, /\.reduceMotion\(ReduceMotion\.Never\)/), []);
});
