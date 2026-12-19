import assert from "node:assert/strict";
import test from "node:test";
import { clampText, flatText, isCleanId, isCleanUrl, LONGEST_QUERY, LONGEST_TITLE, LONGEST_URL } from "./inputLimits.ts";

test("a long title is cut to the limit without splitting an emoji in half", () => {
  assert.equal(clampText("x".repeat(LONGEST_TITLE * 4), LONGEST_TITLE).length, LONGEST_TITLE);
  const emojiAtTheEdge = "x".repeat(LONGEST_TITLE - 1) + "🦦";
  const cut = clampText(emojiAtTheEdge, LONGEST_TITLE);
  assert.equal(cut, "x".repeat(LONGEST_TITLE - 1));
  assert.equal(clampText("Otters 🦦", LONGEST_TITLE), "Otters 🦦");
});

test("control characters in a query become spaces instead of reaching the search engine", () => {
  assert.equal(flatText("red\npandas\u0000now", 100), "red pandas now");
});

test("an address over the limit or with control characters is refused, an ordinary one passes", () => {
  assert.equal(isCleanUrl("https://example.com/a?b=c"), true);
  assert.equal(isCleanUrl(`https://example.com/${"a".repeat(LONGEST_URL)}`), false);
  assert.equal(isCleanUrl("https://example.com/\nSet-Cookie: x"), false);
  assert.equal(isCleanId("6f9619ff-8b86-d011-b42d-00c04fc964ff"), true);
  assert.equal(isCleanId(""), false);
  assert.equal(isCleanId("a".repeat(129)), false);
});

test("address bytes and query code units agree at the Unicode boundary", () => {
  const prefix = "https://example.com/";
  const full = prefix + "a".repeat(LONGEST_URL - prefix.length - 7) + "界🦦";
  assert.equal(isCleanUrl(full), true);
  assert.equal(isCleanUrl(full + "a"), false);
  assert.equal(isCleanUrl(prefix + "界".repeat(12_000)), false);
  assert.equal(flatText("界".repeat(LONGEST_QUERY - 1) + "🦦".repeat(4000), LONGEST_QUERY), "界".repeat(LONGEST_QUERY - 1));
});
