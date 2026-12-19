import { Platform } from "react-native";
import { deckBarCenterFromBottom, FLOATING_BAR_PLACE, floatingBarCenter } from "../../lib/deckGeometry";
import type { Design } from "../../lib/design";
import { currentDesign } from "./design";
import { browseLayout } from "./tokens";
import { materialSize } from "./materialTokens";

const REDESIGNED_BAR_TOP_GAP = browseLayout.barHeight - FLOATING_BAR_PLACE.bottomGap - FLOATING_BAR_PLACE.control;

export const pageBarCenterFromBottom = (navigationInset: number, os: string) =>
  os === "android" ? Math.max(browseLayout.barCenterFromBottom, navigationInset + browseLayout.hitTarget / 2) : browseLayout.barCenterFromBottom;

export const floatingBarCenterFromBottom = (navigationInset = 0, os: string = Platform.OS) => floatingBarCenter(navigationInset, os);

export const barCenterFromBottom = (navigationInset: number, design: Design = currentDesign()) =>
  design === "material" ? navigationInset + materialSize.bottomBar / 2 : design === "redesigned" ? floatingBarCenterFromBottom(navigationInset) : pageBarCenterFromBottom(navigationInset, Platform.OS);

export const barHeight = (navigationInset: number, design: Design = currentDesign()) =>
  design === "material"
    ? navigationInset + materialSize.bottomBar
    : design === "redesigned"
      ? floatingBarCenterFromBottom(navigationInset) + FLOATING_BAR_PLACE.control / 2 + REDESIGNED_BAR_TOP_GAP
      : browseLayout.barHeight + (barCenterFromBottom(navigationInset, design) - browseLayout.barCenterFromBottom);

export const deckCenterFromBottom = (navigationInset: number) => deckBarCenterFromBottom(navigationInset, Platform.OS);
