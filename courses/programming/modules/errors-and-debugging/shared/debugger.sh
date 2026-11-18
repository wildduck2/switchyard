# the debugger lesson's program, in /home/learner/lab/errors-and-debugging/thermo
@include mk.sh
mk /home/learner/lab/errors-and-debugging/thermo <<'RS'
// the temperature the thermometer read at each hour of the day
fn reading(hour: u32) -> u32 {
    8 + hour * 7 % 11
}

fn main() {
    let mut lowest = 0;
    let mut highest = 0;
    for hour in 0..24 {
        let temp = reading(hour);
        if temp < lowest {
            lowest = temp;
        }
        if temp > highest {
            highest = temp;
        }
    }
    println!("lowest: {}", lowest);
    println!("highest: {}", highest);
}
RS
