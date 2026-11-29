export {
  setThinScrollBars,
  isLiquidGlass,
  backgroundInstance,
  isDefaultBrowser,
  setAsDefaultBrowser,
  launchAtLoginStatus,
  setLaunchAtLogin,
  type SystemInfo,
  type UpdaterState,
  type UpdateChannel,
  type AppIcon,
  type HardwareInfo,
  type DiagnosticsSample,
  type TextMeasureSpec,
  type TextSize,
} from "@ardia/shell";
import { Platform } from "react-native";
import { call } from "@ardia/ardiacore";
import { nativeModule, type AppEvent, type AppearanceMode, type OpenURLSource, type TextMeasureSpec, type TextSize, type UpdateChannel } from "@ardia/shell";

export type { AppEvent, OpenURLSource };

export { replyToTerminate } from "./windows";

export { WIDEVINE_COMPONENT_ID, type EngineComponent } from "@ardia/ardiacore";

export const engineInfo = () => call("engine.info");
export const listComponents = () => call("engine.components");

const Shell = nativeModule("ArdiaShell");
const App = nativeModule("ArdiaApp");
const Updater = nativeModule("ArdiaUpdater");

export const setAppearance = (mode: AppearanceMode) => Shell.setAppearance(mode);
export const isDarkAppearance = () => Shell.isDarkAppearance();
export const onAppEvent = (listener: (e: AppEvent) => void) => Shell.addListener("onAppEvent", listener);
export const onOpenURLs = (listener: (urls: string[], pointer?: [number, number], source?: OpenURLSource, returnTo?: string) => void) =>
  Shell.addListener("onOpenURLs", ({ urls, pointer, source, returnTo }) => listener(urls, pointer, source, returnTo));

export const systemInfo = () => App.systemInfo();
export const crashReports = (since: number) => App.crashReports(since);
export const hardwareInfo = () => App.hardwareInfo();
export const diagnosticsSample = () => App.diagnosticsSample();
export const openExternalURL = (url: string) => App.openExternalURL(url);
export const appIcons = () => App.appIcons();
export const currentAppIcon = () => App.appIcon();
export const setAppIcon = (id: string) => App.setAppIcon(id);
export const appIconOnBundle = () => App.appIconOnBundle();
export const isInDock = () => App.isInDock();
export const nativeInterfaceScale = () => App.interfaceScale();
export const nativeInterfaceScaleRange = () => App.interfaceScaleRange();
export const setNativeInterfaceScale = (scale: number) => App.setInterfaceScale(scale);
export const addToDock = () => App.addToDock();

const TEXT_MEASURE_MAX_SPECS = 512;

const textMeasureJson = (spec: TextMeasureSpec): TextMeasureSpec => ({
  text: spec.text,
  fontSize: spec.fontSize,
  ...(spec.fontWeight === undefined ? {} : { fontWeight: spec.fontWeight }),
  ...(spec.fontFamily === undefined ? {} : { fontFamily: spec.fontFamily }),
  ...(spec.lineHeight === undefined ? {} : { lineHeight: spec.lineHeight }),
  ...(spec.letterSpacing === undefined ? {} : { letterSpacing: spec.letterSpacing }),
  ...(spec.width === undefined ? {} : { width: spec.width }),
  ...(spec.maxLines === undefined ? {} : { maxLines: spec.maxLines }),
});

export function measureTexts(specs: readonly TextMeasureSpec[]): TextSize[] | null {
  if (Platform.OS !== "macos" || specs.length > TEXT_MEASURE_MAX_SPECS) return null;
  const sizes = App.measureTexts(JSON.stringify(specs.map(textMeasureJson)));
  return sizes && sizes.length === specs.length ? sizes : null;
}

export const updaterState = () => Updater.updaterState();
export const checkForUpdates = () => Updater.checkForUpdates();
export const setAutomaticUpdateChecks = (on: boolean) => Updater.setAutomaticUpdateChecks(on);
export const setAutomaticUpdateDownloads = (on: boolean) => Updater.setAutomaticUpdateDownloads(on);
export const setUpdateChannel = (channel: UpdateChannel) => Updater.setUpdateChannel(channel);
