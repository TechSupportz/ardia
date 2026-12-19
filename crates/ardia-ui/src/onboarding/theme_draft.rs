use super::OnboardingWindowView;

impl OnboardingWindowView {
    pub(super) fn theme_draft(
        &self,
        profile: &ardia_state::profiles::Profile,
    ) -> ardia_theme::PresetDraft {
        let source = if self.state.settings.spaces_follow_appearance {
            ardia_theme::LookSource::App
        } else {
            ardia_theme::LookSource::Own
        };
        ardia_theme::PresetDraft::new(
            profile.theme.as_deref(),
            crate::theme_editor::preset_starting_theme(profile.color.preset().spec().swatch),
            self.look.app_dark(&self.state),
            source,
        )
    }
}
