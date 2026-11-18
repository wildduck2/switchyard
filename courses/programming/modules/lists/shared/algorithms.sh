# the list algorithms lesson's libraries in /home/learner/lab/lists, graded by hidden tests
@include lib.sh
if [ ! -e /home/learner/lab/lists/coldest/src/lib.rs ]; then
  lib /home/learner/lab/lists/coldest
  cat > /home/learner/lab/lists/coldest/src/lib.rs <<'RS'
// The coldest (lowest) of some temperatures. The list is never empty.
pub fn coldest(temps: &[i32]) -> i32 {
    let mut lowest = 0;
    for t in temps {
        if *t < lowest {
            lowest = *t;
        }
    }
    lowest
}
RS
fi
if [ ! -e /home/learner/lab/lists/frost/src/lib.rs ]; then
  lib /home/learner/lab/lists/frost
  cat > /home/learner/lab/lists/frost/src/lib.rs <<'RS'
// How many of the temperatures are below 0.
pub fn count_frosty(temps: &[i32]) -> usize {
    let count = 0;
    count
}

// The temperatures below 0, in the order they came.
pub fn frosty(temps: &[i32]) -> Vec<i32> {
    let found = Vec::new();
    found
}
RS
fi
if [ ! -e /home/learner/lab/lists/reversed/src/lib.rs ]; then
  lib /home/learner/lab/lists/reversed
  cat > /home/learner/lab/lists/reversed/src/lib.rs <<'RS'
// A new list with the same items, last first.
pub fn reversed(list: &[i32]) -> Vec<i32> {
    let mut out = Vec::new();
    for x in list {
        out.push(*x);
    }
    out
}
RS
fi
