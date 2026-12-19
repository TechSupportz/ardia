import { requireNativeViewManager, requireOptionalNativeModule } from "expo-modules-core";
import { createElement, type ComponentType } from "react";
import type { ViewProps } from "react-native";

export type PageLoadingLineProps = ViewProps & { pageId: string; color: string; cornerRadius: number };

const hasNative = requireOptionalNativeModule("ArdiaPhonePageLoading") !== null;

let nativeView: ComponentType<PageLoadingLineProps> | undefined;
const view = () => (nativeView ??= requireNativeViewManager<PageLoadingLineProps>("ArdiaPhonePageLoading"));

export const pageLoadingIsNative = () => hasNative;

export function PageLoadingLine(props: PageLoadingLineProps) {
  if (!hasNative) return null;
  return createElement(view(), props);
}
