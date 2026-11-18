# the recursion-on-lists lesson's libraries in /home/learner/lab/recursion, whose functions the
# checks' tests call
@include lib.sh
lib /home/learner/lab/recursion/late_trains
[ -e /home/learner/lab/recursion/late_trains/src/lib.rs ] || cat > /home/learner/lab/recursion/late_trains/src/lib.rs <<'RS'
/// How many trains were more than `limit` minutes late. Each number in `delays` is one train's
/// delay in minutes.
pub fn count_late(delays: &[u32], limit: u32) -> u32 {
    todo!()
}

/// Whether every train left on time, with a delay of 0. An empty list is on time: no train in it
/// was late.
pub fn all_on_time(delays: &[u32]) -> bool {
    todo!()
}
RS
lib /home/learner/lab/recursion/highest
[ -e /home/learner/lab/recursion/highest/src/lib.rs ] || cat > /home/learner/lab/recursion/highest/src/lib.rs <<'RS'
/// The highest of the readings, or `None` when there are none.
pub fn highest(readings: &[i32]) -> Option<i32> {
    todo!()
}
RS
