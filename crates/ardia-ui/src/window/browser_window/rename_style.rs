use ardia_state::model::EffectiveLayout;
use ardia_theme::FieldSurface;
use gpui::Context;

use super::BrowserWindowView;
use crate::msg::RenameTarget;
use crate::primitives::text_input::InputStyle;

impl BrowserWindowView {
    pub(super) fn sync_rename_style(&mut self, cx: &mut Context<Self>) {
        if let Some(target) = &self.ui.rename {
            let style = self.rename_style(target);
            self.rename_input
                .update(cx, |input, cx| input.set_style(style, cx));
        }
    }

    pub(super) fn rename_style(&self, target: &RenameTarget) -> InputStyle {
        let on_window_surface = matches!(target, RenameTarget::Tab(tab)
            if self.state.effective_layout(self.window_id.as_str()) == EffectiveLayout::TopStrip
                && self.state.active_tab(self.window_id.as_str()).is_some_and(|active| &active.id == tab));
        let look = if on_window_surface {
            &self.look
        } else {
            self.look.ink()
        };
        let size = look.points(crate::primitives::tokens::type_size::body());
        let mut style = InputStyle::command(look, FieldSurface::Field, size);
        let on_selected_row = !on_window_surface
            && matches!(target, RenameTarget::Tab(tab)
                if self.state.active_tab(self.window_id.as_str()).is_some_and(|active| &active.id == tab))
            && !self.state.minimalism_in(self.window_id.as_str());
        style.text = if on_selected_row {
            look.p.text_selected
        } else {
            look.p.text
        };
        if on_selected_row {
            style.caret = look.p.text_selected;
        }
        style
    }
}
