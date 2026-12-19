use super::Settings;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OnLaunch {
    KeepWindowsAndTabs,
    KeepTabsUnloaded,
    StartFresh,
}

impl Settings {
    pub const fn on_launch(&self) -> OnLaunch {
        match (self.restore_session, self.restore_tabs_unloaded) {
            (false, _) => OnLaunch::StartFresh,
            (true, true) => OnLaunch::KeepTabsUnloaded,
            (true, false) => OnLaunch::KeepWindowsAndTabs,
        }
    }
}
