# the exam's practical packages, in /home/learner/lab/expressions-and-operators/exam
@include mk.sh
mk /home/learner/lab/expressions-and-operators/exam/split_bill <<'RS'
fn main() {
    // a restaurant bill in cents, shared equally by a group of friends
    let bill = 8650;
    let friends = 4;

    // replace each 0: what each friend pays in whole cents, and the cents nobody pays
    let share = 0;
    let left_over = 0;

    println!("each pays {share} cents");
    println!("{left_over} cents left over");
}
RS
mk /home/learner/lab/expressions-and-operators/exam/free_entry <<'RS'
fn main() {
    // a museum is free for children under 6, for people aged 65 or older,
    // and for everyone on day 7, a Sunday
    let age = 40;
    let day = 7;

    // replace the value of free with a condition built from age and day
    let free = false;

    println!("age {age} on day {day}, free: {free}");
}
RS
mk /home/learner/lab/expressions-and-operators/exam/phone_plan <<'RS'
fn main() {
    // a year of a phone plan: 12 months at 1999 cents, with 15 percent off
    let yearly = {
        let months = 12;
        let price = 1999;
        let full = months * price;
        full - full * 15 / 100;
    };

    // the data that 2 GB a day comes to in a year, in bytes
    let bytes = 365 * 2 * 1_000_000_000;

    // one loyalty point for every whole euro the year costs
    let points = 0;
    points += yearly / 100;

    println!("a year costs {yearly} cents");
    println!("data: {bytes} bytes");
    println!("points: {points}");
}
RS
