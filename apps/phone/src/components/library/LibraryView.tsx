import { useEffect, useMemo, useState, type ReactNode } from "react";
import { ActivityIndicator, BackHandler, Pressable, RefreshControl, SectionList, StyleSheet, Text, TextInput, useWindowDimensions, View } from "react-native";
import Animated from "react-native-reanimated";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import type { BookmarkItem } from "../../platform/sync";
import type { Point } from "../../lib/menuPlace";
import { copyLink, menuOpenedHaptic, shareUrl } from "../../state/browse/tabMenus";
import { bookmarkMatches, bookmarkSections } from "../../state/library/bookmarkSearch";
import { historyDays, historyDayTitle, historyHost, type HistoryEntry } from "../../state/library/historyTimeline";
import { clockTime, downloadSubtitle } from "../../state/library/libraryText";
import { useHistoryList } from "../../state/library/hooks";
import {
  closeLibrary,
  deleteAllDownloads,
  deleteDownload,
  LIBRARY_CLEAR_DATA,
  LIBRARY_NAMES,
  LIBRARY_SEARCH_PROMPTS,
  loadDownloads,
  loadMoreHistory,
  openFromLibrary,
  popLibraryPage,
  previewDownload,
  pushLibraryPage,
  shareDownload,
  useLibrary,
  type DownloadedFile,
} from "../../state/library/store";
import { useSelectedProfile, useSyncEnabled } from "../../state/sync/hooks";
import { useRunningDownloads } from "../../state/downloads/running";
import { cancelDownloadLabel, downloadHeaders, DOWNLOADED_FILES, DOWNLOADS_IN_PROGRESS, FAILED_DETAIL_FALLBACK, FAILED_DOWNLOADS, removeFailedLabel, retryDownloadLabel, rowFraction, runningDetail, type FailedDownload, type RunningDownload } from "../../state/downloads/runningRules";
import { useDownloadOutcomes } from "../../state/downloads/outcomes";
import { cancelDownload, refreshRunningDownloads, removeFailedDownload, retryDownload, useFailedCanRetry } from "../../state/page/pageDownloads";
import { downloadFailedTitle } from "../../state/page/pagePrompts";
import { DownloadWarningGlyph } from "../browsing/DownloadIndicator";
import { ClearDataPage } from "../settings/DataPages";
import { EmptyState } from "../settings/SettingsKit";
import { MenuTrigger, confirmInSheet } from "../ui/MenuTrigger";
import { actionWords, dismissWords, listWords } from "../../lib/sharedWords";
import { listSheetWords } from "./listSheetWords";
import { ActionButton, ConfirmSheet, Favicon, iconRoles, LoadingState, NoResultsState, FloatingMenu, font, LookBackdrop, radius, space, SwipeToDelete, Symbol, tabsLayout, tabsMotion, useSheetFrame, useTheme, type Confirmation, type MenuItem, Press, FieldAccessory, controlSize, settingsLayout, smoothCorners } from "../ui";
import { LibrarySwitcher } from "./LibrarySwitcher";
import { libraryLayout, listRowLayout } from "./listSheetTokens";

const AnimatedSectionList = Animated.createAnimatedComponent(SectionList) as unknown as typeof SectionList;

const FOLDER = "folder:";
const ROW_FAVICON = 20;
const ROW_FAVICON_SCALE_CAP = 2;
const DEVICE_GLYPH = 13;

const shareable = (url: string) => /^https?:\/\//i.test(url);

type RowMenu = { items: MenuItem[]; at: Point };

const linkItems = (url: string, title: string): MenuItem[] =>
  shareable(url)
    ? [
        { label: actionWords.copyLink, icon: iconRoles.copyLink, onPress: () => copyLink(url) },
        { label: actionWords.share, icon: iconRoles.share, onPress: () => shareUrl(url, title) },
      ]
    : [];

function openRow(url: string, title: string) {
  openFromLibrary(url, title);
}

function findFolder(items: readonly BookmarkItem[], key: string): BookmarkItem | null {
  for (const item of items) {
    if (item.key === key && !item.url) return item;
    const found = item.children ? findFolder(item.children, key) : null;
    if (found) return found;
  }
  return null;
}

function useBookmarks(): BookmarkItem[] {
  const enabled = useSyncEnabled();
  const profile = useSelectedProfile();
  return enabled ? (profile?.bookmarks ?? []) : [];
}

function useRowIcon() {
  const { fontScale } = useWindowDimensions();
  return ROW_FAVICON * Math.min(fontScale, ROW_FAVICON_SCALE_CAP);
}

export function LibraryView() {
  const theme = useTheme();
  const insets = useSafeAreaInsets();
  const { width } = useWindowDimensions();
  const frame = useSheetFrame();
  const section = useLibrary((s) => s.section);
  const alone = useLibrary((s) => s.alone);
  const path = useLibrary((s) => s.path);
  const hasFiles = useLibrary((s) => s.files.length > 0);
  const bookmarks = useBookmarks();
  const [query, setQuery] = useState("");
  const [rowMenu, setRowMenu] = useState<RowMenu | null>(null);
  const [confirmation, setConfirmation] = useState<Confirmation | null>(null);
  const route = path.at(-1);
  const clearing = route === LIBRARY_CLEAR_DATA;
  useEffect(() => setQuery(""), [section]);
  useEffect(() => {
    if (!query || clearing) return;
    const back = BackHandler.addEventListener("hardwareBackPress", () => {
      setQuery("");
      return true;
    });
    return () => back.remove();
  }, [Boolean(query), clearing]);
  if (clearing) return <ClearDataPage onBack={popLibraryPage} />;
  const folderKey = route?.startsWith(FOLDER) ? route.slice(FOLDER.length) : null;
  const folder = folderKey ? findFolder(bookmarks, folderKey) : null;
  const prompt = folderKey ? null : LIBRARY_SEARCH_PROMPTS[section];
  const showMenu = (items: MenuItem[], at: Point) => {
    menuOpenedHaptic();
    setRowMenu({ items, at });
  };
  const confirmDeleteAll = () => {
    const asked: Confirmation = {
      title: "Delete All Downloads?",
      message: "The files are removed from this phone.",
      action: listSheetWords.deleteAll,
      run: () => {
        deleteAllDownloads();
      },
    };
    confirmInSheet(asked, () => setConfirmation(asked));
  };
  const items: MenuItem[] = [
    ...(section === "downloads" ? ([{ label: listSheetWords.deleteAllEntry, icon: "trash", destructive: true, disabled: !hasFiles, onPress: confirmDeleteAll }, "divider"] as MenuItem[]) : []),
    {
      label: "Clear Browsing Data",
      icon: "eraserFill",
      onPress: () => pushLibraryPage(LIBRARY_CLEAR_DATA),
    },
  ];
  const listBottom = insets.bottom + space.l;
  const content = folderKey ? (
    <BookmarkFolder folder={folder} bottom={listBottom} onMenu={showMenu} />
  ) : section === "history" ? (
    <HistoryList query={query} bottom={listBottom} onMenu={showMenu} />
  ) : section === "bookmarks" ? (
    <BookmarkList bookmarks={bookmarks} query={query} bottom={listBottom} onMenu={showMenu} />
  ) : (
    <DownloadList bottom={listBottom} onMenu={showMenu} />
  );
  return (
    <View testID="libraryView" style={StyleSheet.absoluteFill}>
      <LookBackdrop />
      <View style={[styles.column, { paddingTop: frame ? 0 : insets.top }]}>
        <View style={styles.top}>
          {folderKey ? (
            <Press kind="icon" label="Back" onPress={popLibraryPage} style={styles.topButton}>
              <Symbol name="chevronLeft" size={20} color={theme.spaceAccentInk} />
            </Press>
          ) : (
            <Press kind="text" label={dismissWords.done} onPress={closeLibrary} style={styles.topButton}>
              <Text style={[font.body, styles.bold, { color: theme.spaceAccentInk }]}>{dismissWords.done}</Text>
            </Press>
          )}
          <Text accessibilityRole="header" numberOfLines={1} style={[font.body, styles.bold, styles.title, { color: theme.label }]}>
            {folderKey ? folder?.title || "Untitled Folder" : LIBRARY_NAMES[section]}
          </Text>
          <MenuTrigger items={items} trigger="tap" place={{ right: space.s, width: Math.min(tabsLayout.menuWidth, width - space.l) }}>
            {({ onPress }) => (
              <Press kind="icon" label={actionWords.more} onPress={onPress ?? (() => undefined)} style={[styles.topButton, styles.end]}>
                <Symbol name={iconRoles.more} size={22} color={theme.spaceAccentInk} />
              </Press>
            )}
          </MenuTrigger>
        </View>
        {folderKey || alone ? null : <LibrarySwitcher section={section} budget={width - space.l * 2} chrome="drawn" />}
        {prompt ? <SearchField prompt={prompt} query={query} onChange={setQuery} /> : null}
        {content}
      </View>
      {rowMenu ? <FloatingMenu items={rowMenu.items} at={rowMenu.at} dimmed place={{ width: Math.min(tabsLayout.menuWidth, width - space.xl * 2) }} onDismiss={() => setRowMenu(null)} /> : null}
      {confirmation ? <ConfirmSheet confirmation={confirmation} onClose={() => setConfirmation(null)} /> : null}
    </View>
  );
}

function SearchField({ prompt, query, onChange }: { prompt: string; query: string; onChange: (text: string) => void }) {
  const theme = useTheme();
  return (
    <View style={[styles.search, { backgroundColor: theme.fieldFill }]}>
      <Symbol name="magnifyingglass" size={17} color={theme.secondaryLabel} />
      <TextInput
        testID="librarySearch"
        value={query}
        onChangeText={onChange}
        placeholder={prompt}
        placeholderTextColor={theme.secondaryLabel}
        style={[font.body, styles.input, { color: theme.label }]}
        selectionColor={theme.spaceAccentInk}
        autoCorrect={false}
        autoCapitalize="none"
      />
      {query ? (
        <FieldAccessory icon={iconRoles.clearText} label={actionWords.clearText} color={theme.secondaryLabel} layout="slop" onPress={() => onChange("")} />
      ) : null}
    </View>
  );
}

const noResults = (query: string) => <NoResultsState query={query.trim()} />;

type MenuOpener = (items: MenuItem[], at: Point) => void;

function CardCell({ index, count, inset, children }: { index: number; count: number; inset: number; children: ReactNode }) {
  const theme = useTheme();
  const first = index === 0;
  const last = index === count - 1;
  return (
    <View style={[styles.card, { backgroundColor: theme.groupFill }, first ? styles.cardTop : null, last ? styles.cardBottom : null]}>
      {children}
      {last ? null : <View style={[styles.cardDivider, { marginLeft: inset, backgroundColor: theme.separator }]} />}
    </View>
  );
}

const cardInset = (iconSize: number) => space.l + iconSize + space.m;

function SectionHeader({ title }: { title: string }) {
  const theme = useTheme();
  return (
    <Text accessibilityRole="header" style={[font.footnote, styles.section, { color: theme.secondaryLabel, backgroundColor: theme.canvas }]}>
      {title}
    </Text>
  );
}

function HistoryList({ query, bottom, onMenu }: { query: string; bottom: number; onMenu: MenuOpener }) {
  const frame = useSheetFrame();
  const { entries, loaded, failed, pending, query: searched, retry, remove } = useHistoryList(query);
  const now = Date.now();
  const sections = useMemo(() => historyDays(entries).map((day) => ({ key: String(day.day), title: historyDayTitle(day.day, now), data: day.entries })), [entries]);
  const iconSize = useRowIcon();
  const theme = useTheme();
  const error = failed ? (
    <View style={styles.historyError}>
      <Text accessibilityLiveRegion="polite" style={[font.subheadline, styles.shrink, { color: theme.label }]}>Couldn't load History</Text>
      <ActionButton title={actionWords.retry} onPress={retry} variant="plain" size="compact" />
    </View>
  ) : null;
  if (!entries.length) {
    if (error) return error;
    if (!loaded || pending) return <LoadingState testID="libraryLoading" />;
    return searched ? noResults(searched) : <EmptyState title="No History" message="Pages you visit here and on your Mac show up here." icon="clockArrow" />;
  }
  return (
    <>
      {error}
      {pending ? <ActivityIndicator accessibilityLabel={listWords.loading} color={theme.secondaryLabel} /> : null}
      <AnimatedSectionList bounces={false} overScrollMode="never"
        testID="libraryHistory"
        sections={sections}
        keyExtractor={(entry) => entry.url}
        keyboardShouldPersistTaps="handled"
        keyboardDismissMode="on-drag"
        stickySectionHeadersEnabled
        {...frame?.list(false)}
        contentContainerStyle={{ paddingBottom: bottom }}
        renderSectionHeader={({ section }) => <SectionHeader title={section.title} />}
        renderItem={({ item, index, section }) => (
          <CardCell index={index} count={section.data.length} inset={cardInset(iconSize)}>
            <HistoryRow entry={item} iconSize={iconSize} onMenu={onMenu} onDelete={() => remove([item])} />
          </CardCell>
        )}
        onEndReached={failed ? undefined : loadMoreHistory}
        onEndReachedThreshold={2}
      />
    </>
  );
}

function HistoryRow({ entry, iconSize, onMenu, onDelete }: { entry: HistoryEntry; iconSize: number; onMenu: MenuOpener; onDelete: () => void }) {
  const theme = useTheme();
  const host = historyHost(entry.url);
  const time = clockTime(entry.visitedAt);
  const thisDevice = entry.source === "thisDevice";
  return (
    <SwipeToDelete onDelete={onDelete}>
      <LibraryRow
        title={entry.title || entry.url}
        label={`${entry.title || entry.url}, ${host}, ${time}, ${thisDevice ? "This phone" : "Another device"}`}
        icon={<Favicon iconUrl={null} pageUrl={entry.url} size={iconSize} />}
        onPress={() => openRow(entry.url, entry.title)}
        onLongPress={(at) => onMenu([...linkItems(entry.url, entry.title), "divider", { label: "Delete", icon: "trash", destructive: true, onPress: onDelete }], at)}
      >
        <View style={styles.subtitle}>
          <Symbol name={thisDevice ? "iphone" : "laptop"} size={DEVICE_GLYPH} color={theme.secondaryLabel} />
          <Text style={[font.footnote, styles.shrink, { color: theme.secondaryLabel }]} numberOfLines={1}>{`${host} · ${time}`}</Text>
        </View>
      </LibraryRow>
    </SwipeToDelete>
  );
}

function LibraryRow({ title, label, icon, onPress, onLongPress, hint = "Opens the page.", children }: { title: string; label?: string; icon: ReactNode; onPress: () => void; onLongPress?: (at: Point) => void; hint?: string; children?: ReactNode }) {
  const theme = useTheme();
  return (
    <Press kind="row"
      accessibilityRole="button"
      accessibilityLabel={label}
      accessibilityHint={hint}
      onPress={onPress}
      onLongPress={onLongPress ? (event) => onLongPress({ x: event.nativeEvent.pageX, y: event.nativeEvent.pageY }) : undefined}
      delayLongPress={tabsMotion.longPress}
      style={styles.row}
    >
      <View style={styles.icon}>{icon}</View>
      <View style={styles.label}>
        <Text style={[font.body, { color: theme.label }]} numberOfLines={1}>
          {title}
        </Text>
        {children}
      </View>
    </Press>
  );
}

function BookmarkList({ bookmarks, query, bottom, onMenu }: { bookmarks: BookmarkItem[]; query: string; bottom: number; onMenu: MenuOpener }) {
  const frame = useSheetFrame();
  const enabled = useSyncEnabled();
  const iconSize = useRowIcon();
  const trimmed = query.trim();
  const matches = useMemo(() => (trimmed ? bookmarkMatches(bookmarks, trimmed) : null), [bookmarks, trimmed]);
  const sections = useMemo(() => (matches ? [{ id: "matches", title: null, data: matches }] : bookmarkSections(bookmarks).map((section) => ({ id: section.id, title: section.title, data: section.items }))), [bookmarks, matches]);
  if (!bookmarks.length) return <EmptyState title="No Bookmarks" message={enabled ? "Bookmarks you save on your Mac show up here." : "Sync with your Mac to see its bookmarks here."} icon="star" />;
  if (matches && !matches.length) return noResults(trimmed);
  return (
    <AnimatedSectionList bounces={false}
      testID="libraryBookmarks"
      sections={sections}
      keyExtractor={(item) => item.key}
      keyboardShouldPersistTaps="handled"
      keyboardDismissMode="on-drag"
      stickySectionHeadersEnabled
      {...frame?.list(false)}
      contentContainerStyle={{ paddingBottom: bottom }}
      renderSectionHeader={({ section }) => (section.title ? <SectionHeader title={section.title} /> : null)}
      renderItem={({ item, index, section }) => (
        <CardCell index={index} count={section.data.length} inset={cardInset(iconSize)}>
          <BookmarkRow item={item} iconSize={iconSize} onMenu={onMenu} />
        </CardCell>
      )}
    />
  );
}

function BookmarkFolder({ folder, bottom, onMenu }: { folder: BookmarkItem | null; bottom: number; onMenu: MenuOpener }) {
  const frame = useSheetFrame();
  const iconSize = useRowIcon();
  const children = folder?.children ?? [];
  if (!children.length) return <EmptyState title="Empty Folder" message="" icon="folderFill" />;
  return (
    <Animated.FlatList bounces={false} overScrollMode="never"
      testID="libraryFolder"
      data={children}
      keyExtractor={(item) => item.key}
      {...frame?.list(false)}
      contentContainerStyle={{ paddingBottom: bottom }}
      renderItem={({ item, index }) => (
        <CardCell index={index} count={children.length} inset={cardInset(iconSize)}>
          <BookmarkRow item={item} iconSize={iconSize} onMenu={onMenu} />
        </CardCell>
      )}
    />
  );
}

function BookmarkRow({ item, iconSize, onMenu }: { item: BookmarkItem; iconSize: number; onMenu: MenuOpener }) {
  const theme = useTheme();
  if (!item.url) {
    const count = (item.children ?? []).length;
    return (
      <LibraryRow
        title={item.title || "Untitled Folder"}
        label={`${item.title || "Untitled Folder"}, ${count.toLocaleString()}`}
        hint="Opens the folder."
        icon={<Symbol name="folderFill" size={iconSize} color={theme.secondaryLabel} />}
        onPress={() => pushLibraryPage(`${FOLDER}${item.key}`)}
      >
        <Text style={[font.footnote, { color: theme.secondaryLabel }]}>{count.toLocaleString()}</Text>
      </LibraryRow>
    );
  }
  const url = item.url;
  const links = linkItems(url, item.title);
  return (
    <LibraryRow title={item.title || url} icon={<Favicon iconUrl={null} pageUrl={url} size={iconSize} />} onPress={() => openRow(url, item.title)} onLongPress={links.length ? (at) => onMenu(links, at) : undefined}>
      <Text style={[font.footnote, { color: theme.secondaryLabel }]} numberOfLines={1}>
        {historyHost(url)}
      </Text>
    </LibraryRow>
  );
}

function DownloadList({ bottom, onMenu }: { bottom: number; onMenu: MenuOpener }) {
  const frame = useSheetFrame();
  const open = useLibrary((s) => s.open);
  const files = useLibrary((s) => s.files);
  const loaded = useLibrary((s) => s.filesLoaded);
  const running = useRunningDownloads((s) => s.running);
  const failed = useDownloadOutcomes((s) => s.failed);
  const [refreshing, setRefreshing] = useState(false);
  const iconSize = useRowIcon();
  useEffect(() => {
    if (!open) return;
    void loadDownloads();
    void refreshRunningDownloads();
  }, [open]);
  const refresh = async () => {
    setRefreshing(true);
    await Promise.all([loadDownloads(), refreshRunningDownloads()]);
    setRefreshing(false);
  };
  if (!loaded && !running.length && !failed.length) return <LoadingState testID="libraryLoading" />;
  if (!files.length && !running.length && !failed.length) return <EmptyState title="No Downloads" message="Files you download show up here." icon="arrowDownCircle" />;
  const headers = downloadHeaders(running.length, failed.length, files.length);
  const header =
    running.length || failed.length ? (
      <View>
        {running.length ? (
          <View testID="libraryRunning">
            <SectionHeader title={DOWNLOADS_IN_PROGRESS} />
            {running.map((row, index) => (
              <CardCell key={row.id} index={index} count={running.length} inset={cardInset(iconSize)}>
                <RunningRow row={row} />
              </CardCell>
            ))}
          </View>
        ) : null}
        {failed.length ? (
          <View testID="libraryFailed">
            {headers.failed ? <SectionHeader title={FAILED_DOWNLOADS} /> : null}
            {headers.failed ? null : <View style={styles.cardGap} />}
            {failed.map((entry, index) => (
              <CardCell key={entry.id} index={index} count={failed.length} inset={cardInset(iconSize)}>
                <FailedRow entry={entry} onMenu={onMenu} />
              </CardCell>
            ))}
          </View>
        ) : null}
        {headers.files ? <SectionHeader title={DOWNLOADED_FILES} /> : null}
      </View>
    ) : undefined;
  return (
    <Animated.FlatList
      testID="libraryDownloads"
      data={files}
      keyExtractor={(file) => file.uri}
      {...frame?.list(true)}
      refreshControl={<RefreshControl refreshing={refreshing} onRefresh={refresh} />}
      contentContainerStyle={{ paddingBottom: bottom }}
      ListHeaderComponent={header}
      renderItem={({ item, index }) => (
        <CardCell index={index} count={files.length} inset={cardInset(iconSize)}>
          <DownloadRow file={item} onMenu={onMenu} />
        </CardCell>
      )}
    />
  );
}

function FailedRow({ entry, onMenu }: { entry: FailedDownload; onMenu: MenuOpener }) {
  const theme = useTheme();
  const iconSize = useRowIcon();
  const canRetry = useFailedCanRetry(entry);
  const remove = () => removeFailedDownload(entry.id);
  const removeLabel = removeFailedLabel(entry.fileName);
  return (
    <SwipeToDelete onDelete={remove}>
      <View testID="libraryFailedRow" style={styles.row}>
        <View style={styles.icon}>
          <DownloadWarningGlyph size={iconSize} shade={theme.dark ? "dark" : "light"} />
        </View>
        <Pressable
          accessible
          accessibilityLabel={entry.reason ? `${downloadFailedTitle(entry.fileName)}, ${entry.reason}` : downloadFailedTitle(entry.fileName)}
          accessibilityActions={[{ name: "remove", label: removeLabel }]}
          onAccessibilityAction={(event) => (event.nativeEvent.actionName === "remove" ? remove() : undefined)}
          onLongPress={(event) => onMenu([{ label: "Remove", icon: "trash", destructive: true, onPress: remove }], { x: event.nativeEvent.pageX, y: event.nativeEvent.pageY })}
          delayLongPress={tabsMotion.longPress}
          style={styles.label}
        >
          <Text style={[font.body, { color: theme.label }]} numberOfLines={1} ellipsizeMode="middle">
            {entry.fileName || downloadFailedTitle("")}
          </Text>
          <Text testID="libraryFailedReason" style={[font.footnote, { color: theme.secondaryLabel }]} numberOfLines={listRowLayout.failedReasonLines}>
            {entry.reason ?? FAILED_DETAIL_FALLBACK}
          </Text>
        </Pressable>
        {canRetry ? (
          <Press kind="text" testID="libraryFailedRetry" label={retryDownloadLabel(entry.fileName)} hitSlop={RETRY_SLOP} onPress={() => retryDownload(entry.id)} style={[styles.retry, { backgroundColor: theme.fieldFill }]}>
            <Text style={[font.footnote, styles.bold, { color: theme.label }]}>{actionWords.retry}</Text>
          </Press>
        ) : null}
      </View>
    </SwipeToDelete>
  );
}

const RETRY_SLOP = (controlSize.hitTarget - libraryLayout.retryHeight) / 2;

function RunningRow({ row }: { row: RunningDownload }) {
  const theme = useTheme();
  const iconSize = useRowIcon();
  const detail = runningDetail(row);
  const fraction = rowFraction(row);
  return (
    <View testID="libraryRunningRow" style={styles.row}>
      <View style={styles.icon}>
        <Symbol name="arrowDownCircle" size={iconSize} color={theme.secondaryLabel} />
      </View>
      <View accessible accessibilityLabel={`${row.fileName}, ${detail}`} accessibilityLiveRegion="polite" style={styles.label}>
        <Text style={[font.body, { color: theme.label }]} numberOfLines={1} ellipsizeMode="middle">
          {row.fileName}
        </Text>
        <Text style={[font.footnote, { color: theme.secondaryLabel }]} numberOfLines={1}>
          {detail}
        </Text>
        <View style={[styles.track, { backgroundColor: theme.fieldFill }]}>
          <View testID="libraryRunningBar" style={[styles.fill, { backgroundColor: theme.spaceAccentInk, width: fraction === null ? RUNNING_UNKNOWN_SHARE : `${Math.round(fraction * 100)}%` }, fraction === null ? styles.fillUnknown : null]} />
        </View>
      </View>
      <Press kind="icon" testID="libraryRunningCancel" label={cancelDownloadLabel(row.fileName)} onPress={() => cancelDownload(row.id)} style={styles.cancel}>
        <Symbol name="xmarkCircleFill" size={libraryLayout.runningCancelGlyph} color={theme.secondaryLabel} />
      </Press>
    </View>
  );
}

const RUNNING_UNKNOWN_SHARE = "30%";

function DownloadRow({ file, onMenu }: { file: DownloadedFile; onMenu: MenuOpener }) {
  const theme = useTheme();
  const iconSize = useRowIcon();
  const subtitle = downloadSubtitle(file.size, file.modified);
  const remove = () => deleteDownload(file);
  return (
    <SwipeToDelete onDelete={remove}>
      <LibraryRow
        title={file.name}
        label={`${file.name}, ${subtitle}`}
        hint="Shows the file."
        icon={<Symbol name="docText" size={iconSize} color={theme.secondaryLabel} />}
        onPress={() => previewDownload(file)}
        onLongPress={(at) =>
          onMenu(
            [
              { label: actionWords.share, icon: iconRoles.share, onPress: () => shareDownload(file) },
              "divider",
              { label: "Delete", icon: "trash", destructive: true, onPress: remove },
            ],
            at,
          )
        }
      >
        <Text style={[font.footnote, { color: theme.secondaryLabel }]} numberOfLines={1}>
          {subtitle}
        </Text>
      </LibraryRow>
    </SwipeToDelete>
  );
}

const styles = StyleSheet.create({
  column: { flex: 1 },
  top: { minHeight: tabsLayout.archiveTop, flexDirection: "row", alignItems: "center", justifyContent: "space-between", paddingHorizontal: space.s },
  topButton: { minWidth: tabsLayout.archiveButton, minHeight: tabsLayout.archiveButton, justifyContent: "center", paddingHorizontal: space.s },
  end: { alignItems: "flex-end" },
  title: { flexShrink: 1, textAlign: "center" },
  bold: { fontWeight: "600" },
  search: {
    flexDirection: "row",
    alignItems: "center",
    gap: space.xs + 2,
    marginHorizontal: space.l,
    marginVertical: space.s,
    paddingHorizontal: space.s + 2,
    minHeight: tabsLayout.archiveField,
    borderRadius: radius.field - space.xs,
  },
  input: { flex: 1, paddingVertical: space.s },
  historyError: { flexDirection: "row", alignItems: "center", justifyContent: "space-between", gap: space.s, paddingHorizontal: space.l },
  section: { paddingHorizontal: space.xl, paddingTop: space.l, paddingBottom: space.xs, fontWeight: "600" },
  row: { flexDirection: "row", alignItems: "flex-start", gap: space.m, paddingHorizontal: space.l, paddingVertical: space.s },
  card: { marginHorizontal: space.l, overflow: "hidden" },
  cardTop: { borderTopLeftRadius: settingsLayout.groupRadius, borderTopRightRadius: settingsLayout.groupRadius, ...smoothCorners },
  cardBottom: { borderBottomLeftRadius: settingsLayout.groupRadius, borderBottomRightRadius: settingsLayout.groupRadius, ...smoothCorners },
  cardDivider: { height: StyleSheet.hairlineWidth },
  cardGap: { height: space.l },
  icon: { paddingTop: space.tight, alignSelf: "flex-start" },
  label: { flex: 1, gap: space.hair },
  subtitle: { flexDirection: "row", alignItems: "center", gap: space.xs },
  shrink: { flexShrink: 1 },
  track: { height: libraryLayout.runningBar, borderRadius: libraryLayout.runningBar / 2, overflow: "hidden", marginTop: space.xs },
  fill: { height: libraryLayout.runningBar, borderRadius: libraryLayout.runningBar / 2 },
  fillUnknown: { opacity: 0.5 },
  cancel: { minWidth: controlSize.hitTarget, minHeight: controlSize.hitTarget, alignItems: "center", justifyContent: "center", alignSelf: "center" },
  retry: { height: libraryLayout.retryHeight, paddingHorizontal: space.m, borderRadius: libraryLayout.retryHeight / 2, alignItems: "center", justifyContent: "center", alignSelf: "center" },
});
