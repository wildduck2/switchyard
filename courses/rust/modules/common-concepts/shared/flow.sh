# the control-flow lesson's programs, one package each in /home/learner/lab/flow
@include mk.sh
mk /home/learner/lab/flow/parity <<'RS'
fn main() {
    for number in 1..=6 {
        if number % 2 {
            println!("{number} is odd");
        } else {
            println!("{number} is even");
        }
    }
}
RS
mk /home/learner/lab/flow/countdown <<'RS'
fn main() {
    let mut number = 5;

    while number != 0 {
        println!("{number}!");

        number -= 1;
    }

    println!("LIFTOFF!!!");
}
RS
mk /home/learner/lab/flow/readings <<'RS'
fn main() {
    // one row of hourly readings per day; a negative reading means the sensor failed
    let readings = [[12, 15, 11], [14, -1, 13], [16, 18, 17]];
    let mut total = 0;

    for (day, hours) in readings.into_iter().enumerate() {
        for (hour, value) in hours.into_iter().enumerate() {
            if value < 0 {
                println!("bad reading on day {day}, hour {hour}");
                break;
            }
            total += value;
        }
    }

    println!("total before the bad reading: {total}");
}
RS
