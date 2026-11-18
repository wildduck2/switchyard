# the exam's packages in /home/learner/lab/functions-as-values/exam: a program to fix, and two
# libraries whose functions the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/functions-as-values/exam/report <<'RS'
struct Student {
    name: String,
    mark: u32,
}

fn main() {
    let class = vec![
        Student { name: String::from("Ada"), mark: 72 },
        Student { name: String::from("Ben"), mark: 45 },
        Student { name: String::from("Cy"), mark: 91 },
        Student { name: String::from("Dee"), mark: 38 },
        Student { name: String::from("Eve"), mark: 66 },
    ];
    let pass = 50;
    fn passed(s: &Student) -> bool {
        s.mark >= pass
    }
    let names = class.iter().filter(|s| passed(s)).map(|s| s.name.clone()).collect();
    let marks: Vec<u32> = class.iter().map(|s| s.mark).collect();
    let total = marks.iter().sum();
    let failed = marks.iter().filter(|m| *m < pass).count();
    println!("passed: {:?}", names);
    println!("average: {}", total / marks.len() as u32);
    println!("failed: {}", failed);
}
RS
lib /home/learner/lab/functions-as-values/exam/library
[ -e /home/learner/lab/functions-as-values/exam/library/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/exam/library/src/lib.rs <<'RS'
pub struct Book {
    pub title: String,
    pub pages: u32,
    pub on_loan: bool,
}

// The pages of all the books added up.
pub fn total_pages(shelf: &[Book]) -> u32 {
    todo!()
}

// The titles of the books that are out on loan, in the order they stand on the shelf.
pub fn titles_on_loan(shelf: &[Book]) -> Vec<String> {
    todo!()
}

// Whether any book has more pages than the limit.
pub fn any_longer_than(shelf: &[Book], limit: u32) -> bool {
    todo!()
}

// The page count of the longest book, or None for an empty shelf.
pub fn most_pages(shelf: &[Book]) -> Option<u32> {
    todo!()
}
RS
lib /home/learner/lab/functions-as-values/exam/cafe
[ -e /home/learner/lab/functions-as-values/exam/cafe/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/exam/cafe/src/lib.rs <<'RS'
// A promise: a type that keeps it has a price, in cents.
pub trait Priced {
    fn price(&self) -> u32;
}

// An order of coffee; each cup costs 250 cents.
pub struct Coffee {
    pub cups: u32,
}

// An order of cake; each slice costs 320 cents.
pub struct Cake {
    pub slices: u32,
}
RS
