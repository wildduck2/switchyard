# the counting-steps lesson's packages, in /home/learner/lab/efficiency
@include mk.sh
@include lib.sh
mk /home/learner/lab/efficiency/pair_count <<'RS'
// how many pairs the all-pairs check compares when every bib is different
fn pair_steps(bibs: &[u32]) -> usize {
    let mut steps = 0;
    for i in 0..bibs.len() {
        steps += 1;
        for j in i + 1..bibs.len() {
            if bibs[i] == bibs[j] {
                return steps;
            }
        }
    }
    steps
}

fn main() {
    for n in [2, 4, 8, 16] {
        // n runners, every bib different
        let bibs: Vec<u32> = (0..n).collect();
        println!("{n} runners, steps: {}", pair_steps(&bibs));
    }
}
RS
if [ ! -e /home/learner/lab/efficiency/step_count/src/lib.rs ]; then
  lib /home/learner/lab/efficiency/step_count
  cat > /home/learner/lab/efficiency/step_count/src/lib.rs <<'RS'
// How many books a search from the left compares before it stops. It stops at the first book
// equal to `wanted`, and compares every book when none is.
pub fn search_steps(shelf: &[u32], wanted: u32) -> usize {
    todo!("count the comparisons a search for {wanted} makes in {shelf:?}")
}

// The average number of comparisons over one search for each book on the shelf, in turn, or
// 0.0 for an empty shelf.
pub fn average_steps(shelf: &[u32]) -> f64 {
    todo!("average the steps of a search for each book in {shelf:?}")
}
RS
fi
