import { useContext, useEffect, useState } from "react";
import { Platform, StyleSheet, useWindowDimensions, View } from "react-native";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { refreshSettings } from "../../state/settings/actions";
import { useSettingsNav, type SettingsRoute } from "../../state/settings/hooks";
import { FilterListDetailPage, FilterListsPage, MyFiltersPage, TrustedSitesPage } from "./BlockingPages";
import { AboutPage, ClearDataPage, LicensesPage } from "./DataPages";
import { AppearancePage } from "./AppearancePage";
import { ThemePage } from "./ThemePage";
import { AppIconPage } from "./AppIconPage";
import { SettingsRoot } from "./SettingsRoot";
import { SearchEnginePage, SiteSettingsPage } from "./SitePages";
import { SyncConnect } from "../sync/SyncConnect";
import { SyncScan } from "../sync/SyncScan";
import { countUsage } from "../../state/telemetry/telemetry";
import { useTabs } from "../../state/tabs/store";
import { setConnectPhrase } from "../../state/sync/connectDraft";
import { SyncPage } from "../sync/SyncPage";
import { DefaultBrowserPage } from "./DefaultBrowserPage";
import { PasswordsPage } from "./PasswordsPage";
import { WhatsSentPage } from "./WhatsSentPage";
import { popSettings, popSettingsIf, pushSettings, settingsCategoryFor, settingsRouteKey, type SettingsCategory } from "../../state/settings/nav";
import { ExpoSettingsStack } from "./ExpoSettingsStack";
import { BrowseForMePage } from "./BrowseForMePage";
import { TalkToMeNoticesPage } from "./TalkToMeSettings";
import { PageSummaryPage } from "./PageSummaryPage";
import { ExperimentalPane, GeneralPane, PictureInPicturePane, SearchPane, TabsPane } from "./SettingsPanes";
import { DesignProvider, rolesFor, settingsBarInk, SheetHiddenContext, useDesign, useTheme } from "../ui";
import { useMaterialTheme } from "../ui/materialTheme";
import { SettingsColumnContext, SettingsFormColorsContext } from "./SettingsKit";
import { SettingsPageOpenedContext } from "./settingsOpened";
import { SETTINGS_DETAIL_MAX_WIDTH, SETTINGS_LIST_MAX_WIDTH, SETTINGS_SIDEBAR_WIDTH, settingsShowTwoPanes } from "./settingsPaneLayout";

export function SettingsPageFor({ route }: { route: SettingsRoute }) {
  switch (route.page) {
    case "root":
      return <SettingsRoot />;
    case "general":
    case "tabs":
    case "search":
    case "experimental":
      return <PaneFor page={route.page} />;
    case "appearance":
      return <AppearancePage />;
    case "theme":
      return <ThemePage />;
    case "appIcon":
      return <AppIconPage />;
    case "searchEngine":
      return <SearchEnginePage />;
    case "siteSettings":
      return <SiteSettingsPage />;
    case "filterLists":
      return <FilterListsPage />;
    case "filterList":
      return <FilterListDetailPage id={route.id} />;
    case "myFilters":
      return <MyFiltersPage />;
    case "trustedSites":
      return <TrustedSitesPage />;
    case "clearData":
      return <ClearDataPage />;
    case "sync":
      return <SyncPage />;
    case "defaultBrowser":
      return <DefaultBrowserPage />;
    case "passwords":
      return <PasswordsPage />;
    case "syncConnect":
      return <SyncConnect onClose={() => popSettingsIf("syncConnect")} onConnected={() => popSettingsIf("syncConnect")} />;
    case "syncWords":
      return <SyncConnect onClose={() => popSettingsIf("syncWords")} onConnected={() => popSettingsIf("syncWords")} />;
    case "syncScan":
      return (
        <SyncScan
          onScan={(text) => {
            setConnectPhrase(text);
            popSettings();
          }}
          onEnterWords={() => {
            popSettings();
            pushSettings({ page: "syncWords" });
          }}
          onCancel={popSettings}
        />
      );
    case "about":
      return <AboutPage />;
    case "licenses":
      return <LicensesPage />;
    case "talkToMeNotices":
      return <TalkToMeNoticesPage />;
    case "whatsSent":
      return <WhatsSentPage />;
    case "browseForMe":
      return <BrowseForMePage />;
    case "pageSummary":
      return <PageSummaryPage />;
    case "pictureInPicture":
      return <PictureInPicturePane />;
  }
}

function PaneFor({ page }: { page: "general" | "tabs" | "search" | "experimental" }) {
  if (page === "general") return <GeneralPane />;
  if (page === "tabs") return <TabsPane />;
  if (page === "search") return <SearchPane />;
  return <ExperimentalPane />;
}

export function SettingsView() {
  const material = useDesign() === "material";
  if (Platform.OS === "ios") return <ExpoSettingsStack />;
  return (
    <DesignProvider design={material ? "material" : "redesigned"}>
      <HandBuiltSettings material={material} />
    </DesignProvider>
  );
}

type ShownPage = { key: string; route: SettingsRoute; category: SettingsCategory | null };

const shownPageOf = (open: boolean, stack: readonly SettingsRoute[]): ShownPage | null => {
  const route = open ? stack[stack.length - 1] : undefined;
  return route ? { key: `${stack.length}:${settingsRouteKey(route)}`, route, category: settingsCategoryFor(stack) } : null;
};

const WARM_ROOT: ShownPage = shownPageOf(true, [{ page: "root" }])!;
const DEFAULT_DETAIL: ShownPage = shownPageOf(true, [{ page: "root" }, { page: "general" }])!;

function HandBuiltSettings({ material }: { material: boolean }) {
  const theme = useTheme();
  const { scheme } = useMaterialTheme();
  const form = material ? null : { ...rolesFor(theme.dark), formAccent: (theme.dark ? settingsBarInk.dark : settingsBarInk.light).tint };
  const { width } = useWindowDimensions();
  const insets = useSafeAreaInsets();
  const twoPanes = settingsShowTwoPanes(width - insets.left - insets.right);
  const open = useSettingsNav((s) => s.open);
  const stack = useSettingsNav((s) => s.stack);
  const [mountedOnOpen] = useState(() => !material && useSettingsNav.getState().open && !useTabs.getState().incognito);
  useEffect(() => {
    if (mountedOnOpen) countUsage("settings_opened_cold");
  }, [mountedOnOpen]);
  useEffect(() => {
    if (open) void refreshSettings();
  }, [open]);
  const latest = shownPageOf(open, stack);
  const [lastShown, setLastShown] = useState<ShownPage>(latest ?? WARM_ROOT);
  const sheetHidden = useContext(SheetHiddenContext);
  if (latest && (latest.key !== lastShown.key || latest.category !== lastShown.category)) setLastShown(latest);
  else if (!latest && sheetHidden && lastShown.key !== WARM_ROOT.key) setLastShown(WARM_ROOT);
  const shown = latest ?? (sheetHidden ? WARM_ROOT : lastShown);
  const detail = shown.route.page !== "root" ? shown : twoPanes ? DEFAULT_DETAIL : null;
  const selectedCategory = shown.category ?? (twoPanes ? DEFAULT_DETAIL.category : null);
  const pageFill = form?.groupedBackground ?? scheme.surfaceContainer;
  return (
    <View testID="settingsStack" style={[StyleSheet.absoluteFill, { backgroundColor: pageFill, paddingLeft: material ? insets.left : 0, paddingRight: material ? insets.right : 0 }]}>
      <View testID={twoPanes ? "settingsTwoPanes" : "settingsSinglePane"} style={[styles.columns, twoPanes ? null : styles.singlePane]}>
        <SettingsFormColorsContext.Provider value={form}>
          {twoPanes || !detail ? (
            <View key="categories" testID="settingsCategories" style={twoPanes ? [styles.sidebar, { borderEndColor: material ? scheme.outlineVariant : theme.separator }] : styles.column}>
              <SettingsColumnContext.Provider value={twoPanes ? "sidebar" : "single"}>
                <SettingsPageOpenedContext.Provider value={open}>
                  <SettingsRoot sidebar={twoPanes} selected={selectedCategory} />
                </SettingsPageOpenedContext.Provider>
              </SettingsColumnContext.Provider>
            </View>
          ) : null}
          {detail ? (
            <View key="detail" testID="settingsDetail" style={styles.column}>
              <View key={detail.key} testID="settingsPage" style={[styles.column, twoPanes ? styles.detailContent : null]}>
                <SettingsColumnContext.Provider value={twoPanes && detail.route.page === detail.category ? "category" : "single"}>
                  <SettingsPageOpenedContext.Provider value={latest !== null && (latest.key === detail.key || (latest.route.page === "root" && detail === DEFAULT_DETAIL))}>
                    <SettingsPageFor route={detail.route} />
                  </SettingsPageOpenedContext.Provider>
                </SettingsColumnContext.Provider>
              </View>
            </View>
          ) : null}
        </SettingsFormColorsContext.Provider>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  columns: { flex: 1, width: "100%", alignSelf: "center", flexDirection: "row" },
  singlePane: { maxWidth: SETTINGS_LIST_MAX_WIDTH },
  sidebar: { width: SETTINGS_SIDEBAR_WIDTH, borderEndWidth: StyleSheet.hairlineWidth },
  column: { flex: 1, minWidth: 0 },
  detailContent: { width: "100%", maxWidth: SETTINGS_DETAIL_MAX_WIDTH, alignSelf: "center" },
});
