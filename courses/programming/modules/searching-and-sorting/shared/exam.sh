# the exam's packages in /home/learner/lab/searching-and-sorting/exam: a library and two programs
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/searching-and-sorting/exam/prices/src/lib.rs ]; then
  lib /home/learner/lab/searching-and-sorting/exam/prices
  cat > /home/learner/lab/searching-and-sorting/exam/prices/src/lib.rs <<'RS'
// How many of the prices are below `limit`. `prices` is sorted from the
// lowest to the highest, and may hold the same price more than once.
pub fn count_below(prices: &[u32], limit: u32) -> usize {
    0
}
RS
fi
mk /home/learner/lab/searching-and-sorting/exam/leaderboard <<'RS'
fn main() {
    // the players and their scores, in the order they signed up
    let mut players = vec![
        ("Zoe", 870),
        ("Ben", 920),
        ("Ana", 870),
        ("Kai", 450),
        ("Mia", 920),
        ("Leo", 610),
        ("Eve", 870),
    ];

    // sort the players here: highest score first, and players with the same score by name

    for (place, p) in players.iter().enumerate() {
        println!("{}. {} {}", place + 1, p.0, p.1);
    }
}
RS
mk /home/learner/lab/searching-and-sorting/exam/merge_marks <<'RS'
// merges two sorted lists into one sorted list
fn merge(left: &[u32], right: &[u32]) -> Vec<u32> {
    let mut merged = Vec::new();
    let mut i = 0;
    let mut j = 0;
    while i < left.len() && j < right.len() {
        if left[i] <= right[j] {
            merged.push(left[i]);
            i += 1;
        } else {
            merged.push(right[j]);
            j += 1;
        }
    }
    merged.extend_from_slice(&left[i..]);
    merged
}

// sorts a list by splitting it, sorting both halves and merging them
fn merge_sort(list: &[u32]) -> Vec<u32> {
    if list.len() <= 1 {
        return list.to_vec();
    }
    let mid = list.len() / 2;
    let left = merge_sort(&list[..mid]);
    let right = merge_sort(&list[mid + 1..]);
    merge(&left, &right)
}

fn main() {
    // a class's marks out of 40
    let marks = [29, 10, 14, 37, 13, 22, 35, 18, 40];
    let sorted = merge_sort(&marks);
    println!("{} marks: {:?}", sorted.len(), sorted);
}
RS
