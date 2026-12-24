//! Input scope is chosen by the local UI, never by the network peer.
//! The native sink additionally checks the grant, display and local window.
use hbb_common::{
    message_proto::{key_event, ControlKey, KeyEvent, KeyboardMode, MouseEvent},
    tokio::sync::watch,
};
use std::{
    collections::VecDeque,
    sync::{
        atomic::{AtomicBool, Ordering},
        Mutex,
    },
};

pub(crate) type Sink = extern "C" fn(i32, i32, i32, i32) -> bool;
const STOP: i32 = 0;
const MOVE: i32 = 1;
const BUTTON_DOWN: i32 = 2;
const BUTTON_UP: i32 = 3;
const WHEEL: i32 = 4;
const KEY_DOWN: i32 = 5;
const KEY_UP: i32 = 6;
const RELEASE: i32 = 7;
// Only these two dedicated system actions, never an injected Ctrl/Alt/Meta key.
const CLIP: i32 = 8;
const COPY: i32 = 68;
const PASTE: i32 = 69;
const CAP: usize = 128;

#[derive(Clone, Copy)]
struct Dispatch(i32, i32, i32, i32, Option<(u64, std::time::Instant)>);

#[derive(Clone, Copy)]
pub(crate) struct Rect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}
impl Rect {
    fn valid(self) -> bool {
        self.left >= 0
            && self.top >= 0
            && self.right <= 1920
            && self.bottom <= 1920
            && self.right > self.left
            && self.bottom > self.top
            && self.right - self.left >= 16
            && self.bottom - self.top >= 16
    }
    fn point(self, x: i32, y: i32, scope: Scope) -> Option<(i32, i32)> {
        if x < self.left || x >= self.right || y < self.top || y >= self.bottom {
            return None;
        }
        // The full-screen path maps encoded pixels to native pixels only once,
        // without rounding through the test pad's 1000-unit coordinate space.
        if scope == Scope::Desktop {
            return Some((x, y));
        }
        Some((
            (x - self.left) * 1000 / (self.right - self.left),
            (y - self.top) * 1000 / (self.bottom - self.top),
        ))
    }
}

#[repr(C)]
#[derive(Default, Clone, Copy)]
pub(crate) struct PadSnapshot {
    pub enabled: i32,
    pub visible_pointer: i32,
    pub x: i32,
    pub y: i32,
    pub moves: i32,
    pub down: i32,
    pub up: i32,
    pub wheel: i32,
    pub key_down: i32,
    pub key_up: i32,
    pub buttons: i32,
    pub keys: i32,
    pub released_batches: i32,
    pub released_keys: i32,
    pub released_buttons: i32,
    pub stop_reason: i32,
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub(crate) enum Scope {
    #[default]
    Pad,
    Editor,
    Desktop,
}

#[derive(Default)]
struct Pad {
    rect: Option<Rect>,
    snapshot: PadSnapshot,
    keys: u128,
    // Keypad aliases share native digit slots, but only their own releases.
    keypad_keys: u128,
    physical_ctrl: u8,
    clip_held: u8,
    scope: Scope,
    sink: Option<Sink>,
    queue: VecDeque<Dispatch>,
    overflow: bool,
}

fn inc(n: &mut i32) {
    *n = n.saturating_add(1);
}

pub(crate) struct InputPad {
    pad: Mutex<Pad>,
    changed: watch::Sender<bool>,
    test_blackhole: AtomicBool,
}

impl Default for InputPad {
    fn default() -> Self {
        Self {
            pad: Mutex::new(Pad::default()),
            changed: watch::channel(false).0,
            test_blackhole: AtomicBool::new(false),
        }
    }
}

impl InputPad {
    pub(crate) fn subscribe(&self) -> watch::Receiver<bool> {
        self.changed.subscribe()
    }
    #[cfg(test)]
    pub(crate) fn enable(&self, rect: Rect, streaming: impl FnOnce() -> bool) -> bool {
        self.enable_with_sink(rect, None, streaming)
    }
    #[cfg(test)]
    pub(crate) fn enable_with_sink(
        &self,
        rect: Rect,
        sink: Option<Sink>,
        streaming: impl FnOnce() -> bool,
    ) -> bool {
        self.enable_mode(rect, sink, Scope::Pad, streaming)
    }
    pub(crate) fn enable_mode(
        &self,
        rect: Rect,
        sink: Option<Sink>,
        scope: Scope,
        streaming: impl FnOnce() -> bool,
    ) -> bool {
        let Ok(mut p) = self.pad.lock() else {
            return false;
        };
        if p.rect.is_some()
            || self.blackholed()
            || !rect.valid()
            || !streaming()
            || (scope == Scope::Desktop && (sink.is_none() || rect.left != 0 || rect.top != 0))
        {
            return false;
        }
        *p = Pad {
            rect: Some(rect),
            snapshot: PadSnapshot {
                enabled: 1,
                ..PadSnapshot::default()
            },
            sink,
            scope,
            ..Pad::default()
        };
        self.changed.send_replace(true);
        true
    }
    pub(crate) fn blackhole_for_test(&self) -> bool {
        // This is only called by a local test-window button via the bridge.
        if !self
            .pad
            .lock()
            .is_ok_and(|p| p.scope == Scope::Editor && p.rect.is_some())
        {
            return false;
        }
        !self.test_blackhole.swap(true, Ordering::SeqCst)
    }
    pub(crate) fn blackholed(&self) -> bool {
        self.test_blackhole.load(Ordering::SeqCst)
    }
    pub(crate) fn disable(&self, reason: i32) {
        let Ok(mut p) = self.pad.lock() else {
            return;
        };
        self.disable_locked(&mut p, reason);
    }
    fn disable_locked(&self, p: &mut Pad, reason: i32) {
        if p.rect.take().is_none() {
            return;
        }
        p.queue.clear();
        if let Some(sink) = p.sink.take() {
            // First close the OS gate and release items actually injected. Do not
            // replay buffered events, including downs, during session teardown.
            sink(STOP, 0, 0, 0);
        }
        p.release_all();
        p.snapshot.enabled = 0;
        p.snapshot.visible_pointer = 0;
        p.snapshot.stop_reason = reason;
        self.changed.send_replace(false);
    }
    #[cfg(test)]
    pub(crate) fn pump(&self) { self.pump_authorized(|| None); }

    pub(crate) fn pump_authorized(&self, clip: impl Fn() -> Option<(u64, bool)>) {
        let Ok(mut p) = self.pad.lock() else {
            return;
        };
        let Some(sink) = p.sink else {
            return;
        };
        for _ in 0..32 {
            let Some(dispatch @ Dispatch(kind, value, x, y, guard)) = p.queue.pop_front() else {
                break;
            };
            if kind == CLIP {
                let (Some((expected, queued)), Some((revision, ready))) = (guard, clip()) else { continue };
                if queued.elapsed() >= std::time::Duration::from_millis(300) { continue; }
                if value == PASTE {
                    if revision == 0 || expected != revision { continue; }
                    if !ready {
                        // A short barrier, never an async replay after a revoke.
                        p.queue.push_front(dispatch);
                        return;
                    }
                }
                if !sink(KEY_DOWN, value, x, y) || !sink(KEY_UP, value, x, y) {
                    self.disable_locked(&mut p, 56);
                    break;
                }
                continue;
            }
            if !sink(kind, value, x, y) {
                self.disable_locked(&mut p, 56);
                break;
            }
        }
    }
    pub(crate) fn snapshot(&self) -> PadSnapshot {
        self.pad.lock().map(|p| p.snapshot).unwrap_or_default()
    }
    pub(crate) fn mouse(&self, event: MouseEvent) {
        if let Ok(mut p) = self.pad.lock() {
            p.mouse(event);
            if p.overflow {
                self.disable_locked(&mut p, 57);
            }
        }
    }
    #[cfg(test)]
    pub(crate) fn key(&self, event: KeyEvent) { self.authorized_key(event, None); }

    pub(crate) fn authorized_key(&self, event: KeyEvent, clipboard: Option<u64>) {
        if let Ok(mut p) = self.pad.lock() {
            if !p.clipboard_key(&event, clipboard) { p.key(event); }
            if p.overflow {
                self.disable_locked(&mut p, 57);
            }
        }
    }
}

impl Pad {
    fn queue(&mut self, kind: i32, value: i32) {
        if self.sink.is_none() || self.overflow {
            return;
        }
        let frame = Dispatch(kind, value, self.snapshot.x, self.snapshot.y, None);
        if kind == MOVE && self.queue.back().is_some_and(|entry| entry.0 == MOVE) {
            *self.queue.back_mut().unwrap() = frame;
            return;
        }
        if self.queue.len() >= CAP {
            self.overflow = true;
        } else {
            self.queue.push_back(frame);
        }
    }

    fn release_all(&mut self) {
        let keys = (self.keys | self.keypad_keys).count_ones() as i32;
        let buttons = self.snapshot.buttons.count_ones() as i32;
        let held = keys + buttons > 0;
        if held {
            inc(&mut self.snapshot.released_batches);
        }
        // The desktop sink also uses RELEASE to forget the last safe click.
        // Even crossing the edge with no held keys must disarm typing.
        if held || (self.scope == Scope::Desktop && self.snapshot.visible_pointer != 0) {
            self.queue(RELEASE, 0);
        }
        self.snapshot.released_keys = self.snapshot.released_keys.saturating_add(keys);
        self.snapshot.released_buttons = self.snapshot.released_buttons.saturating_add(buttons);
        self.snapshot.key_up = self.snapshot.key_up.saturating_add(keys);
        self.snapshot.up = self.snapshot.up.saturating_add(buttons);
        self.keys = 0;
        self.keypad_keys = 0;
        self.physical_ctrl = 0;
        self.clip_held = 0;
        self.queue.retain(|event| event.0 != CLIP);
        self.snapshot.keys = 0;
        self.snapshot.buttons = 0;
    }

    fn mouse(&mut self, e: MouseEvent) {
        let Some(rect) = self.rect else {
            return;
        };
        // RustDesk 1.5.3: low three bits are event type; button bits follow.
        let kind = e.mask & 7;
        let button = e.mask >> 3;
        if kind == 0 && self.scope == Scope::Desktop && rect.point(e.x, e.y, self.scope).is_none() {
            // Do not let an unexpected/mismatched drag mask hide a screen exit.
            self.release_all();
            self.snapshot.visible_pointer = 0;
            return;
        }
        match kind {
            // A move can carry the current button. Never synthesize a down:
            // require a matching down already accepted inside this scope.
            0 if button == 0
                || (matches!(button, 1 | 2 | 4) && self.snapshot.buttons & button != 0) =>
            {
                if let Some((x, y)) = rect.point(e.x, e.y, self.scope) {
                    self.snapshot.x = x;
                    self.snapshot.y = y;
                    self.snapshot.visible_pointer = 1;
                    inc(&mut self.snapshot.moves);
                    self.queue(MOVE, 0);
                } else {
                    self.release_all();
                    self.snapshot.visible_pointer = 0;
                }
            }
            1 | 2 if button == 1 || (self.scope != Scope::Editor && matches!(button, 2 | 4)) => {
                // The official absolute mouse path can supply (0,0) for a
                // transition after a move. Never accept it before we have an
                // inside move; never reinterpret a positive outside coordinate.
                if e.x != 0 || e.y != 0 {
                    if let Some((x, y)) = rect.point(e.x, e.y, self.scope) {
                        self.snapshot.x = x;
                        self.snapshot.y = y;
                    } else {
                        self.release_all();
                        self.snapshot.visible_pointer = 0;
                        return;
                    }
                }
                if self.snapshot.visible_pointer == 0 {
                    return;
                }
                if kind == 1 && self.snapshot.buttons & button == 0 {
                    self.snapshot.buttons |= button;
                    inc(&mut self.snapshot.down);
                    self.queue(BUTTON_DOWN, button);
                }
                if kind == 2 && self.snapshot.buttons & button != 0 {
                    self.snapshot.buttons &= !button;
                    inc(&mut self.snapshot.up);
                    self.queue(BUTTON_UP, button);
                }
            }
            3 | 4 if button == 0 && self.snapshot.visible_pointer != 0 => {
                self.snapshot.wheel = self.snapshot.wheel.saturating_add(e.y.signum());
                if e.y != 0 {
                    self.queue(WHEEL, e.y.signum());
                }
            }
            _ => {}
        }
    }

    fn clipboard_key(&mut self, e: &KeyEvent, clipboard: Option<u64>) -> bool {
        if self.scope != Scope::Desktop || self.rect.is_none() || self.snapshot.visible_pointer == 0 {
            return false;
        }
        let mapped = matches!(e.mode.enum_value(), Ok(KeyboardMode::Map | KeyboardMode::Translate));
        let modifier = match e.union.as_ref() {
            Some(key_event::Union::ControlKey(k)) => match k.enum_value() {
                Ok(ControlKey::Control) => 1, Ok(ControlKey::RControl) => 2, _ => 0,
            },
            Some(key_event::Union::Chr(29)) if mapped => 1,
            Some(key_event::Union::Chr(97 | 0xe01d)) if mapped => 2,
            _ => 0,
        };
        if modifier != 0 {
            if e.down && !e.press { self.physical_ctrl |= modifier; }
            else { self.physical_ctrl &= !modifier; }
            return true;
        }
        let ctrl = self.physical_ctrl != 0 || e.modifiers.iter().any(|k|
            matches!(k.enum_value(), Ok(ControlKey::Control | ControlKey::RControl)));
        let action = match e.union.as_ref() {
            Some(key_event::Union::Chr(67 | 99)) if e.mode.enum_value() == Ok(KeyboardMode::Legacy) => COPY,
            Some(key_event::Union::Chr(86 | 118)) if e.mode.enum_value() == Ok(KeyboardMode::Legacy) => PASTE,
            Some(key_event::Union::Chr(46)) if mapped => COPY,
            Some(key_event::Union::Chr(47)) if mapped => PASTE,
            _ => return ctrl && (e.down || e.press),
        };
        let bit = if action == COPY { 1 } else { 2 };
        if !e.down && !e.press {
            self.clip_held &= !bit;
            return false; // Always allow releases of any plain letter already down.
        }
        if !ctrl { return false; }
        let Some(revision) = clipboard else { return true; };
        if self.clip_held & bit != 0 || self.keys != 0 || self.keypad_keys != 0 ||
            self.snapshot.buttons != 0 || e.modifiers.iter().any(|k| !matches!(k.enum_value(),
                Ok(ControlKey::Control | ControlKey::RControl | ControlKey::NumLock |
                   ControlKey::CapsLock | ControlKey::Scroll))) { return true; }
        if !e.press { self.clip_held |= bit; }
        if self.queue.len() >= CAP {
            self.overflow = true;
        } else {
            self.queue.push_back(Dispatch(CLIP, action, self.snapshot.x, self.snapshot.y,
                Some((revision, std::time::Instant::now()))));
        }
        true
    }

    fn key(&mut self, e: KeyEvent) {
        if self.rect.is_none() || self.snapshot.visible_pointer == 0 {
            return;
        }
        // Only allowlisted keys. No Unicode, paste sequences, function
        // keys in the editor, or system-shortcut modifiers (Ctrl/Alt/Meta).
        if (e.down || e.press)
            && e.modifiers.iter().any(|m| {
                !matches!(
                    m.enum_value(),
                    Ok(ControlKey::Shift
                        | ControlKey::RShift
                        | ControlKey::CapsLock
                        | ControlKey::NumLock
                        | ControlKey::Scroll)
                )
            })
        {
            return;
        }
        let text = self.scope != Scope::Pad;
        let desktop = self.scope == Scope::Desktop;
        let keypad = if text {
            keypad_slot(&e, desktop, self.keypad_keys)
        } else {
            None
        };
        let slot = match (keypad, e.union) {
            (Some(slot), _) => slot,
            (_, Some(key_event::Union::ControlKey(k))) => match k.enum_value().ok() {
                Some(ControlKey::Shift) => 0,
                Some(ControlKey::RShift) => 7,
                Some(ControlKey::F8) if !text => 1,
                Some(ControlKey::LeftArrow) => 2,
                Some(ControlKey::RightArrow) => 3,
                Some(ControlKey::UpArrow) => 4,
                Some(ControlKey::DownArrow) => 5,
                Some(ControlKey::Space) => 6,
                Some(ControlKey::Return) if text => 44,
                Some(ControlKey::Backspace) if text => 45,
                Some(ControlKey::Tab) if desktop => 46,
                Some(ControlKey::Escape) if desktop => 47,
                Some(ControlKey::Delete) if desktop => 48,
                Some(ControlKey::Home) if desktop => 49,
                Some(ControlKey::End) if desktop => 50,
                Some(ControlKey::PageUp) if desktop => 51,
                Some(ControlKey::PageDown) if desktop => 52,
                _ => return,
            },
            // Older peers are sent Legacy/Chr by RustDesk. Values are ASCII,
            // not scan codes (e.g. 'i' is 105, which means Left in Map).
            (_, Some(key_event::Union::Chr(c)))
                if text && e.mode.enum_value() == Ok(KeyboardMode::Legacy) =>
            {
                match c {
                    65..=90 => 8 + (c - 65) as i32,
                    97..=122 => 8 + (c - 97) as i32,
                    48..=57 => 34 + (c - 48) as i32,
                    32 => 6,
                    _ if desktop => match punctuation_slot(c) {
                        Some(s) => s,
                        None => return,
                    },
                    _ => return,
                }
            }
            // RustDesk 1.5.3 converts Windows scan codes to Linux position codes
            // for unrecognized peer platforms and uses this path for non-text
            // keys in Translate too. Only accept our small test allowlist.
            (_, Some(key_event::Union::Chr(c)))
                if matches!(
                    e.mode.enum_value(),
                    Ok(KeyboardMode::Map | KeyboardMode::Translate)
                ) =>
            {
                match c {
                    0x2a => 0,
                    0x36 => 7,
                    0x42 if !text => 1,
                    105 | 0xe04b => 2,
                    106 | 0xe04d => 3,
                    103 | 0xe048 => 4,
                    108 | 0xe050 => 5,
                    0x39 => 6,
                    _ if text => match text_scan_slot(c)
                        .or_else(|| desktop.then(|| desktop_scan_slot(c)).flatten())
                    {
                        Some(slot) => slot,
                        None => return,
                    },
                    _ => return,
                }
            }
            _ => return,
        };
        let bit = 1u128 << slot;
        let (source, other) = if keypad.is_some() {
            (&mut self.keypad_keys, self.keys)
        } else {
            (&mut self.keys, self.keypad_keys)
        };
        let down = (e.down || e.press) && (*source | other) & bit == 0;
        if e.down || e.press {
            *source |= bit;
        }
        let up = (!e.down || e.press) && *source & bit != 0 && other & bit == 0;
        if !e.down || e.press {
            *source &= !bit;
        }
        if down {
            inc(&mut self.snapshot.key_down);
            self.queue(KEY_DOWN, slot);
        }
        if up {
            inc(&mut self.snapshot.key_up);
            self.queue(KEY_UP, slot);
        }
        self.snapshot.keys = (self.keys | self.keypad_keys).count_ones() as i32;
    }
}

// Reuse digit slots without toggling the host's Num Lock. The four native
// operators occupy desktop-only slots 64..67 and never synthesize Shift.
// RustDesk 1.5.3 Legacy sends ControlKey. Its Windows Map/Translate path
// targets rdev's Linux/X11 positions for a HarmonyOS peer, not Win32 VKs.
fn keypad_slot(e: &KeyEvent, desktop: bool, held: u128) -> Option<i32> {
    let slot = match e.union.as_ref()? {
        key_event::Union::ControlKey(k) => match k.enum_value().ok()? {
            ControlKey::NumpadEnter => return Some(44),
            ControlKey::Add if desktop => return Some(64),
            ControlKey::Subtract if desktop => return Some(65),
            ControlKey::Multiply if desktop => return Some(66),
            ControlKey::Divide if desktop => return Some(67),
            ControlKey::Decimal if desktop => 62,
            key => {
                let digit = key as i32 - ControlKey::Numpad0 as i32;
                if !(0..=9).contains(&digit) {
                    return None;
                }
                34 + digit
            }
        },
        key_event::Union::Chr(c)
            if matches!(
                e.mode.enum_value(),
                Ok(KeyboardMode::Map | KeyboardMode::Translate)
            ) =>
        {
            match *c {
                90 => 34,
                87..=89 => 35 + *c as i32 - 87,
                83..=85 => 38 + *c as i32 - 83,
                79..=81 => 41 + *c as i32 - 79,
                91 if desktop => 62,
                86 if desktop => 64,
                82 if desktop => 65,
                63 if desktop => 66,
                // rdev Divide and evdev Right share 106. Use the keypad
                // marker on down and the original owner on up.
                106 if desktop && (e.down || e.press || held & (1 << 67) != 0) => 67,
                _ => return None,
            }
        }
        _ => return None,
    };
    // Do not type a digit for a navigation key or synthesize Delete. Key-up
    // still releases a previously accepted key if the lock changed mid-hold.
    if (e.down || e.press)
        && !e
            .modifiers
            .iter()
            .any(|m| m.enum_value() == Ok(ControlKey::NumLock))
    {
        return None;
    }
    Some(slot)
}

// Positions 46..63 mirror the native desktop-only key table. Shift remains
// an independent physical key. Never interpret strings as command sequences.
fn punctuation_slot(c: u32) -> Option<i32> {
    let ch = u8::try_from(c).ok()?;
    b"`-=[]\\;',./"
        .iter()
        .position(|&k| k == ch)
        .map(|i| 53 + i as i32)
}

fn desktop_scan_slot(scan: u32) -> Option<i32> {
    const SCANS: [u32; 18] = [
        15, 1, 111, 102, 107, 104, 109, 41, 12, 13, 26, 27, 43, 39, 40, 51, 52, 53,
    ];
    SCANS.iter().position(|&s| s == scan).map(|i| 46 + i as i32)
}

fn text_scan_slot(scan: u32) -> Option<i32> {
    // Windows-to-Linux (evdev) positions used by the official client's Map mode.
    const ALPHA: [u32; 26] = [
        30, 48, 46, 32, 18, 33, 34, 35, 23, 36, 37, 38, 50, 49, 24, 25, 16, 19, 31, 20, 22, 47, 17,
        45, 21, 44,
    ];
    match scan {
        11 => Some(34), // 0
        2..=10 => Some(35 + scan as i32 - 2),
        28 => Some(44),
        14 => Some(45),
        _ => ALPHA
            .iter()
            .position(|candidate| *candidate == scan)
            .map(|i| 8 + i as i32),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    static DISPATCHES: Mutex<Vec<(i32, i32)>> = Mutex::new(Vec::new());
    extern "C" fn sink(kind: i32, value: i32, _: i32, _: i32) -> bool {
        DISPATCHES.lock().unwrap().push((kind, value));
        true
    }

    #[test]
    fn system_input_is_pumped_in_order_and_never_replayed_after_stop() {
        let pad = InputPad::default();
        assert!(pad.enable_with_sink(rect(), Some(sink), || true));
        pad.mouse(mouse(0, 151, 151));
        pad.mouse(mouse(0, 152, 152));
        pad.mouse(mouse(9, 0, 0));
        pad.key(shift(true));
        assert!(DISPATCHES.lock().unwrap().is_empty());
        pad.pump();
        pad.mouse(mouse(0, 99, 152));
        pad.pump();
        pad.mouse(mouse(0, 151, 151));
        pad.key(shift(true));
        pad.disable(55);
        pad.pump();
        assert_eq!(
            *DISPATCHES.lock().unwrap(),
            vec![
                (MOVE, 0),
                (BUTTON_DOWN, 1),
                (KEY_DOWN, 0),
                (RELEASE, 0),
                (STOP, 0)
            ]
        );
    }

    extern "C" fn accept(_: i32, _: i32, _: i32, _: i32) -> bool {
        true
    }

    fn screen() -> Rect {
        Rect {
            left: 0,
            top: 0,
            right: 1280,
            bottom: 852,
        }
    }

    #[test]
    fn copy_and_paste_only_for_the_current_granted_desktop_text() {
        static ACTIONS: Mutex<Vec<(i32, i32)>> = Mutex::new(Vec::new());
        extern "C" fn check(kind: i32, value: i32, _: i32, _: i32) -> bool {
            if kind == KEY_DOWN || kind == KEY_UP { ACTIONS.lock().unwrap().push((kind,value)); }
            true
        }
        let p = InputPad::default();
        assert!(p.enable_mode(screen(), Some(check), Scope::Desktop, || true));
        p.mouse(mouse(0,220,150));
        let key = |n, down| {
            let mut e = KeyEvent { down, ..Default::default() };
            e.set_chr(n);
            e.modifiers.push(ControlKey::Control.into());
            e
        };
        p.authorized_key(key(67,true),None);
        let mut extra = key(67,true);
        extra.modifiers.push(ControlKey::Alt.into());
        p.authorized_key(extra,Some(0));
        p.authorized_key(key(83,true),Some(0));
        p.authorized_key(key(86,true),Some(0));
        p.authorized_key(key(86,false),Some(0));
        p.pump_authorized(|| Some((0,true)));
        assert!(ACTIONS.lock().unwrap().is_empty());
        for _ in 0..2 { p.authorized_key(key(67,true),Some(0)); }
        p.authorized_key(key(67,false),Some(0));
        p.pump_authorized(|| Some((0,false)));
        assert_eq!(std::mem::take(&mut *ACTIONS.lock().unwrap()), vec![(KEY_DOWN,COPY),(KEY_UP,COPY)]);
        let mapped = |n,down| {
            let mut e = KeyEvent { down, mode: KeyboardMode::Map.into(), ..Default::default() };
            e.set_chr(n);
            e
        };
        for (n,down) in [(29,true),(47,true),(47,false),(29,false)] {
            p.authorized_key(mapped(n,down),Some(1));
        }
        p.pump_authorized(|| Some((1,false)));
        assert!(ACTIONS.lock().unwrap().is_empty());
        p.pump_authorized(|| Some((1,true)));
        assert_eq!(std::mem::take(&mut *ACTIONS.lock().unwrap()), vec![(KEY_DOWN,PASTE),(KEY_UP,PASTE)]);
        for now in [None, Some((3,true)),Some((2,false))] {
            p.authorized_key(key(86,true),Some(2));
            p.authorized_key(key(86,false),Some(2));
            p.pump_authorized(|| now);
        }
        p.disable(54);
        p.pump_authorized(|| Some((2,true)));
        assert!(ACTIONS.lock().unwrap().is_empty());
    }

    #[test]
    fn desktop_requires_bound_stream_and_fresh_pointer_after_regrant() {
        let p = InputPad::default();
        assert!(!p.enable_mode(screen(), Some(accept), Scope::Desktop, || false));
        assert!(!p.enable_mode(rect(), Some(accept), Scope::Desktop, || true));
        assert!(!p.enable_mode(screen(), None, Scope::Desktop, || true));
        assert!(p.enable_mode(screen(), Some(accept), Scope::Desktop, || true));
        assert!(!p.blackhole_for_test());
        assert!(!p.enable_mode(screen(), Some(accept), Scope::Desktop, || true));
        p.mouse(mouse(9, 0, 0));
        p.key(shift(true));
        assert_eq!((p.snapshot().down, p.snapshot().keys), (0, 0));
        p.mouse(mouse(0, 1279, 851));
        p.mouse(mouse(17, 0, 0));
        p.mouse(mouse(16, 1278, 850));
        p.key(shift(true));
        assert_eq!(
            (p.snapshot().x, p.snapshot().y, p.snapshot().buttons),
            (1278, 850, 2)
        );
        p.disable(51);
        let stopped = p.snapshot();
        assert_eq!((stopped.released_keys, stopped.released_buttons), (1, 1));
        assert!(p.enable_mode(screen(), Some(accept), Scope::Desktop, || true));
        p.mouse(mouse(9, 0, 0));
        assert_eq!(p.snapshot().down, 0);
        p.mouse(mouse(0, 1279, 851));
        p.mouse(mouse(33, 0, 0));
        p.mouse(mouse(3, 0, -120));
        assert_eq!((p.snapshot().buttons, p.snapshot().wheel), (4, -1));
        p.mouse(mouse(0, 1280, 851));
        let left = p.snapshot();
        assert_eq!((left.visible_pointer, left.released_buttons), (0, 1));
    }

    #[test]
    fn desktop_exiting_frame_always_clears_the_typing_latch() {
        let mut p = Pad {
            scope: Scope::Desktop,
            rect: Some(screen()),
            sink: Some(accept),
            ..Pad::default()
        };
        p.mouse(mouse(0, 500, 300));
        p.mouse(mouse(9, 0, 0));
        p.mouse(mouse(10, 0, 0));
        p.mouse(mouse(0, -1, 300));
        assert_eq!(p.queue.back().unwrap().0, RELEASE);
        assert_eq!(p.snapshot.released_buttons, 0);
        p.mouse(mouse(0, 300, 300));
        p.mouse(mouse(9, 0, 0));
        p.mouse(mouse(16, 1280, 300));
        assert_eq!(p.queue.back().unwrap().0, RELEASE);
        assert_eq!(p.snapshot.released_buttons, 1);
        assert_eq!(p.snapshot.visible_pointer, 0);
    }

    #[test]
    fn official_windows_numpad_digits_use_the_existing_text_slots() {
        let mut p = Pad {
            scope: Scope::Desktop,
            rect: Some(screen()),
            sink: Some(accept),
            ..Pad::default()
        };
        p.mouse(mouse(0, 500, 300));
        let keys = [
            ControlKey::Numpad0,
            ControlKey::Numpad1,
            ControlKey::Numpad2,
            ControlKey::Numpad3,
            ControlKey::Numpad4,
            ControlKey::Numpad5,
            ControlKey::Numpad6,
            ControlKey::Numpad7,
            ControlKey::Numpad8,
            ControlKey::Numpad9,
            ControlKey::Decimal,
        ];
        let positions = [90, 87, 88, 89, 83, 84, 85, 79, 80, 81, 91];
        for mode in [
            KeyboardMode::Legacy,
            KeyboardMode::Map,
            KeyboardMode::Translate,
        ] {
            for (i, key) in keys.iter().enumerate() {
                let slot = if i == 10 { 62 } else { 34 + i as i32 };
                let mut e = KeyEvent {
                    mode: mode.into(),
                    down: true,
                    ..Default::default()
                };
                if mode == KeyboardMode::Legacy {
                    e.set_control_key(*key);
                } else {
                    e.set_chr(positions[i]);
                }
                e.modifiers.push(ControlKey::NumLock.into());
                p.key(e.clone());
                p.key(e.clone());
                assert_eq!(p.keypad_keys, 1u128 << slot);
                assert_eq!(p.queue.back().unwrap().1, slot);
                e.down = false;
                e.modifiers.clear();
                p.key(e);
                assert_eq!(p.snapshot.keys, 0);
                assert_eq!(p.queue.back().unwrap().0, KEY_UP);
            }
        }
        assert_eq!((p.snapshot.key_down, p.snapshot.key_up), (33, 33));
    }

    #[test]
    fn keypad_operators_are_desktop_only_and_release_without_synthetic_modifiers() {
        let mut p = Pad {
            scope: Scope::Editor,
            rect: Some(screen()),
            sink: Some(accept),
            ..Pad::default()
        };
        p.mouse(mouse(0, 500, 300));
        let mut k = KeyEvent {
            down: true,
            ..Default::default()
        };
        let operators = [
            (ControlKey::Add, 86, 64),
            (ControlKey::Subtract, 82, 65),
            (ControlKey::Multiply, 63, 66),
            (ControlKey::Divide, 106, 67),
        ];
        for (key, _, _) in operators {
            k.set_control_key(key);
            p.key(k.clone());
        }
        assert_eq!(p.snapshot.key_down, 0);
        p.scope = Scope::Desktop;
        for (key, _, slot) in operators {
            k.set_control_key(key);
            p.key(k.clone());
            assert_eq!(p.queue.back().unwrap().1, slot);
        }
        assert_eq!((p.snapshot.keys, p.keys), (4, 0));
        p.release_all();
        assert_eq!((p.keypad_keys, p.snapshot.released_keys), (0, 4));
        k.mode = KeyboardMode::Map.into();
        for (_, scan, slot) in operators {
            k.down = true;
            k.set_chr(scan);
            k.modifiers.push(ControlKey::NumLock.into());
            p.key(k.clone());
            assert_eq!(p.keypad_keys, 1u128 << slot);
            k.down = false;
            k.modifiers.clear();
            p.key(k.clone());
            assert_eq!(p.snapshot.keys, 0);
        }
        k.down = true;
        k.set_chr(106);
        p.key(k.clone());
        assert_eq!((p.keys, p.keypad_keys), (1 << 3, 0));
        k.down = false;
        p.key(k);
        assert_eq!((p.snapshot.key_down, p.snapshot.key_up), (9, 9));
    }

    #[test]
    fn numpad_does_not_elevate_scope_or_release_the_top_row() {
        let mut p = Pad {
            rect: Some(screen()),
            sink: Some(accept),
            ..Pad::default()
        };
        p.mouse(mouse(0, 500, 300));
        let mut k = KeyEvent {
            down: true,
            ..Default::default()
        };
        k.set_control_key(ControlKey::Numpad1);
        k.modifiers.push(ControlKey::NumLock.into());
        p.key(k.clone());
        p.scope = Scope::Desktop;
        k.modifiers.push(ControlKey::Control.into());
        p.key(k.clone());
        k.modifiers.clear();
        p.key(k.clone());
        assert_eq!(p.snapshot.key_down, 0);
        let mut top = k.clone();
        top.set_chr(b'1' as u32);
        p.key(top.clone());
        k.modifiers.push(ControlKey::NumLock.into());
        p.key(k.clone());
        k.down = false;
        p.key(k.clone());
        assert_eq!((p.snapshot.keys, p.snapshot.key_up), (1, 0));
        top.down = false;
        p.key(top);
        assert_eq!((p.snapshot.keys, p.snapshot.key_up), (0, 1));
        k.down = true;
        p.key(k);
        p.mouse(mouse(0, -1, 300));
        assert_eq!(p.keypad_keys, 0);
        assert_eq!((p.snapshot.keys, p.snapshot.released_keys), (0, 1));
    }

    #[test]
    fn desktop_typing_supports_navigation_and_last_bit_without_system_shortcuts() {
        let mut p = Pad {
            scope: Scope::Desktop,
            rect: Some(screen()),
            sink: Some(accept),
            ..Pad::default()
        };
        p.mouse(mouse(0, 500, 300));
        let mut k = KeyEvent {
            down: true,
            ..Default::default()
        };
        k.set_chr(b'/' as u32);
        p.key(k.clone());
        assert_eq!(p.keys, 1u128 << 63);
        k.mode = KeyboardMode::Map.into();
        k.set_chr(53);
        k.down = false;
        p.key(k.clone());
        assert_eq!(p.keys, 0);
        k.down = true;
        k.set_control_key(ControlKey::Tab);
        p.key(k.clone());
        assert_eq!(p.keys, 1u128 << 46);
        k.set_control_key(ControlKey::Control);
        p.key(k.clone());
        k.set_chr(30);
        k.modifiers.push(ControlKey::Alt.into());
        p.key(k.clone());
        k.set_seq("demo".into());
        k.modifiers.clear();
        p.key(k);
        assert_eq!(p.snapshot.key_down, 2);
    }

    #[test]
    fn letter_slots_and_fault_injection_are_text_window_only() {
        let pad = InputPad::default();
        let mut letter = KeyEvent {
            down: true,
            mode: KeyboardMode::Map.into(),
            ..Default::default()
        };
        letter.set_chr(30); // A
        assert!(pad.enable(rect(), || true));
        pad.mouse(mouse(0, 150, 150));
        pad.key(letter.clone());
        assert_eq!(pad.snapshot().key_down, 0);
        assert!(!pad.blackhole_for_test());
        pad.disable(51);
        assert!(pad.enable_mode(rect(), Some(accept), Scope::Editor, || true));
        pad.mouse(mouse(0, 150, 150));
        pad.key(letter);
        pad.mouse(mouse(17, 0, 0)); // Right button must not open an editor context menu.
        let mut shortcut = KeyEvent {
            down: true,
            ..Default::default()
        };
        shortcut.set_control_key(ControlKey::Alt);
        pad.key(shortcut);
        assert_eq!((pad.snapshot().keys, pad.snapshot().buttons), (1, 0));
        assert!(pad.blackhole_for_test());
        pad.disable(59);
        assert!(!pad.enable_mode(rect(), Some(accept), Scope::Editor, || true));
    }

    #[test]
    fn overflow_disarms_system_input_instead_of_dropping_releases() {
        let pad = InputPad::default();
        assert!(pad.enable_with_sink(rect(), Some(accept), || true));
        pad.mouse(mouse(0, 150, 150));
        for _ in 0..CAP {
            pad.key(shift(true));
            pad.key(shift(false));
        }
        let s = pad.snapshot();
        assert_eq!((s.enabled, s.stop_reason, s.keys), (0, 57, 0));
        assert!(!*pad.subscribe().borrow());
    }
    fn rect() -> Rect {
        Rect {
            left: 100,
            top: 100,
            right: 300,
            bottom: 280,
        }
    }
    fn mouse(mask: i32, x: i32, y: i32) -> MouseEvent {
        MouseEvent {
            mask,
            x,
            y,
            ..Default::default()
        }
    }
    fn shift(down: bool) -> KeyEvent {
        let mut e = KeyEvent {
            down,
            ..Default::default()
        };
        e.set_control_key(ControlKey::Shift);
        e
    }
    #[test]
    fn legacy_letters_do_not_collide_with_scans_or_allow_shortcuts() {
        let mut pad = Pad {
            scope: Scope::Editor,
            rect: Some(rect()),
            sink: Some(accept),
            ..Pad::default()
        };
        let mut key = KeyEvent {
            down: true,
            ..Default::default()
        };
        key.set_chr(105); // Legacy 'i', not the Map left-arrow scan.
        pad.key(key.clone());
        assert_eq!(pad.snapshot.keys, 0);
        pad.mouse(mouse(0, 150, 150));
        pad.key(key.clone());
        pad.key(key.clone());
        assert_eq!(pad.keys, 1 << 16);
        key.down = false;
        key.modifiers.push(ControlKey::Control.into());
        pad.key(key.clone());
        assert_eq!(pad.keys, 0);
        key.down = true;
        pad.key(key.clone());
        assert_eq!(pad.keys, 0);
        key.modifiers.clear();
        key.set_seq("dummy".to_owned());
        pad.key(key.clone());
        key.set_unicode(105);
        pad.key(key.clone());
        key.set_chr(10);
        pad.key(key.clone());
        assert_eq!(pad.snapshot.key_down, 1);
        key.set_chr(105);
        key.mode = KeyboardMode::Map.into();
        pad.key(key);
        assert_eq!(pad.keys, 1 << 2);
        pad.mouse(mouse(0, 90, 90));
        assert_eq!(pad.snapshot.keys, 0);
    }

    #[test]
    fn editor_drags_require_a_local_down_and_release_on_exit() {
        let pad = InputPad::default();
        assert!(pad.enable_mode(rect(), Some(accept), Scope::Editor, || true));
        pad.mouse(mouse(8, 135, 145));
        assert_eq!(pad.snapshot().visible_pointer, 0);
        pad.mouse(mouse(0, 130, 140));
        pad.mouse(mouse(9, 0, 0));
        pad.mouse(mouse(8, 160, 140));
        assert_eq!((pad.snapshot().moves, pad.snapshot().buttons), (2, 1));
        pad.mouse(mouse(8, 99, 130));
        pad.mouse(mouse(10, 0, 0));
        assert_eq!(
            (
                pad.snapshot().buttons,
                pad.snapshot().up,
                pad.snapshot().released_buttons
            ),
            (0, 1, 1)
        );
    }

    #[test]
    fn official_translate_position_keys_are_supported_but_text_is_not() {
        let pad = InputPad::default();
        assert!(pad.enable(rect(), || true));
        pad.mouse(mouse(0, 150, 150));
        let mut key = KeyEvent {
            down: true,
            mode: KeyboardMode::Translate.into(),
            ..Default::default()
        };
        key.set_chr(105);
        pad.key(key.clone());
        key.set_chr(0x2a);
        pad.key(key.clone());
        key.set_chr(0x36);
        pad.key(key.clone());
        key.down = false;
        key.set_chr(0x36);
        pad.key(key);
        let mut text = KeyEvent {
            down: true,
            mode: KeyboardMode::Translate.into(),
            ..Default::default()
        };
        text.set_unicode(65);
        pad.key(text);
        assert_eq!(
            (
                pad.snapshot().key_down,
                pad.snapshot().key_up,
                pad.snapshot().keys
            ),
            (3, 1, 2)
        );
        pad.disable(55);
        assert_eq!((pad.snapshot().released_keys, pad.snapshot().keys), (2, 0));
    }
    #[test]
    fn grants_locally_only_and_ignores_input_outside() {
        let pad = InputPad::default();
        assert!(!pad.enable(rect(), || false));
        pad.mouse(mouse(0, 150, 150));
        assert_eq!(pad.snapshot().moves, 0);
        let mut permissions = pad.subscribe();
        assert!(pad.enable(rect(), || true));
        assert!(*permissions.borrow_and_update());
        pad.mouse(mouse(9, 0, 0));
        pad.mouse(mouse(0, 99, 150));
        pad.key(shift(true));
        assert_eq!(pad.snapshot().keys, 0);
        assert_eq!(pad.snapshot().down, 0);
    }
    #[test]
    fn releases_held_inputs_on_revoke_and_ignores_late_events() {
        let pad = InputPad::default();
        assert!(pad.enable(rect(), || true));
        pad.mouse(mouse(0, 150, 150));
        pad.mouse(mouse(9, 0, 0));
        pad.key(shift(true));
        assert_eq!((pad.snapshot().buttons, pad.snapshot().keys), (1, 1));
        pad.disable(51);
        pad.disable(52);
        pad.mouse(mouse(0, 150, 150));
        pad.key(shift(true));
        let s = pad.snapshot();
        assert_eq!(
            (
                s.enabled,
                s.keys,
                s.buttons,
                s.released_batches,
                s.released_keys,
                s.released_buttons,
                s.stop_reason
            ),
            (0, 0, 0, 1, 1, 1, 51)
        );
        assert!(!*pad.subscribe().borrow());
    }
    #[test]
    fn handles_click_wheel_and_releases_on_pointer_exit() {
        let pad = InputPad::default();
        assert!(pad.enable(rect(), || true));
        pad.mouse(mouse(0, 150, 150));
        pad.mouse(mouse(17, 150, 150));
        pad.mouse(mouse(18, 150, 150));
        pad.mouse(mouse(3, 0, -120));
        pad.mouse(mouse(9, 0, 0));
        pad.key(shift(true));
        pad.mouse(mouse(0, 300, 179));
        let s = pad.snapshot();
        assert_eq!(
            (s.wheel, s.down, s.up, s.visible_pointer, s.keys, s.buttons),
            (-1, 2, 2, 0, 0, 0)
        );
    }
}
