use ardia_state::settings::PeekButtons;

use crate::content::peek_overlay::peek_geometry;
use crate::window::layout::Rect;

const SOURCE_WIDTH: f32 = 28.0;
const SOURCE_HEIGHT: f32 = 18.0;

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

    pub(super) fn same_placement(&self, other: &StageGeometry) -> bool {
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

impl Default for Affine {
    fn default() -> Self {
        Affine::IDENTITY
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

pub(super) fn lerp_rect(a: Rect, b: Rect, t: f32) -> Rect {
    let l = |x: f32, y: f32| x + (y - x) * t;
    Rect::new(l(a.x, b.x), l(a.y, b.y), l(a.w, b.w), l(a.h, b.h))
}

pub(super) fn centre(r: Rect) -> [f32; 2] {
    [r.x + r.w / 2.0, r.y + r.h / 2.0]
}
