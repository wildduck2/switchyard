# the exam's programs, one package each in /home/learner/lab/enums-and-options/exam
@include mk.sh
mk /home/learner/lab/enums-and-options/exam/weather <<'RS'
enum Weather {
    Sunny,
    Rain(u32),
    Snow { centimetres: u32 },
    Wind(u32),
}

// what to take outside: Rain holds the millimetres of rain expected, Wind the wind speed in km/h
fn advice(weather: Weather) -> String {
    todo!()
}

fn main() {
    let week = [
        ("Monday", Weather::Sunny),
        ("Tuesday", Weather::Rain(2)),
        ("Wednesday", Weather::Rain(25)),
        ("Thursday", Weather::Snow { centimetres: 10 }),
        ("Friday", Weather::Wind(70)),
    ];
    for (day, weather) in week {
        println!("{}: {}", day, advice(weather));
    }
}
RS
mk /home/learner/lab/enums-and-options/exam/cafe <<'RS'
// the price in cents of an item on the menu, or None when the cafe does not sell it
fn price_of(menu: &[(&str, u32)], item: &str) -> Option<u32> {
    todo!()
}

fn main() {
    let menu = [("tea", 220), ("coffee", 290), ("cake", 350)];
    let order = ["coffee", "cake", "soup", "tea"];
    let mut total = 0;
    for item in order {
        // print the item's price and add it to total, or say sorry for an item that is not on the menu
    }
    println!("total: {} cents", total);
}
RS
mk /home/learner/lab/enums-and-options/exam/parcel <<'RS'
enum Parcel {
    Packing,
    InTransit { tracking: String },
    Delivered { day: u32 },
    Returned,
}

enum Event {
    Ship(String),
    Deliver(u32),
    Refuse,
}

impl Parcel {
    fn describe(&self) -> String {
        match self {
            Parcel::Packing => String::from("being packed"),
            Parcel::InTransit { tracking } => format!("on its way, tracking {}", tracking),
            Parcel::Delivered { day } => format!("delivered on day {}", day),
            Parcel::Returned => String::from("returned to the shop"),
        }
    }
}

// the parcel after an event; an event that cannot happen leaves the parcel as it was
fn next(parcel: Parcel, event: Event) -> Parcel {
    todo!()
}

fn track(name: &str, events: Vec<Event>) {
    println!("{}", name);
    let mut parcel = Parcel::Packing;
    for event in events {
        parcel = next(parcel, event);
        println!("  {}", parcel.describe());
    }
}

fn main() {
    track(
        "parcel 1",
        vec![
            Event::Deliver(3),
            Event::Ship(String::from("RX-41")),
            Event::Ship(String::from("RX-99")),
            Event::Deliver(5),
        ],
    );
    track(
        "parcel 2",
        vec![Event::Ship(String::from("RX-50")), Event::Refuse, Event::Deliver(8)],
    );
}
RS
