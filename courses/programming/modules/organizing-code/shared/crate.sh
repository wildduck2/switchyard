# the using-a-crate lesson's packages in /home/learner/lab/organizing-code: a library that needs chrono and
# does not list it yet, and a program that lists it. Each is written only when its package is new
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/organizing-code/due_dates/Cargo.toml ]; then
  lib /home/learner/lab/organizing-code/due_dates
  cat > /home/learner/lab/organizing-code/due_dates/src/lib.rs <<'RS'
use chrono::{Days, NaiveDate};

/// How many days a book may be kept.
pub const LOAN_DAYS: u64 = 21;

/// The date a book borrowed on `borrowed` is due back: `LOAN_DAYS` days later.
pub fn due_date(borrowed: NaiveDate) -> NaiveDate {
    todo!()
}

/// How many days late a book due on `due` is when it comes back on `returned`; 0 when it is on time or early.
pub fn days_late(due: NaiveDate, returned: NaiveDate) -> i64 {
    todo!()
}
RS
fi
if [ ! -e /home/learner/lab/organizing-code/weekdays/Cargo.toml ]; then
  mk /home/learner/lab/organizing-code/weekdays <<'RS'
use chrono::NaiveDate;

fn main() {
    for arg in std::env::args().skip(1) {
        // turn arg into a NaiveDate, then print the day of the week it falls on
        println!("{arg}");
    }
}
RS
  printf 'chrono = "0.4"\n' >> /home/learner/lab/organizing-code/weekdays/Cargo.toml
fi
