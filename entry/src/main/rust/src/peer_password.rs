use hbb_common::message_proto::Hash;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Prompt {
    Required,
    Wrong,
    AwaitApproval,
}

pub(super) fn peer_prompt(error: &str) -> Option<Prompt> {
    match error {
        "Empty Password" => Some(Prompt::Required),
        "Wrong Password" => Some(Prompt::Wrong),
        "No Password Access" => Some(Prompt::AwaitApproval),
        _ => None,
    }
}

/// A password can be submitted once per explicit request from the current
/// peer, on the existing transport using that peer's login challenge.
#[derive(Default)]
pub(super) struct PeerPasswordGate {
    scope: u64,
    hash: Option<Hash>,
    pending_password: Option<String>,
    waiting: bool,
    finished: bool,
}

impl PeerPasswordGate {
    pub(super) const fn new(scope: u64) -> Self {
        Self {
            scope,
            hash: None,
            pending_password: None,
            waiting: false,
            finished: false,
        }
    }

    pub(super) fn record(&mut self, scope: u64, hash: &Hash) -> bool {
        if self.scope != scope || self.finished {
            return false;
        }
        let first = self.hash.is_none();
        self.hash = Some(hash.clone());
        first
    }

    pub(super) fn prompt(&mut self, scope: u64, prompt: Prompt) -> bool {
        if self.scope != scope || self.finished || self.hash.is_none() {
            return false;
        }
        self.pending_password = None;
        self.waiting = prompt != Prompt::AwaitApproval;
        true
    }

    pub(super) fn take(&mut self, scope: u64) -> Option<Hash> {
        if self.scope != scope || self.finished || !self.waiting {
            return None;
        }
        self.waiting = false;
        self.hash.clone()
    }

    pub(super) fn stage(&mut self, scope: u64, password: String) -> bool {
        if self.scope != scope || self.finished || self.waiting || self.hash.is_none() {
            return false;
        }
        self.pending_password = Some(password);
        true
    }

    // The device password stays pending during 2FA, but another password can
    // no longer be sent. Only the final accepted login may take the value.
    pub(super) fn close_prompt(&mut self, scope: u64) {
        if self.scope != scope {
            return;
        }
        self.hash = None;
        self.waiting = false;
        self.finished = true;
    }

    pub(super) fn accept(&mut self, scope: u64) -> Option<String> {
        if self.scope != scope {
            return None;
        }
        self.close_prompt(scope);
        self.pending_password.take()
    }

    pub(super) fn finish(&mut self, scope: u64) {
        let _ = self.accept(scope);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn no_password_until_peer_requests_it_and_each_retry_is_scoped() {
        let mut state = PeerPasswordGate::new(7);
        let hash = Hash {
            challenge: "initial".into(),
            ..Default::default()
        };
        assert!(
            !state.prompt(7, Prompt::Required),
            "an unsolicited error cannot open a prompt"
        );
        assert!(state.record(7, &hash));
        assert!(state.take(7).is_none());
        assert!(state.prompt(7, Prompt::AwaitApproval));
        assert!(
            state.take(7).is_none(),
            "click-only approval must not request a password"
        );
        assert!(state.prompt(7, Prompt::Required));
        assert!(state.take(6).is_none());
        assert_eq!(state.take(7).unwrap().challenge, "initial");
        assert!(state.stage(7, "discard-me".into()));
        assert!(state.take(7).is_none(), "no double submission");
        assert!(state.prompt(7, Prompt::Wrong));
        let updated = Hash {
            challenge: "updated".into(),
            ..Default::default()
        };
        assert!(
            !state.record(7, &updated),
            "a new hash must not replay a rejected password"
        );
        assert_eq!(state.take(7).unwrap().challenge, "updated");
        assert!(state.stage(7, "keep-while-2fa".into()));
        state.close_prompt(7);
        assert!(state.accept(8).is_none());
        assert_eq!(state.accept(7).unwrap(), "keep-while-2fa");
        assert!(state.accept(7).is_none());
        state.finish(7);
        assert!(!state.prompt(7, Prompt::Required));
        assert!(!state.record(7, &hash));
        assert!(state.take(7).is_none());
    }

    #[test]
    fn rendezvous_failures_and_second_factor_are_not_password_requests() {
        for reason in [
            "Please log in first",
            "Too many wrong password attempts",
            "2FA Required",
            "Wrong 2FA Code",
            "Permission denied",
            "password=example",
        ] {
            assert_eq!(peer_prompt(reason), None);
        }
    }
}
