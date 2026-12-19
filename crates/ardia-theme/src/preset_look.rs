use std::sync::{Arc, OnceLock};

use crate::color::RgbaColor;
use crate::profile_theme::{
    ProfileTheme, Theme, ThemeColor, ThemeLook, ThemeMode, ThemeStop, ThemeTexture, pad_position,
};
use crate::tokens::ProfileColor;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PresetLook {
    pub intensity: f64,
    pub grain: f64,
    pub translucency: f64,
}

pub const PRESET_LOOK: PresetLook = PresetLook {
    intensity: 0.15,
    grain: 0.15,
    translucency: 1.0,
};
pub const PRESET_DARK_KEEP: f64 = 0.8;

const SAME_VALUE: f64 = 1e-9;
const SAME_COLOUR: f64 = 0.002;
const SAME_ANGLE: f64 = 0.5;

fn one_stop_look(color: ThemeColor) -> ThemeLook {
    let (x, y) = pad_position(color);
    ThemeLook {
        stops: vec![ThemeStop { color, x, y }],
        intensity: PRESET_LOOK.intensity,
        grain: PRESET_LOOK.grain,
        texture: ThemeTexture::Grain,
        translucency: PRESET_LOOK.translucency,
        angle: None,
    }
}

pub fn preset_starting_theme(swatch: RgbaColor) -> ProfileTheme {
    let color = ThemeColor::from_rgba(swatch);
    let dark_color = ThemeColor {
        r: color.r * PRESET_DARK_KEEP,
        g: color.g * PRESET_DARK_KEEP,
        b: color.b * PRESET_DARK_KEEP,
        ..color
    };
    ProfileTheme {
        look: one_stop_look(color),
        mode: ThemeMode::Auto,
        dark: Some(one_stop_look(dark_color)),
    }
}

pub fn preset_look(color: ProfileColor) -> &'static Arc<ProfileTheme> {
    static LOOKS: OnceLock<Vec<Arc<ProfileTheme>>> = OnceLock::new();
    let looks = LOOKS.get_or_init(|| {
        ProfileColor::ALL
            .iter()
            .map(|c| Arc::new(preset_starting_theme(c.spec().swatch)))
            .collect()
    });
    let index = ProfileColor::ALL
        .iter()
        .position(|c| *c == color)
        .unwrap_or_default();
    &looks[index]
}

impl Theme {
    pub fn shows_saved_theme(&self) -> bool {
        match (&self.custom, self.family.preset()) {
            (Some(custom), Some(color)) => !Arc::ptr_eq(custom, preset_look(color)),
            (custom, _) => custom.is_some(),
        }
    }
}

fn near(a: f64, b: f64, within: f64) -> bool {
    (a - b).abs() <= within
}

pub fn same_look(a: &ThemeLook, b: &ThemeLook) -> bool {
    a.texture == b.texture
        && a.stops.len() == b.stops.len()
        && near(a.intensity, b.intensity, SAME_VALUE)
        && near(a.grain, b.grain, SAME_VALUE)
        && near(a.translucency, b.translucency, SAME_VALUE)
        && near(a.angle(), b.angle(), SAME_ANGLE)
        && a.stops.iter().zip(&b.stops).all(|(s, o)| {
            near(s.x, o.x, SAME_VALUE)
                && near(s.y, o.y, SAME_VALUE)
                && near(s.color.r, o.color.r, SAME_COLOUR)
                && near(s.color.g, o.color.g, SAME_COLOUR)
                && near(s.color.b, o.color.b, SAME_COLOUR)
                && near(s.color.a, o.color.a, SAME_COLOUR)
        })
}

pub fn same_theme(a: &ProfileTheme, b: &ProfileTheme) -> bool {
    a.mode == b.mode
        && same_look(&a.look, &b.look)
        && match (&a.dark, &b.dark) {
            (None, None) => true,
            (Some(a), Some(b)) => same_look(a, b),
            _ => false,
        }
}

pub fn is_untouched(theme: &ProfileTheme, start: &ProfileTheme) -> bool {
    if same_theme(theme, start) {
        return true;
    }
    if theme.dark.is_some() || start.dark.is_none() {
        return false;
    }
    same_theme(theme, &start.resolved(false)) || same_theme(theme, &start.resolved(true))
}

pub fn with_edited_half(
    theme: &ProfileTheme,
    edits_dark: bool,
    edited: ProfileTheme,
) -> ProfileTheme {
    let Some(dark) = &theme.dark else {
        return edited;
    };
    if edits_dark {
        ProfileTheme {
            look: theme.look.clone(),
            mode: edited.mode,
            dark: Some(edited.look),
        }
    } else {
        ProfileTheme {
            look: edited.look,
            mode: edited.mode,
            dark: Some(dark.clone()),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct PresetDraft {
    pub original: ProfileTheme,
    pub look: ProfileTheme,
    pub edits_dark: bool,
}

impl PresetDraft {
    pub fn new(
        stored: Option<&ProfileTheme>,
        original: ProfileTheme,
        app_dark: bool,
        source: crate::profile_theme::LookSource,
    ) -> Self {
        let look = stored.cloned().unwrap_or_else(|| original.clone());
        let edits_dark = look.requested_dark(app_dark, source);
        PresetDraft {
            original,
            look,
            edits_dark,
        }
    }

    pub fn editing_dark(&self) -> Option<bool> {
        self.look.dark.as_ref().map(|_| self.edits_dark)
    }

    pub fn editing(&self) -> ProfileTheme {
        if self.look.dark.is_some() {
            self.look.resolved(self.edits_dark)
        } else {
            self.look.clone()
        }
    }

    pub fn start(&self) -> ProfileTheme {
        if self.original.dark.is_some() {
            self.original.resolved(self.edits_dark)
        } else {
            self.original.clone()
        }
    }

    pub fn whole(&self, edited: ProfileTheme) -> ProfileTheme {
        with_edited_half(&self.look, self.edits_dark, edited)
    }

    pub fn kept(&self, edited: ProfileTheme) -> Option<ProfileTheme> {
        let whole = self.whole(edited);
        (!same_theme(&whole, &self.original)).then_some(whole)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::profile_theme::LookSource;

    fn rgb(theme: &ProfileTheme, dark: bool) -> [f64; 3] {
        theme.resolved(dark).look.stops[0].color.rgb()
    }

    #[test]
    fn a_preset_opens_as_one_stop_of_its_swatch_with_the_arc_import_look() {
        for color in ProfileColor::ALL {
            let start = preset_starting_theme(color.spec().swatch);
            assert_eq!(start.look.stops.len(), 1);
            assert_eq!(
                (
                    start.look.intensity,
                    start.look.grain,
                    start.look.translucency
                ),
                (0.15, 0.15, 1.0)
            );
            assert_eq!(start.look.texture, ThemeTexture::Grain);
            assert_eq!(start.mode, ThemeMode::Auto);
            assert_eq!(start.look.angle, None);
            assert_eq!(
                start.look.stops[0].color.to_rgba().to_hex_rgb(),
                color.spec().swatch.to_hex_rgb(),
                "{color:?}"
            );
        }
    }

    #[test]
    fn a_presets_dark_look_scales_its_swatch_to_80_percent_and_either_start_counts_as_untouched() {
        for color in ProfileColor::ALL {
            let start = preset_starting_theme(color.spec().swatch);
            let (light, dark) = (rgb(&start, false), rgb(&start, true));
            for c in 0..3 {
                assert!(
                    (dark[c] - light[c] * PRESET_DARK_KEEP).abs() < 1e-9,
                    "{color:?}"
                );
            }
            assert!(
                is_untouched(&start.resolved(true), &start),
                "{color:?} dark"
            );
            assert!(
                is_untouched(&start.resolved(false), &start),
                "{color:?} light"
            );
            let dark_start = start.resolved(true);
            let stop = &dark_start.look.stops[0];
            let round_trip = ProfileTheme {
                look: dark_start.look.with_stop_at(0, stop.x, stop.y),
                ..dark_start.clone()
            };
            assert!(
                is_untouched(&round_trip, &dark_start),
                "{color:?}: pad round trip"
            );
        }
    }

    #[test]
    fn editing_one_half_of_a_light_and_dark_pair_keeps_the_other_half() {
        for color in ProfileColor::ALL {
            let start = preset_starting_theme(color.spec().swatch);
            assert!(start.dark.is_some());
            let mut dark_half = start.resolved(true);
            dark_half.look.intensity = 0.4;
            let dark_edit = with_edited_half(&start, true, dark_half);
            assert_eq!(
                dark_edit.resolved(false),
                start.resolved(false),
                "{color:?}"
            );
            assert_eq!(dark_edit.resolved(true).look.intensity, 0.4);
            let mut light_half = start.resolved(false);
            light_half.look.grain = 0.5;
            let light_edit = with_edited_half(&start, false, light_half);
            assert_eq!(light_edit.dark, start.dark, "{color:?}");
            assert_eq!(light_edit.look.grain, 0.5);
            for dark in [true, false] {
                assert!(
                    same_theme(
                        &with_edited_half(&start, dark, start.resolved(dark)),
                        &start
                    ),
                    "{color:?}: dragged back in {dark} is untouched"
                );
            }
        }
        let mut flat = preset_starting_theme(ProfileColor::Green.spec().swatch);
        flat.dark = None;
        let mut edited = flat.clone();
        edited.look.intensity = 0.3;
        assert_eq!(with_edited_half(&flat, true, edited.clone()), edited);
    }

    #[test]
    fn a_draft_edits_the_half_the_window_shows_and_drops_back_to_the_preset() {
        let original = preset_starting_theme(ProfileColor::Blue.spec().swatch);
        for app_dark in [true, false] {
            let draft = PresetDraft::new(None, original.clone(), app_dark, LookSource::App);
            assert_eq!(draft.editing(), original.resolved(app_dark));
            assert_eq!(draft.start(), original.resolved(app_dark));
            assert_eq!(draft.kept(draft.editing()), None);
            let mut moved = draft.editing();
            moved.look.intensity = 0.5;
            let kept = draft.kept(moved).expect("an edit is kept");
            assert_eq!(kept.resolved(!app_dark), original.resolved(!app_dark));
            assert_eq!(kept.resolved(app_dark).look.intensity, 0.5);
        }
    }

    #[test]
    fn preset_looks_are_built_once_per_colour() {
        for color in ProfileColor::ALL {
            assert!(Arc::ptr_eq(preset_look(color), preset_look(color)));
            assert_eq!(
                **preset_look(color),
                preset_starting_theme(color.spec().swatch)
            );
        }
    }
}
