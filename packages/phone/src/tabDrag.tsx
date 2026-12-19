import { requireNativeViewManager, requireOptionalNativeModule } from "expo-modules-core";
import { createElement, type ComponentType, type ReactNode } from "react";
import { Platform, View, type NativeSyntheticEvent, type ViewProps } from "react-native";

export type TabDropPoint = { id: string; x: number; y: number };

export type TabDropViewProps = ViewProps & {
  landing?: { x: number; y: number; width: number } | null;
  onTabDragMove?: (point: TabDropPoint) => void;
  onTabDragExit?: () => void;
  onTabDrop?: (point: TabDropPoint) => void;
  onTabDropEnd?: () => void;
  children?: ReactNode;
};

type NativeProps = Omit<TabDropViewProps, "onTabDragMove" | "onTabDragExit" | "onTabDrop" | "onTabDropEnd"> & {
  onTabDragMove?: (event: NativeSyntheticEvent<TabDropPoint>) => void;
  onTabDragExit?: () => void;
  onTabDrop?: (event: NativeSyntheticEvent<TabDropPoint>) => void;
  onTabDropEnd?: () => void;
};

const native = Platform.OS === "ios" ? requireOptionalNativeModule<{ available?: boolean }>("ArdiaPhoneTabDrag") : null;

let nativeView: ComponentType<NativeProps> | undefined;
const view = () => (nativeView ??= requireNativeViewManager<NativeProps>("ArdiaPhoneTabDrag"));

export const tabDragAvailable = () => native?.available === true;

export function TabDropView({ landing, onTabDragMove, onTabDragExit, onTabDrop, onTabDropEnd, ...rest }: TabDropViewProps) {
  if (!tabDragAvailable()) return createElement(View, rest);
  return createElement(view(), {
    ...rest,
    landing: landing ?? null,
    onTabDragMove: onTabDragMove ? (event: NativeSyntheticEvent<TabDropPoint>) => onTabDragMove(event.nativeEvent) : undefined,
    onTabDragExit,
    onTabDrop: onTabDrop ? (event: NativeSyntheticEvent<TabDropPoint>) => onTabDrop(event.nativeEvent) : undefined,
    onTabDropEnd,
  });
}
