//! A local transport receipt, never an acknowledgement from the remote OS.
//! Only the most recent text revision is eligible for a pending paste.
use std::time::Instant;

pub struct Delivery {
    ticket: i32,
    session: u64,
    revision: u32,
    sent_at: Option<Instant>,
}

impl Delivery {
    pub const fn new() -> Self {
        Self { ticket: 0, session: 0, revision: 0, sent_at: None }
    }

    pub fn begin(&mut self, session: u64, revision: u32) -> i32 {
        self.ticket = self.ticket.checked_add(1).unwrap_or(1);
        self.session = session;
        self.revision = revision;
        self.sent_at = None;
        self.ticket
    }

    pub fn invalidate(&mut self) {
        // Never recycle a ticket just because the user reconnected.
        self.session = 0;
        self.sent_at = None;
    }

    pub fn matches(&self, ticket: i32, session: u64, revision: u32) -> bool {
        ticket > 0 && self.ticket == ticket && session != 0 &&
            self.session == session && self.revision == revision
    }

    pub fn written(&mut self, ticket: i32, session: u64, revision: u32, now: Instant) {
        if self.matches(ticket, session, revision) {
            self.sent_at = Some(now);
        }
    }

    pub fn age_ms(&self, ticket: i32, session: u64, revision: u32, now: Instant) -> i32 {
        if !self.matches(ticket, session, revision) { return -2; }
        self.sent_at.map_or(-1, |at| now.saturating_duration_since(at)
            .as_millis().min(i32::MAX as u128) as i32)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    #[test]
    fn queue_time_does_not_count_toward_peer_settle_time() {
        let mut d = Delivery::new();
        let id = d.begin(1, 0);
        let now = Instant::now();
        assert_eq!(d.age_ms(id, 1, 0, now), -1);
        d.written(id, 1, 0, now);
        assert_eq!(d.age_ms(id, 1, 0, now + Duration::from_millis(90)), 90);
        assert_eq!(d.age_ms(id, 1, 1, now), -2);
        assert_eq!(d.age_ms(id, 2, 0, now), -2);
    }

    #[test]
    fn late_completion_cannot_confirm_a_new_copy_or_reconnect() {
        let mut d = Delivery::new();
        let old = d.begin(1, 2);
        let fresh = d.begin(1, 2);
        let now = Instant::now();
        d.written(old, 1, 2, now);
        assert_eq!(d.age_ms(fresh, 1, 2, now), -1);
        assert_eq!(d.age_ms(old, 1, 2, now), -2);
        d.invalidate();
        d.written(fresh, 1, 2, now);
        assert_eq!(d.age_ms(fresh, 1, 2, now), -2);
        assert_ne!(d.begin(2, 0), fresh);
    }
}
