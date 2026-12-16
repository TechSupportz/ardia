use gpui::{IntoElement, Styled};

use crate::content::peek_motion::Affine;
use crate::content::peek_overlay::LEAST_SHOWN_OPACITY;
use crate::primitives::theme_bridge::ThemedFill;
use crate::scale::px;
use crate::window::layout::Rect;

#[derive(Clone, Debug)]
pub struct PageFillets {
    pub card: Rect,
    pub page: Rect,
    pub rest: Rect,
    pub top: f32,
    pub bottom: f32,
    pub card_gap: f32,
    pub card_radius: f32,
    pub fill: ThemedFill,
}

pub fn card_fill_at(fillets: &PageFillets, at: [f32; 2]) -> gpui::Rgba {
    fillets.fill.color_at(
        [fillets.card.w, fillets.card.h],
        [at[0] - fillets.card.x, at[1] - fillets.card.y],
    )
}

fn fillet_path(
    origin: gpui::Point<gpui::Pixels>,
    corner: [f32; 2],
    away: [f32; 2],
    radius: f32,
) -> Option<gpui::Path> {
    let at = |x: f32, y: f32| origin + gpui::point(px(x), px(y));
    let mut path = gpui::PathBuilder::fill();
    path.move_to(at(corner[0], corner[1]));
    path.line_to(at(corner[0] + away[0] * radius, corner[1]));
    path.curve_to(
        at(corner[0], corner[1] + away[1] * radius),
        at(corner[0], corner[1]),
    );
    path.close();
    path.build().ok()
}

const ARC_STEPS: usize = 12;

pub fn fillet_outline(radius: f32, gap: f32, card_radius: f32) -> Option<Vec<[f32; 2]>> {
    let center = card_radius - gap;
    if radius <= 0.0 || center <= 0.0 || std::f32::consts::SQRT_2 * center <= card_radius {
        return None;
    }
    let edge = center - (card_radius * card_radius - center * center).sqrt();
    if edge >= radius {
        return Some(Vec::new());
    }
    let arc = |c: [f32; 2], r: f32, from: f32, to: f32| {
        (0..=ARC_STEPS).map(move |i| {
            let a = from + (to - from) * i as f32 / ARC_STEPS as f32;
            [c[0] + r * a.cos(), c[1] + r * a.sin()]
        })
    };
    let pi = std::f32::consts::PI;
    let mut points: Vec<[f32; 2]> = arc([radius, radius], radius, pi, 1.5 * pi).collect();
    let from = (-center).atan2(edge - center);
    let to = (edge - center).atan2(-center);
    points.extend(arc([center, center], card_radius, from, to));
    Some(points)
}

fn clipped_fillet_path(
    origin: gpui::Point<gpui::Pixels>,
    corner: [f32; 2],
    away: [f32; 2],
    outline: &[[f32; 2]],
) -> Option<gpui::Path> {
    let at = |[u, v]: [f32; 2]| {
        origin + gpui::point(px(corner[0] + away[0] * u), px(corner[1] + away[1] * v))
    };
    let mut points = outline.iter().copied();
    let mut path = gpui::PathBuilder::fill();
    path.move_to(at(points.next()?));
    for point in points {
        path.line_to(at(point));
    }
    path.close();
    path.build().ok()
}

pub(super) fn page_fillets(fillets: PageFillets, alpha: f32) -> impl IntoElement {
    gpui::canvas(
        |_, _, _| {},
        move |bounds, _, window, _| {
            if alpha < LEAST_SHOWN_OPACITY {
                return;
            }
            let (w, h) = (fillets.page.w, fillets.page.h);
            let shown = Affine::mapping(fillets.page, fillets.rest);
            let card_point = |x: f32, y: f32| {
                [
                    shown.s * (fillets.page.x + x) + shown.tx,
                    shown.s * (fillets.page.y + y) + shown.ty,
                ]
            };
            let corners = [
                ([0.0, 0.0], [1.0, 1.0], fillets.top),
                ([w, 0.0], [-1.0, 1.0], fillets.top),
                ([w, h], [-1.0, -1.0], fillets.bottom),
                ([0.0, h], [1.0, -1.0], fillets.bottom),
            ];
            for (index, (corner, away, radius)) in corners.into_iter().enumerate() {
                if radius <= 0.0 {
                    continue;
                }
                let mut color = card_fill_at(&fillets, card_point(corner[0], corner[1]));
                color.a *= alpha.clamp(0.0, 1.0);
                let card_corner = index >= 2;
                let outline = fillet_outline(radius, fillets.card_gap, fillets.card_radius);
                let path = match outline.filter(|_| card_corner) {
                    Some(outline) if outline.is_empty() => None,
                    Some(outline) => clipped_fillet_path(bounds.origin, corner, away, &outline),
                    None => fillet_path(bounds.origin, corner, away, radius),
                };
                if let Some(path) = path {
                    window.paint_path(path, color);
                }
            }
        },
    )
    .absolute()
    .inset_0()
}
