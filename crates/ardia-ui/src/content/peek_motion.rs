use std::time::Instant;

use ardia_state::TabId;
use ardia_state::settings::PeekButtons;

use crate::content::peek_overlay::peek_geometry;
use crate::sidebar::motion_clock;
use crate::window::layout::Rect;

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
pub const SOURCE_WIDTH: f32 = 28.0;
pub const SOURCE_HEIGHT: f32 = 18.0;
pub const ROWS: usize = 36;
pub const COLUMNS: usize = 4;
pub const GRID_POINTS: usize = (ROWS + 1) * (COLUMNS + 1);
pub const GENIE_RESPONSE: f64 = 0.2;
pub const GENIE_CLOSE_RESPONSE: f64 = 0.17;
pub const WARP_RESPONSE: f64 = 0.22;
pub const REST_WITHIN: f64 = 0.2;
pub const MESH_PAD: f32 = 2.0;
pub const NECK_WIDTH: f32 = 0.12;
pub const BOTTOM_LINK_STAGGER: f64 = 0.75;
pub const CLOSE_FADE_SPAN: f64 = 0.4;
pub const SHADOW_LANDS_FROM: f64 = 0.90;
pub const SHADOW_LEAVES_BY: f64 = 0.08;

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
pub struct Affine {
    pub s: f32,
    pub tx: f32,
    pub ty: f32,
}

impl Affine {
    pub const IDENTITY: Affine = Affine {
        s: 1.0,
        tx: 0.0,
        ty: 0.0,
    };

    pub fn mapping(from: Rect, to: Rect) -> Affine {
        let s = if from.w > 0.0 { to.w / from.w } else { 1.0 };
        Affine {
            s,
            tx: to.x - s * from.x,
            ty: to.y - s * from.y,
        }
    }

    pub fn scale_about(s: f32, c: [f32; 2]) -> Affine {
        Affine {
            s,
            tx: c[0] - s * c[0],
            ty: c[1] - s * c[1],
        }
    }

    pub fn apply_point(&self, p: [f32; 2]) -> [f32; 2] {
        [self.s * p[0] + self.tx, self.s * p[1] + self.ty]
    }

    pub fn apply(&self, r: Rect) -> Rect {
        Rect::new(
            self.s * r.x + self.tx,
            self.s * r.y + self.ty,
            self.s * r.w,
            self.s * r.h,
        )
    }

    pub fn then(&self, next: Affine) -> Affine {
        Affine {
            s: next.s * self.s,
            tx: next.s * self.tx + next.tx,
            ty: next.s * self.ty + next.ty,
        }
    }

    pub fn is_identity(&self) -> bool {
        (self.s - 1.0).abs() < 1e-6 && self.tx.abs() < 1e-4 && self.ty.abs() < 1e-4
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StageGeometry {
    pub width: f32,
    pub height: f32,
    pub page: Rect,
    pub tab: Rect,
    pub rest: Rect,
    pub card: Rect,
    pub source: Rect,
    pub rest_radius: f32,
    pub rest_bottom_radius: f32,
    pub tab_top_radius: f32,
    pub tab_bottom_radius: f32,
}

impl StageGeometry {
    pub fn valid(&self) -> bool {
        let finite =
            |r: Rect| r.x.is_finite() && r.y.is_finite() && r.w.is_finite() && r.h.is_finite();
        [self.page, self.tab, self.rest, self.card, self.source]
            .into_iter()
            .all(finite)
            && self.width > 0.0
            && self.height > 0.0
            && self.page.w > 0.0
            && self.page.h > 0.0
            && self.tab.w > 0.0
            && self.tab.h > 0.0
            && self.rest.w > 0.0
            && self.card.w > 0.0
            && self.card.h > 0.0
    }

    fn same_placement(&self, other: &StageGeometry) -> bool {
        let mut moved = *other;
        moved.page = self.page;
        moved == *self
    }
}

pub struct StageInput {
    pub width: f32,
    pub height: f32,
    pub page_top: f32,
    pub inset: f32,
    pub radius: f32,
    pub buttons: PeekButtons,
    pub from: Option<[f32; 2]>,
    pub at_tab_size: bool,
}

fn clamp_low_first(v: f32, lo: f32, hi: f32) -> f32 {
    v.min(hi.max(lo)).max(lo)
}

pub fn concentric_with_card(radius: f32, inset: f32) -> f32 {
    radius
        .max(0.0)
        .max(crate::little_ardia::small_chrome::SMALL_WINDOW_RADIUS - inset.max(0.0))
}

pub fn stage_geometry(o: StageInput) -> StageGeometry {
    let fitted = peek_geometry(o.width, o.height, o.page_top, o.inset, o.buttons);
    let tab = Rect::new(0.0, o.page_top, o.width, (o.height - o.page_top).max(1.0));
    let card = fitted.card;
    let at = o
        .from
        .unwrap_or([card.x + card.w / 2.0, card.y + card.h / 2.0]);
    let source = Rect::new(
        clamp_low_first(at[0] - SOURCE_WIDTH / 2.0, 0.0, o.width - SOURCE_WIDTH),
        clamp_low_first(at[1] - SOURCE_HEIGHT / 2.0, 0.0, o.height - SOURCE_HEIGHT),
        SOURCE_WIDTH,
        SOURCE_HEIGHT,
    );
    StageGeometry {
        width: o.width,
        height: o.height,
        page: if o.at_tab_size { tab } else { fitted.rest },
        tab,
        rest: fitted.rest,
        card,
        source,
        rest_radius: o.radius,
        rest_bottom_radius: concentric_with_card(o.radius, o.inset),
        tab_top_radius: if o.page_top > 0.0 { 0.0 } else { o.radius },
        tab_bottom_radius: o.radius,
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

#[derive(Clone, Debug, PartialEq)]
pub struct CardWarp {
    pub from: Vec<[f32; 2]>,
    pub to: Vec<[f32; 2]>,
}

impl CardWarp {
    pub fn stage_mesh(&self, width: f32, height: f32) -> Option<gpui::LayerMesh> {
        if width <= 0.0
            || height <= 0.0
            || self.from.len() != GRID_POINTS
            || self.to.len() != GRID_POINTS
        {
            return None;
        }
        let unit = |p: &[f32; 2]| gpui::point(p[0] / width, p[1] / height);
        let mesh = gpui::LayerMesh {
            rows: ROWS as u32,
            columns: COLUMNS as u32,
            from: self.from.iter().map(unit).collect(),
            to: self.to.iter().map(unit).collect(),
        };
        mesh.is_valid().then_some(mesh)
    }

    pub fn bounds(&self) -> Option<Rect> {
        let first = *self.to.first()?;
        let (mut lo, mut hi) = (first, first);
        for p in &self.to {
            lo = [lo[0].min(p[0]), lo[1].min(p[1])];
            hi = [hi[0].max(p[0]), hi[1].max(p[1])];
        }
        Some(Rect::new(lo[0], lo[1], hi[0] - lo[0], hi[1] - lo[1]))
    }
}

fn grid(mut point: impl FnMut(f32, f32) -> [f32; 2]) -> Vec<[f32; 2]> {
    let mut points = Vec::with_capacity(GRID_POINTS);
    for k in 0..=ROWS {
        for j in 0..=COLUMNS {
            points.push(point(k as f32 / ROWS as f32, j as f32 / COLUMNS as f32));
        }
    }
    points
}

pub fn rest_grid(card: Rect) -> Vec<[f32; 2]> {
    grid(|k, j| [card.x + j * card.w, card.y + k * card.h])
}

pub fn neck(card: Rect, source: Rect) -> Rect {
    let w = source.w.max(card.w * NECK_WIDTH);
    Rect::new(source.x + source.w / 2.0 - w / 2.0, source.y, w, source.h)
}

pub fn row_response(row: f64, stagger: f64, base: f64) -> f64 {
    let up = 1.0 - row;
    let n = if stagger < 0.0 {
        1.0 - (1.0 - up).max(0.0).sqrt()
    } else {
        up.max(0.0).sqrt()
    };
    base * (1.0 - 0.5 * stagger + stagger * n)
}

pub fn stagger(card: Rect, source: Rect) -> f64 {
    let lift = 1.0
        - 2.0 * unit(f64::from(source.y + source.h / 2.0 - card.y) / f64::from(card.h.max(1.0)));
    if lift >= 0.0 {
        lift
    } else {
        BOTTOM_LINK_STAGGER * lift
    }
}

pub fn row_aways(card: Rect, source: Rect, t: f64, opening: bool) -> Vec<f64> {
    let g = stagger(card, source) * if opening { 1.0 } else { -1.0 };
    let base = if opening {
        GENIE_RESPONSE
    } else {
        GENIE_CLOSE_RESPONSE
    };
    (0..=ROWS)
        .map(|r| {
            let left = PeekSpring::remaining(t, row_response(r as f64 / ROWS as f64, g, base));
            if opening { left } else { 1.0 - left }
        })
        .collect()
}

fn mesh_card(g: &StageGeometry) -> Rect {
    let x = (g.card.x - MESH_PAD).max(0.0);
    let y = (g.card.y - MESH_PAD).max(0.0);
    let right = (g.card.right() + MESH_PAD).min(g.width);
    let bottom = (g.card.bottom() + MESH_PAD).min(g.height);
    Rect::new(x, y, (right - x).max(1.0), (bottom - y).max(1.0))
}

fn genie_grid_to(card: Rect, target: Rect, aways: &[f64]) -> Vec<[f32; 2]> {
    let mut ys: Vec<f32> = aways
        .iter()
        .enumerate()
        .map(|(r, a)| {
            let k = r as f32 / ROWS as f32;
            let a = *a as f32;
            let from = card.y + k * card.h;
            from + (target.y + k * target.h - from) * a
        })
        .collect();
    for r in 1..ys.len() {
        ys[r] = ys[r].max(ys[r - 1]);
    }
    grid(|k, j| {
        let r = ((k * ROWS as f32).round() as usize).min(ROWS);
        let a = aways.get(r).copied().unwrap_or(0.0) as f32;
        let from = card.x + j * card.w;
        [from + (target.x + j * target.w - from) * a, ys[r]]
    })
}

pub fn genie_grid(card: Rect, source: Rect, aways: &[f64]) -> Vec<[f32; 2]> {
    genie_grid_to(card, neck(card, source), aways)
}

fn max_vertex_delta(a: &[[f32; 2]], b: &[[f32; 2]]) -> f64 {
    a.iter()
        .zip(b)
        .map(|(p, q)| f64::from((p[0] - q[0]).abs().max((p[1] - q[1]).abs())))
        .fold(0.0, f64::max)
}

fn genie_settled(card: Rect, mesh: Rect, source: Rect, t: f64, opening: bool) -> bool {
    let rows = row_aways(card, source, t, opening);
    let target = neck(card, source);
    let current = genie_grid_to(mesh, target, &rows);
    let goal = if opening {
        rest_grid(mesh)
    } else {
        rest_grid(target)
    };
    max_vertex_delta(&current, &goal) <= REST_WITHIN
}

fn mean(values: &[f64]) -> f64 {
    if values.is_empty() {
        0.0
    } else {
        values.iter().sum::<f64>() / values.len() as f64
    }
}

pub fn smooth(v: f64) -> f64 {
    let x = unit(v);
    x * x * (3.0 - 2.0 * x)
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
}

impl Default for Affine {
    fn default() -> Self {
        Affine::IDENTITY
    }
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
    geometry: Option<StageGeometry>,
    m: PeekSpring,
    presence: PeekSpring,
    fade: Fade,
    clock: f64,
    waiting_since: f64,
    gesture_base: f64,
    gesture_sample: (f64, f64),
    outcome: Option<PeekOutcome>,
    reported: bool,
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
            geometry: None,
            m: PeekSpring::new(0.0, 0.2),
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
            reported: false,
        }
    }
}

fn unit(v: f64) -> f64 {
    if v.is_nan() { 0.0 } else { v.clamp(0.0, 1.0) }
}

fn lerp(a: f64, b: f64, t: f64) -> f64 {
    a + (b - a) * t
}

fn lerp_rect(a: Rect, b: Rect, t: f32) -> Rect {
    let l = |x: f32, y: f32| x + (y - x) * t;
    Rect::new(l(a.x, b.x), l(a.y, b.y), l(a.w, b.w), l(a.h, b.h))
}

fn centre(r: Rect) -> [f32; 2] {
    [r.x + r.w / 2.0, r.y + r.h / 2.0]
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
            PeekPhase::Gesture => !self.warp.settled(1e-3) || !self.presence.settled(1e-3),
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
            PeekPhase::Finished if self.outcome == Some(PeekOutcome::Promoted) => 1.0,
            _ => 0.0,
        }
    }

    pub fn commit(&mut self, frame: PeekFrame, warp: Option<&CardWarp>, now: f64) {
        let to = warp.map(|w| w.to.clone()).unwrap_or_default();
        self.committed = Some((frame, to, now));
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
        if self.reported {
            return None;
        }
        let outcome = self.outcome?;
        self.reported = true;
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
        let shown = self.committed.clone();
        self.freeze(now);
        self.phase = PeekPhase::Closing;
        if self.reduce {
            self.fade = Fade {
                from: self.fade_value(now),
                to: 0.0,
                start: now,
            };
        } else if let Some((frame, to, _)) = shown.filter(|_| self.can_warp) {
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
                self.warp.step(dt);
                self.m.step(dt);
                self.presence.step(dt);
                let done = if self.reduce {
                    self.fade_value(now) <= 0.0
                } else {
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

    pub fn card_warp(&self, now: f64) -> Option<CardWarp> {
        self.shown(now).1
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
        (f, Some(CardWarp { from, to }))
    }

    fn entering_genie(&self, g: &StageGeometry, now: f64) -> (PeekFrame, Option<CardWarp>) {
        let t = now - self.genie_start;
        let aways = row_aways(g.card, g.source, t, true);
        let landed = 1.0 - mean(&aways);
        let f = PeekFrame {
            card: Affine::IDENTITY,
            page: Affine::mapping(g.page, g.rest),
            card_alpha: 1.0,
            chrome_alpha: 1.0,
            shadow_alpha: smooth((landed - SHADOW_LANDS_FROM) / (1.0 - SHADOW_LANDS_FROM)) as f32,
            scrim_alpha: (1.0 - PeekSpring::remaining(t, SCRIM_RESPONSE)) as f32,
            top_radius: g.rest_radius,
            bottom_radius: g.rest_bottom_radius,
            shown_page: g.rest,
        };
        let mesh = mesh_card(g);
        let warp = CardWarp {
            from: rest_grid(mesh),
            to: genie_grid_to(mesh, neck(g.card, g.source), &aways),
        };
        (f, Some(warp))
    }

    fn closing_genie(
        &self,
        g: &StageGeometry,
        close: &GenieClose,
        now: f64,
    ) -> (PeekFrame, Option<CardWarp>) {
        let t = now - close.start;
        let shrink = close.card.apply(g.card);
        let rows = row_aways(shrink, g.source, t, false);
        let funnel = genie_grid_to(
            close.card.apply(mesh_card(g)),
            neck(shrink, g.source),
            &rows,
        );
        let to = funnel
            .iter()
            .enumerate()
            .map(|(i, p)| {
                let keep = (1.0 - rows[i / (COLUMNS + 1)]) as f32;
                let o = close.offsets.get(i).copied().unwrap_or([0.0, 0.0]);
                [p[0] + o[0] * keep, p[1] + o[1] * keep]
            })
            .collect();
        let page = Affine::mapping(g.page, g.rest).then(close.card);
        let least = rows.iter().copied().fold(1.0, f64::min);
        let f = PeekFrame {
            card: close.card,
            page,
            card_alpha: (close.alpha * smooth((1.0 - least) / CLOSE_FADE_SPAN)) as f32,
            chrome_alpha: close.chrome as f32,
            shadow_alpha: (close.shadow * (1.0 - smooth(mean(&rows) / SHADOW_LEAVES_BY))) as f32,
            scrim_alpha: (close.scrim * PeekSpring::remaining(t, SCRIM_RESPONSE)) as f32,
            top_radius: g.rest_radius,
            bottom_radius: g.rest_bottom_radius,
            shown_page: page.apply(g.page),
        };
        (
            f,
            Some(CardWarp {
                from: close.from.clone(),
                to,
            }),
        )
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

    fn start_genie_close(&mut self, shown: PeekFrame, to: &[[f32; 2]], now: f64) {
        let Some(g) = self.geometry else {
            return;
        };
        let rest = rest_grid(mesh_card(&g));
        let from: Vec<[f32; 2]> = rest.iter().map(|p| shown.card.apply_point(*p)).collect();
        let presented = if to.len() == GRID_POINTS {
            to
        } else {
            &from[..]
        };
        let offsets = presented
            .iter()
            .zip(&from)
            .map(|(p, f)| [p[0] - f[0], p[1] - f[1]])
            .collect();
        self.genie_close = Some(GenieClose {
            start: now,
            card: shown.card,
            from,
            offsets,
            alpha: f64::from(shown.card_alpha),
            scrim: f64::from(shown.scrim_alpha),
            chrome: f64::from(shown.chrome_alpha),
            shadow: f64::from(shown.shadow_alpha),
        });
        self.warp.jump(0.0);
        self.clear_residual();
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
        self.warp.jump(0.0);
        self.clear_residual();
        self.genie_close = None;
    }

    fn fade_value(&self, now: f64) -> f64 {
        let p = unit((now - self.fade.start) / FADE_SECONDS);
        lerp(self.fade.from, self.fade.to, p)
    }
}

pub struct PeekDriver {
    epoch: Instant,
    motion: PeekMotion,
    tab: Option<TabId>,
    unshown: Option<TabId>,
    to_tab: bool,
    pinch_total: f64,
    pinching: bool,
    frame: Option<PeekFrame>,
    warp: Option<CardWarp>,
    mesh_refused: bool,
}

impl Default for PeekDriver {
    fn default() -> Self {
        PeekDriver {
            epoch: motion_clock::now(),
            motion: PeekMotion::default(),
            tab: None,
            unshown: None,
            to_tab: false,
            pinch_total: 0.0,
            pinching: false,
            frame: None,
            warp: None,
            mesh_refused: false,
        }
    }
}

pub struct DriveInput<'a> {
    pub peek: Option<&'a TabId>,
    pub hidden_peek: Option<&'a TabId>,
    pub ready: bool,
    pub reduce: bool,
    pub warp: bool,
    pub stage: Option<StageInput>,
}

impl PeekDriver {
    pub fn secs(&self, now: Instant) -> f64 {
        now.saturating_duration_since(self.epoch).as_secs_f64()
    }

    pub fn motion(&self) -> &PeekMotion {
        &self.motion
    }

    pub fn tab(&self) -> Option<&TabId> {
        self.tab.as_ref()
    }

    pub fn to_tab(&self) -> bool {
        self.to_tab
    }

    pub fn toolbar_blend(&self) -> f32 {
        self.motion.toolbar_blend()
    }

    pub fn frame(&self) -> Option<PeekFrame> {
        self.frame
    }

    pub fn card_warp(&self) -> Option<&CardWarp> {
        self.warp.as_ref()
    }

    pub fn card_mesh(&self) -> Option<gpui::LayerMesh> {
        let g = self.motion.geometry()?;
        self.warp.as_ref()?.stage_mesh(g.width, g.height)
    }

    pub fn settle_entrance(&mut self, now: Instant) -> bool {
        let t = self.secs(now);
        let settled = self.motion.settle_entrance(t);
        if settled {
            self.show(t);
        }
        settled
    }

    fn show(&mut self, t: f64) {
        if self.motion.geometry().is_none() {
            self.frame = None;
            self.warp = None;
            return;
        }
        let (frame, warp) = self.motion.shown(t);
        self.motion.commit(frame, warp.as_ref(), t);
        self.frame = Some(frame);
        self.warp = warp;
    }

    pub fn claims_pinch(&self) -> bool {
        self.pinching
    }

    pub fn owns(&self, tab: &TabId) -> bool {
        self.tab.as_ref() == Some(tab) && self.motion.phase != PeekPhase::Finished
    }

    pub fn drive(&mut self, input: DriveInput<'_>, now: Instant) -> Option<PeekOutcome> {
        let t = self.secs(now);
        self.motion.reduce = input.reduce;
        self.motion.can_warp = input.warp && !self.mesh_refused;
        if let Some(hidden) = input.hidden_peek
            && self.tab.as_ref() != Some(hidden)
        {
            self.unshown = Some(hidden.clone());
        }
        let Some(peek) = input.peek else {
            if input.hidden_peek.is_none() {
                self.tab = None;
                self.unshown = None;
                self.to_tab = false;
                self.frame = None;
                self.pinching = false;
                self.motion = PeekMotion {
                    reduce: input.reduce,
                    can_warp: self.motion.can_warp,
                    ..PeekMotion::default()
                };
            }
            self.frame = None;
            self.warp = None;
            return None;
        };
        if self.tab.as_ref() != Some(peek) {
            let animated = self.unshown.as_ref() != Some(peek);
            self.tab = Some(peek.clone());
            self.unshown = None;
            self.to_tab = false;
            self.pinching = false;
            self.motion.begin(t, animated);
        }
        if let Some(mut stage) = input.stage {
            stage.at_tab_size |= self.to_tab;
            self.motion.set_geometry(stage_geometry(stage), t);
        }
        if input.ready {
            self.motion.mark_ready(t);
        }
        self.motion.advance(t);
        self.show(t);
        self.motion.take_outcome()
    }

    pub fn take_outcome(&mut self) -> Option<PeekOutcome> {
        self.motion.take_outcome()
    }

    pub fn close(&mut self, now: Instant) -> bool {
        let t = self.secs(now);
        self.motion.advance(t);
        self.motion.close(t)
    }

    pub fn promote(&mut self, now: Instant) -> bool {
        let t = self.secs(now);
        self.motion.advance(t);
        let started = self.motion.promote(t);
        if started {
            self.to_tab = true;
        }
        started
    }

    pub fn pinch(
        &mut self,
        phase: gpui::TouchPhase,
        delta: f32,
        at: [f32; 2],
        now: Instant,
    ) -> Option<PinchResult> {
        let t = self.secs(now);
        if phase == gpui::TouchPhase::Started {
            let over_card = self
                .frame
                .zip(self.motion.geometry().copied())
                .is_some_and(|(f, g)| f.shown_card(&g).contains(at[0], at[1]))
                || self
                    .warp
                    .as_ref()
                    .and_then(CardWarp::bounds)
                    .is_some_and(|b| b.contains(at[0], at[1]));
            self.pinching =
                over_card && !self.motion.terminal() && self.motion.phase != PeekPhase::Waiting;
            self.pinch_total = 0.0;
        }
        if !self.pinching {
            return None;
        }
        if delta.is_finite() {
            self.pinch_total += f64::from(delta);
        }
        self.motion.advance(t);
        match phase {
            gpui::TouchPhase::Started => {
                if !self.motion.gesture_began(t) {
                    self.pinching = false;
                    return None;
                }
                self.motion.gesture_changed(self.pinch_total, t);
                None
            }
            gpui::TouchPhase::Moved => {
                self.motion.gesture_changed(self.pinch_total, t);
                None
            }
            gpui::TouchPhase::Ended | gpui::TouchPhase::Cancelled => {
                self.pinching = false;
                let cancelled = phase == gpui::TouchPhase::Cancelled;
                let result = self.motion.gesture_ended(self.pinch_total, cancelled, t);
                match result {
                    PinchResult::Open => {
                        self.to_tab = true;
                        ardia_telemetry::counts::count("peek_pinch_opens");
                    }
                    PinchResult::Close => ardia_telemetry::counts::count("peek_pinch_closes"),
                    PinchResult::Stay => {}
                }
                Some(result)
            }
        }
    }
}

pub fn stage_input(
    area: Rect,
    page: Rect,
    inset: f32,
    radius: f32,
    buttons: PeekButtons,
    click: Option<[f32; 2]>,
) -> StageInput {
    StageInput {
        width: area.w,
        height: area.h,
        page_top: (page.y - area.y).max(0.0),
        inset,
        radius,
        buttons,
        from: click.map(|[x, y]| [x - area.x, y - area.y]),
        at_tab_size: cfg!(target_os = "macos"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
        let b = w.bounds().unwrap();
        assert!((b.w - neck(g.card, g.source).w).abs() < 0.5);
        assert!((b.y - g.source.y).abs() < 0.5);
        assert_eq!(f.card_alpha, 1.0);
        assert_eq!(f.chrome_alpha, 1.0);
        assert!(f.shadow_alpha < LEAST_SHOWN);
        let t = drive(&mut m, 0.0, 0.08);
        let (mid, w) = m.shown(t);
        let b = w.unwrap().bounds().unwrap();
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
            from: rest_grid(g.card),
            to: rest_grid(g.card),
        };
        let mesh = still.stage_mesh(g.width, g.height).unwrap();
        assert_eq!(mesh.from.len(), GRID_POINTS);
        assert_eq!(mesh.from, mesh.to);
        let aways = row_aways(g.card, g.source, 0.0, true);
        let funnel = CardWarp {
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
}
