import { useMemo, type ReactNode } from "react";
import { Press } from "./Press";
import { StyleSheet, Text, View } from "react-native";
import { Gesture, GestureDetector } from "react-native-gesture-handler";
import Animated, { cancelAnimation, runOnJS, useAnimatedStyle, useSharedValue, withSpring, withTiming } from "react-native-reanimated";
import { rowDeletes, rowOffset } from "../../lib/sheetDrag";
import { haptic, prepareHaptic } from "../../state/app/haptics";
import { useReduceMotion } from "./contrast";
import { motionTokens, tabsMotion, velocityTowards } from "./motion";
import { Symbol } from "./Symbol";
import { useTheme } from "./theme";
import { font, ink, space, swipeDeleteLayout } from "./tokens";

export function SwipeToDelete({ onDelete, revealsOnly = false, children }: { onDelete: () => void; revealsOnly?: boolean; children: ReactNode }) {
  const theme = useTheme();
  const reduceMotion = useReduceMotion();
  const x = useSharedValue(0);
  const startX = useSharedValue(0);
  const committedX = useSharedValue(0);
  const width = useSharedValue(0);
  const active = useSharedValue(false);
  const flying = useSharedValue(false);
  const armed = useSharedValue(false);
  const swipe = useMemo(
    () =>
      Gesture.Pan()
        .activeOffsetX([-swipeDeleteLayout.slop, swipeDeleteLayout.slop])
        .failOffsetY([-swipeDeleteLayout.slop, swipeDeleteLayout.slop])
        .onBegin(() => {
          if (!revealsOnly) prepareHaptic("thresholdArm");
        })
        .onStart(() => {
          if (flying.value) return;
          active.value = true;
          cancelAnimation(x);
          startX.value = x.value;
        })
        .onUpdate((event) => {
          if (!active.value || flying.value) return;
          x.value = rowOffset(startX.value + event.translationX);
          if (revealsOnly) return;
          const arms = rowDeletes(x.value, 0);
          if (arms === armed.value) return;
          armed.value = arms;
          haptic(arms ? "thresholdArm" : "thresholdDisarm");
        })
        .onEnd((event, success) => {
          if (!success || !active.value || flying.value) return;
          active.value = false;
          armed.value = false;
          const offset = startX.value + event.translationX;
          if (revealsOnly) {
            const target = offset < -swipeDeleteLayout.revealWidth / 2 ? -swipeDeleteLayout.revealWidth : 0;
            committedX.value = target;
            const velocity = velocityTowards(x.value, target, event.velocityX);
            x.value = reduceMotion ? target : withSpring(target, { ...tabsMotion.settle, velocity, overshootClamping: true });
            return;
          }
          if (rowDeletes(offset, event.velocityX)) {
            flying.value = true;
            if (reduceMotion) {
              x.value = -width.value;
              flying.value = false;
              runOnJS(onDelete)();
            } else {
              x.value = withSpring(-width.value, { ...motionTokens.move, velocity: Math.min(event.velocityX, 0), overshootClamping: true }, (finished) => {
                flying.value = false;
                if (finished) runOnJS(onDelete)();
              });
            }
          } else {
            const velocity = x.value === 0 && event.velocityX > 0 ? 0 : event.velocityX;
            x.value = reduceMotion ? 0 : withSpring(0, { ...tabsMotion.settle, velocity, overshootClamping: true });
          }
        })
        .onFinalize((_event, success) => {
          if (success || !active.value || flying.value) return;
          active.value = false;
          armed.value = false;
          const rest = revealsOnly ? committedX.value : 0;
          if (x.value === rest) return;
          x.value = reduceMotion ? rest : withSpring(rest, tabsMotion.settle);
        }),
    [onDelete, revealsOnly, reduceMotion],
  );
  const row = useAnimatedStyle(() => ({ transform: [{ translateX: x.value }] }));
  const under = useAnimatedStyle(() => ({ opacity: x.value < 0 ? 1 : 0 }));
  return (
    <GestureDetector gesture={swipe}>
      <View
        onLayout={(event) => {
          width.value = event.nativeEvent.layout.width;
        }}
      >
        <Animated.View style={[StyleSheet.absoluteFill, styles.under, { backgroundColor: theme.destructive }, under]} accessibilityElementsHidden importantForAccessibility="no-hide-descendants">
          {revealsOnly ? (
            <Press kind="text"
              onPress={() => {
                if (flying.value) return;
                flying.value = true;
                if (reduceMotion) {
                  x.value = -width.value;
                  flying.value = false;
                  onDelete();
                } else {
                  x.value = withTiming(-width.value, { duration: tabsMotion.flyAway }, (finished) => {
                    flying.value = false;
                    if (finished) runOnJS(onDelete)();
                  });
                }
              }}
              style={styles.reveal}
            >
              <Text style={styles.revealText}>Delete</Text>
            </Press>
          ) : (
            <Symbol name="trash" size={swipeDeleteLayout.glyph} color={ink.white} />
          )}
        </Animated.View>
        <Animated.View style={row}>{children}</Animated.View>
      </View>
    </GestureDetector>
  );
}

const styles = StyleSheet.create({
  under: { alignItems: "flex-end", justifyContent: "center", paddingHorizontal: space.xl },
  reveal: { position: "absolute", right: 0, top: 0, bottom: 0, height: "100%", width: swipeDeleteLayout.revealWidth, alignItems: "center", justifyContent: "center" },
  revealText: { ...font.body, color: ink.white, fontWeight: "600" },
});
