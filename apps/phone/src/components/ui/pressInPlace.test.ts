import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";
import * as sharedMotion from "../../lib/sharedMotion.ts";
import * as trayMotion from "../../lib/trayMotion.ts";
import * as bottomBarSpan from "../../lib/bottomBarSpan.ts";
import * as sheetDrag from "../../lib/sheetDrag.ts";
import * as sheetFrame from "../../lib/sheetFrame.ts";
import * as sheetPresence from "../../lib/sheetPresence.ts";
import * as hitTarget from "./hitTarget.ts";
import * as pressStyleSplit from "./pressStyleSplit.ts";
import * as toastStore from "../../state/toasts/store.ts";
import * as toastTouch from "../../state/toasts/touch.ts";
import * as barNavLayout from "../../lib/barNavLayout.ts";

const UI_DIR = dirname(fileURLToPath(import.meta.url));
const COMPONENTS_DIR = resolve(UI_DIR, "..");
const PRESS_IN_PLACE_PATH = resolve(UI_DIR, "PressInPlace.tsx");
const START_BAR_BUTTONS_PATH = resolve(COMPONENTS_DIR, "search/StartBarButtons.tsx");
const CHROME_BUTTONS_PATH = resolve(COMPONENTS_DIR, "tabs/ChromeButtons.tsx");
const FLOATING_BAR_PATH = resolve(COMPONENTS_DIR, "browsing/FloatingBar.tsx");

const ABSOLUTE_FILL = { position: "absolute", left: 0, right: 0, top: 0, bottom: 0 } as const;
const SYSTEM_SQUARE_FOCUS_OFF = { color: "transparent", foreground: true } as const;
const EASING_STUB = { bezier: () => (value: number) => value, out: (fn: unknown) => fn };

type ElementNode = {
  type: unknown;
  props: Record<string, unknown>;
};

type HookSlot =
  | { kind: "state"; value: unknown }
  | { kind: "memo"; deps: readonly unknown[] | undefined; value: unknown }
  | { kind: "ref"; current: unknown };

function createHookRuntime() {
  const slots: HookSlot[] = [];
  let cursor = 0;
  let dirty = false;

  const nextSlot = <T extends HookSlot>(init: () => T): T => {
    const index = cursor++;
    if (index >= slots.length) slots.push(init());
    return slots[index] as T;
  };

  const depsChanged = (prev: readonly unknown[] | undefined, next: readonly unknown[] | undefined): boolean => {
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

  const Fragment = Symbol("Fragment");

  const createContext = <T,>(defaultValue: T) => {
    const context = { current: defaultValue, Provider: Symbol("ContextProvider") };
    return context;
  };

  const react = {
    Fragment,
    createElement,
    createContext,
    useContext: <T,>(context: { current: T }) => context.current,
    useState: <T,>(initial: T | (() => T)): [T, (next: T | ((prev: T) => T)) => void] => {
      const slot = nextSlot(() => ({ kind: "state" as const, value: typeof initial === "function" ? (initial as () => T)() : initial }));
      const setState = (next: T | ((prev: T) => T)) => {
        const resolved = typeof next === "function" ? (next as (prev: T) => T)(slot.value as T) : next;
        if (!Object.is(slot.value, resolved)) {
          slot.value = resolved;
          dirty = true;
        }
      };
      return [slot.value as T, setState];
    },
    useMemo: <T,>(factory: () => T, deps?: readonly unknown[]): T => {
      const index = cursor++;
      const existing = slots[index];
      if (!existing || existing.kind !== "memo" || depsChanged(existing.deps, deps)) {
        const value = factory();
        slots[index] = { kind: "memo", deps, value };
        return value;
      }
      return existing.value as T;
    },
    useCallback: <T extends (...args: never[]) => unknown>(fn: T, deps?: readonly unknown[]): T => {
      const index = cursor++;
      const existing = slots[index];
      if (!existing || existing.kind !== "memo" || depsChanged(existing.deps, deps)) {
        slots[index] = { kind: "memo", deps, value: fn };
        return fn;
      }
      return existing.value as T;
    },
    useRef: <T,>(initial: T): { current: T } => {
      const slot = nextSlot(() => ({ kind: "ref" as const, current: initial }));
      return slot as { current: T };
    },
    useEffect: () => undefined,
    useLayoutEffect: () => undefined,
  };

  const render = <P,>(component: (props: P) => unknown, props: P): unknown => {
    let result: unknown;
    let passes = 0;
    do {
      dirty = false;
      cursor = 0;
      result = component(props);
      passes++;
      if (passes > 10) throw new Error("too many render-phase state updates");
    } while (dirty);
    return result;
  };

  return { react, render };
}

function chainableGesture(): Record<string, unknown> {
  const gesture: Record<string, unknown> = {};
  const chain = () => gesture;
  for (const method of ["withTestId", "enabled", "shouldCancelWhenOutside", "onTouchesDown", "onTouchesMove", "onTouchesUp", "onTouchesCancelled", "onFinalize", "minDuration", "maxDuration", "maxDistance", "onStart", "onBegin", "onEnd"]) {
    gesture[method] = chain;
  }
  return gesture;
}

function createReactNativeStub(os: "android" | "ios") {
  const Pressable = Symbol("Pressable");
  const View = Symbol("View");
  const StyleSheet = {
    create: <T extends Record<string, unknown>>(styles: T): T => styles,
    flatten: flattenStyle,
    absoluteFill: ABSOLUTE_FILL,
    hairlineWidth: 0.5,
  };
  return { Platform: { OS: os }, Pressable, View, StyleSheet };
}

function createReanimatedStub() {
  const AnimatedView = Symbol("Animated.View");
  return {
    __esModule: true,
    default: { View: AnimatedView },
    useAnimatedStyle: (factory: () => Record<string, unknown>) => factory(),
    useAnimatedProps: (factory: () => Record<string, unknown>) => factory(),
    useSharedValue: <T,>(initial: T) => ({ value: initial }),
    withTiming: <T,>(value: T) => value,
    withSpring: <T,>(value: T) => value,
    withDelay: <T,>(_delay: number, value: T) => value,
    runOnJS: <T extends (...args: never[]) => unknown>(fn: T) => fn,
  };
}

function createGestureHandlerStub() {
  const GestureDetector = Symbol("GestureDetector");
  return {
    GestureDetector,
    Gesture: {
      Manual: chainableGesture,
      LongPress: chainableGesture,
      Tap: chainableGesture,
      Race: () => chainableGesture(),
    },
  };
}

function loadTsxModule(filePath: string, mocks: Record<string, unknown>): Record<string, unknown> {
  const source = readFileSync(filePath, "utf8");
  const transpiled = ts.transpileModule(source, {
    fileName: filePath,
    compilerOptions: {
      jsx: ts.JsxEmit.React,
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      esModuleInterop: true,
    },
  }).outputText;
  const fallbackRequire = createRequire(filePath);
  const exportsObj: Record<string, unknown> = {};
  const moduleObj = { exports: exportsObj };
  const customRequire = (specifier: string): unknown => {
    if (specifier in mocks) return mocks[specifier];
    return fallbackRequire(specifier);
  };
  const fn = new Function("exports", "require", "module", "__filename", "__dirname", "React", transpiled);
  fn(exportsObj, customRequire, moduleObj, filePath, dirname(filePath), mocks.react);
  return moduleObj.exports as Record<string, unknown>;
}

function loadScreenReaderActions(reactNativeStub: Record<string, unknown>) {
  return loadTsxModule(resolve(UI_DIR, "screenReaderActions.ts"), { "react-native": reactNativeStub });
}

function motionUnderTest(reanimated = {}) {
  return loadTsxModule(resolve(UI_DIR, "motion.ts"), {
    "react-native": { Platform: { OS: "android" }, Easing: EASING_STUB },
    "react-native-reanimated": { Easing: EASING_STUB, ReduceMotion: { Never: "never" }, ...reanimated },
    "../../lib/sharedMotion": sharedMotion,
    "../../lib/trayMotion": trayMotion,
  });
}

function pressTokensUnderTest() {
  return loadTsxModule(resolve(UI_DIR, "tokens.ts"), {
    "react-native": { ...createReactNativeStub("android"), Dimensions: { get: () => ({}) } },
    "../../lib/barInsets": {},
    "../../lib/deckGeometry": { FLOATING_BAR_PLACE: { control: 48, bottomGap: 8, gap: 8 } },
    "../../lib/color": {},
    "../../lib/menuPlace": {},
    "./paletteTokens": { neutralFills: { light: {}, dark: {} } },
    "./materialTokens": { materialSize: { touchTarget: 48 } },
    "./targetTokens": {},
  });
}

function isElement(node: unknown): node is ElementNode {
  return typeof node === "object" && node !== null && "type" in node && "props" in node;
}

function walkElements(node: unknown, visit: (el: ElementNode) => void, invokeRenderProp?: (fn: (arg: Record<string, unknown>) => unknown) => unknown): void {
  if (Array.isArray(node)) {
    for (const child of node) walkElements(child, visit, invokeRenderProp);
    return;
  }
  if (typeof node === "function" && invokeRenderProp) {
    walkElements(invokeRenderProp(node as (arg: Record<string, unknown>) => unknown), visit, invokeRenderProp);
    return;
  }
  if (!isElement(node)) return;
  visit(node);
  walkElements(node.props.children, visit, invokeRenderProp);
}

function findElements(root: unknown, predicate: (el: ElementNode) => boolean, invokeRenderProp?: (fn: (arg: Record<string, unknown>) => unknown) => unknown): ElementNode[] {
  const found: ElementNode[] = [];
  walkElements(
    root,
    (el) => {
      if (predicate(el)) found.push(el);
    },
    invokeRenderProp,
  );
  return found;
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

type PressInPlaceHarness = {
  PressInPlace: (props: Record<string, unknown>) => unknown;
  Pressable: symbol;
  View: symbol;
  runtime: ReturnType<typeof createHookRuntime>;
  setRowPressed: (color: string) => void;
};

function createPressInPlaceHarness(os: "android" | "ios", initialRowPressed = "rgba(0,0,0,0.06)"): PressInPlaceHarness {
  const runtime = createHookRuntime();
  const rn = createReactNativeStub(os);
  const reanimated = createReanimatedStub();
  const gestureHandler = createGestureHandlerStub();
  const screenReader = loadScreenReaderActions(rn);
  let rowPressed = initialRowPressed;

  const mod = loadTsxModule(PRESS_IN_PLACE_PATH, {
    react: runtime.react,
    "react-native": rn,
    "react-native-gesture-handler": gestureHandler,
    "react-native-reanimated": reanimated,
    "./contrast": { useReduceMotion: () => false },
    "../../state/app/haptics": { prepareHaptic: () => undefined },
    "./motion": { pressMotion: { downSpring: {}, upSpring: {}, shortestHoldMs: 90, cancelDistance: 10 } },
    "./pressFeedback": {},
    "./screenReaderActions": screenReader,
    "./theme": { useTheme: () => ({ rowPressed }) },
    "./tokens": { ink: { clear: "#00000000" }, press: { textOpacity: 0.35, iconOpacity: 0.35, filledOpacity: 0.8, textScale: 0.96, iconScale: 0.92, filledScale: 0.97, glyphScale: 0.9 } },
  });

  return {
    PressInPlace: mod.PressInPlace as (props: Record<string, unknown>) => unknown,
    Pressable: rn.Pressable,
    View: rn.View,
    runtime,
    setRowPressed: (color: string) => {
      rowPressed = color;
    },
  };
}

function directChildrenOf(node: ElementNode): unknown[] {
  const children = node.props.children;
  return Array.isArray(children) ? children : children === undefined ? [] : [children];
}

test("Android round PressInPlace suppresses native square focus, shows a non-intercepting capsule overlay on focus, and hides it on blur", () => {
  const harness = createPressInPlaceHarness("android", "rgba(0,0,0,0.06)");
  const props = { label: "Tabs", round: true, onPress: () => undefined, children: "icon" };

  const unfocusedTree = harness.runtime.render(harness.PressInPlace, props);
  const pressable = findElements(unfocusedTree, (el) => el.type === harness.Pressable)[0];
  assert.ok(pressable, "renders Pressable");
  assert.deepEqual(pressable.props.android_ripple, SYSTEM_SQUARE_FOCUS_OFF);
  assert.equal(typeof pressable.props.onFocus, "function");
  assert.equal(typeof pressable.props.onBlur, "function");
  assert.deepEqual(findElements(unfocusedTree, (el) => el.props.testID === "pressInPlaceRoundFocus"), []);

  (pressable.props.onFocus as () => void)();
  const focusedTree = harness.runtime.render(harness.PressInPlace, props);
  const face = findElements(focusedTree, (el) => el.props.testID === "pressInPlaceFace")[0];
  assert.ok(face, "renders pressInPlaceFace");
  const overlays = findElements(face, (el) => el.props.testID === "pressInPlaceRoundFocus");
  assert.equal(overlays.length, 1);
  const overlay = overlays[0]!;
  assert.equal(overlay.type, harness.View);
  assert.equal(overlay.props.pointerEvents, "none");
  assert.deepEqual(flattenStyle(overlay.props.style), {
    ...ABSOLUTE_FILL,
    borderRadius: 9999,
    backgroundColor: "rgba(0,0,0,0.06)",
  });
  const faceChildren = directChildrenOf(face);
  assert.equal(faceChildren.at(-1), overlay);

  harness.setRowPressed("rgba(255,255,255,0.1)");
  const darkFocusedTree = harness.runtime.render(harness.PressInPlace, props);
  const darkOverlay = findElements(darkFocusedTree, (el) => el.props.testID === "pressInPlaceRoundFocus")[0];
  assert.ok(darkOverlay);
  assert.equal(flattenStyle(darkOverlay.props.style).backgroundColor, "rgba(255,255,255,0.1)");

  const focusedPressable = findElements(darkFocusedTree, (el) => el.type === harness.Pressable)[0]!;
  (focusedPressable.props.onBlur as () => void)();
  const blurredTree = harness.runtime.render(harness.PressInPlace, props);
  assert.deepEqual(findElements(blurredTree, (el) => el.props.testID === "pressInPlaceRoundFocus"), []);
});

test("disabled suppresses Android round focus overlay both initially and when disabled while focused, without reviving stale focus on re-enable", () => {
  const initiallyDisabled = createPressInPlaceHarness("android");
  const disabledTree = initiallyDisabled.runtime.render(initiallyDisabled.PressInPlace, {
    label: "New Tab",
    round: true,
    disabled: true,
    onPress: () => undefined,
    children: "icon",
  });
  const disabledPressable = findElements(disabledTree, (el) => el.type === initiallyDisabled.Pressable)[0]!;
  assert.equal(disabledPressable.props.disabled, true);
  assert.deepEqual(disabledPressable.props.android_ripple, SYSTEM_SQUARE_FOCUS_OFF);
  assert.equal(disabledPressable.props.onFocus, undefined);
  assert.equal(disabledPressable.props.onBlur, undefined);
  assert.deepEqual(findElements(disabledTree, (el) => el.props.testID === "pressInPlaceRoundFocus"), []);

  const transitioning = createPressInPlaceHarness("android");
  const baseProps = { label: "Page Menu", round: true, onPress: () => undefined, children: "icon" };
  const initialTree = transitioning.runtime.render(transitioning.PressInPlace, { ...baseProps, disabled: false });
  const initialPressable = findElements(initialTree, (el) => el.type === transitioning.Pressable)[0]!;
  (initialPressable.props.onFocus as () => void)();

  const focusedTree = transitioning.runtime.render(transitioning.PressInPlace, { ...baseProps, disabled: false });
  assert.equal(findElements(focusedTree, (el) => el.props.testID === "pressInPlaceRoundFocus").length, 1);

  const afterDisableTree = transitioning.runtime.render(transitioning.PressInPlace, { ...baseProps, disabled: true });
  const afterDisablePressable = findElements(afterDisableTree, (el) => el.type === transitioning.Pressable)[0]!;
  assert.equal(afterDisablePressable.props.disabled, true);
  assert.equal(afterDisablePressable.props.onFocus, undefined);
  assert.equal(afterDisablePressable.props.onBlur, undefined);
  assert.deepEqual(findElements(afterDisableTree, (el) => el.props.testID === "pressInPlaceRoundFocus"), []);

  const reenabledTree = transitioning.runtime.render(transitioning.PressInPlace, { ...baseProps, disabled: false });
  assert.deepEqual(findElements(reenabledTree, (el) => el.props.testID === "pressInPlaceRoundFocus"), []);
  const reenabledPressable = findElements(reenabledTree, (el) => el.type === transitioning.Pressable)[0]!;
  (reenabledPressable.props.onFocus as () => void)();
  const refocusedTree = transitioning.runtime.render(transitioning.PressInPlace, { ...baseProps, disabled: false });
  assert.equal(findElements(refocusedTree, (el) => el.props.testID === "pressInPlaceRoundFocus").length, 1);
});

test("non-round buttons on Android and round buttons on iOS leave native focus untouched and render no round focus overlay", () => {
  const androidSquare = createPressInPlaceHarness("android");
  const squareTree = androidSquare.runtime.render(androidSquare.PressInPlace, {
    label: "Square",
    onPress: () => undefined,
    children: "icon",
  });
  const squarePressable = findElements(squareTree, (el) => el.type === androidSquare.Pressable)[0]!;
  assert.equal(squarePressable.props.android_ripple, undefined);
  assert.equal(squarePressable.props.onFocus, undefined);
  assert.equal(squarePressable.props.onBlur, undefined);
  assert.deepEqual(findElements(squareTree, (el) => el.props.testID === "pressInPlaceRoundFocus"), []);

  const iosRound = createPressInPlaceHarness("ios");
  const iosTree = iosRound.runtime.render(iosRound.PressInPlace, {
    label: "Tabs",
    round: true,
    onPress: () => undefined,
    children: "icon",
  });
  const iosPressable = findElements(iosTree, (el) => el.type === iosRound.Pressable)[0]!;
  assert.equal(iosPressable.props.android_ripple, undefined);
  assert.equal(iosPressable.props.onFocus, undefined);
  assert.equal(iosPressable.props.onBlur, undefined);
  assert.deepEqual(findElements(iosTree, (el) => el.props.testID === "pressInPlaceRoundFocus"), []);

  const roundToggle = createPressInPlaceHarness("android");
  const first = roundToggle.runtime.render(roundToggle.PressInPlace, { label: "Toggle", round: true, onPress: () => undefined, children: "icon" });
  (findElements(first, (el) => el.type === roundToggle.Pressable)[0]!.props.onFocus as () => void)();
  assert.equal(findElements(roundToggle.runtime.render(roundToggle.PressInPlace, { label: "Toggle", round: true, onPress: () => undefined, children: "icon" }), (el) => el.props.testID === "pressInPlaceRoundFocus").length, 1);
  assert.deepEqual(findElements(roundToggle.runtime.render(roundToggle.PressInPlace, { label: "Toggle", round: false, onPress: () => undefined, children: "icon" }), (el) => el.props.testID === "pressInPlaceRoundFocus"), []);
  assert.deepEqual(findElements(roundToggle.runtime.render(roundToggle.PressInPlace, { label: "Toggle", round: true, onPress: () => undefined, children: "icon" }), (el) => el.props.testID === "pressInPlaceRoundFocus"), []);
});

test("pressing, press-in, long-pressing, and screen-reader activation all work while an Android round button is focused", () => {
  const harness = createPressInPlaceHarness("android");
  let presses = 0;
  let pressIns = 0;
  let longPresses = 0;
  let extraActions = 0;
  const props = {
    label: "Tabs",
    round: true,
    onPress: () => {
      presses++;
    },
    onPressIn: () => {
      pressIns++;
    },
    onLongPress: () => {
      longPresses++;
    },
    actions: [
      {
        name: "nextTab",
        label: "Next Tab",
        run: () => {
          extraActions++;
        },
      },
    ],
    children: "icon",
  };

  const initial = harness.runtime.render(harness.PressInPlace, props);
  (findElements(initial, (el) => el.type === harness.Pressable)[0]!.props.onFocus as () => void)();

  const focusedTree = harness.runtime.render(harness.PressInPlace, props);
  const overlay = findElements(focusedTree, (el) => el.props.testID === "pressInPlaceRoundFocus")[0];
  assert.ok(overlay);
  assert.equal(overlay.props.pointerEvents, "none");

  const pressable = findElements(focusedTree, (el) => el.type === harness.Pressable)[0]!;
  (pressable.props.onPressIn as () => void)();
  (pressable.props.onPress as () => void)();
  (pressable.props.onLongPress as () => void)();
  (pressable.props.onAccessibilityAction as (event: { nativeEvent: { actionName: string } }) => void)({ nativeEvent: { actionName: "activate" } });
  (pressable.props.onAccessibilityAction as (event: { nativeEvent: { actionName: string } }) => void)({ nativeEvent: { actionName: "nextTab" } });

  assert.equal(pressIns, 1);
  assert.equal(presses, 2);
  assert.equal(longPresses, 1);
  assert.equal(extraActions, 1);
});

function createConsumerHarness() {
  const PressInPlaceTag = Symbol("PressInPlace");
  const Stub = (name: string) => Symbol(name);
  const rn = createReactNativeStub("android");
  const reanimated = createReanimatedStub();
  const gestureHandler = createGestureHandlerStub();
  const haptics = { barPress: () => undefined };
  const newTabCalls = { count: 0 };
  const pageMenuOpens = { count: 0 };

  const uiBarrel = {
    BarPlusGlyph: Stub("BarPlusGlyph"),
    ChromeSurface: Stub("ChromeSurface"),
    LoadWash: Stub("LoadWash"),
    PlateInk: Stub("PlateInk"),
    PlatePlusGlyph: Stub("PlatePlusGlyph"),
    PlateSymbol: Stub("PlateSymbol"),
    PlateSystemGlyph: Stub("PlateSystemGlyph"),
    PressInPlace: PressInPlaceTag,
    Symbol: Stub("Symbol"),
    barGlyphLayout: { circle: { pointSize: 16, weight: "medium", side: 18 } },
    capsule: (size: number) => size / 2,
    chromeLayout: { barCastsShadow: true, barSideInset: 16 },
    controlSize: { bar: 44 },
    floatingBarLayout: { control: 44, gap: 10, glyph: 19, menuSymbol: 18, siteIcon: 14, addressSpacing: 8, addressLead: 14 },
    iconRoles: { newTab: "plus" },
    startLayout: { circleGlyph: 18 },
    tabsMotion: { barCollapse: {}, barCollapseReduced: 150 },
    useReduceMotion: () => false,
    useProfileLook: () => ({}),
    useWashTint: () => "rgba(0,0,0,0.08)",
  };

  const renderComponent = (filePath: string, exportName: string, extraMocks: Record<string, unknown>, props: Record<string, unknown>): ElementNode[] => {
    const runtime = createHookRuntime();
    const mod = loadTsxModule(filePath, {
      react: runtime.react,
      "react-native": rn,
      "react-native-reanimated": reanimated,
      "react-native-gesture-handler": gestureHandler,
      "../../state/app/haptics": { haptics },
      "../ui": uiBarrel,
      "../ui/PressInPlace": { PressedGlyph: Stub("PressedGlyph"), pressedScale: () => 1, usePressTouch: () => ({ held: { value: 0 }, touch: {} }) },
      ...extraMocks,
    });
    const component = mod[exportName] as (p: Record<string, unknown>) => unknown;
    const tree = runtime.render(component, props);
    return findElements(
      tree,
      (el) => el.type === PressInPlaceTag,
      (renderProp) => renderProp({ onLongPress: () => undefined, screenReaderActions: [], chrome: { foreground: "#000000", notSecure: "#FF3B30" }, roles: {} }),
    );
  };

  return { renderComponent, newTabCalls, pageMenuOpens, Stub };
}

test("all glass bar button consumers wire round={true} to PressInPlace and activate the Android round focus overlay", () => {
  const { renderComponent, newTabCalls, pageMenuOpens, Stub } = createConsumerHarness();
  let startPressed = 0;
  let glassPressed = 0;
  let tabsPressed = 0;
  let backPressed = 0;
  let forwardPressed = 0;

  const startButtons = renderComponent(
    START_BAR_BUTTONS_PATH,
    "StartCircleButton",
    {
      "../ui/sfSymbolNames": { SF_SYMBOL_NAMES: { gearshape: "gearshape" } },
      "../settings/UpdateDot": { NoticeDot: Stub("NoticeDot"), dotBesideGlyph: () => ({}), withUpdateWords: (label: string) => label },
      "../browsing/BarGlass": { BarGlass: Stub("BarGlass") },
      "../tabs/ChromeButtons": { FadingGlyphs: Stub("FadingGlyphs") },
    },
    { icon: "gearshape", label: "Settings", testID: "startSettings", dark: false, incognito: false, onPress: () => { startPressed++; } },
  );
  assert.equal(startButtons.length, 1);

  const chromeExtras = {
    "../../state/browse/store": {
      newIncognitoTab: () => undefined,
      newRegularTab: () => undefined,
      newTab: () => { newTabCalls.count++; },
      reopenLastClosed: () => undefined,
    },
    "../../state/browse/tabMenus": { menuOpenedHaptic: () => undefined },
    "../../state/tabs/hooks": { useCanReopen: () => false, useIncognito: () => false },
    "../../lib/sharedWords": { actionWords: { newTab: "New Tab", newIncognitoTab: "New Incognito Tab" } },
    "../ui/MenuTrigger": { MenuTrigger: Stub("MenuTrigger") },
    "../browsing/ChromeGlass": { ChromeGlass: Stub("ChromeGlass") },
    "../browsing/PlusSurface": { PlusSurface: Stub("PlusSurface") },
    "../browsing/BarGlass": { usePlusTint: () => ({ glass: null }) },
    "../browsing/barTint": { usePlusMenuSpace: () => null },
  };

  const glassCircleButtons = renderComponent(
    CHROME_BUTTONS_PATH,
    "GlassCircleButton",
    chromeExtras,
    { icon: "magnifyingglass", label: "Search", testID: "deckSearch", dark: false, onPress: () => { glassPressed++; } },
  );
  assert.equal(glassCircleButtons.length, 1);

  const plusMenuButtons = renderComponent(
    CHROME_BUTTONS_PATH,
    "PlusMenuButton",
    chromeExtras,
    { width: 44, label: "New Tab", testID: "deckPlus", dark: false, place: {} },
  );
  assert.equal(plusMenuButtons.length, 1);

  const floatingBarExtras = {
    "../../state/search/store": { searchState: () => ({ open: false }) },
    "../../platform/lab": { markShownFrame: () => undefined },
    "../../state/browse/tabSwitch": { tabSwitchCuts: () => false },
    "../../state/browse/deckPull": {
      pageBarPreviewShown: { value: 0 },
      barReturnedToPage: () => undefined,
      deckPull: { cut: { value: false }, warm: { value: false }, barBack: { value: 0 }, shrink: { value: 0 }, stage: { value: 0 } },
    },
    "../../state/browse/store": {
      canCutDeckFromTap: () => false,
      cutDeckFromTabsTap: () => undefined,
      tabsPressedOnPhone: (_phone: number, run: () => void) => run(),
      useBrowse: { getState: () => ({ surface: "browsing" }) },
    },
    "../../state/browse/deckTurn": { deckTurn: { phone: { value: 0 } } },
    "../ui/coverFocus": { focusForScreenReader: () => () => undefined },
    "../../state/search/standbyReveal": {
      IDLE_PLUS_TOUCH: {},
      isTouchRelease: () => false,
      NO_EARLY_REVEAL: {},
      plusTouchDown: (touch: unknown) => touch,
      plusTouchUp: (touch: unknown) => ({ touch, accepted: false }),
      pressWithReveal: (_reveal: unknown, run: () => void) => run(),
      revealStandbyOnPress: () => ({}),
      useStandbyLayout: () => ({}),
    },
    "../../state/tabs/store": { currentTabs: () => ({ selectedId: "t1" }) },
    "./barReturn": {
      useBarReturn: () => ({
        centreGlass: { shown: true, shownMs: 0 },
        sidesGlass: { shown: true, shownMs: 0 },
        plusGlass: { shown: true, shownMs: 0 },
        plusShown: true,
        ids: { anchor: "a", face: "f", plusAnchor: "p", plusFace: "pf" },
        leading: {},
        trailing: {},
        sidesShown: true,
        centreShown: true,
        leadingGlyphs: {},
        trailingGlyphs: {},
        centreGlyphs: {},
      }),
    },
    "./PlusSurface": { PlusSurface: Stub("PlusSurface"), usePlusSystemGlass: () => false },
    "./AddressFace": { AddressFace: Stub("AddressFace"), AddressLeaf: Stub("AddressLeaf"), DestinationFallbackLeaf: Stub("DestinationFallbackLeaf") },
    "./DownloadIndicator": { DownloadIndicator: Stub("DownloadIndicator") },
    "../../state/browse/destination": {
      destination: { id: { value: "" } },
      destinationAddresses: { value: {} },
      destinationLeafShows: () => false,
      destinationStandsIn: () => false,
    },
    "../ui/UiFrameMark": { UiFrameMark: Stub("UiFrameMark"), uiFrameMarkStyle: {} },
    "./NotSecureLock": { NotSecureLock: Stub("NotSecureLock") },
    "./tabsMenu": { TabsMenuTrigger: Stub("TabsMenuTrigger") },
    "./addressMenu": { AddressMenuTrigger: Stub("AddressMenuTrigger"), BrowsingPlusMenuTrigger: Stub("BrowsingPlusMenuTrigger") },
    "../../state/search/omnibox": { display: () => ({ host: "example.com" }) },
    "./barWords": { newTabLabel: (isPrivate: boolean) => (isPrivate ? "New Incognito Tab" : "New Tab") },
    "./pageMenuOpener": {
      openPageMenuFrom: (_getRef: () => unknown, onMore: () => void) => {
        pageMenuOpens.count++;
        onMore();
      },
    },
    "../ui/IncognitoSpecs": { privateMark: {} },
    "../ui/motion": { glassFadeMs: 180 },
    "./HostPill": { useFoldGlyphs: () => ({}) },
    "./BarGlass": { BarGlass: Stub("BarGlass"), barMergeTravel: () => 0, useBarSystemGlass: () => false, usePlusTint: () => ({ glass: null }) },
    "../../state/search/searchTiming": { useGlassTrace: () => undefined },
    "./BottomBar": { TabStack: Stub("TabStack") },
    "../ui/FabricCatchUp": { FabricCatchUp: Stub("FabricCatchUp") },
    "../../lib/addressSecurity": { pageIsInsecure: () => false },
    "../../state/browse/hooks": { useDeckOwnsBar: () => false, usePageInsecure: () => false },
    "../../state/page/hooks": { usePageBusy: () => false },
    "./PagePull": { PullGhost: Stub("PullGhost"), PullGlyphs: Stub("PullGlyphs") },
    "../tabs/DeckBarGlyphs": {
      DeckLeadingGlyph: Stub("DeckLeadingGlyph"),
      PlusGlyph: Stub("PlusGlyph"),
      SearchTabsGlyph: Stub("SearchTabsGlyph"),
      SearchTabsGlyphs: Stub("SearchTabsGlyphs"),
    },
    "../../lib/bottomBarSpan": { DUO_PLUS_ABOVE: 54 },
    "../../lib/barNavLayout": barNavLayout,
    "../../lib/sharedWords": { pageWords: { untitledTab: "Untitled" } },
  };

  const tab = { id: "t1", url: "https://example.com", title: "Example", isPrivate: false, faviconUrl: null };
  let morePressed = 0;

  const floatingBarMenuButtons = renderComponent(
    FLOATING_BAR_PATH,
    "FloatingBar",
    floatingBarExtras,
    {
      tab,
      order: [tab],
      roles: {},
      dark: false,
      canGoBack: true,
      canGoForward: false,
      onTabs: () => undefined,
      onTabsMenu: () => undefined,
      onStep: () => undefined,
      onAddress: () => undefined,
      onBack: () => undefined,
      onForward: () => undefined,
      onMore: () => { morePressed++; },
    },
  );
  assert.equal(floatingBarMenuButtons.length, 1);
  assert.equal(floatingBarMenuButtons[0]!.props.label, "Page Menu");

  const floatingTabsButtons = renderComponent(
    FLOATING_BAR_PATH,
    "FloatingTabsButton",
    floatingBarExtras,
    {
      tab,
      order: [tab],
      roles: {},
      dark: false,
      testID: "floatingBarTabs",
      onTabs: () => { tabsPressed++; },
      onTabsMenu: () => undefined,
      onStep: () => undefined,
    },
  );
  assert.equal(floatingTabsButtons.length, 1);
  assert.equal(floatingTabsButtons[0]!.props.label, "Tabs");

  const floatingNavButtons = renderComponent(
    FLOATING_BAR_PATH,
    "FloatingNavButton",
    floatingBarExtras,
    {
      tab,
      dark: false,
      testID: "floatingBarNav",
      canGoBack: true,
      canGoForward: true,
      onBack: () => { backPressed++; },
      onForward: () => { forwardPressed++; },
    },
  );
  assert.equal(floatingNavButtons.length, 2);
  assert.equal(floatingNavButtons[0]!.props.label, "Back");
  assert.equal(floatingNavButtons[1]!.props.label, "Forward");

  const consumers = [
    { name: "StartCircleButton", element: startButtons[0]!, readCalls: () => startPressed },
    { name: "GlassCircleButton", element: glassCircleButtons[0]!, readCalls: () => glassPressed },
    { name: "PlusMenuButton", element: plusMenuButtons[0]!, readCalls: () => newTabCalls.count },
    { name: "FloatingBar Page Menu", element: floatingBarMenuButtons[0]!, readCalls: () => morePressed },
    { name: "FloatingTabsButton", element: floatingTabsButtons[0]!, readCalls: () => tabsPressed },
    { name: "FloatingNavButton Back", element: floatingNavButtons[0]!, readCalls: () => backPressed },
    { name: "FloatingNavButton Forward", element: floatingNavButtons[1]!, readCalls: () => forwardPressed },
  ];

  for (const consumer of consumers) {
    assert.equal(consumer.element.props.round, true, `${consumer.name} must pass round to PressInPlace`);
    assert.equal(consumer.element.props.scales, false, `${consumer.name} must not squish high-frequency bar controls on press`);
    const harness = createPressInPlaceHarness("android");
    const unfocused = harness.runtime.render(harness.PressInPlace, consumer.element.props);
    const pressable = findElements(unfocused, (el) => el.type === harness.Pressable)[0]!;
    assert.deepEqual(pressable.props.android_ripple, SYSTEM_SQUARE_FOCUS_OFF, `${consumer.name} disables native square focus`);

    (pressable.props.onFocus as () => void)();
    const focused = harness.runtime.render(harness.PressInPlace, consumer.element.props);
    const overlay = findElements(focused, (el) => el.props.testID === "pressInPlaceRoundFocus")[0];
    assert.ok(overlay, `${consumer.name} renders round focus overlay on Android focus`);
    assert.equal(overlay.props.pointerEvents, "none", `${consumer.name} focus overlay does not intercept touches`);
    assert.equal(flattenStyle(overlay.props.style).borderRadius, 9999, `${consumer.name} focus overlay uses capsule radius`);

    const beforePress = consumer.readCalls();
    (findElements(focused, (el) => el.type === harness.Pressable)[0]!.props.onPress as () => void)();
    assert.equal(consumer.readCalls(), beforePress + 1, `${consumer.name} still activates while focused`);

    (findElements(focused, (el) => el.type === harness.Pressable)[0]!.props.onBlur as () => void)();
    const blurred = harness.runtime.render(harness.PressInPlace, consumer.element.props);
    assert.deepEqual(findElements(blurred, (el) => el.props.testID === "pressInPlaceRoundFocus"), [], `${consumer.name} clears overlay on blur`);
  }
  assert.equal(pageMenuOpens.count, 1);
});

test("PressInPlace composes caller transforms with press scale instead of replacing them", () => {
  const harness = createPressInPlaceHarness("ios");
  const tree = harness.runtime.render(harness.PressInPlace, {
    label: "Back",
    onPress: () => undefined,
    style: [{ opacity: 0.9 }, { transform: [{ translateX: 12 }, { rotate: "90deg" }] }],
    children: "icon",
  });
  const face = findElements(tree, (el) => el.props.testID === "pressInPlaceFace")[0];
  assert.ok(face, "renders pressInPlaceFace");
  const flat = flattenStyle(face.props.style);
  assert.deepEqual(flat.transform, [{ translateX: 12 }, { rotate: "90deg" }, { scale: 1 }]);
});

test("PressInPlace with scales={false} and pressedLook with scales=false never squish high-frequency controls", () => {
  const runtime = createHookRuntime();
  const rn = createReactNativeStub("ios");
  const animatedStyles: Record<string, unknown>[] = [];
  const reanimated = {
    ...createReanimatedStub(),
    useSharedValue: () => ({ value: 1 }),
    useAnimatedStyle: (fn: () => Record<string, unknown>) => {
      const style = fn();
      animatedStyles.push(style);
      return style;
    },
  };
  const mod = loadTsxModule(PRESS_IN_PLACE_PATH, {
    react: runtime.react,
    "react-native": rn,
    "react-native-gesture-handler": createGestureHandlerStub(),
    "react-native-reanimated": reanimated,
    "../../state/app/haptics": { prepareHaptic: () => undefined },
    "./contrast": { useReduceMotion: () => false },
    "./motion": { pressMotion: { down: { duration: 80 }, up: { duration: 150 } } },
    "./pressFeedback": {},
    "./screenReaderActions": loadScreenReaderActions(rn),
    "./theme": { useTheme: () => ({ rowPressed: "rgba(0,0,0,0.06)" }) },
    "./tokens": { ink: { clear: "#00000000" }, press: { textOpacity: 0.35, iconOpacity: 0.35, filledOpacity: 0.8, textScale: 0.97, iconScale: 0.93, filledScale: 0.97, glyphScale: 0.94 } },
  });
  const PressInPlace = mod.PressInPlace as (props: Record<string, unknown>) => unknown;
  runtime.render(PressInPlace, { label: "Tabs", scales: false, dims: "glyph", round: true, onPress: () => undefined, children: "icon" });
  assert.deepEqual(animatedStyles.at(-1)!.transform, [{ scale: 1 }]);
  runtime.render(PressInPlace, { label: "Page Menu", scales: false, dims: "button", round: true, onPress: () => undefined, children: "icon" });
  assert.deepEqual(animatedStyles.at(-1)!.transform, [{ scale: 1 }]);

  const feedback = loadTsxModule(resolve(UI_DIR, "pressFeedback.tsx"), {
    react: runtime.react,
    "react-native": rn,
    "./contrast": { useReduceMotion: () => false },
    "./theme": { useTheme: () => ({ rowPressed: "rgba(0,0,0,0.06)" }) },
    "./tokens": { press: { textOpacity: 0.35, iconOpacity: 0.35, filledOpacity: 0.8, disabledOpacity: 0.4, textScale: 0.97, iconScale: 0.93, filledScale: 0.97 } },
  });
  const pressedLook = feedback.pressedLook as (kind: string, pressed: boolean, disabled: boolean, rowPressed: string, reduceMotion?: boolean, scales?: boolean) => Record<string, unknown> | null;
  assert.deepEqual(pressedLook("text", true, false, "rgba(0,0,0,0.06)", false, false), { opacity: 0.35 });
  assert.deepEqual(pressedLook("icon", true, false, "rgba(0,0,0,0.06)", false, false), { opacity: 0.35 });
});

test("high-frequency press tokens preserve size and the retained filled look dims with Reduce Motion", () => {
  const tokens = pressTokensUnderTest();
  const press = tokens.press as Record<string, number>;
  for (const control of ["textScale", "iconScale", "filledScale", "glyphScale"]) assert.equal(press[control], 1, control);
  const feedback = loadTsxModule(resolve(UI_DIR, "pressFeedback.tsx"), {
    react: {},
    "react-native": createReactNativeStub("android"),
    "./contrast": {},
    "./theme": {},
    "./tokens": tokens,
  });
  const pressedLook = feedback.pressedLook as (kind: string, pressed: boolean, disabled: boolean, rowPressed: string, reduceMotion: boolean) => unknown;
  assert.deepEqual(pressedLook("filled", true, false, "", true), { opacity: 0.8 });
});

test("Press keeps a dimmed Space mark distinct at rest and when pressed", () => {
  const runtime = createHookRuntime();
  const held = { value: 0 };
  const { Press } = loadTsxModule(resolve(UI_DIR, "Press.tsx"), {
    react: runtime.react,
    "react-native": createReactNativeStub("ios"),
    "react-native-gesture-handler": createGestureHandlerStub(),
    "react-native-reanimated": createReanimatedStub(),
    "./contrast": { useReduceMotion: () => true },
    "./PressInPlace": { pressedOpacity: (_kind: string, down: number) => down ? 0.35 : 1, usePressTouch: () => ({ held, touch: {} }) },
    "./pressStyleSplit": pressStyleSplit,
    "./theme": { useTheme: () => ({}) },
    "./tokens": pressTokensUnderTest(),
  }) as { Press: (props: Record<string, unknown>) => unknown };
  const props = { kind: "icon", style: { opacity: 0.35 }, children: "mark" };
  const faceOpacity = () => {
    const [face] = findElements(runtime.render(Press, props), (element) => element.props.collapsable === false);
    assert.ok(face);
    return flattenStyle(face.props.style).opacity;
  };
  assert.equal(faceOpacity(), 0.35);
  held.value = 1;
  assert.equal(faceOpacity(), 0.35 * 0.35);
});

test("a twenty millisecond reduced-motion tap holds feedback for seventy more milliseconds", (t) => {
  const callbacks = new Map<string, (event: unknown, manager?: unknown) => void>();
  const gesture = chainableGesture();
  for (const name of ["onTouchesDown", "onTouchesUp"]) {
    gesture[name] = (callback: (event: unknown, manager?: unknown) => void) => {
      callbacks.set(name, callback);
      return gesture;
    };
  }
  const delayed: unknown[][] = [];
  const rn = createReactNativeStub("android");
  const runtime = createHookRuntime();
  const reanimated = {
    ...createReanimatedStub(),
    ReduceMotion: { Never: "never" },
    withTiming: (to: number, config: unknown) => ({ to, config }),
    withDelay: (...args: unknown[]) => {
      delayed.push(args);
      return 1;
    },
  };
  const { usePressTouch } = loadTsxModule(PRESS_IN_PLACE_PATH, {
    react: runtime.react,
    "react-native": rn,
    "react-native-gesture-handler": { Gesture: { Manual: () => gesture } },
    "react-native-reanimated": reanimated,
    "../../state/app/haptics": {},
    "./contrast": {},
    "./motion": motionUnderTest(),
    "./screenReaderActions": {},
    "./theme": {},
    "./tokens": pressTokensUnderTest(),
  }) as { usePressTouch: (id: string, disabled: boolean, reduced: boolean) => { held: { value: number } } };
  const now = t.mock.method(Date, "now", () => 100);
  const { held } = usePressTouch("test", false, true);
  callbacks.get("onTouchesDown")!({ changedTouches: [{ absoluteX: 0, absoluteY: 0 }] });
  assert.equal(held.value, 1);
  now.mock.mockImplementation(() => 120);
  callbacks.get("onTouchesUp")!({}, { fail: () => undefined });
  assert.equal(held.value, 1);
  assert.deepEqual(delayed, [[70, { to: 0, config: { duration: 0, reduceMotion: "never" } }, "never"]]);
});

test("a slop field accessory attaches press feedback to its expanded touch target", () => {
  const runtime = createHookRuntime();
  const rn = createReactNativeStub("android");
  const touch = chainableGesture();
  let feedbackSlop: unknown;
  touch.hitSlop = (slop: unknown) => {
    feedbackSlop = slop;
    return touch;
  };
  const gestureHandler = { ...createGestureHandlerStub(), Gesture: { Manual: () => touch } };
  const tokens = pressTokensUnderTest();
  const mocks = {
    react: runtime.react,
    "react-native": rn,
    "react-native-gesture-handler": gestureHandler,
    "react-native-reanimated": createReanimatedStub(),
    "../../state/app/haptics": {},
    "./contrast": { useReduceMotion: () => true },
    "./motion": motionUnderTest(),
    "./pressStyleSplit": pressStyleSplit,
    "./screenReaderActions": {},
    "./theme": { useTheme: () => ({}) },
    "./tokens": tokens,
  };
  const pressInPlace = loadTsxModule(PRESS_IN_PLACE_PATH, mocks);
  const press = loadTsxModule(resolve(UI_DIR, "Press.tsx"), { ...mocks, "./PressInPlace": pressInPlace });
  const { FieldAccessory } = loadTsxModule(resolve(UI_DIR, "FieldControls.tsx"), {
    ...mocks, "./Press": press, "./PressInPlace": pressInPlace, "./hitTarget": hitTarget, "./Symbol": { Symbol: "Symbol" },
  }) as { FieldAccessory: (props: Record<string, unknown>) => ElementNode };
  const accessory = FieldAccessory({ icon: "xmark", label: "Clear", layout: "slop" });
  const detector = runtime.render(accessory.type as (props: ElementNode["props"]) => ElementNode, accessory.props) as ElementNode;
  assert.equal(detector.type, gestureHandler.GestureDetector);
  assert.equal(detector.props.gesture, touch);
  const [target] = directChildrenOf(detector) as ElementNode[];
  assert.equal(target?.type, rn.Pressable);
  assert.deepEqual(target.props.hitSlop, { top: 14, bottom: 14, left: 14, right: 14 });
  assert.deepEqual(feedbackSlop, target.props.hitSlop);
  const [face] = directChildrenOf(target) as ElementNode[];
  assert.equal(flattenStyle(face?.props.style).height, 20);
});

test("the classic reduced-motion toggle switches the knob position while the fill is still fading", () => {
  const rn = createReactNativeStub("android");
  const reanimated = { ...createReanimatedStub(), useSharedValue: () => ({ value: 0.4 }) };
  const runtime = createHookRuntime();
  const { ToggleTrack } = loadTsxModule(resolve(UI_DIR, "Toggle.tsx"), {
    react: runtime.react,
    "react-native": rn,
    "react-native-reanimated": reanimated,
    "./contrast": { useReduceMotion: () => true },
    "./design": { useDesign: () => "classic" },
    "./MaterialSurfaces": {},
    "./motion": motionUnderTest(),
    "./Press": {},
    "./theme": { useTheme: () => ({ switchOn: "green", switchOff: "grey" }) },
    "./tokens": pressTokensUnderTest(),
  }) as { ToggleTrack: (props: { value: boolean }) => ElementNode };
  for (const value of [false, true]) {
    const track = ToggleTrack({ value });
    const render = track.type as (props: typeof track.props) => ElementNode;
    const [fill, knob] = directChildrenOf(runtime.render(render, track.props) as ElementNode) as ElementNode[];
    assert.ok(fill && knob);
    assert.equal(flattenStyle(fill.props.style).opacity, 0.4);
    assert.deepEqual(flattenStyle(knob.props.style).transform, [{ translateX: value ? 20 : 0 }]);
  }
});

function captureGesture(names: string[]) {
  const callbacks = new Map<string, (...args: unknown[]) => void>();
  const gesture = chainableGesture();
  for (const name of names) {
    gesture[name] = (callback: (...args: unknown[]) => void) => {
      callbacks.set(name, callback);
      return gesture;
    };
  }
  return {
    gesture,
    fire: (name: string, ...args: unknown[]) => {
      const callback = callbacks.get(name);
      assert.ok(callback, name);
      callback(...args);
    },
  };
}

type Timing = { target: number; duration: number; done?: (finished: boolean) => void };

function createMotionHarness(reduceMotion: { value: boolean }) {
  const runtime = createHookRuntime();
  const effects: (() => void)[] = [];
  const animations = new Map<object, (fraction: number) => void>();
  const springs: { to: number; config: { velocity: number } }[] = [];
  const react = {
    ...runtime.react,
    useEffect: (effect: () => (() => void) | void, deps: readonly unknown[]) => {
      const cleanup = runtime.react.useRef<(() => void) | void>(undefined);
      runtime.react.useMemo(() => {
        effects.push(() => {
          cleanup.current?.();
          cleanup.current = effect();
        });
      }, deps);
    },
  };
  const reanimated = {
    ...createReanimatedStub(),
    ReduceMotion: { Never: "never" },
    cancelAnimation: (value: object) => { animations.delete(value); },
    useAnimatedReaction: (read: () => number, apply: (value: number) => void) => apply(read()),
    useAnimatedScrollHandler: () => undefined,
    useDerivedValue: (read: () => unknown) => ({ get value() { return read(); } }),
    useSharedValue: <T,>(initial: T) => runtime.react.useMemo(() => {
      let value = initial;
      const shared = {
        get value() { return value; },
        set value(next: T | Timing) {
          animations.delete(shared);
          if (typeof next === "object" && next !== null && "target" in next && "duration" in next) {
            const animation = next as Timing;
            const from = Number(value);
            animations.set(shared, (fraction) => {
              value = (from + (animation.target - from) * fraction) as T;
              if (fraction === 1) {
                animations.delete(shared);
                animation.done?.(true);
              }
            });
          } else value = next;
        },
      };
      return shared;
    }, []),
    withTiming: (target: number, config: { duration: number; reduceMotion?: string }, done?: Timing["done"]) => {
      if (config.duration > 0 && (!reduceMotion.value || config.reduceMotion === "never")) return { target, duration: config.duration, done };
      done?.(true);
      return target;
    },
    withSpring: (to: number, config: { velocity: number }) => {
      springs.push({ to, config });
      return to;
    },
  };
  return {
    react,
    reanimated,
    springs,
    render: (component: (props: Record<string, unknown>) => unknown, props: Record<string, unknown>) => {
      const tree = runtime.render(component, props);
      for (const effect of effects.splice(0)) effect();
      return tree;
    },
    advance: (fraction: number) => {
      for (const sample of [...animations.values()]) sample(fraction);
    },
  };
}

function sheetHarness(reduceMotion: { value: boolean }, material: boolean) {
  const harness = createMotionHarness(reduceMotion);
  const pan = captureGesture(["onStart", "onUpdate", "onEnd", "onFinalize"]);
  pan.gesture.manualActivation = pan.gesture.activeOffsetY = pan.gesture.failOffsetX = () => pan.gesture;
  const materialTokens = loadTsxModule(resolve(UI_DIR, "materialTokens.ts"), {
    "react-native-reanimated": { ...harness.reanimated, Easing: EASING_STUB },
    "../../lib/barPillLayout": { materialBottomBar: { inset: 0, height: 56, field: 36 } },
  });
  const mocks = {
    react: harness.react,
    "react-native": { ...createReactNativeStub("android"), useWindowDimensions: () => ({ height: 812, width: 400 }), BackHandler: { addEventListener: () => ({ remove: () => undefined }) } },
    "react-native-gesture-handler": { Gesture: { Pan: () => pan.gesture } },
    "react-native-reanimated": harness.reanimated,
    "react-native-safe-area-context": { useSafeAreaInsets: () => ({ top: 0, left: 0, right: 0, bottom: 0 }) },
    "../../lib/bottomBarSpan": bottomBarSpan,
    "../../lib/sheetDrag": sheetDrag,
    "../../lib/sheetFrame": sheetFrame,
    "../../lib/sheetPresence": sheetPresence,
    "../../lib/trayMotion": trayMotion,
    "../../lib/color": { withAlpha: () => "" },
    "../../state/app/displayCorner": { screenCornerRadius: () => 0 },
    "../../state/app/interactionPerf": { interactionPerfEnabled: () => false },
    "./motion": motionUnderTest(),
    "./coverFocus": { useCoverFocus: () => undefined },
    "./contrast": { useReduceMotion: () => reduceMotion.value },
    "./design": { useDesign: () => material ? "material" : "classic" },
    "./materialRoles": { MATERIAL_STATE: {} },
    "./materialTheme": { useMaterialTheme: () => ({ scheme: {} }) },
    "./materialTokens": materialTokens,
    "./FabricCatchUp": {},
    "./Menu": { MenuFrostProvider: {} },
    "./theme": {},
    "./tokens": { floatingPanelLayout: { inset: 0 }, sheetInk: {}, sheetLayout: { iPhoneTopGap: 0 }, tabsLayout: {} },
    "./GesturePressable": {},
    "./Overlay": {},
    "./Symbol": {},
    "../../lib/sharedWords": { dismissWords: {} },
    "@ardia/phone-native": { predictiveBack: { isNative: () => false } },
  };
  return {
    ...harness,
    pan,
    load: (file: string, name: string) => loadTsxModule(resolve(UI_DIR, file), mocks)[name] as (props: Record<string, unknown>) => unknown,
  };
}

function fullSheetHarness(reduceMotion: { value: boolean }, material = false) {
  const harness = sheetHarness(reduceMotion, material);
  const FullSheet = harness.load("FullSheet.tsx", "FullSheet");
  const progress = { value: 0 };
  let dismissed = 0;
  let sheet: string | null = "settings";
  const render = (target: string | null = sheet) => {
    sheet = target;
    const tree = harness.render(FullSheet, { sheet, warm: "settings", onDismiss: () => dismissed++, progress, children: () => null });
    const [surface] = findElements(tree, (element) => element.props.testID === "fullSheet");
    assert.ok(surface);
    return flattenStyle(surface.props.style);
  };
  render();
  harness.advance(1);
  const pan = (distance: number) => {
    harness.pan.fire("onStart");
    harness.pan.fire("onUpdate", { translationY: distance });
  };
  const end = (velocity: number, success = true) => harness.pan.fire("onEnd", { velocityY: velocity }, success);
  return { ...harness, render, drag: pan, end, progress, dismissed: () => dismissed };
}

test("an Android Material full sheet keeps a drag release's velocity for both dismissal and return", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const sheet = fullSheetHarness({ value: false }, true);
  sheet.drag(90);
  sheet.end(-432);
  assert.equal(sheet.springs.at(-1)?.to, 0);
  assert.equal(sheet.springs.at(-1)?.config.velocity, -432);
  sheet.drag(200);
  sheet.end(1400);
  assert.equal(sheet.dismissed(), 1);
  sheet.render(null);
  assert.equal(sheet.springs.at(-1)?.to, 812);
  assert.equal(sheet.springs.at(-1)?.config.velocity, 1400);
});

test("a short or cancelled reduced-motion drag settles from the current offset", () => {
  const sheet = fullSheetHarness({ value: true });
  for (const cancelled of [false, true]) {
    sheet.drag(100);
    sheet.end(0, !cancelled);
    sheet.pan.fire("onFinalize", {}, !cancelled);
    assert.deepEqual(sheet.render().transform, [{ translateY: 100 }]);
    sheet.advance(0.5);
    assert.deepEqual(sheet.render().transform, [{ translateY: 50 }]);
    sheet.advance(1);
    assert.deepEqual(sheet.render().transform, [{ translateY: 0 }]);
  }
});

test("reopening a reduced-motion sheet mid-fade keeps its offset until it begins settling", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const sheet = fullSheetHarness({ value: true });
  sheet.drag(250);
  sheet.end(0);
  sheet.render(null);
  sheet.advance(0.5);
  assert.equal(sheet.render().opacity, 0.5);
  sheet.render("settings");
  assert.deepEqual(sheet.render().transform, [{ translateY: 250 }]);
  assert.equal(sheet.render().opacity, 0.5);
  sheet.advance(0.5);
  assert.deepEqual(sheet.render().transform, [{ translateY: 125 }]);
  assert.equal(sheet.render().opacity, 0.75);
  sheet.advance(1);
  assert.deepEqual(sheet.render().transform, [{ translateY: 0 }]);
  assert.equal(sheet.render().opacity, 1);
});

test("a warm classic sheet closed with Reduce Motion stays hidden when the setting turns off", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const reduceMotion = { value: true };
  const sheet = fullSheetHarness(reduceMotion);
  sheet.render(null);
  sheet.advance(1);
  assert.equal(sheet.render().opacity, 0);
  assert.equal(sheet.progress.value, 0);
  reduceMotion.value = false;
  assert.equal(sheet.render().opacity, 0);
  assert.equal(sheet.progress.value, 0);
  sheet.render("settings");
  assert.equal(sheet.render().opacity, 1);
  assert.equal(sheet.progress.value, 1);
});

test("the reduced-motion docked bar fades in place and the dragged sheet and bar fade from their release position", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const harness = sheetHarness({ value: true }, true);
  const MaterialSheet = harness.load("MaterialSurfaces.tsx", "MaterialSheet");
  let hidden = 0;
  let dismissed = 0;
  const scrollY = { value: 0 };
  const render = (open: boolean) => {
    const tree = harness.render(MaterialSheet, {
      open,
      dockedBar: () => null,
      expandableList: { scrollY, compactMaxHeight: 400 },
      onDismiss: () => dismissed++,
      onHidden: () => hidden++,
    });
    const [sheet] = findElements(tree, (element) => element.props.testID === "materialSheet");
    const [bar] = findElements(tree, (element) => element.props.testID === "materialSheetDockedBar");
    assert.ok(sheet && bar);
    return { sheet: flattenStyle(sheet.props.style), bar: flattenStyle(bar.props.style) };
  };
  render(true);
  const initial = render(true);
  assert.equal(initial.sheet.opacity, 0);
  assert.equal(initial.bar.opacity, 0);
  assert.notDeepEqual(initial.bar.transform, [{ translateY: 0 }]);
  harness.advance(0.5);
  const halfway = render(true);
  assert.equal(halfway.sheet.opacity, 0.5);
  assert.equal(halfway.bar.opacity, 0.5);
  assert.deepEqual(halfway.sheet.transform, [{ translateY: 0 }]);
  assert.deepEqual(halfway.bar.transform, initial.bar.transform);
  harness.advance(1);
  assert.deepEqual(render(true).bar.transform, initial.bar.transform);

  harness.pan.fire("onStart");
  const release = { translationY: 100, velocityY: 1000 };
  harness.pan.fire("onUpdate", release);
  harness.pan.fire("onEnd", release, true);
  assert.equal(dismissed, 1);
  const dragged = render(true);
  assert.deepEqual(dragged.sheet.transform, [{ translateY: 100 }]);
  assert.notDeepEqual(dragged.bar.transform, initial.bar.transform);

  render(false);
  assert.deepEqual(render(false), dragged);
  harness.advance(0.5);
  const closing = render(false);
  assert.equal(closing.sheet.opacity, 0.5);
  assert.equal(closing.bar.opacity, 0.5);
  assert.deepEqual(closing.sheet.transform, dragged.sheet.transform);
  assert.deepEqual(closing.bar.transform, dragged.bar.transform);
  assert.equal(hidden, 0);
  harness.advance(1);
  assert.equal(render(false).sheet.opacity, 0);
  assert.equal(render(false).bar.opacity, 0);
  assert.equal(hidden, 1);
});

test("reopening an undocked Material sheet mid-fade settles from its current offset", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const harness = sheetHarness({ value: true }, true);
  const MaterialSheet = harness.load("MaterialSurfaces.tsx", "MaterialSheet");
  let hidden = 0;
  const render = (open: boolean) => {
    const tree = harness.render(MaterialSheet, { open, onDismiss: () => undefined, onHidden: () => hidden++ });
    const [sheet] = findElements(tree, (element) => element.props.testID === "materialSheet");
    assert.ok(sheet);
    return flattenStyle(sheet.props.style);
  };
  render(true);
  harness.advance(1);
  const release = { translationY: 250, velocityY: 0 };
  harness.pan.fire("onUpdate", release);
  harness.pan.fire("onEnd", release, true);
  render(false);
  harness.advance(0.5);
  const paused = render(false);
  assert.equal(paused.opacity, 0.5);
  assert.deepEqual(paused.transform, [{ translateY: 250 }]);

  render(true);
  assert.deepEqual(render(true), paused);
  harness.advance(0.5);
  const reopening = render(true);
  assert.equal(reopening.opacity, 0.75);
  assert.deepEqual(reopening.transform, [{ translateY: 125 }]);
  harness.advance(1);
  assert.equal(render(true).opacity, 1);
  assert.deepEqual(render(true).transform, [{ translateY: 0 }]);
  assert.equal(hidden, 0);
});

test("archive reveal clamps a swipe release moving away from its target", () => {
  const harness = createMotionHarness({ value: false });
  const pan = captureGesture(["onStart", "onUpdate", "onEnd"]);
  pan.gesture.activeOffsetX = pan.gesture.failOffsetY = () => pan.gesture;
  const tokens = pressTokensUnderTest();
  const { SwipeToDelete } = loadTsxModule(resolve(UI_DIR, "SwipeToDelete.tsx"), {
    react: harness.react,
    "react-native": createReactNativeStub("android"),
    "react-native-gesture-handler": { Gesture: { Pan: () => pan.gesture } },
    "react-native-reanimated": harness.reanimated,
    "../../lib/sheetDrag": sheetDrag,
    "../../state/app/haptics": {},
    "./motion": motionUnderTest(),
    "./contrast": { useReduceMotion: () => false },
    "./tokens": tokens,
    "./theme": { useTheme: () => ({}) },
    "./Press": {},
    "./Symbol": {},
  }) as { SwipeToDelete: (props: Record<string, unknown>) => unknown };
  harness.render(SwipeToDelete, { revealsOnly: true });
  const width = (tokens.swipeDeleteLayout as { revealWidth: number }).revealWidth;
  let from = 0;
  for (const [offset, velocity, target, seeded] of [
    [-width * 0.75, 400, -width, 0],
    [-width * 0.25, -400, 0, 0],
    [-width * 0.75, -400, -width, -400],
    [-width * 0.25, 400, 0, 400],
  ] as const) {
    pan.fire("onStart");
    pan.fire("onUpdate", { translationX: offset - from });
    pan.fire("onEnd", { translationX: offset - from, velocityX: velocity }, true);
    const spring = harness.springs.at(-1);
    assert.equal(spring?.to, target);
    assert.equal(spring?.config.velocity, seeded);
    from = target;
  }
});

function loadToastGesture(gesture: Record<string, unknown>, reanimated: Record<string, unknown>, store: Partial<typeof toastStore>, motion: Record<string, unknown>, pressInPlace: Record<string, unknown> = {}) {
  const host = loadTsxModule(resolve(COMPONENTS_DIR, "toasts/ToastHost.tsx"), {
    react: createHookRuntime().react,
    "react-native": createReactNativeStub("android"),
    "react-native-gesture-handler": { Gesture: { Manual: () => gesture } },
    "react-native-reanimated": reanimated,
    "react-native-safe-area-context": {},
    "../../lib/trayMotion": trayMotion,
    "../../lib/readableInk": {},
    "../../lib/deckGeometry": {},
    "../../state/app/haptics": {},
    "../../state/media/store": {},
    "../../state/browse/hooks": {},
    "../../state/tabs/hooks": {},
    "../../state/toasts/hooks": {},
    "../../state/toasts/placement": {},
    "../../state/toasts/touch": toastTouch,
    "../../state/toasts/semantics": {},
    "../../state/toasts/store": store,
    "../browsing/hostPillTokens": {},
    "../search/useKeyboardHeight": {},
    "../ui": pressTokensUnderTest(),
    "../ui/motion": motion,
    "../ui/PressInPlace": pressInPlace,
    "../ui/materialTokens": {},
    "../ui/theme": {},
    "./toastTokens": { toastGesture: {} },
    "../../state/app/displayCorner": {},
  });
  return host.toastTouchGesture as (values: Record<string, unknown>) => unknown;
}

test("a quick actionable toast tap holds dimming for the shared 90 ms", (t) => {
  const touchGesture = captureGesture(["onTouchesDown", "onTouchesUp", "onTouchesCancelled"]);
  const delayCalls: unknown[][] = [];
  const reanimated = {
    ...createReanimatedStub(),
    ReduceMotion: { Never: "never" },
    withTiming: (to: number, config: unknown) => ({ to, config }),
    withDelay: (...args: unknown[]) => {
      delayCalls.push(args);
      return 1;
    },
  };
  const motion = motionUnderTest();
  const pressInPlace = loadTsxModule(PRESS_IN_PLACE_PATH, {
    react: createHookRuntime().react,
    "react-native": createReactNativeStub("android"),
    "react-native-gesture-handler": {},
    "react-native-reanimated": reanimated,
    "../../state/app/haptics": {},
    "./contrast": {},
    "./motion": motion,
    "./screenReaderActions": {},
    "./theme": {},
    "./tokens": pressTokensUnderTest(),
  });
  const tapped: number[] = [];
  const createToastGesture = loadToastGesture(touchGesture.gesture, reanimated, { tapToast: (id) => tapped.push(id) }, motion, pressInPlace);
  const pressed = { value: 0 };
  const actionable = { value: true };
  const now = t.mock.method(Date, "now", () => 100);
  const event = { changedTouches: [{ absoluteX: 0, absoluteY: 0 }], numberOfTouches: 1 };
  const manager = { end: () => undefined, fail: () => undefined };
  for (const reduceMotion of [false, true]) {
    delayCalls.length = 0;
    createToastGesture({ id: 42, touch: { value: toastTouch.IDLE_TOAST_TOUCH }, drag: { value: 0 }, pressed, actionable, departing: { value: 0 }, reduceMotion });
    now.mock.mockImplementation(() => 100);
    touchGesture.fire("onTouchesDown", event, manager);
    assert.equal(pressed.value, 1);
    now.mock.mockImplementation(() => 120);
    touchGesture.fire("onTouchesUp", event, manager);
    assert.equal(pressed.value, 1);
    assert.deepEqual(delayCalls, [[70, { to: 0, config: (motion.reducedFade as (ms: number) => unknown)(0) }, "never"]]);
    now.mock.mockImplementation(() => 200);
    touchGesture.fire("onTouchesDown", event, manager);
    now.mock.mockImplementation(() => 290);
    touchGesture.fire("onTouchesUp", event, manager);
    assert.equal(pressed.value, 0);
    assert.equal(delayCalls.length, 1);
  }
  assert.deepEqual(tapped, [42, 42, 42, 42]);
});

test("a swipe dismissal queued on the UI thread leaves a replacement toast visible", (t) => {
  t.after(() => toastStore.dismissToast());
  const queued: (() => void)[] = [];
  const reanimated = {
    ...createReanimatedStub(),
    runOnJS: <Args extends unknown[]>(fn: (...args: Args) => void) => (...args: Args) => {
      queued.push(() => fn(...args));
    },
  };
  const gesture = captureGesture(["onTouchesDown", "onTouchesMove", "onTouchesUp"]);
  const createToastGesture = loadToastGesture(gesture.gesture, reanimated, toastStore, motionUnderTest());
  const id = toastStore.showToast({ title: "First" });
  const touch = { value: toastTouch.IDLE_TOAST_TOUCH };
  createToastGesture({ id, touch, drag: { value: 0 }, pressed: { value: 0 }, actionable: { value: false }, departing: { value: 0 }, reduceMotion: true });
  const manager = { activate: () => undefined, end: () => undefined, fail: () => assert.fail("swipe failed") };

  gesture.fire("onTouchesDown", { changedTouches: [{ absoluteX: 0, absoluteY: 0 }], numberOfTouches: 1 }, manager);
  gesture.fire("onTouchesMove", { allTouches: [{ absoluteX: 0, absoluteY: 40 }] }, manager);
  assert.equal(queued.length, 1);
  queued.shift()!();
  gesture.fire("onTouchesUp", {}, manager);
  assert.equal(queued.length, 1);
  const replacement = toastStore.showToast({ title: "Second" });

  queued.shift()!();
  assert.equal(toastStore.useToasts.getState().toast?.id, replacement);
});

test("velocity-seeded toast and sheet springs settle monotonically at their targets", () => {
  const native = createRequire(import.meta.url);
  const root = dirname(native.resolve("react-native-reanimated/package.json"));
  const springPath = (file: string) => resolve(root, "src/animation/spring", file);
  type SpringAnimation = {
    current: number;
    velocity: number;
    zeta: number;
    onStart: (animation: SpringAnimation, from: number, time: number) => void;
    onFrame: (animation: SpringAnimation, time: number) => boolean;
  };
  type SpringConfig = { stiffness: number; damping: number; mass: number; overshootClamping: boolean };
  const { withSpring } = loadTsxModule(springPath("spring.ts"), {
    "../util": { defineAnimation: (_to: number, factory: () => unknown) => factory(), getReduceMotionForAnimation: () => false },
    "./springConfigs": loadTsxModule(springPath("springConfigs.ts"), {}),
    "./springUtils": loadTsxModule(springPath("springUtils.ts"), { "../../common": { logger: { warn: assert.fail } } }),
  }) as { withSpring: (to: number, config: SpringConfig & { velocity: number }) => SpringAnimation };
  const motion = motionUnderTest();
  const toast = (motion.toastMotion as { snappy: SpringConfig }).snappy;
  const sheet = motion.tabsMotion as Record<"sheetIn" | "sheetOut" | "sheetDismiss" | "sheetRise", SpringConfig>;
  for (const [config, from, to, speed] of [
    [toast, 15, 55, 2800],
    [toast, 15, 0, -1200],
    [sheet.sheetIn, 0, 1, 0],
    [sheet.sheetOut, 1, 0, -24],
    [sheet.sheetDismiss, 700, 812, 4500],
    [sheet.sheetRise, 24, 0, -1400],
  ] as const) {
    const animation = withSpring(to, { ...config, velocity: speed });
    animation.onStart(animation, from, 1);
    assert.equal(animation.velocity, speed);
    assert.ok(Math.abs(animation.zeta - 1) < 1e-12);
    let previous: number = from;
    for (let time = 2; time <= 1500; time++) {
      const done = animation.onFrame(animation, time);
      assert.ok(Math.abs(to - animation.current) <= Math.abs(to - previous) + 1e-10);
      assert.ok(animation.current >= Math.min(from, to) && animation.current <= Math.max(from, to));
      previous = animation.current;
      if (done) break;
    }
    assert.equal(animation.current, to);
    assert.equal(animation.velocity, 0);
  }
});
