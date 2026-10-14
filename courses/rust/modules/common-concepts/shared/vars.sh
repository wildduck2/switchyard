# the variables-and-mutability lesson's programs, one package each in /home/learner/lab/vars
@include mk.sh
mk /home/learner/lab/vars/counter <<'RS'
fn main() {
    let count = 0;
    for day in ["Mon", "Tue", "Wed"] {
        println!("{day}");
        count += 1;
    }
    println!("{count} days");
}
RS
mk /home/learner/lab/vars/letters <<'RS'
fn main() {
    let mut name = "  Ferris  ";
    name = name.trim();
    name = name.len();
    println!("{name} letters");
}
RS
mk /home/learner/lab/vars/speed <<'RS'
const max_speed = 120;

fn main() {
    let speed = 135;
    if speed > max_speed {
        println!("{} km/h over the limit", speed - max_speed);
    }
}
RS
