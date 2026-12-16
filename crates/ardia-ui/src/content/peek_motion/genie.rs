use super::{
    Affine, COLUMNS, GRID_POINTS, GenieClose, NECK_WIDTH, PeekFrame, PeekMotion, PeekSpring,
    REST_WITHIN, ROWS, SCRIM_RESPONSE, SHADOW_LANDS_FROM, StageGeometry, unit,
};
use crate::window::layout::Rect;

const GENIE_RESPONSE: f64 = 0.2;
const GENIE_CLOSE_RESPONSE: f64 = 0.17;
const MESH_PAD: f32 = 2.0;

pub type RowAways = [f64; ROWS + 1];

const BOTTOM_LINK_STAGGER: f64 = 0.75;
const CLOSE_FADE_SPAN: f64 = 0.4;
const SHADOW_LEAVES_BY: f64 = 0.08;

#[derive(Clone, Debug, PartialEq)]
pub struct CardWarp {
    pub card: Rect,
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

    pub fn contains(&self, at: [f32; 2]) -> bool {
        let stride = COLUMNS + 1;
        self.to.len() == GRID_POINTS
            && self.from.len() == GRID_POINTS
            && (0..ROWS).any(|row| {
                let above = &self.to[row * stride..(row + 1) * stride];
                let below = &self.to[(row + 1) * stride..(row + 2) * stride];
                let (top, bottom) = (above[0][1], below[0][1]);
                if at[1] < top || at[1] > bottom {
                    return false;
                }
                let along = if bottom > top {
                    (at[1] - top) / (bottom - top)
                } else {
                    0.0
                };
                let edge = |column: usize| {
                    above[column][0] + (below[column][0] - above[column][0]) * along
                };
                let (left, right) = (edge(0), edge(COLUMNS));
                if right <= left {
                    return false;
                }
                let start = self.from[row * stride];
                let end = self.from[(row + 1) * stride + COLUMNS];
                self.card.contains(
                    start[0] + (end[0] - start[0]) * (at[0] - left) / (right - left),
                    start[1] + (end[1] - start[1]) * along,
                )
            })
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

pub fn row_aways(card: Rect, source: Rect, t: f64, opening: bool) -> RowAways {
    let g = stagger(card, source) * if opening { 1.0 } else { -1.0 };
    let base = if opening {
        GENIE_RESPONSE
    } else {
        GENIE_CLOSE_RESPONSE
    };
    std::array::from_fn(|r| {
        let left = PeekSpring::remaining(t, row_response(r as f64 / ROWS as f64, g, base));
        if opening { left } else { 1.0 - left }
    })
}

pub(super) fn mesh_card(g: &StageGeometry) -> Rect {
    let x = (g.card.x - MESH_PAD).max(0.0);
    let y = (g.card.y - MESH_PAD).max(0.0);
    let right = (g.card.right() + MESH_PAD).min(g.width);
    let bottom = (g.card.bottom() + MESH_PAD).min(g.height);
    Rect::new(x, y, (right - x).max(1.0), (bottom - y).max(1.0))
}

pub(super) fn genie_grid_to(card: Rect, target: Rect, aways: &RowAways) -> Vec<[f32; 2]> {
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
        let a = aways[r] as f32;
        let from = card.x + j * card.w;
        [from + (target.x + j * target.w - from) * a, ys[r]]
    })
}

pub fn genie_grid(card: Rect, source: Rect, aways: &RowAways) -> Vec<[f32; 2]> {
    genie_grid_to(card, neck(card, source), aways)
}

fn max_vertex_delta(a: &[[f32; 2]], b: &[[f32; 2]]) -> f64 {
    a.iter()
        .zip(b)
        .map(|(p, q)| f64::from((p[0] - q[0]).abs().max((p[1] - q[1]).abs())))
        .fold(0.0, f64::max)
}

pub(super) fn genie_settled(card: Rect, mesh: Rect, source: Rect, t: f64, opening: bool) -> bool {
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

pub(super) fn mean(values: &[f64]) -> f64 {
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

impl PeekMotion {
    pub(super) fn entering_genie(
        &self,
        g: &StageGeometry,
        now: f64,
    ) -> (PeekFrame, Option<CardWarp>) {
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
            card: g.card,
            from: rest_grid(mesh),
            to: genie_grid_to(mesh, neck(g.card, g.source), &aways),
        };
        (f, Some(warp))
    }

    pub(super) fn start_genie_close(&mut self, shown: PeekFrame, to: &[[f32; 2]], now: f64) {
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
            radii: [shown.top_radius, shown.bottom_radius],
        });
        self.warp.jump(0.0);
        self.clear_residual();
    }

    pub(super) fn closing_genie(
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
        let mut to: Vec<[f32; 2]> = funnel
            .iter()
            .enumerate()
            .map(|(i, p)| {
                let keep = (1.0 - rows[i / (COLUMNS + 1)]) as f32;
                let o = close.offsets.get(i).copied().unwrap_or([0.0, 0.0]);
                [p[0] + o[0] * keep, p[1] + o[1] * keep]
            })
            .collect();
        for i in COLUMNS + 1..to.len() {
            to[i][1] = to[i][1].max(to[i - COLUMNS - 1][1]);
        }
        let page = Affine::mapping(g.page, g.rest).then(close.card);
        let least = rows.iter().copied().fold(1.0, f64::min);
        let f = PeekFrame {
            card: close.card,
            page,
            card_alpha: (close.alpha * smooth((1.0 - least) / CLOSE_FADE_SPAN)) as f32,
            chrome_alpha: close.chrome as f32,
            shadow_alpha: (close.shadow * (1.0 - smooth(mean(&rows) / SHADOW_LEAVES_BY))) as f32,
            scrim_alpha: (close.scrim * PeekSpring::remaining(t, SCRIM_RESPONSE)) as f32,
            top_radius: close.radii[0],
            bottom_radius: close.radii[1],
            shown_page: page.apply(g.page),
        };
        (
            f,
            Some(CardWarp {
                card: shrink,
                from: close.from.clone(),
                to,
            }),
        )
    }
}
