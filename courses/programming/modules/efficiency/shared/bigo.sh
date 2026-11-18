# the big-o lesson's package, in /home/learner/lab/efficiency
@include lib.sh
if [ ! -e /home/learner/lab/efficiency/seats/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/seats
  cat > /home/learner/lab/efficiency/seats/src/lib.rs <<'RS'
// A theatre's first row has 1 seat, its second row 2 seats, and so on: row r has r seats.

// How many seats a theatre with `rows` rows has, adding up the rows one at a time.
pub fn seats(rows: u64) -> u64 {
    let mut total = 0;
    for r in 1..=rows {
        total += r;
    }
    total
}
RS
fi
