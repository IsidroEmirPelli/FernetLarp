//! Bound repeated quota failures without throttling successful maps or short bursts.
//! Inspired by LarpCity #5963. Only whole-budget misses wait here.
use std::cell::Cell;
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};
use std::sync::{Condvar, Mutex};
use std::time::Duration;

// Windows can round a 1 ms timeout to a full scheduler tick. Leave room
// for a batch of unrelated requests before throttling a sustained spin.
const BURST: u32 = 256;
const WAIT: Duration = Duration::from_millis(1);

#[derive(Default)]
struct Gate {
    epoch: Mutex<u64>,
    changed: Condvar,
}

impl Gate {
    fn snapshot(&self) -> u64 {
        *self.epoch.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn advance(&self) {
        let mut epoch = self.epoch.lock().unwrap_or_else(|e| e.into_inner());
        *epoch = epoch.wrapping_add(1);
        drop(epoch);
        self.changed.notify_all();
    }

    fn wait(&self, seen: u64, timeout: Duration, entered: impl FnOnce()) -> bool {
        let epoch = self.epoch.lock().unwrap_or_else(|e| e.into_inner());
        if *epoch != seen {
            return false;
        }
        entered();
        let (epoch, _) = self
            .changed
            .wait_timeout_while(epoch, timeout, |v| *v == seen)
            .unwrap_or_else(|e| e.into_inner());
        *epoch == seen
    }
}

static GATE: Gate = Gate {
    epoch: Mutex::new(0),
    changed: Condvar::new(),
};
static WAITS: AtomicU64 = AtomicU64::new(0);
static TIMEOUTS: AtomicU64 = AtomicU64::new(0);
static SHORT_WAITS: AtomicU64 = AtomicU64::new(0);

// Only shorten a burst after consecutive timeouts without a successful
// map or an intervening release. Always attempt the real allocation first.
#[derive(Clone, Copy, Default)]
struct Backoff {
    misses: u32,
    timeouts: u8,
    epoch: u64,
}

impl Backoff {
    const NEW: Self = Self { misses: 0, timeouts: 0, epoch: 0 };

    fn limit(self) -> u32 {
        BURST >> (self.timeouts / 2)
    }

    fn miss(&mut self, gate: &Gate) -> Option<u64> {
        self.misses += 1;
        if self.misses < self.limit() {
            return None;
        }
        let epoch = gate.snapshot();
        if self.timeouts != 0 && self.epoch != epoch {
            *self = Self::NEW;
            return None;
        }
        self.misses = 0;
        self.epoch = epoch;
        Some(epoch)
    }

    fn waited(&mut self, timed_out: bool) {
        if timed_out {
            self.timeouts = (self.timeouts + 1).min(4);
        } else {
            *self = Self::NEW;
        }
    }
}

thread_local! { static BACKOFF: Cell<Backoff> = const { Cell::new(Backoff::NEW) }; }

pub(super) fn success() {
    BACKOFF.set(Backoff::NEW);
}

/// Called under the pager lock. Take the snapshot before releasing the lock
/// so a concurrent free between refusal and wait cannot be missed.
pub(super) fn miss() -> Option<u64> {
    let mut state = BACKOFF.get();
    let seen = state.miss(&GATE);
    BACKOFF.set(state);
    seen
}

/// Called only after releasing the title lock, without holding arena state.
pub(super) fn pause(seen: Option<u64>) {
    if let Some(epoch) = seen {
        let mut state = BACKOFF.get();
        let timed_out = GATE.wait(epoch, WAIT, || {
            WAITS.fetch_add(1, Relaxed);
            if state.limit() < BURST {
                SHORT_WAITS.fetch_add(1, Relaxed);
            }
        });
        if timed_out {
            TIMEOUTS.fetch_add(1, Relaxed);
        }
        state.waited(timed_out);
        BACKOFF.set(state);
    }
}

pub(super) fn available() {
    GATE.advance();
}

pub(super) fn counts() -> (u64, u64, u64) {
    (WAITS.swap(0, Relaxed), TIMEOUTS.swap(0, Relaxed), SHORT_WAITS.swap(0, Relaxed))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sustained_timeouts_shorten_only_failing_bursts() {
        let gate = Gate::default();
        let mut backoff = Backoff::NEW;
        for limit in [256, 256, 128, 128, 64, 64] {
            for _ in 1..limit {
                assert!(backoff.miss(&gate).is_none());
            }
            assert_eq!(backoff.miss(&gate), Some(0));
            backoff.waited(true);
        }
        backoff.waited(false);
        assert_eq!(backoff.limit(), BURST);
        assert_eq!(backoff.misses, 0);
    }

    #[test]
    fn release_between_bursts_skips_the_short_wait() {
        let gate = Gate::default();
        let mut b = Backoff { timeouts: 4, ..Backoff::NEW };
        gate.advance();
        for _ in 0..64 {
            assert!(b.miss(&gate).is_none());
        }
        assert_eq!(b.limit(), BURST);
        for _ in 1..BURST {
            assert!(b.miss(&gate).is_none());
        }
        assert_eq!(b.miss(&gate), Some(1));
    }

    #[test]
    fn a_success_clears_the_history_for_this_worker() {
        BACKOFF.set(Backoff { timeouts: 4, misses: 63, epoch: 0 });
        success();
        assert_eq!(BACKOFF.get().limit(), BURST);
        assert_eq!(BACKOFF.get().misses, 0);
    }

    #[test]
    fn bursts_reset_after_success() {
        success();
        for _ in 1..BURST {
            assert!(miss().is_none());
        }
        success();
        for _ in 1..BURST {
            assert!(miss().is_none());
        }
        assert!(miss().is_some());
        assert!(miss().is_none());
        success();
    }
    #[test]
    fn free_before_wait_skips_sleep() {
        let gate = Gate::default();
        let before = gate.snapshot();
        gate.advance();
        assert!(!gate.wait(before, WAIT, || panic!("stale wait")));
    }
    #[test]
    fn release_wakes_waiter_and_absent_release_times_out() {
        let gate = Gate::default();
        let before = gate.snapshot();
        std::thread::scope(|s| {
            let (tx, rx) = std::sync::mpsc::channel();
            let g = &gate;
            let waiter =
                s.spawn(move || g.wait(before, Duration::from_secs(3), || tx.send(()).unwrap()));
            rx.recv_timeout(Duration::from_secs(3)).unwrap();
            gate.advance();
            assert!(!waiter.join().unwrap());
        });
        assert!(gate.wait(gate.snapshot(), WAIT, || {}));
    }
}
