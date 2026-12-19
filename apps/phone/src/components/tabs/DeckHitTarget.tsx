import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { type LayoutChangeEvent, type StyleProp, type ViewStyle } from "react-native";
import Animated, { ReduceMotion, runOnJS, useAnimatedStyle, useSharedValue, withDelay, withTiming } from "react-native-reanimated";
import { Gesture, GestureDetector } from "react-native-gesture-handler";
import { deckHitAccepted } from "../../state/browse/store";
import { revealStandbyFromDeck } from "../../state/search/standbyReveal";
import { DECK_PRESS_SLOP, deckPressed, deckPressHolds, dropDeckPress, liftDeckControl, placeDeckControl, presentDeckControl, pressDeckControl, type DeckControl } from "../../state/browse/deckTurn";
import { useChromeSystemGlass } from "../browsing/ChromeGlass";
import { reducedFade } from "../ui/motion";
import { releaseDelayMs } from "../ui/PressInPlace";
import { press } from "../ui/tokens";

type Props = { control: DeckControl; live: boolean; originX?: number; originY: number; style?: StyleProp<ViewStyle>; children: ReactNode };

type Laid = { x: number; y: number; width: number; height: number };

const DECK_HIT_MS = 500;

export function useGroupHitOrigin(groupNative: boolean, insetLeft: number, rowTop: number) {
  const [measured, setMeasured] = useState<{ inset: number; x: number; y: number } | null>(null);
  const onGroupLayout = useCallback(
    (event: LayoutChangeEvent) => {
      const { x, y } = event.nativeEvent.layout;
      setMeasured((prev) => (prev && prev.inset === insetLeft && prev.x === x && prev.y === y ? prev : { inset: insetLeft, x, y }));
    },
    [insetLeft],
  );
  const active = groupNative && measured && measured.inset === insetLeft ? measured : null;
  return {
    originX: groupNative ? (active ? active.x : insetLeft) : 0,
    originY: rowTop + (active ? active.y : 0),
    onGroupLayout: groupNative ? onGroupLayout : undefined,
  };
}

export function DeckHitTarget({ control, live, originX = 0, originY, style, children }: Props) {
  const nativeGlass = useChromeSystemGlass();
  const downAt = useSharedValue(0);
  const releaseHeld = useSharedValue(0);
  const laid = useRef<Laid | null>(null);
  const place = () => {
    const box = laid.current;
    if (!live) return;
    placeDeckControl(control, box && box.width > 0 && box.height > 0 ? { left: originX + box.x, top: originY + box.y, right: originX + box.x + box.width, bottom: originY + box.y + box.height } : null);
  };
  useEffect(place, [live, control, originX, originY]);
  useLayoutEffect(() => {
    if (!live) return;
    presentDeckControl(control, true);
    return () => {
      presentDeckControl(control, false);
      placeDeckControl(control, null);
    };
  }, [live, control]);
  const laidOut = (event: LayoutChangeEvent) => {
    laid.current = event.nativeEvent.layout;
    place();
  };
  const gesture = useMemo(
    () =>
      Gesture.Tap()
        .withTestId(`deckHit:${control}`)
        .enabled(live)
        .maxDistance(DECK_PRESS_SLOP)
        .maxDuration(DECK_HIT_MS)
        .onTouchesDown((event, manager) => {
          const touch = event.allTouches[0];
          if (!touch || !pressDeckControl(control, touch.absoluteX, touch.absoluteY)) manager.fail();
          else downAt.value = Date.now();
        })
        .onBegin((event) => {
          if (!deckPressHolds(control) && pressDeckControl(control, event.absoluteX, event.absoluteY)) downAt.value = Date.now();
        })
        .onEnd((event, success) => {
          if (!success) {
            dropDeckPress(control);
            return;
          }
          const hit = liftDeckControl(control, event.absoluteX, event.absoluteY);
          if (!hit) return;
          const wait = releaseDelayMs(downAt.value, Date.now());
          if (wait > 0) {
            releaseHeld.value = 1;
            releaseHeld.value = withDelay(wait, withTiming(0, reducedFade(0)), ReduceMotion.Never);
          }
          revealStandbyFromDeck(hit);
          runOnJS(deckHitAccepted)(hit);
        })
        .onFinalize(() => {
          dropDeckPress(control);
        }),
    [control, live],
  );
  const pressed = useAnimatedStyle(() => ({ opacity: live && !nativeGlass && (deckPressed.value === control || releaseHeld.value > 0) ? press.filledOpacity : 1 }));
  return (
    <GestureDetector gesture={gesture}>
      <Animated.View testID={`deckHit-${control}`} collapsable={false} onLayout={laidOut} style={[style, pressed]}>
        {children}
      </Animated.View>
    </GestureDetector>
  );
}
