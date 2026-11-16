# the arithmetic lesson's task packages, in /home/learner/lab/expressions-and-operators
@include mk.sh
mk /home/learner/lab/expressions-and-operators/average <<'RS'
fn main() {
    // three exam grades; the average is their sum divided by 3
    let maths = 78.0;
    let science = 91.0;
    let history = 86.0;

    let average = maths + science + history / 3.0;

    println!("average grade: {average}");
}
RS
mk /home/learner/lab/expressions-and-operators/receipt <<'RS'
fn main() {
    // prices in cents, so that every amount is a whole number
    let apple_price = 45;
    let bread_price = 250;
    let milk_price = 129;

    // how many of each the customer buys
    let apples = 3;
    let loaves = 2;
    let cartons = 1;

    // the customer pays with a 10 euro note
    let paid = 1000;

    // replace each 0 with an expression that works the amount out
    let total = 0;
    let change = 0;

    println!("total: {total} cents");
    println!("change: {change} cents");
}
RS
mk /home/learner/lab/expressions-and-operators/rainfall <<'RS'
fn main() {
    // rain in whole millimetres on four days
    let monday = 3;
    let tuesday = 0;
    let wednesday = 7;
    let thursday = 7;

    let total = monday + tuesday + wednesday + thursday;
    let days = 4;

    let average = total / days;
    println!("total rainfall: {total} mm");
    println!("average rainfall: {average} mm");
}
RS
