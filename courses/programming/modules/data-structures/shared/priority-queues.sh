# the priority-queues lesson's packages, in /home/learner/lab/data-structures
@include mk.sh
@include lib.sh
mk /home/learner/lab/data-structures/triage <<'RS'
fn main() {
    // patients in the order they arrived, with how urgent each one is, from 1 (can wait) to 5
    let arrivals = [("Ana", 2), ("Bo", 5), ("Cy", 1), ("Dee", 4), ("Eve", 3)];

    let mut waiting = Vec::new();
    for (name, urgency) in arrivals {
        waiting.push((urgency, name));
    }

    for (urgency, name) in waiting {
        println!("treat {name} (urgency {urgency})");
    }
}
RS
if [ ! -e /home/learner/lab/data-structures/top_scores/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/top_scores
  cat > /home/learner/lab/data-structures/top_scores/src/lib.rs <<'RS'
// The `k` highest scores, highest first; all of them, highest first, when there are fewer
// than `k`.
pub fn top_scores(scores: &[u32], k: usize) -> Vec<u32> {
    todo!("the {k} highest of {scores:?}")
}
RS
fi
