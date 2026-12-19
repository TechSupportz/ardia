import { requireNativeViewManager, requireOptionalNativeModule } from "expo-modules-core";
import { Children, createElement, type ComponentType, type ReactNode } from "react";
import { Platform, View, type ColorValue, type NativeSyntheticEvent, type ViewProps } from "react-native";

export type SystemGlassInk = { dark: boolean };

export type SystemGlassProps = ViewProps & { incognito?: boolean; dark?: boolean; tint?: ColorValue; interactive?: boolean; backdrop?: boolean; clear?: boolean; radius?: number; squareBottom?: boolean; concentric?: boolean; shown?: boolean; shownMs?: number; onInkChange?: (event: NativeSyntheticEvent<SystemGlassInk>) => void; children?: ReactNode };

export type GlassGroupProps = ViewProps & { spacing?: number; incognito?: boolean; dark?: boolean; followsPageEdge?: boolean; children?: ReactNode };

const hasNative = Platform.OS === "ios" && requireOptionalNativeModule("ArdiaPhoneSystemGlass") !== null;
const hasGroup = Platform.OS === "ios" && requireOptionalNativeModule("ArdiaPhoneGlassGroup") !== null;

let glassView: ComponentType<SystemGlassProps> | undefined;
const glass = () => (glassView ??= requireNativeViewManager<SystemGlassProps>("ArdiaPhoneSystemGlass", "SystemGlass"));

let groupView: ComponentType<GlassGroupProps> | undefined;
const group = () => (groupView ??= requireNativeViewManager<GlassGroupProps>("ArdiaPhoneGlassGroup", "GlassGroup"));

export const systemGlassIsNative = () => hasNative;

export const glassGroupIsNative = () => hasGroup;

export const systemGlassPointerEvents = (interactive: boolean, hasChildren: boolean) => (hasChildren ? "box-none" : interactive ? "auto" : "none");

export function SystemGlass(props: SystemGlassProps) {
  if (!hasNative) return null;
  return createElement(glass(), { pointerEvents: systemGlassPointerEvents(props.interactive ?? false, Children.count(props.children) > 0), ...props });
}

export function GlassGroup({ children, ...props }: GlassGroupProps) {
  if (!hasGroup) return createElement(View, { pointerEvents: "box-none", ...props }, children);
  return createElement(group(), { pointerEvents: "box-none", ...props }, children);
}
