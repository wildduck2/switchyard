# the for-and-ranges lesson's programs, one package each in /home/learner/lab/repetition
@include mk.sh
mk /home/learner/lab/repetition/eight_times <<'RS'
fn main() {
    // the 8 times table, from 8 x 1 up to 8 x 10
    for n in 1..10 {
        println!("8 x {} = {}", n, 8 * n);
    }
}
RS
mk /home/learner/lab/repetition/new_year <<'RS'
fn main() {
    let mut seconds = 10;

    while seconds > 0 {
        println!("{}", seconds);
        seconds -= 1;
    }

    println!("Happy New Year!");
}
RS
mk /home/learner/lab/repetition/trains <<'RS'
fn main() {
    // a train leaves at 9:00 and then every 12 minutes, until the last one before 10:00
    println!("Trains from 9:00 to 10:00:");
    // TODO: print each departure time, 9:00, 9:12 and so on, one per line
}
RS
