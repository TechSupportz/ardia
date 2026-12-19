import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";
import * as addressSecurity from "../../lib/addressSecurity.ts";
import * as barCollapse from "../../lib/barCollapse.ts";

const BROWSING_DIR = dirname(fileURLToPath(import.meta.url));
const TABS_DIR = resolve(BROWSING_DIR, "../tabs");
const BROWSING_SCREEN_PATH = resolve(BROWSING_DIR, "BrowsingScreen.tsx");
const PAGE_COVER_PATH = resolve(BROWSING_DIR, "PageCover.tsx");
const TAB_PAGER_PATH = resolve(BROWSING_DIR, "TabPager.tsx");
const TAB_GRID_PATH = resolve(TABS_DIR, "TabGrid.tsx");
const PAGES_STORE_PATH = resolve(BROWSING_DIR, "../../state/pages/store.ts");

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

function loadTsModule(filePath: string, mocks: Record<string, unknown>): Record<string, unknown> {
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

function findElements(node: unknown, predicate: (el: ElementNode) => boolean): ElementNode[] {
  const found: ElementNode[] = [];
  const visit = (cur: unknown) => {
    if (Array.isArray(cur)) {
      for (const item of cur) visit(item);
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

const sampleTab = {
  id: "t1",
  url: "https://example.com",
  title: "Example",
  isPrivate: false,
  snapshotFileName: "snap.jpg",
  themeColorHex: "#ffffff",
  faviconUrl: null,
};

function createStatefulReactStub() {
  const Fragment = Symbol("Fragment");
  const slots: unknown[] = [];
  const effects: { deps: unknown[] | undefined; cleanup?: (() => void) | void; run: () => (() => void) | void }[] = [];
  let cursor = 0;
  let pendingEffects: { index: number; deps: unknown[] | undefined; run: () => (() => void) | void }[] = [];

  const depsChanged = (prev: unknown[] | undefined, next: unknown[] | undefined) => {
    if (!prev || !next || prev.length !== next.length) return true;
    return prev.some((value, index) => !Object.is(value, next[index]));
  };

  const createElement = (type: unknown, props: Record<string, unknown> | null, ...children: unknown[]): ElementNode => ({
    type,
    props: {
      ...(props ?? {}),
      ...(children.length === 0 ? {} : { children: children.length === 1 ? children[0] : children }),
    },
  });

  const stub = {
    Fragment,
    createElement,
    memo: <T,>(component: T) => component,
    createContext: <T,>(value: T) => ({ current: value, Provider: Symbol("Provider") }),
    useContext: <T,>(ctx: { current: T }) => ctx.current,
    useState: <T,>(initial: T | (() => T)) => {
      const index = cursor++;
      if (!(index in slots)) slots[index] = typeof initial === "function" ? (initial as () => T)() : initial;
      const setState = (next: T | ((prev: T) => T)) => {
        slots[index] = typeof next === "function" ? (next as (prev: T) => T)(slots[index] as T) : next;
      };
      return [slots[index] as T, setState] as const;
    },
    useMemo: <T,>(factory: () => T, deps?: unknown[]) => {
      const index = cursor++;
      const prev = slots[index] as { value: T; deps?: unknown[] } | undefined;
      if (!prev || depsChanged(prev.deps, deps)) {
        const value = factory();
        slots[index] = { value, deps };
        return value;
      }
      return prev.value;
    },
    useCallback: <T,>(fn: T, deps?: unknown[]) => stub.useMemo(() => fn, deps),
    useRef: <T,>(current: T) => {
      const index = cursor++;
      if (!(index in slots)) slots[index] = { current };
      return slots[index] as { current: T };
    },
    useEffect: (run: () => (() => void) | void, deps?: unknown[]) => {
      const index = cursor++;
      pendingEffects.push({ index, deps, run });
    },
    useLayoutEffect: () => undefined,
  };

  const beginRender = () => {
    cursor = 0;
    pendingEffects = [];
  };

  const flushEffects = () => {
    for (const pending of pendingEffects) {
      const prev = effects[pending.index];
      if (!prev || depsChanged(prev.deps, pending.deps)) {
        if (typeof prev?.cleanup === "function") prev.cleanup();
        const cleanup = pending.run();
        effects[pending.index] = { deps: pending.deps, cleanup, run: pending.run };
      }
    }
    pendingEffects = [];
  };

  return { stub, beginRender, flushEffects };
}

function renderBrowsingScreen(opts: { os: "ios" | "android"; design: "redesigned" | "material" | "original"; underBar: boolean; softEdges: boolean; fullscreen?: boolean }) {
  const { stub: react, beginRender, flushEffects } = createStatefulReactStub();
  const View = Symbol("View");
  const AnimatedView = Symbol("AnimatedView");
  const PagerNeighbour = Symbol("PagerNeighbour");
  const PagerAhead = Symbol("PagerAhead");
  const DestinationFace = Symbol("DestinationFace");
  const PageSurface = Symbol("PageSurface");
  const rn = {
    Platform: { OS: opts.os },
    StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} },
    useWindowDimensions: () => ({ width: 393, height: 852 }),
    View,
  };
  let barSwipeEnabled: boolean | null = null;
  const makeGesture = () => {
    let testId: string | null = null;
    const gesture = {
      withTestId(id: string) {
        testId = id;
        return this;
      },
      enabled(on: boolean) {
        if (testId === "barSwipeUp") barSwipeEnabled = on;
        return this;
      },
      activeOffsetY() { return this; },
      failOffsetY() { return this; },
      failOffsetX() { return this; },
      onBegin() { return this; },
      onStart() { return this; },
      onUpdate() { return this; },
      onFinalize() { return this; },
    };
    return gesture;
  };
  const pageBarNotes: string[] = [];
  const pagesState: { fullscreen: Record<string, boolean>; navigation: Record<string, unknown>; tones: Record<string, unknown>; lastTones: Record<string, unknown>; heldTones: Record<string, unknown> } = {
    fullscreen: opts.fullscreen ? { t1: true } : {},
    navigation: {},
    tones: {},
    lastTones: {},
    heldTones: {},
  };
  const browseState = { surface: "browsing", arriving: null, covered: null, arrivalCover: null };
  const destinationState = { cards: [{ id: "t2", index: 1 }], arriving: null, prepared: null, cover: null, cardWidth: null, spent: {} };
  const mod = loadTsModule(BROWSING_SCREEN_PATH, {
    react,
    "react-native": rn,
    "react-native-gesture-handler": { Gesture: { Race: () => ({}), Pan: () => makeGesture() }, GestureDetector: Symbol("GestureDetector") },
    "react-native-reanimated": {
      __esModule: true,
      default: { View: AnimatedView },
      runOnJS: (fn: unknown) => fn,
      useAnimatedProps: () => ({}),
      useAnimatedStyle: (factory: () => Record<string, unknown>) => ({ __readAnimatedStyle: factory }),
      useSharedValue: (value: unknown) => {
        const ref = react.useRef<{ value: unknown } | null>(null);
        ref.current ??= { value };
        return ref.current;
      },
      withSpring: (value: unknown) => value,
      withTiming: (value: unknown) => value,
    },
    "react-native-safe-area-context": { useSafeAreaInsets: () => ({ top: 59, bottom: 34, left: 0, right: 0 }) },
    "../../state/app/launchFlags": { probes: () => false },
    "../../state/app/interactionPerf": { countRender: () => undefined },
    "../../lib/addressSecurity": addressSecurity,
    "../../lib/barCollapse": barCollapse,
    "../../lib/pagerPhysics": { neighbours: () => ({ left: "t2", right: null }), PAGER: { minimumDistance: 8 } },
    "../../state/app/systemBars": { SystemBarsFor: Symbol("SystemBarsFor") },
    "../../state/toasts/store": { notePageBar: (state: string) => { pageBarNotes.push(state); }, notePageBarDark: () => undefined },
    "../../state/browse/hooks": { useNavigation: () => null, usePageTone: () => ({ top: "#112233", bottom: "#112233" }) },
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
      pageLaidOut: () => undefined,
      pageLayoutLeft: () => undefined,
      showDeck: () => undefined,
      swipeOrder: () => ["t2", "t1"],
      swipeToNeighbour: () => undefined,
      switchToNeighbour: () => undefined,
      useBrowse: (selector: (s: typeof browseState) => unknown) => selector(browseState),
    },
    "../../state/search/hooks": { useSearchCoversTone: () => false, useSearchFromDockedMenu: () => false, useSearchOpen: () => false },
    "../../state/pages/store": {
      shownPageTone: () => null,
      usePages: Object.assign((selector: (s: typeof pagesState) => unknown) => selector(pagesState), { getState: () => pagesState }),
    },
    "../../state/search/stageBar": { reportBarPill: () => undefined },
    "../../platform/searchStage": { searchStageIsNative: () => false },
    "../../state/settings/hooks": { usePreferences: () => false },
    "../../state/browse/tabMenus": { closeFrontTab: () => undefined, menuOpenedHaptic: () => undefined, recentTabs: () => [], switchToTab: () => undefined, tabTitle: () => "Example" },
    "../../state/tabs/hooks": {
      useBarOrder: () => [sampleTab],
      useChromeTab: () => sampleTab,
      useIncognito: () => false,
      useSwipeIds: () => ["t2", "t1"],
      useTabWhile: (id: string, active: boolean) => (active && id ? { ...sampleTab, id } : null),
    },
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
      floatingBarLayout: { control: 44 },
      GlassBehind: Symbol("GlassBehind"),
      GlassBranch: Symbol("GlassBranch"),
      GlassSource: Symbol("GlassSource"),
      PAGE_FROST: "page",
      usesGlass: () => opts.os === "ios",
      pageReportsDrawn: () => true,
      useDesign: () => opts.design,
      usePageUnderBars: () => opts.underBar,
      usePageSoftScrollEdges: () => opts.softEdges,
      usePresence: () => ({ mounted: false, hidden: () => undefined }),
      usePageTheme: () => ({ canvas: "#fff", pageSurface: "#fff" }),
      useTheme: () => ({ dark: false, canvas: "#fff" }),
      useReduceMotion: () => false,
    },
    "../ui/Overlay": { useDrawnOverlay: () => false },
    "./BottomBar": { BottomBar: Symbol("BottomBar") },
    "./BarGlass": { BarGlassGroup: ({ children }: { children?: unknown }) => children },
    "./FloatingBar": { barAddress: () => ({ host: "example.com", isPrivate: false, insecure: false }), FloatingBar: Symbol("FloatingBar"), spokenAddress: () => "example.com" },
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
    "./SystemPageMenu": { SystemPageMenuHost: Symbol("SystemPageMenuHost"), usesSystemPageMenu: () => opts.os === "ios" },
    "./PageRequests": { PageRequestHost: Symbol("PageRequestHost"), PressMenu: Symbol("PressMenu") },
    "./pageParked": { usePageParked: () => false },
    "./ReaderView": { ReaderView: Symbol("ReaderView"), useBrowsingReader: () => ({ shown: null, closing: false, onHidden: undefined, coversTone: false }) },
    "./PageFailureView": { PageFailureView: Symbol("PageFailureView") },
    "./PageCover": { DestinationFace, PageCover: Symbol("PageCover") },
    "../../state/browse/destination": {
      barFencedForDestination: () => false,
      destination: { id: { value: "" }, cover: { value: null } },
      destinationAddresses: { value: {} },
      destinationFaceIds: () => ["t2"],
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
    "./PageSurface": { PageSurface },
    "./PagePull": { PagePull: Symbol("PagePull"), PullBlocker: Symbol("PullBlocker"), usePageTouch: () => ({}), usePullBarShift: () => ({}) },
    "../../lib/deckGeometry": { redesignedBarCenterFromBottom: () => 56 },
    "./DemoMotion": { useDemoMotion: () => undefined },
    "./TabPager": {
      PagerAhead,
      PagerBackdrop: Symbol("PagerBackdrop"),
      PagerNeighbour,
      useTabPager: () => ({
        offset: { value: 0 },
        from: { value: "t1" },
        landed: { value: "" },
        cursor: { value: "t1" },
        active: { value: 0 },
        gesture: {},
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
    "../../lib/bottomBarSpan": { ANDROID_BOTTOM_BAR_MAX_WIDTH: 720, barSwipeSpan: () => 393, besideStrip: () => ({}), bottomBarLayout: () => ({ span: { left: 16, right: 16 }, strip: null }), boundedBottomBarSide: () => 16, DUO_BAR: { button: 44 }, duoSqueeze: () => null, incognitoInHeader: () => false },
    "../../state/sync/hooks": { useSyncEnabled: () => false },
    "../../state/app/screenLayout": { useScreenLayout: () => null },
    "../../state/media/store": { noteBarFold: () => undefined, useMiniPlayerBeside: () => false },
    "../media/miniPlayerTokens": { MINI_PLAYER_BESIDE: { width: 120, gap: 8 } },
  });
  const BrowsingScreen = mod.BrowsingScreen as (props: { tabId: string }) => unknown;
  const render = () => {
    beginRender();
    const tree = expandComponents(BrowsingScreen({ tabId: "t1" }));
    flushEffects();
    return tree;
  };
  const setFullscreen = (on: boolean) => {
    pagesState.fullscreen = on ? { t1: true } : {};
    return render();
  };
  const tree = render();
  return {
    tree,
    setFullscreen,
    pageBarNotes,
    barSwipeEnabled: () => barSwipeEnabled,
    PagerNeighbour,
    PagerAhead,
    DestinationFace,
    PageSurface,
  };
}

test("BrowsingScreen keeps pageStatusStrip on Android and older iOS, and omits it only when soft scroll edges are active", () => {
  const android = renderBrowsingScreen({ os: "android", design: "redesigned", underBar: true, softEdges: false });
  assert.equal(findElements(android.tree, (el) => el.props.testID === "pageStatusStrip").length, 1);
  const androidNeighbour = findElements(android.tree, (el) => el.type === android.PagerNeighbour)[0]!;
  assert.equal(androidNeighbour.props.statusOver, true);
  assert.equal(androidNeighbour.props.softEdges, false);
  const androidDest = findElements(android.tree, (el) => el.type === android.DestinationFace)[0]!;
  assert.equal(androidDest.props.statusOver, true);
  assert.equal(androidDest.props.softEdges, false);

  const olderIos = renderBrowsingScreen({ os: "ios", design: "redesigned", underBar: true, softEdges: false });
  assert.equal(findElements(olderIos.tree, (el) => el.props.testID === "pageStatusStrip").length, 1);

  const ios26 = renderBrowsingScreen({ os: "ios", design: "redesigned", underBar: true, softEdges: true });
  assert.equal(findElements(ios26.tree, (el) => el.props.testID === "pageStatusStrip").length, 0);
  const iosNeighbour = findElements(ios26.tree, (el) => el.type === ios26.PagerNeighbour)[0]!;
  assert.equal(iosNeighbour.props.statusOver, true);
  assert.equal(iosNeighbour.props.softEdges, true);
  const iosDest = findElements(ios26.tree, (el) => el.type === ios26.DestinationFace)[0]!;
  assert.equal(iosDest.props.statusOver, true);
  assert.equal(iosDest.props.softEdges, true);

  const original = renderBrowsingScreen({ os: "ios", design: "original", underBar: false, softEdges: false });
  assert.equal(findElements(original.tree, (el) => el.props.testID === "pageStatusStrip").length, 1);
});

test("BrowsingScreen hides and collapses pageBar while element fullscreen is active on iPhone and restores it on exit", () => {
  const screen = renderBrowsingScreen({ os: "ios", design: "redesigned", underBar: true, softEdges: true, fullscreen: false });
  const readBarCollapseStyle = (bar: ElementNode) => {
    const styles = Array.isArray(bar.props.style) ? bar.props.style : [bar.props.style];
    const animated = styles.find((entry) => typeof entry === "object" && entry !== null && "__readAnimatedStyle" in entry) as { __readAnimatedStyle: () => Record<string, unknown> } | undefined;
    assert.ok(animated, "pageBar must include its collapse animated style");
    return animated.__readAnimatedStyle();
  };

  const initialBar = findElements(screen.tree, (el) => el.props.testID === "pageBar")[0]!;
  const initialPage = findElements(screen.tree, (el) => el.type === screen.PageSurface)[0]!;
  assert.equal(initialBar.props.pointerEvents, "box-none");
  assert.equal(initialBar.props.accessibilityElementsHidden, false);
  assert.equal(initialBar.props.importantForAccessibility, "auto");
  assert.deepEqual(readBarCollapseStyle(initialBar), { opacity: 1, transform: [{ translateY: 0 }] });
  assert.equal(screen.pageBarNotes.at(-1), "full");
  assert.equal(screen.barSwipeEnabled(), true);
  assert.deepEqual(initialPage.props.obscured, { top: 59, bottom: 75 });
  assert.equal(initialPage.props.fittedBottom, 75);

  const fullTree = screen.setFullscreen(true);
  const fullBar = findElements(fullTree, (el) => el.props.testID === "pageBar")[0]!;
  const fullPage = findElements(fullTree, (el) => el.type === screen.PageSurface)[0]!;
  assert.equal(fullBar.props.pointerEvents, "none");
  assert.equal(fullBar.props.accessibilityElementsHidden, true);
  assert.equal(fullBar.props.importantForAccessibility, "no-hide-descendants");
  assert.deepEqual(readBarCollapseStyle(fullBar), { opacity: 0, transform: [{ translateY: 75 }] });
  assert.equal(screen.pageBarNotes.at(-1), "gone");
  assert.equal(screen.barSwipeEnabled(), false);
  assert.deepEqual(fullPage.props.obscured, { top: 59, bottom: 75 });
  assert.equal(fullPage.props.fittedBottom, 0);

  const restoredTree = screen.setFullscreen(false);
  const restoredBar = findElements(restoredTree, (el) => el.props.testID === "pageBar")[0]!;
  const restoredPage = findElements(restoredTree, (el) => el.type === screen.PageSurface)[0]!;
  assert.equal(restoredBar.props.pointerEvents, "box-none");
  assert.equal(restoredBar.props.accessibilityElementsHidden, false);
  assert.equal(restoredBar.props.importantForAccessibility, "auto");
  assert.deepEqual(readBarCollapseStyle(restoredBar), { opacity: 1, transform: [{ translateY: 0 }] });
  assert.equal(screen.pageBarNotes.at(-1), "full");
  assert.equal(screen.barSwipeEnabled(), true);
  assert.deepEqual(restoredPage.props.obscured, { top: 59, bottom: 75 });
  assert.equal(restoredPage.props.fittedBottom, 75);

  const android = renderBrowsingScreen({ os: "android", design: "redesigned", underBar: true, softEdges: false, fullscreen: false });
  const androidInitial = findElements(android.tree, (el) => el.type === android.PageSurface)[0]!;
  assert.deepEqual(androidInitial.props.obscured, { top: 59, bottom: 75 });
  assert.equal(androidInitial.props.fittedBottom, 75);
  const androidFull = findElements(android.setFullscreen(true), (el) => el.type === android.PageSurface)[0]!;
  assert.deepEqual(androidFull.props.obscured, { top: 59, bottom: 0 });
  assert.equal(androidFull.props.fittedBottom, 0);
  const androidRestored = findElements(android.setFullscreen(false), (el) => el.type === android.PageSurface)[0]!;
  assert.deepEqual(androidRestored.props.obscured, { top: 59, bottom: 75 });
  assert.equal(androidRestored.props.fittedBottom, 75);
});

test("PagerNeighbour and PagerAhead keep pagerStatusStrip without soft scroll edges and drop it with soft scroll edges", () => {
  const react = createReactStub();
  const View = Symbol("View");
  const Image = Symbol("Image");
  const AnimatedView = Symbol("AnimatedView");
  const mod = loadTsModule(TAB_PAGER_PATH, {
    react,
    "react-native": {
      Dimensions: { get: () => ({ width: 393, height: 852 }) },
      Image,
      Platform: { OS: "android" },
      StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} },
      useWindowDimensions: () => ({ width: 393, height: 852 }),
      View,
    },
    "react-native-gesture-handler": { Gesture: { Pan: () => ({}) } },
    "react-native-reanimated": {
      __esModule: true,
      default: { View: AnimatedView },
      cancelAnimation: () => undefined,
      runOnJS: (fn: unknown) => fn,
      useAnimatedProps: () => ({}),
      useAnimatedStyle: () => ({}),
      useSharedValue: (v: unknown) => ({ value: v }),
      withSpring: (v: unknown) => v,
      withTiming: (v: unknown) => v,
    },
    "../../lib/pagerPhysics": { incomingPose: () => ({ opacity: 1, x: 0, shadow: 0 }), landedNear: () => false, outgoingPose: () => ({ x: 0, scale: 1, dim: 0 }), PAGER: { minimumDistance: 8 }, pagerCommitDistance: () => 80, resolvedOffset: () => 0, snapTarget: () => 0 },
    "../../state/app/displayCorner": { screenCornerRadius: () => 39 },
    "../../state/app/haptics": { haptics: { barPress: () => undefined } },
    "../../state/app/launchFlags": { probes: () => false },
    "../../state/browse/hooks": { usePageTone: () => ({ top: "#223344", bottom: "#223344" }) },
    "../../state/browse/tabSwitch": { tabSwitchCuts: () => true },
    "../../state/tabs/store": { currentTabs: () => ({ selectedId: "t1" }) },
    "../../state/tabs/tabsState": { findTab: () => sampleTab },
    "../../state/browse/store": { carryHeldBarAction: () => undefined, commitBarAction: () => undefined, dropBarAction: () => undefined, takeBarAction: () => null },
    "../../state/search/omnibox": { display: () => ({ host: "example.com" }) },
    "../../state/tabs/warmPictures": { useWarmPicture: () => null },
    "../ui": { TabFace: Symbol("TabFace"), smoothCorners: {}, tabsCurve: { easeOut: {} }, tabsLayout: { displayCornerRadius: 39, pagerEdgeShadow: 18 }, tabsMotion: { pagerArrive: 180 }, trayMotion: {}, usePageTheme: () => ({ canvas: "#fff", pageSurface: "#eee" }), useReduceMotion: () => false },
    "../ui/UiFrameMark": { UiFrameMark: Symbol("UiFrameMark"), uiFrameMarkStyle: {} },
    "../../platform/lab": { labTrace: () => undefined, traceSlice: () => undefined },
    "../../state/app/interactionPerf": { beginInteraction: () => undefined, INTERACTION_WINDOW_MS: 500 },
  });
  const PagerNeighbour = mod.PagerNeighbour as (props: Record<string, unknown>) => unknown;
  const PagerAhead = mod.PagerAhead as (props: Record<string, unknown>) => unknown;
  const pager = { offset: { value: 0 }, from: { value: "t1" }, cursor: { value: "t1" }, panning: { value: 0 }, travel: { value: 0 }, rendered: "t1", renderedLeft: "t2", renderedRight: "" };

  const androidNeighbour = PagerNeighbour({ pager, tab: sampleTab, side: -1, width: 393, statusHeight: 44, statusOver: true, softEdges: false, hasLeft: true, hasRight: false });
  assert.equal(findElements(androidNeighbour, (el) => el.props.testID === "pagerStatusStrip").length, 1);

  const iosNeighbour = PagerNeighbour({ pager, tab: sampleTab, side: -1, width: 393, statusHeight: 44, statusOver: true, softEdges: true, hasLeft: true, hasRight: false });
  assert.equal(findElements(iosNeighbour, (el) => el.props.testID === "pagerStatusStrip").length, 0);

  const androidAhead = PagerAhead({ pager, tab: sampleTab, side: -1, inner: "t2", width: 393, statusHeight: 44, statusOver: true, softEdges: false });
  assert.equal(findElements(androidAhead, (el) => el.props.testID === "pagerStatusStrip").length, 1);

  const iosAhead = PagerAhead({ pager, tab: sampleTab, side: -1, inner: "t2", width: 393, statusHeight: 44, statusOver: true, softEdges: true });
  assert.equal(findElements(iosAhead, (el) => el.props.testID === "pagerStatusStrip").length, 0);
});

test("DestinationFace keeps destinationStatusStrip on Android when pictured, and drops it on iOS soft edges once pictured", () => {
  const renderDestination = (os: "ios" | "android", softEdges: boolean, pictured: boolean) => {
    const react = createReactStub();
    const View = Symbol("View");
    const Image = Symbol("Image");
    const AnimatedView = Symbol("AnimatedView");
    const mod = loadTsModule(PAGE_COVER_PATH, {
      react,
      "react-native": {
        Dimensions: { get: () => ({ width: 393, height: 852 }) },
        Image,
        Platform: { OS: os },
        StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} },
        useWindowDimensions: () => ({ width: 393, height: 852 }),
        View,
      },
      "react-native-reanimated": {
        __esModule: true,
        default: { View: AnimatedView },
        runOnJS: (fn: unknown) => fn,
        useAnimatedProps: () => ({}),
        useAnimatedStyle: () => ({}),
        useSharedValue: (v: unknown) => ({ value: v }),
        withTiming: (v: unknown) => v,
      },
      "../../state/app/interactionPerf": { countRender: () => undefined },
      "../../lib/pageCover": { PAGE_COVER: { fadeMs: 120, deadlineMs: 400, paintDeadlineMs: 250, settleMs: 120 }, pageAtRest: () => true, pageCoverNeeded: () => false, pageCoverPointerEvents: () => "none" },
      "../../state/browse/hooks": { useDeckOpeningPage: () => false, usePageTone: () => ({ top: "#334455", bottom: "#334455" }) },
      "../../state/browse/store": { arrivalCovers: () => false, documentWasDrawn: () => true, takeCutCardWidth: () => null, listenForPageDrawn: () => () => undefined, useBrowse: Object.assign(() => null, { getState: () => ({ opening: null, openingCardWidth: null, surface: "browsing" }), subscribe: () => () => undefined }) },
      "../../state/pages/store": { holdTone: () => undefined, pageNavigation: () => null, releaseTone: () => undefined, usePages: { subscribe: () => () => undefined } },
      "../../state/search/omnibox": { display: () => ({ host: "example.com" }) },
      "../../state/app/launchFlags": { launchArguments: () => ({ loadFreeze: null }) },
      "../../state/tabs/store": { currentTabs: () => ({}) },
      "../../state/tabs/tabsState": { findTab: () => sampleTab },
      "../../state/tabs/warmPictures": {
        noteWarmDecoded: () => undefined,
        useWarmPicture: () => (pictured ? { uri: "file:///warm.jpg", frame: { x: 0, y: 0, width: 393, height: 852 } } : null),
        warmDecoded: () => pictured,
      },
      "../ui": { TabFace: Symbol("TabFace"), tabFill: () => "#334455", usePageTheme: () => ({ canvas: "#fff", pageSurface: "#eee" }), useTheme: () => ({ canvas: "#fff", pageSurface: "#eee" }) },
      "../../state/browse/tabSwitch": { tabSwitchCuts: () => true },
      "@ardia/phone-native": { pageReportsDrawn: () => true },
      "./PageLoadingPlaceholder": { PageLoadingPlaceholder: Symbol("PageLoadingPlaceholder") },
      "../../lib/sharedWords": { pageWords: { untitledTab: "New Tab" } },
      "../../state/browse/destination": { destination: { id: { value: "" } }, destinationCovers: () => false, destinationFaceShows: () => false },
      "../../state/browse/deckPull": { deckPullGrowing: () => null, growingPageIsLive: () => false, pageBarShown: { value: 1 } },
      "../ui/UiFrameMark": { UiFrameMark: Symbol("UiFrameMark"), uiFrameMarkStyle: {} },
    });
    const DestinationFace = mod.DestinationFace as (props: Record<string, unknown>) => unknown;
    return DestinationFace({ tab: sampleTab, cover: "cover-1", cardWidth: 200, statusHeight: 44, statusOver: true, softEdges });
  };

  assert.equal(findElements(renderDestination("android", false, true), (el) => el.props.testID === "destinationStatusStrip").length, 1);
  assert.equal(findElements(renderDestination("android", false, false), (el) => el.props.testID === "destinationStatusStrip").length, 1);
  assert.equal(findElements(renderDestination("ios", true, true), (el) => el.props.testID === "destinationStatusStrip").length, 0);
  assert.equal(findElements(renderDestination("ios", true, false), (el) => el.props.testID === "destinationStatusStrip").length, 1);
});

test("TabGrid only enables scrollsToTop while shown", () => {
  const react = createReactStub();
  const ScrollView = Symbol("ScrollView");
  const View = Symbol("View");
  const AnimatedView = Symbol("AnimatedView");
  const AnimatedScrollView = Symbol("AnimatedScrollView");
  const panStub = () => {
    const chain: Record<string, (...args: unknown[]) => unknown> = {};
    for (const method of ["withTestId", "enabled", "activeOffsetX", "failOffsetY", "onStart", "onUpdate", "onEnd", "onFinalize"]) chain[method] = () => chain;
    return chain;
  };
  const mod = loadTsModule(TAB_GRID_PATH, {
    react,
    "../../state/app/haptics": { haptics: { barPress: () => undefined, tap: () => undefined, tick: () => undefined } },
    "react-native": { Platform: { OS: "ios" }, Pressable: Symbol("Pressable"), ScrollView, StyleSheet: { create: <T,>(s: T) => s }, Text: Symbol("Text"), View },
    "react-native-gesture-handler": { Gesture: { Pan: panStub }, GestureDetector: Symbol("GestureDetector") },
    "react-native-reanimated": {
      __esModule: true,
      default: { View: AnimatedView, ScrollView: AnimatedScrollView },
      cancelAnimation: () => undefined,
      runOnJS: (fn: unknown) => fn,
      runOnUI: (fn: unknown) => fn,
      scrollTo: () => undefined,
      useAnimatedReaction: () => undefined,
      useAnimatedRef: () => ({ current: null }),
      useAnimatedScrollHandler: () => () => undefined,
      useAnimatedStyle: () => ({}),
      useSharedValue: (v: unknown) => ({ value: v }),
      withSpring: (v: unknown) => v,
      withTiming: (v: unknown) => v,
    },
    "@ardia/phone-native": { TabDropView: Symbol("TabDropView"), tabDragAvailable: () => false },
    "../../lib/deckPull": { pullPagePose: () => ({ x: 0, y: 0, scale: 1, corner: 0 }) },
    "../../lib/pageTone": { shownTone: () => ({ top: "#fff", bottom: "#fff" }) },
    "../../state/browse/deckHold": { useHeldDeckPicture: () => null, useHeldPageTone: () => null },
    "../../state/browse/tabMenus": { menuOpenedHaptic: () => undefined },
    "../../lib/sharedWords": { actionWords: { newTab: "New Tab", newIncognitoTab: "New Incognito Tab" } },
    "../../state/search/omnibox": { display: () => ({ host: "example.com" }) },
    "../../lib/tabFace": { isUnseenReceived: () => false },
    "../ui": {
      capsule: () => 14,
      ChromeSurface: Symbol("ChromeSurface"),
      controlSize: { bar: 44 },
      FadeView: Symbol("FadeView"),
      font: { footnote: {} },
      shadowCss: () => "",
      smoothCorners: {},
      stroke: { chrome: 1 },
      PlateSymbol: Symbol("PlateSymbol"),
      TabFace: Symbol("TabFace"),
      Tappable: Symbol("Tappable"),
      tabsMotion: { fade: 150 },
      usePressStyle: () => ({}),
      useBackdropDark: () => false,
      useTheme: () => ({ canvas: "#fff", dark: false, headerText: "#000", spaceAccentGlyph: "#00f", cardEdge: "#ccc" }),
    },
    "../browsing/ChromeGlass": { ChromeGlass: Symbol("ChromeGlass") },
    "../ui/motion": { spring: () => ({ stiffness: 300, damping: 28, mass: 1 }) },
    "./DeckCard": { CardIcon: Symbol("CardIcon"), CardMenu: Symbol("CardMenu"), deckHeaderTitle: () => "Example", ReceivedBadge: Symbol("ReceivedBadge") },
    "./tabCard": { CLOSE_TAB: "Close Tab", tabCardAccess: () => ({}), tabCardTitle: () => "Example", tabCardTitleText: {} },
    "../ui/MenuTrigger": { nativeMenus: () => true },
    "./DeckHeader": { deckHeaderBottom: () => 56 },
    "./tabGridLayout": {
      centredGridOffset: () => 0,
      tabGridCloseCenter: () => 24,
      tabGridCloseSlot: { side: 44, cellSpacing: 4, topPadding: 8, rowSpacing: 12, lead: 4 },
      tabGridColumns: () => ({ count: 2, width: 170 }),
      tabGridCorner: () => 31,
      tabGridInsets: () => ({ top: 100, bottom: 90, side: 24 }),
      tabGridLayout: { topFade: 14, closeGlyph: 13.2, closePlate: 24, edge: 24, headerSpacing: 6, selectedEdge: 2.5 },
      tabGridMotion: { reflow: { stiffness: 300, damping: 28, mass: 1, overshootClamping: true } },
      tabGridStartOffset: () => 0,
    },
    "./tabGridPlace": loadTsModule(resolve(BROWSING_DIR, "../tabs/tabGridPlace.ts"), {}),
    "../../state/browse/deckPull": {
      deckPull: { stage: { value: 0 }, id: { value: "" }, target: { value: null }, shrink: { value: 0 }, pageLive: { value: false }, steady: { value: false } },
      PULL_STAGE: { growing: 8 },
      releaseLiveDeckPreview: () => undefined,
    },
    "../../state/browse/deckTurn": { deckTurn: { live: { value: 0 } } },
  });
  const TabGrid = mod.TabGrid as (props: Record<string, unknown>) => unknown;
  const geometry = { safeTop: 59, height: 852, width: 393, barCenterY: 790, safeSide: 0, screenCorner: 55 };

  const visible = TabGrid({ tabs: [sampleTab], selectedId: "t1", geometry, reduceMotion: false, shown: true, onOpen: () => undefined, onClose: () => undefined });
  assert.equal(findElements(visible, (el) => el.props.testID === "tabGridScroll")[0]!.props.scrollsToTop, true);

  const standby = TabGrid({ tabs: [sampleTab], selectedId: "t1", geometry, reduceMotion: false, shown: false, onOpen: () => undefined, onClose: () => undefined });
  assert.equal(findElements(standby, (el) => el.props.testID === "tabGridScroll")[0]!.props.scrollsToTop, false);
});

test("storeFullscreen removes entries on exit instead of leaking closed tab ids", () => {
  const storeMod = loadTsModule(PAGES_STORE_PATH, {
    "../../platform/pages": { closePage: () => Promise.resolve(), isRefusedSnapshot: () => false, pages: {} },
    "../../lib/callNow": { callNow: (fn: () => unknown) => fn() },
    "../../lib/keepUnchanged": loadTsModule(resolve(BROWSING_DIR, "../../lib/keepUnchanged.ts"), {}),
    "../../lib/loadWash": { finishNativeLoadReveal: () => undefined, forgetNativeLoadReveal: () => undefined },
    "../../lib/snapshotSize": { SNAPSHOT_QUALITY: 82 },
  });
  const usePages = storeMod.usePages as { getState: () => { fullscreen: Record<string, boolean> } };
  const storeFullscreen = storeMod.storeFullscreen as (id: string, on: boolean) => void;
  const pageIsFullscreen = storeMod.pageIsFullscreen as (id: string | null) => boolean;

  storeFullscreen("tab-a", true);
  assert.equal(pageIsFullscreen("tab-a"), true);
  storeFullscreen("tab-a", false);
  assert.equal(pageIsFullscreen("tab-a"), false);
  assert.equal("tab-a" in usePages.getState().fullscreen, false);

  storeFullscreen("closed-tab", false);
  assert.equal("closed-tab" in usePages.getState().fullscreen, false);
});
