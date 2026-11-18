# the command-line-arguments lesson's programs, one package each in /home/learner/lab/input-and-output
@include mk.sh
mk /home/learner/lab/input-and-output/times_table <<'RS'
use std::env;

// prints the times table of the number in the first argument, from 1 to 10
fn main() {
    let args: Vec<String> = env::args().collect();
    let number: u32 = args[1].parse().unwrap();
    for i in 1..=10 {
        println!("{number} x {i} = {}", number * i);
    }
}
RS
mk /home/learner/lab/input-and-output/add_up <<'RS'
use std::env;

// adds up the whole numbers given as arguments: `add_up 3 4 5` prints 12
fn main() {
    let args: Vec<String> = env::args().collect();
    todo!("add up the numbers after args[0]: {args:?}")
}
RS
