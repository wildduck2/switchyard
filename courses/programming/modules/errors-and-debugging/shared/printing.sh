# the print-debugging lesson's programs, one package each in /home/learner/lab/errors-and-debugging
@include mk.sh
mk /home/learner/lab/errors-and-debugging/loan <<'RS'
fn main() {
    let mut owed = 500;
    for month in 1..=6 {
        let interest = owed / 50;
        // month 3 is a payment holiday: no payment, but the interest is still added
        if month == 3 {
            owed = owed + interest;
        } else {
            owed = owed + interest - 80;
        }
    }
    println!("still owed after 6 months: {}", owed);
}
RS
mk /home/learner/lab/errors-and-debugging/fahrenheit <<'RS'
fn to_fahrenheit(celsius: i32) -> i32 {
    celsius * (9 / 5) + 32
}

fn main() {
    println!("-40 C is {} F", to_fahrenheit(-40));
    println!("0 C is {} F", to_fahrenheit(0));
    println!("25 C is {} F", to_fahrenheit(25));
    println!("100 C is {} F", to_fahrenheit(100));
}
RS
