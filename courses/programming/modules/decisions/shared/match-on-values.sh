# the Matching values lesson's programs, one package each in /home/learner/lab/decisions
@include mk.sh
mk /home/learner/lab/decisions/month_days <<'RS'
fn main() {
    let month = 4;

    match month {
        1 => println!("month 1 has 31 days"),
        2 => println!("month 2 has 28 days"),
        3 => println!("month 3 has 31 days"),
    }
}
RS
mk /home/learner/lab/decisions/battery_icon <<'RS'
fn main() {
    let battery: u8 = 64;

    if battery <= 10 {
        println!("{battery}%: empty, charge now");
    } else if battery <= 50 {
        println!("{battery}%: low");
    } else if battery <= 99 {
        println!("{battery}%: good");
    } else if battery == 100 {
        println!("{battery}%: full");
    } else {
        println!("{battery} is not a percentage");
    }
}
RS
