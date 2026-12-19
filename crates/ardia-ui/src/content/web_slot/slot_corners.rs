use crate::scale::px;
use gpui::Styled;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SlotCorners(pub gpui::Corners<f32>);

impl SlotCorners {
    pub const fn new(top: f32, bottom: f32) -> Self {
        SlotCorners(gpui::Corners {
            top_left: top,
            top_right: top,
            bottom_right: bottom,
            bottom_left: bottom,
        })
    }

    pub const fn uniform(radius: f32) -> Self {
        Self::new(radius, radius)
    }

    pub fn within(self, limit: gpui::Corners<f32>) -> Self {
        let mine = self.0;
        SlotCorners(gpui::Corners {
            top_left: mine.top_left.min(limit.top_left),
            top_right: mine.top_right.min(limit.top_right),
            bottom_right: mine.bottom_right.min(limit.bottom_right),
            bottom_left: mine.bottom_left.min(limit.bottom_left),
        })
    }

    pub fn native(&self) -> gpui::Corners<gpui::Pixels> {
        self.0.map(|radius| px(*radius))
    }

    pub fn round<E: Styled>(&self, element: E) -> E {
        let c = self.0;
        element
            .rounded_tl(px(c.top_left))
            .rounded_tr(px(c.top_right))
            .rounded_br(px(c.bottom_right))
            .rounded_bl(px(c.bottom_left))
    }
}
