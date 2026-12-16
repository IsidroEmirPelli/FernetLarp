//! Extra room for streaming bursts. Never evict live pages on a downshift.
const MIB: u64 = 1 << 20;
const STEP: u64 = 128 * MIB;

pub(super) fn ceiling(base: u64, native: u64) -> u64 {
    native.min(base.saturating_add(2 * STEP)) & !0xffff
}

#[derive(Default)]
pub(super) struct Policy {
    samples: u32,
    streak: u32,
    extra: u64,
}

impl Policy {
    // Called at most once per second. Do not grow during early loading.
    pub(super) fn sample(&mut self, free: Option<u64>, base: u64, used: u64) -> u64 {
        self.samples = self.samples.saturating_add(1);
        let free = free.unwrap_or_default() / MIB;
        let cap = if free < 1792 {
            0
        } else if free < 2560 && used.saturating_add(64 * MIB) <= base + STEP {
            // A soft downshift should leave at least 64 MiB for replacements.
            // Cutting below live use can reject every map for minutes. Below
            // 1792 MiB system RAM the emergency reduction still takes priority.
            STEP
        } else {
            2 * STEP
        };
        let target = if free >= 3584 {
            2 * STEP
        } else if free >= 2560 {
            STEP
        } else {
            0
        };
        self.extra = self.extra.min(cap);
        if self.samples <= 45 || target <= self.extra {
            self.streak = 0;
        } else {
            self.streak += 1;
            if self.streak >= 10 {
                self.extra += STEP;
                self.streak = 0;
            }
        }
        self.extra
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn limits_follow_ram_and_native_ceiling() {
        let mut p = Policy::default();
        for _ in 0..54 {
            assert_eq!(p.sample(Some(4096 * MIB), 2304 * MIB, 0), 0);
        }
        assert_eq!(p.sample(Some(4096 * MIB), 2304 * MIB, 0), STEP);
        for _ in 0..10 {
            p.sample(Some(4096 * MIB), 2304 * MIB, 0);
        }
        assert_eq!(p.sample(Some(3000 * MIB), 2304 * MIB, 0), 2 * STEP);
        assert_eq!(p.sample(Some(2200 * MIB), 2304 * MIB, 0), STEP);
        assert_eq!(p.sample(Some(1700 * MIB), 2304 * MIB, 0), 0);
        assert_eq!(ceiling(2304 * MIB, 3977 * MIB), 2560 * MIB);
        assert_eq!(ceiling(2304 * MIB, 2350 * MIB + 1), 2350 * MIB);
    }
    #[test]
    fn short_spikes_and_missing_samples_cannot_raise_limit() {
        let mut p = Policy::default();
        for _ in 0..90 {
            assert_eq!(p.sample(None, 2304 * MIB, 0), 0);
        }
        for _ in 0..9 {
            assert_eq!(p.sample(Some(4096 * MIB), 2304 * MIB, 0), 0);
        }
        assert_eq!(p.sample(None, 2304 * MIB, 0), 0);
        for _ in 0..12 {
            p.sample(Some(2900 * MIB), 2304 * MIB, 0);
        }
        assert_eq!(p.sample(Some(2900 * MIB), 2304 * MIB, 0), STEP);
        assert_eq!(p.sample(None, 2304 * MIB, 0), 0);
    }

    #[test]
    fn full_pool_does_not_lose_admission_on_soft_ram_dip() {
        let mut p = Policy { extra: 2 * STEP, ..Default::default() };
        let base = 2304 * MIB;
        for used in [2560, 2531, 2440, 2432, 2369] {
            assert_eq!(p.sample(Some(2200 * MIB), base, used * MIB), 2 * STEP);
        }
        assert_eq!(p.sample(Some(2200 * MIB), base, 2368 * MIB), STEP);
        assert_eq!(p.sample(Some(1700 * MIB), base, 2432 * MIB), 0);
        assert_eq!(p.sample(Some(2200 * MIB), base, 2432 * MIB), 0);
    }
}
