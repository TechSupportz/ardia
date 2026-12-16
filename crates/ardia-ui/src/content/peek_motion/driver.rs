use std::time::Instant;

use ardia_state::TabId;

use super::{
    CardWarp, PeekFrame, PeekMotion, PeekOutcome, PeekPhase, PinchResult, StageInput,
    stage_geometry,
};
use crate::sidebar::motion_clock;

pub struct PeekDriver {
    pub(super) epoch: Instant,
    motion: PeekMotion,
    tab: Option<TabId>,
    unshown: Option<TabId>,
    to_tab: bool,
    pinch_total: f64,
    pinching: bool,
    frame: Option<PeekFrame>,
    warp: Option<CardWarp>,
}

impl Default for PeekDriver {
    fn default() -> Self {
        PeekDriver {
            epoch: motion_clock::now(),
            motion: PeekMotion::default(),
            tab: None,
            unshown: None,
            to_tab: false,
            pinch_total: 0.0,
            pinching: false,
            frame: None,
            warp: None,
        }
    }
}

pub struct DriveInput<'a> {
    pub peek: Option<&'a TabId>,
    pub hidden_peek: Option<&'a TabId>,
    pub ready: bool,
    pub reduce: bool,
    pub warp: bool,
    pub stage: Option<StageInput>,
}

impl PeekDriver {
    pub fn secs(&self, now: Instant) -> f64 {
        now.saturating_duration_since(self.epoch).as_secs_f64()
    }

    pub fn motion(&self) -> &PeekMotion {
        &self.motion
    }

    pub fn tab(&self) -> Option<&TabId> {
        self.tab.as_ref()
    }

    pub fn to_tab(&self) -> bool {
        self.to_tab
    }

    pub fn toolbar_blend(&self) -> f32 {
        self.motion.toolbar_blend()
    }

    pub fn frame(&self) -> Option<PeekFrame> {
        self.frame
    }

    pub fn card_warp(&self) -> Option<&CardWarp> {
        self.warp.as_ref()
    }

    pub fn settle_entrance(&mut self, now: Instant) -> bool {
        let t = self.secs(now);
        let settled = self.motion.settle_entrance(t);
        if settled {
            self.show(t);
        }
        settled
    }

    fn show(&mut self, t: f64) {
        if self.motion.geometry().is_none() {
            self.frame = None;
            self.warp = None;
            return;
        }
        let (frame, warp) = self.motion.shown(t);
        self.motion.commit(frame, warp.as_ref(), t);
        self.frame = Some(frame);
        self.warp = warp;
    }

    pub fn claims_pinch(&self) -> bool {
        self.pinching
    }

    pub fn owns(&self, tab: &TabId) -> bool {
        self.tab.as_ref() == Some(tab) && self.motion.phase != PeekPhase::Finished
    }

    pub fn drive(&mut self, input: DriveInput<'_>, now: Instant) -> Option<PeekOutcome> {
        let t = self.secs(now);
        self.motion.reduce = input.reduce;
        if self.motion.can_warp && !input.warp {
            self.motion.fall_back(t);
        }
        self.motion.can_warp = input.warp;
        if let Some(hidden) = input.hidden_peek
            && self.tab.as_ref() != Some(hidden)
        {
            self.unshown = Some(hidden.clone());
        }
        let Some(peek) = input.peek else {
            if input.hidden_peek.is_none() {
                self.tab = None;
                self.unshown = None;
                self.to_tab = false;
                self.frame = None;
                self.pinching = false;
                self.motion = PeekMotion {
                    reduce: input.reduce,
                    can_warp: self.motion.can_warp,
                    ..PeekMotion::default()
                };
            }
            self.frame = None;
            self.warp = None;
            return None;
        };
        if self.tab.as_ref() != Some(peek) {
            let animated = self.unshown.as_ref() != Some(peek);
            self.tab = Some(peek.clone());
            self.unshown = None;
            self.to_tab = false;
            self.pinching = false;
            self.motion.begin(t, animated);
        }
        if let Some(mut stage) = input.stage {
            stage.at_tab_size |= self.to_tab;
            self.motion.set_geometry(stage_geometry(stage), t);
        }
        if input.ready {
            self.motion.mark_ready(t);
        }
        self.motion.advance(t);
        self.show(t);
        self.motion.take_outcome()
    }

    pub fn take_outcome(&mut self) -> Option<PeekOutcome> {
        self.motion.take_outcome()
    }

    pub fn close(&mut self, now: Instant) -> bool {
        let t = self.secs(now);
        self.motion.advance_to_input(t);
        self.motion.close(t)
    }

    pub fn promote(&mut self, now: Instant) -> bool {
        let t = self.secs(now);
        self.motion.advance_to_input(t);
        let started = self.motion.promote(t);
        if started {
            self.to_tab = true;
        }
        started
    }

    pub fn pinch(
        &mut self,
        phase: gpui::TouchPhase,
        delta: f32,
        at: [f32; 2],
        now: Instant,
    ) -> Option<PinchResult> {
        let t = self.secs(now);
        if phase == gpui::TouchPhase::Started {
            let over_card = match &self.warp {
                Some(warp) => warp.contains(at),
                None => self
                    .frame
                    .zip(self.motion.geometry().copied())
                    .is_some_and(|(f, g)| f.shown_card(&g).contains(at[0], at[1])),
            };
            self.pinching =
                over_card && !self.motion.terminal() && self.motion.phase != PeekPhase::Waiting;
            self.pinch_total = 0.0;
        }
        if !self.pinching {
            return None;
        }
        if delta.is_finite() {
            self.pinch_total += f64::from(delta);
        }
        self.motion.advance_to_input(t);
        match phase {
            gpui::TouchPhase::Started => {
                if !self.motion.gesture_began(t) {
                    self.pinching = false;
                    return None;
                }
                self.motion.gesture_changed(self.pinch_total, t);
                None
            }
            gpui::TouchPhase::Moved => {
                self.motion.gesture_changed(self.pinch_total, t);
                None
            }
            gpui::TouchPhase::Ended | gpui::TouchPhase::Cancelled => {
                self.pinching = false;
                let cancelled = phase == gpui::TouchPhase::Cancelled;
                let result = self.motion.gesture_ended(self.pinch_total, cancelled, t);
                match result {
                    PinchResult::Open => {
                        self.to_tab = true;
                        ardia_telemetry::counts::count("peek_pinch_opens");
                    }
                    PinchResult::Close => ardia_telemetry::counts::count("peek_pinch_closes"),
                    PinchResult::Stay => {}
                }
                Some(result)
            }
        }
    }
}
