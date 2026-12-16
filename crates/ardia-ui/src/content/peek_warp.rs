use gpui::{AnyElement, App, IntoElement, MouseButton, Window, div, prelude::*};

use crate::content::peek_motion::CardWarp;
use crate::content::peek_overlay::PeekSettle;
use crate::msg::{Emit, Msg};
use crate::window::layout::Rect;

const PEEK_WARP_KEY: u64 = 0x5045_454B_5741_5250;

pub(super) struct WarpedCard {
    pub(super) alpha: f32,
    pub(super) clip_radius: gpui::Pixels,
    pub(super) mesh: gpui::LayerMesh,
    pub(super) child: AnyElement,
}

impl gpui::Element for WarpedCard {
    type RequestLayoutState = ();
    type PrepaintState = ();

    fn id(&self) -> Option<gpui::ElementId> {
        None
    }

    fn source_location(&self) -> Option<&'static core::panic::Location<'static>> {
        None
    }

    fn request_layout(
        &mut self,
        _: Option<&gpui::GlobalElementId>,
        _: Option<&gpui::InspectorElementId>,
        window: &mut Window,
        cx: &mut App,
    ) -> (gpui::LayoutId, Self::RequestLayoutState) {
        let style = gpui::Style {
            position: gpui::Position::Absolute,
            inset: gpui::Edges::all(gpui::Length::Definite(gpui::DefiniteLength::Absolute(
                gpui::AbsoluteLength::Pixels(gpui::Pixels::ZERO),
            ))),
            ..Default::default()
        };
        let child_id = self.child.request_layout(window, cx);
        (window.request_layout(style, [child_id], cx), ())
    }

    fn prepaint(
        &mut self,
        _: Option<&gpui::GlobalElementId>,
        _: Option<&gpui::InspectorElementId>,
        _: gpui::Bounds<gpui::Pixels>,
        _: &mut Self::RequestLayoutState,
        window: &mut Window,
        cx: &mut App,
    ) {
        self.child.prepaint(window, cx);
    }

    fn paint(
        &mut self,
        _: Option<&gpui::GlobalElementId>,
        _: Option<&gpui::InspectorElementId>,
        bounds: gpui::Bounds<gpui::Pixels>,
        _: &mut Self::RequestLayoutState,
        _: &mut Self::PrepaintState,
        window: &mut Window,
        cx: &mut App,
    ) {
        window.with_layer_mesh(
            PEEK_WARP_KEY,
            self.alpha,
            bounds,
            self.clip_radius,
            self.mesh.clone(),
            |window| self.child.paint(window, cx),
        );
    }
}

pub(super) fn entering_shield(
    shape: CardWarp,
    area: Rect,
    settle: PeekSettle,
    emit: Emit,
    dismiss: Msg,
) -> AnyElement {
    div()
        .id("peek-entering-shield")
        .debug_selector(|| "peek-entering-shield".into())
        .absolute()
        .inset_0()
        .occlude()
        .on_mouse_down(MouseButton::Left, move |event, window, cx| {
            let at = [
                crate::scale::points(event.position.x) - area.x,
                crate::scale::points(event.position.y) - area.y,
            ];
            if shape.contains(at) {
                settle(window, cx);
            } else {
                emit.send(dismiss.clone(), window, cx);
            }
            cx.stop_propagation();
        })
        .into_any_element()
}
