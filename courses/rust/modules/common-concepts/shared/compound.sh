# the compound-types lesson's programs, one package each in /home/learner/lab/compound
@include mk.sh
mk /home/learner/lab/compound/point <<'RS'
fn main() {
    let point = (3, -4, 12);
    println!("x = {}", point.1);
    println!("y = {}", point.2);
    println!("z = {}", point.3);
}
RS
mk /home/learner/lab/compound/week <<'RS'
fn main() {
    let days: [&str; 5] = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
    println!("{} days, from {} to {}", days.len(), days[0], days[6]);
}
RS
mk /home/learner/lab/compound/pick <<'RS'
use std::io;

fn main() {
    let a = [1, 2, 3, 4, 5];

    println!("Please enter an array index.");

    let mut index = String::new();

    io::stdin()
        .read_line(&mut index)
        .expect("Failed to read line");

    let index: usize = index
        .trim()
        .parse()
        .expect("Index entered was not a number");

    let element = a[index];

    println!("The value of the element at index {index} is: {element}");
}
RS
