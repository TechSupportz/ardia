import { useLayoutEffect } from "react";
import { useAnimatedStyle, useSharedValue, withTiming } from "react-native-reanimated";
import { searchStageIsNative } from "../../platform/searchStage";
import { useSearchEnding, useSearchOpen } from "../../state/search/hooks";
import { barCentreShown, SEARCH_ANCHOR_ID, SEARCH_FACE_ID, SEARCH_PLUS_ANCHOR_ID, SEARCH_PLUS_FACE_ID, useStageBar } from "../../state/search/stageBar";
import { barReturnMotion, tabsCurve, useReduceMotion } from "../ui";

export type BarReturn = ReturnType<typeof useStageBarReturn>;

const STAGE_BAR_IDS = { anchor: SEARCH_ANCHOR_ID, face: SEARCH_FACE_ID, plusAnchor: SEARCH_PLUS_ANCHOR_ID, plusFace: SEARCH_PLUS_FACE_ID } as const;

export const anchorGlassFor = (shown: boolean, reduceMotion: boolean) => ({ shown, shownMs: reduceMotion ? barReturnMotion.fadeMs : 0 });

export function useBarReturn() {
  return useStageBarReturn(searchStageIsNative());
}

function useStageBarReturn(active: boolean) {
  const open = useSearchOpen();
  const ending = useSearchEnding();
  const onScreen = useStageBar((state) => state.onScreen);
  const presented = useStageBar((state) => state.presented);
  const morphs = useStageBar((state) => state.morphs);
  const landed = useStageBar((state) => state.landed);
  const fromPlus = useStageBar((state) => state.from === "plus");
  const reduceMotion = useReduceMotion();
  const anchorShown = !active || barCentreShown(open, ending, { onScreen, presented, morphs });
  const othersShown = !active || !open;
  const centreShown = fromPlus ? othersShown : anchorShown;
  const sidesShown = othersShown;
  const plusShown = fromPlus ? anchorShown : othersShown;
  const slides = !reduceMotion && !fromPlus;
  const anchor = useSharedValue(anchorShown ? 1 : 0);
  const others = useSharedValue(othersShown ? 1 : 0);
  const anchorSnaps = reduceMotion ? false : !anchorShown || landed;
  useLayoutEffect(() => {
    if (anchorSnaps) anchor.value = anchorShown ? 1 : 0;
    else anchor.value = withTiming(anchorShown ? 1 : 0, { duration: barReturnMotion.fadeMs, easing: tabsCurve.easeOut });
  }, [anchorShown]);
  useLayoutEffect(() => {
    others.value = withTiming(othersShown ? 1 : 0, { duration: othersShown || reduceMotion ? barReturnMotion.fadeMs : barReturnMotion.leaveMs, easing: tabsCurve.easeOut });
  }, [othersShown]);
  const centre = fromPlus ? others : anchor;
  const plus = fromPlus ? anchor : others;
  const centreGlyphs = useAnimatedStyle(() => ({ opacity: shownFraction(centre.value) }), [fromPlus]);
  const leadingGlyphs = useAnimatedStyle(() => ({ opacity: shownFraction(others.value) }));
  const trailingGlyphs = useAnimatedStyle(() => ({ opacity: shownFraction(plus.value) }), [fromPlus]);
  const leading = useAnimatedStyle(() => sideMove(others.value, -barReturnMotion.shift, slides), [slides]);
  const trailing = useAnimatedStyle(() => sideMove(plus.value, barReturnMotion.shift, slides), [slides, fromPlus]);
  const othersGlass = { shown: othersShown, shownMs: othersShown || reduceMotion ? barReturnMotion.fadeMs : barReturnMotion.leaveMs };
  const anchorGlass = anchorGlassFor(anchorShown, reduceMotion);
  return {
    ids: active ? STAGE_BAR_IDS : null,
    centreShown,
    sidesShown,
    plusShown,
    centreGlass: fromPlus ? othersGlass : anchorGlass,
    sidesGlass: othersGlass,
    plusGlass: fromPlus ? anchorGlass : othersGlass,
    centreGlyphs,
    leadingGlyphs,
    trailingGlyphs,
    leading,
    trailing,
  };
}

function shownFraction(value: number) {
  "worklet";
  return Math.min(Math.max(value, 0), 1);
}

function sideMove(shown: number, outward: number, slides: boolean) {
  "worklet";
  return { transform: [{ translateX: slides ? outward * (1 - shown) : 0 }] };
}
