pub const SETTING_ALIASES: &[(&str, &str)] = &[
    ("profiles.searchControlled", "general.searchControlled"),
    ("profiles.searchEngine", "general.searchEngine"),
    ("profiles.otherEngines", "general.otherEngines"),
    ("profiles.siteSearch", "general.siteSearch"),
    ("profiles.suggestWhileTyping", "general.suggestWhileTyping"),
    (
        "profiles.showSelectionSearch",
        "general.showSelectionSearch",
    ),
    (
        "tabs.hideToolbarWhileScrolling",
        "appearance.hideToolbarWhileScrolling",
    ),
    ("advanced.showFullUrl", "appearance.showFullUrl"),
    ("plugins.commandLine", "plugins.cli"),
    ("appearance.ctrlTab", "tabs.ctrlTab"),
    ("appearance.tabSwitcherView", "tabs.tabSwitcherView"),
    ("appearance.afterClosingTab", "tabs.afterClosingTab"),
];

pub fn resolve_id(id: &str) -> &str {
    SETTING_ALIASES
        .iter()
        .find(|(from, _)| *from == id)
        .map_or(id, |(_, to)| *to)
}
