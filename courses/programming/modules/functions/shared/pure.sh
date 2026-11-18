# the pure-functions-and-side-effects lesson's programs, one package each in /home/learner/lab/functions
@include mk.sh
mk /home/learner/lab/functions/shipping <<'RS'
fn main() {
    let order = 2400;
    println!("Order: {} cents", order);
    print_shipping(3);
    // the total should include the shipping, but print_shipping gives nothing back
    println!("Total: {} cents", order);
}

/// Prints what shipping a parcel costs: 500 cents for the first kilogram, and 150 for each one after it.
fn print_shipping(weight_kg: u32) {
    let cost = 500 + (weight_kg - 1) * 150;
    println!("Shipping: {} cents", cost);
}
RS
mk /home/learner/lab/functions/highest <<'RS'
fn main() {
    let monday = 14;
    let tuesday = 19;
    let wednesday = 17;
    println!("Warmer of Monday and Tuesday: {}", larger(monday, tuesday));
    let warmest = highest(monday, tuesday, wednesday);
    println!("Warmest of the three days: {}", warmest);
}

/// The larger of two temperatures.
fn larger(a: i32, b: i32) -> i32 {
    if a > b { a } else { b }
}

/// The highest of three temperatures.
fn highest(a: i32, b: i32, c: i32) -> i32 {
    0
}
RS
