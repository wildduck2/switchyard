# the linear search lesson's packages in /home/learner/lab/searching-and-sorting: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/searching-and-sorting/first_frost <<'RS'
// the position of the first night whose temperature is below zero, or None
fn first_frost(nights: &[i32]) -> Option<usize> {
    let mut found = None;
    for i in 0..nights.len() {
        if nights[i] < 0 {
            found = Some(i);
        }
    }
    found
}

fn main() {
    // the lowest temperature of each night, from the 1st of the month
    let november = [6, 4, 1, -2, 3, -4, -1, 2];
    let october = [12, 9, 10, 7, 8];

    match first_frost(&november) {
        Some(i) => println!("November: first frost on night {}", i + 1),
        None => println!("November: no frost"),
    }
    match first_frost(&october) {
        Some(i) => println!("October: first frost on night {}", i + 1),
        None => println!("October: no frost"),
    }
}
RS
if [ ! -e /home/learner/lab/searching-and-sorting/trains/src/lib.rs ]; then
  lib /home/learner/lab/searching-and-sorting/trains
  cat > /home/learner/lab/searching-and-sorting/trains/src/lib.rs <<'RS'
// One train on the departures board. Times are written as hhmm: 905 is 09:05.
pub struct Train {
    pub to: String,
    pub leaves: u32,
}

// The position of the first train on the board that goes to `to` and leaves at
// `now` or later, or None when there is no such train.
pub fn next_train(trains: &[Train], to: &str, now: u32) -> Option<usize> {
    None
}
RS
fi
