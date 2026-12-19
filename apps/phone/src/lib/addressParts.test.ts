import assert from "node:assert/strict";
import test from "node:test";
import { addressParts } from "./addressParts.ts";

test("a backslash ends the web authority", () => {
  assert.deepEqual(addressParts("https://evil.example\\@trusted.example/path"), { lead: "https://", host: "evil.example", tail: "\\@trusted.example/path" });
});

test("the menu header splits a web address so the host can stand out and the rest can give way", () => {
  assert.deepEqual(addressParts("https://en.wikipedia.org/wiki/Sintra"), { lead: "https://", host: "en.wikipedia.org", tail: "/wiki/Sintra" });
  assert.deepEqual(addressParts("http://example.com:8080?q=1#x"), { lead: "http://", host: "example.com:8080", tail: "?q=1#x" });
  assert.deepEqual(addressParts("https://user:pass@example.com/path"), { lead: "https://user:pass@", host: "example.com", tail: "/path" });
  assert.deepEqual(addressParts("HTTPS://EXAMPLE.COM"), { lead: "HTTPS://", host: "EXAMPLE.COM", tail: "" });
});

test("anything that isn't a web address is shown whole, as the host", () => {
  assert.deepEqual(addressParts("Sintra - Wikipedia"), { lead: "", host: "Sintra - Wikipedia", tail: "" });
  assert.deepEqual(addressParts("https://"), { lead: "", host: "https://", tail: "" });
  assert.deepEqual(addressParts("https://user@"), { lead: "", host: "https://user@", tail: "" });
});
