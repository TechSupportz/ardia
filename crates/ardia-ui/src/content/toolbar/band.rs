use gpui::{Hsla, IntoElement, ParentElement, SharedString, Styled, div, prelude::*};

use crate::scale::px;
use crate::sidebar::motion_clock;
use crate::window::layout::{ChromeLayout, Rect};

pub const BAND_MOTION: std::time::Duration = crate::primitives::tokens::duration::BASE;

#[derive(Clone, Copy)]
struct Eased {
    from: Hsla,
    to: Hsla,
    start: Option<std::time::Instant>,
}

pub fn mix(from: Hsla, to: Hsla, t: f32) -> Hsla {
    let (a, b) = (from.to_rgb(), to.to_rgb());
    gpui::Rgba {
        r: a.r + (b.r - a.r) * t,
        g: a.g + (b.g - a.g) * t,
        b: a.b + (b.b - a.b) * t,
        a: a.a + (b.a - a.a) * t,
    }
    .into()
}

#[derive(IntoElement)]
pub(super) struct Band {
    pub(super) key: SharedString,
    pub(super) color: Option<Hsla>,
    pub(super) top_left: f32,
    pub(super) top_right: f32,
    pub(super) continuous: bool,
}

impl gpui::RenderOnce for Band {
    fn render(self, window: &mut gpui::Window, cx: &mut gpui::App) -> impl IntoElement {
        let now = motion_clock::now();
        let clear = Hsla::transparent_black();
        let target = self.color.unwrap_or(clear);
        let state = window.use_keyed_state(self.key, cx, |_, _| Eased {
            from: target,
            to: target,
            start: None,
        });
        let reduce = cx.reduce_motion();
        let shown = state.update(cx, |eased, _| {
            let want = match self.color {
                Some(color) => color,
                None => eased.to.opacity(0.0),
            };
            if want != eased.to {
                let t = eased.start.map_or(1.0, |start| {
                    crate::primitives::tokens::ease::out_cubic(
                        now.saturating_duration_since(start).as_secs_f32()
                            / BAND_MOTION.as_secs_f32(),
                    )
                });
                eased.from = mix(eased.from, eased.to, t);
                eased.to = want;
                eased.start = (!reduce).then_some(now);
            }
            match eased.start {
                Some(start) if now.saturating_duration_since(start) < BAND_MOTION => {
                    let t = now.saturating_duration_since(start).as_secs_f32()
                        / BAND_MOTION.as_secs_f32();
                    (
                        mix(
                            eased.from,
                            eased.to,
                            crate::primitives::tokens::ease::out_cubic(t),
                        ),
                        true,
                    )
                }
                _ => (eased.to, false),
            }
        });
        if shown.1 {
            window.request_animation_frame();
        }
        top_rounded_fill(self.top_left, self.top_right, self.continuous, shown.0)
    }
}

pub fn top_rounded_fill(
    top_left: f32,
    top_right: f32,
    continuous: bool,
    background: impl Into<gpui::Fill>,
) -> gpui::Div {
    let overhang = 2.0 * top_left.max(top_right) * gpui::BorderStyle::CONTINUOUS_EXTENT;
    div().absolute().inset_0().overflow_hidden().child(
        div()
            .absolute()
            .top_0()
            .left_0()
            .right_0()
            .bottom(px(-overhang))
            .rounded_tl(px(top_left))
            .rounded_tr(px(top_right))
            .when(continuous, |this| this.continuous_corners())
            .bg(background),
    )
}

pub fn card_top_fill(
    layout: &ChromeLayout,
    width: f32,
    height: f32,
    background: impl Into<gpui::Fill>,
) -> gpui::Div {
    let (top_left, top_right) = band_corners(layout, Rect::new(0.0, 0.0, width, height));
    top_rounded_fill(
        top_left,
        top_right,
        layout.frame.rounds_window_corner(),
        background,
    )
}

pub fn band_corners(layout: &ChromeLayout, bar: Rect) -> (f32, f32) {
    let corners = layout.pane_corners(bar, [layout.card.w, bar.bottom()]);
    (corners.top_left, corners.top_right)
}
