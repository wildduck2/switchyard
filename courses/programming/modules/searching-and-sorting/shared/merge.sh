# the merge sort lesson's packages in /home/learner/lab/searching-and-sorting: a library and a program
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/searching-and-sorting/platforms/src/lib.rs ]; then
  lib /home/learner/lab/searching-and-sorting/platforms
  cat > /home/learner/lab/searching-and-sorting/platforms/src/lib.rs <<'RS'
// Merges the departure times of two platforms, each list already in order,
// into one list in order that keeps every time, repeated times included.
pub fn merge(a: &[u32], b: &[u32]) -> Vec<u32> {
    Vec::new()
}
RS
fi
mk /home/learner/lab/searching-and-sorting/rainfall <<'RS'
// merges two sorted lists into one sorted list
fn merge(left: &[u32], right: &[u32]) -> Vec<u32> {
    let mut merged = Vec::new();
    let mut i = 0; // the next item of left to look at
    let mut j = 0; // the next item of right to look at
    while i < left.len() && j < right.len() {
        if left[i] <= right[j] {
            merged.push(left[i]);
            i += 1;
        } else {
            merged.push(right[j]);
            j += 1;
        }
    }
    // one list has run out, and the rest of the other is already in order
    merged.extend_from_slice(&left[i..]);
    merged.extend_from_slice(&right[j..]);
    merged
}

fn merge_sort(list: &[u32]) -> Vec<u32> {
    if list.len() == 0 {
        return list.to_vec();
    }
    let mid = list.len() / 2;
    let left = merge_sort(&list[..mid]);
    let right = merge_sort(&list[mid..]);
    merge(&left, &right)
}

fn main() {
    // millimetres of rain on each day of a fortnight
    let rain = [4, 0, 12, 7, 0, 3, 25, 9, 1, 0, 6, 15, 2, 8];
    let sorted = merge_sort(&rain);
    println!("sorted: {:?}", sorted);
    println!("driest {} mm, wettest {} mm", sorted[0], sorted[sorted.len() - 1]);
}
RS
