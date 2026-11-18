# the exam's packages in /home/learner/lab/recursion/exam: a program, and two libraries whose
# functions the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/recursion/exam/shelf_report <<'RS'
fn total_pages(books: &[u32]) -> u32 {
    books[0] + total_pages(&books[1..])
}

fn longest(books: &[u32]) -> u32 {
    if books.is_empty() {
        0
    } else {
        let rest = longest(&books[0..]);
        if books[0] > rest { books[0] } else { rest }
    }
}

fn main() {
    let shelf = [320, 180, 600, 150];
    println!("pages on the shelf: {}", total_pages(&shelf));
    println!("longest book: {} pages", longest(&shelf));
    println!("an empty shelf: {} pages", total_pages(&[]));
}
RS
lib /home/learner/lab/recursion/exam/find_book
[ -e /home/learner/lab/recursion/exam/find_book/src/lib.rs ] || cat > /home/learner/lab/recursion/exam/find_book/src/lib.rs <<'RS'
/// The index of the first book on the shelf with this title, or `None` when it is not there.
pub fn position(shelf: &[&str], title: &str) -> Option<usize> {
    todo!()
}
RS
lib /home/learner/lab/recursion/exam/org_chart
[ -e /home/learner/lab/recursion/exam/org_chart/src/lib.rs ] || cat > /home/learner/lab/recursion/exam/org_chart/src/lib.rs <<'RS'
/// A person in a company, and the people who report to them.
pub struct Person {
    pub name: String,
    pub reports: Vec<Person>,
}

/// How many people are in this person's team: the person, the people who report to them, the people
/// who report to those, and so on.
pub fn headcount(person: &Person) -> u32 {
    todo!()
}

/// Whether someone called `name` is in this person's team, the person included.
pub fn in_team(person: &Person, name: &str) -> bool {
    todo!()
}
RS
