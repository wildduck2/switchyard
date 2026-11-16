# the exam's practical programs, one package each in /home/learner/lab/variables-and-state/exam
@include mk.sh
mk /home/learner/lab/variables-and-state/exam/parking_meter <<'RS'
const minutes_per_coin = 15;

fn main() {
    let minutes = 0;
    println!("Minutes left: {minutes}");
    minutes += 2 * minutes_per_coin;
    println!("After two coins: {minutes}");
    minutes -= 10;
    println!("Ten minutes later: {minutes}");
}
RS
mk /home/learner/lab/variables-and-state/exam/bookshelf <<'RS'
fn main() {
    let mut top = "atlas";
    let mut middle = "cookbook";
    let mut bottom = "dictionary";
    println!("Before: {top}, {middle}, {bottom}");
    // move every book down one shelf; the bottom book goes up to the top
    println!("After: {top}, {middle}, {bottom}");
}
RS
mk /home/learner/lab/variables-and-state/exam/savings_plan <<'RS'
const WEEKLY_SAVING: u32 = 15;

fn main() {
    let mut saved = 40;
    println!("Saved so far: {saved}");
    // add one week of saving three times, and print the total after each week
}
RS
