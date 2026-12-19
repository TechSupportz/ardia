import { system, type SystemLink } from "@ardia/phone-native";

export type { SystemLink };

export const acknowledgeOpen = system.acknowledgeOpen;

export const acknowledgeShareAdd = system.acknowledgeShareAdd;

export const initialLink = () => system.initialLink();

export const setHidesFromRecents = (hidden: boolean) => system.setHidesFromRecents(hidden);

export const addLinkListener = (listener: (link: SystemLink) => void) => system.addLinkListener(listener);
