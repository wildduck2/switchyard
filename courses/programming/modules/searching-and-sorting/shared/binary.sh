# the binary search lesson's packages in /home/learner/lab/searching-and-sorting: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/searching-and-sorting/timetable <<'RS'
// the position of `wanted` in `times`, which are in order, or None
fn find_time(times: &[u32], wanted: u32) -> Option<usize> {
    let mut low = 0;
    let mut high = times.len() - 1;
    while low < high {
        let mid = low + (high - low) / 2;
        if times[mid] == wanted {
            return Some(mid);
        } else if times[mid] < wanted {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    None
}

fn main() {
    // today's departures from the bus station, written as hhmm, in order
    let times = [605, 640, 712, 745, 815, 850, 930, 1015, 1120, 1245];

    for wanted in [815, 1245, 605, 900] {
        match find_time(&times, wanted) {
            Some(i) => println!("{} is departure number {}", wanted, i + 1),
            None => println!("no bus leaves at {}", wanted),
        }
    }
}
RS
if [ ! -e /home/learner/lab/searching-and-sorting/lookup/src/lib.rs ]; then
  lib /home/learner/lab/searching-and-sorting/lookup
  cat > /home/learner/lab/searching-and-sorting/lookup/src/lib.rs <<'RS'
// Finds `wanted` in `cards`, a list of card numbers in order. Gives back its
// position, or None, and how many card numbers it compared with `wanted`.
pub fn find_card(cards: &[u32], wanted: u32) -> (Option<usize>, u32) {
    let mut looks = 0;
    for i in 0..cards.len() {
        looks += 1;
        if cards[i] == wanted {
            return (Some(i), looks);
        }
    }
    (None, looks)
}
RS
fi
