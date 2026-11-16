# the changing-a-value lesson's programs, one package each in /home/learner/lab/variables-and-state
@include mk.sh
mk /home/learner/lab/variables-and-state/cinema_seats <<'RS'
fn main() {
    let free_seats = 120;
    println!("Free seats: {free_seats}");
    free_seats = free_seats - 8;
    println!("After the first booking: {free_seats}");
    free_seats = free_seats - 15;
    println!("After the second booking: {free_seats}");
    free_seats = free_seats + 2;
    println!("After a cancellation: {free_seats}");
}
RS
mk /home/learner/lab/variables-and-state/thermometer_log <<'RS'
fn main() {
    let mut city = "Tromso";
    let mut temperature = -3;
    println!("{city} at 06:00: {temperature}");
    // by 12:00 it is 5 degrees warmer
    println!("{city} at 12:00: {temperature}");
    // by 18:00 it is 2 degrees colder than at 12:00
    println!("{city} at 18:00: {temperature}");
}
RS
