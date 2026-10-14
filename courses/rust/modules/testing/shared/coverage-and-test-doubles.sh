# the coverage-and-test-doubles lesson's packages, each in /home/learner/lab/crates, made only when missing,
# so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/trial/Cargo.toml ]; then
  lib /home/learner/lab/crates/trial
  cd /home/learner/lab/crates/trial
  cat > src/lib.rs <<'RS'
use std::time::{SystemTime, UNIX_EPOCH};

/// Seconds in a day.
const DAY: u64 = 24 * 60 * 60;

/// How long a trial lasts, in days.
pub const TRIAL_DAYS: u64 = 14;

/// Days left in a trial that started at `started`, in seconds since the Unix epoch: 14 on the
/// day it starts, and 0 once it has ended.
pub fn days_left(started: u64) -> u64 {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let days = now.saturating_sub(started) / DAY;
    TRIAL_DAYS.saturating_sub(days)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fourteen_days_on_the_first_day() {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs();
        assert_eq!(days_left(now), 14);
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/budget/Cargo.toml ]; then
  lib /home/learner/lab/crates/budget
  cd /home/learner/lab/crates/budget
  cat > src/lib.rs <<'RS'
/// Sends a message to whoever watches the budget.
pub trait Notifier {
    fn notify(&self, message: &str);
}

/// Spending against a limit, with a warning at 80% of it and another past it.
pub struct Budget<'a, N: Notifier> {
    limit: u32,
    spent: u32,
    notifier: &'a N,
}

impl<'a, N: Notifier> Budget<'a, N> {
    pub fn new(limit: u32, notifier: &'a N) -> Budget<'a, N> {
        Budget {
            limit,
            spent: 0,
            notifier,
        }
    }

    /// Adds `amount` to what's spent, and sends a warning when the spending reaches 80% of the
    /// limit, or goes over it.
    pub fn spend(&mut self, amount: u32) {
        let before = self.spent;
        self.spent += amount;
        let warn_at = self.limit * 4 / 5;
        if before <= self.limit && self.spent > self.limit {
            let message = format!("over budget: {} of {}", self.spent, self.limit);
            self.notifier.notify(&message);
        } else if before < warn_at && self.spent >= warn_at {
            let message = format!("80% of the budget spent: {} of {}", self.spent, self.limit);
            self.notifier.notify(&message);
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/shipping/Cargo.toml ]; then
  lib /home/learner/lab/crates/shipping
  cd /home/learner/lab/crates/shipping
  cat > src/lib.rs <<'RS'
/// The cost of shipping a parcel, in cents, or why it can't be shipped.
pub fn shipping_cost(weight_grams: u32, express: bool) -> Result<u32, String> {
    if weight_grams == 0 {
        return Err("a parcel weighs something".to_string());
    }
    if weight_grams > 30_000 {
        return Err(format!("{weight_grams} g is over the 30 kg limit"));
    }
    let base = match weight_grams {
        1..=500 => 450,
        501..=2_000 => 700,
        _ => 1_200,
    };
    Ok(if express { base * 2 } else { base })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_small_parcel() {
        assert_eq!(shipping_cost(500, false), Ok(450));
    }

    #[test]
    fn a_medium_parcel_by_express() {
        assert_eq!(shipping_cost(1_000, true), Ok(1_400));
    }
}
RS
fi
