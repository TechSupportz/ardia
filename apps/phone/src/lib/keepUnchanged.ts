const isPlainObject = (value: unknown): value is Record<string, unknown> => {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const prototype = Object.getPrototypeOf(value);
  return prototype === Object.prototype || prototype === null;
};

export function keepUnchanged<T>(before: T, after: T): T {
  if (Object.is(before, after)) return before;
  if (Array.isArray(before) && Array.isArray(after)) {
    let same = before.length === after.length;
    const kept = after.map((item, index) => {
      const next = index < before.length ? keepUnchanged(before[index], item) : item;
      if (next !== before[index]) same = false;
      return next;
    });
    return (same ? before : kept) as T;
  }
  if (isPlainObject(before) && isPlainObject(after)) {
    const beforeKeys = Object.keys(before);
    const afterKeys = Object.keys(after);
    let same = beforeKeys.length === afterKeys.length;
    const kept: Record<string, unknown> = {};
    for (const key of afterKeys) {
      const next = key in before ? keepUnchanged(before[key], after[key]) : after[key];
      if (!(key in before) || next !== before[key]) same = false;
      kept[key] = next;
    }
    return (same ? before : kept) as T;
  }
  return after;
}
