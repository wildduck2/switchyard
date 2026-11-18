# the off-by-one-and-runaway-loops lesson's programs, one package each in /home/learner/lab/repetition
@include mk.sh
mk /home/learner/lab/repetition/fence <<'RS'
fn main() {
    // a fence needs a post at the start, one at the end, and one at every metre between
    let length = 12;
    let mut posts = 0;

    for metre in 1..length {
        println!("post at {} m", metre);
        posts += 1;
    }

    println!("{} posts for {} metres of fence", posts, length);
}
RS
mk /home/learner/lab/repetition/boiling <<'RS'
fn main() {
    // water at 20 degrees that gets 15 degrees hotter every minute
    let mut temperature = 20;
    let mut minutes = 0;

    loop {
        temperature += 15;
        minutes += 1;
        println!("minute {}: {} degrees", minutes, temperature);
        if temperature == 100 {
            break;
        }
    }

    println!("The water boils after {} minutes, at {} degrees.", minutes, temperature);
}
RS
mk /home/learner/lab/repetition/microwave <<'RS'
fn main() {
    let mut seconds: u32 = 5;

    while seconds >= 0 {
        println!("{}", seconds);
        seconds -= 1;
    }

    println!("Beep!");
}
RS
