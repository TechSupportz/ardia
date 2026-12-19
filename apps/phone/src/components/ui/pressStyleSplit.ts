import type { ViewStyle } from "react-native";

const PLACEMENT_KEYS = new Set<keyof ViewStyle>([
  "position",
  "top",
  "left",
  "right",
  "bottom",
  "start",
  "end",
  "inset",
  "insetBlock",
  "insetInline",
  "margin",
  "marginTop",
  "marginBottom",
  "marginLeft",
  "marginRight",
  "marginStart",
  "marginEnd",
  "marginHorizontal",
  "marginVertical",
  "marginBlock",
  "marginInline",
  "flex",
  "flexGrow",
  "flexShrink",
  "flexBasis",
  "alignSelf",
  "zIndex",
]);

const GROWS_KEYS = new Set<keyof ViewStyle>(["flex", "flexGrow", "flexBasis"]);

const isPercent = (value: unknown) => typeof value === "string" && value.endsWith("%");

export type SplitPressStyle = { place: ViewStyle; face: ViewStyle };

export function splitPressStyle(style: ViewStyle | null | undefined): SplitPressStyle {
  const place: Record<string, unknown> = {};
  const face: Record<string, unknown> = {};
  if (!style) return { place, face };
  for (const [key, value] of Object.entries(style)) {
    const name = key as keyof ViewStyle;
    if (value === undefined) continue;
    if (PLACEMENT_KEYS.has(name)) {
      place[key] = value;
      if (GROWS_KEYS.has(name)) face.flexGrow = 1;
      continue;
    }
    if ((name === "width" || name === "height") && isPercent(value)) {
      place[key] = value;
      face[key] = "100%";
      continue;
    }
    face[key] = value;
  }
  return { place, face };
}
