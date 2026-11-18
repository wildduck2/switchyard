# the repetition exam's programs, one package each in /home/learner/lab/repetition/exam
@include mk.sh
mk /home/learner/lab/repetition/exam/training <<'RS'
fn main() {
    // a training plan: 10 km in week 1, and 3 km more each week after that
    let weeks = 8;

    // TODO: print each week's distance, then the total and how many weeks are over 20 km
}
RS
mk /home/learner/lab/repetition/exam/first_square <<'RS'
fn main() {
    let target = 2026;

    // TODO: find the smallest whole number whose square is more than target
    let first = 0;

    println!("{} is the first number whose square is more than {}: {}", first, target, first * first);
}
RS
mk /home/learner/lab/repetition/exam/goal <<'RS'
fn main() {
    // put 15 aside every week until the goal is reached
    let goal = 100;
    let mut saved = 0;
    let mut weeks = 0;

    while saved < goal {
        weeks += 1;
        println!("week {}: {} saved", weeks, saved);
    }

    println!("The goal of {} is reached after {} weeks, with {} saved.", goal, weeks, saved);
}
RS
