# the efficiency exam's packages, in /home/learner/lab/efficiency/exam
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/efficiency/exam/gift_card/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/exam/gift_card
  cat > /home/learner/lab/efficiency/exam/gift_card/src/lib.rs <<'RS'
// Whether two different items from `prices` add up to exactly `card`, the value of a gift
// card. One item cannot be used twice, but two items with the same price are two items.
pub fn pair_adds_to(prices: &[u32], card: u32) -> bool {
    for i in 0..prices.len() {
        for j in i + 1..prices.len() {
            if prices[i] + prices[j] == card {
                return true;
            }
        }
    }
    false
}
RS
fi
mk /home/learner/lab/efficiency/exam/honest_timer <<'RS'
use std::time::Instant;

// adds up every reading
fn total(readings: &[u64]) -> u64 {
    let mut sum = 0;
    for r in readings {
        sum += r;
    }
    sum
}

fn main() {
    // ten million readings, 0 to 9,999,999
    let readings: Vec<u64> = (0..10_000_000).collect();

    let start = Instant::now();
    total(&readings);
    let took = start.elapsed();

    println!("took: {took:?}");
}
RS
if [ ! -e /home/learner/lab/efficiency/exam/search_steps/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/exam/search_steps
  cat > /home/learner/lab/efficiency/exam/search_steps/src/lib.rs <<'RS'
// How many items a binary search looks at to find `wanted` in `sorted`, a list in increasing
// order. It keeps a range lo..hi, starting with the whole list, 0..sorted.len(). Each step looks
// at the item at mid = (lo + hi) / 2: if it is `wanted`, the search stops; if it is smaller, the
// range becomes mid + 1..hi; if it is bigger, lo..mid. When the range is empty, `wanted` is not
// in the list and the search stops too.
pub fn binary_steps(sorted: &[u32], wanted: u32) -> usize {
    todo!("count the steps of a binary search for {wanted} among {} items", sorted.len())
}
RS
fi
