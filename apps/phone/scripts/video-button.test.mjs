import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import v8 from "node:v8";
import vm from "node:vm";
import { JSDOM } from "jsdom";

const source = readFileSync(new URL("../../../packages/phone/ios/ArdiaKit/Sources/ArdiaShared/Scripts/PageMedia/ardia-video-button.js", import.meta.url), "utf8").replace("__ARDIA_NATIVE_FLOAT__", "true");
v8.setFlagsFromString("--expose-gc");
const collect = vm.runInNewContext("gc");

function page() {
  const dom = new JSDOM("<html><body></body></html>", { runScripts: "outside-only" });
  const { window } = dom;
  const timers = new Map();
  let timerId = 0;
  let root;
  const attach = window.Element.prototype.attachShadow;
  window.Element.prototype.attachShadow = function (options) {
    root = attach.call(this, options);
    return root;
  };
  window.setTimeout = (run) => { timers.set(++timerId, run); return timerId; };
  window.clearTimeout = (id) => timers.delete(id);
  window.requestAnimationFrame = (run) => window.setTimeout(run);
  vm.runInContext(source, dom.getInternalVMContext());
  const video = () => {
    const one = window.document.createElement("video");
    Object.defineProperties(one, { videoWidth: { value: 640 }, readyState: { value: 4 }, paused: { value: false } });
    one.getBoundingClientRect = () => ({ left: 20, right: 660, top: 20, bottom: 380, width: 640, height: 360 });
    window.document.body.appendChild(one);
    one.dispatchEvent(new window.Event("playing", { bubbles: true }));
    return one;
  };
  return { window, video, close: () => dom.window.close(), root: () => root, host: () => window.document.querySelector("ardia-video-button"), expire: () => { for (const [id, run] of timers) { timers.delete(id); run(); } } };
}

test("the video button releases its removed target on disconnect and every hide path", async () => {
  for (const reason of ["disconnect", "timeout", "pagehide", "fullscreen"]) {
    const one = page();
    let video = one.video();
    assert.equal(one.host().style.opacity, "1");
    const ref = new WeakRef(video);
    if (reason === "timeout") one.expire();
    if (reason === "pagehide") one.window.dispatchEvent(new one.window.Event("pagehide"));
    if (reason === "fullscreen") one.window.dispatchEvent(new one.window.Event("webkitbeginfullscreen"));
    video.remove();
    video = null;
    await new Promise(setImmediate);
    assert.equal(one.host().style.opacity, "0", reason);
    assert.equal(one.host().inert, true, reason);
    let alive = true;
    for (let turn = 0; turn < 8 && alive; turn += 1) {
      await new Promise(setImmediate);
      collect({ type: "major", execution: "sync" });
      alive = !!ref.deref();
    }
    assert.equal(alive, false, reason);
    one.close();
  }
});

test("opening the assistant captures the video before hiding and releases it after fullscreen", () => {
  const one = page();
  const video = one.video();
  let asked = 0;
  video.webkitEnterFullscreen = () => { asked += 1; };
  one.root().querySelector("button").click();
  assert.equal(asked, 1);
  assert.equal(video[one.window.Symbol.for("ardia.videoPlayer")], true);
  assert.equal(one.host().style.opacity, "0");
  assert.equal(one.host().inert, true);
  one.root().querySelector("button").click();
  assert.equal(asked, 1);
  one.close();
});

test("the video button stays outside the picture or hides when neither side fits", () => {
  const one = page();
  Object.defineProperties(one.window, { innerWidth: { value: 360 }, innerHeight: { value: 640 } });
  const video = one.video();
  for (const [top, bottom, expected] of [[20, 222, "translate(242px, 230px)"], [400, 602, "translate(242px, 352px)"], [20, 620, null]]) {
    video.getBoundingClientRect = () => ({ left: 0, right: 340, top, bottom, width: 340, height: bottom - top });
    video.dispatchEvent(new one.window.Event("playing", { bubbles: true }));
    assert.equal(one.host().style.opacity, expected ? "1" : "0");
    if (expected) assert.equal(one.host().style.transform, expected);
    assert.equal(one.host().inert, !expected);
  }
  video.getBoundingClientRect = () => ({ left: 0, right: 340, top: 20, bottom: 222, width: 340, height: 202 });
  video.dispatchEvent(new one.window.Event("playing", { bubbles: true }));
  assert.equal(one.host().inert, false);
  one.close();
});

test("fullscreen exit clears assistant flags even when its video was detached", () => {
  for (const popOut of [false, true]) for (const webkit of [false, true]) {
    const one = page();
    const video = one.video();
    video.webkitEnterFullscreen = () => {
      if (webkit) {
        video.webkitDisplayingFullscreen = true;
        one.window.dispatchEvent(new one.window.Event("webkitbeginfullscreen"));
      } else {
        one.window.document.fullscreenElement = video;
        one.window.document.dispatchEvent(new one.window.Event("fullscreenchange"));
      }
    };
    one.root().querySelectorAll("button")[popOut ? 1 : 0].click();
    const flag = one.window.Symbol.for(popOut ? "ardia.videoPopOut" : "ardia.videoPlayer");
    assert.equal(video[flag], true);
    video.remove();
    one.window.document.fullscreenElement = null;
    video.webkitDisplayingFullscreen = false;
    one.window.document.dispatchEvent(new one.window.Event(webkit ? "webkitendfullscreen" : "fullscreenchange", { bubbles: true }));
    assert.equal(video[one.window.Symbol.for("ardia.videoPlayer")], false);
    assert.equal(video[one.window.Symbol.for("ardia.videoPopOut")], false);
    one.window.document.body.appendChild(video);
    assert.equal(video[flag], false);
    one.close();
  }
});
