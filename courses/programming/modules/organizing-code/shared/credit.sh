# the code-other-people-wrote lesson's packages in /home/learner/lab/organizing-code: a program with a
# function adapted from the Rust Book and no credit or licence, and a library with a copied function
# that has a bug no test has caught
@include mk.sh
@include lib.sh
mk /home/learner/lab/organizing-code/top_scores <<'RS'
fn largest<T: PartialOrd>(list: &[T]) -> &T {
    let mut largest = &list[0];

    for item in list {
        if item > largest {
            largest = item;
        }
    }

    largest
}

fn main() {
    let scores = vec![34, 50, 25, 100, 65];
    println!("top score: {}", largest(&scores));
    let grades = vec!['C', 'A', 'B'];
    println!("last grade in the alphabet: {}", largest(&grades));
}
RS
lib /home/learner/lab/organizing-code/leap_years
[ -e /home/learner/lab/organizing-code/leap_years/src/lib.rs ] || cat > /home/learner/lab/organizing-code/leap_years/src/lib.rs <<'RS'
// copied from an answer on a programming forum
/// Whether `year` has a 29 February.
pub fn is_leap_year(year: u32) -> bool {
    year % 4 == 0
}

/// How many days `year` has.
pub fn days_in_year(year: u32) -> u32 {
    if is_leap_year(year) { 366 } else { 365 }
}
RS
