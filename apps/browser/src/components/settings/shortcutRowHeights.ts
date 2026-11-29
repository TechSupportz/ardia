import { StyleSheet } from "react-native";
import { activeLook } from "../../lib/activeLook";
import type { ThemeLook } from "../../lib/themeLook";
import { measureTexts, type TextMeasureSpec } from "../../state/settings/textMeasure";
import { settingsViewportWidth } from "../../state/settings/settingsReach";
import { font, iconButton, lineHeight, space, weight } from "../ui/tokens";
import { KEY_CAP } from "../ui/KeyCap";
import { NATIVE_ROW_HEIGHT } from "../ui/Row";
import { SHORTCUT_FIELD_MIN_WIDTH } from "./ShortcutField";
import { settingsLayout } from "./tokens";

export type ShortcutRowKind = "plain" | "path" | "conflict";

export type ShortcutRowParts = {
  id: string;
  shape: string;
  kind: ShortcutRowKind;
  title: string;
  description: string | null;
  keys: string;
  mouse: string | null;
  remappable: boolean;
  overridden: boolean;
};

export const SHORTCUT_ROW_DIVIDER = StyleSheet.hairlineWidth * 2;

const FALLBACK_HEIGHT: Record<ShortcutRowKind, number> = { plain: 34, path: 48, conflict: 48 };
const ROW_MIN_HEIGHT = NATIVE_ROW_HEIGHT;
const FIELD_MIN_WIDTH = SHORTCUT_FIELD_MIN_WIDTH;
const KEY_CAP_HEIGHT = KEY_CAP.height;
const KEY_CAP_MIN_WIDTH = KEY_CAP.minWidth;
const MAX_MEASURED_TEXT = 4096;

type Sized = { width: number; shape: string; height: number };

let measuredLook: ThemeLook | null = null;
let rowWidth = 0;
let measuredViewportWidth = 0;
const singleLine = new Map<ShortcutRowKind, number>();
const measured = new Map<string, Sized>();
const predicted = new Map<string, Sized>();
const audit = { checked: 0, mismatched: 0, rows: new Map<string, [predicted: number, actual: number]>() };

function forCurrentLook() {
  const look = activeLook();
  if (look === measuredLook) return;
  measuredLook = look;
  rowWidth = 0;
  singleLine.clear();
  measured.clear();
  predicted.clear();
}

const sameSize = (a: number, b: number) => Math.abs(a - b) < 0.01;

export function noteShortcutRowHeight(row: ShortcutRowParts, width: number, height: number): boolean {
  forCurrentLook();
  const guess = predicted.get(row.id);
  if (guess && sameSize(guess.width, width) && guess.shape === row.shape) {
    audit.checked++;
    if (!sameSize(guess.height, height)) audit.mismatched++;
    audit.rows.set(row.id, [guess.height, height]);
  }
  const before = currentRowWidth();
  const previous = measured.get(row.id);
  measured.set(row.id, { width, shape: row.shape, height });
  const lowest = singleLine.get(row.kind);
  const lowered = lowest === undefined || height < lowest;
  if (lowered) singleLine.set(row.kind, height);
  const resized = !sameSize(width, before);
  rowWidth = width;
  measuredViewportWidth = settingsViewportWidth();
  return (lowered && !predicted.size) || resized || !!previous && !sameSize(previous.height, height);
}

const fitted = (sized: Sized | undefined, width: number, shape: string) => (sized && sameSize(sized.width, width) && sized.shape === shape ? sized.height : null);

export function shortcutRowHeight(row: ShortcutRowParts): number {
  forCurrentLook();
  const width = currentRowWidth();
  return fitted(measured.get(row.id), width, row.shape) ?? fitted(predicted.get(row.id), width, row.shape) ?? singleLine.get(row.kind) ?? FALLBACK_HEIGHT[row.kind];
}

export function keepShortcutRowHeights(ids: ReadonlySet<string>) {
  for (const sizes of [measured, predicted, audit.rows]) for (const id of sizes.keys()) if (!ids.has(id)) sizes.delete(id);
}

export const shortcutRowHeightAudit = () => ({ checked: audit.checked, mismatched: audit.mismatched, rows: Object.fromEntries(audit.rows) });

function currentRowWidth() {
  const viewport = settingsViewportWidth();
  if (rowWidth > 0 && sameSize(viewport, measuredViewportWidth)) return rowWidth;
  if (viewport <= 0) return 0;
  return Math.min(viewport, settingsLayout.paneMaxWidth) - 2 * space.xxxl - 2 * SHORTCUT_ROW_DIVIDER;
}

const keyCapText = (text: string): TextMeasureSpec => ({ text, ...font.small, fontWeight: String(weight.medium), maxLines: 1 });
const fixedKeysText = (text: string): TextMeasureSpec => ({ text, ...font.body });
const keyCapWidth = (textWidth: number) => Math.max(KEY_CAP_MIN_WIDTH, textWidth + 2 * space.m + 2 * SHORTCUT_ROW_DIVIDER);

function textSpec(spec: TextMeasureSpec): TextMeasureSpec {
  const { fontWeight, fontFamily, ...rest } = spec;
  return { ...rest, ...(fontWeight ? { fontWeight: String(fontWeight) } : {}), ...(fontFamily ? { fontFamily } : {}) };
}

export const canPredictShortcutRow = (row: ShortcutRowParts) => [row.title, row.description ?? "", row.keys, row.mouse ?? ""].every((text) => text.length <= MAX_MEASURED_TEXT && !text.includes("\0"));

function measureAll(specs: TextMeasureSpec[]) {
  const keys = specs.map((spec) => JSON.stringify(textSpec(spec)));
  const unique = [...new Set(keys)];
  const sizes: [number, number][] = [];
  let chunk: TextMeasureSpec[] = [];
  let characters = 0;
  let encoded = 2;
  const flush = () => {
    if (!chunk.length) return true;
    const result = measureTexts(chunk);
    if (!result) return false;
    sizes.push(...result);
    chunk = [];
    characters = 0;
    encoded = 2;
    return true;
  };
  for (const key of unique) {
    const spec = JSON.parse(key) as TextMeasureSpec;
    if (chunk.length >= 512 || characters + spec.text.length > 32768 || encoded + key.length + 1 > 87000) {
      if (!flush()) return null;
    }
    chunk.push(spec);
    characters += spec.text.length;
    encoded += key.length + 1;
  }
  if (!flush()) return null;
  const byKey = new Map(unique.map((key, i) => [key, sizes[i]!]));
  return keys.map((key) => byKey.get(key)!);
}

export function predictShortcutRowHeights(rows: readonly ShortcutRowParts[]) {
  forCurrentLook();
  const width = currentRowWidth();
  if (width <= 0) return;
  const wanted = rows.filter((row) => fitted(measured.get(row.id), width, row.shape) === null && fitted(predicted.get(row.id), width, row.shape) === null);
  const usable = wanted.filter(canPredictShortcutRow);
  if (!usable.length) return;
  const fieldSpecs = usable.flatMap((row) => [row.remappable ? keyCapText(row.keys) : fixedKeysText(row.keys), ...(row.mouse ? [keyCapText(row.mouse)] : [])]);
  const fields = measureAll(fieldSpecs);
  if (!fields) return;
  let at = 0;
  const layouts = usable.map((row) => {
    const keys = fields[at++]!;
    const mouse = row.mouse ? fields[at++]! : null;
    const keyField = Math.max(FIELD_MIN_WIDTH, row.remappable ? keyCapWidth(keys[0]) : keys[0]);
    const fieldWidth = mouse ? keyField + space.s + Math.max(FIELD_MIN_WIDTH, keyCapWidth(mouse[0])) : keyField;
    const fieldHeight = Math.max(row.remappable ? KEY_CAP_HEIGHT : keys[1], mouse ? KEY_CAP_HEIGHT : 0);
    const trailing = fieldWidth + space.l + (row.overridden ? iconButton.m.box + space.l : 0);
    const titleWidth = Math.max(1, width - 2 * space.l - trailing);
    return { row, titleWidth, side: Math.max(fieldHeight, row.overridden ? iconButton.m.box : 0) };
  });
  const textSpecs = layouts.flatMap(({ row, titleWidth }) => [
    { text: row.title, ...font.body, width: titleWidth },
    ...(row.description === null ? [] : [row.kind === "path" ? { text: row.description, ...font.caption, lineHeight: lineHeight.caption, width: titleWidth } : { text: row.description, ...font.caption, width: titleWidth }]),
  ]);
  const texts = measureAll(textSpecs);
  if (!texts) return;
  at = 0;
  for (const { row, side } of layouts) {
    const title = texts[at++]![1];
    const description = row.description === null ? 0 : space.xxs + texts[at++]![1];
    predicted.set(row.id, { width, shape: row.shape, height: Math.max(ROW_MIN_HEIGHT, 2 * space.s + Math.max(title + description, side)) });
  }
}
