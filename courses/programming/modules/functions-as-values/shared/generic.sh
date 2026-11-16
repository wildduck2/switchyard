# the first generic function lesson's packages in /home/learner/lab/functions-as-values: three
# libraries whose functions and types the checks' tests use
@include lib.sh
lib /home/learner/lab/functions-as-values/biggest
[ -e /home/learner/lab/functions-as-values/biggest/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/biggest/src/lib.rs <<'RS'
// The largest item of a list. The list is never empty.
pub fn largest(list: &[i32]) -> &i32 {
    let mut best = &list[0];
    for item in list {
        if item > best {
            best = item;
        }
    }
    best
}
RS
lib /home/learner/lab/functions-as-values/catalogue
[ -e /home/learner/lab/functions-as-values/catalogue/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/catalogue/src/lib.rs <<'RS'
// A promise: a type that keeps it can describe itself in a few words.
pub trait Describe {
    fn describe(&self) -> String;
}

pub struct Book {
    pub title: String,
    pub author: String,
}

pub struct Train {
    pub departs: String,
    pub from: String,
    pub to: String,
}

// The item's description with "Now: " in front.
pub fn announcement(item: &Book) -> String {
    format!("Now: {}", item.describe())
}
RS
lib /home/learner/lab/functions-as-values/ticket_iter
[ -e /home/learner/lab/functions-as-values/ticket_iter/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/ticket_iter/src/lib.rs <<'RS'
// A roll of numbered tickets, like the one at a deli counter.
pub struct TicketRoll {
    pub next_number: u32,
    pub last: u32,
}

impl TicketRoll {
    // A roll of the tickets from first to last, both included.
    pub fn new(first: u32, last: u32) -> TicketRoll {
        TicketRoll { next_number: first, last }
    }

    // The next ticket, or None once the roll has run out.
    pub fn next(&mut self) -> Option<u32> {
        if self.next_number > self.last {
            return None;
        }
        let ticket = self.next_number;
        self.next_number += 1;
        Some(ticket)
    }
}
RS
