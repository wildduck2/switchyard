# the comparing-values lesson's task packages, in /home/learner/lab/expressions-and-operators
@include mk.sh
mk /home/learner/lab/expressions-and-operators/ride_height <<'RS'
fn main() {
    // riders must be at least 120 cm tall
    let min_height = 120;

    let first = 119;
    let second = 120;
    let third = 135;

    println!("{first} cm may ride: {}", first > min_height);
    println!("{second} cm may ride: {}", second > min_height);
    println!("{third} cm may ride: {}", third > min_height);
}
RS
mk /home/learner/lab/expressions-and-operators/speed_limit <<'RS'
fn main() {
    // the limit on this road, in kilometres per hour
    let limit = 100;
    // the speed a camera measured
    let speed = 87.5;

    let too_fast = speed > limit;
    println!("speed {speed}, limit {limit}, too fast: {too_fast}");
}
RS
