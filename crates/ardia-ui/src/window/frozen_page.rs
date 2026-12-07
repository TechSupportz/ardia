use std::sync::Arc;

use ardia_state::model::PageKind;
use ardia_state::tabs::Tab;
use ardia_state::{Action, TabId};
use gpui::{AnyElement, Image, ObjectFit, div, img, prelude::*};

use crate::content::web_slot::SlotCorners;
use crate::msg::Msg;
use crate::primitives::controls::PushButton;
use crate::window::chrome::Chrome;
use crate::window::layout::Rect;
use crate::window::page_overlays::window_colors;
use crate::window::place_at::PlaceAt;

pub const BRING_HERE_LABEL: &str = "Bring this tab to this window";

pub fn is_frozen(tab: &Tab) -> bool {
    matches!(tab.page.kind, PageKind::Frozen { .. })
}

fn still(picture: Option<Arc<Image>>, corners: SlotCorners) -> Option<AnyElement> {
    picture.map(|image| {
        let id = image.id;
        corners
            .round(img(image))
            .absolute()
            .inset_0()
            .size_full()
            .object_fit(ObjectFit::Cover)
            .debug_selector(move || format!("ardia.pagePicture:{id}"))
            .into_any_element()
    })
}

pub fn frozen_page(
    c: &Chrome,
    tab: &TabId,
    picture: Option<Arc<Image>>,
    corners: SlotCorners,
) -> AnyElement {
    let wash_color = window_colors(c.look.dark).frozen_wash;
    let wash = corners.round(div().absolute().inset_0());
    let wash = if picture.is_some() {
        wash
    } else {
        c.layout.page_corner_curve(wash)
    };
    let tab = tab.clone();
    let selector = format!("frozen-page:{tab}");
    PushButton::surface(
        "frozen-page",
        BRING_HERE_LABEL,
        c.emit.click(Msg::Store(Action::ActivateTab { tab })),
    )
    .debug_selector(move || selector)
    .absolute()
    .inset_0()
    .size_full()
    .overflow_hidden()
    .children(still(picture, corners))
    .child(wash.bg(wash_color))
    .into_any_element()
}

pub fn bridge_layer(c: &Chrome, page: Rect, picture: Arc<Image>) -> AnyElement {
    let wash = window_colors(c.look.dark).frozen_wash;
    div()
        .place_at(page)
        .overflow_hidden()
        .debug_selector(|| "frozen-bridge".into())
        .children(still(Some(picture), SlotCorners::new(0.0, 0.0)))
        .child(div().absolute().inset_0().bg(wash))
        .into_any_element()
}
