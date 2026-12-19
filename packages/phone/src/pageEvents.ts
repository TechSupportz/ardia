import { normalizeState, type NativeState } from "./normalize.ts";
import type { PageEngineEvent, Subscription } from "./pageTypes.ts";
import { mergeNativeState, type NativeStatePayload } from "./statePatch.ts";

type StateEvent = Extract<PageEngineEvent, { name: "page.state" }>;

export type NativePageEvent = Exclude<PageEngineEvent, StateEvent> | (Omit<StateEvent, "state"> & { state: NativeStatePayload });

type Listener = (event: PageEngineEvent) => void;

type EventSource = {
  subscribe(listener: (event: NativePageEvent) => void): Subscription;
  read(pageId: string): Promise<NativeState | null>;
};

type Session = {
  listeners: Set<Listener>;
  baselines: Map<string, NativeStatePayload>;
  pending: Map<string, { refresh: boolean }>;
  subscription: Subscription | null;
};

export function createPageEvents(source: EventSource) {
  let active: Session | null = null;
  const closing = new Map<string, symbol>();

  const forget = (pageId: string) => {
    active?.baselines.delete(pageId);
    active?.pending.delete(pageId);
  };

  const send = (session: Session, event: PageEngineEvent) => {
    for (const listener of [...session.listeners]) {
      if (session.listeners.has(listener)) listener(event);
    }
  };

  const emit = (session: Session, pageId: string, state: NativeStatePayload) => {
    session.baselines.set(pageId, state);
    send(session, { name: "page.state", pageId, state: normalizeState(state as NativeState, false) });
  };

  const read = async (session: Session, pageId: string) => {
    const request = { refresh: false };
    session.pending.set(pageId, request);
    let full: NativeState | null = null;
    try {
      full = await source.read(pageId);
    } catch {}
    if (active !== session || session.pending.get(pageId) !== request) return;
    session.pending.delete(pageId);
    if (request.refresh) void read(session, pageId);
    else if (full) emit(session, pageId, full);
  };

  const receive = (session: Session, event: NativePageEvent) => {
    if (active !== session) return;
    if (event.name !== "page.state") return send(session, event);
    const { pageId, state } = event;
    if (closing.has(pageId)) return;
    const merged = mergeNativeState(session.baselines.get(pageId), state);
    if (merged) {
      session.pending.delete(pageId);
      emit(session, pageId, merged);
      return;
    }
    const request = session.pending.get(pageId);
    if (request) request.refresh = true;
    else void read(session, pageId);
  };

  return {
    addListener(listener: Listener): Subscription {
      const registration: Listener = (event) => listener(event);
      const session: Session = active ?? { listeners: new Set(), baselines: new Map(), pending: new Map(), subscription: null };
      session.listeners.add(registration);
      if (!active) {
        active = session;
        try {
          session.subscription = source.subscribe((event) => receive(session, event));
        } catch (error) {
          active = null;
          throw error;
        }
      }
      return {
        remove() {
          if (!session.listeners.delete(registration) || session.listeners.size) return;
          active = null;
          session.baselines.clear();
          session.pending.clear();
          session.subscription?.remove();
        },
      };
    },
    forget,
    async close(pageId: string, closeNative: () => Promise<void>) {
      const request = Symbol();
      closing.set(pageId, request);
      forget(pageId);
      try {
        await closeNative();
      } finally {
        if (closing.get(pageId) === request) closing.delete(pageId);
      }
    },
  };
}
