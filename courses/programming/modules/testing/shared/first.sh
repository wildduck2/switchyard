# the first-test lesson's programs, one package each in /home/learner/lab/testing
@include mk.sh
mk /home/learner/lab/testing/celsius <<'RS'
// turns a temperature in degrees Celsius into degrees Fahrenheit
fn to_fahrenheit(celsius: i32) -> i32 {
    celsius * 9 / 5 + 32
}

fn main() {
    for celsius in [-40, 0, 37, 100] {
        println!("{celsius} C is {} F", to_fahrenheit(celsius));
    }
}
RS
mk /home/learner/lab/testing/fare_checks <<'RS'
// under 5 travel free, 5 to 15 pay the child fare, 16 and over pay the full fare
fn fare(age: u32) -> u32 {
    if age < 5 {
        0
    } else if age < 16 {
        150
    } else {
        300
    }
}

fn main() {
    // checking by eye: each line should show the same number twice
    println!("age 4 pays {} (should be 0)", fare(4));
    println!("age 5 pays {} (should be 150)", fare(5));
    println!("age 15 pays {} (should be 150)", fare(15));
    println!("age 16 pays {} (should be 300)", fare(16));
}
RS
