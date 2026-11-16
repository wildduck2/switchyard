# the ownership-and-functions lesson's packages in /home/learner/lab/memory-and-ownership: a library
# whose functions the checks' tests call, and two programs
@include mk.sh
@include lib.sh
lib /home/learner/lab/memory-and-ownership/library
[ -e /home/learner/lab/memory-and-ownership/library/src/lib.rs ] || cat > /home/learner/lab/memory-and-ownership/library/src/lib.rs <<'RS'
pub struct Book {
    pub title: String,
    pub author: String,
    pub on_loan: bool,
}

/// A new book, not on loan.
pub fn new_book(title: String, author: String) -> Book {
    Book { title, author, on_loan: false }
}

/// How many books on the shelf are by `author`.
pub fn count_by(shelf: Vec<Book>, author: String) -> usize {
    let mut count = 0;
    for book in shelf {
        if book.author == author {
            count += 1;
        }
    }
    count
}

/// Marks the book as lent out.
pub fn lend(mut book: Book) {
    book.on_loan = true;
}

/// Puts the book at the end of the shelf.
pub fn add_book(mut shelf: Vec<Book>, book: Book) {
    shelf.push(book);
}
RS
mk /home/learner/lab/memory-and-ownership/labels <<'RS'
fn library_name() -> &String {
    let name = String::from("Riverside Library");
    &name
}

fn shelf_label(title: &str, shelf: u32) -> &String {
    let label = format!("{title}, shelf {shelf}");
    &label
}

fn main() {
    println!("{}", library_name());
    println!("{}", shelf_label("Dune", 4));
    println!("{}", shelf_label("Emma", 9));
}
RS
mk /home/learner/lab/memory-and-ownership/bank_account <<'RS'
struct Account {
    owner: String,
    balance: u32,
}

impl Account {
    fn report(self) -> String {
        format!("{}: {} cents", self.owner, self.balance)
    }

    fn deposit(self, amount: u32) {
        self.balance += amount;
    }
}

fn main() {
    let mut account = Account { owner: String::from("Sam"), balance: 500 };
    println!("{}", account.report());
    account.deposit(250);
    println!("{}", account.report());
}
RS
