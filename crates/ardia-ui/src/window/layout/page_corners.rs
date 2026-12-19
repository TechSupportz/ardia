use super::{ChromeLayout, Rect};
use crate::content::web_slot::SlotCorners;
use ardia_theme::layout::PageFrame;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PageCorners {
    pub window_radius: f32,
    pub window_edge_radius: f32,
    pub rounded_at_no_frame: bool,
}

impl PageCorners {
    pub const DEFAULT: PageCorners = PageCorners::square(super::WINDOW_CORNER_RADIUS);

    pub const fn square(radius: f32) -> Self {
        PageCorners {
            window_radius: radius,
            window_edge_radius: radius,
            rounded_at_no_frame: false,
        }
    }

    pub const fn of(corner: crate::host::WindowCorner, rounded_at_no_frame: bool) -> Self {
        PageCorners {
            window_radius: corner.windowed,
            window_edge_radius: corner.current,
            rounded_at_no_frame,
        }
    }

    pub const fn square_at_no_frame(self) -> Self {
        PageCorners {
            rounded_at_no_frame: false,
            ..self
        }
    }

    pub fn page_frame(&self, inset: f32, full_screen: bool) -> PageFrame {
        let frame = PageFrame::concentric(inset, self.window_radius.max(0.0));
        if self.rounded_at_no_frame && !full_screen {
            frame.rounded_edge_to_edge(self.window_edge_radius.max(0.0))
        } else {
            frame
        }
    }
}

impl ChromeLayout {
    pub fn page_shape(&self) -> SlotCorners {
        let radius = self.frame.radius;
        let top = if self.toolbar > 0.0 { 0.0 } else { radius };
        SlotCorners::new(top, radius)
    }

    pub fn window_pane_shape(&self, pane: Rect) -> SlotCorners {
        let page = self.page();
        let within_page = Rect::new(pane.x - page.x, pane.y - page.y, pane.w, pane.h);
        self.page_shape()
            .within(self.pane_corners(within_page, [page.w, page.h]))
    }

    pub fn pane_corners(&self, pane: Rect, area: [f32; 2]) -> gpui::Corners<f32> {
        if self.frame.edge_to_edge() {
            outer_corners(pane, area, self.frame.radius)
        } else {
            gpui::Corners::all(self.frame.radius)
        }
    }

    pub fn split_pane_corners(
        &self,
        pane: Rect,
        area: [f32; 2],
        toolbar: f32,
    ) -> gpui::Corners<f32> {
        let corners = self.pane_corners(pane, area);
        let under_toolbar = pane.y <= 0.5 && toolbar > 0.0;
        if under_toolbar {
            gpui::Corners {
                top_left: 0.0,
                top_right: 0.0,
                ..corners
            }
        } else {
            corners
        }
    }

    pub fn round_corners<E: gpui::Styled>(&self, element: E, corners: gpui::Corners<f32>) -> E {
        self.page_corner_curve(SlotCorners(corners).round(element))
    }

    pub fn page_corner_curve<E: gpui::Styled>(&self, element: E) -> E {
        if self.frame.rounds_window_corner() {
            element.continuous_corners()
        } else {
            element
        }
    }
}

pub fn outer_corners(pane: Rect, area: [f32; 2], radius: f32) -> gpui::Corners<f32> {
    let touches = |a: f32, b: f32| (a - b).abs() < 0.5;
    let left = touches(pane.x, 0.0);
    let top = touches(pane.y, 0.0);
    let right = touches(pane.right(), area[0]);
    let bottom = touches(pane.bottom(), area[1]);
    let at = |a: bool, b: bool| if a && b { radius.max(0.0) } else { 0.0 };
    gpui::Corners {
        top_left: at(left, top),
        top_right: at(right, top),
        bottom_right: at(right, bottom),
        bottom_left: at(left, bottom),
    }
}
