use ardia_theme::{
    BackdropTint, LookSource, NEUTRAL_FILL, ProfileColor, RgbaColor, Theme, ThemeFamily,
    nearest_preset, profile_theme::tint_for_hue,
};

pub(super) fn preset_tint(dark: bool, accent: RgbaColor) -> (Theme, RgbaColor, [RgbaColor; 2]) {
    let shown = accent.to_hex_rgb();
    let exact = ProfileColor::ALL.into_iter().find(|color| {
        color.spec().swatch.to_hex_rgb() == shown
            || ardia_theme::preset_look(*color)
                .resolved(dark)
                .accent()
                .to_hex_rgb()
                == shown
    });
    match exact {
        Some(preset) => {
            let theme = Theme::for_profile(preset, None, dark, LookSource::Own, true);
            let (hue, tint) = (theme.hue(), theme.window_tint);
            (theme, hue, tint)
        }
        None => {
            let preset = nearest_preset(accent);
            let theme = Theme::preset(ThemeFamily::Preset(preset), dark);
            let (hue, tint) = if preset == ProfileColor::Neutral {
                (theme.hue(), theme.backdrop.tint.opaque(dark, NEUTRAL_FILL))
            } else {
                let custom = BackdropTint::new(tint_for_hue(accent, false), false);
                (custom.color, custom.opaque(dark, NEUTRAL_FILL))
            };
            (theme, hue, tint)
        }
    }
}
