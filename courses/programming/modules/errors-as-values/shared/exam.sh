# the exam's practical packages, one each in /home/learner/lab/errors-as-values/exam
@include mk.sh
@include lib.sh
mk /home/learner/lab/errors-as-values/exam/schedule <<'RS'
use std::num::ParseIntError;

// one line of a heating schedule: the hour it starts at and the temperature to heat to, as text
fn parse_entry(hour: &str, degrees: &str) -> Result<(u32, i32), ParseIntError> {
    let hour = hour.parse::<u32>().unwrap();
    let degrees = degrees.parse::<i32>().unwrap();
    Ok((hour, degrees))
}

fn main() {
    // the schedule as someone typed it in; two of its lines are wrong
    let schedule = [("6", "21"), ("9", "warm"), ("17", "20"), ("", "16"), ("22", "16")];

    for (hour, degrees) in schedule {
        let (hour, degrees) = parse_entry(hour, degrees).unwrap();
        println!("from {hour}:00 heat to {degrees}");
    }
}
RS
if [ ! -e /home/learner/lab/errors-as-values/exam/pins/src/lib.rs ]; then
  lib /home/learner/lab/errors-as-values/exam/pins
  cat > /home/learner/lab/errors-as-values/exam/pins/src/lib.rs <<'RS'
// every way a new PIN can break the bank's rules
#[derive(Debug, PartialEq)]
pub enum PinError {
    // the PIN does not have exactly 4 characters; this is how many it has
    WrongLength(usize),
    // a character that is not one of the digits 0 to 9
    NotADigit(char),
    // one of the PINs everybody tries first
    TooCommon,
}

impl PinError {
    // the error in words a customer understands
    pub fn message(&self) -> String {
        match self {
            PinError::WrongLength(count) => format!("a PIN has 4 digits, not {count}"),
            PinError::NotADigit(c) => format!("use only the digits 0 to 9, not {c:?}"),
            PinError::TooCommon => String::from("that PIN is too easy to guess"),
        }
    }
}

// checks a PIN a customer chose, exactly as they typed it
pub fn check_pin(pin: &str) -> Result<(), PinError> {
    todo!("check the three rules in order")
}
RS
fi
