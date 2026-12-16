//! Distance-aware demand control for adaptive streaming. Inspired by
//! LarpCity #5690. Work in one-second samples rather than counting
//! individual retries, which can come from a single missing allocation.
use std::sync::Mutex;
use std::sync::atomic::{AtomicU8, AtomicU64, Ordering::Relaxed};

const OFF: u8 = u8::MAX;
const MIB: u64 = 1 << 20;
static LEVEL: AtomicU8 = AtomicU8::new(OFF);
static BANDS: [AtomicU64; 4] = [const { AtomicU64::new(0) }; 4];
static REDUCED: AtomicU64 = AtomicU64::new(0);

pub(super) fn enable(adaptive: bool) {
    LEVEL.store(if adaptive { 0 } else { OFF }, Relaxed);
}

// Band 3 is always left alone. Band 0 already has no finer level to shed.
// Manual and automatic reductions overlap, they never add together.
fn choose(band: u32, manual: u32, level: u8) -> u32 {
    let reduce = matches!((band, level), (1, 1 | 2) | (2, 2));
    band.saturating_sub(manual.max(u32::from(reduce)))
}

pub(super) fn select(band: u32, manual: u32) -> u32 {
    let level = LEVEL.load(Relaxed);
    if level == OFF {
        return band.saturating_sub(manual);
    }
    let selected = choose(band, manual, level);
    if let Some(count) = BANDS.get(band as usize) {
        count.fetch_add(1, Relaxed);
    }
    if selected < band.saturating_sub(manual) {
        REDUCED.fetch_add(1, Relaxed);
    }
    selected
}

#[derive(Default)]
struct Pressure {
    level: u8,
    denied: u8,
    quiet: u8,
    intervals: u8,
    refusals: u64,
}

impl Pressure {
    fn step(&mut self, used: u64, limit: u64, refusals: u64) {
        let room = limit.saturating_sub(used);
        if refusals != 0 {
            self.denied = self.denied.saturating_add(1);
        } else {
            self.denied = 0;
        }
        if self.denied >= 2 && room < 64 * MIB {
            self.level = 2;
        } else if room < 32 * MIB || self.denied >= 2 {
            self.level = self.level.max(1);
        }
        // Keep levels stable through turns and scene changes. Restore the
        // middle band first, only with space for the replacement resources.
        if self.level > 0 && room >= 128 * MIB && refusals == 0 {
            self.quiet += 1;
            if self.quiet == 10 {
                self.level -= 1;
                self.quiet = 0;
            }
        } else {
            self.quiet = 0;
        }
    }
}

pub(super) fn sample(used: u64, limit: u64, refusals: u64) {
    static STATE: std::sync::LazyLock<Mutex<Pressure>> = std::sync::LazyLock::new(Default::default);
    let mut p = STATE.lock().unwrap_or_else(|e| e.into_inner());
    let before = p.level;
    p.step(used, limit, refusals);
    LEVEL.store(p.level, Relaxed);
    p.intervals += 1;
    p.refusals = p.refusals.saturating_add(refusals);
    if before != p.level || p.intervals >= 10 {
        let bands = BANDS.each_ref().map(|v| v.swap(0, Relaxed));
        let reduced = REDUCED.swap(0, Relaxed);
        tracing::info!(target: "ram_trim", previous = before, level = p.level, intervals = p.intervals,
            used_mib = used >> 20, limit_mib = limit >> 20, refusals = p.refusals,
            ?bands, reduced, "stream detail");
        p.intervals = 0;
        p.refusals = 0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nearest_band_is_immune_and_manual_drop_does_not_stack() {
        for (level, expected) in [
            (OFF, [0, 1, 2, 3]),
            (0, [0, 1, 2, 3]),
            (1, [0, 0, 2, 3]),
            (2, [0, 0, 1, 3]),
        ] {
            assert_eq!([0, 1, 2, 3].map(|b| choose(b, 0, level)), expected);
            for manual in 1..=2 {
                for b in 0..=3 {
                    assert_eq!(choose(b, manual, level), b.saturating_sub(manual));
                }
            }
        }
    }

    #[test]
    fn bursts_do_not_cut_middle_distance_and_recovery_is_gradual() {
        let mut p = Pressure::default();
        let limit = 2560 * MIB;
        p.step(limit, limit, 3_460_805);
        assert_eq!(p.level, 1);
        p.step(limit, limit, 0);
        p.step(limit, limit, 1);
        assert_eq!(p.level, 1);
        p.step(2531 * MIB, 2432 * MIB, 1);
        assert_eq!(p.level, 2);
        for _ in 0..9 {
            p.step(2304 * MIB, limit, 0);
        }
        assert_eq!(p.level, 2);
        p.step(limit, limit, 0);
        for _ in 0..10 {
            p.step(2304 * MIB, limit, 0);
        }
        assert_eq!(p.level, 1);
        for _ in 0..10 {
            p.step(2304 * MIB, limit, 0);
        }
        assert_eq!(p.level, 0);
    }
}
