# the result lesson's packages, one each in /home/learner/lab/errors-as-values
@include mk.sh
@include lib.sh
mk /home/learner/lab/errors-as-values/thermometer <<'RS'
fn main() {
    // the thermometer's readings, as text; one did not arrive right
    let readings = ["18", "21", "--", "24"];

    for text in readings {
        let degrees: i32 = text.parse::<i32>();
        println!("{degrees} degrees");
    }
}
RS
mk /home/learner/lab/errors-as-values/booking <<'RS'
// books `wanted` seats on a train that has `free` seats left, and gives back how many stay free
fn book(free: u32, wanted: u32) -> Result<u32, String> {
    if wanted > free {
        return Err(format!("only {free} seats are left"));
    }
    Ok(free - wanted)
}

fn main() {
    let free = 5;

    book(free, 2);
    println!("booked");

    book(free, 8);
    println!("booked");
}
RS
if [ ! -e /home/learner/lab/errors-as-values/grades/src/lib.rs ]; then
  lib /home/learner/lab/errors-as-values/grades
  cat > /home/learner/lab/errors-as-values/grades/src/lib.rs <<'RS'
// the letter grade for an exam score from 0 to 100:
// 90 and up is 'A', 80 to 89 is 'B', 70 to 79 is 'C', 60 to 69 is 'D', and below 60 is 'F'.
// A score above 100 is a mistake, and gives an error that says so.
pub fn grade(score: u32) -> Result<char, String> {
    todo!("give back Ok with the grade, or Err with a message")
}
RS
fi
