import { HAPTICS_MODULE, nativeHaptics, type HapticVoice } from "@ardia/phone-native";
import { installOnUIRuntime } from "expo";
import { getUIRuntimeHolder, scheduleOnRN } from "react-native-worklets";
import { admitsHaptic, LEGACY_HAPTICS, type HapticClock, type HapticEvent, type LegacyHaptic } from "./hapticRules";

export type { HapticEvent } from "./hapticRules";

const REACT_NATIVE_RUNTIME = 1;

const SHARED_OBJECT_ID = "__expo_shared_object_id__";

type WorkletSharedObjects = { __resolveInWorklet?: (objectId: number) => HapticVoice | undefined };

type HapticGlobals = {
  __RUNTIME_KIND?: number;
  __ardiaHapticClock?: HapticClock;
  __ardiaHapticVoice?: HapticVoice;
  __ardiaHapticsBroken?: string;
  expo?: { SharedObject?: WorkletSharedObjects; modules?: Record<string, HapticVoice | undefined> };
};

function voiceOnReactNative(): { voice: HapticVoice | undefined; id: number } {
  try {
    const voice = nativeHaptics?.voice();
    const id = (voice as unknown as Record<string, unknown> | undefined)?.[SHARED_OBJECT_ID];
    return { voice, id: typeof id === "number" ? id : 0 };
  } catch {
    return { voice: undefined, id: 0 };
  }
}

const { voice: reactNativeVoice, id: VOICE_ID } = voiceOnReactNative();

try {
  if (VOICE_ID) installOnUIRuntime(getUIRuntimeHolder());
} catch {}

function fireOnReactNative(event: HapticEvent, sentAt: number, via: string) {
  reactNativeVoice?.fire(event, sentAt, via);
}

function voiceOnThisRuntime(scope: HapticGlobals): HapticVoice | null {
  "worklet";
  if (scope.__ardiaHapticVoice) return scope.__ardiaHapticVoice;
  try {
    const voice = VOICE_ID ? scope.expo?.SharedObject?.__resolveInWorklet?.(VOICE_ID) : undefined;
    if (voice) {
      scope.__ardiaHapticVoice = voice;
      scope.__ardiaHapticsBroken = undefined;
      return voice;
    }
  } catch (error) {
    scope.__ardiaHapticsBroken = String(error);
  }
  return null;
}

export function haptic(event: HapticEvent) {
  "worklet";
  const scope = globalThis as unknown as HapticGlobals;
  const clock = (scope.__ardiaHapticClock ??= {});
  const now = Date.now();
  if (!admitsHaptic(clock, event, now)) return;
  if (scope.__RUNTIME_KIND === REACT_NATIVE_RUNTIME) {
    scope.expo?.modules?.[HAPTICS_MODULE]?.fire(event, now, "rn");
    return;
  }
  const voice = voiceOnThisRuntime(scope);
  if (voice) {
    try {
      voice.fire(event, now, "ui");
      return;
    } catch (error) {
      scope.__ardiaHapticsBroken = String(error);
      scope.__ardiaHapticVoice = undefined;
    }
  }
  scheduleOnRN(fireOnReactNative, event, now, `hop ${scope.__ardiaHapticsBroken ?? "no voice"}`);
}

export function prepareHaptic(event: HapticEvent) {
  "worklet";
  const scope = globalThis as unknown as HapticGlobals;
  if (scope.__RUNTIME_KIND === REACT_NATIVE_RUNTIME) return;
  try {
    voiceOnThisRuntime(scope)?.prepare(event);
  } catch (error) {
    scope.__ardiaHapticsBroken = String(error);
    scope.__ardiaHapticVoice = undefined;
  }
}

const legacy = (name: LegacyHaptic) => () => {
  const event = LEGACY_HAPTICS[name];
  if (event) haptic(event);
};

export const haptics: Record<LegacyHaptic, () => void> = {
  tick: legacy("tick"),
  selection: legacy("selection"),
  tap: legacy("tap"),
  press: legacy("press"),
  success: legacy("success"),
  warning: legacy("warning"),
  error: legacy("error"),
  confirm: legacy("confirm"),
  barPress: legacy("barPress"),
  tabLanded: legacy("tabLanded"),
};
