# the while-loops lesson's programs, one package each in /home/learner/lab/repetition
@include mk.sh
mk /home/learner/lab/repetition/digit_sum <<'RS'
fn main() {
    let number = 2026;
    let mut rest = number;
    let mut sum = 0;

    while rest > 0 {
        // TODO: add the last digit of rest to sum, then take that digit off rest
    }

    println!("The digits of {} add up to {}.", number, sum);
}
RS
mk /home/learner/lab/repetition/battery <<'RS'
fn main() {
    // a phone at 100% battery, and every video call uses 18% of it
    let mut battery = 100;
    let mut calls = 0;

    loop {
        if battery < 25 {
            break;
        }
        battery -= 18;
        calls += 1;
        println!("call {}: {}% left", calls, battery);
    }

    println!("{} calls, and the battery is at {}%.", calls, battery);
}
RS
