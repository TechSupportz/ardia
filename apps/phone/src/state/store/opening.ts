import type { ClosableDatabase, SqlDatabase, SqlValue } from "../../lib/sqlDatabase.ts";
import { newestVisits, readOpenTabs, readPreferences } from "./browserDatabase.ts";
import { migrate, SCHEMA_VERSION } from "./schema.ts";

export type StoreFiles = {
  open(): ClosableDatabase;
  openReadOnly(): ClosableDatabase | null;
  prepare?(db: SqlDatabase): void;
  openMemory(): SqlDatabase;
  setAside(stamp: string): boolean;
  recoveryPending?(): boolean;
};

export type StoreHealth = "durable" | "recovered" | "newer" | "unreadable";

export type OpenedStore = { db: SqlDatabase; durable: boolean; health: StoreHealth; migrated?: boolean; quarantined?: boolean };

const CORRUPT = /file is not a database|database disk image is malformed|SQLITE_(CORRUPT|NOTADB)/i;

export const isCorruption = (error: unknown) => CORRUPT.test(error instanceof Error ? `${error.message} ${String(error.cause ?? "")}` : String(error));

const CARRIED_TABLES = ["preferences", "tabs", "tab_state", "share_add_acknowledgements"] as const;

type Probe = { db: ClosableDatabase; migrated: boolean } | { newer: ClosableDatabase } | { failure: unknown };

function probe(files: StoreFiles): Probe {
  let db: ClosableDatabase | null = null;
  try {
    db = files.openReadOnly();
    const version = db?.first<{ user_version: number }>("PRAGMA user_version")?.user_version ?? 0;
    if (db && version > SCHEMA_VERSION) return { newer: db };
    db?.close();
    db = files.open();
    const opened = db;
    const migration = migrate(opened, () => files.prepare?.(opened));
    if ("refused" in migration) throw new Error("Browser database schema changed while opening");
    const integrity = db.first<{ integrity_check: string }>("PRAGMA integrity_check(1)");
    if (!integrity) throw new Error("Browser database integrity check returned no result");
    if (integrity.integrity_check !== "ok") throw new Error(`SQLITE_CORRUPT: ${integrity.integrity_check}`);
    try {
      readOpenTabs(db);
      readPreferences(db);
      newestVisits(db, 0);
      db.first("SELECT key FROM share_add_acknowledgements LIMIT 1");
    } catch (error) {
      if (error instanceof Error && /no such (?:column|table):/i.test(`${error.message} ${String(error.cause ?? "")}`)) {
        throw new Error("SQLITE_CORRUPT: Browser database is missing a required table or column", { cause: error });
      }
      throw error;
    }
    return { db, migrated: migration.from > 0 && migration.from < migration.to };
  } catch (failure) {
    try {
      db?.close();
    } catch {
      return { failure };
    }
    return { failure };
  }
}

function columns(db: SqlDatabase, table: string) {
  return db.all<{ name: string }>(`PRAGMA table_info(${table})`).map((column) => column.name);
}

export function carryForward(saved: SqlDatabase, memory: SqlDatabase) {
  for (const table of CARRIED_TABLES) {
    try {
      const shared = columns(saved, table).filter((name) => columns(memory, table).includes(name));
      if (!shared.length) continue;
      const list = shared.map((name) => `"${name.replaceAll('"', '""')}"`).join(", ");
      const marks = shared.map(() => "?").join(", ");
      const rows = saved.all<Record<string, SqlValue>>(`SELECT ${list} FROM ${table}`);
      memory.transaction(() => {
        for (const row of rows) memory.run(`INSERT OR REPLACE INTO ${table} (${list}) VALUES (${marks})`, shared.map((name) => row[name] ?? null));
      });
    } catch {
      continue;
    }
  }
}

function inMemory(files: StoreFiles, health: StoreHealth, saved?: SqlDatabase): OpenedStore {
  const db = files.openMemory();
  migrate(db);
  if (saved) carryForward(saved, db);
  return { db, durable: false, health };
}

function refuseNewer(files: StoreFiles, saved: ClosableDatabase): OpenedStore {
  try {
    return inMemory(files, "newer", saved);
  } finally {
    saved.close();
  }
}

export function openStore(files: StoreFiles, now: () => number = Date.now): OpenedStore {
  const first = probe(files);
  if ("db" in first) {
    if (files.recoveryPending?.()) return { db: first.db, durable: true, health: "recovered", quarantined: true, migrated: first.migrated };
    return { db: first.db, durable: true, health: "durable", migrated: first.migrated };
  }
  if ("newer" in first) return refuseNewer(files, first.newer);
  if (!isCorruption(first.failure)) return inMemory(files, "unreadable");
  let setAside = false;
  try {
    setAside = files.setAside(String(now()));
  } catch {
    setAside = false;
  }
  if (!setAside) return inMemory(files, "unreadable");
  const second = probe(files);
  if ("db" in second) return { db: second.db, durable: true, health: "recovered", quarantined: true };
  if ("newer" in second) return { ...refuseNewer(files, second.newer), quarantined: true };
  return { ...inMemory(files, "unreadable"), quarantined: true };
}

export const STORE_HEALTH_WORDS: Record<Exclude<StoreHealth, "durable">, string> = {
  recovered: "Ardia couldn't read your saved tabs and started fresh. A copy was kept.",
  newer: "Your tabs were saved by a newer Ardia. Update Ardia to keep changes.",
  unreadable: "Ardia couldn't open your saved tabs. Changes this time won't be kept.",
};
