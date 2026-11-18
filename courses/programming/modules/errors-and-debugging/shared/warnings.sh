# the warnings lesson's programs, one package each in /home/learner/lab/errors-and-debugging
@include mk.sh
mk /home/learner/lab/errors-and-debugging/savings <<'RS'
fn main() {
    let mut balance = 1000;
    for year in 1..=3 {
        let interest = balance * 5 / 100;
        let new_balance = balance + interest;
        println!("after year {}: {}", year, balance);
    }
}
RS
mk /home/learner/lab/errors-and-debugging/water <<'RS'
const GOAL: u32 = 8;

fn glassesLeft(drunk: u32) -> u32 {
    GOAL - drunk
}

fn glasses_to_ml(glasses: u32) -> u32 {
    glasses * 250
}

fn main() {
    let mut drunk = 0;
    let mut reminder = 3;
    while true {
        drunk = drunk + 2;
        println!("{} glasses so far, {} to go", drunk, glassesLeft(drunk));
        if drunk >= GOAL {
            break;
        }
    }
    println!("goal reached");
}
RS
