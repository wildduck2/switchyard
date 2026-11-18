# the selection sort lesson's packages in /home/learner/lab/searching-and-sorting: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/searching-and-sorting/exam_marks <<'RS'
// sorts the marks from lowest to highest with a selection sort
fn selection_sort(list: &mut [u32]) {
    let n = list.len();
    for i in 0..n {
        let mut smallest = 0;
        for j in i + 1..n {
            if list[j] < list[smallest] {
                smallest = j;
            }
        }
        list.swap(i, smallest);
    }
}

fn main() {
    // a class's marks out of 40
    let mut marks = [29, 10, 14, 37, 13, 22, 35, 18];
    selection_sort(&mut marks);
    println!("sorted: {:?}", marks);
    println!("lowest {}, highest {}", marks[0], marks[marks.len() - 1]);
}
RS
if [ ! -e /home/learner/lab/searching-and-sorting/leaderboard/src/lib.rs ]; then
  lib /home/learner/lab/searching-and-sorting/leaderboard
  cat > /home/learner/lab/searching-and-sorting/leaderboard/src/lib.rs <<'RS'
// Sorts a game's scores from the highest to the lowest, in place,
// with a selection sort written by hand.
pub fn sort_high_to_low(scores: &mut [u32]) {
}
RS
fi
