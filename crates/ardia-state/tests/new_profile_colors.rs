mod common;

use ardia_state::actions::{Action, ProfilePatch};
use ardia_theme::ProfileColor;
use common::World;

fn create(w: &mut World, name: &str) -> ProfileColor {
    let id = w
        .act(Action::CreateProfile {
            name: name.into(),
            color: None,
            icon: None,
        })
        .profile
        .expect("a profile");
    w.state
        .profile(id.as_str())
        .expect("created")
        .color
        .preset()
}

#[test]
fn a_new_profile_without_a_colour_never_repeats_one_in_use() {
    let mut w = World::new();
    w.open();
    let first = w.state.profile_order[0].clone();
    assert_eq!(
        w.state.profile(first.as_str()).unwrap().color.preset(),
        ProfileColor::Green
    );
    let mut seen = vec![ProfileColor::Green];
    for name in ["Work", "School", "Side"] {
        let color = create(&mut w, name);
        assert!(!seen.contains(&color), "{name}: {color:?} repeats {seen:?}");
        seen.push(color);
    }
}

#[test]
fn an_upgraded_plum_personal_profile_does_not_hand_plum_to_the_next_profile() {
    let mut w = World::new();
    w.open();
    let first = w.state.profile_order[0].clone();
    w.act(Action::UpdateProfile {
        profile: first,
        patch: ProfilePatch {
            color: Some(ProfileColor::Plum),
            ..ProfilePatch::default()
        },
    });
    assert_ne!(create(&mut w, "Work"), ProfileColor::Plum);
}

#[test]
fn green_is_offered_before_a_colour_repeats() {
    let mut w = World::new();
    w.open();
    let first = w.state.profile_order[0].clone();
    w.act(Action::UpdateProfile {
        profile: first,
        patch: ProfilePatch {
            color: Some(ProfileColor::Neutral),
            ..ProfilePatch::default()
        },
    });
    for color in ProfileColor::NEW_PROFILE_CYCLE {
        w.act(Action::CreateProfile {
            name: color.key().into(),
            color: Some(color),
            icon: None,
        });
    }
    assert_eq!(create(&mut w, "Ninth"), ProfileColor::Green);
}

#[test]
fn neutral_is_offered_once_every_other_colour_is_in_use() {
    let mut w = World::new();
    w.open();
    let mut seen = vec![ProfileColor::Green];
    for index in 0..ProfileColor::NEW_PROFILE_CYCLE.len() {
        seen.push(create(&mut w, &format!("Profile {index}")));
    }
    assert_eq!(create(&mut w, "Ninth"), ProfileColor::Neutral, "{seen:?}");
}
