import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const BROWSING_DIR = dirname(fileURLToPath(import.meta.url));
const ADDRESS_FACE_PATH = resolve(BROWSING_DIR, "AddressFace.tsx");
const PAGE_FAILURE_VIEW_PATH = resolve(BROWSING_DIR, "PageFailureView.tsx");

type ElementNode = { type: unknown; props: Record<string, unknown> };

function createReactStub(stateValues: unknown[] = []) {
  const Fragment = Symbol("Fragment");
  let stateIndex = 0;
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
    useState: <T,>(initial: T | (() => T)) => {
      const value = stateIndex < stateValues.length ? (stateValues[stateIndex] as T) : typeof initial === "function" ? (initial as () => T)() : initial;
      stateIndex += 1;
      return [value, () => undefined];
    },
    useMemo: <T,>(factory: () => T) => factory(),
    useCallback: <T,>(fn: T) => fn,
    useRef: <T,>(current: T) => ({ current }),
    useEffect: () => undefined,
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

function flattenStyle(style: unknown): Record<string, unknown> {
  if (!style) return {};
  if (Array.isArray(style)) return Object.assign({}, ...style.map(flattenStyle));
  if (typeof style === "object") return { ...(style as Record<string, unknown>) };
  return {};
}

test("DestinationFallbackLeaf renders NotSecureLock when DestinationAddress.insecure is true", () => {
  const react = createReactStub();
  const Pressable = Symbol("Pressable");
  const Text = Symbol("Text");
  const TextInput = Symbol("TextInput");
  const View = Symbol("View");
  const AnimatedView = Symbol("AnimatedView");
  const NotSecureLock = Symbol("NotSecureLock");
  const SymbolIcon = Symbol("Symbol");

  const destinationId = { value: "tab-insecure" };
  const destinationAddresses = {
    value: {
      "tab-insecure": { host: "bad.example", spoken: "bad.example", isPrivate: false, insecure: true, fill: "#fff" },
      "tab-secure": { host: "good.example", spoken: "good.example", isPrivate: false, insecure: false, fill: "#fff" },
      "tab-private-insecure": { host: "priv.example", spoken: "priv.example", isPrivate: true, insecure: true, fill: "#000" },
    },
  };

  const mod = loadTsx(ADDRESS_FACE_PATH, {
    react,
    "react-native": {
      Pressable,
      Text,
      TextInput,
      View,
      StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} },
    },
    "react-native-reanimated": {
      __esModule: true,
      default: {
        View: AnimatedView,
        createAnimatedComponent: (component: unknown) => component,
      },
      useAnimatedStyle: (fn: () => Record<string, unknown>) => fn(),
      useAnimatedProps: (fn: () => Record<string, unknown>) => fn(),
    },
    "../../state/browse/destination": {
      destination: { id: destinationId },
      destinationAddresses,
      destinationStandsIn: () => true,
    },
    "../../state/browse/deckPull": { pageBarPreviewShown: { value: 1 } },
    "../../state/page/hooks": { usePageBusy: () => false },
    "../ui": {
      Favicon: Symbol("Favicon"),
      floatingBarLayout: { privateSymbol: 16, siteIcon: 14, addressSpacing: 6, maxTextScale: 1.3, hostText: 15 },
      screenReaderActions: () => ({}),
      Symbol: SymbolIcon,
      usePressStyle: () => ({}),
      useSurfaceInk: () => ({ chrome: { secondary: "#666", notSecure: "#c00", foreground: "#111" } }),
    },
    "../ui/IncognitoSpecs": { privateMark: "eyes" },
    "./FloatingBar": { spokenAddress: () => "" },
    "./NotSecureLock": { NotSecureLock },
  });

  const DestinationFallbackLeaf = mod.DestinationFallbackLeaf as (props: Record<string, unknown>) => unknown;

  const insecureTree = DestinationFallbackLeaf({ shownId: "tab-current", leafId: null });
  const lock = findElements(insecureTree, (el) => el.type === NotSecureLock)[0];
  assert.ok(lock, "NotSecureLock must render inside DestinationFallbackLeaf");
  assert.equal(lock.props.testID, "floatingBarDestinationNotSecure");
  assert.equal(lock.props.size, 14);
  assert.equal(lock.props.color, "#c00");
  const insecureSlot = findElements(insecureTree, (el) => el.props.testID === "floatingBarDestinationNotSecureSlot")[0]!;
  assert.deepEqual(flattenStyle(insecureSlot.props.style), { overflow: "hidden", opacity: 1, width: 14, marginRight: 6 });

  destinationId.value = "tab-secure";
  const secureTree = DestinationFallbackLeaf({ shownId: "tab-current", leafId: null });
  const hiddenSlot = findElements(secureTree, (el) => el.props.testID === "floatingBarDestinationNotSecureSlot")[0]!;
  assert.deepEqual(flattenStyle(hiddenSlot.props.style), { overflow: "hidden", opacity: 0, width: 0, marginRight: 0 });

  destinationId.value = "tab-private-insecure";
  const privateInsecureTree = DestinationFallbackLeaf({ shownId: "tab-current", leafId: null });
  const privateSlot = findElements(privateInsecureTree, (el) => el.props.testID === "floatingBarDestinationPrivateSlot")[0]!;
  const privateLockSlot = findElements(privateInsecureTree, (el) => el.props.testID === "floatingBarDestinationNotSecureSlot")[0]!;
  assert.deepEqual(flattenStyle(privateSlot.props.style), { overflow: "hidden", opacity: 1, width: 16, marginRight: 6 });
  assert.deepEqual(flattenStyle(privateLockSlot.props.style), { overflow: "hidden", opacity: 1, width: 14, marginRight: 6 });
});

test("PageFailureView binds Visit Website alert confirmation to the failure's exact visitToken", () => {
  const failure = { kind: "network", reason: "notPrivate", title: "Not Private", message: "Untrusted", visitToken: "tok-first" };
  const react = createReactStub([failure, true]);
  const ActionButton = Symbol("ActionButton");
  const visits: Array<{ tabId: string; token: string }> = [];
  let alertButtons: Array<{ text: string; onPress?: () => void }> = [];

  const mod = loadTsx(PAGE_FAILURE_VIEW_PATH, {
    react,
    "react-native": {
      Alert: {
        alert: (_title: string, _message: string, buttons: Array<{ text: string; onPress?: () => void }>) => {
          alertButtons = buttons;
        },
      },
      StyleSheet: { create: <T,>(s: T) => s, absoluteFill: {} },
      Text: Symbol("Text"),
      View: Symbol("View"),
    },
    "../../lib/sharedWords": { actionWords: { tryAgain: "Try Again" }, dismissWords: { cancel: "Cancel" } },
    "../../state/browse/hooks": {
      useNavigation: (_id: string, pick: (n: { failure: typeof failure; isLoading: boolean }) => unknown) => pick({ failure, isLoading: false }),
      watchPageFailure: () => () => undefined,
    },
    "../../state/page/actions": {
      retryPageByPerson: () => undefined,
      retryWhenOnline: () => () => undefined,
      visitDespiteCertificate: (tabId: string, token: string) => visits.push({ tabId, token }),
    },
    "../../state/page/pageFailure": {
      certificateVisitToken: (f: { visitToken?: string }) => f.visitToken ?? null,
      failureIcon: () => "network",
      retriesWhenOnline: () => false,
      UNTRUSTED_DETAILS: "Details",
      VISIT_ANYWAY: { title: "Visit?", message: "Unsafe", confirm: "Visit Website" },
    },
    "../ui": {
      ActionButton,
      failureLayout: { icon: 40, textWidth: 300 },
      font: { title3: {}, subheadline: {}, footnote: {} },
      space: { xs: 4, s: 8, m: 12, huge: 24 },
      Symbol: Symbol("Symbol"),
      useTheme: () => ({ appSurface: "#fff", secondaryLabel: "#666", label: "#111" }),
    },
    "./pageStateTokens": { failureRetry: { iconBox: 40, variant: "solid", size: "m" } },
  });

  const PageFailureView = mod.PageFailureView as (props: { tabId: string }) => unknown;
  const tree = PageFailureView({ tabId: "tab-1" });
  const visitButton = findElements(tree, (el) => el.type === ActionButton && el.props.testID === "pageFailureVisit")[0];
  assert.ok(visitButton, "Visit Website button should render when details are expanded");
  (visitButton.props.onPress as () => void)();
  const confirmButton = alertButtons.find((b) => b.text === "Visit Website");
  assert.ok(confirmButton?.onPress);
  confirmButton.onPress();
  assert.deepEqual(visits, [{ tabId: "tab-1", token: "tok-first" }]);
});
