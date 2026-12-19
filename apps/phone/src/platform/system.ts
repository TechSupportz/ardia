import type { CleanedTitle, CleanedUrl, LinkText } from "@ardia/core/src/cleanUrl.ts";
import { clipboard, pages, system as nativeSystem, type ClipboardOffer } from "@ardia/phone-native";
import { getStringAsync, hasStringAsync, setStringAsync } from "expo-clipboard";
import { requireOptionalNativeModule } from "expo-modules-core";
import { getLocales } from "expo-localization";
import { Image, Linking, Share } from "react-native";

export const copyText = (text: string) => setStringAsync(text);

export const copyLink = (url: CleanedUrl) => setStringAsync(url);

export const shareLink = (url: CleanedUrl, title: CleanedTitle) => Share.share({ message: url, url, title });

export const sharePageWithPrint = (pageId: string, url: CleanedUrl, title: CleanedTitle) => pages.sharePage(pageId, url, title);

export const openExternal = (url: string) => Linking.openURL(url);

export const preferredLanguage = () => getLocales()[0]?.languageCode ?? "en";

export const shareLinkList = (links: LinkText, title: string) => Share.share({ message: links, title });

export const pasteText = () => getStringAsync();

export const pasteForGo = async (): Promise<string> => (clipboard.readsOnTap() ? ((await clipboard.read()) ?? "") : getStringAsync());

const readsClipOffers = requireOptionalNativeModule("ArdiaPhoneClipboard") !== null;

export async function clipboardOffer(): Promise<ClipboardOffer | null> {
  if (readsClipOffers) return clipboard.offer();
  return (await hasStringAsync()) ? "text" : null;
}

export const prefetchImage = (uri: string): Promise<boolean> => Image.prefetch(uri);

export const displayCornerRadius = (): number | null => nativeSystem.displayCornerRadius();

let syncOffer: boolean | null = null;

export const syncOffered = (): boolean => (syncOffer ??= nativeSystem.syncOffered() !== false);

export const setWidgetColorChoice = (choice: string | null) => nativeSystem.setWidgetColorChoice(choice);
