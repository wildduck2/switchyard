# the planning-in-plain-words lesson's packages, in /home/learner/lab/problem-solving
@include lib.sh
if [ ! -e /home/learner/lab/problem-solving/bank_balance/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/bank_balance
  cat > /home/learner/lab/problem-solving/bank_balance/src/lib.rs <<'RS'
// The lowest a bank account's balance goes during a month. The month starts at
// `opening` pence, and `changes` are the payments in (positive) and out
// (negative), in the order they happened. The opening balance counts too.
pub fn lowest_balance(opening: i32, changes: &[i32]) -> i32 {
    // 1. Start with the balance at the opening balance, and the lowest so far
    //    at the opening balance too.
    // 2. For each change, in order:
    //    a. add the change to the balance;
    //    b. if the balance is now lower than the lowest so far, it is the new
    //       lowest so far.
    // 3. The answer is the lowest so far.
    todo!("the lowest balance from {opening} after {} changes", changes.len())
}
RS
fi
if [ ! -e /home/learner/lab/problem-solving/temperature_rise/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/temperature_rise
  cat > /home/learner/lab/problem-solving/temperature_rise/src/lib.rs <<'RS'
// A weather station's readings, one a day, in whole degrees. The biggest rise
// from one day to the next is the largest `readings[i + 1] - readings[i]`. When
// every day was colder than the one before, it is a negative number. Fewer than
// two readings have no day-to-day change at all: None.
pub fn biggest_rise(readings: &[i32]) -> Option<i32> {
    todo!("the biggest rise in {} readings", readings.len())
}
RS
fi
