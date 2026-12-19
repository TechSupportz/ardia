import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { settingsUI } from "@ardia/phone-native";
import { PlatformColor, StyleSheet, useWindowDimensions, View } from "react-native";
import { BottomSheet, Button, ConfirmationDialog, ContentUnavailableView, ContextMenu, HStack, Host, Image, List, Menu, NavigationDestination, NavigationLink, NavigationStack, ProgressView, RNHostView, Section, Spacer, SwipeActions, Text, Toolbar, ToolbarItem, useNativeState, VStack } from "@expo/ui/swift-ui";
import {
  accessibilityAddTraits,
  accessibilityElement,
  accessibilityLabel,
  alignmentGuide,
  buttonStyle,
  controlSize,
  disabled,
  font,
  foregroundStyle,
  frame,
  labelStyle,
  lineLimit,
  listRowBackground,
  listRowInsets,
  listStyle,
  navigationBarTitleDisplayMode,
  navigationTitle,
  onAppear,
  padding,
  refreshable,
  scrollContentBackground,
  scrollDismissesKeyboard,
  searchable,
  tint,
  truncationMode,
} from "@expo/ui/swift-ui/modifiers";
import type { BookmarkItem } from "../../platform/sync";
import { copyLink } from "../../state/browse/tabMenus";
import { bookmarkMatches, bookmarkSections } from "../../state/library/bookmarkSearch";
import { historyDays, historyDayTitle, historyHost, type HistoryEntry } from "../../state/library/historyTimeline";
import { clockTime, downloadSubtitle, FILE_SYMBOLS } from "../../state/library/libraryText";
import { eagerSections, LIST_PAGE_ROWS, sectionOverscan, sectionsWithin, sheetWasSlow } from "../../lib/sectionWindow";
import { countUsage } from "../../state/telemetry/telemetry";
import { useHistoryList } from "../../state/library/hooks";
import {
  closeLibrary,
  deleteAllDownloads,
  deleteDownload,
  followLibraryPath,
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
  type LibrarySection,
} from "../../state/library/store";
import { useRunningDownloads } from "../../state/downloads/running";
import { cancelDownloadLabel, downloadHeaders, DOWNLOADED_FILES, DOWNLOADS_IN_PROGRESS, FAILED_DETAIL_FALLBACK, FAILED_DOWNLOADS, removeFailedLabel, retryDownloadLabel, rowFraction, runningDetail, type FailedDownload, type RunningDownload } from "../../state/downloads/runningRules";
import { useDownloadOutcomes } from "../../state/downloads/outcomes";
import { cancelDownload, refreshRunningDownloads, removeFailedDownload, retryDownload, useFailedCanRetry } from "../../state/page/pageDownloads";
import { downloadFailedTitle } from "../../state/page/pagePrompts";
import { DownloadWarningGlyph } from "../browsing/DownloadIndicator";
import { useSelectedProfile, useSyncEnabled } from "../../state/sync/hooks";
import { ExpoClearDataPage } from "../settings/ExpoClearDataPage";
import { actionWords, listWords } from "../../lib/sharedWords";
import { DoneToolbarItem } from "../settings/ExpoSettingsDone";
import { bouncesWhenLong, contentMargins, iconRoles, modifierList, settingsChrome, sfName, useTheme } from "../ui";
import { LinkMenuItems, ListLoading, ListNoResults, ListRow, ListRowSubtitle, listSheetWords, opensPage } from "./listSheet";
import { LibrarySwitcher } from "./LibrarySwitcher";
import { libraryLayout as L, libraryToolbarSwitcherBudget, listRowLayout, listRowTitleLines } from "./listSheetTokens";

const SECONDARY = { type: "hierarchical", style: "secondary" } as const;
const FILL = Number.MAX_SAFE_INTEGER;
const FOLDER = "folder:";

const ROW_CHROME = [listRowBackground(PlatformColor("secondarySystemGroupedBackground")), listRowInsets({ top: 0, leading: L.page, bottom: 0, trailing: L.page }), alignmentGuide("listRowSeparatorLeading", listRowLayout.icon + listRowLayout.gap)];

const shareable = (url: string) => /^https?:\/\//i.test(url);

export function ExpoLibrarySheet() {
  const open = useLibrary((s) => s.open);
  return (
    <Host testID="expoLibrarySheet" style={styles.anchor} pointerEvents="none">
      <BottomSheet isPresented={open} onIsPresentedChange={(presented) => (presented ? undefined : closeLibrary())}>
        <LibraryNavigation />
      </BottomSheet>
    </Host>
  );
}

export function LibraryNavigation() {
  const section = useLibrary((s) => s.section);
  const alone = useLibrary((s) => s.alone);
  const path = useLibrary((s) => s.path);
  const hasFiles = useLibrary((s) => s.files.length > 0);
  const searchText = useNativeState("");
  const [query, setQuery] = useState("");
  const [confirmingDelete, setConfirmingDelete] = useState(false);
  useEffect(() => {
    searchText.value = "";
    setQuery("");
  }, [section]);
  const prompt = LIBRARY_SEARCH_PROMPTS[section];
  const page = modifierList(
    navigationTitle(LIBRARY_NAMES[section]),
    navigationBarTitleDisplayMode("inline"),
    tint(PlatformColor("systemBlue")),
    settingsChrome(),
    section === "history" ? null : bouncesWhenLong(),
    prompt ? searchable(searchText, { placement: "navigationBarDrawer", prompt, onChange: setQuery }) : null,
  );
  const content = section === "history" ? <HistoryContent query={query} page={page} /> : section === "bookmarks" ? <BookmarksContent query={query} page={page} /> : <DownloadsContent page={page} />;
  return (
    <NavigationStack path={path} onPathChange={followLibraryPath}>
      <Toolbar>
        <ConfirmationDialog title="Delete All Downloads?" isPresented={confirmingDelete} onIsPresentedChange={setConfirmingDelete} titleVisibility="visible">
          <ConfirmationDialog.Trigger>{content}</ConfirmationDialog.Trigger>
          <ConfirmationDialog.Actions>
            <Button
              role="destructive"
              label={listSheetWords.deleteAll}
              onPress={() => {
                deleteAllDownloads();
              }}
            />
          </ConfirmationDialog.Actions>
          <ConfirmationDialog.Message>
            <Text>The files are removed from this iPhone.</Text>
          </ConfirmationDialog.Message>
        </ConfirmationDialog>
        <Toolbar.Content>
          {alone ? null : (
            <ToolbarItem placement="principal">
              <ToolbarSwitcher section={section} />
            </ToolbarItem>
          )}
          <ToolbarItem placement="primaryAction">
            <Menu label={actionWords.more} systemImage={sfName(iconRoles.more)} modifiers={[accessibilityLabel(actionWords.more)]}>
              {section === "downloads" ? <Button label={listSheetWords.deleteAllEntry} systemImage="trash" role="destructive" onPress={() => setConfirmingDelete(true)} modifiers={[disabled(!hasFiles)]} /> : null}
              <Button label="Clear Browsing Data" onPress={() => pushLibraryPage(LIBRARY_CLEAR_DATA)} />
            </Menu>
          </ToolbarItem>
          <DoneToolbarItem onDone={closeLibrary} />
        </Toolbar.Content>
      </Toolbar>
      {path.map((key) => (
        <NavigationDestination key={key} value={key}>
          <LibraryDestination routeKey={key} />
        </NavigationDestination>
      ))}
    </NavigationStack>
  );
}

function ToolbarSwitcher({ section }: { section: LibrarySection }) {
  const { width } = useWindowDimensions();
  return (
    <RNHostView matchContents>
      <LibrarySwitcher section={section} budget={libraryToolbarSwitcherBudget(width)} chrome="toolbar" />
    </RNHostView>
  );
}

function LibraryDestination({ routeKey }: { routeKey: string }) {
  if (routeKey === LIBRARY_CLEAR_DATA) return <ExpoClearDataPage onCleared={popLibraryPage} />;
  if (routeKey.startsWith(FOLDER)) return <BookmarkFolderPage folderKey={routeKey.slice(FOLDER.length)} />;
  return null;
}

type PageModifiers = ReturnType<typeof modifierList>;

const listModifiers = (page: PageModifiers, extra: PageModifiers = []) => modifierList(...page, listStyle("insetGrouped"), contentMargins({ edges: "top", length: L.tight }), scrollContentBackground("hidden"), scrollDismissesKeyboard("immediately"), ...extra);

const noResults = (query: string, page: PageModifiers) => <ListNoResults query={query} modifiers={page} />;

function HistoryContent({ query, page }: { query: string; page: PageModifiers }) {
  const open = useLibrary((s) => s.open);
  const { entries, loaded, complete, failed, pending, query: searched, retry, remove } = useHistoryList(query);
  const days = useMemo(() => historyDays(entries), [entries]);
  const sizes = useMemo(() => days.map((day) => day.entries.length), [days]);
  const eager = useMemo(() => eagerSections(sizes), [sizes]);
  const [pageRows, setPageRows] = useState(LIST_PAGE_ROWS);
  const listed = sectionsWithin(sizes, pageRows);
  const tailSection = listed - 1;
  const more = useCallback(() => {
    const shownRows = sizes.slice(0, listed).reduce((sum, size) => sum + size, 0);
    const nextRows = shownRows + LIST_PAGE_ROWS;
    if (nextRows > pageRows) {
      countUsage("list_pages_added");
      setPageRows(nextRows);
    }
    if (listed === days.length && !complete && !failed) void loadMoreHistory();
  }, [complete, days.length, failed, listed, pageRows, sizes]);
  const requestedAt = useRef<number | null>(null);
  if (!open) requestedAt.current = null;
  else requestedAt.current ??= Date.now();
  useEffect(() => {
    if (!loaded) return;
    const frame = requestAnimationFrame(() => {
      if (sheetWasSlow(requestedAt.current, Date.now())) countUsage("list_sheets_late");
      requestedAt.current = null;
    });
    return () => cancelAnimationFrame(frame);
  }, [loaded]);
  const now = Date.now();
  const error = failed ? (
    <HStack spacing={L.tight} modifiers={[padding({ leading: L.page, trailing: L.page, vertical: L.tight })]}>
      <Text>Couldn't load History</Text>
      <Spacer />
      <Button label={actionWords.retry} onPress={retry} />
    </HStack>
  ) : null;
  if (!entries.length) {
    if (error) return <VStack modifiers={page}>{error}</VStack>;
    if (!loaded || pending) return <ListLoading modifiers={page} />;
    return searched ? noResults(searched, page) : <ContentUnavailableView title="No History" systemImage="clock" description="Pages you visit here and on your Mac show up here." modifiers={page} />;
  }
  return (
    <VStack spacing={0} modifiers={page}>
      {error}
      {pending ? <ProgressView modifiers={[accessibilityLabel(listWords.loading)]} /> : null}
      <List modifiers={listModifiers(modifierList(bouncesWhenLong()))}>
        {days.slice(0, listed).map((day, index) => (
          <HistoryDaySection key={day.day} title={historyDayTitle(day.day, now)} entries={day.entries} onDelete={remove} eager={eager[index] ?? false} onLast={index === tailSection && (listed < days.length || (!complete && !failed)) ? more : undefined} />
        ))}
      </List>
    </VStack>
  );
}

function HistoryDaySection({ title, entries, eager, onDelete, onLast }: { title: string; entries: HistoryEntry[]; eager: boolean; onDelete: (entries: readonly HistoryEntry[]) => void; onLast?: () => void }) {
  const tail = Math.max(0, entries.length - 10);
  const row = useCallback(({ item, index }: { item: HistoryEntry; index: number }) => (
    <HistoryRow entry={item} onDelete={() => onDelete([item])} onAppear={index === tail ? onLast : undefined} />
  ), [onDelete, onLast, tail]);
  const [seen, setSeen] = useState(false);
  const near = eager || seen;
  const wake = useCallback(() => setSeen(true), []);
  return (
    <LibraryCard title={title} onAppear={near ? undefined : wake}>
      <List.ForEach data={entries} keyExtractor={(entry) => entry.url} onDelete={(indices) => onDelete(indices.map((index) => entries[index]).filter((entry) => entry !== undefined))} estimatedItemSize={64} overscanCount={sectionOverscan(near)}>
        {row}
      </List.ForEach>
    </LibraryCard>
  );
}

function LibraryCard({ title, onAppear: appeared, children }: { title?: string | null; onAppear?: () => void; children: ReactNode }) {
  const header = title ? <Text modifiers={[accessibilityAddTraits(["isHeader"])]}>{title}</Text> : undefined;
  return (
    <Section header={header} modifiers={appeared ? [onAppear(appeared)] : undefined}>
      {children}
    </Section>
  );
}

function HistoryRow({ entry, onDelete, onAppear: appeared }: { entry: HistoryEntry; onDelete: () => void; onAppear?: () => void }) {
  const host = historyHost(entry.url);
  const time = clockTime(entry.visitedAt);
  const thisDevice = entry.source === "thisDevice";
  const subtitle = (
    <HStack spacing={L.deviceGap} modifiers={[accessibilityElement("ignore")]}>
      <Image systemName={thisDevice ? "iphone" : "laptopcomputer"} size={L.deviceGlyph} color={PlatformColor("secondaryLabel")} />
      <ListRowSubtitle text={`${host} · ${time}`} />
    </HStack>
  );
  return (
    <ContextMenu modifiers={ROW_CHROME}>
      <ContextMenu.Trigger>
        <LibraryRow title={entry.title} url={entry.url} subtitle={subtitle} label={`${entry.title || entry.url}, ${host}, ${time}, ${thisDevice ? "This iPhone" : "Another device"}`} onAppear={appeared} />
      </ContextMenu.Trigger>
      <ContextMenu.Items>
        {shareable(entry.url) ? <LinkMenuItems url={entry.url} onCopy={() => copyLink(entry.url)} /> : null}
        <Button label="Delete" systemImage="trash" role="destructive" onPress={onDelete} />
      </ContextMenu.Items>
    </ContextMenu>
  );
}

function LibraryRow({ title, url, subtitle, label, onAppear: appeared }: { title: string; url: string; subtitle: ReactNode; label?: string; onAppear?: () => void }) {
  return <ListRow title={title || url} subtitle={subtitle} label={label} leading={{ favicon: { url } }} hint="Opens the page." rowModifiers={[padding({ vertical: L.rowPadding }), ...(appeared ? [onAppear(appeared)] : [])]} onPress={opensPage(() => openFromLibrary(url, title))} />;
}

function useBookmarks(): BookmarkItem[] {
  const enabled = useSyncEnabled();
  const profile = useSelectedProfile();
  return enabled ? (profile?.bookmarks ?? []) : [];
}

function BookmarksContent({ query, page }: { query: string; page: PageModifiers }) {
  const enabled = useSyncEnabled();
  const bookmarks = useBookmarks();
  const trimmed = query.trim();
  const matches = useMemo(() => (trimmed ? bookmarkMatches(bookmarks, trimmed) : null), [bookmarks, trimmed]);
  const sections = useMemo(() => bookmarkSections(bookmarks), [bookmarks]);
  if (!bookmarks.length) return <ContentUnavailableView title="No Bookmarks" systemImage="book" description={enabled ? "Bookmarks you save on your Mac show up here." : "Sync with your Mac to see its bookmarks here."} modifiers={page} />;
  if (matches && !matches.length) return noResults(trimmed, page);
  return (
    <List modifiers={listModifiers(page)}>
      {matches ? (
        <BookmarkGroup title={null} items={matches} />
      ) : (
        sections.map((section) => <BookmarkGroup key={section.id} title={section.title} items={section.items} />)
      )}
    </List>
  );
}

function BookmarkGroup({ title, items }: { title: string | null; items: readonly BookmarkItem[] }) {
  return (
    <LibraryCard title={title}>
      {items.map((item) => (
        <BookmarkRow key={item.key} item={item} />
      ))}
    </LibraryCard>
  );
}

function BookmarkRow({ item }: { item: BookmarkItem }) {
  if (!item.url) {
    return (
      <NavigationLink value={`${FOLDER}${item.key}`} modifiers={ROW_CHROME}>
        <HStack spacing={listRowLayout.gap} modifiers={[padding({ vertical: L.folderPadding })]}>
          <Text>{item.title || "Untitled Folder"}</Text>
          <Spacer />
          <Text modifiers={[foregroundStyle(SECONDARY)]}>{(item.children ?? []).length.toLocaleString()}</Text>
        </HStack>
      </NavigationLink>
    );
  }
  const url = item.url;
  return (
    <ContextMenu modifiers={ROW_CHROME}>
      <ContextMenu.Trigger>
        <LibraryRow title={item.title} url={url} subtitle={historyHost(url)} />
      </ContextMenu.Trigger>
      <ContextMenu.Items>{shareable(url) ? <LinkMenuItems url={url} onCopy={() => copyLink(url)} /> : null}</ContextMenu.Items>
    </ContextMenu>
  );
}

function findFolder(items: readonly BookmarkItem[], key: string): BookmarkItem | null {
  for (const item of items) {
    if (item.key === key && !item.url) return item;
    const found = item.children ? findFolder(item.children, key) : null;
    if (found) return found;
  }
  return null;
}

function BookmarkFolderPage({ folderKey }: { folderKey: string }) {
  const bookmarks = useBookmarks();
  const folder = findFolder(bookmarks, folderKey);
  const page = modifierList(navigationTitle(folder?.title ?? ""), navigationBarTitleDisplayMode("inline"), settingsChrome(), bouncesWhenLong());
  const children = folder?.children ?? [];
  if (!children.length) return <ContentUnavailableView title="Empty Folder" systemImage="folder" modifiers={page} />;
  return (
    <List modifiers={listModifiers(page)}>
      <BookmarkGroup title={null} items={children} />
    </List>
  );
}

function DownloadsContent({ page }: { page: PageModifiers }) {
  const open = useLibrary((s) => s.open);
  const files = useLibrary((s) => s.files);
  const loaded = useLibrary((s) => s.filesLoaded);
  const running = useRunningDownloads((s) => s.running);
  const failed = useDownloadOutcomes((s) => s.failed);
  useEffect(() => {
    if (!open) return;
    void loadDownloads();
    void refreshRunningDownloads();
  }, [open]);
  if (!loaded && !running.length && !failed.length) return <ListLoading modifiers={page} />;
  if (!files.length && !running.length && !failed.length) return <ContentUnavailableView title="No Downloads" systemImage="arrow.down.circle" description="Files you download show up here." modifiers={page} />;
  const headers = downloadHeaders(running.length, failed.length, files.length);
  return (
    <List modifiers={listModifiers(page, [refreshable(async () => void (await Promise.all([loadDownloads(), refreshRunningDownloads()])))])}>
      {running.length ? (
        <LibraryCard title={headers.running ? DOWNLOADS_IN_PROGRESS : null}>
          {running.map((row) => (
            <RunningRow key={row.id} row={row} />
          ))}
        </LibraryCard>
      ) : null}
      {failed.length ? (
        <LibraryCard title={headers.failed ? FAILED_DOWNLOADS : null}>
          {failed.map((entry) => (
            <FailedRow key={entry.id} entry={entry} />
          ))}
        </LibraryCard>
      ) : null}
      {files.length ? (
        <LibraryCard title={headers.files ? DOWNLOADED_FILES : null}>
          {files.map((file) => (
            <DownloadRow key={file.uri} file={file} />
          ))}
        </LibraryCard>
      ) : null}
    </List>
  );
}

function FailedRow({ entry }: { entry: FailedDownload }) {
  const { dark } = useTheme();
  const { fontScale } = useWindowDimensions();
  const [titleWidth, setTitleWidth] = useState<number | null>(null);
  const canRetry = useFailedCanRetry(entry);
  const remove = () => removeFailedDownload(entry.id);
  const spoken = entry.reason ? `${downloadFailedTitle(entry.fileName)}, ${entry.reason}` : downloadFailedTitle(entry.fileName);
  const retryBelow = fontScale >= listRowLayout.largeTextScale;
  const retry = canRetry ? <Button label={actionWords.retry} onPress={() => retryDownload(entry.id)} modifiers={[buttonStyle("bordered"), controlSize("small"), accessibilityLabel(retryDownloadLabel(entry.fileName))]} /> : null;
  return (
    <SwipeActions modifiers={ROW_CHROME}>
      <ContextMenu>
        <ContextMenu.Trigger>
          <VStack alignment="leading" spacing={listRowLayout.lineGap} modifiers={[padding({ vertical: L.rowPadding })]}>
            <HStack alignment="center" spacing={listRowLayout.gap}>
              <RNHostView matchContents>
                <View accessibilityElementsHidden importantForAccessibility="no-hide-descendants">
                  <DownloadWarningGlyph size={listRowLayout.icon} shade={dark ? "dark" : "light"} />
                </View>
              </RNHostView>
              <VStack alignment="leading" spacing={listRowLayout.lineGap} modifiers={[frame({ maxWidth: FILL, alignment: "leading" }), accessibilityElement("combine"), accessibilityLabel(spoken)]}>
                <Text modifiers={[font({ textStyle: "body" }), lineLimit(listRowTitleLines({ fontScale, titleWidth })), frame({ maxWidth: FILL, alignment: "leading" }), ...settingsUI.modifierList(settingsUI.onWidthChange(setTitleWidth)), truncationMode("middle")]}>{entry.fileName || downloadFailedTitle("")}</Text>
                <Text modifiers={[font({ textStyle: "footnote" }), foregroundStyle(SECONDARY), lineLimit(listRowLayout.failedReasonLines)]}>{entry.reason ?? FAILED_DETAIL_FALLBACK}</Text>
              </VStack>
              {retryBelow ? null : retry}
            </HStack>
            {retryBelow ? retry : null}
          </VStack>
        </ContextMenu.Trigger>
        <ContextMenu.Items>
          <Button label={removeFailedLabel(entry.fileName)} systemImage="trash" role="destructive" onPress={remove} />
        </ContextMenu.Items>
      </ContextMenu>
      <SwipeActions.Actions edge="trailing">
        <Button label="Remove" role="destructive" onPress={remove} />
      </SwipeActions.Actions>
    </SwipeActions>
  );
}

function RunningRow({ row }: { row: RunningDownload }) {
  const detail = runningDetail(row);
  const fraction = rowFraction(row);
  return (
    <HStack alignment="center" spacing={listRowLayout.gap} modifiers={[...ROW_CHROME, padding({ vertical: L.rowPadding })]}>
      <VStack alignment="leading" spacing={listRowLayout.lineGap} modifiers={[frame({ maxWidth: FILL, alignment: "leading" }), accessibilityElement("combine"), accessibilityLabel(`${row.fileName}, ${detail}`)]}>
        <Text modifiers={[font({ textStyle: "body" }), lineLimit(1), truncationMode("middle")]}>{row.fileName}</Text>
        <ListRowSubtitle text={detail} />
        <ProgressView value={fraction} />
      </VStack>
      <Button label={cancelDownloadLabel(row.fileName)} systemImage="xmark.circle.fill" onPress={() => cancelDownload(row.id)} modifiers={[buttonStyle("plain"), labelStyle("iconOnly"), foregroundStyle(SECONDARY)]} />
    </HStack>
  );
}

function DownloadRow({ file }: { file: DownloadedFile }) {
  const share = () => shareDownload(file);
  const remove = () => deleteDownload(file);
  return (
    <SwipeActions modifiers={ROW_CHROME}>
      <ContextMenu>
        <ContextMenu.Trigger>
          <ListRow title={file.name} titleTruncation="middle" subtitle={downloadSubtitle(file.size, file.modified)} leading={{ symbol: FILE_SYMBOLS[file.kind] }} hint="Shows the file." rowModifiers={[padding({ vertical: L.rowPadding })]} onPress={() => previewDownload(file)} />
        </ContextMenu.Trigger>
        <ContextMenu.Items>
          <Button label={actionWords.share} systemImage={sfName(iconRoles.share)} onPress={share} />
          <Button label="Delete" systemImage="trash" role="destructive" onPress={remove} />
        </ContextMenu.Items>
      </ContextMenu>
      <SwipeActions.Actions edge="trailing">
        <Button label="Delete" role="destructive" onPress={remove} />
        <Button label={actionWords.share} onPress={share} modifiers={[tint(PlatformColor("systemBlue"))]} />
      </SwipeActions.Actions>
    </SwipeActions>
  );
}

const styles = StyleSheet.create({
  anchor: { position: "absolute", width: 0, height: 0 },
});
