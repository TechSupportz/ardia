import type { sync } from "../../platform/sync.ts";
import { dismissToast, showToast, useToastHost, useToasts } from "../toasts/store.ts";
import { couldNotSendToast, shareFailureDetail } from "./syncRules.ts";

type Notices = Pick<typeof sync, "nextShareFailure" | "acknowledgeShareFailure">;
type Notice = NonNullable<Awaited<ReturnType<Notices["nextShareFailure"]>>>;

export function watchShareFailures(notices: Notices, active: () => boolean) {
  let loading = false;
  let refreshPending = false;
  let stopped = false;
  let showing: { toastId: number; notice: Notice } | undefined;

  function canShow() {
    const { visible, settingsToken } = useToastHost.getState();
    return !stopped && visible && settingsToken === null && active();
  }

  function finishLoading() {
    loading = false;
    if (!refreshPending) return;
    refreshPending = false;
    void showNext();
  }

  async function showNext() {
    if (!canShow() || useToasts.getState().toast) return;
    if (loading) {
      refreshPending = true;
      return;
    }
    loading = true;
    try {
      const notice = await notices.nextShareFailure();
      if (!notice || !canShow() || useToasts.getState().toast) return;
      const toastId = showToast({
        key: `share-failure-${notice.id}-${notice.reason}`,
        title: couldNotSendToast(notice.device),
        detail: shareFailureDetail(notice.reason),
        icon: "warning",
      });
      showing = { toastId, notice };
    } catch {} finally {
      finishLoading();
    }
  }

  async function acknowledge(notice: Notice) {
    loading = true;
    try {
      await notices.acknowledgeShareFailure(notice);
      refreshPending = true;
    } catch {} finally {
      finishLoading();
    }
  }

  function refresh() {
    if (canShow()) {
      void showNext();
      return;
    }
    const previous = showing;
    showing = undefined;
    if (previous && useToasts.getState().toast?.id === previous.toastId) dismissToast();
  }

  const unsubscribeHost = useToastHost.subscribe(refresh);
  const unsubscribeToasts = useToasts.subscribe((state, before) => {
    if (state.toast?.id === before.toast?.id) return;
    const previous = showing;
    showing = undefined;
    if (state.toast || !canShow()) return;
    if (previous && previous.toastId === before.toast?.id) void acknowledge(previous.notice);
    else void showNext();
  });
  refresh();
  return {
    refresh,
    stop() {
      stopped = true;
      unsubscribeHost();
      unsubscribeToasts();
    },
  };
}
