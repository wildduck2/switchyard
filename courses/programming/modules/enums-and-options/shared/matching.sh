# the matching-every-case lesson's programs, one package each in /home/learner/lab/enums-and-options
@include mk.sh
mk /home/learner/lab/enums-and-options/shipping <<'RS'
enum Shipping {
    Pickup,
    Post,
    Courier,
    Locker(u32),
}

impl Shipping {
    fn cost_in_cents(&self) -> u32 {
        match self {
            Shipping::Pickup => 0,
            Shipping::Post => 495,
            Shipping::Courier => 1250,
        }
    }

    fn label(&self) -> String {
        match self {
            Shipping::Pickup => String::from("collect from the shop"),
            Shipping::Post => String::from("send by post"),
            Shipping::Courier => String::from("send by courier"),
        }
    }
}

fn main() {
    let orders = [Shipping::Post, Shipping::Locker(17), Shipping::Pickup, Shipping::Courier];
    let mut total = 0;
    for shipping in orders {
        println!("{}: {} cents", shipping.label(), shipping.cost_in_cents());
        total += shipping.cost_in_cents();
    }
    println!("shipping total: {} cents", total);
}
RS
mk /home/learner/lab/enums-and-options/ticket_prices <<'RS'
enum Ticket {
    Adult,
    Child,
    Senior,
    Group(u32),
}

// the price in cents; children and seniors pay half, and a group pays per person
fn price_in_cents(ticket: Ticket) -> u32 {
    match ticket {
        Ticket::Child => 450,
        _ => 900,
    }
}

fn main() {
    let sales = [
        ("adult", Ticket::Adult),
        ("senior", Ticket::Senior),
        ("child", Ticket::Child),
        ("group of 4", Ticket::Group(4)),
        ("group of 12", Ticket::Group(12)),
    ];
    for (label, ticket) in sales {
        println!("{}: {} cents", label, price_in_cents(ticket));
    }
}
RS
