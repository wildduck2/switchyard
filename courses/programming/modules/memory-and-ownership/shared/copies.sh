# the clone-and-copy lesson's programs, one package each in /home/learner/lab/memory-and-ownership
@include mk.sh
mk /home/learner/lab/memory-and-ownership/readings <<'RS'
struct Reading {
    hour: u32,
    celsius: i32,
}

fn describe(reading: Reading) -> String {
    format!("{}:00 {} C", reading.hour, reading.celsius)
}

fn main() {
    let morning = Reading { hour: 8, celsius: 14 };
    let mut later = morning;
    later.hour = 9;
    later.celsius = 16;
    println!("{}", describe(morning));
    println!("{}", describe(later));
    println!("change: {} degrees", later.celsius - morning.celsius);
}
RS
mk /home/learner/lab/memory-and-ownership/sale_prices <<'RS'
fn halve(prices: &mut Vec<u32>) {
    for price in prices {
        *price /= 2;
    }
}

fn main() {
    let prices = vec![40, 18, 7];
    let mut sale = prices;
    halve(&mut sale);
    println!("before: {prices:?}");
    println!("in the sale: {sale:?}");
}
RS
