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

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Initial,
    AwaitingResponse,
    Editing,
    Submitting,
    Queued,
    Verifying,
    ApprovalOnly,
    SecondFactor,
    Done,
}

/// A peer may wait silently for local approval after a passwordless login.
/// Only a real challenge on this session can enable interactive submission.
pub(super) struct PeerPasswordGate {
    scope: u64,
    hash: Option<Hash>,
    pending_password: Option<String>,
    phase: Phase,
    accepted_submission: bool,
    route_source: Option<String>,
    route_identity: Option<super::route_password::Identity>,
    initial_password: bool,
}

impl PeerPasswordGate {
    pub(super) const fn new(scope: u64) -> Self {
        Self {
            scope,
            hash: None,
            pending_password: None,
            phase: Phase::Initial,
            accepted_submission: false,
            route_source: None,
            route_identity: None,
            initial_password: false,
        }
    }

    pub(super) fn set_route_source(&mut self, scope: u64, alias: String) -> bool {
        if scope != self.scope || self.phase != Phase::Initial || self.hash.is_some() { return false; }
        self.route_source = Some(alias);
        true
    }

    pub(super) fn route_source(&self, scope: u64) -> Option<&str> {
        if self.scope != scope { return None; }
        self.route_source.as_deref()
    }

    pub(super) fn set_identity(&mut self, scope: u64, identity: Option<super::route_password::Identity>) {
        if self.scope == scope && self.phase == Phase::Initial && self.hash.is_none() {
            self.route_identity = identity;
        }
    }

    pub(super) fn accepted_identity(&self, scope: u64) -> Option<super::route_password::Identity> {
        if self.scope == scope && self.phase == Phase::Done && self.route_source.is_none() &&
            (self.initial_password || self.accepted_submission) {
            self.route_identity
        } else { None }
    }

    pub(super) fn route_identity(&self, scope: u64) -> Option<super::route_password::Identity> {
        self.route_source(scope)?;
        self.route_identity
    }

    pub(super) fn record(&mut self, scope: u64, hash: &Hash) -> bool {
        if self.scope != scope || matches!(self.phase, Phase::SecondFactor | Phase::Done) {
            return false;
        }
        let first = self.hash.is_none();
        self.hash = Some(hash.clone());
        first
    }

    pub(super) fn can_write(&self, scope: u64) -> bool {
        self.scope == scope && self.hash.is_some() && matches!(self.phase, Phase::Initial | Phase::Queued)
    }

    // Return true exactly once for the initial empty login, not for a
    // duplicate Hash, a saved credential or the user's password retry.
    pub(super) fn written(&mut self, scope: u64, empty: bool) -> bool {
        if !self.can_write(scope) {
            return false;
        }
        self.initial_password = self.phase == Phase::Initial && !empty;
        if empty { self.route_source = None; }
        self.phase = match self.phase {
            Phase::Initial if empty => Phase::Editing,
            Phase::Initial => Phase::AwaitingResponse,
            _ => Phase::Verifying,
        };
        self.phase == Phase::Editing
    }

    pub(super) fn prompt(&mut self, scope: u64, prompt: Prompt) -> bool {
        if self.scope != scope || self.hash.is_none() {
            return false;
        }
        self.pending_password = None;
        self.initial_password = false;
        self.route_source = None;
        self.phase = if prompt == Prompt::AwaitApproval {
            Phase::ApprovalOnly
        } else {
            Phase::Editing
        };
        true
    }

    pub(super) fn take(&mut self, scope: u64) -> Option<Hash> {
        if self.scope != scope || self.phase != Phase::Editing {
            return None;
        }
        self.phase = Phase::Submitting;
        self.hash.clone()
    }

    pub(super) fn stage(&mut self, scope: u64, password: String) -> bool {
        if self.scope != scope || self.phase != Phase::Submitting || self.hash.is_none() {
            return false;
        }
        self.pending_password = Some(password);
        self.phase = Phase::Queued;
        true
    }

    // The device password stays pending during 2FA, but another password can
    // no longer be sent. Only the final accepted login may take the value.
    pub(super) fn close_prompt(&mut self, scope: u64) {
        if self.scope != scope || matches!(self.phase, Phase::SecondFactor | Phase::Done) {
            return;
        }
        if self.phase != Phase::Verifying {
            self.pending_password = None;
        }
        self.hash = None;
        self.phase = Phase::SecondFactor;
    }

    pub(super) fn accept(&mut self, scope: u64) -> Option<String> {
        if self.scope != scope || self.phase == Phase::Done {
            return None;
        }
        self.close_prompt(scope);
        self.phase = Phase::Done;
        self.accepted_submission = self.pending_password.is_some();
        self.pending_password.take()
    }

    pub(super) fn accepted_submission(&self, scope: u64) -> bool {
        self.scope == scope && self.accepted_submission
    }

    pub(super) fn finish(&mut self, scope: u64) {
        if self.scope == scope {
            self.phase = Phase::Done;
            self.hash = None;
            self.pending_password = None;
            self.accepted_submission = false;
            self.initial_password = false;
            self.route_identity = None;
            self.route_source = None;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_route_binding_needs_a_written_password_and_final_acceptance_in_one_session() {
        let mut gate = PeerPasswordGate::new(1);
        gate.set_identity(1, Some([1; 32]));
        assert!(gate.record(1, &Hash::new()));
        assert!(!gate.written(1, false));
        gate.close_prompt(1);
        assert!(gate.accepted_identity(1).is_none());
        gate.accept(1);
        assert_eq!(gate.accepted_identity(1), Some([1; 32]));
        assert!(gate.accepted_identity(2).is_none());
        gate.finish(1);
        assert!(gate.accepted_identity(1).is_none());
        for rejected in [None, Some(Prompt::Wrong), Some(Prompt::AwaitApproval)] {
            let mut gate = PeerPasswordGate::new(2);
            gate.set_identity(2, Some([1; 32]));
            gate.record(2, &Hash::new());
            gate.written(2, rejected.is_none());
            if let Some(prompt) = rejected { assert!(gate.prompt(2, prompt)); }
            gate.accept(2);
            assert!(gate.accepted_identity(2).is_none());
        }
    }

    #[test]
    fn a_verified_route_cannot_enroll_another_route_without_an_explicit_new_password() {
        for matched in [true, false] {
            let mut gate = PeerPasswordGate::new(9);
            assert!(gate.set_route_source(9, "source".into()));
            gate.set_identity(9, Some([1; 32]));
            assert!(gate.route_identity(8).is_none());
            assert!(gate.record(9, &Hash::new()));
            assert_eq!(gate.written(9, !matched), !matched);
            if !matched {
                assert!(gate.route_source(9).is_none());
                gate.take(9).unwrap();
                assert!(gate.stage(9, "example".into()));
                assert!(!gate.written(9, false));
            }
            gate.accept(9);
            assert_eq!(gate.accepted_identity(9).is_some(), !matched);
            assert_eq!(gate.route_source(9).is_some(), matched);
        }
    }

    #[test]
    fn only_empty_initial_write_prompts_and_remote_approval_saves_nothing() {
        let mut state = PeerPasswordGate::new(9);
        assert!(!state.written(9, true));
        assert!(state.record(9, &Hash::new()));
        assert!(!state.written(8, true));
        assert!(state.written(9, true));
        assert!(!state.written(9, true));
        assert!(state.accept(9).is_none());
        assert!(!state.accepted_submission(9));
        assert!(state.take(9).is_none());
        assert!(!state.can_write(9));
    }

    #[test]
    fn approval_before_write_or_after_rejection_never_commits_the_draft() {
        for response in [None, Some(Prompt::Wrong), Some(Prompt::AwaitApproval)] {
            let mut state = PeerPasswordGate::new(3);
            assert!(state.record(3, &Hash::new()));
            assert!(state.written(3, true));
            assert!(state.take(3).is_some());
            assert!(state.stage(3, "test-only".into()));
            if let Some(response) = response {
                assert!(!state.written(3, false));
                assert!(state.prompt(3, response));
            }
            assert!(state.accept(3).is_none());
            assert!(!state.can_write(3));
            assert!(!state.accepted_submission(3));
        }
    }

    #[test]
    fn saved_password_waits_for_the_peer_and_each_retry_is_scoped() {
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
        assert!(!state.written(7, false));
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
        assert!(!state.written(7, false));
        state.close_prompt(7);
        assert!(!state.accepted_submission(7));
        assert!(state.accept(8).is_none());
        assert_eq!(state.accept(7).unwrap(), "keep-while-2fa");
        assert!(state.accepted_submission(7));
        assert!(!state.accepted_submission(8));
        assert!(state.accept(7).is_none());
        state.finish(7);
        assert!(!state.accepted_submission(7));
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
