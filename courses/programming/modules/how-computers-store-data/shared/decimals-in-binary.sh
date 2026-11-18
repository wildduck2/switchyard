# the Decimals in binary lesson's programs, one package each in /home/learner/lab/how-computers-store-data
@include mk.sh
mk /home/learner/lab/how-computers-store-data/jug <<'RS'
fn main() {
    // fill a 2 litre jug with a 0.2 litre cup, and count the cups
    let mut litres = 0.0;
    let mut cups = 0;
    while litres < 2.0 {
        litres = litres + 0.2;
        cups = cups + 1;
    }
    println!("{cups} cups fill the jug");
}
RS
mk /home/learner/lab/how-computers-store-data/till <<'RS'
fn main() {
    // a coffee costs 2.30, and the customer pays with coins of 2.00, 0.20 and 0.10
    let price = 2.3;
    let paid = 2.0 + 0.2 + 0.1;
    if paid == price {
        println!("paid in full");
    } else if paid > price {
        println!("change due: {}", paid - price);
    } else {
        println!("still owed: {}", price - paid);
    }
}
RS
mk /home/learner/lab/how-computers-store-data/cents <<'RS'
fn main() {
    show(1.15);
    show(0.29);
    show(19.99);
    show(4.35);
    show(0.07);
}

fn show(euros: f64) {
    println!("{euros} euros is {} cents", to_cents(euros));
}

// the whole number of cents nearest to this price
fn to_cents(euros: f64) -> i64 {
    todo!()
}
RS
