# the what-collections-cost lesson's packages, in /home/learner/lab/efficiency
@include lib.sh
if [ ! -e /home/learner/lab/efficiency/valid_tickets/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/valid_tickets
  cat > /home/learner/lab/efficiency/valid_tickets/src/lib.rs <<'RS'
// How many of the scanned tickets are valid, that is, have a number that is in `valid`. A
// ticket scanned twice counts twice.
pub fn count_valid(valid: &[u32], scanned: &[u32]) -> usize {
    let mut count = 0;
    for ticket in scanned {
        if valid.contains(ticket) {
            count += 1;
        }
    }
    count
}
RS
fi
if [ ! -e /home/learner/lab/efficiency/newest_first/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/newest_first
  cat > /home/learner/lab/efficiency/newest_first/src/lib.rs <<'RS'
// The readings, oldest first, turned round so that the newest comes first.
pub fn newest_first(readings: &[i32]) -> Vec<i32> {
    let mut log = Vec::new();
    for r in readings {
        log.insert(0, *r);
    }
    log
}
RS
fi
