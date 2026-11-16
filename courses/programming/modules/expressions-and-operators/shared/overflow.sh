# the when-a-number-does-not-fit lesson's task packages, in /home/learner/lab/expressions-and-operators
@include mk.sh
mk /home/learner/lab/expressions-and-operators/trial_length <<'RS'
fn main() {
    // a 365-day trial, counted in milliseconds
    let trial: i32 = 365 * 24 * 60 * 60 * 1000;
    println!("milliseconds in 365 days: {trial}");
}
RS
mk /home/learner/lab/expressions-and-operators/battery <<'RS'
fn main() {
    // a drone's battery charge in percent; it can never go below 0
    let mut charge: u8 = 20;
    println!("charge: {charge}");

    // the next flight uses 35 percent
    charge -= 35;
    println!("charge: {charge}");
}
RS
