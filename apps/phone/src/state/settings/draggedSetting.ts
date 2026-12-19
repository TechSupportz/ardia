export type DraggedSettingStore<T> = { read: () => T; show: (value: T) => void; save: (value: T) => void };

export type DraggedSetting<T> = { begin: () => void; change: (value: T, settled?: boolean) => void; settle: () => void };

export function draggedSetting<T>(store: DraggedSettingStore<T>, clamp: (value: T) => T): DraggedSetting<T> {
  let atStart: { value: T } | null = null;
  const begin = () => {
    atStart ??= { value: store.read() };
  };
  const change = (value: T, settled = atStart === null) => {
    const next = clamp(value);
    if (!settled) {
      begin();
      store.show(next);
      return;
    }
    const start = atStart ? atStart.value : store.read();
    atStart = null;
    if (Object.is(next, start)) store.show(next);
    else store.save(next);
  };
  const settle = () => {
    if (atStart !== null) change(store.read(), true);
  };
  return { begin, change, settle };
}
