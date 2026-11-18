# the panics-and-backtraces lesson's programs, one package each in /home/learner/lab/errors-and-debugging
@include mk.sh
mk /home/learner/lab/errors-and-debugging/timetable <<'RS'
// times are minutes after midnight: 540 is 09:00
fn minutes_between(leaves: u32, arrives: u32) -> u32 {
    arrives - leaves
}

fn print_trip(train: u32, leaves: u32, arrives: u32) {
    println!("train {}: {} minutes", train, minutes_between(leaves, arrives));
}

fn main() {
    print_trip(1, 540, 610);
    print_trip(2, 1380, 90);
    print_trip(3, 1020, 1065);
}
RS
mk /home/learner/lab/errors-and-debugging/books <<'RS'
fn pages_per_book(pages: u32, books: u32) -> u32 {
    pages / books
}

fn report(month: u32, pages: u32, books: u32) {
    println!("month {}: {} pages per book", month, pages_per_book(pages, books));
}

fn main() {
    report(1, 750, 3);
    report(2, 0, 0);
    report(3, 540, 3);
    report(4, 600, 2);
}
RS
