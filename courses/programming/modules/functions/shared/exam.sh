# the functions exam's programs, one package each in /home/learner/lab/functions/exam
@include mk.sh
mk /home/learner/lab/functions/exam/fares <<'RS'
fn main() {
    let zones = 3;
    let base_fare = 2;
    println!("Adult: {}", fare(zones));
    println!("Child: {}", child_fare(zones));
    println!("Base fare: {}", base_fare);
}

/// An adult fare: the base fare, plus 1 for every zone.
fn fare(zones: u32) -> u32 {
    base_fare + zones;
}

/// A child pays half the adult fare, rounded down.
fn child_fare(zones: u32) -> u32 {
    fare(zones) / 2
}
RS
mk /home/learner/lab/functions/exam/parking <<'RS'
fn main() {
    print_ticket(9, 10);
    print_ticket(9, 12);
    print_ticket(8, 18);
}

/// Prints one ticket: when the car came and left, on a 24-hour clock, and what it pays.
fn print_ticket(arrive: u32, leave: u32) {
    let hours = hours_parked(arrive, leave);
    println!("{} to {}: {} to pay", arrive, leave, parking_charge(hours));
}
RS
mk /home/learner/lab/functions/exam/discount <<'RS'
fn main() {
    let price = 80;
    let sale = discounted(price, 25);
    println!("Total for two: {}", sale + sale);
}

/// The price after taking a percentage off; the amount taken off is rounded down.
fn discounted(price: u32, percent: u32) -> u32 {
    let cut = price * percent / 100;
    println!("Was {}, now {}", price, price - cut);
    price - cut
}
RS
