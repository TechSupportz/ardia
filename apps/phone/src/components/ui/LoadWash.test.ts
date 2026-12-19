import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const UI_DIR = dirname(fileURLToPath(import.meta.url));
const LOAD_WASH_PATH = resolve(UI_DIR, "LoadWash.tsx");

type ElementNode = { type: unknown; props: Record<string, unknown> };

function createReactHarness() {
  const Fragment = Symbol("Fragment");
  const cleanups: (() => void)[] = [];
  const createElement = (type: unknown, props: Record<string, unknown> | null, ...children: unknown[]): ElementNode => ({
    type,
    props: {
      ...(props ?? {}),
      ...(children.length === 0 ? {} : { children: children.length === 1 ? children[0] : children }),
    },
  });
  return {
    react: {
      Fragment,
      createElement,
      useMemo: <T,>(factory: () => T) => factory(),
      useCallback: <T,>(fn: T) => fn,
      useRef: <T,>(current: T) => ({ current }),
      useEffect: (effect: () => void | (() => void)) => {
        const stop = effect();
        if (typeof stop === "function") cleanups.push(stop);
      },
    },
    cleanup: () => {
      for (const stop of cleanups.splice(0)) stop();
    },
  };
}

function loadModule(filePath: string, mocks: Record<string, unknown>, react: unknown): Record<string, unknown> {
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
  fn(exportsObj, customRequire, moduleObj, filePath, dirname(filePath), react);
  return moduleObj.exports as Record<string, unknown>;
}

const sampleValues = { pageId: "tab-1", fill: { value: 0.4 }, alpha: { value: 1 } };

function loadWashModule() {
  const { react } = createReactHarness();
  const View = Symbol("View");
  const AnimatedView = Symbol("AnimatedView");
  const mod = loadModule(
    LOAD_WASH_PATH,
    {
      react,
      "react-native": {
        StyleSheet: { create: <T,>(s: T) => s, absoluteFill: { position: "absolute", left: 0, right: 0, top: 0, bottom: 0 } },
        View,
      },
      "react-native-reanimated": {
        __esModule: true,
        default: { View: AnimatedView },
        useAnimatedStyle: (fn: () => unknown) => fn(),
        useSharedValue: <T,>(value: T) => ({ value }),
      },
      "../../lib/color": { withAlpha: (color: string, alpha: number) => `${color}@${alpha}` },
      "./accentRoles": { spaceAccentFor: () => ({ spaceAccentInk: "accent-ink" }) },
      "./paletteTokens": { neutralAccent: { light: { fill: "neutral-light" }, dark: { fill: "neutral-dark" } } },
      "./theme": { useProfileLook: () => ({ isNeutral: false }) },
      "./tokens": {
        loadWashLayout: { feather: 28, accentAlpha: { light: 0.16, dark: 0.24 }, privateAlpha: { light: 0.08, dark: 0.12 }, materialAlpha: 0.16, materialPrivateAlpha: 0.1 },
      },
    },
    react,
  );
  return { mod, View, AnimatedView };
}

test("LoadWash sweeps a feathered wash across the capsule on every design", () => {
  const tint = { color: "primary-ink", alpha: 0.16 };
  const { mod, View, AnimatedView } = loadWashModule();
  const LoadWash = mod.LoadWash as (props: Record<string, unknown>) => ElementNode;
  for (const testID of ["floatingBarLoadWash", "hostPillLoadWash", "materialBarLoadWash"]) {
    const tree = LoadWash({ values: sampleValues, tint, cornerRadius: 24, testID });
    assert.equal(tree.type, View);
    assert.equal(tree.props.testID, testID);
    assert.equal(tree.props.pointerEvents, "none");
    const sweep = tree.props.children as ElementNode;
    assert.equal(sweep.type, AnimatedView);
    assert.equal(sweep.props.testID, `${testID}Fill`);
    assert.equal(Array.isArray(sweep.props.children), true);
  }
});

test("materialWashTint uses primary for normal tabs and onSurface for Incognito tabs", () => {
  const { mod } = loadWashModule();
  const materialWashTint = mod.materialWashTint as (scheme: { primary: string; onSurface: string }, isPrivate: boolean) => { color: string; alpha: number };
  const scheme = { primary: "scheme-primary", onSurface: "scheme-surface" };
  assert.deepEqual(materialWashTint(scheme, false), { color: "scheme-primary", alpha: 0.16 });
  assert.deepEqual(materialWashTint(scheme, true), { color: "scheme-surface", alpha: 0.1 });
});
