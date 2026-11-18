# the and-or-not lesson's task packages, in /home/learner/lab/expressions-and-operators
@include mk.sh
mk /home/learner/lab/expressions-and-operators/ticket_discount <<'RS'
fn main() {
    // children under 12 and people aged 65 or older pay the lower price
    let first = 8;
    let second = 30;
    let third = 70;

    println!("age {first}, lower price: {}", first < 12 && first >= 65);
    println!("age {second}, lower price: {}", second < 12 && second >= 65);
    println!("age {third}, lower price: {}", third < 12 && third >= 65);
}
RS
mk /home/learner/lab/expressions-and-operators/safe_average <<'RS'
fn main() {
    // no readings came in today, so there is nothing to average yet
    let total = 0;
    let count = 0;

    // an average over 30 is high, and there is only an average when there are readings
    let high = total / count > 30 && count > 0;
    println!("{count} readings, high average: {high}");
}
RS
