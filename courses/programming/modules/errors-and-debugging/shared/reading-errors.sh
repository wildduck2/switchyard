# the reading-a-compiler-error lesson's programs, one package each in /home/learner/lab/errors-and-debugging
@include mk.sh
mk /home/learner/lab/errors-and-debugging/steps <<'RS'
fn main() {
    let mut steps = 0;
    for day in 1..=5 {
        steps = steps + 2000 + day * 100;
        if steps > 5000 {
            println!("day {}: goal reached", day);
    }
    println!("total: {} steps", steps);
}
RS
mk /home/learner/lab/errors-and-debugging/recipe <<'RS'
// the amounts are for 4 people, so each one is multiplied by people / 4
fn scaled(amount: u32, people: u32) -> u32 {
    amount * people / 4;
}

fn main() {
    let people = 6;
    println!("flour: {} g", scaled(500, peple));
    println!("sugar: {} g", scaled(200));
    println!("eggs: {}", scaled(4, people));
}
RS
