import assert from "node:assert/strict";
import test from "node:test";
import { createPageEvents, type NativePageEvent } from "@ardia/phone-native/src/pageEvents.ts";
import type { NativeState } from "@ardia/phone-native/src/normalize.ts";
import type { PageEngineEvent } from "@ardia/phone-native/src/pageTypes.ts";
import { mergeNativeState } from "../../../../../packages/phone/src/statePatch.ts";

const full = { title: "News", progress: 0.3, isLoading: true, canGoBack: false, canGoForward: false, url: "https://news.example/", failure: { kind: "network", title: "Offline" } };

test("a page sends its whole state once, then only the fields that changed, and the merged state equals the page's", () => {
  let shown = mergeNativeState(undefined, full)!;
  shown = mergeNativeState(shown, { patch: true, progress: 0.35 })!;
  shown = mergeNativeState(shown, { patch: true, progress: 1, isLoading: false, cleared: ["failure"] })!;
  assert.deepEqual(shown, { title: "News", progress: 1, isLoading: false, canGoBack: false, canGoForward: false, url: "https://news.example/" });
  assert.equal("failure" in shown, false);
});

test("a whole state replaces what came before, so fields it lacks are gone", () => {
  const shown = mergeNativeState({ ...full, themeColor: "#fff" }, { title: "Next", progress: 0, isLoading: true, canGoBack: true, canGoForward: false });
  assert.equal(shown!.themeColor, undefined);
  assert.equal(shown!.url, undefined);
});

test("a change with nothing to apply it to is refused rather than read as a whole page", () => {
  assert.equal(mergeNativeState(undefined, { patch: true, progress: 0.5 }), null);
});

const oldPage = { title: "Old page", url: "https://a.example/", progress: 0.3, isLoading: true, canGoBack: false, canGoForward: false };
const newPage = { ...oldPage, title: "New page", url: "https://b.example/", progress: 0.5 };
const progressPatch = { patch: true, progress: 0.5 };

function deferred<T>() {
  let resolve: (value: T) => void = () => {};
  const promise = new Promise<T>((done) => { resolve = done; });
  return { promise, resolve };
}

function events() {
  let listener: ((event: NativePageEvent) => void) | null = null;
  const reads: ReturnType<typeof deferred<NativeState | null>>[] = [];
  const pageEvents = createPageEvents({
    subscribe(receive) {
      listener = receive;
      return { remove() { listener = null; } };
    },
    read() {
      const request = deferred<NativeState | null>();
      reads.push(request);
      return request.promise;
    },
  });
  const observed: PageEngineEvent[] = [];
  return {
    events: pageEvents,
    listen: () => pageEvents.addListener((event) => observed.push(event)),
    observed,
    reads,
    send: (state: Record<string, unknown>) => listener?.({ name: "page.state", pageId: "page", state }),
  };
}

test("a page patch after the last listener leaves refreshes the navigation baseline", async () => {
  const page = events();
  const first = page.listen();
  page.send(oldPage);
  first.remove();
  page.send(newPage);
  const second = page.listen();
  page.send(progressPatch);
  assert.equal(page.observed.length, 1);
  page.reads[0]!.resolve(newPage);
  await page.reads[0]!.promise;
  const next = page.observed[1];
  assert.equal(next?.name, "page.state");
  assert.equal(next.state.url, newPage.url);
  assert.equal(next.state.title, newPage.title);
  second.remove();
});

test("a fallback read cannot emit after close or after its subscription ends", async () => {
  const page = events();
  const first = page.listen();
  page.send(progressPatch);
  first.remove();
  const second = page.listen();
  page.send(progressPatch);
  const closed = deferred<void>();
  const closing = page.events.close("page", () => closed.promise);
  page.send(progressPatch);
  assert.equal(page.reads.length, 2);
  closed.resolve();
  await closing;
  page.reads[0]!.resolve(oldPage);
  page.reads[1]!.resolve(newPage);
  await Promise.all(page.reads.map((read) => read.promise));
  assert.deepEqual(page.observed, []);
  page.send(newPage);
  assert.equal(page.observed.length, 1);
  second.remove();
});

test("a full page event supersedes an in-flight fallback", async () => {
  const page = events();
  const listener = page.listen();
  page.send(progressPatch);
  page.send(newPage);
  page.reads[0]!.resolve(oldPage);
  await page.reads[0]!.promise;
  assert.equal(page.observed.length, 1);
  const observed = page.observed[0];
  assert.equal(observed?.name, "page.state");
  assert.equal(observed.state.url, newPage.url);
  listener.remove();
});
