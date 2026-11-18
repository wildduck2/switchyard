# the modelling-a-real-thing lesson's programs, one package each in /home/learner/lab/structs
@include mk.sh
mk /home/learner/lab/structs/parcel <<'RS'
// write the Parcel struct and its impl block here

fn main() {
    let letter = Parcel::new("Ana", 80, false);
    let books = Parcel::new("Bo", 4200, true);
    let bike = Parcel::new("Cy", 12500, false);

    println!("{} pays {}", letter.recipient, letter.postage());
    println!("{} pays {}", books.recipient, books.postage());
    println!("{} pays {}", bike.recipient, bike.postage());
    println!("{:?}", books);
    println!("the same parcel: {}", letter == Parcel::new("Ana", 80, false));
}
RS
mk /home/learner/lab/structs/lending <<'RS'
struct Book {
    title: String,
    author: String,
    year: u32,
    copies: u32,
    on_loan: u32,
}

impl Book {
    fn new(title: &str, author: &str, year: u32, copies: u32) -> Self {
        Self {
            title: String::from(title),
            author: String::from(author),
            year,
            copies,
            on_loan: 0,
        }
    }

    fn available(&self) -> u32 {
        self.copies - self.on_loan
    }
}

struct Library {
    books: Vec<Book>,
}

impl Library {
    fn new() -> Self {
        Self { books: Vec::new() }
    }

    fn add(&mut self, book: Book) {
        self.books.push(book);
    }

    fn lend(&mut self, title: &str) -> bool {
        for book in &mut self.books {
            if book.title == title && book.available() > 0 {
                book.on_loan += 1;
                return true;
            }
        }
        false
    }

    // a reader brings back a copy: true if a copy of that title was out on loan
    fn give_back(&mut self, title: &str) -> bool {
        todo!()
    }

    // how many copies, of all the books together, are out on loan
    fn copies_out(&self) -> u32 {
        todo!()
    }

    fn report(&self) {
        for book in &self.books {
            println!(
                "{:<12} {} ({}): {} of {} in",
                book.title,
                book.author,
                book.year,
                book.available(),
                book.copies
            );
        }
    }
}

fn main() {
    let mut library = Library::new();
    library.add(Book::new("Dune", "Frank Herbert", 1965, 2));
    library.add(Book::new("The Hobbit", "J. R. R. Tolkien", 1937, 1));
    library.add(Book::new("Emma", "Jane Austen", 1815, 3));
    library.lend("Dune");
    library.lend("Dune");
    library.lend("Emma");

    println!("out on loan: {}", library.copies_out());
    println!("give back Dune: {}", library.give_back("Dune"));
    println!("give back The Hobbit: {}", library.give_back("The Hobbit"));
    println!("give back Ulysses: {}", library.give_back("Ulysses"));
    println!("out on loan: {}", library.copies_out());
    library.report();
}
RS
