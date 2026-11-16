# the a-method-for-any-bug lesson's programs, one package each in /home/learner/lab/errors-and-debugging
@include mk.sh
mk /home/learner/lab/errors-and-debugging/fines <<'RS'
// A late book costs 20 cents a day for the first 7 days, then 50 cents
// for each day after that, and never more than 1000 cents in all.
fn fine(days: u32) -> u32 {
    let cents = if days <= 7 {
        days * 20
    } else {
        days * 50
    };
    if cents > 1000 {
        1000
    } else {
        cents
    }
}

fn show(days: u32) {
    println!("days late: {}, fine: {} cents", days, fine(days));
}

fn main() {
    show(0);
    show(1);
    show(7);
    show(8);
    show(10);
    show(30);
}
RS
mk /home/learner/lab/errors-and-debugging/parking <<'RS'
// Parking is free for the first hour. After that, every hour that has
// started costs 2, and a day never costs more than 10.
fn fee(minutes: u32) -> u32 {
    let hours = minutes / 60;
    let paid_hours = if hours > 1 { hours - 1 } else { 0 };
    let cost = paid_hours * 2;
    if cost > 10 { 10 } else { cost }
}

fn show(minutes: u32) {
    println!("{} minutes: {}", minutes, fee(minutes));
}

fn main() {
    show(30);
    show(60);
    show(61);
    show(150);
    show(600);
}
RS
