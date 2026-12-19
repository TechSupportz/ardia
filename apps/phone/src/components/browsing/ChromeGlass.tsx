import { useEffect, useRef, useState, type ComponentProps, type ReactNode } from "react";
import { StyleSheet } from "react-native";
import Animated, { cancelAnimation, Easing, ReduceMotion, runOnJS, useAnimatedStyle, useReducedMotion, useSharedValue, withTiming } from "react-native-reanimated";
import { lookGlassTint } from "../../lib/profileLook";
import { usePreferences } from "../../state/settings/store";
import { SystemGlass, systemGlassIsNative } from "../../platform/systemGlass";
import { barGlassDarkOverride, barGlassTint, inkOnGlass } from "./barGlassRules";
import { useBarTint, useBarTintScope } from "./barTint";
import { carriedFadeMs, carriedFadesTogether, carriedTravel, chromeUsesSystemGlass, systemGlassRadius } from "./chromeGlassRules";
import { ChromeSurface, SurfaceInkProvider, useDesign, useProfileLook, useTheme } from "../ui";
import { nativePlateShown, plateLatchAfter, plateLatchAfterFade } from "../ui/fadePlate";
import type { ChromeStyle } from "../../lib/appearance";

export function useChromeSystemGlass(previewed?: ChromeStyle) {
  const design = useDesign();
  const interfaceStyle = usePreferences((p) => p.interfaceStyle);
  const clarity = usePreferences((p) => p.glassClarity);
  return chromeUsesSystemGlass(systemGlassIsNative(), design, interfaceStyle, clarity, previewed);
}

type ShownEnd = (event: { nativeEvent: { shown: boolean } }) => void;

export type ChromeGlassProps = Omit<ComponentProps<typeof ChromeSurface>, "glassTint"> & { tint?: string | null; nativeID?: string; followsPage?: boolean };

export function ChromeGlass({ tint, nativeID, followsPage = false, ...props }: ChromeGlassProps) {
  const theme = useTheme();
  const look = useProfileLook();
  const native = useChromeSystemGlass(props.surface);
  const barMatchesPage = usePreferences((p) => p.barMatchesPage);
  const reduced = useReducedMotion();
  const [glassDark, setGlassDark] = useState<boolean | null>(null);
  const [plateLatched, setPlateLatched] = useState(props.shown !== false);
  const plateLatchedNow = plateLatchAfter(plateLatched, props.shown);
  if (plateLatchedNow !== plateLatched) setPlateLatched(plateLatchedNow);
  const incognito = props.incognito ?? false;
  const scope = useBarTintScope();
  const side = useBarTint("side", incognito, native ? undefined : props.dark);
  const glassTint = scope !== null && tint === undefined ? side.glass : tint;
  if (!native) return <ChromeSurface {...props} glassTint={glassTint} />;
  const lockedDark = barGlassDarkOverride(incognito, followsPage && barMatchesPage, props.dark, theme.dark);
  const carries = props.carriesContent === true && props.shown !== undefined;
  const fadesTogether = carriedFadesTogether(props.carriesContent === true, props.shown, reduced, props.fadesWithReduceMotion ?? false);
  const fadeLanded: ShownEnd = (event) => {
    setPlateLatched(plateLatchAfterFade(event.nativeEvent.shown));
    props.onShownEnd?.(event);
  };
  const ink = <SurfaceInkProvider dark={inkOnGlass(incognito, glassDark, props.dark ?? theme.dark, lockedDark)}>{props.children}</SurfaceInkProvider>;
  const glass = (
    <SystemGlass
      testID={props.testID}
      nativeID={nativeID}
      collapsable={false}
      style={props.style}
      interactive={props.interactive ?? true}
      incognito={incognito}
      dark={lockedDark}
      tint={barGlassTint(incognito, glassTint, lookGlassTint(look))}
      radius={systemGlassRadius(props.shape, props.cornerRadius)}
      shown={fadesTogether ? nativePlateShown(props.shown, plateLatchedNow) : (props.shown ?? true)}
      shownMs={fadesTogether ? 0 : (props.shownMs ?? 0)}
      onInkChange={(event) => setGlassDark(event.nativeEvent.dark)}
    >
      {carries && !fadesTogether ? (
        <CarriedContent shown={props.shown ?? true} shownMs={props.shownMs} fadesWithReduceMotion={props.fadesWithReduceMotion ?? false} onShownEnd={props.onShownEnd}>
          {ink}
        </CarriedContent>
      ) : (
        ink
      )}
    </SystemGlass>
  );
  const carried = fadesTogether ? (
    <CarriedContent shown={props.shown ?? true} shownMs={props.shownMs} fadesWithReduceMotion onShownEnd={fadeLanded}>
      {glass}
    </CarriedContent>
  ) : (
    glass
  );
  if (!carries || !props.shownTravel) return carried;
  return (
    <Travels shown={props.shown ?? true} shownMs={props.shownMs} travel={props.shownTravel}>
      {carried}
    </Travels>
  );
}

function useShownProgress(shown: boolean, shownMs: number | undefined, fadesWithReduceMotion: boolean, onShownEnd?: ShownEnd) {
  const progress = useSharedValue(0);
  const reduced = useReducedMotion();
  const settled = useRef(onShownEnd);
  settled.current = onShownEnd;
  const previous = useRef<boolean | null>(null);
  const transitioned = useRef(false);
  const running = useRef(false);
  useEffect(() => {
    const mounted = previous.current === null;
    if (previous.current === shown && !running.current) return;
    if (!mounted && previous.current !== shown) transitioned.current = true;
    previous.current = shown;
    if (mounted && !shown) return;
    const notifyOnEnd = transitioned.current;
    const duration = carriedFadeMs(shownMs, reduced, fadesWithReduceMotion);
    const target = shown ? 1 : 0;
    if (duration <= 0) {
      running.current = false;
      cancelAnimation(progress);
      progress.value = target;
      if (notifyOnEnd) settled.current?.({ nativeEvent: { shown } });
      return;
    }
    running.current = true;
    const notify = () => {
      running.current = false;
      if (notifyOnEnd) settled.current?.({ nativeEvent: { shown } });
    };
    progress.value = withTiming(target, { duration, reduceMotion: ReduceMotion.Never, easing: shown ? Easing.out(Easing.quad) : Easing.in(Easing.quad) }, (finished) => {
      "worklet";
      if (finished) runOnJS(notify)();
    });
    return () => cancelAnimation(progress);
  }, [shown]);
  return progress;
}

function CarriedContent({ shown, shownMs, fadesWithReduceMotion, onShownEnd, children }: { shown: boolean; shownMs?: number; fadesWithReduceMotion: boolean; onShownEnd?: ShownEnd; children: ReactNode }) {
  const progress = useShownProgress(shown, shownMs, fadesWithReduceMotion, onShownEnd);
  const faded = useAnimatedStyle(() => ({ opacity: progress.value }));
  return (
    <Animated.View collapsable={false} pointerEvents={shown ? "box-none" : "none"} accessibilityElementsHidden={!shown} importantForAccessibility={shown ? "auto" : "no-hide-descendants"} style={[styles.carried, faded]}>
      {children}
    </Animated.View>
  );
}

function Travels({ shown, shownMs, travel, children }: { shown: boolean; shownMs?: number; travel: number; children: ReactNode }) {
  const reduced = useReducedMotion();
  const progress = useShownProgress(shown, shownMs, false);
  const moved = useAnimatedStyle(() => ({ transform: [{ translateY: reduced ? 0 : carriedTravel(progress.value, travel) }] }), [reduced, travel]);
  return (
    <Animated.View collapsable={false} pointerEvents="box-none" style={[styles.carried, moved]}>
      {children}
    </Animated.View>
  );
}

const styles = StyleSheet.create({
  carried: { flex: 1, alignSelf: "stretch" },
});
