import assert from "node:assert/strict";
import { test } from "node:test";
import { NOTIFICATION_ASK_AFTER_MS, notificationAsk } from "./notificationAsk.ts";

function clock() {
  let now = 0;
  const timers: { at: number; run: () => void; live: boolean }[] = [];
  return {
    schedule(run: () => void, ms: number) {
      const timer = { at: now + ms, run, live: true };
      timers.push(timer);
      return () => {
        timer.live = false;
      };
    },
    advance(ms: number) {
      now += ms;
      for (const timer of timers.filter((t) => t.live && t.at <= now)) {
        timer.live = false;
        timer.run();
      }
    },
  };
}

test("a download that starts asks for nothing; one still running after a while asks once, in front", () => {
  const time = clock();
  const running = new Set(["a", "b"]);
  let asks = 0;
  const ask = notificationAsk((id) => running.has(id), () => true, () => (asks += 1), time.schedule);
  ask.started("a");
  ask.started("b");
  assert.equal(asks, 0);
  time.advance(NOTIFICATION_ASK_AFTER_MS - 1);
  assert.equal(asks, 0);
  time.advance(1);
  assert.equal(asks, 1);
  ask.started("c");
  time.advance(NOTIFICATION_ASK_AFTER_MS);
  assert.equal(asks, 1);
});

test("a quick download never asks", () => {
  const time = clock();
  const running = new Set(["a"]);
  let asks = 0;
  const ask = notificationAsk((id) => running.has(id), () => true, () => (asks += 1), time.schedule);
  ask.started("a");
  running.delete("a");
  time.advance(NOTIFICATION_ASK_AFTER_MS);
  assert.equal(asks, 0);
});

test("it waits for a later download when Ardia was in the background at the moment", () => {
  const time = clock();
  let front = false;
  let asks = 0;
  const ask = notificationAsk(() => true, () => front, () => (asks += 1), time.schedule);
  ask.started("a");
  time.advance(NOTIFICATION_ASK_AFTER_MS);
  assert.equal(asks, 0);
  front = true;
  ask.started("b");
  time.advance(NOTIFICATION_ASK_AFTER_MS);
  assert.equal(asks, 1);
});

test("ending a download cancels its pending timer right away", () => {
  const time = clock();
  let asks = 0;
  const ask = notificationAsk(() => true, () => true, () => (asks += 1), time.schedule);
  ask.started("a");
  ask.ended("a");
  time.advance(NOTIFICATION_ASK_AFTER_MS);
  assert.equal(asks, 0);
});
