use std::rc::Rc;

use ardia_state::{Action, TabId, Topics};
use gpui::{App, Context, PinchEvent, Window};

use crate::content::peek_motion::{DriveInput, PeekOutcome, PeekPhase, stage_input};
use crate::content::peek_overlay::{PeekShown, peek_click_point};
use crate::sidebar::motion_clock;
use crate::window::browser_window::BrowserWindowView;
use crate::window::layout::{ChromeLayout, Rect};

pub(crate) fn genie_switched_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        std::env::var("ARDIA_SWITCHES")
            .ok()
            .is_none_or(|text| genie_allowed_by(&text))
    })
}

pub(crate) fn genie_allowed_by(switches: &str) -> bool {
    !switches.split(',').any(|piece| {
        piece.split_once('=').is_some_and(|(name, value)| {
            name.trim() == "peekGenie" && matches!(value.trim(), "off" | "0" | "false")
        })
    })
}

const EMPTY_PAGE_FRAME_MARK: u64 = 1_469_598_103_934_665_603;

#[cfg(target_os = "macos")]
pub(crate) fn back_peek_page(
    view: &gpui::NativeView,
    peek: bool,
    look: &crate::look::Look,
    window: &Window,
) {
    let color = crate::primitives::theme_bridge::rgba(look.treatment.page_background()).into();
    view.set_scales_by_layer(peek);
    window.set_native_view_backing(view, peek.then_some(color));
}

#[cfg(not(target_os = "macos"))]
pub(crate) fn back_peek_page(
    view: &gpui::NativeView,
    peek: bool,
    _: &crate::look::Look,
    _: &Window,
) {
    view.set_scales_by_layer(peek);
}

impl BrowserWindowView {
    pub(crate) fn peek_toolbar_preview(&self, page_full: bool) -> Option<(TabId, f32)> {
        let peek = self
            .state
            .shown_peek(self.window_id.as_str())
            .filter(|_| !page_full)?;
        let blend = self.peek_motion.toolbar_blend();
        (blend > 0.0).then(|| (peek.tab_id.clone(), blend))
    }

    pub(crate) fn peek_moves_into(&self, shown: &[TabId]) -> bool {
        self.state.shown_peek(self.window_id.as_str()).is_some()
            || self
                .peek_motion
                .tab()
                .is_some_and(|tab| shown.contains(tab))
    }

    pub(crate) fn drive_peek(
        &mut self,
        layout: &ChromeLayout,
        page: Rect,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let state = std::sync::Arc::clone(&self.state);
        let shown = state.shown_peek(self.window_id.as_str());
        let hidden = state
            .window(self.window_id.as_str())
            .and_then(|w| w.chrome.peek.as_ref())
            .filter(|_| shown.is_none())
            .map(|peek| &peek.tab_id);
        let ready = shown
            .and_then(|peek| state.tab(peek.tab_id.as_str()))
            .is_some_and(|tab| {
                let attached = self
                    .host
                    .tab_native_views(tab.id.clone())
                    .and_then(|views| views.page_view)
                    .is_some();
                if !attached {
                    return false;
                }
                let navigated = (!tab.title.is_empty() && tab.title != tab.url)
                    || (tab.live.progress > 0.0 && !tab.live.loading);
                let frame_ready = match self.host.page_frame(&tab.id) {
                    Some(frame) => {
                        !frame.widget_hidden
                            && frame.mark != 0
                            && frame.mark != EMPTY_PAGE_FRAME_MARK
                    }
                    None => true,
                };
                navigated && frame_ready
            });
        let stage = shown.map(|peek| {
            stage_input(
                layout.card,
                page,
                layout.frame.inset,
                layout.frame.radius,
                state.settings.peek_buttons,
                peek_click_point(peek, page, window.scale_factor()),
            )
        });
        let outcome = self.peek_motion.drive(
            DriveInput {
                peek: shown.map(|peek| &peek.tab_id),
                hidden_peek: hidden,
                ready,
                reduce: cx.reduce_motion(),
                warp: genie_switched_on() && window.layer_mesh_available(),
                stage,
            },
            motion_clock::now(),
        );
        if let Some(outcome) = outcome {
            cx.defer_in(window, move |view, window, cx| {
                view.finish_peek(outcome, window, cx)
            });
        }
        if shown.is_some() && self.peek_motion.motion().animating() {
            window.request_animation_frame();
        }
    }

    pub(crate) fn peek_shown(&self, cx: &mut Context<Self>) -> Option<PeekShown> {
        let geometry = *self.peek_motion.motion().geometry()?;
        let frame = self.peek_motion.frame()?;
        let listener = cx.listener(Self::on_peek_pinch);
        let on_settle = (self.peek_motion.motion().phase() == PeekPhase::Entering).then(|| {
            let entity = cx.entity().downgrade();
            Rc::new(move |window: &mut Window, cx: &mut App| {
                let _ = entity.update(cx, |view, cx| {
                    if view.peek_motion.settle_entrance(motion_clock::now()) {
                        cx.notify();
                        window.refresh();
                    }
                });
            }) as crate::content::peek_overlay::PeekSettle
        });
        Some(PeekShown {
            geometry,
            frame,
            warp: self.peek_motion.card_warp().cloned(),
            on_pinch: Some(Rc::new(listener)),
            on_settle,
        })
    }

    fn on_peek_pinch(&mut self, event: &PinchEvent, _: &mut Window, cx: &mut Context<Self>) {
        let Some(area) = self.layout.map(|layout| layout.card) else {
            return;
        };
        let at = [
            crate::scale::points(event.position.x) - area.x,
            crate::scale::points(event.position.y) - area.y,
        ];
        let claimed = self.peek_motion.claims_pinch();
        self.peek_motion
            .pinch(event.phase, event.delta, at, motion_clock::now());
        if claimed || self.peek_motion.claims_pinch() {
            cx.stop_propagation();
        }
        cx.notify();
    }

    pub(crate) fn peek_motion_takes(&mut self, action: &Action, cx: &mut Context<Self>) -> bool {
        let (closing, target) = match action {
            Action::ClosePeek { window } => (true, window),
            Action::PromotePeek { window } => (false, window),
            _ => return false,
        };
        if *target != self.window_id {
            return false;
        }
        let Some(peek) = self.state.shown_peek(self.window_id.as_str()) else {
            return false;
        };
        if !self.peek_motion.owns(&peek.tab_id) {
            return false;
        }
        let now = motion_clock::now();
        let started = if closing {
            self.peek_motion.close(now)
        } else {
            self.peek_motion.promote(now)
        };
        let busy = matches!(
            self.peek_motion.motion().phase(),
            PeekPhase::Closing | PeekPhase::Promoting | PeekPhase::Finished
        );
        if started && self.peek_motion.take_outcome().is_some() {
            return false;
        }
        if started || busy {
            cx.notify();
            return true;
        }
        false
    }

    fn finish_peek(&mut self, outcome: PeekOutcome, window: &mut Window, cx: &mut Context<Self>) {
        let still_shown = self
            .state
            .shown_peek(self.window_id.as_str())
            .is_some_and(|peek| self.peek_motion.tab() == Some(&peek.tab_id));
        if !still_shown {
            return;
        }
        let action = match outcome {
            PeekOutcome::Closed => Action::ClosePeek {
                window: self.window_id.clone(),
            },
            PeekOutcome::Promoted => Action::PromotePeek {
                window: self.window_id.clone(),
            },
        };
        self.host.dispatch(action);
        self.on_store(Topics::ALL, window, cx);
    }
}
