# the examples-first lesson's packages, in /home/learner/lab/problem-solving
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/problem-solving/leap_years/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/leap_years
  cat > /home/learner/lab/problem-solving/leap_years/src/lib.rs <<'RS'
// The calendar's rule: a year is a leap year if it divides by 4, except a year
// that divides by 100, which is not, unless it also divides by 400, which is.

// Whether `year` is a leap year.
pub fn is_leap_year(year: u32) -> bool {
    year % 4 == 0
}

// How many days February has in `year`: 29 in a leap year, 28 otherwise.
pub fn days_in_february(year: u32) -> u32 {
    todo!("the days in February {year}")
}
RS
fi
mk /home/learner/lab/problem-solving/parcel_post <<'RS'
// The price list: "Parcels up to 2 kg cost £4.50. Each extra kilogram, or part
// of one, costs £1.20 more."
fn postage(grams: u32) -> u32 {
    450 + (grams - 2000) / 1000 * 120
}

fn main() {
    // (weight in grams, the price in pence you worked out by hand);
    // replace each 0 with your answer, then run the program
    let examples = [(1500, 0), (2000, 0), (2001, 0), (3000, 0), (3001, 0), (10000, 0)];
    for (grams, expected) in examples {
        let got = postage(grams);
        if got == expected {
            println!("ok     {grams} g: {got}");
        } else {
            println!("WRONG  {grams} g: got {got}, expected {expected}");
        }
    }
}
RS
