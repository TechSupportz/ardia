import { type ReactNode, type Ref } from "react";
import { Pressable, StyleSheet, type Insets, type PressableProps, type StyleProp, type ViewInstance, type ViewStyle } from "react-native";
import { GestureDetector } from "react-native-gesture-handler";
import Animated, { useAnimatedStyle } from "react-native-reanimated";
import { useReduceMotion } from "./contrast";
import { pressedOpacity, usePressTouch } from "./PressInPlace";
import { type PressKind, type TappableRole } from "./pressFeedback";
import { splitPressStyle } from "./pressStyleSplit";
import { useTheme } from "./theme";
import { press } from "./tokens";

type Props = Omit<PressableProps, "style" | "children" | "disabled" | "hitSlop" | "ref"> & {
  kind: PressKind;
  label?: string;
  hint?: string;
  role?: TappableRole | "switch" | "link" | "radio";
  checked?: boolean;
  value?: string;
  selected?: boolean;
  disabled?: boolean;
  busy?: boolean;
  hitSlop?: Insets | number;
  style?: StyleProp<ViewStyle>;
  ref?: Ref<ViewInstance | null>;
  shades?: boolean;
  children?: ReactNode;
};

export function Press({ kind, label, hint, role, selected, checked, value, disabled = false, busy = false, hitSlop, style, ref, shades: wantsShade = true, children, ...rest }: Props) {
  const { rowPressed, dark } = useTheme();
  const reduceMotion = useReduceMotion();
  const blocked = disabled || busy;
  const { held, touch } = usePressTouch(`press:${label ?? rest.testID ?? kind}`, blocked, reduceMotion, rest.onLongPress ? "lift" : null, hitSlop);
  const { place, face } = splitPressStyle(StyleSheet.flatten(style));
  const restingOpacity = face.opacity ?? 1;
  const look = useAnimatedStyle(() => {
    const down = blocked ? 0 : held.value;
    const opacity = disabled ? press.disabledOpacity : kind === "text" || kind === "icon" ? pressedOpacity(kind, down) : 1;
    return { opacity: restingOpacity * opacity };
  });
  const shade = useAnimatedStyle(() => ({ opacity: blocked ? 0 : held.value }));
  const shadeColor = kind === "row" ? rowPressed : dark ? press.filledLightenDark : press.filledDarken;
  const shades = wantsShade && (kind === "row" || kind === "filled");
  return (
    <GestureDetector gesture={touch}>
      <Pressable
        accessibilityRole={role ?? (rest.accessibilityRole ? undefined : "button")}
        {...rest}
        {...(label === undefined ? null : { accessibilityLabel: label })}
        {...(hint === undefined ? null : { accessibilityHint: hint })}
        {...(value === undefined ? null : { accessibilityValue: { text: value } })}
        {...(role === undefined ? null : { accessibilityRole: role })}
        ref={ref}
        accessibilityState={{ ...rest.accessibilityState, disabled: blocked, ...(busy ? { busy } : null), ...(selected === undefined ? {} : { selected }), ...(checked === undefined ? {} : { checked }) }}
        disabled={blocked}
        hitSlop={hitSlop}
        style={place}
      >
        <Animated.View collapsable={false} style={[face, look]}>
          {shades ? <Animated.View testID="pressShade" pointerEvents="none" style={[StyleSheet.absoluteFill, { backgroundColor: shadeColor, borderRadius: face.borderRadius ?? 0 }, shade]} /> : null}
          {children}
        </Animated.View>
      </Pressable>
    </GestureDetector>
  );
}
