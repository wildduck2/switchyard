# the match lesson's programs, one package each in /home/learner/lab/variants
@include mk.sh
mk /home/learner/lab/variants/coins <<'RS'
#[derive(Debug, Clone, Copy)]
enum Coin {
    Penny,
    Nickel,
    Dime,
    Quarter,
    HalfDollar,
}

fn value_in_cents(coin: Coin) -> u32 {
    match coin {
        Coin::Penny => 1,
        Coin::Nickel => 5,
        Coin::Dime => 10,
        Coin::Quarter => 25,
    }
}

fn main() {
    let purse = [
        Coin::HalfDollar,
        Coin::Quarter,
        Coin::Dime,
        Coin::Nickel,
        Coin::Penny,
    ];
    let mut total = 0;
    for coin in purse {
        println!("{coin:?} {}", value_in_cents(coin));
        total += value_in_cents(coin);
    }
    println!("total {total}");
}
RS
mk /home/learner/lab/variants/shapes <<'RS'
use std::f64::consts::PI;

enum Shape {
    Circle { r: f64 },
    Rect { w: f64, h: f64 },
    Triangle { base: f64, height: f64 },
}

impl Shape {
    fn area(&self) -> f64 {
        todo!()
    }
}

fn main() {
    let shapes = [
        Shape::Circle { r: 1.0 },
        Shape::Rect { w: 2.0, h: 3.0 },
        Shape::Triangle {
            base: 4.0,
            height: 2.5,
        },
    ];
    for shape in &shapes {
        println!("{:.2}", shape.area());
    }
}
RS
mk /home/learner/lab/variants/dice <<'RS'
fn action(roll: u8) -> String {
    match roll {
        _ => String::from("move"),
        3 => String::from("fancy hat"),
        7 => String::from("lose hat"),
    }
}

fn main() {
    for roll in [3, 5, 7, 12] {
        println!("{roll}: {}", action(roll));
    }
}
RS
