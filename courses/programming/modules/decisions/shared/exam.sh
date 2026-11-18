# the exam's programs, one package each in /home/learner/lab/decisions/exam
@include mk.sh
mk /home/learner/lab/decisions/exam/leap_year <<'RS'
fn main() {
    let year = 1900;

    if year % 4 == 0 {
        println!("{year} is a leap year");
    } else {
        println!("{year} is not a leap year");
    }
}
RS
mk /home/learner/lab/decisions/exam/fizzbuzz <<'RS'
fn main() {
    let number = 15;

    if number % 3 == 0 {
        println!("Fizz");
    } else if number % 5 == 0 {
        println!("Buzz");
    } else if number % 15 == 0 {
        println!("FizzBuzz");
    } else {
        println!("{number}");
    }
}
RS
mk /home/learner/lab/decisions/exam/season <<'RS'
fn main() {
    let month = 7;
    let mut season = "unknown";

    if month == 12 || month == 1 || month == 2 {
        season = "winter";
    } else if month >= 3 && month <= 5 {
        season = "spring";
    } else if month >= 6 && month <= 8 {
        season = "summer";
    } else if month >= 9 && month <= 11 {
        season = "autumn";
    }

    println!("month {month}: {season}");
}
RS
