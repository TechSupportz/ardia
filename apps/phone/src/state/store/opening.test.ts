import assert from "node:assert/strict";
import { copyFileSync, existsSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { nodeDatabase } from "../../../test/nodeDatabase.ts";
import { readOpenTabs, readPreferences, writePreference, writeTabs } from "./browserDatabase.ts";
import { isCorruption, openStore, type StoreFiles } from "./opening.ts";
import { migrate, SCHEMA_VERSION } from "./schema.ts";
import type { BrowserTab } from "../tabs/tabModels.ts";

const tab = (id: string): BrowserTab => ({
  id,
  url: `https://${id}.example/`,
  title: `Page ${id}`,
  created: 1,
  lastActive: 1,
  archivedAt: null,
  position: 0,
  profileSyncId: null,
  faviconUrl: null,
  themeColorHex: null,
  snapshotFileName: null,
  origin: "typed",
  receivedKey: null,
  receivedFromDevice: null,
  pinnedKey: null,
  isPrivate: false,
});

function folder(t: { after(run: () => void): void }) {
  const dir = mkdtempSync(join(process.env.TMPDIR ?? tmpdir(), "ardia-store-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const file = join(dir, "browser.db");
  const files: StoreFiles & { setAsides: number } = {
    setAsides: 0,
    open: () => nodeDatabase(file),
    openReadOnly: () => existsSync(file) ? nodeDatabase(file, true) : null,
    openMemory: () => nodeDatabase(),
    setAside: (stamp) => {
      files.setAsides += 1;
      for (const suffix of ["-wal", "-shm", "-journal"]) if (existsSync(file + suffix)) renameSync(file + suffix, `${file}.corrupt-${stamp}${suffix}`);
      renameSync(file, `${file}.corrupt-${stamp}`);
      return true;
    },
  };
  return { dir, file, files };
}

test("a healthy database opens on disk and keeps its tabs", (t) => {
  const { file, files } = folder(t);
  const seeded = nodeDatabase(file);
  migrate(seeded);
  writeTabs(seeded, [tab("a")], []);
  seeded.close();

  const store = openStore(files);
  assert.equal(store.health, "durable");
  assert.deepEqual(readOpenTabs(store.db).map((saved) => saved.id), ["a"]);
  assert.equal(files.setAsides, 0);
});

test("a database that isn't one is set aside, kept for recovery, and the app starts fresh on disk instead of failing every launch", (t) => {
  const { dir, file, files } = folder(t);
  writeFileSync(file, "this is not a database, it was cut off mid write ".repeat(200));

  const store = openStore(files, () => 1700);
  assert.equal(store.health, "recovered");
  writeTabs(store.db, [tab("fresh")], []);
  assert.deepEqual(readOpenTabs(store.db).map((saved) => saved.id), ["fresh"]);
  assert.ok(readdirSync(dir).includes("browser.db.corrupt-1700"));

  const again = openStore(files);
  assert.equal(again.health, "durable");
  assert.deepEqual(readOpenTabs(again.db).map((saved) => saved.id), ["fresh"]);
  assert.equal(files.setAsides, 1);
});

test("a database with a damaged page is set aside too", (t) => {
  const { file, files } = folder(t);
  const seeded = nodeDatabase(file);
  migrate(seeded);
  seeded.exec("PRAGMA journal_mode = DELETE");
  seeded.close();
  const bytes = Buffer.alloc(4096, 0xff);
  writeFileSync(file, Buffer.concat([Buffer.from("SQLite format 3\0"), bytes]));

  const store = openStore(files);
  assert.equal(store.health, "recovered");
});

test("startup recovers a database with damaged tab payloads even when the row count is readable", (t) => {
  const { file, files } = folder(t);
  const seeded = nodeDatabase(file);
  seeded.exec("PRAGMA page_size = 1024");
  migrate(seeded);
  writeTabs(seeded, [{ ...tab("overflow"), url: "https://long.example/" + "a".repeat(8192) }], []);
  const overflow = seeded.first<{ pageno: number }>("SELECT pageno FROM dbstat WHERE name = 'tabs' AND pagetype = 'overflow' ORDER BY path LIMIT 1");
  seeded.close();
  assert.ok(overflow);

  const bytes = readFileSync(file);
  bytes.writeUInt32BE(bytes.length / 1024 + 1, (overflow.pageno - 1) * 1024);
  writeFileSync(file, bytes);
  const counted = nodeDatabase(file, true);
  assert.equal(counted.first<{ count: number }>("SELECT count(*) AS count FROM tabs")?.count, 1);
  assert.throws(() => readOpenTabs(counted), /malformed/i);
  counted.close();

  assert.equal(openStore(files).health, "recovered");
  assert.equal(files.setAsides, 1);
});

test("a recovery receipt reports the warning on the next durable open", (t) => {
  const { files } = folder(t);
  const store = openStore({ ...files, recoveryPending: () => true });
  assert.equal(store.health, "recovered");
  assert.equal(store.quarantined, true);
  assert.equal(files.setAsides, 0);
  writeTabs(store.db, [tab("fresh")], []);
  assert.deepEqual(readOpenTabs(openStore(files).db).map((saved) => saved.id), ["fresh"]);
});

test("a database from a newer Ardia is left untouched on disk, and this session still shows its tabs and settings in memory", (t) => {
  const { dir, file, files } = folder(t);
  const live = join(dir, "live.db");
  const newer = nodeDatabase(live);
  migrate(newer);
  newer.exec("PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0");
  writeTabs(newer, [tab("kept")], []);
  writePreference(newer, "hasFinishedOnboarding", "true");
  newer.exec("ALTER TABLE tabs ADD COLUMN fromTheFuture TEXT");
  newer.exec(`PRAGMA user_version = ${SCHEMA_VERSION + 1}`);
  for (const suffix of ["", "-wal", "-shm"]) copyFileSync(live + suffix, file + suffix);
  newer.close();
  const before = [readFileSync(file), readFileSync(file + "-wal")];
  let writableOpens = 0;
  const store = openStore({
    ...files,
    open: () => {
      writableOpens += 1;
      return files.open();
    },
  });
  assert.equal(store.health, "newer");
  assert.equal(writableOpens, 0);
  assert.deepEqual(readOpenTabs(store.db).map((saved) => saved.id), ["kept"]);
  assert.equal(readPreferences(store.db).hasFinishedOnboarding, "true");
  writeTabs(store.db, [tab("session")], []);
  assert.deepEqual([readFileSync(file), readFileSync(file + "-wal")], before);
  assert.equal(files.setAsides, 0);
});

test("a newer database with renamed tabs is never probed as the current schema or quarantined", (t) => {
  const { file, files } = folder(t);
  const newer = nodeDatabase(file);
  migrate(newer);
  writePreference(newer, "hasFinishedOnboarding", "true");
  newer.exec("ALTER TABLE tabs RENAME TO future_tabs");
  newer.exec(`PRAGMA user_version = ${SCHEMA_VERSION + 1}`);
  newer.close();
  const store = openStore({
    ...files,
    open: () => assert.fail("Newer schema must never open read-write"),
    prepare: () => assert.fail("Newer schema must be refused before setting writable pragmas"),
  });
  assert.equal(store.health, "newer");
  assert.equal(readPreferences(store.db).hasFinishedOnboarding, "true");
  assert.equal(files.setAsides, 0);
});

test("a failure that isn't corruption, like a full disk, never moves the file and runs this session in memory", (t) => {
  const { file, files } = folder(t);
  writeFileSync(file, "");
  const store = openStore({ ...files, open: () => { throw new Error("Error code 13: database or disk is full"); } });
  assert.equal(store.health, "unreadable");
  assert.equal(files.setAsides, 0);
  assert.ok(existsSync(file));
  writeTabs(store.db, [tab("memory")], []);
  assert.deepEqual(readOpenTabs(store.db).map((saved) => saved.id), ["memory"]);
});

test("if the bad copy can't be set aside the file is left as it is and the session runs in memory", (t) => {
  const { file, files } = folder(t);
  writeFileSync(file, "not a database ".repeat(400));
  const store = openStore({ ...files, setAside: () => false });
  assert.equal(store.health, "unreadable");
  assert.ok(existsSync(file));
});

test("corruption is told apart from other failures by SQLite's own words on both phones", () => {
  assert.ok(isCorruption(new Error("file is not a database")));
  assert.ok(isCorruption(new Error("Calling the 'execSync' function has failed\n→ Caused by: Error code 11: database disk image is malformed")));
  assert.ok(!isCorruption(new Error("Error code 13: database or disk is full")));
  assert.ok(!isCorruption(new Error("unable to open database file")));
});
