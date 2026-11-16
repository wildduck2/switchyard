# the division-and-remainder lesson's task packages, in /home/learner/lab/expressions-and-operators
@include mk.sh
mk /home/learner/lab/expressions-and-operators/film_length <<'RS'
fn main() {
    // a film's length in minutes
    let film = 135;

    // replace each 0: the whole hours, then the minutes left over
    let hours = 0;
    let minutes = 0;

    println!("{film} minutes is {hours} h {minutes} min");
}
RS
mk /home/learner/lab/expressions-and-operators/arrival <<'RS'
fn main() {
    // the night train leaves at 22:40, and the trip takes 315 minutes
    let departure_hour = 22;
    let departure_minute = 40;
    let trip = 315;

    // minutes since midnight on the day it leaves, when it arrives
    let total = departure_hour * 60 + departure_minute + trip;

    let hour = total / 60;
    let minute = total % 60;
    println!("arrives at {hour}:{minute}");
}
RS
