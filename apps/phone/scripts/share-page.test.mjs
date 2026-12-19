import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";

test("Safari Share preprocessing refuses an oversized URL and caps the title", () => {
  const source = readFileSync(new URL("../ios/Share/SharePage.js", import.meta.url), "utf8");
  const limit = 8192;
  const url = "https://example.com/".padEnd(limit, "a");
  const document = { title: "x".repeat(1024 * 1024), URL: url + "B" };
  const processor = runInNewContext(source + "\nExtensionPreprocessingJS", { document });
  let result;
  processor.run({ completionFunction: (value) => { result = value; } });
  assert.equal(result?.title.length, 2048);
  assert.equal(result?.url, "");
  assert.equal(result?.oversized, true);
  document.URL = url;
  processor.run({ completionFunction: (value) => { result = value; } });
  assert.equal(result?.url, url);
  assert.equal(result?.oversized, false);
});
