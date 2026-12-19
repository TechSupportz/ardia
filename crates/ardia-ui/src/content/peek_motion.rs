use crate::window::layout::Rect;

mod driver;
mod genie;
mod geometry;

pub use driver::{DriveInput, PeekDriver};
pub use genie::{CardWarp, genie_grid, neck, rest_grid, row_aways, row_response, smooth, stagger};
use genie::{genie_grid_to, genie_settled, mean, mesh_card};
pub use geometry::{
    Affine, StageGeometry, StageInput, concentric_with_card, stage_geometry, stage_input,
};
use geometry::{centre, lerp_rect};

pub const OPEN_AT: f64 = 0.3;
pub const CLOSE_AT: f64 = -0.25;
pub const SPREAD_TO_TAB: f64 = 0.4;
pub const FULL_AT: f64 = 1.2;
pub const PROMOTED: f64 = SPREAD_TO_TAB * FULL_AT;
pub const READY_TIMEOUT: f64 = 0.15;
pub const FADE_SECONDS: f64 = 0.15;
pub const SCRIM_RESPONSE: f64 = 0.26;
pub const CLOSE_RESPONSE: f64 = 0.2;
pub const PROMOTE_RESPONSE: f64 = 0.22;
pub const SETTLE_RESPONSE: f64 = 0.2;
pub const START_SCALE: f64 = 0.12;
pub const SMALLEST_SCALE: f64 = 0.5;
pub const ROWS: usize = 36;
pub const COLUMNS: usize = 4;
pub const GRID_POINTS: usize = (ROWS + 1) * (COLUMNS + 1);
pub const WARP_RESPONSE: f64 = 0.22;
pub const REST_WITHIN: f64 = 0.2;
pub const NECK_WIDTH: f32 = 0.12;
pub const SHADOW_LANDS_FROM: f64 = 0.90;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PeekSpring {
    pub value: f64,
    pub velocity: f64,
    pub target: f64,
    pub response: f64,
}

impl PeekSpring {
    pub const fn new(value: f64, response: f64) -> Self {
        PeekSpring {
            value,
            velocity: 0.0,
            target: value,
            response,
        }
    }

    pub fn aim(&mut self, target: f64, response: Option<f64>) {
        self.target = target;
        if let Some(response) = response {
            self.response = response;
        }
    }

    pub fn jump(&mut self, value: f64) {
        self.value = value;
        self.target = value;
        self.velocity = 0.0;
    }

    pub fn step(&mut self, dt: f64) {
        if dt <= 0.0 || self.response <= 0.0 {
            return;
        }
        let w = 2.0 * std::f64::consts::PI / ardia_theme::plugin_style::response(self.response);
        let d0 = self.value - self.target;
        let v0 = self.velocity;
        let decay = (-w * dt).exp();
        let d = (d0 + (v0 + w * d0) * dt) * decay;
        self.velocity = (v0 - w * (v0 + w * d0) * dt) * decay;
        self.value = self.target + d;
    }

    pub fn settled(&self, tolerance: f64) -> bool {
        (self.value - self.target).abs() <= tolerance && self.velocity.abs() <= tolerance * 20.0
    }

    pub fn remaining(t: f64, response: f64) -> f64 {
        if t <= 0.0 || response <= 0.0 {
            return 1.0;
        }
        let w = 2.0 * std::f64::consts::PI / response;
        (1.0 + w * t) * (-w * t).exp()
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PeekFrame {
    pub card: Affine,
    pub page: Affine,
    pub card_alpha: f32,
    pub chrome_alpha: f32,
    pub shadow_alpha: f32,
    pub scrim_alpha: f32,
    pub top_radius: f32,
    pub bottom_radius: f32,
    pub shown_page: Rect,
}

impl Default for PeekFrame {
    fn default() -> Self {
        PeekFrame {
            card: Affine::IDENTITY,
            page: Affine::IDENTITY,
            card_alpha: 0.0,
            chrome_alpha: 1.0,
            shadow_alpha: 1.0,
            scrim_alpha: 0.0,
            top_radius: 0.0,
            bottom_radius: 0.0,
            shown_page: Rect::default(),
        }
    }
}

impl PeekFrame {
    pub fn at_rest(g: &StageGeometry) -> PeekFrame {
        let page = Affine::mapping(g.page, g.rest);
        PeekFrame {
            card: Affine::IDENTITY,
            page,
            card_alpha: 1.0,
            chrome_alpha: 1.0,
            shadow_alpha: 1.0,
            scrim_alpha: 1.0,
            top_radius: g.rest_radius,
            bottom_radius: g.rest_bottom_radius,
            shown_page: g.rest,
        }
    }

    pub fn shown_card(&self, g: &StageGeometry) -> Rect {
        self.card.apply(g.card)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PeekPhase {
    Idle,
    Waiting,
    Entering,
    Open,
    Gesture,
    Settling,
    Closing,
    Promoting,
    Finished,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PeekEntrance {
    Genie,
    Affine,
    Fade,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PeekOutcome {
    Closed,
    Promoted,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PinchResult {
    Open,
    Close,
    Stay,
}

#[derive(Clone, Copy, Debug)]
struct Fade {
    from: f64,
    to: f64,
    start: f64,
}

#[derive(Clone, Debug, Default)]
struct GenieClose {
    start: f64,
    card: Affine,
    from: Vec<[f32; 2]>,
    offsets: Vec<[f32; 2]>,
    alpha: f64,
    scrim: f64,
    chrome: f64,
    shadow: f64,
    radii: [f32; 2],
}

#[derive(Clone, Debug)]
pub struct PeekMotion {
    phase: PeekPhase,
    entrance: PeekEntrance,
    pub reduce: bool,
    pub can_warp: bool,
    animated_entrance: bool,
    genie_start: f64,
    genie_close: Option<GenieClose>,
    warp: PeekSpring,
    residual: Vec<[f32; 2]>,
    scrim_residual: f64,
    shadow_residual: f64,
    committed: Option<(PeekFrame, Vec<[f32; 2]>, f64)>,
    committed_blend: f32,
    geometry: Option<StageGeometry>,
    m: PeekSpring,
    presence: PeekSpring,
    fade: Fade,
    clock: f64,
    waiting_since: f64,
    gesture_base: f64,
    gesture_sample: (f64, f64),
    outcome: Option<PeekOutcome>,
    unreported: Option<PeekOutcome>,
    closing_blend: (f64, f64),
}

impl Default for PeekMotion {
    fn default() -> Self {
        PeekMotion {
            phase: PeekPhase::Idle,
            entrance: PeekEntrance::Affine,
            reduce: false,
            can_warp: false,
            animated_entrance: true,
            genie_start: 0.0,
            genie_close: None,
            warp: PeekSpring::new(0.0, WARP_RESPONSE),
            residual: Vec::new(),
            scrim_residual: 0.0,
            shadow_residual: 0.0,
            committed: None,
            committed_blend: 0.0,
            geometry: None,
            m: PeekSpring::new(0.0, SETTLE_RESPONSE),
            presence: PeekSpring::new(1.0, SCRIM_RESPONSE),
            fade: Fade {
                from: 1.0,
                to: 1.0,
                start: 0.0,
            },
            clock: 0.0,
            waiting_since: 0.0,
            gesture_base: 0.0,
            gesture_sample: (0.0, 0.0),
            outcome: None,
            unreported: None,
            closing_blend: (0.0, 0.0),
        }
    }
}

fn unit(v: f64) -> f64 {
    if v.is_nan() { 0.0 } else { v.clamp(0.0, 1.0) }
}

fn lerp(a: f64, b: f64, t: f64) -> f64 {
    a + (b - a) * t
}

pub fn rubber(e: f64) -> f64 {
    let knee = 2.0 - FULL_AT;
    if e <= knee {
        return e;
    }
    let u = unit((e - knee) / (2.0 * (FULL_AT - 1.0)));
    knee + (1.0 - knee) * (2.0 * u - u * u)
}

impl PeekMotion {
    pub fn phase(&self) -> PeekPhase {
        self.phase
    }

    pub fn entrance(&self) -> PeekEntrance {
        self.entrance
    }

    pub fn geometry(&self) -> Option<&StageGeometry> {
        self.geometry.as_ref()
    }

    pub fn animating(&self) -> bool {
        match self.phase {
            PeekPhase::Waiting
            | PeekPhase::Entering
            | PeekPhase::Settling
            | PeekPhase::Closing
            | PeekPhase::Promoting => true,
            PeekPhase::Gesture => !self.residual_settled() || !self.presence.settled(1e-3),
            PeekPhase::Idle | PeekPhase::Open | PeekPhase::Finished => false,
        }
    }

    pub fn mid_gesture(&self) -> bool {
        matches!(self.phase, PeekPhase::Gesture | PeekPhase::Settling)
    }

    pub fn terminal(&self) -> bool {
        matches!(
            self.phase,
            PeekPhase::Idle | PeekPhase::Closing | PeekPhase::Promoting | PeekPhase::Finished
        )
    }

    pub fn warping(&self) -> bool {
        (self.phase == PeekPhase::Entering && self.entrance == PeekEntrance::Genie)
            || (self.phase == PeekPhase::Closing && self.genie_close.is_some())
            || (self.warp.value > 1e-4 && self.residual.len() == GRID_POINTS)
    }

    pub fn toolbar_blend(&self) -> f32 {
        match self.phase {
            PeekPhase::Gesture | PeekPhase::Settling | PeekPhase::Promoting => {
                if self.reduce && self.phase == PeekPhase::Promoting {
                    1.0
                } else if self.m.value > 0.0 {
                    unit(rubber(self.m.value / SPREAD_TO_TAB)) as f32
                } else {
                    0.0
                }
            }
            PeekPhase::Closing => {
                let (from, start) = self.closing_blend;
                (from * PeekSpring::remaining(self.clock - start, CLOSE_RESPONSE)) as f32
            }
            PeekPhase::Finished if self.outcome == Some(PeekOutcome::Promoted) => 1.0,
            _ => 0.0,
        }
    }

    pub fn commit(&mut self, frame: PeekFrame, warp: Option<&CardWarp>, now: f64) {
        let to = warp.map(|w| w.to.clone()).unwrap_or_default();
        self.committed = Some((frame, to, now));
        self.committed_blend = self.toolbar_blend();
    }

    pub fn fall_back(&mut self, now: f64) {
        self.can_warp = false;
        if self.phase == PeekPhase::Entering && self.entrance == PeekEntrance::Genie {
            ardia_telemetry::counts::count("peek_genie_fallbacks");
            self.entrance = PeekEntrance::Affine;
            self.presence.jump(0.0);
            self.presence.aim(1.0, Some(SCRIM_RESPONSE));
            self.genie_start = now;
        }
        if self.genie_close.take().is_some() {
            ardia_telemetry::counts::count("peek_genie_fallbacks");
            self.presence.aim(0.0, Some(CLOSE_RESPONSE));
            self.m.aim(self.m.value.min(0.0), Some(CLOSE_RESPONSE));
        }
        self.warp.jump(0.0);
        self.clear_residual();
    }

    pub fn begin(&mut self, now: f64, animated: bool) {
        let reduce = self.reduce;
        let can_warp = self.can_warp;
        *self = PeekMotion {
            reduce,
            can_warp,
            ..PeekMotion::default()
        };
        self.animated_entrance = animated;
        self.phase = PeekPhase::Waiting;
        self.entrance = if reduce {
            PeekEntrance::Fade
        } else {
            PeekEntrance::Affine
        };
        self.fade = Fade {
            from: 1.0,
            to: 1.0,
            start: now,
        };
        self.waiting_since = now;
        self.clock = now;
    }

    pub fn set_geometry(&mut self, next: StageGeometry, now: f64) {
        if !next.valid() || self.geometry == Some(next) {
            return;
        }
        let previous = self.geometry.replace(next);
        let Some(previous) = previous else {
            return;
        };
        if next.same_placement(&previous) {
            return;
        }
        if self.phase == PeekPhase::Entering {
            ardia_telemetry::counts::count("peek_entrance_interrupts");
        }
        match self.phase {
            PeekPhase::Entering | PeekPhase::Gesture | PeekPhase::Settling => self.snap_open(now),
            PeekPhase::Closing => self.finish(PeekOutcome::Closed),
            PeekPhase::Promoting => self.finish(PeekOutcome::Promoted),
            _ => {}
        }
    }

    pub fn mark_ready(&mut self, now: f64) {
        if self.phase == PeekPhase::Waiting && self.geometry.is_some() {
            self.start_entrance(now);
        }
    }

    pub fn settle_entrance(&mut self, now: f64) -> bool {
        if !matches!(self.phase, PeekPhase::Waiting | PeekPhase::Entering)
            || self.geometry.is_none()
        {
            return false;
        }
        self.clock = now;
        ardia_telemetry::counts::count("peek_entrance_interrupts");
        self.snap_open(now);
        true
    }

    pub fn take_outcome(&mut self) -> Option<PeekOutcome> {
        let outcome = self.unreported.take()?;
        ardia_telemetry::counts::count(match outcome {
            PeekOutcome::Closed => "peek_closes",
            PeekOutcome::Promoted => "peek_promotes",
        });
        Some(outcome)
    }

    pub fn close(&mut self, now: f64) -> bool {
        if self.terminal() {
            return false;
        }
        self.clock = now;
        if self.phase == PeekPhase::Waiting {
            self.finish(PeekOutcome::Closed);
            return true;
        }
        let shown = self
            .committed
            .clone()
            .filter(|_| self.can_warp && !self.reduce);
        let blend = if shown.is_some() {
            self.committed_blend
        } else {
            self.toolbar_blend()
        };
        self.closing_blend = (f64::from(blend), now);
        self.freeze(now);
        self.phase = PeekPhase::Closing;
        if self.reduce {
            self.fade = Fade {
                from: self.fade_value(now),
                to: 0.0,
                start: now,
            };
        } else if let Some((frame, to, _)) = shown {
            self.start_genie_close(frame, &to, now);
        } else {
            self.presence.aim(0.0, Some(CLOSE_RESPONSE));
            self.m.aim(self.m.value.min(0.0), Some(CLOSE_RESPONSE));
        }
        true
    }

    pub fn promote(&mut self, now: f64) -> bool {
        if self.terminal() {
            return false;
        }
        self.clock = now;
        if self.phase == PeekPhase::Waiting {
            self.entrance = PeekEntrance::Affine;
            self.presence.jump(if self.reduce { 1.0 } else { 0.0 });
        }
        self.freeze(now);
        self.phase = PeekPhase::Promoting;
        if self.reduce {
            self.m.jump(PROMOTED);
            self.presence.jump(1.0);
            self.warp.jump(0.0);
            self.clear_residual();
            self.fade = Fade {
                from: 1.0,
                to: 1.0,
                start: now,
            };
        } else {
            self.m.aim(PROMOTED, Some(PROMOTE_RESPONSE));
            self.presence.aim(1.0, Some(PROMOTE_RESPONSE));
        }
        true
    }

    pub fn gesture_began(&mut self, now: f64) -> bool {
        match self.phase {
            PeekPhase::Entering => {
                self.clock = now;
                self.freeze(now);
            }
            PeekPhase::Open | PeekPhase::Settling => self.clock = now,
            PeekPhase::Gesture => {}
            _ => return false,
        }
        self.phase = PeekPhase::Gesture;
        self.gesture_base = self.m.value;
        self.m.aim(self.m.value, None);
        self.m.velocity = 0.0;
        self.gesture_sample = (now, self.m.value);
        true
    }

    pub fn gesture_changed(&mut self, total: f64, now: f64) {
        if self.phase != PeekPhase::Gesture || self.reduce {
            return;
        }
        let value = (self.gesture_base + total).clamp(-1.0, 1.2);
        let dt = now - self.gesture_sample.0;
        if dt > 0.001 {
            self.m.velocity = 0.6 * self.m.velocity + 0.4 * (value - self.gesture_sample.1) / dt;
        }
        self.m.value = value;
        self.m.target = value;
        self.gesture_sample = (now, value);
    }

    pub fn gesture_ended(&mut self, total: f64, cancelled: bool, now: f64) -> PinchResult {
        if self.phase != PeekPhase::Gesture {
            return PinchResult::Stay;
        }
        let value = self.gesture_base + total;
        let result = if cancelled {
            PinchResult::Stay
        } else if value >= OPEN_AT {
            PinchResult::Open
        } else if value <= CLOSE_AT {
            PinchResult::Close
        } else {
            PinchResult::Stay
        };
        match result {
            PinchResult::Open => {
                self.promote(now);
            }
            PinchResult::Close => {
                self.close(now);
            }
            PinchResult::Stay => {
                self.phase = PeekPhase::Settling;
                self.m.aim(0.0, Some(SETTLE_RESPONSE));
            }
        }
        result
    }

    fn advance_to_input(&mut self, now: f64) {
        let shows_genie = self.phase == PeekPhase::Entering
            && self.entrance == PeekEntrance::Genie
            && self
                .committed
                .as_ref()
                .is_some_and(|(_, to, _)| to.len() == GRID_POINTS);
        if shows_genie {
            self.clock = now;
        } else {
            self.advance(now);
        }
    }

    pub fn advance(&mut self, now: f64) {
        let dt = (now - self.clock).max(0.0);
        self.clock = now;
        match self.phase {
            PeekPhase::Waiting => {
                if self.geometry.is_some() && now - self.waiting_since >= READY_TIMEOUT {
                    ardia_telemetry::counts::count("peek_ready_timeouts");
                    self.start_entrance(now);
                }
            }
            PeekPhase::Entering => match self.entrance {
                PeekEntrance::Genie => {
                    if let Some(g) = self.geometry
                        && genie_settled(
                            g.card,
                            mesh_card(&g),
                            g.source,
                            now - self.genie_start,
                            true,
                        )
                    {
                        self.snap_open(now);
                    }
                }
                PeekEntrance::Affine => {
                    self.presence.step(dt);
                    if self.presence.settled(1e-3) {
                        self.snap_open(now);
                    }
                }
                PeekEntrance::Fade => {
                    if self.fade_value(now) >= 1.0 {
                        self.snap_open(now);
                    }
                }
            },
            PeekPhase::Gesture => {
                self.warp.step(dt);
                self.presence.step(dt);
            }
            PeekPhase::Settling => {
                self.warp.step(dt);
                self.presence.step(dt);
                self.m.step(dt);
                if self.m.settled(5e-4) && self.presence.settled(1e-3) && self.residual_settled() {
                    self.snap_open(now);
                }
            }
            PeekPhase::Closing if self.genie_close.is_some() => {
                let closing = self.genie_close.as_ref().map_or(0.0, |c| c.start);
                if let Some(g) = self.geometry
                    && let Some(close) = &self.genie_close
                    && genie_settled(
                        close.card.apply(g.card),
                        close.card.apply(mesh_card(&g)),
                        g.source,
                        now - closing,
                        false,
                    )
                {
                    self.finish(PeekOutcome::Closed);
                }
            }
            PeekPhase::Closing => {
                let done = if self.fade.to <= 0.0 {
                    self.fade_value(now) <= 0.0
                } else {
                    self.warp.step(dt);
                    self.m.step(dt);
                    self.presence.step(dt);
                    self.presence.value <= 0.02
                };
                if done {
                    self.finish(PeekOutcome::Closed);
                }
            }
            PeekPhase::Promoting => {
                if self.reduce {
                    if now - self.fade.start >= FADE_SECONDS {
                        self.finish(PeekOutcome::Promoted);
                    }
                } else {
                    self.warp.step(dt);
                    self.m.step(dt);
                    self.presence.step(dt);
                    if self.m.settled(4e-4)
                        && self.presence.settled(1e-3)
                        && self.residual_settled()
                    {
                        self.m.jump(PROMOTED);
                        self.presence.jump(1.0);
                        self.warp.jump(0.0);
                        self.clear_residual();
                        self.finish(PeekOutcome::Promoted);
                    }
                }
            }
            _ => {}
        }
        if self.warp.target == 0.0 && self.residual_settled() && !self.residual.is_empty() {
            self.warp.jump(0.0);
            self.clear_residual();
        }
    }

    pub fn frame(&self, now: f64) -> PeekFrame {
        self.shown(now).0
    }

    pub fn shown(&self, now: f64) -> (PeekFrame, Option<CardWarp>) {
        let Some(g) = self.geometry else {
            return (PeekFrame::default(), None);
        };
        if self.phase == PeekPhase::Closing
            && let Some(close) = &self.genie_close
        {
            return self.closing_genie(&g, close, now);
        }
        if self.phase == PeekPhase::Entering && self.entrance == PeekEntrance::Genie {
            return self.entering_genie(&g, now);
        }
        let mut f = self.affine_frame(&g, now);
        if self.warp.value <= 1e-4 || self.residual.len() != GRID_POINTS {
            return (f, None);
        }
        let w = self.warp.value as f32;
        let rest = rest_grid(mesh_card(&g));
        let to = rest
            .iter()
            .zip(&self.residual)
            .map(|(p, o)| f.card.apply_point([p[0] + o[0] * w, p[1] + o[1] * w]))
            .collect();
        let from = rest.iter().map(|p| f.card.apply_point(*p)).collect();
        f.shadow_alpha =
            unit(f64::from(f.shadow_alpha) + self.shadow_residual * self.warp.value) as f32;
        f.scrim_alpha =
            unit(f64::from(f.scrim_alpha) + self.scrim_residual * self.warp.value) as f32;
        let card = f.card.apply(g.card);
        (f, Some(CardWarp { card, from, to }))
    }

    fn affine_frame(&self, g: &StageGeometry, now: f64) -> PeekFrame {
        let g = *g;
        let base = Affine::mapping(g.page, g.rest);
        let mut f = PeekFrame {
            top_radius: g.rest_radius,
            bottom_radius: g.rest_bottom_radius,
            ..PeekFrame::default()
        };
        if self.phase == PeekPhase::Finished && self.outcome == Some(PeekOutcome::Promoted) {
            f.card_alpha = 1.0;
            f.chrome_alpha = 0.0;
            f.top_radius = g.tab_top_radius;
            f.bottom_radius = g.tab_bottom_radius;
            f.page = Affine::mapping(g.page, g.tab);
            f.shown_page = g.tab;
            return f;
        }
        if matches!(self.phase, PeekPhase::Waiting | PeekPhase::Idle)
            || self.phase == PeekPhase::Finished
        {
            f.page = base;
            f.shown_page = g.rest;
            return f;
        }
        let mv = self.m.value;
        let e = if mv >= 0.0 {
            rubber(mv / SPREAD_TO_TAB)
        } else {
            0.0
        };
        let expand = if mv >= 0.0 {
            Affine::mapping(g.rest, lerp_rect(g.rest, g.tab, e as f32))
        } else {
            Affine::scale_about(SMALLEST_SCALE.max(1.0 + mv) as f32, centre(g.card))
        };
        let a = self.presence.value;
        let cs = centre(g.card);
        let ss = centre(g.source);
        let gs = lerp(START_SCALE, 1.0, a) as f32;
        let a32 = a as f32;
        let to = [ss[0] + (cs[0] - ss[0]) * a32, ss[1] + (cs[1] - ss[1]) * a32];
        let card = expand.then(Affine {
            s: gs,
            tx: to[0] - gs * cs[0],
            ty: to[1] - gs * cs[1],
        });
        f.card = card;
        f.page = base.then(card);
        f.shown_page = f.page.apply(g.page);
        let ec = unit(e);
        let presence_alpha = if a < 0.35 { a.max(0.0) / 0.35 } else { 1.0 };
        let pinch_alpha = if mv < 0.0 { unit(1.0 + 1.6 * mv) } else { 1.0 };
        let fv = self.fade_value(now);
        f.card_alpha = unit(presence_alpha * pinch_alpha * fv) as f32;
        f.chrome_alpha = unit(1.0 - 1.6 * ec) as f32;
        let scrim_pinch = if mv >= 0.0 {
            1.0 - ec
        } else {
            unit(1.0 + 2.0 * mv)
        };
        f.scrim_alpha = unit(unit(a) * scrim_pinch * fv) as f32;
        if self.reduce && self.phase == PeekPhase::Promoting {
            let p = unit((now - self.fade.start) / FADE_SECONDS);
            f.card_alpha = 1.0;
            f.chrome_alpha = 0.0;
            f.scrim_alpha = (1.0 - p) as f32;
        }
        f.top_radius = lerp(f64::from(g.rest_radius), f64::from(g.tab_top_radius), ec) as f32;
        f.bottom_radius = lerp(
            f64::from(g.rest_bottom_radius),
            f64::from(g.tab_bottom_radius),
            ec,
        ) as f32;
        f
    }

    fn start_entrance(&mut self, now: f64) {
        if !self.animated_entrance {
            self.snap_open(now);
            return;
        }
        self.phase = PeekPhase::Entering;
        ardia_telemetry::counts::count(if self.reduce {
            "peek_entrances_fade"
        } else if self.can_warp {
            "peek_entrances_genie"
        } else {
            "peek_entrances_affine"
        });
        if self.reduce {
            self.entrance = PeekEntrance::Fade;
            self.fade = Fade {
                from: 0.0,
                to: 1.0,
                start: now,
            };
        } else if self.can_warp {
            self.entrance = PeekEntrance::Genie;
            self.genie_start = now;
            self.presence.jump(1.0);
        } else {
            self.entrance = PeekEntrance::Affine;
            self.presence.jump(0.0);
            self.presence.aim(1.0, Some(SCRIM_RESPONSE));
        }
    }

    fn freeze(&mut self, now: f64) {
        if self.phase != PeekPhase::Entering || self.entrance != PeekEntrance::Genie {
            return;
        }
        ardia_telemetry::counts::count("peek_entrance_interrupts");
        let Some(g) = self.geometry else {
            return;
        };
        let at = self.committed.as_ref().map_or(now, |(_, _, at)| *at);
        let t = (at - self.genie_start).max(0.0);
        let mesh = mesh_card(&g);
        let rest = rest_grid(mesh);
        let aways = row_aways(g.card, g.source, t, true);
        let shown = self
            .committed
            .as_ref()
            .filter(|(_, to, _)| to.len() == GRID_POINTS)
            .map_or_else(
                || genie_grid_to(mesh, neck(g.card, g.source), &aways),
                |(_, to, _)| to.clone(),
            );
        self.residual = shown
            .iter()
            .zip(&rest)
            .map(|(s, r)| [s[0] - r[0], s[1] - r[1]])
            .collect();
        let scrim = self.committed.as_ref().map_or_else(
            || 1.0 - PeekSpring::remaining(t, SCRIM_RESPONSE),
            |(f, _, _)| f64::from(f.scrim_alpha),
        );
        self.scrim_residual = scrim - 1.0;
        let shadow = self.committed.as_ref().map_or_else(
            || {
                let landed = 1.0 - mean(&aways);
                smooth((landed - SHADOW_LANDS_FROM) / (1.0 - SHADOW_LANDS_FROM))
            },
            |(f, _, _)| f64::from(f.shadow_alpha),
        );
        self.shadow_residual = shadow - 1.0;
        let step = 1.0 / 240.0;
        let earlier = row_aways(g.card, g.source, (t - step).max(0.0), true);
        let total: f64 = aways.iter().sum();
        let rate = if total > 1e-6 {
            (total - earlier.iter().sum::<f64>()) / step / total
        } else {
            0.0
        };
        self.warp.jump(1.0);
        self.warp.velocity = rate;
        self.warp.aim(0.0, Some(WARP_RESPONSE));
        self.entrance = PeekEntrance::Affine;
        self.presence.jump(1.0);
    }

    fn clear_residual(&mut self) {
        self.residual.clear();
        self.scrim_residual = 0.0;
        self.shadow_residual = 0.0;
    }

    fn snap_open(&mut self, now: f64) {
        self.phase = PeekPhase::Open;
        self.m.jump(0.0);
        self.presence.jump(1.0);
        self.warp.jump(0.0);
        self.clear_residual();
        self.fade = Fade {
            from: 1.0,
            to: 1.0,
            start: now,
        };
    }

    fn max_residual(&self) -> f64 {
        self.residual
            .iter()
            .map(|o| f64::from(o[0].abs().max(o[1].abs())))
            .fold(0.0, f64::max)
    }

    fn residual_settled(&self) -> bool {
        if self.residual.is_empty() {
            return self.warp.settled(1e-3);
        }
        let max_offset = self.max_residual().max(1.0);
        let tol = (REST_WITHIN / max_offset).min(1e-3);
        self.warp.settled(tol)
    }

    fn finish(&mut self, outcome: PeekOutcome) {
        self.phase = PeekPhase::Finished;
        self.outcome = Some(outcome);
        self.unreported = Some(outcome);
        self.warp.jump(0.0);
        self.clear_residual();
        self.genie_close = None;
    }

    fn fade_value(&self, now: f64) -> f64 {
        let p = unit((now - self.fade.start) / FADE_SECONDS);
        lerp(self.fade.from, self.fade.to, p)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ardia_state::TabId;
    use ardia_state::settings::PeekButtons;

    fn stage() -> StageGeometry {
        stage_geometry(StageInput {
            width: 1200.0,
            height: 800.0,
            page_top: 40.0,
            inset: 9.0,
            radius: 10.0,
            buttons: PeekButtons::Top,
            from: Some([200.0, 150.0]),
            at_tab_size: false,
        })
    }

    fn run_until(m: &mut PeekMotion, from: f64, to: f64) -> f64 {
        let mut t = from;
        while t < to {
            t += 1.0 / 120.0;
            m.advance(t);
        }
        t
    }

    fn genie() -> PeekMotion {
        let mut m = PeekMotion {
            can_warp: true,
            ..PeekMotion::default()
        };
        m.begin(0.0, true);
        m.set_geometry(stage(), 0.0);
        m.mark_ready(0.0);
        m
    }

    fn drive(m: &mut PeekMotion, from: f64, to: f64) -> f64 {
        let mut t = from;
        while t < to {
            t += 1.0 / 120.0;
            m.advance(t);
            let (f, w) = m.shown(t);
            m.commit(f, w.as_ref(), t);
        }
        t
    }

    fn shape(w: &CardWarp) -> Rect {
        let (first, last) = (w.to[0], w.to[GRID_POINTS - 1]);
        let left = w.to.iter().map(|p| p[0]).fold(f32::MAX, f32::min);
        let right = w.to.iter().map(|p| p[0]).fold(f32::MIN, f32::max);
        Rect::new(left, first[1], right - left, last[1] - first[1])
    }

    fn row_ys(w: &CardWarp) -> Vec<f32> {
        (0..=ROWS).map(|r| w.to[r * (COLUMNS + 1)][1]).collect()
    }

    #[test]
    fn a_genie_pours_the_card_out_of_the_link_and_lands_on_it() {
        let mut m = genie();
        assert_eq!(m.entrance(), PeekEntrance::Genie);
        let (f, w) = m.shown(0.0);
        let w = w.expect("the entrance warps");
        let g = stage();
        let b = shape(&w);
        assert!((b.w - neck(g.card, g.source).w).abs() < 0.5);
        assert!((b.y - g.source.y).abs() < 0.5);
        assert_eq!(f.card_alpha, 1.0);
        assert_eq!(f.chrome_alpha, 1.0);
        assert!(f.shadow_alpha < LEAST_SHOWN);
        let t = drive(&mut m, 0.0, 0.08);
        let (mid, w) = m.shown(t);
        let b = shape(&w.unwrap());
        assert!(b.w > neck(g.card, g.source).w && b.w < g.card.w);
        assert!(mid.scrim_alpha > 0.0 && mid.scrim_alpha < 1.0);
        assert_eq!(mid.chrome_alpha, 1.0);
        let t = drive(&mut m, t, 0.5);
        assert_eq!(m.phase(), PeekPhase::Open, "settles within 500 ms");
        let (open, w) = m.shown(t);
        assert!(w.is_none());
        assert_eq!(open.chrome_alpha, 1.0);
        assert_eq!(open.shadow_alpha, 1.0);
        assert!(open.card.is_identity());
    }

    const LEAST_SHOWN: f32 = 0.01;

    #[test]
    fn no_row_of_the_genie_passes_another_and_the_neck_stays_wide() {
        for from in [
            [200.0, 150.0],
            [600.0, 400.0],
            [1000.0, 760.0],
            [40.0, 20.0],
        ] {
            let g = stage_geometry(StageInput {
                from: Some(from),
                ..stage_input_of_default()
            });
            for opening in [true, false] {
                for step in 0..60 {
                    let t = step as f64 / 120.0;
                    let aways = row_aways(g.card, g.source, t, opening);
                    let w = CardWarp {
                        card: g.card,
                        from: rest_grid(g.card),
                        to: genie_grid(g.card, g.source, &aways),
                    };
                    let ys = row_ys(&w);
                    assert!(ys.windows(2).all(|p| p[1] >= p[0]), "{from:?} {t}");
                    let narrowest = (0..=ROWS)
                        .map(|r| {
                            let row = &w.to[r * (COLUMNS + 1)..(r + 1) * (COLUMNS + 1)];
                            row[COLUMNS][0] - row[0][0]
                        })
                        .fold(f32::MAX, f32::min);
                    assert!(narrowest >= g.card.w * NECK_WIDTH - 0.5);
                }
            }
        }
    }

    fn stage_input_of_default() -> StageInput {
        StageInput {
            width: 1200.0,
            height: 800.0,
            page_top: 40.0,
            inset: 9.0,
            radius: 10.0,
            buttons: PeekButtons::Top,
            from: None,
            at_tab_size: false,
        }
    }

    #[test]
    fn closing_retraces_the_genie_back_into_the_link() {
        let mut m = genie();
        let t = drive(&mut m, 0.0, 0.6);
        assert_eq!(m.phase(), PeekPhase::Open);
        assert!(m.close(t));
        let (f, w) = m.shown(t);
        let w = w.expect("closing warps");
        assert_eq!(w.from, w.to, "starts from what is on screen");
        assert_eq!(f.chrome_alpha, 1.0);
        let t2 = drive(&mut m, t, t + 0.05);
        assert_eq!(m.shown(t2).0.chrome_alpha, 1.0);
        assert!(m.shown(t2).0.shadow_alpha < 1.0);
        let mut outcome = None;
        let mut now = t2;
        while now < t + 1.0 && outcome.is_none() {
            now = drive(&mut m, now, now + 1.0 / 120.0);
            outcome = m.take_outcome();
        }
        assert_eq!(outcome, Some(PeekOutcome::Closed));
        assert!(now - t < 0.6);
    }

    #[test]
    fn a_pinch_during_the_genie_starts_from_the_last_drawn_frame() {
        let mut m = genie();
        let t = drive(&mut m, 0.0, 0.05);
        let (_, before) = m.shown(t);
        let before = before.unwrap();
        assert!(m.gesture_began(t));
        m.gesture_changed(0.0, t);
        let (_, after) = m.shown(t);
        let after = after.expect("the warp springs away");
        for (a, b) in before.to.iter().zip(&after.to) {
            assert!((a[0] - b[0]).abs() < 1e-3 && (a[1] - b[1]).abs() < 1e-3);
        }
        let mut now = t;
        while now < t + 0.4 && m.shown(now).1.is_some() {
            now += 1.0 / 120.0;
            m.advance(now);
        }
        assert!(m.shown(now).1.is_none(), "the residual settles");
    }

    #[test]
    fn closing_mid_genie_continues_from_the_shown_funnel() {
        let mut m = genie();
        let t = drive(&mut m, 0.0, 0.04);
        let (_, before) = m.shown(t);
        assert!(m.close(t));
        let (_, after) = m.shown(t);
        for (a, b) in before.unwrap().to.iter().zip(&after.unwrap().to) {
            assert!((a[0] - b[0]).abs() < 1e-3 && (a[1] - b[1]).abs() < 1e-3);
        }
    }

    #[test]
    fn without_the_mesh_the_peek_zooms_as_before() {
        let mut m = PeekMotion::default();
        m.begin(0.0, true);
        m.set_geometry(stage(), 0.0);
        m.mark_ready(0.0);
        assert_eq!(m.entrance(), PeekEntrance::Affine);
        assert!(m.shown(0.01).1.is_none());
        let mut g = genie();
        drive(&mut g, 0.0, 0.03);
        g.fall_back(0.03);
        assert_eq!(g.entrance(), PeekEntrance::Affine);
        assert!(g.shown(0.03).1.is_none());
        assert!(!g.can_warp);
    }

    #[test]
    fn the_stage_mesh_maps_the_card_into_the_funnel_in_stage_units() {
        let g = stage();
        let still = CardWarp {
            card: g.card,
            from: rest_grid(g.card),
            to: rest_grid(g.card),
        };
        let mesh = still.stage_mesh(g.width, g.height).unwrap();
        assert_eq!(mesh.from.len(), GRID_POINTS);
        assert_eq!(mesh.from, mesh.to);
        let aways = row_aways(g.card, g.source, 0.0, true);
        let funnel = CardWarp {
            card: g.card,
            from: rest_grid(g.card),
            to: genie_grid(g.card, g.source, &aways),
        };
        let mesh = funnel.stage_mesh(g.width, g.height).unwrap();
        let n = neck(g.card, g.source);
        for p in mesh.to.iter() {
            let x = p.x * g.width;
            let y = p.y * g.height;
            assert!(x >= n.x - 0.5 && x <= n.right() + 0.5);
            assert!(y >= n.y - 0.5 && y <= n.bottom() + 0.5);
        }
    }

    #[test]
    fn the_switch_turns_the_genie_off_by_name_only() {
        use crate::window::peek_stage::genie_allowed_by;
        assert!(genie_allowed_by(""));
        assert!(genie_allowed_by("newTabPrewarm=off"));
        assert!(genie_allowed_by("peekGenie=on"));
        assert!(!genie_allowed_by("peekGenie=off"));
        assert!(!genie_allowed_by("a=1, peekGenie = 0"));
    }

    #[test]
    fn the_spring_matches_the_old_critically_damped_step() {
        let mut s = PeekSpring::new(0.0, 0.26);
        s.aim(1.0, None);
        s.step(0.26);
        let w = 2.0 * std::f64::consts::PI / 0.26;
        let expected = 1.0 - (1.0 + w * 0.26) * (-w * 0.26_f64).exp();
        assert!((s.value - expected).abs() < 1e-9);
    }

    #[test]
    fn a_peek_waits_then_zooms_from_the_link_and_settles_open() {
        let mut m = PeekMotion::default();
        m.begin(0.0, true);
        m.set_geometry(stage(), 0.0);
        assert_eq!(m.frame(0.0).card_alpha, 0.0);
        m.advance(0.1);
        assert_eq!(m.phase(), PeekPhase::Waiting);
        m.advance(0.15);
        assert_eq!(m.phase(), PeekPhase::Entering);
        let start = m.frame(0.15);
        assert!((start.card.s - START_SCALE as f32).abs() < 1e-3);
        let shown = start.shown_card(&stage());
        let source = stage().source;
        assert!((shown.x + shown.w / 2.0 - (source.x + source.w / 2.0)).abs() < 0.5);
        let t = run_until(&mut m, 0.15, 0.4);
        let mid = m.frame(t);
        assert!(mid.card.s > 0.9 && mid.card.s < 1.0);
        run_until(&mut m, t, 1.5);
        assert_eq!(m.phase(), PeekPhase::Open);
        let open = m.frame(1.5);
        assert!(open.card.is_identity());
        assert_eq!(open.scrim_alpha, 1.0);
    }

    #[test]
    fn closing_shrinks_back_to_the_link_and_reports_closed_once() {
        let mut m = PeekMotion::default();
        m.begin(0.0, false);
        m.set_geometry(stage(), 0.0);
        m.mark_ready(0.0);
        assert_eq!(m.phase(), PeekPhase::Open);
        assert!(m.close(1.0));
        assert!(!m.close(1.01));
        let t = run_until(&mut m, 1.0, 1.1);
        let f = m.frame(t);
        assert!(f.card.s < 1.0 && f.scrim_alpha < 1.0);
        run_until(&mut m, t, 2.0);
        assert_eq!(m.take_outcome(), Some(PeekOutcome::Closed));
        assert_eq!(m.take_outcome(), None);
    }

    #[test]
    fn promoting_grows_the_card_onto_the_tab() {
        let g = stage();
        let mut m = PeekMotion::default();
        m.begin(0.0, false);
        m.set_geometry(g, 0.0);
        m.mark_ready(0.0);
        assert!(m.promote(1.0));
        run_until(&mut m, 1.0, 3.0);
        assert_eq!(m.take_outcome(), Some(PeekOutcome::Promoted));
        let f = m.frame(3.0);
        let page = f.page.apply(g.page);
        assert!((page.w - g.tab.w).abs() < 0.5 && (page.y - g.tab.y).abs() < 0.5);
    }

    #[test]
    fn a_pinch_follows_and_commits_past_the_old_thresholds() {
        let g = stage();
        let mut m = PeekMotion::default();
        m.begin(0.0, false);
        m.set_geometry(g, 0.0);
        m.mark_ready(0.0);
        assert!(m.gesture_began(1.0));
        m.gesture_changed(-0.2, 1.05);
        let f = m.frame(1.05);
        assert!((f.card.s - 0.8).abs() < 1e-3);
        assert!(f.card_alpha < 1.0);
        assert_eq!(m.gesture_ended(-0.1, false, 1.1), PinchResult::Stay);
        assert_eq!(m.phase(), PeekPhase::Settling);
        run_until(&mut m, 1.1, 2.0);
        assert_eq!(m.phase(), PeekPhase::Open);
        assert!(m.gesture_began(2.0));
        assert_eq!(m.gesture_ended(0.35, false, 2.1), PinchResult::Open);
        assert_eq!(m.phase(), PeekPhase::Promoting);
    }

    #[test]
    fn reduced_motion_fades_instead_of_zooming() {
        let mut m = PeekMotion {
            reduce: true,
            ..PeekMotion::default()
        };
        m.begin(0.0, true);
        m.set_geometry(stage(), 0.0);
        m.mark_ready(0.0);
        assert_eq!(m.entrance(), PeekEntrance::Fade);
        let half = m.frame(0.075);
        assert!(half.card.is_identity());
        assert!((half.card_alpha - 0.5).abs() < 0.01);
        m.advance(0.2);
        assert_eq!(m.phase(), PeekPhase::Open);
        assert!(m.close(1.0));
        m.advance(1.2);
        assert_eq!(m.take_outcome(), Some(PeekOutcome::Closed));
    }

    #[test]
    fn closing_while_waiting_finishes_at_once() {
        let mut m = PeekMotion::default();
        m.begin(0.0, true);
        m.set_geometry(stage(), 0.0);
        assert!(m.close(0.05));
        assert_eq!(m.take_outcome(), Some(PeekOutcome::Closed));
    }

    #[test]
    fn the_rubber_band_reaches_the_tab_at_full_spread() {
        assert_eq!(rubber(0.5), 0.5);
        assert!((rubber(PROMOTED / SPREAD_TO_TAB) - 1.0).abs() < 1e-9);
    }

    #[test]
    fn the_driver_skips_the_entrance_for_a_peek_opened_out_of_sight() {
        let mut d = PeekDriver::default();
        let now = d.epoch;
        let peek = TabId::new("p");
        fn input<'a>(peek: Option<&'a TabId>, hidden: Option<&'a TabId>) -> DriveInput<'a> {
            DriveInput {
                peek,
                hidden_peek: hidden,
                ready: false,
                reduce: false,
                warp: false,
                stage: Some(StageInput {
                    width: 1200.0,
                    height: 800.0,
                    page_top: 0.0,
                    inset: 9.0,
                    radius: 10.0,
                    buttons: PeekButtons::Top,
                    from: None,
                    at_tab_size: false,
                }),
            }
        }
        d.drive(input(None, Some(&peek)), now);
        d.drive(input(Some(&peek), None), now);
        d.drive(
            input(Some(&peek), None),
            now + std::time::Duration::from_millis(200),
        );
        assert_eq!(d.motion().phase(), PeekPhase::Open);
    }

    #[test]
    fn a_peek_taken_away_while_it_waits_stops_animating() {
        let mut d = PeekDriver::default();
        let now = d.epoch;
        let peek = TabId::new("p");
        fn input(peek: Option<&TabId>) -> DriveInput<'_> {
            DriveInput {
                peek,
                hidden_peek: None,
                ready: false,
                reduce: false,
                warp: false,
                stage: None,
            }
        }
        d.drive(input(Some(&peek)), now);
        assert_eq!(d.motion().phase(), PeekPhase::Waiting);
        d.drive(input(None), now);
        assert!(!d.motion().animating());
    }

    #[test]
    fn toolbar_blend_follows_pinch_spread_reverses_on_settle_and_lands_on_promote() {
        let g = stage();
        let mut m = PeekMotion::default();
        m.begin(0.0, false);
        m.set_geometry(g, 0.0);
        m.mark_ready(0.0);
        assert_eq!(m.toolbar_blend(), 0.0);
        assert!(m.gesture_began(1.0));
        m.gesture_changed(-0.15, 1.02);
        assert_eq!(m.toolbar_blend(), 0.0);
        m.gesture_changed(0.2, 1.05);
        let mid = m.toolbar_blend();
        assert!(mid > 0.4 && mid < 0.6, "mid={mid}");
        assert_eq!(m.gesture_ended(0.2, false, 1.1), PinchResult::Stay);
        let settled_t = run_until(&mut m, 1.1, 2.0);
        assert_eq!(m.phase(), PeekPhase::Open);
        assert_eq!(m.toolbar_blend(), 0.0);
        assert!(m.gesture_began(settled_t));
        m.gesture_changed(0.32, settled_t + 0.05);
        assert!(m.toolbar_blend() > 0.75);
        assert_eq!(
            m.gesture_ended(0.32, false, settled_t + 0.1),
            PinchResult::Open
        );
        run_until(&mut m, settled_t + 0.1, settled_t + 2.0);
        assert_eq!(m.phase(), PeekPhase::Finished);
        assert_eq!(m.toolbar_blend(), 1.0);
    }

    #[test]
    fn tab_sized_stage_keeps_page_size_constant_through_promote() {
        let g = stage_geometry(StageInput {
            at_tab_size: true,
            ..stage_input_of_default()
        });
        assert_eq!(g.page, g.tab);
        let rest = PeekFrame::at_rest(&g);
        assert!(rest.page.s < 1.0 && rest.page.s > 0.5);
        assert!((rest.shown_page.w - g.rest.w).abs() < 1e-3);
        let mut m = PeekMotion::default();
        m.begin(0.0, false);
        m.set_geometry(g, 0.0);
        m.mark_ready(0.0);
        assert!(m.promote(1.0));
        run_until(&mut m, 1.0, 3.0);
        let end = m.frame(3.0);
        assert!(end.page.is_identity());
        assert_eq!(end.shown_page, g.tab);
    }

    #[test]
    fn closing_mid_genie_preserves_zero_shadow_without_flashing_full_shadow() {
        let mut m = genie();
        let t = drive(&mut m, 0.0, 0.04);
        let (before, _) = m.shown(t);
        assert!(before.shadow_alpha < LEAST_SHOWN);
        assert!(m.close(t));
        let (after, _) = m.shown(t);
        assert!(after.shadow_alpha < LEAST_SHOWN);
    }

    #[test]
    fn stationary_pinch_gesture_does_not_keep_requesting_frames() {
        let mut m = PeekMotion::default();
        m.begin(0.0, false);
        m.set_geometry(stage(), 0.0);
        m.mark_ready(0.0);
        assert!(m.gesture_began(1.0));
        m.gesture_changed(0.1, 1.02);
        assert!(!m.animating());
    }

    #[test]
    fn the_genie_mesh_covers_the_outer_rim_around_the_card() {
        let mut m = genie();
        let g = stage();
        let (_, w) = m.shown(0.0);
        let w = w.expect("entering warps");
        let first = w.from[0];
        let last = w.from[GRID_POINTS - 1];
        assert!(first[0] <= g.card.x - 0.5);
        assert!(first[1] <= g.card.y - 0.5);
        assert!(last[0] >= g.card.right() + 0.5);
        assert!(last[1] >= g.card.bottom() + 0.5);
        assert!(first[0] >= 0.0 && first[1] >= 0.0);
        assert!(last[0] <= g.width && last[1] <= g.height);
        let t = drive(&mut m, 0.0, 0.6);
        assert!(m.close(t));
        let (_, close_w) = m.shown(t);
        let close_w = close_w.expect("closing warps");
        assert!(close_w.from[0][0] <= g.card.x - 0.5);
        assert!(close_w.from[GRID_POINTS - 1][0] >= g.card.right() + 0.5);
    }

    #[test]
    fn a_geometry_change_during_interrupted_promotion_leaves_no_stale_warp() {
        let mut m = genie();
        let t = drive(&mut m, 0.0, 0.04);
        assert!(m.promote(t));
        assert!(m.shown(t).1.is_some());
        let resized = stage_geometry(StageInput {
            width: 1400.0,
            height: 900.0,
            ..stage_input_of_default()
        });
        m.set_geometry(resized, t + 0.01);
        assert_eq!(m.phase(), PeekPhase::Finished);
        assert!(m.shown(t + 0.01).1.is_none());
    }

    fn genie_driver() -> (PeekDriver, TabId) {
        let mut d = PeekDriver::default();
        let peek = TabId::new("p");
        let now = d.epoch;
        drive_genie(&mut d, &peek, now, true);
        assert_eq!(d.motion().entrance(), PeekEntrance::Genie);
        (d, peek)
    }

    fn drive_genie(d: &mut PeekDriver, peek: &TabId, now: std::time::Instant, warp: bool) {
        d.drive(
            DriveInput {
                peek: Some(peek),
                hidden_peek: None,
                ready: true,
                reduce: false,
                warp,
                stage: Some(StageInput {
                    from: Some([200.0, 150.0]),
                    ..stage_input_of_default()
                }),
            },
            now,
        );
    }

    fn after(d: &PeekDriver, ms: u64) -> std::time::Instant {
        d.epoch + std::time::Duration::from_millis(ms)
    }

    #[test]
    fn only_a_press_on_the_drawn_funnel_is_on_the_card() {
        let m = genie();
        let warp = m.shown(0.0).1.expect("entering warps");
        let g = stage();
        assert!(warp.contains(centre(g.source)));
        assert!(!warp.contains(centre(g.card)));
        let rest = CardWarp {
            card: g.card,
            from: rest_grid(g.card),
            to: rest_grid(g.card),
        };
        assert!(rest.contains(centre(g.card)));
        assert!(!rest.contains([g.card.x - 1.0, g.card.y + 5.0]));
    }

    #[test]
    fn a_pinch_over_the_card_that_is_not_drawn_yet_is_not_claimed() {
        let (mut d, _) = genie_driver();
        let g = stage();
        let now = after(&d, 0);
        d.pinch(gpui::TouchPhase::Started, 0.0, centre(g.card), now);
        assert!(!d.claims_pinch());
        d.pinch(gpui::TouchPhase::Started, 0.0, centre(g.source), now);
        assert!(d.claims_pinch());
    }

    #[test]
    fn input_after_a_stalled_frame_starts_from_the_funnel_last_drawn() {
        let at = centre(stage().source);
        for promotes in [false, true] {
            let (mut d, peek) = genie_driver();
            let drawn = after(&d, 40);
            drive_genie(&mut d, &peek, drawn, true);
            let before = d.card_warp().cloned().expect("the funnel is drawn");
            let late = after(&d, 900);
            if promotes {
                assert!(d.promote(late));
            } else {
                d.pinch(gpui::TouchPhase::Started, 0.0, at, late);
            }
            let shown = d.motion().shown(d.secs(late)).1.expect("the warp is kept");
            for (a, b) in before.to.iter().zip(&shown.to) {
                assert!((a[0] - b[0]).abs() < 1e-2 && (a[1] - b[1]).abs() < 1e-2);
            }
        }
    }

    #[test]
    fn a_still_pinch_keeps_drawing_until_the_funnel_is_gone() {
        let mut m = genie();
        let mut t = drive(&mut m, 0.0, 0.01);
        assert!(m.gesture_began(t));
        while m.animating() && t < 2.0 {
            t = drive(&mut m, t, t + 1.0 / 120.0);
        }
        assert!(t < 2.0);
        assert_eq!(m.phase(), PeekPhase::Gesture);
        assert!(m.shown(t).1.is_none());
    }

    #[test]
    fn closing_a_spread_peek_lets_the_toolbar_color_fade_back() {
        let mut m = PeekMotion::default();
        m.begin(0.0, false);
        m.set_geometry(stage(), 0.0);
        m.mark_ready(0.0);
        assert!(m.gesture_began(1.0));
        m.gesture_changed(0.2, 1.05);
        let before = m.toolbar_blend();
        assert!(before > 0.4);
        assert!(m.close(1.05));
        assert!((m.toolbar_blend() - before).abs() < 1e-3);
        m.advance(1.1);
        let fading = m.toolbar_blend();
        assert!(fading > 0.0 && fading < before);
    }

    #[test]
    fn a_mesh_refused_mid_entrance_zooms_instead() {
        let (mut d, peek) = genie_driver();
        let now = after(&d, 40);
        drive_genie(&mut d, &peek, now, true);
        assert!(d.card_warp().is_some());
        let next = after(&d, 48);
        drive_genie(&mut d, &peek, next, false);
        assert_eq!(d.motion().entrance(), PeekEntrance::Affine);
        assert!(d.card_warp().is_none());
        assert!(d.frame().expect("a frame").card.s < 0.5);
    }

    #[test]
    fn the_transparent_rim_of_the_mesh_is_not_the_card() {
        let g = stage();
        let mut m = genie();
        let t = drive(&mut m, 0.0, 0.6);
        assert!(m.close(t));
        let warp = m.shown(t).1.expect("closing warps");
        assert!(warp.contains([g.card.x + 1.0, g.card.y + 1.0]));
        assert!(!warp.contains([g.card.x + 1.0, g.card.y - 1.0]));
        assert!(!warp.contains([g.card.x - 1.0, g.card.y + 1.0]));
    }

    #[test]
    fn closing_mid_genie_never_crosses_rows() {
        for opened in [0.02, 0.04, 0.08, 0.12] {
            let mut m = genie();
            let t = drive(&mut m, 0.0, opened);
            let before = m.shown(t).1.expect("entering warps");
            assert!(m.close(t));
            let after = m.shown(t).1.expect("closing warps");
            for (a, b) in before.to.iter().zip(&after.to) {
                assert!((a[0] - b[0]).abs() < 1e-2 && (a[1] - b[1]).abs() < 1e-2);
            }
            for step in 0..120 {
                if let Some(warp) = m.shown(t + f64::from(step) / 240.0).1 {
                    assert!(row_ys(&warp).windows(2).all(|p| p[1] >= p[0]), "{step}");
                }
            }
        }
    }

    #[test]
    fn a_reduced_close_fades_the_funnel_where_it_is() {
        let mut m = genie();
        let mut t = drive(&mut m, 0.0, 0.04);
        let before = m.shown(t).1.expect("entering warps");
        m.reduce = true;
        assert!(m.close(t));
        let mut alpha = m.shown(t).0.card_alpha;
        while m.phase() == PeekPhase::Closing && t < 2.0 {
            let (frame, warp) = m.shown(t);
            let warp = warp.expect("the funnel is kept");
            for (a, b) in before.to.iter().zip(&warp.to) {
                assert!((a[0] - b[0]).abs() < 1e-2 && (a[1] - b[1]).abs() < 1e-2);
            }
            assert!(frame.card_alpha <= alpha);
            alpha = frame.card_alpha;
            t += 1.0 / 120.0;
            m.advance(t);
        }
        assert_eq!(m.take_outcome(), Some(PeekOutcome::Closed));
    }

    #[test]
    fn a_quick_pinch_reversal_fades_the_toolbar_from_the_drawn_color() {
        let mut m = genie();
        let t = drive(&mut m, 0.0, 0.6);
        assert!(m.gesture_began(t));
        m.gesture_changed(0.2, t + 0.02);
        let (frame, warp) = m.shown(t + 0.02);
        m.commit(frame, warp.as_ref(), t + 0.02);
        let drawn = m.toolbar_blend();
        assert!(drawn > 0.4);
        m.gesture_changed(-0.3, t + 0.03);
        assert_eq!(m.gesture_ended(-0.3, false, t + 0.03), PinchResult::Close);
        assert!((m.toolbar_blend() - drawn).abs() < 1e-3);
        let (closing, _) = m.shown(t + 0.03);
        assert_ne!(frame.top_radius, stage().rest_radius);
        assert_eq!(closing.top_radius, frame.top_radius);
        assert_eq!(closing.bottom_radius, frame.bottom_radius);
    }
}
