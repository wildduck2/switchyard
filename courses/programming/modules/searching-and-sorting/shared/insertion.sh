# the insertion sort lesson's packages in /home/learner/lab/searching-and-sorting: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/searching-and-sorting/race <<'RS'
// sorts the times from the fastest to the slowest with an insertion sort
fn insertion_sort(times: &mut [u32]) {
    for i in 1..times.len() {
        let mut j = i;
        while times[j - 1] > times[j] && j > 0 {
            times.swap(j - 1, j);
            j -= 1;
        }
    }
}

fn main() {
    // a 400 m race: each runner's time in seconds, in lane order
    let mut times = [61, 58, 64, 57, 70, 59];
    insertion_sort(&mut times);
    println!("gold {} s, silver {} s, bronze {} s", times[0], times[1], times[2]);
    println!("all: {:?}", times);
}
RS
if [ ! -e /home/learner/lab/searching-and-sorting/relay/src/lib.rs ]; then
  lib /home/learner/lab/searching-and-sorting/relay
  cat > /home/learner/lab/searching-and-sorting/relay/src/lib.rs <<'RS'
// Sorts the runners by their time in seconds, the second part of each tuple,
// fastest first, with an insertion sort written by hand. Runners with the same
// time keep the order they were in.
pub fn sort_by_time(runners: &mut [(&str, u32)]) {
}
RS
fi
