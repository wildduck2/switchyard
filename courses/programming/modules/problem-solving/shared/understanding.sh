# the understanding-the-problem lesson's packages, in /home/learner/lab/problem-solving
@include lib.sh
if [ ! -e /home/learner/lab/problem-solving/late_fees/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/late_fees
  cat > /home/learner/lab/problem-solving/late_fees/src/lib.rs <<'RS'
// The library's rule, as the librarian said it: "Books are lent for 21 days.
// Each day late costs 25 pence, and no fine is ever more than 500 pence."
//
// `days_out` counts the days from the day a book was taken to the day it came
// back, so a book brought back the next day was out for 1 day.
pub fn late_fee(days_out: u32) -> u32 {
    (days_out - 21) * 25
}
RS
fi
if [ ! -e /home/learner/lab/problem-solving/school_trip/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/school_trip
  cat > /home/learner/lab/problem-solving/school_trip/src/lib.rs <<'RS'
// The school's problem: "We are taking pupils on a trip by coach. Every 10
// pupils need a teacher with them. Each coach has 50 seats. How many coaches
// do we book?"

// How many teachers go on a trip with `pupils` pupils.
pub fn teachers_needed(pupils: u32) -> u32 {
    todo!("the teachers for {pupils} pupils")
}

// How many 50-seat coaches a trip with `pupils` pupils needs.
pub fn coaches_needed(pupils: u32) -> u32 {
    todo!("the coaches for {pupils} pupils")
}
RS
fi
