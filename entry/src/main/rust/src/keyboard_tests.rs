use super::{
    ctrl_alt_del_event, key_code_to_control, map_usb_hid_to_peer_code, modifier_bit_for_key_code,
};
use hbb_common::message_proto::{key_event, ControlKey, KeyboardMode};

#[test]
fn only_screen_interactions_arm_the_idle_video_probe() {
    use super::{may_change_screen, MouseEvent, PeerMessage};
    let mut msg = PeerMessage::new();
    assert!(!may_change_screen(&msg));
    for mask in [0, 5, 10, 18, 3, 9, 17] {
        msg.set_mouse_event(MouseEvent { mask, ..Default::default() });
        assert_eq!(may_change_screen(&msg), matches!(mask, 3 | 9 | 17));
    }
    for (down, press) in [(false, false), (true, false), (false, true)] {
        msg.set_key_event(hbb_common::message_proto::KeyEvent { down, press, ..Default::default() });
        assert_eq!(may_change_screen(&msg), down || press);
    }
}

#[test]
fn ime_edit_keeps_the_peer_protocol_order_and_single_line_contract() {
    use super::{build_ime_edit_messages, MAX_IME_BACKSPACES, MAX_IME_TEXT_BYTES};
    use hbb_common::message_proto::message;
    for platform in ["Linux", "Windows", "macOS"] {
        let messages = build_ime_edit_messages(2, "你好🙂", 2, platform, false, false).unwrap();
        assert_eq!(messages.len(), 3);
        for entry in &messages[..2] {
            let Some(message::Union::KeyEvent(event)) = &entry.union else {
                panic!("expected key event");
            };
            assert!(event.press && !event.down);
            assert_eq!(event.control_key(), ControlKey::Backspace);
            assert!(event.modifiers.is_empty());
        }
        let Some(message::Union::KeyEvent(event)) = &messages[2].union else {
            panic!("expected text event");
        };
        assert_eq!(event.seq(), "你好🙂");
    }
    assert_eq!(build_ime_edit_messages(1, "", 0, "Linux", false, false).unwrap().len(), 1);
    assert_eq!(build_ime_edit_messages(0, "abc", 0, "Linux", false, false).unwrap().len(), 1);
    for invalid in ["", "a\nb", "a\rb", "a\0b"] {
        assert!(build_ime_edit_messages(0, invalid, 0, "Linux", false, false).is_none());
    }
    assert!(build_ime_edit_messages(2, "a\nb", 0, "Linux", false, false).is_none());
    assert!(build_ime_edit_messages(MAX_IME_BACKSPACES + 1, "a", 0, "Linux", false, false).is_none());
    assert!(build_ime_edit_messages(1, &"x".repeat(MAX_IME_TEXT_BYTES + 1), 0, "Linux", false, false).is_none());
}

#[test]
fn linux_uses_xorg_codes_instead_of_windows_scan_codes() {
    assert_eq!(map_usb_hid_to_peer_code(0x14, "Linux"), Some(24)); // Q
    assert_eq!(map_usb_hid_to_peer_code(0x1A, "Linux"), Some(25)); // W
    assert_eq!(map_usb_hid_to_peer_code(0x04, "Linux"), Some(38)); // A
    assert_eq!(map_usb_hid_to_peer_code(0x1E, "Linux"), Some(10)); // 1
}

#[test]
fn windows_keeps_set_one_scan_codes() {
    assert_eq!(map_usb_hid_to_peer_code(0x14, "Windows"), Some(0x10));
    assert_eq!(map_usb_hid_to_peer_code(0x1A, "Windows"), Some(0x11));
    assert_eq!(map_usb_hid_to_peer_code(0x04, "Windows"), Some(0x1E));
    assert_eq!(map_usb_hid_to_peer_code(0x1E, "Windows"), Some(0x02));
}

#[test]
fn android_and_macos_use_native_target_codes() {
    assert_eq!(map_usb_hid_to_peer_code(0x14, "Android"), Some(45));
    assert_eq!(map_usb_hid_to_peer_code(0x1A, "Android"), Some(51));
    assert_eq!(map_usb_hid_to_peer_code(0x04, "macOS"), Some(0));
    assert_eq!(map_usb_hid_to_peer_code(0x14, "Mac OS"), Some(12));
}

#[test]
fn punctuation_and_unknown_platform_are_stable() {
    assert_eq!(map_usb_hid_to_peer_code(0x36, "Linux"), Some(59)); // comma
    assert_eq!(map_usb_hid_to_peer_code(0x38, "Windows"), Some(0x35)); // slash
    assert_eq!(map_usb_hid_to_peer_code(0x35, "Android"), Some(68)); // grave
    assert_eq!(map_usb_hid_to_peer_code(0x04, ""), Some(0x1E));
    assert_eq!(map_usb_hid_to_peer_code(0xFF, "Linux"), None);
}

#[test]
fn soft_keyboard_maps_complete_presses_including_corrections_and_shift() {
    fn keys(platform: &str, removed: u32, text: &str) -> Vec<(u32, bool)> {
        super::build_ime_edit_messages(removed, text, 0, platform, false, true)
            .unwrap().iter().map(|msg| {
                let ev = msg.key_event();
                assert_eq!(ev.mode.enum_value(), Ok(KeyboardMode::Map));
                assert!(!ev.press && ev.modifiers.is_empty());
                let Some(key_event::Union::Chr(code)) = ev.union else { panic!("not a position") };
                (code, ev.down)
            }).collect()
    }
    let taps = |codes: &[u32]| codes.iter().flat_map(|&n| [(n, true), (n, false)]).collect::<Vec<_>>();
    assert_eq!(keys("Windows", 2, "12345"), taps(&[14, 14, 2, 3, 4, 5, 6]));
    assert_eq!(keys("Windows", 1, ""), taps(&[14]));
    assert_eq!(keys("Windows", 0, "A!a"), vec![
        (42, true), (30, true), (30, false), (42, false),
        (42, true), (2, true), (2, false), (42, false), (30, true), (30, false),
    ]);
    assert_eq!(keys("Linux", 0, "a09"), taps(&[38, 19, 18]));
    assert_eq!(keys("macOS", 0, "A"), vec![(56, true), (0, true), (0, false), (56, false)]);
    let mut positions = std::collections::HashSet::new();
    for byte in b' '..=b'~' {
        let (hid, shifted) = super::input_compat::soft_key_hid(byte).unwrap();
        assert!(positions.insert((hid, shifted)));
        for platform in ["Windows", "Linux", "macOS"] {
            let events = keys(platform, 0, &(byte as char).to_string());
            assert_eq!(events.len(), if shifted { 4 } else { 2 });
            for (down, up) in events.iter().zip(events.iter().rev()).take(events.len() / 2) {
                assert!(down.1 && !up.1 && down.0 == up.0);
            }
        }
    }
    assert_eq!(positions.len(), 95);
}

#[test]
fn soft_keyboard_preserves_whole_ime_commits_and_limits_event_expansion() {
    use super::build_ime_edit_messages;
    for (text, platform, kvm, enabled) in [
        ("abc123", "Windows", false, false), ("123", "Android", false, true),
        ("123", "", false, true), ("123", "Linux", true, true),
        ("a中文🙂", "Windows", false, true), ("ab\t", "macOS", false, true),
        ("a\u{0301}", "Linux", false, true), (&"@".repeat(129), "Windows", false, true),
    ] {
        let messages = build_ime_edit_messages(1, text, 0, platform, kvm, enabled).unwrap();
        assert_eq!(messages.len(), 2);
        assert_eq!(messages[0].key_event().control_key(), ControlKey::Backspace);
        assert_eq!(messages[1].key_event().seq(), text);
    }
    for text in ["a\rb", "a\nb", "a\0b"] {
        assert!(build_ime_edit_messages(1, text, 0, "Windows", false, true).is_none());
    }
}

#[test]
fn right_side_modifiers_follow_rustdesk_protocol_controls() {
    assert_eq!(key_code_to_control(161), Some(ControlKey::RShift));
    assert_eq!(key_code_to_control(163), Some(ControlKey::RControl));
    assert_eq!(key_code_to_control(165), Some(ControlKey::RAlt));
    assert_eq!(key_code_to_control(92), Some(ControlKey::RWin));
}

#[test]
fn function_keys_follow_rustdesk_protocol_controls() {
    assert_eq!(key_code_to_control(112), Some(ControlKey::F1));
    assert_eq!(key_code_to_control(114), Some(ControlKey::F3));
    assert_eq!(key_code_to_control(123), Some(ControlKey::F12));
}

#[test]
fn mobile_keyboard_helper_keys_follow_rustdesk_protocol_controls() {
    assert_eq!(key_code_to_control(33), Some(ControlKey::PageUp));
    assert_eq!(key_code_to_control(34), Some(ControlKey::PageDown));
    assert_eq!(key_code_to_control(35), Some(ControlKey::End));
    assert_eq!(key_code_to_control(36), Some(ControlKey::Home));
    assert_eq!(key_code_to_control(45), Some(ControlKey::Insert));
    assert_eq!(key_code_to_control(46), Some(ControlKey::Delete));
    assert_eq!(key_code_to_control(44), Some(ControlKey::Snapshot));
    assert_eq!(key_code_to_control(93), Some(ControlKey::Apps));
}

#[test]
fn both_sides_share_the_same_aggregate_modifier_bit() {
    assert_eq!(
        modifier_bit_for_key_code(16),
        modifier_bit_for_key_code(161)
    );
    assert_eq!(
        modifier_bit_for_key_code(17),
        modifier_bit_for_key_code(163)
    );
    assert_eq!(
        modifier_bit_for_key_code(18),
        modifier_bit_for_key_code(165)
    );
    assert_eq!(modifier_bit_for_key_code(91), modifier_bit_for_key_code(92));
}

#[test]
fn windows_ctrl_alt_del_uses_secure_attention_control() {
    let event = ctrl_alt_del_event("Windows");
    assert_eq!(event.mode, KeyboardMode::Legacy.into());
    assert!(event.down);
    assert!(!event.press);
    assert!(event.modifiers.is_empty());
    assert_eq!(
        event.union,
        Some(key_event::Union::ControlKey(ControlKey::CtrlAltDel.into()))
    );
}

#[test]
fn linux_ctrl_alt_del_uses_delete_with_ctrl_and_alt() {
    let event = ctrl_alt_del_event("Linux");
    assert!(!event.down);
    assert!(event.press);
    assert_eq!(
        event.union,
        Some(key_event::Union::ControlKey(ControlKey::Delete.into()))
    );
    assert!(event.modifiers.contains(&ControlKey::Control.into()));
    assert!(event.modifiers.contains(&ControlKey::Alt.into()));
}
