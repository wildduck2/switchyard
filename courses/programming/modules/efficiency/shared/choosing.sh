# the choosing-by-cost lesson's packages, in /home/learner/lab/efficiency
@include lib.sh
if [ ! -e /home/learner/lab/efficiency/first_repeat/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/first_repeat
  cat > /home/learner/lab/efficiency/first_repeat/src/lib.rs <<'RS'
// The first bib number that turns up a second time, reading the list from the start, or None
// when every bib is different.
pub fn first_repeat(bibs: &[u32]) -> Option<u32> {
    todo!("find the first repeat among {} bibs", bibs.len())
}
RS
fi
if [ ! -e /home/learner/lab/efficiency/three_steps/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/three_steps
  cat > /home/learner/lab/efficiency/three_steps/src/lib.rs <<'RS'
// The number of ways to climb `stairs` stairs taking 1, 2 or 3 at a time. There is one way to
// climb no stairs: do nothing. This tries every way, so it works the same answers out again
// and again.
pub fn ways(stairs: u64) -> u64 {
    if stairs == 0 {
        return 1;
    }
    let mut total = ways(stairs - 1);
    if stairs >= 2 {
        total += ways(stairs - 2);
    }
    if stairs >= 3 {
        total += ways(stairs - 3);
    }
    total
}
RS
fi
