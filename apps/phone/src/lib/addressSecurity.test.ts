import assert from "node:assert/strict";
import { test } from "node:test";
import { pageIsInsecure, urlOrigin } from "./addressSecurity.ts";

test("urlOrigin normalizes scheme, host case, IPv6 brackets and default ports", () => {
  assert.equal(urlOrigin("https://Self-Signed.Example/a/b?q=1#h"), "https://self-signed.example:443");
  assert.equal(urlOrigin("https://self-signed.example:443/other"), "https://self-signed.example:443");
  assert.equal(urlOrigin("https://self-signed.example:8443/a"), "https://self-signed.example:8443");
  assert.equal(urlOrigin("http://Example.com/"), "http://example.com:80");
  assert.equal(urlOrigin("https://[::1]:8443/page"), "https://::1:8443");
  assert.equal(urlOrigin("about:blank"), null);
  assert.equal(urlOrigin("not a url"), null);
});

test("http pages are always Not Secure regardless of native security state", () => {
  assert.equal(pageIsInsecure("http://example.com/"), true);
  assert.equal(pageIsInsecure("http://example.com/", null), true);
  assert.equal(pageIsInsecure("http://example.com/", { security: "none", url: null }), true);
});

test("https pages with a bypassed certificate read Not Secure and clear on navigation to another origin", () => {
  const bypassed = { security: "insecure" as const, url: "https://self-signed.example:8443/login" };
  assert.equal(pageIsInsecure("https://self-signed.example:8443/login", bypassed), true);
  assert.equal(pageIsInsecure("https://SELF-SIGNED.EXAMPLE:8443/account", bypassed), true);
  assert.equal(pageIsInsecure("https://self-signed.example/login", bypassed), false);
  assert.equal(pageIsInsecure("https://good.example/", bypassed), false);
  assert.equal(pageIsInsecure("about:blank", bypassed), false);

  const defaultPortBypassed = { security: "insecure" as const, url: "https://self-signed.example/" };
  assert.equal(pageIsInsecure("https://self-signed.example:443/page", defaultPortBypassed), true);

  assert.equal(pageIsInsecure("https://good.example/", { security: "secure", url: "https://good.example/" }), false);
  assert.equal(pageIsInsecure("https://good.example/", { security: "mixed", url: "https://good.example/" }), false);
  assert.equal(pageIsInsecure("https://good.example/", { security: "none", url: "https://good.example/" }), false);
});
