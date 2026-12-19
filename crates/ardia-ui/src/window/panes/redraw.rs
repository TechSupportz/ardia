use gpui::{App, EntityId, Window};
use std::cell::Cell;

use super::{DRAWING_PANE, Panes};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Redraw {
    pane: Option<EntityId>,
    part: Option<EntityId>,
    keeps_parts: bool,
}

pub fn redraw_here() -> Redraw {
    Redraw {
        pane: DRAWING_PANE.with(Cell::get),
        part: None,
        keeps_parts: false,
    }
}

pub fn redraw_here_keeping_parts() -> Redraw {
    Redraw {
        pane: DRAWING_PANE.with(Cell::get),
        part: None,
        keeps_parts: true,
    }
}

pub fn redraw_part() -> Redraw {
    Redraw {
        pane: DRAWING_PANE.with(Cell::get),
        part: crate::window::parts::drawing_part(),
        keeps_parts: true,
    }
}

impl Redraw {
    pub fn run(self, window: &mut Window, cx: &mut App) {
        let parts = self
            .pane
            .and_then(|pane| cx.try_global::<Panes>()?.parts.get(&pane).cloned());
        if let Some(parts) = &parts {
            parts.note_activity();
        }
        match (self.part, self.pane) {
            (Some(part), _) => cx.notify(part),
            (None, Some(pane)) => {
                if !self.keeps_parts
                    && let Some(parts) = parts
                {
                    parts.invalidate(cx);
                }
                cx.notify(pane)
            }
            (None, None) => window.refresh(),
        }
    }
}
