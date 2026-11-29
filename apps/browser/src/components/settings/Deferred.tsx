import { createContext, useContext, useEffect, useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from "react";
import { Platform, Pressable, View } from "react-native";
import { settingsScrollFor } from "../../state/settings/settingsWindows";
import { currentSettingsSearch } from "../../state/settings/searchState";
import { settingsReachBottom, useSettingsReached } from "../../state/settings/settingsReach";

export const SettingsContentContext = createContext<RefObject<View | null> | null>(null);

const lazyOnOpen = (visit: number) => Platform.OS === "macos" && settingsScrollFor(visit) === 0 && currentSettingsSearch().reveal === null;

export function AfterSettingsLayout({ onReady }: { onReady: () => void }) {
  const frame = useRef<number | null>(null);
  useLayoutEffect(() => () => {
    if (frame.current !== null) cancelAnimationFrame(frame.current);
  }, []);
  return (
    <View onLayout={() => {
      if (frame.current === null) frame.current = requestAnimationFrame(onReady);
    }} />
  );
}

function usePlaceInContent(key: unknown) {
  const content = useContext(SettingsContentContext);
  const node = useRef<View>(null);
  const latest = useRef(key);
  latest.current = key;
  const [place, setPlace] = useState<{ key: unknown; y: number } | null>(null);
  const measure = () => {
    const view = node.current;
    const parent = content?.current;
    if (!view || !parent) return;
    const at = latest.current;
    view.measureLayout(parent, (_x, y) => {
      if (latest.current === at && node.current === view) setPlace((prev) => (prev && prev.key === at && prev.y === y ? prev : { key: at, y }));
    }, () => {});
  };
  return { ref: node, onLayout: measure, y: place && place.key === key ? place.y : null };
}

const PreviewsDeferredContext = createContext(false);

export const usePreviewsDeferred = () => useContext(PreviewsDeferredContext);

export function DeferredPreviews({ visit, children }: { visit: number; children: ReactNode }) {
  const [lazy] = useState(() => lazyOnOpen(visit));
  const place = usePlaceInContent(visit);
  const reached = useSettingsReached(visit, place.y);
  const [shown, setShown] = useState(!lazy);
  if (reached && !shown) setShown(true);
  return (
    <View ref={place.ref} collapsable={false} onLayout={place.onLayout}>
      <PreviewsDeferredContext.Provider value={!shown}>{children}</PreviewsDeferredContext.Provider>
    </View>
  );
}

export function useLiveRows(visit: number, total: number, batch: number) {
  const [count, setCount] = useState(() => (lazyOnOpen(visit) ? batch : Infinity));
  const edge = usePlaceInContent(count);
  const reached = useSettingsReached(visit, edge.y);
  useEffect(() => {
    if (reached && count < total) setCount((shown) => Math.max(shown, count + batch));
  }, [reached, count, total]);
  const showMore = () => setCount((shown) => shown + batch);
  const edgeAt = (index: number, row: ReactNode, key: string) =>
    index === count ? (
      <View key={key} ref={edge.ref} collapsable={false} onLayout={edge.onLayout}>
        {row}
      </View>
    ) : row;
  return { count, edgeAt, moreAt: (index: number) => (index === count ? showMore : undefined) };
}

export function usePendingRows(visit: number, total: number, batch: number, heightAt: (index: number) => number, layoutKey: string, eager = false) {
  const [count, setCount] = useState(() => (lazyOnOpen(visit) ? batch : Infinity));
  const shown = eager ? Infinity : count;
  const placeKey = `${shown}|${layoutKey}`;
  const edge = usePlaceInContent(placeKey);
  const reached = useSettingsReached(visit, edge.y);
  const heights = useRef(heightAt);
  heights.current = heightAt;
  useEffect(() => {
    if (!reached || edge.y === null || count >= total) return;
    const bottom = settingsReachBottom(visit);
    let next = count;
    let top = edge.y;
    while (next < total && (next < count + batch || top < bottom)) top += heights.current(next++);
    setCount((shown) => Math.max(shown, next));
  }, [reached, edge.y, count, total]);
  const showMore = () => setCount((shown) => Math.max(shown, count + batch));
  return { count: shown, showMore, edge: { key: `pending:${placeKey}`, ref: edge.ref, onLayout: edge.onLayout } };
}

export function ShowMore({ label, onPress, children }: { label: string; onPress?: () => void; children: ReactNode }) {
  if (!onPress) return children;
  return (
    <Pressable focusable accessibilityRole="button" accessibilityLabel={label} tooltip={label} onPress={onPress}>
      {children}
    </Pressable>
  );
}
