# the vectors lesson's packages in /home/learner/lab/lists: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/lists/packing <<'RS'
fn main() {
    let packing = vec!["passport", "phone", "games console", "toothbrush"];

    packing.push("charger");

    println!("{:?}", packing);
    println!("{} things to pack", packing.len());
}
RS
if [ ! -e /home/learner/lab/lists/timetable/src/lib.rs ]; then
  lib /home/learner/lab/lists/timetable
  cat > /home/learner/lab/lists/timetable/src/lib.rs <<'RS'
// The departure times of the next `count` trains, in minutes after six o'clock:
// the first leaves at `first`, then one leaves every `every` minutes.
pub fn departures(first: u32, every: u32, count: u32) -> Vec<u32> {
    let mut times = Vec::new();
    times.push(first);
    times
}
RS
fi
