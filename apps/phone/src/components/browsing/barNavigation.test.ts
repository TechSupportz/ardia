import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";
import * as addressSecurity from "../../lib/addressSecurity.ts";
import * as barCollapse from "../../lib/barCollapse.ts";
import * as barNavLayout from "../../lib/barNavLayout.ts";

const BROWSING_DIR = dirname(fileURLToPath(import.meta.url));
const PAGE_SURFACE_PATH = resolve(BROWSING_DIR, "PageSurface.tsx");
const FLOATING_BAR_PATH = resolve(BROWSING_DIR, "FloatingBar.tsx");
const BROWSING_SCREEN_PATH = resolve(BROWSING_DIR, "BrowsingScreen.tsx");
const MATERIAL_BAR_PATH = resolve(BROWSING_DIR, "../ui/MaterialBottomBar.tsx");

type ElementNode = { type: unknown; props: Record<string, unknown> };

function createReactStub() {
  const Fragment = Symbol("Fragment");
  const createElement = (type: unknown, props: Record<string, unknown> | null, ...children: unknown[]): ElementNode => ({
    type,
    props: {
      ...(props ?? {}),
      ...(children.length === 0 ? {} : { children: children.length === 1 ? children[0] : children }),
    },
  });
  return {
    Fragment,
    createElement,
    memo: <T,>(component: T) => component,
    createContext: <T,>(value: T) => ({ current: value, Provider: Symbol("Provider") }),
    useContext: <T,>(ctx: { current: T }) => ctx.current,
    useState: <T,>(initial: T | (() => T)) => [typeof initial === "function" ? (initial as () => T)() : initial, () => undefined],
    useMemo: <T,>(factory: () => T) => factory(),
    useCallback: <T,>(fn: T) => fn,
    useRef: <T,>(current: T) => ({ current }),
    useEffect: () => undefined,
    useLayoutEffect: () => undefined,
  };
}

function loadTsx(filePath: string, mocks: Record<string, unknown>): Record<string, unknown> {
  const source = readFileSync(filePath, "utf8");
  const transpiled = ts.transpileModule(source, {
    fileName: filePath,
    compilerOptions: { jsx: ts.JsxEmit.React, module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
  }).outputText;
  const fallbackRequire = createRequire(filePath);
  const exportsObj: Record<string, unknown> = {};
  const moduleObj = { exports: exportsObj };
  const customRequire = (specifier: string): unknown => (specifier in mocks ? mocks[specifier] : fallbackRequire(specifier));
  const fn = new Function("exports", "require", "module", "__filename", "__dirname", "React", transpiled);
  fn(exportsObj, customRequire, moduleObj, filePath, dirname(filePath), mocks.react);
  return moduleObj.exports as Record<string, unknown>;
}

function findElements(node: unknown, predicate: (el: ElementNode) => boolean, invokeRenderProp?: (fn: (arg: Record<string, unknown>) => unknown) => unknown): ElementNode[] {
  const found: ElementNode[] = [];
  const visit = (cur: unknown) => {
    if (Array.isArray(cur)) {
      for (const item of cur) visit(item);
      return;
    }
    if (typeof cur === "function" && invokeRenderProp) {
      visit(invokeRenderProp(cur as (arg: Record<string, unknown>) => unknown));
      return;
    }
    if (typeof cur !== "object" || cur === null || !("type" in cur) || !("props" in cur)) return;
    const el = cur as ElementNode;
    if (predicate(el)) found.push(el);
    visit(el.props.children);
  };
  visit(node);
  return found;
}

function expandComponents(node: unknown): unknown {
  if (Array.isArray(node)) return node.map(expandComponents);
  if (typeof node !== "object" || node === null || !("type" in node) || !("props" in node)) return node;
  const el = node as ElementNode;
  if (typeof el.type === "function") return expandComponents((el.type as (props: Record<string, unknown>) => unknown)(el.props));
  if (typeof el.props.children === "function") return expandComponents(el.props.children);
  return { type: el.type, props: { ...el.props, children: expandComponents(el.props.children) } };
}

function flattenStyle(style: unknown): Record<string, unknown> {
  const merged: Record<string, unknown> = {};
  const visit = (entry: unknown) => {
    if (!entry) return;
    if (Array.isArray(entry)) {
      for (const item of entry) visit(item);
      return;
    }
    if (typeof entry === "object") Object.assign(merged, entry as Record<string, unknown>);
  };
  visit(style);
  return merged;
}

const sampleTab = {
  id: "t1",
  url: "https://example.com",
  title: "Example",
  isPrivate: false,
  snapshotFileName: null,
  themeColorHex: null,
  faviconUrl: null,
};

test("PageSurface disables past-history tab closing and reopening so left and right edge swipes never switch tabs", () => {
  const react = createReactStub();
  const PageView = Symbol("PageView");
  const mod = loadTsx(PAGE_SURFACE_PATH, {
    react,
    "react-native": { Platform: { OS: "ios" }, StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} } },
    "../../state/browse/store": {
      ARRIVAL_COVER_ID: "arrival",
      forgetNativeHosting: () => undefined,
      notePageActivated: () => undefined,
      notePageHosted: () => undefined,
      OPENING_COVER_ID: "opening",
      pageCoverHidden: () => undefined,
      pageDrawn: () => undefined,
      pageHostedNatively: () => undefined,
      pageOpenFailed: () => undefined,
      pageStateChanged: () => undefined,
      pageToneChanged: () => undefined,
      swipedPastHistory: () => undefined,
    },
    "../../state/browse/hooks": {
      useArrivalCover: () => null,
      useNavigation: () => false,
      useOpeningCover: () => null,
      usePageArriving: () => false,
      usePageCovered: () => false,
      usePageTone: () => null,
      usePageVeiled: () => false,
    },
    "../../lib/pageTone": { shownTone: () => null },
    "../../state/browse/destination": { destinationPageFailed: () => undefined, useDestinationCover: () => null },
    "../../state/pages/store": { pageNavigation: () => null, registerPageHandle: () => undefined },
    "../../state/tabs/store": { tabSavedState: () => null },
    "../../state/media/store": { useMiniPlayerRoom: () => 0 },
    "../../state/toasts/store": { useToastRoom: () => 0 },
    "../../state/tabs/hooks": { useCanReopen: () => true },
    "../../state/settings/hooks": { usePreferences: () => "screenEdges" },
    "../../state/settings/settingsRules": { pageSwipe: () => "edges" },
    "../../state/telemetry/telemetry": { countUsage: () => undefined },
    "../../lib/profileLook": { nativeLookColors: () => ({}) },
    "../ui": { PageView, usePageTheme: () => ({ canvas: "#fff" }), useProfileLook: () => ({}), useTheme: () => ({ dark: false }) },
  });
  const PageSurface = mod.PageSurface as (p: Record<string, unknown>) => unknown;
  const tree = PageSurface({ tab: sampleTab, toneBottom: 0 });
  const pageView = findElements(tree, (el) => el.type === PageView)[0]!;
  assert.equal(pageView.props.swipeNavigation, "edges");
  assert.notEqual(pageView.props.closesOnSwipeBack, true);
  assert.notEqual(pageView.props.reopensOnSwipeForward, true);
  assert.equal(pageView.props.onSwipedPastHistory, undefined);
});

test("FloatingBar replaces the New Tab button with a Back button that expands to Back and Forward when canGoForward is true", () => {
  const react = createReactStub();
  const PressInPlace = Symbol("PressInPlace");
  const GestureDetector = Symbol("GestureDetector");
  const View = Symbol("View");
  const AnimatedView = Symbol("AnimatedView");
  const BarGlass = Symbol("BarGlass");
  const SymbolIcon = Symbol("Symbol");
  const Stub = (name: string) => Symbol(name);
  const chainable = () => {
    const gesture: Record<string, unknown> = {};
    for (const method of ["withTestId", "enabled", "shouldCancelWhenOutside", "onTouchesDown", "onTouchesUp", "onTouchesCancelled", "onFinalize", "minDuration", "maxDuration", "maxDistance", "onStart", "onBegin", "onEnd"]) {
      gesture[method] = () => gesture;
    }
    return gesture;
  };
  const mod = loadTsx(FLOATING_BAR_PATH, {
    react,
    "react-native": { Platform: { OS: "ios" }, Pressable: Symbol("Pressable"), StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} }, View },
    "react-native-reanimated": {
      __esModule: true,
      default: { View: AnimatedView },
      runOnJS: (fn: unknown) => fn,
      useAnimatedProps: () => ({}),
      useAnimatedStyle: (factory: () => Record<string, unknown>) => factory(),
      useSharedValue: <T,>(initial: T) => ({ value: initial }),
      withSpring: <T,>(value: T) => value,
      withTiming: <T,>(value: T) => value,
    },
    "react-native-gesture-handler": { Gesture: { Manual: chainable, LongPress: chainable, Tap: chainable, Race: chainable }, GestureDetector },
    "../../state/search/store": { searchState: () => ({ open: false }) },
    "../../platform/lab": { markShownFrame: () => undefined },
    "../../state/browse/tabSwitch": { tabSwitchCuts: () => false },
    "../../state/browse/deckPull": { pageBarPreviewShown: { value: 0 }, barReturnedToPage: () => undefined, deckPull: { cut: { value: false }, warm: { value: false }, barBack: { value: 0 }, shrink: { value: 0 }, stage: { value: 0 } } },
    "../../state/browse/store": { canCutDeckFromTap: () => false, cutDeckFromTabsTap: () => undefined, tabsPressedOnPhone: (_p: number, run: () => void) => run(), useBrowse: { getState: () => ({ surface: "browsing" }) } },
    "../../state/browse/deckTurn": { deckTurn: { phone: { value: 0 } } },
    "../ui/coverFocus": { focusForScreenReader: () => () => undefined },
    "../../state/search/standbyReveal": { IDLE_PLUS_TOUCH: {}, isTouchRelease: () => false, NO_EARLY_REVEAL: {}, plusTouchDown: (t: unknown) => t, plusTouchUp: (t: unknown) => ({ touch: t, accepted: false }), pressWithReveal: (_r: unknown, run: () => void) => run(), revealStandbyOnPress: () => ({}), useStandbyLayout: () => ({}) },
    "../../state/tabs/store": { currentTabs: () => ({ selectedId: "t1" }) },
    "./barReturn": {
      useBarReturn: () => ({
        ids: { anchor: "a", face: "f", plusAnchor: "p", plusFace: "pf" },
        centreShown: true,
        sidesShown: true,
        plusShown: true,
        centreGlass: { shown: true, shownMs: 0 },
        sidesGlass: { shown: true, shownMs: 0 },
        plusGlass: { shown: true, shownMs: 0 },
        centreGlyphs: {},
        leadingGlyphs: {},
        trailingGlyphs: {},
        leading: {},
        trailing: {},
      }),
    },
    "./PlusSurface": { PlusSurface: Stub("PlusSurface"), usePlusSystemGlass: () => false },
    "./AddressFace": { AddressFace: Stub("AddressFace"), AddressLeaf: Stub("AddressLeaf"), DestinationFallbackLeaf: Stub("DestinationFallbackLeaf") },
    "./DownloadIndicator": { DownloadIndicator: Stub("DownloadIndicator") },
    "../../state/browse/destination": { destination: { id: { value: "" } }, destinationAddresses: { value: {} }, destinationLeafShows: () => false, destinationStandsIn: () => false },
    "../ui/UiFrameMark": { UiFrameMark: Stub("UiFrameMark"), uiFrameMarkStyle: {} },
    "./NotSecureLock": { NotSecureLock: Stub("NotSecureLock") },
    "../../state/app/haptics": { haptics: { barPress: () => undefined } },
    "./tabsMenu": { TabsMenuTrigger: Stub("TabsMenuTrigger") },
    "./addressMenu": { AddressMenuTrigger: Stub("AddressMenuTrigger"), BrowsingPlusMenuTrigger: Stub("BrowsingPlusMenuTrigger") },
    "../../state/search/omnibox": { display: () => ({ host: "example.com" }) },
    "../ui": {
      BarPlusGlyph: Stub("BarPlusGlyph"),
      capsule: (n: number) => n / 2,
      chromeLayout: { barCastsShadow: true, barSideInset: 16 },
      floatingBarLayout: { control: 48, gap: 10, glyph: 19, menuSymbol: 18, siteIcon: 14, addressSpacing: 8, addressLead: 14 },
      LoadWash: Stub("LoadWash"),
      PlateInk: ({ children }: { children: (plate: Record<string, unknown>) => unknown }) => children({ chrome: { foreground: "#000", notSecure: "#c00" }, roles: { foregroundTertiary: "#999" } }),
      PressInPlace,
      Symbol: SymbolIcon,
      tabsMotion: { barCollapse: {}, barCollapseReduced: 150 },
      useReduceMotion: () => false,
      useWashTint: () => "rgba(0,0,0,0.08)",
    },
    "./barWords": { newTabLabel: () => "New Tab" },
    "./pageMenuOpener": { openPageMenuFrom: () => undefined },
    "../ui/IncognitoSpecs": { privateMark: {} },
    "../ui/PressInPlace": { PressedGlyph: ({ children }: { children: unknown }) => children, usePressTouch: () => ({ held: { value: 0 }, touch: {} }) },
    "../ui/motion": { glassFadeMs: 180 },
    "./HostPill": { useFoldGlyphs: () => ({}) },
    "../../state/search/searchTiming": { useGlassTrace: () => undefined },
    "./BottomBar": { TabStack: Stub("TabStack") },
    "../ui/FabricCatchUp": { FabricCatchUp: Stub("FabricCatchUp") },
    "../../state/browse/hooks": { useDeckOwnsBar: () => false, usePageInsecure: () => false },
    "../../lib/addressSecurity": { pageIsInsecure: () => false },
    "../../state/page/hooks": { usePageBusy: () => false },
    "./PagePull": { PullGhost: Stub("PullGhost"), PullGlyphs: ({ children }: { children: unknown }) => children },
    "../tabs/DeckBarGlyphs": { DeckLeadingGlyph: Stub("DeckLeadingGlyph"), PlusGlyph: Stub("PlusGlyph"), SearchTabsGlyph: Stub("SearchTabsGlyph"), SearchTabsGlyphs: Stub("SearchTabsGlyphs") },
    "../../lib/bottomBarSpan": { DUO_PLUS_ABOVE: 54 },
    "../../lib/barNavLayout": barNavLayout,
    "../../lib/sharedWords": { pageWords: { untitledTab: "Untitled" } },
    "./BarGlass": { BarGlass, barMergeTravel: () => 0, useBarSystemGlass: () => false, usePlusTint: () => ({ glass: null }) },
  });

  const FloatingBar = mod.FloatingBar as (p: Record<string, unknown>) => unknown;
  const FloatingNavButton = mod.FloatingNavButton as ((p: Record<string, unknown>) => unknown) | undefined;
  assert.equal(typeof FloatingNavButton, "function", "FloatingNavButton must be exported");

  let backCalls = 0;
  let forwardCalls = 0;
  const addressGesture = { __tag: "addressSwipe" };

  const collapsedBar = FloatingBar({
    tab: sampleTab,
    order: [sampleTab],
    roles: {},
    dark: false,
    canGoBack: true,
    canGoForward: false,
    addressGesture,
    onTabs: () => undefined,
    onTabsMenu: () => undefined,
    onStep: () => undefined,
    onAddress: () => undefined,
    onBack: () => { backCalls++; },
    onForward: () => { forwardCalls++; },
    onMore: () => undefined,
  });

  assert.equal(findElements(collapsedBar, (el) => el.props.testID === "floatingBarPlus").length, 0);
  const navNode = findElements(collapsedBar, (el) => el.props.testID === "floatingBarNav")[0];
  assert.ok(navNode, "FloatingBar renders floatingBarNav in the trailing slot");

  const addressDetectors = findElements(collapsedBar, (el) => el.type === GestureDetector && el.props.gesture === addressGesture);
  assert.equal(addressDetectors.length, 1, "addressGesture attaches to the address capsule");
  assert.ok(findElements(addressDetectors[0], (el) => el.props.testID === "floatingBarAddressVisual").length === 1);

  const collapsedNav = expandComponents(
    FloatingNavButton!({
      tab: sampleTab,
      dark: false,
      testID: "floatingBarNav",
      canGoBack: true,
      canGoForward: false,
      onBack: () => { backCalls++; },
      onForward: () => { forwardCalls++; },
    }),
  );
  const collapsedSlot = findElements(collapsedNav, (el) => el.props.testID === "floatingBarNavSlot")[0]!;
  assert.equal(flattenStyle(collapsedSlot.props.style).width, 48);
  const collapsedForwardSlot = findElements(collapsedNav, (el) => el.props.testID === "floatingBarNavForwardSlot")[0]!;
  assert.equal(collapsedForwardSlot.props.pointerEvents, "none");
  assert.equal(collapsedForwardSlot.props.accessibilityElementsHidden, true);
  assert.equal(flattenStyle(collapsedForwardSlot.props.style).width, 0);
  const collapsedButtons = findElements(collapsedNav, (el) => el.type === PressInPlace);
  const backButton = collapsedButtons.find((el) => el.props.label === "Back")!;
  assert.equal(backButton.props.disabled, false);
  (backButton.props.onPress as () => void)();
  assert.equal(backCalls, 1);

  const expandedNav = expandComponents(
    FloatingNavButton!({
      tab: sampleTab,
      dark: false,
      testID: "floatingBarNav",
      canGoBack: true,
      canGoForward: true,
      onBack: () => { backCalls++; },
      onForward: () => { forwardCalls++; },
    }),
  );
  const expandedSlot = findElements(expandedNav, (el) => el.props.testID === "floatingBarNavSlot")[0]!;
  assert.equal(flattenStyle(expandedSlot.props.style).width, 88);
  const expandedForwardSlot = findElements(expandedNav, (el) => el.props.testID === "floatingBarNavForwardSlot")[0]!;
  assert.equal(expandedForwardSlot.props.pointerEvents, "box-none");
  assert.equal(expandedForwardSlot.props.accessibilityElementsHidden, false);
  assert.equal(flattenStyle(expandedForwardSlot.props.style).width, 44);
  const forwardButton = findElements(expandedNav, (el) => el.type === PressInPlace).find((el) => el.props.label === "Forward")!;
  assert.equal(forwardButton.props.disabled, false);
  (forwardButton.props.onPress as () => void)();
  assert.equal(forwardCalls, 1);
});

test("BrowsingScreen scopes tab switching pager.gesture to the address bar instead of the full bottom bar", () => {
  const react = createReactStub();
  const View = Symbol("View");
  const AnimatedView = Symbol("AnimatedView");
  const GestureDetector = Symbol("GestureDetector");
  const FloatingBar = Symbol("FloatingBar");
  const pagerGesture = { __tag: "tabPager" };
  let raced = 0;
  const makeGesture = () => {
    const gesture: Record<string, unknown> = { __tag: "pan" };
    for (const method of ["withTestId", "enabled", "activeOffsetY", "failOffsetY", "failOffsetX", "onBegin", "onStart", "onUpdate", "onFinalize"]) {
      gesture[method] = () => gesture;
    }
    return gesture;
  };
  const pagesState = { fullscreen: {}, navigation: { t1: { canGoBack: true, canGoForward: true } }, tones: {}, lastTones: {}, heldTones: {} };
  const browseState = { surface: "browsing", arriving: null, covered: null, arrivalCover: null };
  const destinationState = { cards: [], arriving: null, prepared: null, cover: null, cardWidth: null, spent: {} };

  const mod = loadTsx(BROWSING_SCREEN_PATH, {
    react,
    "react-native": { Platform: { OS: "ios" }, StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} }, useWindowDimensions: () => ({ width: 393, height: 852 }), View },
    "react-native-gesture-handler": {
      Gesture: {
        Race: () => {
          raced++;
          return { __tag: "raced" };
        },
        Pan: makeGesture,
      },
      GestureDetector,
    },
    "react-native-reanimated": {
      __esModule: true,
      default: { View: AnimatedView },
      runOnJS: (fn: unknown) => fn,
      useAnimatedProps: () => ({}),
      useAnimatedStyle: () => ({}),
      useSharedValue: (value: unknown) => ({ value }),
      withSpring: (value: unknown) => value,
      withTiming: (value: unknown) => value,
    },
    "react-native-safe-area-context": { useSafeAreaInsets: () => ({ top: 59, bottom: 34, left: 0, right: 0 }) },
    "../../state/app/launchFlags": { probes: () => false },
    "../../state/app/interactionPerf": { countRender: () => undefined },
    "../../lib/addressSecurity": addressSecurity,
    "../../lib/barCollapse": barCollapse,
    "../../lib/pagerPhysics": { neighbours: () => ({ left: "t2", right: "t3" }), PAGER: { minimumDistance: 8 } },
    "../../state/app/systemBars": { SystemBarsFor: Symbol("SystemBarsFor") },
    "../../state/toasts/store": { notePageBar: () => undefined, notePageBarDark: () => undefined },
    "../../state/browse/hooks": {
      useNavigation: (id: string, select: (n: { canGoBack: boolean; canGoForward: boolean } | null) => unknown) => select(id === "t1" ? { canGoBack: true, canGoForward: true } : null),
      usePageTone: () => null,
    },
    "../../state/browse/deckPull": {
      armDeckPull: () => undefined,
      beginDeckPull: () => false,
      deckCutOwns: () => false,
      deckLivePreview: { value: null },
      deckPull: { warm: { value: false }, primed: { value: false } },
      disarmDeckPull: () => undefined,
      liveDeckPreview: () => null,
      pageBarPreviewShown: { value: 0 },
      pageBarShown: { value: 1 },
      pageBodyShown: { value: 1 },
      previewPageBar: () => undefined,
      releaseDeckPull: () => undefined,
      trackDeckPull: () => undefined,
      usePageBarPreview: () => null,
    },
    "../../state/browse/deckTurn": { deckLive: { value: 0 } },
    "../../state/browse/deckHold": { refreshHiddenDeck: () => undefined },
    "../../state/page/actions": { closePageMenu: () => undefined, editPageQuery: () => undefined, openDockedSiteSettings: () => undefined, openPageMenu: () => undefined },
    "../../state/page/hooks": { useDrawnMenuOpen: () => false, useFindOpen: () => false, useMenuDocked: () => false, usePressOpen: () => false, useReaderTabId: () => null },
    "../../state/browse/store": {
      ARRIVAL_COVER_ID: "arrival",
      arriveAtNeighbour: () => undefined,
      holdBarAction: () => undefined,
      takeCommittedBarAction: () => null,
      captureCurrentCover: () => undefined,
      deckPullBegan: () => undefined,
      deckPullReleased: () => undefined,
      deckPullSettled: () => undefined,
      newTab: () => undefined,
      newTabFromPlus: () => undefined,
      pageLaidOut: () => undefined,
      pageLayoutLeft: () => undefined,
      showDeck: () => undefined,
      swipeOrder: () => ["t2", "t1", "t3"],
      swipeToNeighbour: () => undefined,
      switchToNeighbour: () => undefined,
      useBrowse: (selector: (s: typeof browseState) => unknown) => selector(browseState),
    },
    "../../state/search/hooks": { useSearchCoversTone: () => false, useSearchFromDockedMenu: () => false, useSearchOpen: () => false },
    "../../state/pages/store": {
      pageHandle: () => ({ goBack: () => undefined, goForward: () => undefined }),
      shownPageTone: () => null,
      usePages: Object.assign((selector: (s: typeof pagesState) => unknown) => selector(pagesState), { getState: () => pagesState }),
    },
    "../../state/search/stageBar": { reportBarPill: () => undefined },
    "../../platform/searchStage": { searchStageIsNative: () => false },
    "../../state/settings/hooks": { usePreferences: () => false },
    "../../state/browse/tabMenus": { closeFrontTab: () => undefined, menuOpenedHaptic: () => undefined, recentTabs: () => [], switchToTab: () => undefined, tabTitle: () => "Example" },
    "../../state/tabs/hooks": { useBarOrder: () => [sampleTab], useChromeTab: () => sampleTab, useIncognito: () => false, useSwipeIds: () => ["t2", "t1", "t3"], useTabWhile: (id: string, active: boolean) => (active && id ? { ...sampleTab, id } : null) },
    "../../state/tabs/store": { currentTabs: () => ({ selectedId: "t1" }), useTabs: () => [sampleTab] },
    "zustand/react/shallow": { useShallow: (fn: unknown) => fn },
    "../../state/tabs/tabsState": { findTab: () => sampleTab },
    "../../state/browse/tabSwitch": { tabSwitchCuts: () => true },
    "../../state/telemetry/telemetry": { countUsage: () => undefined },
    "../ui": {
      barCenterFromBottom: () => 56,
      barHeight: () => 75,
      browseLayout: { barSideInset: 16, pageOverlap: 8, barSwipeUp: 22, barCollapseTravel: 75, hitTarget: 44 },
      chromeLayout: { barSideInset: 16 },
      isDarkColor: () => false,
      Menu: Symbol("Menu"),
      Shade: Symbol("Shade"),
      rolesFor: () => ({}),
      space: { xs: 4, l: 16 },
      tabsInk: { pagerBlack: "#000", barShadeOnDark: "#000", barShadeOnLight: "#fff" },
      tabsLayout: { menuWidth: 240 },
      tabsMotion: { barTone: 180, barCollapseReduced: 120, barCollapse: {} },
      floatingBarLayout: { control: 48 },
      GlassBehind: Symbol("GlassBehind"),
      GlassBranch: Symbol("GlassBranch"),
      GlassSource: Symbol("GlassSource"),
      PAGE_FROST: "page",
      usesGlass: () => true,
      pageReportsDrawn: () => true,
      useDesign: () => "redesigned",
      usePageUnderBars: () => true,
      usePageSoftScrollEdges: () => true,
      usePresence: () => ({ mounted: false, hidden: () => undefined }),
      usePageTheme: () => ({ canvas: "#fff", pageSurface: "#fff" }),
      useTheme: () => ({ dark: false, canvas: "#fff" }),
      useReduceMotion: () => false,
    },
    "../ui/Overlay": { useDrawnOverlay: () => false },
    "./BottomBar": { BottomBar: Symbol("BottomBar") },
    "./BarGlass": { BarGlassGroup: ({ children }: { children?: unknown }) => children },
    "./FloatingBar": { barAddress: () => ({ host: "example.com", isPrivate: false, insecure: false }), FloatingBar, spokenAddress: () => "example.com" },
    "./MaterialPageBar": { MaterialBarBand: Symbol("MaterialBarBand") },
    "../ui/materialTokens": { materialBarPill: { height: 40, shadowRoom: 8 }, materialBottomBar: { inset: 8, edge: 16 } },
    "./PersistentMaterialBar": { MaterialBarPill: Symbol("MaterialBarPill"), useMaterialBarFold: () => ({}), useMaterialBarRegistration: () => false, useMaterialPillFold: () => ({}) },
    "../ui/materialTheme": { useMaterialTheme: () => ({ scheme: {} }) },
    "./HostPill": { HostPill: Symbol("HostPill"), pillHoldAsked: () => false, pillSampleHold: () => null, useBarFold: () => ({ progress: { value: 0 }, bar: {}, pill: {}, pillGlass: {}, pillContent: {}, barLook: {}, attached: { bar: true, pill: false } }) },
    "./hostPillTokens": { hostPillLayout: { height: 40 } },
    "./FindBar": { FindBar: Symbol("FindBar") },
    "./MaterialFindBar": { MaterialFindBar: Symbol("MaterialFindBar") },
    "./PageMenu": { PageMenu: Symbol("PageMenu"), usesWarmPageMenu: () => false, WarmPageMenuHost: Symbol("WarmPageMenuHost") },
    "./pageMenuTone": { usePageMenuTone: () => ({ paused: false, changed: undefined }) },
    "./SystemPageMenu": { SystemPageMenuHost: Symbol("SystemPageMenuHost"), usesSystemPageMenu: () => true },
    "./PageRequests": { PageRequestHost: Symbol("PageRequestHost"), PressMenu: Symbol("PressMenu") },
    "./pageParked": { usePageParked: () => false },
    "./ReaderView": { ReaderView: Symbol("ReaderView"), useBrowsingReader: () => ({ shown: null, closing: false, onHidden: undefined, coversTone: false }) },
    "./PageFailureView": { PageFailureView: Symbol("PageFailureView") },
    "./PageCover": { DestinationFace: Symbol("DestinationFace"), PageCover: Symbol("PageCover") },
    "../../state/browse/destination": {
      barFencedForDestination: () => false,
      destination: { id: { value: "" }, cover: { value: null } },
      destinationAddresses: { value: {} },
      destinationFaceIds: () => [],
      destinationFaceKey: (id: string) => id,
      destinationHeldFill: () => null,
      destinationHeldUntil: () => null,
      destinationLiftPending: () => false,
      dropPreparedDestination: () => undefined,
      publishDestinationAddresses: () => undefined,
      releaseDestination: () => undefined,
      routeBarToDestination: () => false,
      useDestination: Object.assign((selector: (s: typeof destinationState) => unknown) => selector(destinationState), { getState: () => destinationState }),
      useDestinationFaces: (selector: (s: typeof destinationState) => unknown) => selector(destinationState),
    },
    "../ui/LookViews": { HeldFrostSource: Symbol("HeldFrostSource") },
    "./PageSurface": { PageSurface: Symbol("PageSurface") },
    "./PagePull": { PagePull: Symbol("PagePull"), PullBlocker: Symbol("PullBlocker"), usePageTouch: () => ({}), usePullBarShift: () => ({}) },
    "../../lib/deckGeometry": { redesignedBarCenterFromBottom: () => 56 },
    "./DemoMotion": { useDemoMotion: () => undefined },
    "./TabPager": {
      PagerAhead: Symbol("PagerAhead"),
      PagerBackdrop: Symbol("PagerBackdrop"),
      PagerNeighbour: Symbol("PagerNeighbour"),
      useTabPager: () => ({
        offset: { value: 0 },
        from: { value: "t1" },
        landed: { value: "" },
        cursor: { value: "t1" },
        active: { value: 0 },
        gesture: pagerGesture,
        outgoing: {},
        outgoingCorner: {},
        dim: {},
        validates: () => true,
        landedTarget: () => null,
        landedScope: () => "",
      }),
    },
    "./tabSwipeHint": { TabSwipeHint: Symbol("TabSwipeHint") },
    "./PageProgressLine": { PageProgressLine: Symbol("PageProgressLine") },
    "./barLoadWash": { useBarLoadWash: () => null },
    "../../platform/lab": { labTrace: () => undefined },
    "../../lib/pageTone": { pageBarDark: () => false, shownTone: (tone: unknown) => tone },
    "../../lib/bottomBarSpan": { barSwipeSpan: () => 393, besideStrip: () => ({}), bottomBarLayout: () => ({ span: { left: 16, right: 16 }, strip: null }), DUO_BAR: { button: 48 }, duoSqueeze: () => null, incognitoInHeader: () => false },
    "../../state/sync/hooks": { useSyncEnabled: () => false },
    "../../state/app/screenLayout": { useScreenLayout: () => null },
    "../../state/media/store": { noteBarFold: () => undefined, useMiniPlayerBeside: () => false },
    "../media/miniPlayerTokens": { MINI_PLAYER_BESIDE: { width: 120, gap: 8 } },
  });

  const BrowsingScreen = mod.BrowsingScreen as (p: { tabId: string }) => unknown;
  const tree = expandComponents(BrowsingScreen({ tabId: "t1" }));
  assert.equal(raced, 0, "pageBar should not race pager.gesture across the entire bar width");
  const floatingBar = findElements(tree, (el) => el.type === FloatingBar)[0]!;
  assert.equal(floatingBar.props.addressGesture, pagerGesture);
  assert.equal(floatingBar.props.canGoBack, true);
  assert.equal(floatingBar.props.canGoForward, true);
});

test("MaterialBottomBar replaces New Tab with Back and expands to show Forward when canGoForward is true", () => {
  const react = createReactStub();
  const MaterialIconButton = Symbol("MaterialIconButton");
  const GestureDetector = Symbol("GestureDetector");
  const Pressable = Symbol("Pressable");
  const View = Symbol("View");
  const Text = Symbol("Text");
  const TextInput = Symbol("TextInput");
  const Stub = (name: string) => Symbol(name);
  const mod = loadTsx(MATERIAL_BAR_PATH, {
    react,
    "react-native": { StyleSheet: { create: <T,>(s: T) => s }, Text, TextInput, View },
    "react-native-gesture-handler": { GestureDetector },
    "./GesturePressable": { GesturePressable: Pressable },
    "react-native-reanimated": { __esModule: true, default: { View } },
    "../../lib/color": { withAlpha: (c: string) => c },
    "../../state/browse/hooks": { usePageInsecure: () => false },
    "../../state/browse/store": { newTab: () => undefined, switchDeckIncognito: () => undefined },
    "../../state/browse/tabMenus": { menuOpenedHaptic: () => undefined },
    "../browsing/FloatingBar": { barAddress: () => ({ host: "example.com", isPrivate: false, insecure: false, iconUrl: null, pageUrl: "https://example.com" }), spokenAddress: () => "example.com" },
    "../browsing/NotSecureLock": { NotSecureLock: Stub("NotSecureLock") },
    "../browsing/DownloadIndicator": { DownloadIndicator: Stub("DownloadIndicator") },
    "../browsing/pageMenuOpener": { openPageMenuFrom: () => undefined },
    "../browsing/tabsMenu": { TabsMenuTrigger: ({ children }: { children: (h: Record<string, unknown>) => unknown }) => children({ screenReaderActions: [] }) },
    "../browsing/addressMenu": {
      AddressMenuTrigger: ({ children }: { children: (h: Record<string, unknown>) => unknown }) => children({ screenReaderActions: [] }),
      BrowsingPlusMenuTrigger: ({ children }: { children: (h: Record<string, unknown>) => unknown }) => children({}),
    },
    "../tabs/ChromeButtons": { plusMenuItems: () => [] },
    "../tabs/MaterialDeckLayout": { MATERIAL_DECK: { keyboardGap: 8 } },
    "./index": { Favicon: Stub("Favicon"), screenReaderActions: () => ({}), Symbol: Stub("Symbol") },
    "./LoadWash": { LoadWash: Stub("LoadWash"), materialWashTint: () => "#000" },
    "./IncognitoEyes": { IncognitoEyes: Stub("IncognitoEyes") },
    "./MaterialIconButton": { MaterialIconButton },
    "./MenuTrigger": { MenuTrigger: Stub("MenuTrigger") },
    "./MaterialSurfaces": { useMaterialRipple: () => ({}) },
    "./materialTokens": { materialBottomBar: { gap: 4, pad: 8, height: 64, field: 48 }, materialShape: { full: 9999, extraSmall: 4 }, materialSize: { touchTarget: 48, icon: 24 }, materialType: { labelSmall: {}, bodyLarge: {} } },
    "../../lib/sharedWords": { actionWords: { newTab: "New Tab", newIncognitoTab: "New Incognito Tab", clearText: "Clear" }, incognitoWords: { closeIncognitoTabs: "Close Incognito Tabs" } },
  });

  const MaterialBottomBar = mod.MaterialBottomBar as (p: Record<string, unknown>) => unknown;
  const addressGesture = { __tag: "materialAddressSwipe" };
  const baseProps = {
    isTabOverview: false,
    scheme: { surfaceContainer: "#fff", surfaceContainerHigh: "#eee", onSurface: "#000", onSurfaceVariant: "#666", error: "#c00", primary: "#00f", secondary: "#00f" },
    tab: sampleTab,
    order: [sampleTab],
    canGoBack: true,
    canGoForward: false,
    addressGesture,
    onTabs: () => undefined,
    onTabsMenu: () => undefined,
    onStep: () => undefined,
    onAddress: () => undefined,
    onBack: () => undefined,
    onForward: () => undefined,
    onMore: () => undefined,
    onSiteSettings: () => undefined,
  };

  const single = expandComponents(MaterialBottomBar(baseProps));
  assert.equal(findElements(single, (el) => el.props.testID === "materialBarPlus").length, 0);
  assert.equal(findElements(single, (el) => el.props.testID === "materialBarBack").length, 1);
  assert.equal(findElements(single, (el) => el.props.testID === "materialBarForward").length, 0);
  const detector = findElements(single, (el) => el.type === GestureDetector && el.props.gesture === addressGesture);
  assert.equal(detector.length, 1);

  const both = expandComponents(MaterialBottomBar({ ...baseProps, canGoForward: true }));
  assert.equal(findElements(both, (el) => el.props.testID === "materialBarBack").length, 1);
  assert.equal(findElements(both, (el) => el.props.testID === "materialBarForward").length, 1);
});

test("barNavLayout computes circular collapsed width, two-button expanded width, and clamped progress interpolation", () => {
  assert.equal(barNavLayout.navSlotWidth(48), 44);
  assert.equal(barNavLayout.navSlotWidth(44), 44);
  assert.equal(barNavLayout.navSlotWidth(52), 48);
  assert.equal(barNavLayout.navExpandedWidth(48), 88);
  assert.equal(barNavLayout.navControlWidth(48, 0), 48);
  assert.equal(barNavLayout.navControlWidth(48, 0.5), 68);
  assert.equal(barNavLayout.navControlWidth(48, 1), 88);
  assert.equal(barNavLayout.navControlWidth(48, -0.5), 48);
  assert.equal(barNavLayout.navControlWidth(48, 1.5), 88);
  assert.equal(barNavLayout.navForwardWidth(48, 0), 0);
  assert.equal(barNavLayout.navForwardWidth(48, 0.5), 22);
  assert.equal(barNavLayout.navForwardWidth(48, 1), 44);
  assert.equal(barNavLayout.navForwardWidth(48, -1), 0);
  assert.equal(barNavLayout.navForwardWidth(48, 2), 44);
});

test("FloatingNavButton disables Back when canGoBack is false while still expanding for Forward, and respects expands=false", () => {
  const react = createReactStub();
  const PressInPlace = Symbol("PressInPlace");
  const View = Symbol("View");
  const AnimatedView = Symbol("AnimatedView");
  const BarGlass = Symbol("BarGlass");
  const SymbolIcon = Symbol("Symbol");
  const Stub = (name: string) => Symbol(name);
  const chainable = () => {
    const gesture: Record<string, unknown> = {};
    for (const method of ["withTestId", "enabled", "shouldCancelWhenOutside", "onTouchesDown", "onTouchesUp", "onTouchesCancelled", "onFinalize", "minDuration", "maxDuration", "maxDistance", "onStart", "onBegin", "onEnd"]) {
      gesture[method] = () => gesture;
    }
    return gesture;
  };
  const mod = loadTsx(FLOATING_BAR_PATH, {
    react,
    "react-native": { Platform: { OS: "ios" }, Pressable: Symbol("Pressable"), StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} }, View },
    "react-native-reanimated": {
      __esModule: true,
      default: { View: AnimatedView },
      runOnJS: (fn: unknown) => fn,
      useAnimatedProps: () => ({}),
      useAnimatedStyle: (factory: () => Record<string, unknown>) => factory(),
      useSharedValue: <T,>(initial: T) => ({ value: initial }),
      withSpring: <T,>(value: T) => value,
      withTiming: <T,>(value: T) => value,
    },
    "react-native-gesture-handler": { Gesture: { Manual: chainable, LongPress: chainable, Tap: chainable, Race: chainable }, GestureDetector: Stub("GestureDetector") },
    "../../state/search/store": { searchState: () => ({ open: false }) },
    "../../platform/lab": { markShownFrame: () => undefined },
    "../../state/browse/tabSwitch": { tabSwitchCuts: () => false },
    "../../state/browse/deckPull": { pageBarPreviewShown: { value: 0 }, barReturnedToPage: () => undefined, deckPull: { cut: { value: false }, warm: { value: false }, barBack: { value: 0 }, shrink: { value: 0 }, stage: { value: 0 } } },
    "../../state/browse/store": { canCutDeckFromTap: () => false, cutDeckFromTabsTap: () => undefined, tabsPressedOnPhone: (_p: number, run: () => void) => run(), useBrowse: { getState: () => ({ surface: "browsing" }) } },
    "../../state/browse/deckTurn": { deckTurn: { phone: { value: 0 } } },
    "../ui/coverFocus": { focusForScreenReader: () => () => undefined },
    "../../state/search/standbyReveal": { isTouchRelease: () => false },
    "../../state/tabs/store": { currentTabs: () => ({ selectedId: "t1" }) },
    "./barReturn": { useBarReturn: () => ({}) },
    "./AddressFace": { AddressFace: Stub("AddressFace"), AddressLeaf: Stub("AddressLeaf"), DestinationFallbackLeaf: Stub("DestinationFallbackLeaf") },
    "./DownloadIndicator": { DownloadIndicator: Stub("DownloadIndicator") },
    "../../state/browse/destination": { destination: { id: { value: "" } }, destinationAddresses: { value: {} }, destinationLeafShows: () => false, destinationStandsIn: () => false },
    "../ui/UiFrameMark": { UiFrameMark: Stub("UiFrameMark"), uiFrameMarkStyle: {} },
    "./NotSecureLock": { NotSecureLock: Stub("NotSecureLock") },
    "../../state/app/haptics": { haptics: { barPress: () => undefined } },
    "./tabsMenu": { TabsMenuTrigger: Stub("TabsMenuTrigger") },
    "./addressMenu": { AddressMenuTrigger: Stub("AddressMenuTrigger") },
    "../../state/search/omnibox": { display: () => ({ host: "example.com" }) },
    "../ui": {
      capsule: (n: number) => n / 2,
      chromeLayout: { barCastsShadow: true, barSideInset: 16 },
      floatingBarLayout: { control: 48, gap: 10, glyph: 19, menuSymbol: 18, siteIcon: 14, addressSpacing: 8, addressLead: 14 },
      LoadWash: Stub("LoadWash"),
      PlateInk: ({ children }: { children: (plate: Record<string, unknown>) => unknown }) => children({ chrome: { foreground: "#000", notSecure: "#c00" }, roles: { foregroundTertiary: "#999" } }),
      PressInPlace,
      Symbol: SymbolIcon,
      tabsMotion: { barCollapse: {}, barCollapseReduced: 150 },
      useReduceMotion: () => false,
      useWashTint: () => "rgba(0,0,0,0.08)",
    },
    "./pageMenuOpener": { openPageMenuFrom: () => undefined },
    "../ui/IncognitoSpecs": { privateMark: {} },
    "../ui/PressInPlace": { PressedGlyph: ({ children }: { children: unknown }) => children },
    "../ui/motion": { glassFadeMs: 180 },
    "./HostPill": { useFoldGlyphs: () => ({}) },
    "../../state/search/searchTiming": { useGlassTrace: () => undefined },
    "./BottomBar": { TabStack: Stub("TabStack") },
    "../ui/FabricCatchUp": { FabricCatchUp: Stub("FabricCatchUp") },
    "../../state/browse/hooks": { useDeckOwnsBar: () => false, usePageInsecure: () => false },
    "../../lib/addressSecurity": { pageIsInsecure: () => false },
    "../../state/page/hooks": { usePageBusy: () => false },
    "./PagePull": { PullGhost: Stub("PullGhost"), PullGlyphs: ({ children }: { children: unknown }) => children },
    "../tabs/DeckBarGlyphs": { DeckLeadingGlyph: Stub("DeckLeadingGlyph"), PlusGlyph: Stub("PlusGlyph"), SearchTabsGlyph: Stub("SearchTabsGlyph"), SearchTabsGlyphs: Stub("SearchTabsGlyphs") },
    "../../lib/bottomBarSpan": { DUO_PLUS_ABOVE: 54 },
    "../../lib/barNavLayout": barNavLayout,
    "../../lib/sharedWords": { pageWords: { untitledTab: "Untitled" } },
    "./BarGlass": { BarGlass, barMergeTravel: () => 0, useBarSystemGlass: () => false },
  });

  const FloatingNavButton = mod.FloatingNavButton as (p: Record<string, unknown>) => unknown;

  const forwardOnly = expandComponents(
    FloatingNavButton({
      tab: sampleTab,
      dark: false,
      testID: "floatingBarNav",
      canGoBack: false,
      canGoForward: true,
      onBack: () => undefined,
      onForward: () => undefined,
    }),
  );
  const slot = findElements(forwardOnly, (el) => el.props.testID === "floatingBarNavSlot")[0]!;
  assert.equal(flattenStyle(slot.props.style).width, 88);
  const buttons = findElements(forwardOnly, (el) => el.type === PressInPlace);
  const backButton = buttons.find((el) => el.props.label === "Back")!;
  const forwardButton = buttons.find((el) => el.props.label === "Forward")!;
  assert.equal(backButton.props.disabled, true);
  assert.equal(forwardButton.props.disabled, false);
  const backSymbol = findElements(backButton, (el) => el.type === SymbolIcon)[0]!;
  const forwardSymbol = findElements(forwardButton, (el) => el.type === SymbolIcon)[0]!;
  assert.equal(backSymbol.props.color, "#999");
  assert.equal(forwardSymbol.props.color, "#000");

  const compactStrip = expandComponents(
    FloatingNavButton({
      tab: sampleTab,
      dark: false,
      testID: "floatingBarNav",
      canGoBack: true,
      canGoForward: true,
      expands: false,
      onBack: () => undefined,
      onForward: () => undefined,
    }),
  );
  const compactSlot = findElements(compactStrip, (el) => el.props.testID === "floatingBarNavSlot")[0]!;
  assert.equal(flattenStyle(compactSlot.props.style).width, 48);
  const compactForward = findElements(compactStrip, (el) => el.props.testID === "floatingBarNavForwardSlot")[0]!;
  assert.equal(compactForward.props.pointerEvents, "none");
  assert.equal(compactForward.props.accessibilityElementsHidden, true);
});

