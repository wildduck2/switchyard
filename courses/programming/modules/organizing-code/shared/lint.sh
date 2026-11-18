# the rustfmt-and-clippy lesson's packages in /home/learner/lab/organizing-code: a program that is
# neither formatted nor lint-clean, and a library with a bug Clippy finds
@include mk.sh
@include lib.sh
mk /home/learner/lab/organizing-code/tidy_receipt <<'RS'
fn total(prices:&Vec<u32>)->u32{
let mut sum=0;
    for i in 0..prices.len() { sum+=prices[i]; }
  return sum;
}

fn money(cents:u32)->String{ format!("{}.{:02}",cents/100,cents%100) }

fn main() {
    let basket = vec![250,120,   310];
        if basket.len() == 0 { println!("empty basket"); return; }
    for price in &basket { println!("- {}", money(*price)); }
    println!("total {}", money(total(&basket)));
}
RS
lib /home/learner/lab/organizing-code/lap_times
[ -e /home/learner/lab/organizing-code/lap_times/src/lib.rs ] || cat > /home/learner/lab/organizing-code/lap_times/src/lib.rs <<'RS'
/// The two times in order, the smaller first.
pub fn in_order(a: u32, b: u32) -> (u32, u32) {
    let mut first = a;
    let mut second = b;
    if first > second {
        first = second;
        second = first;
    }
    (first, second)
}

/// How many of the lap times, in seconds, are from `low` to `high`, both included.
pub fn count_between(times: &Vec<u32>, low: u32, high: u32) -> usize {
    let mut count = 0;
    for i in 0..times.len() {
        if times[i] >= low && times[i] <= high {
            count = count + 1;
        }
    }
    return count;
}
RS
