import { Platform } from "react-native";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { ANDROID_BOTTOM_BAR_MAX_WIDTH, bottomBarLayout, type BottomBarLayout } from "../../lib/bottomBarSpan";
import { useScreenLayout } from "../../state/app/screenLayout";

export function useBottomBarLayout(width: number, side: number): BottomBarLayout {
  const insets = useSafeAreaInsets();
  const hinge = useScreenLayout((s) => s.hinge);
  return bottomBarLayout(width, insets, hinge, side, Platform.OS === "android" ? ANDROID_BOTTOM_BAR_MAX_WIDTH : undefined);
}
