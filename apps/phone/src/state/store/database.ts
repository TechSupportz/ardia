import type { SqlDatabase } from "../../lib/sqlDatabase";
import { browserDatabaseRecoveryPending, openExistingSqlDatabase, openMemoryDatabase, openSqlDatabase, setAsideDatabase, SYNCED_COMMITS, WAL_SAFE_COMMITS } from "../../platform/database";
import { newUuid } from "../../lib/ids";
import { demoSeed } from "../app/demoSeed";
import { isDemoSession, launchArguments } from "../app/launchFlags";
import { writeImport } from "./browserDatabase";
import { openStore, type StoreHealth } from "./opening";
import { DATABASE_FILE, migrate } from "./schema";

const DEMO_MARKER = "demo.seeded";

let opened: SqlDatabase | null = null;
let demo: SqlDatabase | null = null;
let tabs: SqlDatabase | null = null;
let status: { health: StoreHealth; migrated?: boolean; quarantined?: boolean } = { health: "durable" };
let durable = false;

export const browserDatabaseIsDurable = () => {
  browserDatabase();
  return durable;
};

export const browserDatabaseStatus = () => {
  browserDatabase();
  return status;
};

export const browserDatabaseHealth = (): StoreHealth => browserDatabaseStatus().health;

function demoDatabase(): SqlDatabase {
  if (demo) return demo;
  const seeded = openMemoryDatabase();
  migrate(seeded);
  writeImport(seeded, demoSeed(Date.now(), newUuid, launchArguments().demoScale), DEMO_MARKER, "1");
  demo = seeded;
  return demo;
}

export function browserDatabase(): SqlDatabase {
  if (opened) return opened;
  if (launchArguments().isDemo) {
    opened = demoDatabase();
    return opened;
  }
  const store = openStore({
    open: () => openSqlDatabase(DATABASE_FILE),
    openReadOnly: () => openExistingSqlDatabase(DATABASE_FILE),
    prepare: (db) => {
      db.exec("PRAGMA journal_mode = WAL");
      db.exec(SYNCED_COMMITS);
    },
    openMemory: openMemoryDatabase,
    setAside: (stamp) => setAsideDatabase(DATABASE_FILE, stamp),
    recoveryPending: browserDatabaseRecoveryPending,
  });
  opened = store.db;
  const { health, migrated, quarantined } = store;
  status = { health, migrated, quarantined };
  durable = store.durable;
  return opened;
}

export function relaxBrowserDatabase() {
  if (opened && durable) opened.exec(WAL_SAFE_COMMITS);
}

export const tabDatabase = (): SqlDatabase => (tabs ??= isDemoSession() ? demoDatabase() : browserDatabase());

export const isDurableTabDatabase = (db: SqlDatabase) => db === opened && durable;
