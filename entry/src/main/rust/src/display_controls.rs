use hbb_common::message_proto::{
    DisplayInfo, DisplayResolution, Message, MessageQuery, Misc, Resolution, SupportedResolutions, ToggleVirtualDisplay,
};
use serde::Serialize;
use std::time::{Duration, Instant};

pub const MAX_DISPLAYS: usize = 128;
const RESIZE_TIMEOUT: Duration = Duration::from_secs(12);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub struct Mode {
    pub width: i32,
    pub height: i32,
}

impl Mode {
    fn valid(self) -> bool {
        (1..=32768).contains(&self.width) && (1..=32768).contains(&self.height)
    }
}

#[derive(Default)]
struct Display {
    name: String,
    scale: f64,
    modes: Vec<Mode>,
    mode_query_sent: bool,
}

struct Resize {
    display: i32,
    target: Mode,
    started: Instant,
}

#[derive(Default)]
enum VirtualBackend {
    #[default]
    None,
    Amyuni(u32),
    RustDesk(Vec<i32>),
}

impl VirtualBackend {
    fn advertised(additions: &str) -> Self {
        let Ok(value) = serde_json::from_str::<serde_json::Value>(additions) else { return Self::None; };
        if value.get("is_installed").and_then(|v| v.as_bool()) == Some(false) {
            return Self::None;
        }
        match value.get("idd_impl").and_then(|v| v.as_str()) {
            Some("amyuni_idd") => Self::Amyuni(value.get("amyuni_virtual_displays")
                .and_then(|v| v.as_u64()).unwrap_or(0).min(128) as u32),
            Some("rustdesk_idd") => {
                let used = value.get("rustdesk_virtual_displays").and_then(|v| v.as_array())
                    .into_iter().flatten().filter_map(|v| v.as_i64()).filter(|i| (0..=4).contains(i))
                    .map(|i| i as i32).collect();
                Self::RustDesk(used)
            }
            _ => Self::None,
        }
    }

    fn add_index(&self) -> Option<i32> {
        match self {
            Self::None => None,
            Self::Amyuni(_) => Some(0), // This driver treats the index as a don't-care.
            Self::RustDesk(used) => (1..5).find(|index| !used.contains(index)), // index 0 is reserved for headless.
        }
    }

    fn count(&self) -> u32 {
        match self {
            Self::None => 0,
            Self::Amyuni(count) => *count,
            Self::RustDesk(used) => (0..5).filter(|i| used.contains(i)).count() as u32,
        }
    }
}

#[derive(Default)]
pub struct DisplayControls {
    session: u64,
    authenticated: bool,
    keyboard: Option<bool>,
    windows: bool,
    displays: Vec<Display>,
    virtual_backend: VirtualBackend,
    virtual_error: u32,
    pending: Option<Resize>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    display: i32,
    modes: Vec<Mode>,
    active_mode: Mode,
    display_count: usize,
    virtual_available: bool,
    virtual_count: u32,
    virtual_error: u32,
    resizing: bool,
}

impl DisplayControls {
    fn scope(&mut self, session: u64) {
        if self.session != session {
            *self = Self { session, ..Self::default() };
        }
    }

    pub fn permission(&mut self, session: u64, enabled: bool) {
        self.scope(session);
        self.keyboard = Some(enabled);
    }

    pub fn authenticate(&mut self, session: u64, windows: bool, displays: &[DisplayInfo],
                        current: i32, resolutions: Option<&SupportedResolutions>, additions: &str) {
        self.scope(session);
        self.authenticated = true;
        self.windows = windows;
        self.update_topology(session, displays, additions);
        self.update_modes(session, current, resolutions);
    }

    pub fn is_authenticated(&self, session: u64) -> bool {
        self.session == session && self.authenticated
    }

    fn can_control(&self, session: u64) -> bool {
        self.is_authenticated(session) && self.keyboard != Some(false)
    }

    pub fn update_topology(&mut self, session: u64, displays: &[DisplayInfo], additions: &str) {
        if !self.is_authenticated(session) { return; }
        let old_virtual_count = self.virtual_backend.count();
        if self.windows && !additions.is_empty() {
            self.virtual_backend = VirtualBackend::advertised(additions);
        }
        let replaced_in_place = self.displays.len() == displays.len() &&
            old_virtual_count != self.virtual_backend.count();
        // A stock PeerInfo refresh has no resolution list and current_display=0.
        // Windows can reuse the device name when an IDD replaces a placeholder.
        let mut previous = std::mem::take(&mut self.displays).into_iter();
        self.displays = displays.iter().take(MAX_DISPLAYS).map(|peer| {
            let old = previous.next().filter(|old| !replaced_in_place && !peer.name.is_empty() && old.name == peer.name)
                .unwrap_or_default();
            let scale = if (1.0..=8.0).contains(&peer.scale) { peer.scale } else { 1.0 };
            Display { name: peer.name.clone(), scale, ..old }
        }).collect();
    }

    pub fn update_modes(&mut self, session: u64, display: i32, resolutions: Option<&SupportedResolutions>) {
        if !self.is_authenticated(session) || display < 0 { return; }
        let (Some(display), Some(resolutions)) = (self.displays.get_mut(display as usize), resolutions) else { return; };
        let mut modes: Vec<_> = resolutions.resolutions.iter().take(512)
            .map(|r| Mode { width: r.width, height: r.height }).filter(|mode| mode.valid()).collect();
        modes.sort_unstable_by_key(|m| (std::cmp::Reverse(i64::from(m.width) * i64::from(m.height)), m.width, m.height));
        modes.dedup();
        display.modes = modes;
        display.mode_query_sent = true;
    }

    pub fn take_mode_query(&mut self, session: u64, display: i32) -> bool {
        if !self.can_control(session) { return false; }
        let Some(display) = self.displays.get_mut(display as usize) else { return false; };
        if display.name.is_empty() || display.mode_query_sent { return false; }
        display.mode_query_sent = true;
        true
    }

    fn logical_mode(&self, display: i32, size: Mode) -> Mode {
        let scale = self.displays.get(display as usize).map_or(1.0, |d| d.scale);
        Mode { width: (f64::from(size.width) / scale).round() as i32,
            height: (f64::from(size.height) / scale).round() as i32 }
    }

    pub fn snapshot(&self, session: u64, display: i32, size: Mode, now: Instant) -> Snapshot {
        let allowed = self.can_control(session);
        Snapshot {
            display,
            modes: if allowed { self.displays.get(display as usize).map_or_else(Vec::new, |d| d.modes.clone()) }
                   else { Vec::new() },
            active_mode: self.logical_mode(display, size),
            display_count: if self.is_authenticated(session) { self.displays.len() } else { 0 },
            virtual_available: self.add_index(session).is_some(),
            virtual_count: if allowed { self.virtual_backend.count() } else { 0 },
            virtual_error: if self.is_authenticated(session) { self.virtual_error } else { 0 },
            resizing: self.resizing(session, now),
        }
    }

    pub fn add_index(&self, session: u64) -> Option<i32> {
        if !self.can_control(session) || !self.windows { return None; }
        self.virtual_backend.add_index()
    }

    pub fn note_virtual_error(&mut self, session: u64) {
        if self.is_authenticated(session) {
            self.virtual_error = self.virtual_error.wrapping_add(1);
        }
    }

    pub fn resizing(&self, session: u64, now: Instant) -> bool {
        self.is_authenticated(session) && self.pending.as_ref().is_some_and(|p|
            now.saturating_duration_since(p.started) < RESIZE_TIMEOUT)
    }

    pub fn begin_resize(&mut self, session: u64, display: i32, target: Mode, now: Instant) -> bool {
        if !self.can_control(session) || self.resizing(session, now) ||
            !self.displays.get(display as usize).is_some_and(|d| d.modes.contains(&target)) {
            return false;
        }
        self.pending = Some(Resize { display, target, started: now });
        true
    }

    pub fn cancel_resize(&mut self) {
        self.pending = None;
    }

    pub fn confirm_resize(&mut self, session: u64, display: i32, reported: Mode, frame: Mode, now: Instant) -> bool {
        if !self.resizing(session, now) || !reported.valid() || frame != reported { return false; }
        let Some(pending) = self.pending.as_ref() else { return false; };
        if pending.display != display ||
            (pending.target != reported && pending.target != self.logical_mode(display, reported)) { return false; }
        self.cancel_resize();
        true
    }
}

pub fn resize_message(display: i32, target: Mode, addressed: bool) -> Message {
    let resolution = Resolution { width: target.width, height: target.height, ..Default::default() };
    let mut misc = Misc::new();
    if addressed {
        misc.set_change_display_resolution(DisplayResolution {
            display, resolution: Some(resolution).into(), ..Default::default()
        });
    } else {
        misc.set_change_resolution(resolution);
    }
    let mut message = Message::new();
    message.set_misc(misc);
    message
}

pub fn add_virtual_display_message(index: i32) -> Message {
    let mut misc = Misc::new();
    misc.set_toggle_virtual_display(ToggleVirtualDisplay { display: index, on: true, ..Default::default() });
    let mut message = Message::new();
    message.set_misc(misc);
    message
}

pub fn mode_query_message(display: i32) -> Message {
    let mut misc = Misc::new();
    misc.set_message_query(MessageQuery { switch_display: display, ..Default::default() });
    let mut message = Message::new();
    message.set_misc(misc);
    message
}

pub fn is_button_release(mask: i32) -> bool {
    mask & 7 == 2
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::message_proto::{message, misc};

    const FHD: Mode = Mode { width: 1920, height: 1080 };
    const HD: Mode = Mode { width: 1280, height: 720 };
    fn monitor(name: &str, scale: f64) -> DisplayInfo {
        DisplayInfo { name: name.to_owned(), scale, ..Default::default() }
    }
    fn list(modes: &[Mode]) -> SupportedResolutions {
        SupportedResolutions {
            resolutions: modes.iter().map(|m| Resolution { width: m.width, height: m.height, ..Default::default() }).collect(),
            ..Default::default()
        }
    }

    #[test]
    fn only_current_session_and_advertised_modes_may_resize() {
        let mut state = DisplayControls::default();
        let now = Instant::now();
        state.authenticate(7, false, &[monitor("a", 1.0), monitor("b", 1.0)],
            1, Some(&list(&[HD, FHD, HD, Mode { width: 0, height: 0 }])), "");
        assert_eq!(state.snapshot(7, 1, HD, now).modes, [FHD, HD]);
        assert!(!state.begin_resize(8, 1, FHD, now));
        assert!(!state.begin_resize(7, 0, FHD, now));
        state.permission(7, false);
        assert!(!state.begin_resize(7, 1, FHD, now));
        state.permission(7, true);
        assert!(state.begin_resize(7, 1, FHD, now));
        assert!(!state.begin_resize(7, 1, HD, now));
    }

    #[test]
    fn confirmation_needs_matching_remote_geometry_and_a_matching_decoded_frame() {
        let mut state = DisplayControls::default();
        let now = Instant::now();
        state.authenticate(1, false, &[monitor("mac", 2.0)], 0, Some(&list(&[FHD])), "");
        assert!(state.begin_resize(1, 0, FHD, now));
        let hidpi = Mode { width: 3840, height: 2160 };
        assert!(!state.confirm_resize(1, 0, hidpi, HD, now));
        assert!(!state.confirm_resize(1, 1, hidpi, hidpi, now));
        assert!(!state.confirm_resize(2, 0, hidpi, hidpi, now));
        assert!(state.confirm_resize(1, 0, hidpi, hidpi, now));
        assert!(!state.resizing(1, now));
        assert!(state.begin_resize(1, 0, FHD, now));
        assert!(!state.resizing(1, now + RESIZE_TIMEOUT));
    }

    #[test]
    fn topology_binds_modes_and_virtual_driver_to_the_authenticated_peer() {
        let mut state = DisplayControls::default();
        let now = Instant::now();
        state.permission(9, false);
        state.authenticate(9, true, &[monitor("physical", 1.0)], 0, Some(&list(&[HD])),
            r#"{"is_installed":true,"idd_impl":"rustdesk_idd","rustdesk_virtual_displays":[1,3]}"#);
        assert_eq!(state.add_index(9), None);
        state.permission(9, true);
        assert_eq!(state.add_index(9), Some(2));
        assert_eq!(state.add_index(8), None);
        state.update_topology(9, &[monitor("physical", 1.0), monitor("virtual", 1.0)],
            r#"{"idd_impl":"rustdesk_idd","rustdesk_virtual_displays":[1,2,3]}"#);
        assert_eq!(state.snapshot(9, 0, HD, now).modes, [HD]);
        assert_eq!(state.snapshot(9, 1, HD, now).display_count, 2);
        assert_eq!(state.snapshot(9, 1, HD, now).virtual_count, 3);
        assert!(state.snapshot(9, 1, HD, now).modes.is_empty());
        state.update_topology(9, &[monitor("physical", 1.0), monitor("virtual", 1.0)],
            r#"{"idd_impl":"rustdesk_idd","rustdesk_virtual_displays":[1,2,3,4]}"#);
        assert!(state.snapshot(9, 0, HD, now).modes.is_empty());
        assert!(state.take_mode_query(9, 0));
        state.update_topology(9, &[monitor("virtual", 1.0)], "{}");
        assert_eq!(state.add_index(9), None);
        assert!(state.snapshot(9, 0, HD, now).modes.is_empty());
        assert!(state.take_mode_query(9, 0));
        state.update_topology(9, &[monitor("virtual", 1.0)], "{}");
        assert!(!state.take_mode_query(9, 0), "do not send a query for every topology refresh");
        state.authenticate(10, false, &[monitor("linux", 1.0)], 0, None, r#"{"idd_impl":"amyuni_idd"}"#);
        assert_eq!(state.add_index(10), None);
        state.authenticate(11, true, &[monitor("windows", 1.0)], 0, None,
            r#"{"is_installed":false,"idd_impl":"amyuni_idd"}"#);
        assert_eq!(state.add_index(11), None);
    }

    #[test]
    fn wire_uses_the_stock_addressed_and_legacy_messages_only() {
        let Some(message::Union::Misc(modern)) = resize_message(2, FHD, true).union else { panic!() };
        let Some(misc::Union::ChangeDisplayResolution(change)) = modern.union else { panic!() };
        assert_eq!(change.display, 2);
        assert_eq!(change.resolution.as_ref().unwrap().width, FHD.width);
        let Some(message::Union::Misc(legacy)) = resize_message(0, HD, false).union else { panic!() };
        let Some(misc::Union::ChangeResolution(change)) = legacy.union else { panic!() };
        assert_eq!(change.height, HD.height);
        let Some(message::Union::Misc(add)) = add_virtual_display_message(2).union else { panic!() };
        let Some(misc::Union::ToggleVirtualDisplay(add)) = add.union else { panic!() };
        assert!(add.on && add.display == 2);
        assert!(is_button_release(10) && is_button_release(18) && is_button_release(34));
        assert!(!is_button_release(0) && !is_button_release(9) && !is_button_release(3));
    }
}
