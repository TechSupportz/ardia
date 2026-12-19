import { Platform, StyleSheet, useWindowDimensions, View } from "react-native";
import Animated, { useAnimatedStyle, type SharedValue } from "react-native-reanimated";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { boundedBottomBarSide } from "../../lib/bottomBarSpan";
import { pageBarGhostOpacity } from "../../lib/deckGeometry";
import { pageBarDark, shownTone } from "../../lib/pageTone";
import { useNavigation, usePageTone } from "../../state/browse/hooks";
import { usePreferences } from "../../state/settings/hooks";
import { useDeckOrder } from "../../state/tabs/hooks";
import type { BrowserTab } from "../../state/tabs/tabModels";
import { barCenterFromBottom, barHeight, browseLayout, floatingBarLayout, isDarkColor, rolesFor, useDesign, usePageUnderBars, usesGlass, useTheme } from "../ui";
import { BottomBar } from "./BottomBar";
import { FloatingBar } from "./FloatingBar";
import { MaterialBarBand } from "./MaterialPageBar";

const noop = () => undefined;

export function PageBarGhost({ tab, positionProgress, cardsOpacity }: { tab: BrowserTab; positionProgress: SharedValue<number>; cardsOpacity?: SharedValue<number> }) {
  const theme = useTheme();
  const design = useDesign();
  const insets = useSafeAreaInsets();
  const order = useDeckOrder();
  const live = usePageTone(tab.id);
  const failed = useNavigation(tab.id, (n) => n?.failure != null);
  const canGoBack = useNavigation(tab.id, (n) => n?.canGoBack ?? false);
  const canGoForward = useNavigation(tab.id, (n) => n?.canGoForward ?? false);
  const tone = failed ? null : shownTone(live, tab.themeColorHex);
  const redesigned = design === "redesigned";
  const bottom = tone?.bottom ?? (usePageUnderBars() ? theme.pageSurface : theme.canvas);
  const matchesPage = usePreferences((p) => p.barMatchesPage);
  const dark = pageBarDark({ design, matchesPage, glassTone: failed ? undefined : live?.barDark, toneBottom: tone?.bottom, themeDark: theme.dark, bottomDark: isDarkColor(bottom), incognitoLook: tab.isPrivate, os: Platform.OS, nativeGlass: usesGlass() });
  const control = redesigned ? floatingBarLayout.control : browseLayout.hitTarget;
  const { width } = useWindowDimensions();
  const classicSide = browseLayout.barSideInset - 4;
  const side = Platform.OS === "android" && !redesigned ? boundedBottomBarSide(width, insets, classicSide) - classicSide : Math.max(insets.left, insets.right);
  const style = useAnimatedStyle(() => ({ opacity: pageBarGhostOpacity(positionProgress.value) * (cardsOpacity ? cardsOpacity.value : 1) }));
  if (design === "material") {
    return (
      <Animated.View testID="pageBarGhost" pointerEvents="none" importantForAccessibility="no-hide-descendants" accessibilityElementsHidden style={[styles.bar, { height: barHeight(insets.bottom, "material") }, style]}>
        <MaterialBarBand tab={tab} order={order} canGoBack={canGoBack} canGoForward={canGoForward} safeSide={Math.max(insets.left, insets.right)} onTabs={noop} onTabsMenu={noop} onStep={noop} onAddress={noop} onBack={noop} onForward={noop} onMore={noop} onSiteSettings={noop} />
      </Animated.View>
    );
  }
  return (
    <Animated.View testID="pageBarGhost" pointerEvents="none" importantForAccessibility="no-hide-descendants" accessibilityElementsHidden style={[styles.bar, { height: barHeight(insets.bottom, design) }, style]}>
      <View style={[styles.controls, { bottom: barCenterFromBottom(insets.bottom, design) - control / 2, paddingHorizontal: side }]}>
        {redesigned ? (
          <FloatingBar tab={tab} order={order} roles={rolesFor(dark)} dark={dark} canGoBack={canGoBack} canGoForward={canGoForward} anchors={false} onTabs={noop} onTabsMenu={noop} onStep={noop} onAddress={noop} onBack={noop} onForward={noop} onMore={noop} />
        ) : (
          <BottomBar order={order} roles={rolesFor(dark)} canGoBack={canGoBack} canGoForward={canGoForward} onTabs={noop} onTabsMenu={noop} onStep={noop} onBack={noop} onForward={noop} onMore={noop} />
        )}
      </View>
    </Animated.View>
  );
}

const styles = StyleSheet.create({
  bar: { position: "absolute", left: 0, right: 0, bottom: 0 },
  controls: { position: "absolute", left: 0, right: 0 },
});
