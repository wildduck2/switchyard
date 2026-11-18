# the documenting lesson's libraries in /home/learner/lab/organizing-code: one with no documentation that
# asks for it with missing_docs, and one whose example no longer matches its code
@include lib.sh
lib /home/learner/lab/organizing-code/fares
[ -e /home/learner/lab/organizing-code/fares/src/lib.rs ] || cat > /home/learner/lab/organizing-code/fares/src/lib.rs <<'RS'
#![warn(missing_docs)]

pub const BASE_FARE: u32 = 150;

pub const PER_STOP: u32 = 40;

pub fn fare(stops: u32) -> u32 {
    BASE_FARE + stops * PER_STOP
}

pub fn child_fare(stops: u32) -> u32 {
    fare(stops) / 2
}
RS
lib /home/learner/lab/organizing-code/servings
[ -e /home/learner/lab/organizing-code/servings/src/lib.rs ] || cat > /home/learner/lab/organizing-code/servings/src/lib.rs <<'RS'
//! Scaling a recipe from the number of people it was written for to another number.

/// The grams of an ingredient for `to` people, in a recipe written for `from` people.
///
/// The result is rounded down to a whole gram.
///
/// # Examples
///
/// ```
/// use servings::scale;
///
/// assert_eq!(scale(200, 4, 6), 300);
/// assert_eq!(scale(25, 4, 6), 37);
/// ```
pub fn scale(grams: u32, from: u32, to: u32) -> u32 {
    (grams * to + from / 2) / from
}
RS
