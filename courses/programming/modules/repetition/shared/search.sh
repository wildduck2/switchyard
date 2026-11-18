# the searching-with-a-loop lesson's programs, one package each in /home/learner/lab/repetition
@include mk.sh
mk /home/learner/lab/repetition/prime <<'RS'
fn main() {
    let number = 221;
    let mut found = false;
    let mut divisor = 0;

    for d in 2..number {
        // TODO: if d divides number, remember d, note that one was found, and stop looking
    }

    if found {
        println!("{} is not prime: {} divides it.", number, divisor);
    } else {
        println!("{} is prime.", number);
    }
}
RS
mk /home/learner/lab/repetition/lift <<'RS'
fn main() {
    // the buttons in a hotel's lift, which has no floor 13
    for floor in 1..=15 {
        print!("{} ", floor);
    }
    println!();
}
RS
mk /home/learner/lab/repetition/wettest <<'RS'
fn main() {
    // rain in millimetres in each month of one year
    let mut wettest_month = 0;
    let mut most_rain = 0;

    for month in 1..=12 {
        let rain = match month {
            1 => 79,
            2 => 61,
            3 => 58,
            4 => 52,
            5 => 55,
            6 => 60,
            7 => 48,
            8 => 66,
            9 => 63,
            10 => 94,
            11 => 102,
            _ => 88,
        };

        if rain > most_rain {
            most_rain = rain;
        }
    }

    println!("The wettest month is month {}, with {} mm.", wettest_month, most_rain);
}
RS
