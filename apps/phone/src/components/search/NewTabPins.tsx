import { memo, useCallback, useEffect, useMemo, useRef, useState, type RefObject } from "react";
import { ScrollView, StyleSheet, useWindowDimensions, View, type ViewInstance } from "react-native";
import Animated, { FadeIn, FadeOut } from "react-native-reanimated";
import type { Point } from "../../lib/menuPlace";
import { menuOpenedHaptic } from "../../state/browse/tabMenus";
import { useSearchEditsPage, useSearchOpen, useSearchSession } from "../../state/search/hooks";
import { searchFieldText, searchState, settleSearchAsSubmitted, useSearch } from "../../state/search/store";
import { coverTray } from "../../state/search/trayBack";
import { openRemote, opensRemotely } from "../../state/sync/actions";
import { useSelectedProfile } from "../../state/sync/hooks";
import { shownSpace, useSync, type PinnedTile } from "../../state/sync/store";
import { useIncognito } from "../../state/tabs/hooks";
import { useTabs } from "../../state/tabs/store";
import { countUsage } from "../../state/telemetry/telemetry";
import { countRender } from "../../state/app/interactionPerf";
import { concentricRadius, FloatingMenu, space, tabsLayout, trayMotion, useTheme, type MenuItem } from "../ui";
import { useFocusReturn } from "../ui/focusReturn";
import { pinnedFolderMenu, pinnedLinkMenu, Tiles, tilesHeight, type PinOpener, type TileLook } from "../sync/SpacesParts";
import { searchPanel, searchPanelInk, searchPanelRadius } from "./searchPanelTokens";
import { useKeyboardTopFromBottom } from "./useKeyboardHeight";

export const NEW_TAB_PINS_MIN_ROOM = 64;

type PinsMenu = { kind: "link" | "folder"; pinKey: string; at: Point | null; anchor?: RefObject<ViewInstance | null>; from: RefObject<ViewInstance | null> | null; session: number; profileId: string };

export type NewTabPinsShown = { profileId: string; tiles: PinnedTile[] };

type PinEntry = { url: string; title: string };

export function pinEntry(tiles: readonly PinnedTile[], key: string | null): PinEntry | null {
  if (key === null) return null;
  for (const tile of tiles) {
    if (tile.key === key && !tile.folder?.length) return { url: tile.url, title: tile.title };
    const inFolder = (tile.folder ?? []).find((tab) => tab.key === key);
    if (inFolder) return { url: inFolder.url, title: inFolder.title };
  }
  return null;
}

function offeredPin(session: number, profileId: string, key: string | null): PinEntry | null {
  const search = searchState();
  if (!search.open || search.session !== session || search.editsPage || searchFieldText().trim() !== "" || useTabs.getState().incognito) return null;
  const profile = shownSpace(useSync.getState());
  return profile?.syncId === profileId ? pinEntry(profile.pinned.tiles, key) : null;
}

const opensOfferedPin =
  (session: number, profileId: string, onLeave: () => void): PinOpener =>
  (_url, _title, key) => {
    const entry = offeredPin(session, profileId, key);
    if (!entry || !opensRemotely(entry.url)) return;
    countUsage("new_tab_pins_opened");
    openRemote(entry.url, entry.title, profileId, key);
    settleSearchAsSubmitted();
    onLeave();
  };

function menuItems(menu: PinsMenu, tiles: readonly PinnedTile[], open: PinOpener): MenuItem[] {
  const tile = tiles.find((candidate) => candidate.key === menu.pinKey);
  if (!tile) return [];
  if (menu.kind === "folder") return tile.folder?.length ? pinnedFolderMenu(tile, menu.profileId, open) : [];
  return tile.folder?.length ? [] : pinnedLinkMenu(tile.url, tile.title, menu.profileId, tile.key, open, () => offeredPin(menu.session, menu.profileId, tile.key));
}

const leavesNothing = () => undefined;

export function useNewTabPins(standby = false): NewTabPinsShown | null {
  const liveEditsPage = useSearchEditsPage();
  const liveFieldEmpty = useSearch((state) => state.text.trim() === "");
  const editsPage = !standby && liveEditsPage;
  const fieldEmpty = standby || liveFieldEmpty;
  const incognito = useIncognito();
  const profile = useSelectedProfile();
  const profileId = profile?.syncId ?? null;
  const tiles = profile?.pinned.tiles ?? null;
  const offered = profileId !== null && tiles !== null && tiles.length > 0 && !incognito && !editsPage && fieldEmpty;
  return useMemo(() => (offered ? { profileId: profileId!, tiles: tiles! } : null), [offered, profileId, tiles]);
}

const PANEL_PINS_TOP = searchPanel.fieldInset - space.xs;
const PANEL_TILES = { spacing: searchPanel.fieldInset, faceRadius: concentricRadius(searchPanelRadius(searchPanel.fieldHeight), searchPanel.fieldInset) };

const knownPanelPins = new Map<string, number>();

export type PanelPinsBlock = { pins: NewTabPinsShown | null; width: number; height: number; scrolls: boolean; onMeasured: (contentHeight: number) => void };

export function usePanelPins({ closing, room, standby = false, availableWidth }: { closing: boolean; room: number; standby?: boolean; availableWidth?: number }): PanelPinsBlock {
  const live = useNewTabPins(standby);
  const open = useSearchOpen() || standby;
  const kept = useRef<NewTabPinsShown | null>(null);
  if (!closing) kept.current = open ? live : null;
  const pins = closing ? kept.current : open ? live : null;
  const window = useWindowDimensions();
  const width = availableWidth ?? window.width;
  const { fontScale } = window;
  const sizeKey = pins ? `${pins.tiles.length}:${Math.round(width)}:${fontScale}` : "";
  const [measured, setMeasured] = useState<{ key: string; height: number } | null>(null);
  const natural = pins ? (measured?.key === sizeKey ? measured.height : knownPanelPins.get(sizeKey) ?? PANEL_PINS_TOP + tilesHeight(pins.tiles.length, width, fontScale, PANEL_TILES.spacing)) : 0;
  const shown = pins !== null && room >= NEW_TAB_PINS_MIN_ROOM;
  const onMeasured = useCallback(
    (contentHeight: number) => {
      if (!sizeKey || contentHeight <= 0) return;
      knownPanelPins.set(sizeKey, contentHeight);
      setMeasured((was) => (was?.key === sizeKey && Math.abs(was.height - contentHeight) < 0.5 ? was : { key: sizeKey, height: contentHeight }));
    },
    [sizeKey],
  );
  const shownPins = shown ? pins : null;
  const height = shown ? Math.min(natural, room) : 0;
  const scrolls = shown && natural > room;
  return useMemo(() => ({ pins: shownPins, width, height, scrolls, onMeasured }), [shownPins, width, height, scrolls, onMeasured]);
}

function PinTiles({ pins, closing, standby, anchorShift, onLeave, look, availableWidth }: { pins: NewTabPinsShown; closing: boolean; standby: boolean; anchorShift: number; onLeave: () => void; look?: TileLook; availableWidth?: number }) {
  countRender("PinTiles");
  const live = useSearchSession();
  const session = standby ? live + 1 : live;
  const window = useWindowDimensions();
  const keyboardTop = useKeyboardTopFromBottom();
  const returnFocus = useFocusReturn();
  const stopReturn = useRef<() => void>(() => undefined);
  useEffect(() => () => stopReturn.current(), []);
  const [menu, setMenu] = useState<PinsMenu | null>(null);
  const opener = useMemo(() => opensOfferedPin(session, pins.profileId, onLeave), [session, pins.profileId, onLeave]);
  const items = !closing && menu && menu.session === session && menu.profileId === pins.profileId ? menuItems(menu, pins.tiles, opener) : [];
  const menuShown = menu !== null && items.length > 0;
  const menuStale = menu !== null && !menuShown;
  useEffect(() => {
    if (menuStale) setMenu(null);
  }, [menuStale]);
  useEffect(() => (menuShown ? coverTray() : undefined), [menuShown]);
  const openMenu = (next: Omit<PinsMenu, "session" | "profileId">) => {
    stopReturn.current();
    menuOpenedHaptic();
    setMenu({ ...next, session, profileId: pins.profileId });
  };
  const closeMenu = (chosen?: boolean) => {
    const from = menu?.from ?? null;
    const pinKey = menu?.pinKey ?? null;
    setMenu(null);
    if (chosen || !from) return;
    stopReturn.current = returnFocus(
      () => from.current,
      () => {
        const now = searchState();
        if (!now.open || now.session !== session) return false;
        return (shownSpace(useSync.getState())?.pinned.tiles ?? []).some((tile) => tile.key === pinKey);
      },
    );
  };
  return (
    <View collapsable={false} pointerEvents={closing ? "none" : "box-none"} importantForAccessibility={closing ? "no-hide-descendants" : "auto"} accessibilityElementsHidden={closing}>
      <Tiles
        key={`${session}:${pins.profileId}`}
        tiles={pins.tiles}
        profileId={pins.profileId}
        open={opener}
        spacing={look}
        availableWidth={availableWidth}
        onLink={(_url, _title, at, pinnedKey, from) => {
          if (standby) return;
          if (pinnedKey !== null) openMenu({ kind: "link", pinKey: pinnedKey, at, from: from ?? null });
        }}
        onFolder={(tile, anchor) => {
          if (!standby) openMenu({ kind: "folder", pinKey: tile.key, at: null, anchor, from: anchor });
        }}
      />
      {menuShown ? (
        <FloatingMenu
          items={items}
          anchor={menu.anchor}
          anchorShift={anchorShift}
          at={menu.at}
          floor={keyboardTop ? window.height - keyboardTop : null}
          dimmed={menu.at !== null}
          frost={null}
          place={{ top: 0, left: space.xl, width: tabsLayout.menuWidth }}
          onDismiss={closeMenu}
        />
      ) : null}
    </View>
  );
}

export function NewTabPins({ onLeave = leavesNothing, availableWidth }: { onLeave?: () => void; availableWidth?: number }) {
  const pins = useNewTabPins();
  const open = useSearchOpen();
  if (!pins || !open) return null;
  return (
    <Animated.View testID="newTabPins" entering={FadeIn.duration(trayMotion.resultsIn)} pointerEvents="box-none">
      <PinTiles pins={pins} closing={false} standby={false} anchorShift={0} onLeave={onLeave} availableWidth={availableWidth} />
    </Animated.View>
  );
}

export const DOCKED_PIN = 52;

export function DockedPins({ closing, onLeave = leavesNothing }: { closing: boolean; onLeave?: () => void }) {
  const live = useNewTabPins();
  const kept = useRef<NewTabPinsShown | null>(null);
  if (!closing) kept.current = live;
  const pins = closing ? kept.current : live;
  const incognito = useIncognito();
  const theme = useTheme();
  if (!pins) return null;
  return (
    <Animated.View testID="newTabPins" entering={FadeIn.duration(trayMotion.resultsIn)} exiting={FadeOut.duration(trayMotion.resultsIn)} pointerEvents="box-none" style={styles.docked}>
      <PinTiles pins={pins} closing={closing} standby={false} anchorShift={0} onLeave={onLeave} look={{ spacing: searchPanel.fieldInset, icon: DOCKED_PIN, fill: searchPanelInk(incognito, theme.dark).field }} />
    </Animated.View>
  );
}

export const PanelPins = memo(function PanelPins({ block, closing, standby = false, anchorShift = 0, onLeave = leavesNothing }: { block: PanelPinsBlock; closing: boolean; standby?: boolean; anchorShift?: number; onLeave?: () => void }) {
  const incognito = useIncognito();
  const theme = useTheme();
  if (!block.pins) return null;
  return (
    <Animated.View testID="newTabPins" entering={FadeIn.duration(trayMotion.resultsIn)} style={[styles.panel, { height: block.height }]} pointerEvents="box-none">
      <ScrollView
        testID="newTabPinsScroll"
        style={styles.scroll}
        contentContainerStyle={styles.panelContent}
        scrollEnabled={block.scrolls}
        bounces={false}
        overScrollMode="never"
        showsVerticalScrollIndicator={false}
        keyboardShouldPersistTaps="handled"
        keyboardDismissMode="none"
        onContentSizeChange={(_width, height) => block.onMeasured(height)}
      >
        <PinTiles pins={block.pins} closing={closing} standby={standby} anchorShift={anchorShift} onLeave={onLeave} availableWidth={block.width} look={{ ...PANEL_TILES, fill: searchPanelInk(incognito, theme.dark).field }} />
      </ScrollView>
    </Animated.View>
  );
});

const styles = StyleSheet.create({
  panel: { overflow: "hidden" },
  scroll: { flex: 1 },
  panelContent: { paddingTop: PANEL_PINS_TOP },
  docked: { paddingBottom: space.s },
});
