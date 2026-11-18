# the counting-with-a-map lesson's packages, in /home/learner/lab/maps-and-sets
@include mk.sh
@include lib.sh
mk /home/learner/lab/maps-and-sets/vote_count <<'RS'
use std::collections::HashMap;

fn main() {
    // the class voted for its trip; each ballot names one place
    let ballots = ["zoo", "beach", "museum", "zoo", "beach", "zoo", "zoo", "beach"];

    let mut votes = HashMap::new();
    for ballot in ballots {
        votes.insert(ballot, 1);
    }

    for trip in ["museum", "zoo", "beach", "park"] {
        let count = votes.get(trip).copied().unwrap_or(0);
        println!("{trip}: {count}");
    }
}
RS
if [ ! -e /home/learner/lab/maps-and-sets/word_count/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/word_count
  cat > /home/learner/lab/maps-and-sets/word_count/src/lib.rs <<'RS'
use std::collections::HashMap;

// How many times each word appears in `text`. Words are split at spaces and line breaks,
// and counted in lowercase, so "The" and "the" are the same word.
pub fn word_counts(text: &str) -> HashMap<String, u32> {
    todo!("count the words in {text}")
}

// The word with the highest count, or None when there are no words. When several words
// share the highest count, the one that comes first in alphabetical order wins.
pub fn most_common(counts: &HashMap<String, u32>) -> Option<String> {
    todo!("find the most common word in {counts:?}")
}
RS
fi
