# the parameters-and-return-values lesson's programs, one package each in /home/learner/lab/functions
@include mk.sh
mk /home/learner/lab/functions/tiles <<'RS'
fn main() {
    let kitchen = tiles_needed(3, 4);
    let hall = tiles_needed(1, 6);
    println!("Kitchen: {} tiles", kitchen);
    println!("Hall: {} tiles", hall);
    println!("Order {} tiles", kitchen + hall);
}

/// Each square metre of floor takes 4 tiles.
fn tiles_needed(width: u32, length: u32) -> u32 {
    let area = width * length;
    area * 4;
}
RS
mk /home/learner/lab/functions/thermometer <<'RS'
fn main() {
    print_conversion(-40.0);
    print_conversion(0.0);
    print_conversion(21.5);
    print_conversion(100.0);
}

/// Prints one line of the table: a temperature in Celsius and the same one in Fahrenheit.
fn print_conversion(celsius: f64) {
    println!("{:.1} C is {:.1} F", celsius, to_fahrenheit(celsius));
}

/// Turns a temperature in degrees Celsius into degrees Fahrenheit.
fn to_fahrenheit(celsius: f64) -> f64 {
    0.0
}
RS
mk /home/learner/lab/functions/delivery <<'RS'
fn main() {
    println!("Order 12: delivery {}", delivery_cost(12));
    println!("Order 20: delivery {}", delivery_cost(20));
    println!("Order 49: delivery {}", delivery_cost(49));
    println!("Order 50: delivery {}", delivery_cost(50));
}
RS
