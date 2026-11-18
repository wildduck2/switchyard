# the associated-functions lesson's programs, one package each in /home/learner/lab/structs
@include mk.sh
mk /home/learner/lab/structs/clock <<'RS'
struct Time {
    hour: u32,
    minute: u32,
}

impl Time {
    // a valid time: minutes past 59 carry into the hour, and hours past 23 start
    // again from 0, so Time::new(9, 75) is 10:15 and Time::new(25, 0) is 01:00
    fn new(hour: u32, minute: u32) -> Self {
        todo!()
    }

    // 00:00
    fn midnight() -> Self {
        todo!()
    }

    // the time it will be after waiting some minutes
    fn later(&self, minutes: u32) -> Self {
        Time::new(self.hour, self.minute + minutes)
    }

    fn to_text(&self) -> String {
        format!("{:02}:{:02}", self.hour, self.minute)
    }
}

fn main() {
    let start = Time::new(9, 75);
    let end = start.later(50);
    let night_bus = Time::new(23, 50).later(25);

    println!("the film starts at {}", start.to_text());
    println!("the film ends at {}", end.to_text());
    println!("the night bus leaves at {}", night_bus.to_text());
    println!("midnight is {}", Time::midnight().to_text());
}
RS
mk /home/learner/lab/structs/tickets <<'RS'
struct Ticket {
    passenger: String,
    age: u32,
    price: u32,
}

impl Ticket {
    // a ticket costs 30, and children under 16 pay half
    fn new(passenger: &str, age: u32) -> Self {
        let mut price = 30;
        if age <= 16 {
            price = 15;
        }
        Self {
            passenger: String::from(passenger),
            age,
            price,
        }
    }

    fn describe(&self) -> String {
        format!("{} ({}): {}", self.passenger, self.age, self.price)
    }
}

fn main() {
    let ana = Ticket.new("Ana", 34);
    let bo = ana.new("Bo", 9);
    let cy = Ticket::new("Cy");
    let dee = Ticket::new("Dee", 16);

    println!("{}", ana.describe());
    println!("{}", bo.describe());
    println!("{}", cy.describe());
    println!("{}", dee.describe());
}
RS
