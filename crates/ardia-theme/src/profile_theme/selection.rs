use super::{
    MAX_FALLBACK_ALPHA, MIN_SELECTION_LIGHTNESS, RgbaColor, SIDEBAR_TEXT_CONTRAST, backdrop_over,
    ink_at_contrast, overlay_at, selection_lightness_delta, visible_selection, worst_contrast,
};

pub(super) fn tab_selected(
    fill: RgbaColor,
    dark: bool,
    adaptive_ink: bool,
    backdrops: &[RgbaColor],
) -> RgbaColor {
    if dark && adaptive_ink {
        let ink = ink_at_contrast(backdrops, dark, SIDEBAR_TEXT_CONTRAST);
        return selection_under_ink(fill, ink, backdrops);
    }
    let shown = visible_fill(fill, dark, backdrops);
    if title_reads(shown, dark, backdrops) {
        return shown;
    }
    let rows: Vec<_> = backdrops.iter().map(|b| backdrop_over(shown, *b)).collect();
    let toned = selection_under_ink(
        shown,
        ink_at_contrast(&rows, dark, SIDEBAR_TEXT_CONTRAST),
        backdrops,
    );
    if title_reads(toned, dark, backdrops) {
        return toned;
    }
    solid_pill(dark, backdrops).unwrap_or(toned)
}

pub(super) fn visible_fill(fill: RgbaColor, dark: bool, backdrops: &[RgbaColor]) -> RgbaColor {
    let contrast = if dark {
        RgbaColor::WHITE
    } else {
        RgbaColor::BLACK
    };
    visible_selection(fill, contrast, backdrops)
}

fn title_reads(pill: RgbaColor, dark: bool, backdrops: &[RgbaColor]) -> bool {
    let rows: Vec<_> = backdrops.iter().map(|b| backdrop_over(pill, *b)).collect();
    let ink = ink_at_contrast(&rows, dark, SIDEBAR_TEXT_CONTRAST);
    worst_contrast(ink, &rows) >= SIDEBAR_TEXT_CONTRAST
}

fn solid_pill(dark: bool, backdrops: &[RgbaColor]) -> Option<RgbaColor> {
    let grey = |level: u8| RgbaColor::rgba8(level, level, level, 1.0);
    let mut levels: Vec<u8> = (0..=u8::MAX).collect();
    if !dark {
        levels.reverse();
    }
    levels.into_iter().map(grey).find(|pill| {
        selection_lightness_delta(*pill, backdrops) >= MIN_SELECTION_LIGHTNESS
            && title_reads(*pill, dark, backdrops)
    })
}

fn selection_under_ink(fill: RgbaColor, ink: RgbaColor, backdrops: &[RgbaColor]) -> RgbaColor {
    let reads = |c: RgbaColor| {
        backdrops
            .iter()
            .all(|b| ink.contrast_ratio(backdrop_over(c, *b)) >= SIDEBAR_TEXT_CONTRAST)
    };
    if reads(fill) {
        return fill;
    }
    let visible = |c| selection_lightness_delta(c, backdrops) >= MIN_SELECTION_LIGHTNESS;
    let steps = |alpha| (f64::from(alpha) * 100.0).round() as u32;
    let toned = (0..steps(fill.a))
        .rev()
        .map(|step| overlay_at(fill, step))
        .find(|c| reads(*c));
    if let Some(toned) = toned.filter(|c| visible(*c)) {
        return toned;
    }
    let under = if ink.is_light() {
        RgbaColor::BLACK
    } else {
        RgbaColor::WHITE
    };
    if let Some(fallback) = (1..=steps(MAX_FALLBACK_ALPHA))
        .map(|step| overlay_at(under, step))
        .find(|c| reads(*c) && visible(*c))
    {
        return fallback;
    }
    let fallback = visible_selection(fill, under, backdrops);
    if visible(fallback) { fallback } else { fill }
}

#[cfg(test)]
mod tests {
    use crate::profile_theme::*;

    fn adaptive_dark_window(tints: &[RgbaColor]) -> Theme {
        let custom = Arc::new(ProfileTheme {
            look: ThemeLook {
                stops: tints
                    .iter()
                    .map(|tint| ThemeStop {
                        color: ThemeColor::from_rgba(*tint),
                        x: 0.5,
                        y: 0.5,
                    })
                    .collect(),
                intensity: 1.0,
                grain: 0.0,
                texture: ThemeTexture::Grain,
                translucency: 0.0,
                angle: Some(315.0),
            },
            mode: ThemeMode::Dark,
            dark: None,
        });
        Theme::custom(&custom, ProfileColor::Neutral, true, LookSource::Own, true)
    }

    #[test]
    fn adaptive_dark_sidebar_keeps_white_selected_row_ink_over_mid_gray_tints() {
        for rgb in [
            0x3a3a3a, 0x4c4c4c, 0x525252, 0x5a5959, 0x6a6a6a, 0x767676, 0x5a4a6e, 0x2f5a4a,
        ] {
            let tint = RgbaColor::hex(rgb);
            let window = adaptive_dark_window(&[tint]);
            assert_eq!(window.window_tint, [tint; 2]);
            for window in [window.clone(), window.high_contrast()] {
                let sidebar = window.sidebar_ink();
                assert!(sidebar.dark(), "{rgb:x}");
                assert_eq!(sidebar.roles.text_primary, RgbaColor::WHITE, "{rgb:x}");
                assert_eq!(sidebar.row_selected_text, RgbaColor::WHITE, "{rgb:x}");
                let fill = sidebar.roles.tab_selected;
                let shown = backdrop_over(fill, tint);
                assert!(
                    sidebar.row_selected_text.contrast_ratio(shown) >= SIDEBAR_TEXT_CONTRAST,
                    "{rgb:x} {fill:?}"
                );
                assert!(
                    selection_lightness_delta(fill, &[tint]) >= MIN_SELECTION_LIGHTNESS,
                    "{rgb:x} {fill:?}"
                );
            }
        }
    }

    #[test]
    fn adaptive_dark_sidebar_checks_contrast_and_visibility_across_gradient_stops() {
        for (stops, ink) in [
            ([0x4b4b4b, 0x9c9c9c], RgbaColor::WHITE),
            ([0x484848, 0xacacac], RgbaColor::BLACK),
        ] {
            let tints = stops.map(RgbaColor::hex);
            let sidebar = adaptive_dark_window(&tints).sidebar_ink();
            assert_eq!(sidebar.window_tint, [tints[1], tints[0]]);
            assert_eq!(sidebar.roles.text_primary, ink);
            assert_eq!(sidebar.row_selected_text, ink);
            let fill = sidebar.roles.tab_selected;
            for tint in tints {
                let ratio = ink.contrast_ratio(backdrop_over(fill, tint));
                assert!(ratio >= SIDEBAR_TEXT_CONTRAST, "{tint:?} {fill:?} {ratio}");
            }
            assert!(selection_lightness_delta(fill, &tints) >= MIN_SELECTION_LIGHTNESS);
        }
    }

    #[test]
    fn adaptive_dark_sidebar_keeps_a_visible_fill_when_black_would_disappear() {
        for end in [0x767676, 0xb0b0b0] {
            let tints = [RgbaColor::BLACK, RgbaColor::hex(end)];
            let sidebar = adaptive_dark_window(&tints).sidebar_ink();
            assert_eq!(sidebar.roles.tab_selected, tokens::roles(true).tab_selected);
        }
    }

    #[test]
    fn adaptive_dark_sidebar_keeps_the_stock_selected_fill_when_white_ink_reads() {
        for rgb in [0x000000, 0x1b1b1f, 0x2a191f] {
            let tint = RgbaColor::hex(rgb);
            let window = adaptive_dark_window(&[tint]);
            assert_eq!(
                window.roles.tab_selected,
                tokens::roles(true).tab_selected,
                "{rgb:x}"
            );
            assert_eq!(window.row_selected_text, RgbaColor::WHITE, "{rgb:x}");
        }
    }
}
