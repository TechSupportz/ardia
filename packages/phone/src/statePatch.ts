export type NativeStatePayload = Record<string, unknown>;

export function mergeNativeState(previous: NativeStatePayload | undefined, payload: NativeStatePayload): NativeStatePayload | null {
  const { patch, cleared, ...fields } = payload;
  if (patch !== true) return fields;
  if (!previous) return null;
  const merged = { ...previous, ...fields };
  if (Array.isArray(cleared)) for (const key of cleared) if (typeof key === "string") delete merged[key];
  return merged;
}
