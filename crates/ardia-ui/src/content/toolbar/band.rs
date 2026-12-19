use gpui::{Hsla, IntoElement, SharedString, div, prelude::*};

use super::ToolbarInk;
use crate::scale::px;
use crate::sidebar::motion_clock;

pub const BAND_MOTION: std::time::Duration = crate::primitives::tokens::duration::BASE;

fn blend_fill(from: Option<Hsla>, to: Option<Hsla>, t: f32) -> Option<Hsla> {
    match (from, to) {
        (Some(a), Some(b)) => Some(mix(a, b, t)),
        (None, Some(b)) => Some(b.opacity(t)),
        (Some(a), None) => Some(a.opacity(1.0 - t)),
        (None, None) => None,
    }
}

pub(super) fn blend_ink(from: ToolbarInk, to: ToolbarInk, t: f32) -> ToolbarInk {
    let t = t.clamp(0.0, 1.0);
    if t <= 0.0 {
        return from;
    }
    if t >= 1.0 {
        return to;
    }
    ToolbarInk {
        fill: blend_fill(from.fill, to.fill, t),
        text: mix(from.text, to.text, t),
        secondary: mix(from.secondary, to.secondary, t),
        icon: mix(from.icon, to.icon, t),
        icon_disabled: mix(from.icon_disabled, to.icon_disabled, t),
        hover: mix(from.hover, to.hover, t),
        pressed: mix(from.pressed, to.pressed, t),
        pill: mix(from.pill, to.pill, t),
        divider: mix(from.divider, to.divider, t),
        glass_fill: mix(from.glass_fill, to.glass_fill, t),
    }
}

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

fn eased_band_color(
    key: SharedString,
    color: Option<Hsla>,
    live: bool,
    window: &mut gpui::Window,
    cx: &mut gpui::App,
) -> Hsla {
    let now = motion_clock::now();
    let clear = Hsla::transparent_black();
    let target = color.unwrap_or(clear);
    let state = window.use_keyed_state(key, cx, |_, _| Eased {
        from: target,
        to: target,
        start: None,
    });
    let reduce = cx.reduce_motion();
    let shown = state.update(cx, |eased, _| {
        let want = match color {
            Some(color) => color,
            None => eased.to.opacity(0.0),
        };
        if live {
            eased.from = want;
            eased.to = want;
            eased.start = None;
            return (want, false);
        }
        if want != eased.to {
            let t = eased.start.map_or(1.0, |start| {
                crate::primitives::tokens::ease::out_cubic(
                    now.saturating_duration_since(start).as_secs_f32() / BAND_MOTION.as_secs_f32(),
                )
            });
            let current = mix(eased.from, eased.to, t);
            eased.from = if current.a <= 1e-4 {
                want.opacity(0.0)
            } else {
                current
            };
            eased.to = want;
            eased.start = (!reduce).then_some(now);
        }
        match eased.start {
            Some(start) if now.saturating_duration_since(start) < BAND_MOTION => {
                let t =
                    now.saturating_duration_since(start).as_secs_f32() / BAND_MOTION.as_secs_f32();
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
    if live {
        crate::window::panes::note_animating_pane();
    } else if shown.1 {
        crate::window::panes::note_animating_pane();
        window.request_animation_frame();
    }
    shown.0
}

#[derive(IntoElement)]
pub(super) struct Band {
    pub(super) key: SharedString,
    pub(super) color: Option<Hsla>,
    pub(super) live: bool,
    pub(super) top_left: f32,
    pub(super) top_right: f32,
}

impl gpui::RenderOnce for Band {
    fn render(self, window: &mut gpui::Window, cx: &mut gpui::App) -> impl IntoElement {
        let color = eased_band_color(self.key, self.color, self.live, window, cx);
        div()
            .absolute()
            .inset_0()
            .rounded_tl(px(self.top_left))
            .rounded_tr(px(self.top_right))
            .bg(color)
    }
}
