# the borrow-scopes lesson's programs, one package each in /home/learner/lab/own
@include mk.sh
mk /home/learner/lab/own/evens <<'RS'
fn main() {
    let mut numbers = vec![1, 2, 3, 4];
    for n in &numbers {
        if n % 2 == 0 {
            numbers.push(n * 10);
        }
    }
    println!("{numbers:?}");
}
RS
mk /home/learner/lab/own/journal <<'RS'
fn main() {
    let mut log = String::from("start");
    let before = &log;
    log.push_str(", step");
    println!("before: {before}");
    println!("after: {log}");
}
RS
mk /home/learner/lab/own/stamp <<'RS'
fn main() {
    let mut stamps: Vec<usize> = Vec::new();
    for _ in 0..4 {
        Vec::push(&mut stamps, stamps.len());
    }
    println!("{stamps:?}");
}
RS
