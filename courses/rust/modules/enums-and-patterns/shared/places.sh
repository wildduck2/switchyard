# the pattern-places-and-refutability lesson's programs, one package each in /home/learner/lab/variants
@include mk.sh
mk /home/learner/lab/variants/bounds <<'RS'
fn min_max(values: &[i32]) -> (i32, i32) {
    let mut lo = values[0];
    let mut hi = values[0];
    for &v in values {
        lo = lo.min(v);
        hi = hi.max(v);
    }
    (lo, hi)
}

fn span(range: (i32, i32)) -> i32 {
    range.1 - range.0
}

fn main() {
    let values = [4, -2, 9, 3];
    let range = min_max(&values);
    println!("from {} to {}", range.0, range.1);
    println!("span {}", span(range));
}
RS
mk /home/learner/lab/variants/shout <<'RS'
fn first_upper(words: &[&str]) -> String {
    let Some(first) = words.first();
    first.to_uppercase()
}

fn main() {
    println!("{}", first_upper(&["alpha", "beta"]));
    println!("{}", first_upper(&[]));
}
RS
mk /home/learner/lab/variants/roster <<'RS'
fn main() {
    let scores = [("ada", 92), ("grace", 87), ("linus", 9)];
    for entry in scores {
        if let (name, score) = entry {
            println!("{name}: {score}");
        }
    }
}
RS
