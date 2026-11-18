# the validating-input lesson's packages, one each in /home/learner/lab/errors-as-values
@include mk.sh
@include lib.sh
if [ ! -e /home/learner/lab/errors-as-values/seats/src/lib.rs ]; then
  lib /home/learner/lab/errors-as-values/seats
  cat > /home/learner/lab/errors-as-values/seats/src/lib.rs <<'RS'
// the seat number in `text`, as a passenger typed it when booking; a seat is a whole number
// from 1 to 80, written with the digits 0 to 9 only, and spaces before and after it are fine
pub fn parse_seat(text: &str) -> Result<u32, String> {
    match text.parse::<u32>() {
        Ok(seat) => Ok(seat),
        Err(error) => Err(format!("{text:?} is not a seat: {error}")),
    }
}
RS
fi
mk /home/learner/lab/errors-as-values/signup <<'RS'
// a username may have 3 to 15 characters, each a lowercase letter a to z, a digit or _
fn check_username(name: &str) -> Result<(), String> {
    // this only refuses the one problem its writer thought of
    if name.contains(' ') {
        return Err(String::from("no spaces, please"));
    }
    Ok(())
}

fn main() {
    let names = [
        "ana_b",
        "li",
        "kofi99",
        "Admin",
        "admin\u{200b}",
        "rosa.m",
        "a_very_long_username_indeed",
        "sam lee",
        "jo_3",
    ];

    for name in names {
        match check_username(name) {
            Ok(()) => println!("{name:?}: accepted"),
            Err(message) => println!("{name:?}: refused: {message}"),
        }
    }
}
RS
