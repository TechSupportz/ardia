use super::StageGeometry;
use crate::content::peek_overlay::peek_geometry;
use crate::window::layout::Rect;
use ardia_state::settings::PeekButtons;

const SOURCE_WIDTH: f32 = 28.0;
const SOURCE_HEIGHT: f32 = 18.0;

pub struct StageInput {
    pub width: f32,
    pub height: f32,
    pub page_top: f32,
    pub inset: f32,
    pub radius: f32,
    pub tab_radius: f32,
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
        tab_top_radius: if o.page_top > 0.0 { 0.0 } else { o.tab_radius },
        tab_bottom_radius: o.tab_radius,
    }
}

pub fn stage_input(
    area: Rect,
    page: Rect,
    frame: &ardia_theme::layout::PageFrame,
    buttons: PeekButtons,
    click: Option<[f32; 2]>,
) -> StageInput {
    StageInput {
        width: area.w,
        height: area.h,
        page_top: (page.y - area.y).max(0.0),
        inset: frame.inset,
        radius: frame.framed_radius,
        tab_radius: frame.radius,
        buttons,
        from: click.map(|[x, y]| [x - area.x, y - area.y]),
        at_tab_size: false,
    }
}
