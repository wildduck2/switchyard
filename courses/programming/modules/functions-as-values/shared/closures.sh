# the closures lesson's packages in /home/learner/lab/functions-as-values: a program to fix, and a
# library whose functions the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/functions-as-values/hot_days <<'RS'
// Counts the temperatures that pass a test.
fn count_matching(temps: &[i32], test: impl Fn(i32) -> bool) -> usize {
    let mut count = 0;
    for t in temps {
        if test(*t) {
            count += 1;
        }
    }
    count
}

fn main() {
    // the midday temperature of each day, in degrees Celsius
    let temps = [12, 31, 27, 8, 33, 19, 25, 6];
    let hot = 26;
    fn is_hot(t: i32) -> bool {
        t > hot
    }
    println!("hot days: {}", count_matching(&temps, is_hot));
}
RS
lib /home/learner/lab/functions-as-values/matching
[ -e /home/learner/lab/functions-as-values/matching/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/matching/src/lib.rs <<'RS'
// How many items of the list pass the test.
pub fn count_matching(list: &[i32], test: impl Fn(i32) -> bool) -> usize {
    todo!()
}

// A new list of the items that pass the test, in the order they came.
pub fn keep_matching(list: &[i32], test: impl Fn(i32) -> bool) -> Vec<i32> {
    todo!()
}
RS
