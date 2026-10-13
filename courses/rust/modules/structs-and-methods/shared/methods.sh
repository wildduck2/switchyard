# the methods-and-associated-functions lesson's programs, one package each in /home/learner/lab/records
@include mk.sh
mk /home/learner/lab/records/counter <<'RS'
struct Counter {
    count: u32,
}

impl Counter {
    fn new() -> Self {
        Counter { count: 0 }
    }

    fn increment(self) {
        self.count += 1;
    }

    fn get(self) -> u32 {
        self.count
    }
}

fn main() {
    let mut c = Counter::new();
    c.increment();
    c.increment();
    println!("count {}", c.get());
    c.increment();
    println!("count {}", c.get());
}
RS
mk /home/learner/lab/records/fit <<'RS'
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn area(&self) -> u32 {
        self.width * self.height
    }
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };
    let rect2 = Rectangle {
        width: 10,
        height: 40,
    };
    let rect3 = Rectangle {
        width: 60,
        height: 45,
    };
    let sq = Rectangle::square(20);

    println!("Can rect1 hold rect2? {}", rect1.can_hold(&rect2));
    println!("Can rect1 hold rect3? {}", rect1.can_hold(&rect3));
    println!("Can rect1 hold sq? {}", rect1.can_hold(&sq));
    println!("sq is {sq:?}, area {}", sq.area());
}
RS
mk /home/learner/lab/records/ticket <<'RS'
struct Ticket {
    id: u32,
    title: String,
}

impl Ticket {
    fn summary(&self) -> String {
        format!("#{}: {}", self.id, self.title)
    }

    fn into_title(&self) -> String {
        self.title.clone()
    }
}

fn main() {
    let ticket = Ticket {
        id: 7,
        title: String::from("Fix the login page"),
    };
    println!("{}", ticket.summary());
    let title = ticket.into_title();
    println!("{title}");
}
RS
