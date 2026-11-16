# the maps-and-sets exam's packages, in /home/learner/lab/maps-and-sets/exam
@include mk.sh
@include lib.sh
mk /home/learner/lab/maps-and-sets/exam/bookshop <<'RS'
fn main() {
    // the genre of each book sold today
    let sold = ["poetry", "crime", "travel", "crime", "poetry", "crime", "art"];

    let mut counts = HashMap::new();
    for genre in sold {
        counts.insert(genre, 1);
    }

    for (genre, count) in &counts {
        println!("{genre}: {count}");
    }
}
RS
if [ ! -e /home/learner/lab/maps-and-sets/exam/timetable/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/exam/timetable
  cat > /home/learner/lab/maps-and-sets/exam/timetable/src/lib.rs <<'RS'
use std::collections::BTreeMap;

// A timetable maps a departure time, written as hours * 100 + minutes (9:05 is 905), to the
// train's destination.

// The destinations of the trains that leave at `from` or later and before `to`, in the order
// they leave.
pub fn trains_between(timetable: &BTreeMap<u32, String>, from: u32, to: u32) -> Vec<String> {
    todo!("the trains from {from} to {to} in {timetable:?}")
}

// How many trains go to each destination.
pub fn trains_per_destination(timetable: &BTreeMap<u32, String>) -> BTreeMap<String, u32> {
    todo!("count the destinations in {timetable:?}")
}
RS
fi
if [ ! -e /home/learner/lab/maps-and-sets/exam/repeats/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/exam/repeats
  cat > /home/learner/lab/maps-and-sets/exam/repeats/src/lib.rs <<'RS'
// The first reading that is the same as an earlier reading, or None when no reading repeats.
pub fn first_repeat(readings: &[i32]) -> Option<i32> {
    todo!("find the first repeat in {readings:?}")
}
RS
fi
