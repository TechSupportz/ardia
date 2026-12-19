import { requireOptionalNativeModule } from "expo-modules-core";
import type { Subscription } from "./pageTypes";

export type SystemLinkSource = "web" | "system" | "extension" | "spotlight" | "shortcut" | "share" | "handoff" | "intent" | "held" | "notification";

export type SystemLink = (
  | { kind: "open"; url: string; shareOpenId?: string }
  | { kind: "add"; url: string; title: string; key: string; space?: string }
  | { kind: "search"; query: string | null }
  | { kind: "voiceSearch" }
  | { kind: "incognito" }
  | { kind: "tab"; id: string }
  | { kind: "macTabs" }
  | { kind: "inbox" }
  | { kind: "downloadFile"; id: string }
) & { source: SystemLinkSource; replayed?: boolean };

type NativeLink = Omit<SystemLink, "query"> & { query?: string };

export type KeyboardWarmUp = { outcome: string; ms?: number; holder?: string };

type SystemNative = {
  labLog?: (line: string) => void;
  labFrameMark?: (label: string) => void;
  labSlice?: (label: string) => void;
  hardwareKeyboardShown?: () => boolean;
  addListener(eventName: "onSystemLink", listener: (link: NativeLink) => void): Subscription;
  addListener(eventName: "onHardwareKeyboardChange", listener: () => void): Subscription;
  initialLink(): Promise<NativeLink | null>;
  acknowledgeShareAdd?(id: string): boolean;
  acknowledgeOpen?(id: string): Promise<void>;
  setHidesFromRecents?(hidden: boolean): Promise<boolean>;
  processStartedAt?(): number;
  launchBackdropShownAt?(): number | null;
  launchInterfaceDrawn?(): void;
  prepareKeyboardWarmUp?(): Promise<void>;
  warmKeyboard?(): Promise<KeyboardWarmUp>;
  endKeyboardWarmUp?(): Promise<void>;
  restoredValue?(key: string): string | null;
  setRestorableValue?(key: string, value: string | null): void;
  labMemory?(): string | null;
  labTrim?(): string | null;
  displayCornerRadius?(): number | null;
  setWidgetColorChoice?(choice: string | null): void;
  takePendingCounts?(): Record<string, number>;
  passkeyEntitled?(): boolean | null;
  peekPendingCounts?(): Record<string, number>;
  takeExits?(): unknown[];
  syncOffered?(): boolean;
  setSystemBarIcons?(lightStatus: boolean, lightNavigation: boolean): Promise<void>;
  usageConsent?(): { sharing: boolean; generation: number } | null;
  setUsageConsent?(sharing: boolean): void;
  databaseDirectory?(): string | null;
  browserDatabaseExists?(): boolean | null;
  browserDatabaseMoved?(): boolean;
  browserDatabaseRecoveryPending?(): boolean;
  acknowledgeBrowserDatabaseRecovery?(): void;
  setAsideDatabase?(name: string, stamp: string): boolean;
};

const native = requireOptionalNativeModule<SystemNative>("ArdiaPhoneSystem");

const normalize = (link: NativeLink): SystemLink => (link.kind === "search" ? { ...link, query: link.query ?? null } : link) as SystemLink;

export const system = {
  acknowledgeShareAdd: (id: string) => native?.acknowledgeShareAdd?.(id),
  acknowledgeOpen: (id: string) => native?.acknowledgeOpen?.(id),
  initialLink: async (): Promise<SystemLink | null> => {
    const link = native ? await native.initialLink() : null;
    return link ? normalize(link) : null;
  },
  processStartedAt: (): number | null => (native?.processStartedAt ? native.processStartedAt() : null),
  launchBackdropShownAt: (): number | null => native?.launchBackdropShownAt?.() ?? null,
  launchInterfaceDrawn: (): void => native?.launchInterfaceDrawn?.(),
  prepareKeyboardWarmUp: (): void => void native?.prepareKeyboardWarmUp?.()?.catch(() => undefined),
  endKeyboardWarmUp: (): void => void native?.endKeyboardWarmUp?.()?.catch(() => undefined),
  warmKeyboard: async (): Promise<KeyboardWarmUp> => {
    if (!native?.warmKeyboard) return { outcome: "unsupported" };
    try {
      return await native.warmKeyboard();
    } catch {
      return { outcome: "failed" };
    }
  },
  displayCornerRadius: (): number | null => native?.displayCornerRadius?.() ?? null,
  setWidgetColorChoice: (choice: string | null): void => native?.setWidgetColorChoice?.(choice),
  takePendingCounts: (): Record<string, number> => native?.takePendingCounts?.() ?? {},
  passkeyEntitled: (): boolean | null => {
    try {
      const entitled = native?.passkeyEntitled?.();
      return typeof entitled === "boolean" ? entitled : null;
    } catch {
      return null;
    }
  },
  peekPendingCounts: (): Record<string, number> => native?.peekPendingCounts?.() ?? {},
  takeExits: (): unknown[] => {
    try {
      return native?.takeExits?.() ?? [];
    } catch {
      return [];
    }
  },
  syncOffered: (): boolean | null => native?.syncOffered?.() ?? null,
  setsSystemBarIcons: (): boolean => typeof native?.setSystemBarIcons === "function",
  setSystemBarIcons: (lightStatus: boolean, lightNavigation: boolean): void => void native?.setSystemBarIcons?.(lightStatus, lightNavigation)?.catch(() => undefined),
  usageConsent: (): { sharing: boolean; generation: number } | null => native?.usageConsent?.() ?? null,
  setUsageConsent: (sharing: boolean): void => native?.setUsageConsent?.(sharing),
  browserDatabaseExists: (): boolean => {
    const exists = native?.browserDatabaseExists?.();
    if (typeof exists !== "boolean") throw new Error("Browser database file could not be checked");
    return exists;
  },
  browserDatabaseMoved: (): boolean => native?.browserDatabaseMoved?.() ?? false,
  databaseDirectory: (): string | null => native?.databaseDirectory?.() ?? null,
  browserDatabaseRecoveryPending: (): boolean => native?.browserDatabaseRecoveryPending?.() ?? false,
  acknowledgeBrowserDatabaseRecovery: (): void => native?.acknowledgeBrowserDatabaseRecovery?.(),
  setAsideDatabase: (name: string, stamp: string): boolean => native?.setAsideDatabase?.(name, stamp) ?? false,
  setHidesFromRecents: async (hidden: boolean): Promise<boolean> => (native?.setHidesFromRecents ? native.setHidesFromRecents(hidden) : false),
  addLinkListener: (listener: (link: SystemLink) => void): Subscription =>
    native ? native.addListener("onSystemLink", (link) => listener(normalize(link))) : { remove() {} },
};

const remembered = new Map<string, string>();

export const restorableState = {
  get: (key: string): string | null => native?.restoredValue?.(key) ?? remembered.get(key) ?? null,
  set: (key: string, value: string | null) => {
    if (value === null) remembered.delete(key);
    else remembered.set(key, value);
    native?.setRestorableValue?.(key, value);
  },
};

export function labSlice(label: string) {
  native?.labSlice?.(label);
}

export const hardwareKeyboardShown = () => native?.hardwareKeyboardShown?.() ?? false;

export function subscribeHardwareKeyboard(onChange: () => void): () => void {
  if (!native?.hardwareKeyboardShown) return () => undefined;
  const subscription = native.addListener("onHardwareKeyboardChange", onChange);
  return () => subscription.remove();
}

export function labFrameMark(label: string) {
  native?.labFrameMark?.(label);
}

export function labLog(line: string) {
  if (native?.labLog) native.labLog(line);
  else console.log(line);
}

export const systemLab = {
  memory: (): string | null => native?.labMemory?.() ?? null,
  trim: (): string | null => native?.labTrim?.() ?? null,
};
