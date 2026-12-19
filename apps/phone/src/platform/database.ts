import { openDatabaseSync, type SQLiteDatabase } from "expo-sqlite";
import { system } from "@ardia/phone-native";
import type { ClosableDatabase, SqlDatabase, SqlValue } from "../lib/sqlDatabase";

export const SYNCED_COMMITS = "PRAGMA synchronous = FULL";

export const WAL_SAFE_COMMITS = "PRAGMA synchronous = NORMAL";

function bind(native: SQLiteDatabase): ClosableDatabase {
  const params = (values: readonly SqlValue[] | undefined) => (values ? [...values] : []);
  return {
    exec: (sql) => native.execSync(sql),
    run: (sql, values) => void native.runSync(sql, params(values)),
    all: <T>(sql: string, values?: readonly SqlValue[]) => native.getAllSync<T>(sql, params(values)),
    read: <T>(sql: string, values?: readonly SqlValue[]) => native.getAllAsync<T>(sql, params(values)),
    first: <T>(sql: string, values?: readonly SqlValue[]) => native.getFirstSync<T>(sql, params(values)),
    transaction: (work) => native.withTransactionSync(work),
    inTransaction: () => native.isInTransactionSync(),
    close: () => native.closeSync(),
  };
}

export function openSqlDatabase(name: string): ClosableDatabase {
  return bind(openDatabaseSync(name, { useNewConnection: true }, system.databaseDirectory() ?? undefined));
}

export function openExistingSqlDatabase(name: string): ClosableDatabase | null {
  const directory = system.databaseDirectory();
  if (!directory) throw new Error("Browser database directory is unavailable");
  if (!system.browserDatabaseExists()) return null;
  return bind(openDatabaseSync(name, { readOnly: true, useNewConnection: true }, directory));
}

export const browserDatabaseMoved = (): boolean => system.browserDatabaseMoved();

export const browserDatabaseRecoveryPending = (): boolean => system.browserDatabaseRecoveryPending();

export const acknowledgeBrowserDatabaseRecovery = (): void => system.acknowledgeBrowserDatabaseRecovery();

export const setAsideDatabase = (name: string, stamp: string): boolean => system.setAsideDatabase(name, stamp);

export const openMemoryDatabase = (): SqlDatabase => bind(openDatabaseSync(":memory:"));
