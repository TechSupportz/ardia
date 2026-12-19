import { createContext, useContext, useMemo, useState, type ComponentProps, type ReactNode, type Ref } from "react";
import { Platform, Pressable, StyleSheet, View, type Insets, type StyleProp, type ViewInstance, type ViewStyle } from "react-native";
import { Gesture, GestureDetector } from "react-native-gesture-handler";
import Animated, { ReduceMotion, useAnimatedStyle, useSharedValue, withDelay, withSpring, withTiming, type SharedValue } from "react-native-reanimated";
import { prepareHaptic, type HapticEvent } from "../../state/app/haptics";
import { useReduceMotion } from "./contrast";
import { pressMotion } from "./motion";
import { type PressKind } from "./pressFeedback";
import { screenReaderActions } from "./screenReaderActions";
import { useTheme } from "./theme";
import { ink, press } from "./tokens";

type Props = {
  label: string;
  hint?: string;
  value?: string;
  longPressLabel?: string;
  actions?: { name: string; label: string; run: () => void }[];
  onPress: () => void;
  onLongPress?: () => void;
  onPressIn?: () => void;
  disabled?: boolean;
  checked?: boolean;
  busy?: boolean;
  grow?: boolean;
  kind?: PressKind;
  dims?: PressDims;
  scales?: boolean;
  round?: boolean;
  ref?: Ref<ViewInstance>;
  style?: StyleProp<ViewStyle>;
  children: ReactNode;
};

export type PressDims = "button" | "glyph";

const HeldDown = createContext<SharedValue<number> | null>(null);

const SYSTEM_SQUARE_FOCUS_OFF = { color: "transparent", foreground: true } as const;

const PRESSED_OPACITY: Record<Exclude<PressKind, "row">, number> = { text: press.textOpacity, icon: press.iconOpacity, filled: press.filledOpacity };

const PRESSED_SCALE: Record<Exclude<PressKind, "row"> | "glyph", number> = {
  text: press.textScale,
  icon: press.iconScale,
  filled: press.filledScale,
  glyph: press.glyphScale,
};

export function pressedOpacity(kind: Exclude<PressKind, "row">, held: number): number {
  "worklet";
  return 1 - (1 - PRESSED_OPACITY[kind]) * held;
}

export function pressedScale(kind: Exclude<PressKind, "row"> | "glyph", held: number, reduceMotion = false): number {
  "worklet";
  if (reduceMotion) return 1;
  return 1 - (1 - PRESSED_SCALE[kind]) * held;
}

export function releaseDelayMs(downAt: number, upAt: number): number {
  "worklet";
  return Math.max(0, pressMotion.shortestHoldMs - (upAt - downAt));
}

export function movedPastCancel(fromX: number, fromY: number, toX: number, toY: number): boolean {
  "worklet";
  return Math.hypot(toX - fromX, toY - fromY) > pressMotion.cancelDistance;
}

export function usePressTouch(testID: string, disabled: boolean, reduceMotion = false, prepares: HapticEvent | null = null, hitSlop?: Insets | number) {
  const { top, bottom, left, right } = typeof hitSlop === "number" ? { top: hitSlop, bottom: hitSlop, left: hitSlop, right: hitSlop } : hitSlop ?? {};
  const held = useSharedValue(0);
  const downAt = useSharedValue(0);
  const pressing = useSharedValue(false);
  const origin = useSharedValue({ x: 0, y: 0 });
  const touch = useMemo(() => {
    const letGo = (late: boolean) => {
      "worklet";
      if (!pressing.value) return;
      pressing.value = false;
      const wait = late ? releaseDelayMs(downAt.value, Date.now()) : 0;
      const release = reduceMotion
        ? (wait > 0 ? withTiming(0, { duration: 0, reduceMotion: ReduceMotion.Never }) : 0)
        : withSpring(0, pressMotion.upSpring);
      held.value = wait > 0 ? withDelay(wait, release, ReduceMotion.Never) : release;
    };
    const gesture = Gesture.Manual();
    if (top !== undefined || bottom !== undefined || left !== undefined || right !== undefined) gesture.hitSlop({ top, bottom, left, right });
    return gesture
      .withTestId(testID)
      .enabled(!disabled)
      .shouldCancelWhenOutside(true)
      .onTouchesDown((event) => {
        if (prepares) prepareHaptic(prepares);
        const point = event.changedTouches[0];
        origin.value = { x: point?.absoluteX ?? 0, y: point?.absoluteY ?? 0 };
        downAt.value = Date.now();
        pressing.value = true;
        held.value = 1;
      })
      .onTouchesMove((event) => {
        const point = event.changedTouches[0];
        if (!point || !pressing.value) return;
        if (movedPastCancel(origin.value.x, origin.value.y, point.absoluteX, point.absoluteY)) letGo(false);
      })
      .onTouchesUp((_event, manager) => {
        letGo(true);
        manager.fail();
      })
      .onTouchesCancelled((_event, manager) => {
        letGo(false);
        manager.fail();
      })
      .onFinalize(() => letGo(false));
  }, [held, downAt, pressing, origin, testID, disabled, reduceMotion, prepares, top, bottom, left, right]);
  return { held, touch };
}

export function PressInPlace({ label, hint, value, longPressLabel, actions, onPress, onLongPress, onPressIn, disabled = false, checked, busy, grow, kind = "icon", dims = "button", scales = true, round = false, ref, style, children }: Props) {
  const { rowPressed } = useTheme();
  const reduceMotion = useReduceMotion();
  const drawsRoundFocus = round && Platform.OS === "android";
  const tracksRoundFocus = drawsRoundFocus && !disabled;
  const [keyboardFocused, setKeyboardFocused] = useState(false);
  if (keyboardFocused && !tracksRoundFocus) setKeyboardFocused(false);
  const { held, touch } = usePressTouch(`pressInPlace:${label}`, disabled, reduceMotion, onLongPress ? "lift" : null);
  const dimsButton = dims === "button";
  const callerTransform = StyleSheet.flatten(style)?.transform;
  const rowLook = useAnimatedStyle(() => (dimsButton && kind === "row" ? { backgroundColor: !disabled && held.value > 0 ? rowPressed : ink.clear } : {}), [disabled, dimsButton, kind, rowPressed]);
  const buttonLook = useAnimatedStyle(() => {
    if (kind === "row") return {};
    const down = disabled ? 0 : held.value;
    const scale = scales ? pressedScale(dimsButton ? kind : "glyph", down, reduceMotion) : 1;
    const transform = Array.isArray(callerTransform) ? [...callerTransform, { scale }] : [{ scale }];
    if (!dimsButton) return { transform };
    return { opacity: pressedOpacity(kind, down), transform };
  }, [disabled, dimsButton, kind, scales, reduceMotion, callerTransform]);
  const exposed = actions
    ? screenReaderActions([{ name: "activate", run: onPress }, ...(onLongPress ? [{ name: "longpress", label: longPressLabel, run: onLongPress }] : []), ...actions])
    : {};
  return (
    <Pressable
      ref={ref}
      accessibilityRole={checked === undefined ? "button" : "switch"}
      accessibilityLabel={label}
      accessibilityHint={hint}
      accessibilityValue={value ? { text: value } : undefined}
      {...exposed}
      accessibilityState={{ disabled, ...(checked === undefined ? null : { checked }), ...(busy === undefined ? null : { busy }) }}
      disabled={disabled}
      style={grow ? styles.grow : undefined}
      onPress={onPress}
      onLongPress={onLongPress}
      onPressIn={onPressIn}
      android_ripple={drawsRoundFocus ? SYSTEM_SQUARE_FOCUS_OFF : undefined}
      onFocus={tracksRoundFocus ? () => setKeyboardFocused(true) : undefined}
      onBlur={tracksRoundFocus ? () => setKeyboardFocused(false) : undefined}
    >
      <GestureDetector gesture={touch}>
        <Animated.View testID="pressInPlaceFace" collapsable={false} style={[style, rowLook, buttonLook]}>
          <HeldDown.Provider value={dimsButton ? null : held}>{children}</HeldDown.Provider>
          {tracksRoundFocus && keyboardFocused ? <View testID="pressInPlaceRoundFocus" pointerEvents="none" style={[StyleSheet.absoluteFill, styles.roundFocus, { backgroundColor: rowPressed }]} /> : null}
        </Animated.View>
      </GestureDetector>
    </Pressable>
  );
}

export function GlyphPressFace({ testID, disabled = false, scales = true, children }: { testID: string; disabled?: boolean; scales?: boolean; children: ReactNode }) {
  const reduceMotion = useReduceMotion();
  const { held, touch } = usePressTouch(testID, disabled, reduceMotion);
  const scaleLook = useAnimatedStyle(() => ({ transform: [{ scale: scales ? pressedScale("glyph", disabled ? 0 : held.value, reduceMotion) : 1 }] }), [disabled, reduceMotion, scales]);
  return (
    <GestureDetector gesture={touch}>
      <Animated.View testID="glyphPressFace" collapsable={false} style={scaleLook}>
        <HeldDown.Provider value={held}>{children}</HeldDown.Provider>
      </Animated.View>
    </GestureDetector>
  );
}

export function PressedGlyph({ style, ...rest }: ComponentProps<typeof Animated.View>) {
  const held = useContext(HeldDown);
  const idle = useSharedValue(0);
  const from = held ?? idle;
  const dim = useAnimatedStyle(() => ({ opacity: pressedOpacity("icon", from.value) }));
  return <Animated.View {...rest} style={[style, dim]} />;
}

const styles = StyleSheet.create({ grow: { flex: 1 }, roundFocus: { borderRadius: 9999 } });
