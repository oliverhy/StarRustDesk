//! Bound media ahead of authenticated TestDelay echoes; no new wire messages.
//! Counts are local to one session and never include the echoed nonce or content.
use super::{routes, Progress};
use std::{sync::atomic::{AtomicI32, AtomicU64, Ordering::Relaxed}, time::Duration};

#[derive(Default)]
pub(super) struct Stats {
    pub sent: AtomicU64,
    pub first_bytes: AtomicI32,
    pub probes: AtomicI32,
    pub replies: AtomicI32,
    pub rtt_ms: AtomicI32,
    pub peak_ms: AtomicI32,
    pub tier: AtomicI32,
    pub queue_full: AtomicI32,
    pub failure: AtomicI32,
}

pub(super) const LOST_ECHO: i32 = 1;
pub(super) const READ_FAILED: i32 = 2;
pub(super) const VIDEO_FAILED: i32 = 3;
pub(super) const PROBE_FAILED: i32 = 4;

pub(super) struct Flow<'a> {
    stats: &'a Stats,
    relay: bool,
    first_echo: bool,
    first_frame: bool,
    first_confirmed: bool,
    queued: usize,
    measured: usize,
    tier: usize,
    fast: u8,
}

impl<'a> Flow<'a> {
    pub fn new(progress: &'a Progress, monitored: bool) -> Self {
        let relay = monitored && progress.route.load(Relaxed) == routes::RELAY;
        Self {
            stats: &progress.delivery, relay, first_echo: false, first_frame: false,
            first_confirmed: false, queued: 0, measured: 0, tier: 0, fast: 0,
        }
    }

    pub fn fail(&self, why: i32) {
        self.stats.failure.store(why, Relaxed);
    }

    pub fn ready(&self) -> bool {
        !self.relay || (self.first_echo && (!self.first_frame || self.first_confirmed)
            && self.queued < [3072, 8192, 24576, 65536][self.tier])
    }

    pub fn frame(&mut self, bytes: usize) {
        if !self.first_frame {
            self.stats.first_bytes.store(bytes as i32, Relaxed);
            self.first_frame = true;
        }
        self.stats.sent.fetch_add(1, Relaxed);
        self.queued = self.queued.saturating_add(bytes);
    }

    pub fn probe(&mut self) {
        self.stats.probes.fetch_add(1, Relaxed);
        self.measured = self.queued;
    }

    pub fn echo(&mut self, rtt: Duration) {
        self.stats.replies.fetch_add(1, Relaxed);
        let ms = rtt.as_millis().min(i32::MAX as u128) as i32;
        self.stats.rtt_ms.store(ms, Relaxed);
        self.stats.peak_ms.fetch_max(ms, Relaxed);
        self.first_echo = true;
        // A pulse only covers frames preceding it on the ordered connection.
        // An idle round trip is not evidence of available video bandwidth.
        self.queued = self.queued.saturating_sub(self.measured);
        if !self.relay || self.measured == 0 {
            return;
        }
        self.first_confirmed = true;
        if ms >= 700 {
            self.fast = 0;
            self.tier = self.tier.saturating_sub(1);
        } else if ms <= 250 && self.measured >= [1024, 2048, 4096, 8192][self.tier] {
            self.fast += 1;
            if self.fast >= 3 {
                self.tier = (self.tier + 1).min(3);
                self.fast = 0;
            }
        } else {
            self.fast = 0;
        }
        self.stats.tier.store(self.tier as i32, Relaxed);
    }
}
