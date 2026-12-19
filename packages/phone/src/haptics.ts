import { requireOptionalNativeModule } from "expo-modules-core";

export const HAPTICS_MODULE = "ArdiaPhoneHaptics";

export type HapticVoice = { fire(event: string, sentAt?: number, via?: string): void; prepare(event: string): void };

export type HapticsNative = HapticVoice & { voice(): HapticVoice };

export const nativeHaptics = requireOptionalNativeModule<HapticsNative>(HAPTICS_MODULE);
