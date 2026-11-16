# the counting-and-adding-up lesson's programs, one package each in /home/learner/lab/repetition
@include mk.sh
mk /home/learner/lab/repetition/theatre <<'RS'
fn main() {
    // row 1 of a theatre has 20 seats, and each row has 2 more than the row in front of it
    let rows = 12;
    let mut seats_in_all = 0;

    for row in 1..=rows {
        let seats = 20 + (row - 1) * 2;
        seats_in_all = seats;
    }

    println!("{} rows, {} seats in all", rows, seats_in_all);
}
RS
mk /home/learner/lab/repetition/leap_years <<'RS'
fn main() {
    let first = 1900;
    let last = 2100;
    let mut leap_years = 0;

    for year in first..=last {
        if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
            // TODO: count this year
        }
    }

    println!("{} leap years from {} to {}", leap_years, first, last);
}
RS
