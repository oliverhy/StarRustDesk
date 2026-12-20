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
}

impl PeerPasswordGate {
    pub(super) const fn new(scope: u64) -> Self {
        Self {
            scope,
            hash: None,
            pending_password: None,
            phase: Phase::Initial,
            accepted_submission: false,
        }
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
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
