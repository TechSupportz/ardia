use ardia_theme::profile_theme::{
    MIN_INK_CONTRAST, MIN_SELECTION_LIGHTNESS, selection_lightness_delta,
};
use ardia_theme::{
    ColorRoles, DARK, LIGHT, LookSource, ProfileColor, ProfileTheme, RgbaColor, Theme, ThemeColor,
    ThemeFamily, ThemeLook, ThemeMode, ThemeStop, ThemeTexture, ink_on, preset_look,
    preset_starting_theme, visible_selection,
};
use std::sync::Arc;

fn stock(dark: bool) -> &'static ColorRoles {
    if dark { &DARK } else { &LIGHT }
}

fn preset(color: ProfileColor, dark: bool) -> Theme {
    Theme::for_profile(color, None, dark, LookSource::Own, true)
}

fn flat(r: f64, g: f64, b: f64, dark: bool) -> Arc<ProfileTheme> {
    Arc::new(ProfileTheme {
        look: ThemeLook {
            stops: vec![ThemeStop {
                color: ThemeColor::new(r, g, b, 1.0),
                x: 0.5,
                y: 0.5,
            }],
            intensity: 1.0,
            grain: 0.0,
            texture: ThemeTexture::Grain,
            translucency: 0.0,
            angle: None,
        },
        mode: if dark {
            ThemeMode::Dark
        } else {
            ThemeMode::Light
        },
        dark: None,
    })
}

fn custom(look: &Arc<ProfileTheme>, dark: bool) -> Theme {
    Theme::for_profile(
        ProfileColor::Neutral,
        Some(look),
        dark,
        LookSource::Own,
        true,
    )
}

fn custom_themes() -> Vec<(String, Theme)> {
    let mut out = Vec::new();
    for r in [0.0, 0.35, 0.7, 1.0] {
        for g in [0.0, 0.5, 1.0] {
            for b in [0.0, 0.5, 1.0] {
                for dark in [true, false] {
                    out.push((
                        format!("{r},{g},{b} dark={dark}"),
                        custom(&flat(r, g, b, dark), dark),
                    ));
                }
            }
        }
    }
    out
}

fn swatch_hex(color: ProfileColor) -> String {
    color.spec().swatch.to_hex_rgb()
}

#[test]
fn the_swatches_are_ordered_from_green_with_the_new_colours() {
    let shown: Vec<_> = ProfileColor::ALL
        .iter()
        .map(|c| (c.key(), swatch_hex(*c)))
        .collect();
    assert_eq!(
        shown,
        [
            ("green", "#4EC28E"),
            ("blue", "#62A2FF"),
            ("purple", "#AC8AFF"),
            ("plum", "#D175BD"),
            ("pink", "#FF70A6"),
            ("red", "#FF6E6E"),
            ("orange", "#FF8433"),
            ("yellow", "#F2B83B"),
            ("neutral", "#8E8E93"),
        ]
        .map(|(k, v)| (k, v.to_owned()))
    );
}

#[test]
fn an_untouched_preset_draws_exactly_the_look_its_editor_opens_with() {
    for color in ProfileColor::ALL {
        if color == ProfileColor::Neutral {
            continue;
        }
        let start = preset_look(color);
        assert_eq!(**start, preset_starting_theme(color.spec().swatch));
        for dark in [true, false] {
            assert_eq!(
                preset(color, dark),
                Theme::custom(start, color, dark, LookSource::Own, true),
                "{color:?} dark={dark}"
            );
        }
    }
}

#[test]
fn the_untouched_neutral_keeps_its_original_chrome_and_an_edit_takes_over() {
    for dark in [true, false] {
        assert_eq!(
            preset(ProfileColor::Neutral, dark),
            Theme::preset(ThemeFamily::Preset(ProfileColor::Neutral), dark)
        );
        let untouched = Arc::clone(preset_look(ProfileColor::Neutral));
        assert_eq!(
            Theme::for_profile(
                ProfileColor::Neutral,
                Some(&untouched),
                dark,
                LookSource::Own,
                true
            ),
            preset(ProfileColor::Neutral, dark)
        );
        let mut edited = (*untouched).clone();
        edited.look.intensity = 0.5;
        let edited = Arc::new(edited);
        let theme = Theme::for_profile(
            ProfileColor::Neutral,
            Some(&edited),
            dark,
            LookSource::Own,
            true,
        );
        assert_eq!(theme.custom.as_deref(), Some(&*edited));
    }
}

#[test]
fn built_in_presets_and_incognito_use_the_ardia_fill_for_their_appearance() {
    assert_eq!(DARK.tab_selected, RgbaColor::rgba8(18, 18, 18, 0.5));
    assert_eq!(LIGHT.tab_selected, RgbaColor::white(0.7));
    for dark in [true, false] {
        for color in ProfileColor::ALL {
            let theme = preset(color, dark);
            assert_eq!(theme.tinted(), theme, "{color:?} dark={dark}");
            assert_eq!(
                theme.roles.tab_selected,
                stock(theme.dark()).tab_selected,
                "{color:?} dark={dark}"
            );
            assert_eq!(
                theme.row_selected_text,
                stock(theme.dark()).tab_selected_text,
                "{color:?} dark={dark}"
            );
        }
        let incognito = Theme::scoped(true, ProfileColor::Green, None, dark, LookSource::App, true);
        assert_eq!(incognito.roles.tab_selected, DARK.tab_selected);
    }
}

#[test]
fn every_custom_colour_keeps_its_appearances_selected_fill_when_it_shows() {
    for (label, theme) in custom_themes() {
        let dark = theme.dark();
        if !dark {
            assert_eq!(
                theme.roles.tab_selected,
                visible_selection(
                    stock(dark).tab_selected,
                    RgbaColor::BLACK,
                    &theme.window_tint
                ),
                "{label}"
            );
        }
        assert!(
            selection_lightness_delta(theme.roles.tab_selected, &theme.window_tint)
                >= MIN_SELECTION_LIGHTNESS - 1e-6,
            "{label}"
        );
        assert!(
            selection_lightness_delta(theme.roles.pinned_selected_fill, &theme.window_tint)
                >= MIN_SELECTION_LIGHTNESS - 1e-6,
            "{label} pinned"
        );
    }
}

#[test]
fn a_near_black_dark_profile_still_shows_a_lighter_selected_tab() {
    let theme = custom(&flat(0.0, 0.0, 0.0, true), true);
    assert!(
        selection_lightness_delta(theme.roles.tab_selected, &theme.window_tint)
            >= MIN_SELECTION_LIGHTNESS - 1e-6
    );
    let tint = theme.window_tint[0];
    assert!(theme.roles.tab_selected.over(tint).luminance() > tint.luminance());
}

#[test]
fn a_mid_tone_dark_profile_gets_the_dark_pill() {
    let theme = custom(&flat(0.4, 0.3, 0.35, true), true);
    assert_eq!(theme.roles.tab_selected, DARK.tab_selected);
    let tint = theme.window_tint[0];
    assert!(theme.roles.tab_selected.over(tint).luminance() < tint.luminance());
}

#[test]
fn a_light_custom_colour_gets_the_white_pill_and_a_near_white_one_a_darker_pill() {
    let pink = custom(&flat(0.95, 0.62, 0.78, false), false);
    assert_eq!(pink.roles.tab_selected, LIGHT.tab_selected);
    let white = custom(&flat(1.0, 1.0, 1.0, false), false);
    assert_ne!(white.roles.tab_selected, LIGHT.tab_selected);
    let tint = white.window_tint[0];
    assert!(white.roles.tab_selected.over(tint).luminance() < tint.luminance());
}

#[test]
fn a_selected_title_reads_on_its_pill_on_every_custom_colour() {
    for (label, theme) in custom_themes() {
        let rows = theme
            .window_tint
            .map(|tint| theme.roles.tab_selected.over(tint));
        let worst = rows
            .iter()
            .map(|row| theme.row_selected_text.contrast_ratio(*row))
            .fold(f32::INFINITY, f32::min);
        let best_possible = [RgbaColor::BLACK, RgbaColor::WHITE]
            .map(|ink| {
                rows.iter()
                    .map(|row| ink.contrast_ratio(*row))
                    .fold(f32::INFINITY, f32::min)
            })
            .into_iter()
            .fold(0.0, f32::max);
        assert!(
            worst >= MIN_INK_CONTRAST.min(best_possible) - 1e-3,
            "{label}: {worst} vs {best_possible} ({:?} on {rows:?})",
            ink_on(&rows, theme.dark())
        );
    }
}

#[test]
fn the_line_under_the_pinned_tabs_reaches_the_selection_floor_on_every_preset() {
    let presets = ProfileColor::ALL
        .iter()
        .flat_map(|c| [true, false].map(|dark| (format!("{c:?} dark={dark}"), preset(*c, dark))));
    for (label, theme) in presets {
        assert!(
            selection_lightness_delta(theme.pinned_divider, &theme.window_tint)
                >= MIN_SELECTION_LIGHTNESS - 1e-6,
            "{label}"
        );
    }
}

#[test]
fn a_preset_swatch_is_the_accent_its_window_draws() {
    for color in ProfileColor::ALL {
        assert_eq!(
            ardia_theme::profile_accent(ardia_theme::ProfileLook { color, theme: None })
                .to_hex_rgb(),
            swatch_hex(color)
        );
    }
}

#[test]
fn a_selected_title_reads_on_its_pill_even_when_text_does_not_adapt_to_the_colour() {
    let look = |stops: [f64; 2]| {
        let stop = |v: f64, x: f64| ThemeStop {
            color: ThemeColor::new(v, v, v, 1.0),
            x,
            y: x,
        };
        Arc::new(ProfileTheme {
            look: ThemeLook {
                stops: vec![stop(stops[0], 0.2), stop(stops[1], 0.8)],
                intensity: 1.0,
                grain: 0.0,
                texture: ThemeTexture::Grain,
                translucency: 0.0,
                angle: None,
            },
            mode: ThemeMode::Dark,
            dark: None,
        })
    };
    for stops in [[0.13, 0.82], [0.0, 1.0], [0.9, 0.9], [0.0, 0.0]] {
        let theme = Theme::for_profile(
            ProfileColor::Neutral,
            Some(&look(stops)),
            true,
            LookSource::Own,
            false,
        );
        let worst = theme
            .window_tint
            .map(|tint| {
                theme
                    .row_selected_text
                    .contrast_ratio(theme.roles.tab_selected.over(tint))
            })
            .into_iter()
            .fold(f32::INFINITY, f32::min);
        assert!(worst >= MIN_INK_CONTRAST, "{stops:?}: {worst}");
    }
}

#[test]
fn only_a_saved_theme_counts_as_one_an_untouched_preset_does_not() {
    for dark in [true, false] {
        for color in ProfileColor::ALL {
            assert!(!preset(color, dark).shows_saved_theme(), "{color:?}");
        }
        let edited = flat(0.3, 0.5, 0.7, dark);
        assert!(custom(&edited, dark).shows_saved_theme());
        let copy = Arc::new((**preset_look(ProfileColor::Blue)).clone());
        assert!(
            Theme::for_profile(ProfileColor::Blue, Some(&copy), dark, LookSource::Own, true)
                .shows_saved_theme()
        );
    }
}

#[test]
fn an_untouched_preset_keeps_its_presets_go_button_and_an_edit_tints_it() {
    for dark in [true, false] {
        for color in ProfileColor::ALL {
            let theme = preset(color, dark);
            let stock = Theme::preset(ThemeFamily::Preset(color), theme.dark()).roles;
            assert_eq!(
                (
                    theme.roles.go_button,
                    theme.roles.go_button_hover,
                    theme.roles.go_button_pressed
                ),
                (
                    stock.go_button,
                    stock.go_button_hover,
                    stock.go_button_pressed
                ),
                "{color:?} dark={dark}"
            );
            assert_eq!(theme.tinted().roles.go_button, theme.roles.go_button);
        }
    }
    let mut edited = (**preset_look(ProfileColor::Orange)).clone();
    edited.look.intensity = 0.6;
    let theme = Theme::for_profile(
        ProfileColor::Orange,
        Some(&Arc::new(edited)),
        false,
        LookSource::Own,
        true,
    );
    assert_ne!(
        theme.roles.go_button,
        ardia_theme::theme_file::base_roles(false).go_button
    );
}

#[test]
fn a_selected_title_reaches_the_sidebar_floor_on_a_black_to_white_gradient() {
    let stop = |v: f64, x: f64| ThemeStop {
        color: ThemeColor::new(v, v, v, 1.0),
        x,
        y: x,
    };
    for translucency in [0.0, 0.5, 1.0] {
        for dark in [true, false] {
            for adaptive in [!dark, false] {
                let look = Arc::new(ProfileTheme {
                    look: ThemeLook {
                        stops: vec![stop(0.0, 0.2), stop(1.0, 0.8)],
                        intensity: 1.0,
                        grain: 0.0,
                        texture: ThemeTexture::Grain,
                        translucency,
                        angle: None,
                    },
                    mode: if dark {
                        ThemeMode::Dark
                    } else {
                        ThemeMode::Light
                    },
                    dark: None,
                });
                let theme = Theme::for_profile(
                    ProfileColor::Neutral,
                    Some(&look),
                    dark,
                    LookSource::Own,
                    adaptive,
                );
                let worst = theme
                    .window_tint
                    .map(|tint| {
                        theme
                            .row_selected_text
                            .contrast_ratio(theme.roles.tab_selected.over(tint))
                    })
                    .into_iter()
                    .fold(f32::INFINITY, f32::min);
                assert!(
                    worst >= 4.5,
                    "translucency {translucency} dark {dark} adaptive {adaptive}: {worst}"
                );
            }
        }
    }
}
