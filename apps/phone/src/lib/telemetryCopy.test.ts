import assert from "node:assert/strict";
import { test } from "node:test";
import { PHONE_SHARING_COPY, PHONE_WHATS_SENT } from "./telemetryCopy.ts";
import { CONTEXT_FIELDS, EVENT_FIELDS, RESOURCE_FIELDS, resourceFor } from "./telemetrySchema.ts";

test("What’s Sent describes every event and every field the phone can send, and nothing it doesn’t", () => {
  const described = new Set(PHONE_WHATS_SENT.flatMap((section) => section.items.flatMap((item) => item.fields)));
  const sendable = new Set([
    "uuid",
    "distinct_id",
    "timestamp",
    ...Object.keys(CONTEXT_FIELDS),
    ...RESOURCE_FIELDS,
    ...Object.keys(EVENT_FIELDS),
    ...Object.values(EVENT_FIELDS).flatMap((fields) => Object.keys(fields)),
  ]);
  assert.deepEqual([...sendable].filter((field) => !described.has(field)), []);
  assert.deepEqual([...described].filter((field) => !sendable.has(field)), []);
});

test("the envelope around each batch carries only the fields What’s Sent lists", () => {
  for (const platform of ["android", "ios"] as const) {
    assert.deepEqual(Object.keys(resourceFor({ platform, appVersion: "1.0.0", osVersion: "15", environment: "production" })).sort(), [...RESOURCE_FIELDS].sort());
  }
});

test("What’s Sent says the day’s counts are for the last day Ardia was used, which is what is sent after days away", () => {
  const usage = PHONE_WHATS_SENT.flatMap((section) => section.items).find((item) => item.fields.includes("usage_counts"))!;
  assert.match(usage.text, /last day you used Ardia/);
  assert.doesNotMatch(usage.text, /day before/);
});

test("What’s Sent says in its own words that the tab switcher counts pictures copied at the tap and cards opened while it settles", () => {
  const usage = PHONE_WHATS_SENT.flatMap((section) => section.items).find((item) => item.fields.includes("deck_opens_while_landing"))!;
  assert.ok(usage.fields.includes("deck_pictures_at_press"));
  assert.match(usage.text, /had to copy the page right then/);
  assert.match(usage.text, /opened a card while the tab switcher was still settling/);
});

test("What’s Sent says in its own words that menu and confirmation opens are counted, and never while browsing privately", () => {
  const usage = PHONE_WHATS_SENT.flatMap((section) => section.items).find((item) => item.fields.includes("drawn_menus_opened"))!;
  assert.match(usage.text, /opened a menu or a confirmation/);
  assert.match(usage.text, /never while browsing privately/);
});

test("What’s Sent says in its own words that Capture more and full-page PDFs are counted, and never while browsing privately", () => {
  const items = PHONE_WHATS_SENT.flatMap((section) => section.items);
  const pdf = items.find((item) => item.fields.includes("full_page_pdf_provided"))!;
  const shots = items.find((item) => item.fields.includes("scroll_capture_started"))!;
  assert.deepEqual(pdf.fields, ["full_page_pdf_provided"]);
  assert.deepEqual(shots.fields, ["scroll_capture_started", "scroll_capture_ended_complete", "scroll_capture_ended_cancelled", "scroll_capture_failed"]);
  assert.match(pdf.text, /on iPhone: how often a screenshot’s Full Page tab got the page as a PDF/);
  assert.match(shots.text, /on Android: how often a system screenshot’s Capture more scrolled a page/);
  for (const item of [pdf, shots]) assert.match(item.text, /never while browsing privately/);
});

test("What’s Sent says in its own words that adding a page to the Home screen is counted from the page menu or its Share sheet, and never while browsing privately", () => {
  const item = PHONE_WHATS_SENT.flatMap((section) => section.items).find((entry) => entry.fields.includes("pages_added_to_home_screen"))!;
  assert.deepEqual(item.fields, ["pages_added_to_home_screen"]);
  assert.match(item.text, /add a page to your Home screen from the page menu or its Share sheet/);
  assert.match(item.text, /never while browsing privately/);
});

test("What’s Sent is written in US spelling with typographic apostrophes, as the rest of the app’s copy is", () => {
  const copy = [...Object.values(PHONE_SHARING_COPY), ...PHONE_WHATS_SENT.flatMap((section) => [section.title, ...section.items.map((item) => item.text)])];
  assert.deepEqual(copy.filter((text) => /colour/i.test(text)), []);
  assert.deepEqual(copy.filter((text) => text.includes("'")), []);
});

test("What’s Sent describes assistant usage without media identity or adjustment values", () => {
  const item = PHONE_WHATS_SENT.flatMap((section) => section.items).find((entry) => entry.fields.includes("video_assistant_opened"))!;
  assert.deepEqual(item.fields, ["video_assistant_opened", "video_assistant_gestures", "video_assistant_controls"]);
  assert.match(item.text, /full-screen video gestures became available/);
  assert.match(item.text, /completed/);
  assert.match(item.text, /never which video or page, playback positions, brightness or volume levels/);
  assert.match(item.text, /never while browsing privately/);
});

test("What’s Sent describes successful Close All and Move to Space Undo counts and excludes private browsing", () => {
  const item = PHONE_WHATS_SENT.flatMap((section) => section.items).find((entry) => entry.fields.includes("close_all_undone"))!;
  assert.deepEqual(item.fields, ["close_all_undone", "move_to_space_undone"]);
  assert.match(item.text, /Undo restored tabs after Close All/);
  assert.match(item.text, /Undo moved a tab back to its previous space/);
  assert.match(item.text, /never which tabs or spaces/);
  assert.match(item.text, /never while browsing privately/);
});

test("What’s Sent discloses system back strip yields without touch coordinates, pages or directions", () => {
  const item = PHONE_WHATS_SENT.flatMap((section) => section.items).find((entry) => entry.fields.includes("page_swipes_system_back_yielded"))!;
  assert.deepEqual(item.fields, ["page_swipes_system_back_yielded"]);
  assert.match(item.text, /on Android/);
  assert.match(item.text, /system back gesture strip/);
  assert.match(item.text, /never while browsing privately/);
  assert.match(item.text, /never which page, where you touched or which direction you swiped/);
});

test("What’s Sent discloses touch-finished deck opens without tab, page or touch details", () => {
  const item = PHONE_WHATS_SENT.flatMap((section) => section.items).find((entry) => entry.fields.includes("deck_opens_finished_by_touch"))!;
  assert.deepEqual(item.fields, ["deck_opens_finished_by_touch"]);
  assert.match(item.text, /a touch finished the zoom early/);
  assert.match(item.text, /without the tab, page or touch location/);
  assert.match(item.text, /Private browsing is excluded/);
});

test("What’s Sent discloses chained page swipes distinctly from legacy overlapped refusals without page or direction", () => {
  const items = PHONE_WHATS_SENT.flatMap((section) => section.items);
  const chained = items.find((entry) => entry.fields.includes("page_swipes_chained"))!;
  const overlapped = items.find((entry) => entry.fields.includes("page_swipes_overlapped"))!;
  assert.deepEqual(chained.fields, ["page_swipes_chained"]);
  assert.equal(chained.os, "ios");
  assert.match(chained.text, /on iPhone/);
  assert.match(chained.text, /chained a swipe back or forward on a page while the last swipe was still settling or its preview was still visible/);
  assert.doesNotMatch(chained.text, /ignored/);
  assert.match(chained.text, /never while browsing privately/);
  assert.match(chained.text, /never which page or direction/);
  assert.deepEqual(overlapped.fields, ["page_swipes_overlapped"]);
  assert.match(overlapped.text, /ignored because the last swipe was still settling/);
});

test("What’s Sent discloses tab grid reorder and swipe-close counts without tab or order details", () => {
  const item = PHONE_WHATS_SENT.flatMap((section) => section.items).find((entry) => entry.fields.includes("grid_tabs_reordered"))!;
  assert.deepEqual(item.fields, ["grid_tabs_reordered", "grid_tabs_swiped_closed"]);
  assert.match(item.text, /reordered a tab in the tab grid/);
  assert.match(item.text, /swiped a tile away to close it/);
  assert.match(item.text, /never which tab, page or order/);
  assert.match(item.text, /never while browsing privately/);
});

test("What’s Sent discloses page retries, certificate bypasses and download prompt counts without site or file details", () => {
  const items = PHONE_WHATS_SENT.flatMap((section) => section.items);
  const retries = items.find((entry) => entry.fields.includes("pages_retried"))!;
  assert.deepEqual(retries.fields, ["pages_retried"]);
  assert.match(retries.text, /Try Again/);
  assert.match(retries.text, /never while browsing privately/);
  const prompts = items.find((entry) => entry.fields.includes("certificate_warnings_bypassed"))!;
  assert.deepEqual(prompts.fields, ["certificate_warnings_bypassed", "download_prompts_accepted", "download_prompts_dismissed"]);
  assert.equal(prompts.os, "ios");
  assert.match(prompts.text, /Visit Website/);
  assert.match(prompts.text, /download prompt/);
  assert.match(prompts.text, /never which site, file or name/);
  assert.match(prompts.text, /never while browsing privately/);
});

test("What’s Sent discloses iPhone pull-to-refresh start timeouts and element fullscreen entries only on iOS and excludes private browsing", () => {
  const items = PHONE_WHATS_SENT.flatMap((section) => section.items);
  const refresh = items.find((entry) => entry.fields.includes("pull_refresh_start_timeouts"))!;
  const fullscreen = items.find((entry) => entry.fields.includes("page_element_fullscreen_entered"))!;
  assert.deepEqual(refresh.fields, ["pull_refresh_start_timeouts"]);
  assert.equal(refresh.os, "ios");
  assert.match(refresh.text, /on iPhone: how often a pull to refresh ended after two seconds because no reload started/);
  assert.match(refresh.text, /never which page/);
  assert.match(refresh.text, /never while browsing privately/);
  assert.deepEqual(fullscreen.fields, ["page_element_fullscreen_entered"]);
  assert.equal(fullscreen.os, "ios");
  assert.match(fullscreen.text, /on iPhone: how often a page entered full screen for an element/);
  assert.match(fullscreen.text, /never which page or element/);
  assert.match(fullscreen.text, /never while browsing privately/);
});

test("What’s Sent discloses Bar Tint, Tint New Tab Menu and legacy pre-upgrade Tint New Tab Button counts without private browsing", () => {
  const item = PHONE_WHATS_SENT.flatMap((section) => section.items).find((entry) => entry.fields.includes("bar_tint_whole_bar"))!;
  assert.deepEqual(item.fields, ["bar_tint_whole_bar", "bar_tint_new_tab_button", "bar_tint_none", "tint_new_tab_menu_turned_on", "tint_new_tab_menu_turned_off", "tint_new_tab_button_turned_on", "tint_new_tab_button_turned_off"]);
  assert.match(item.text, /Bar Tint/);
  assert.match(item.text, /Tint New Tab Menu/);
  assert.match(item.text, /Tint New Tab Button/);
  assert.match(item.text, /never while browsing privately/);
});
