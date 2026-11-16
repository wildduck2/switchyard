# the iterators lesson's packages in /home/learner/lab/functions-as-values: a library whose struct
# the checks' tests use, and a program to fix
@include mk.sh
@include lib.sh
lib /home/learner/lab/functions-as-values/tickets
[ -e /home/learner/lab/functions-as-values/tickets/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/tickets/src/lib.rs <<'RS'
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
        todo!()
    }
}
RS
mk /home/learner/lab/functions-as-values/up_next <<'RS'
fn main() {
    let playlist = vec!["Intro", "Blue Moon", "Summertime", "Outro"];
    let mut songs = playlist.iter();
    match songs.next() {
        Some(song) => println!("now playing: {}", song),
        None => println!("the playlist is empty"),
    }
    for song in playlist.iter() {
        println!("up next: {}", song);
    }
}
RS
