# the choosing-a-collection lesson's packages, in /home/learner/lab/maps-and-sets
@include mk.sh
@include lib.sh
mk /home/learner/lab/maps-and-sets/gym_report <<'RS'
use std::collections::HashMap;

fn main() {
    // the gym's sign-ins: (day of the month, member)
    let log = [
        (3, "Ana"),
        (1, "Bo"),
        (1, "Ana"),
        (2, "Cy"),
        (3, "Bo"),
        (1, "Ana"),
        (2, "Dee"),
        (3, "Ana"),
    ];

    let mut members = Vec::new();
    let mut by_day: HashMap<u32, Vec<&str>> = HashMap::new();
    for (day, name) in log {
        members.push(name);
        by_day.entry(day).or_default().push(name);
    }

    println!("visits: {}", log.len());
    println!("different members: {}", members.len());
    for (day, names) in &by_day {
        println!("day {day}: {names:?}");
    }
}
RS
if [ ! -e /home/learner/lab/maps-and-sets/word_tools/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/word_tools
  cat > /home/learner/lab/maps-and-sets/word_tools/src/lib.rs <<'RS'
// The first word in `words` that appears only once in the whole list, or None when every
// word appears more than once.
pub fn first_unique(words: &[&str]) -> Option<String> {
    todo!("find the first word of {words:?} that is not repeated")
}

// The words that appear more than once in `words`, each one once, in alphabetical order.
pub fn repeated(words: &[&str]) -> Vec<String> {
    todo!("find the repeated words of {words:?}")
}
RS
fi
