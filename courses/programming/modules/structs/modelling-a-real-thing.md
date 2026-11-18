---
id: modelling-a-real-thing
title: Modelling a real thing
summary: "Turning a description of something real into types is called modelling: the things in it become structs, their facts become fields with well-chosen types, their actions become methods, and their rules become invariants that the constructor and methods keep. Deriving `Debug` and `PartialEq` lets you print the values and compare them with `==`."
minutes: 40
objectives:
  - Turn a written description into structs, fields, methods and invariants, step by step
  - Choose a type for each field by what the value is, and keep each fact in one place
  - Derive `Debug` and `PartialEq`, and say what the derived `==` compares
  - Build a struct that holds a vector of other structs, and change one of them through a method
sources:
  - title: The Rust Programming Language, An Example Program Using Structs
    url: https://doc.rust-lang.org/book/ch05-02-example-structs.html
  - title: The Rust Programming Language, Appendix C, Derivable Traits
    url: https://doc.rust-lang.org/book/appendix-03-derivable-traits.html
  - title: The Rust standard library, Trait PartialEq
    url: https://doc.rust-lang.org/std/cmp/trait.PartialEq.html
resources:
  - title: How to Design Programs, Designing With Structures
    url: https://htdp.org/2023-8-14/Book/part_one.html#%28part._sec~3adesignstructs%29
    kind: book
    note: The design recipe for structures, in another language, from the book this course's method comes from.
  - title: Error code E0369
    url: https://doc.rust-lang.org/error_codes/E0369.html
    kind: reference
    note: "The long explanation of \"binary operation cannot be applied\", the error for `==` on a type without `PartialEq`."
---

## From a description to a program

Programs are usually asked for in words, not in types. The town library's request arrives as a paragraph:

> We want to keep track of our books. Each book has a title, an author and the year it came out. We may own
> several copies of a book, and some of them are out on loan. A reader can borrow a book only when a copy is
> on the shelf. Each evening we want a list of every book with how many copies are in.

Everything this module taught is enough to build it. What is left is deciding which structs, fields and
methods the paragraph asks for. Turning a description of something real into types is called
**modelling**, and the types you get are the **model**: a simplified copy of the real thing that keeps only
what the program needs.

## The idea: a recipe for a model

Work through the description in this order. Each step answers one question:

1. **What are the things?** Look for the nouns that have parts of their own. Here: a book, and the library
   that holds the books. Each thing becomes a struct.
2. **What facts does each thing have?** Each fact becomes a field, with a type chosen for what the fact is.
3. **What rules must always hold?** Each rule becomes an invariant, as in the last lesson: here, a book can
   never have more copies out on loan than it has copies.
4. **What can be done?** Look for the verbs: add a book, borrow one, list them all. Each becomes a method,
   `&self` when it only looks and `&mut self` when it changes something, or a constructor when it makes a
   value.
5. **Try it with examples** in `main` before trusting it.

Step 2 for the book gives this table. The last row is the important one:

| In the description | Field | Type | Why that type |
| --- | --- | --- | --- |
| a title | `title` | `String` | text the book keeps for itself |
| an author | `author` | `String` | the same |
| the year it came out | `year` | `u32` | a whole number that is never negative |
| several copies | `copies` | `u32` | a count |
| some are out on loan | `on_loan` | `u32` | a count |
| how many copies are in | none: a method, `available` | `u32` | it is `copies - on_loan`, so it is worked out, not stored |

Keep each fact in one place. If `available` were a field too, every loan would have to change two fields,
and a method that forgot one would leave the book saying something impossible, such as 2 copies, 1 on loan
and 0 in. A method that works it out from the other two can never disagree with them.

For the types, the same few choices come up again and again:

| The value is | Use |
| --- | --- |
| a count of things, or a year | `u32` |
| a whole number that can go below zero, such as a bank balance | `i64` |
| money | whole cents in an integer, never `f64`, which is not exact, as [[how-computers-store-data]] showed |
| a measurement, such as a temperature or a length in metres | `f64` |
| yes or no | `bool` |
| text | `String` |
| a list of things | `Vec` of their type |

## Deriving `Debug` and `PartialEq`

Make a project for this lesson's examples:

```console runnable
$ mkdir -p ~/lab/structs
$ cd ~/lab/structs
$ cargo new library
    Creating binary (application) `library` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd library
```

Here is the book from the table, with a constructor, the `available` method and two derived abilities. Put
it in `src/main.rs` and run it:

```rust
#[derive(Debug, PartialEq)]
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

fn main() {
    let first = Book::new("Dune", "Frank Herbert", 1965, 2);
    let second = Book::new("Dune", "Frank Herbert", 1965, 2);
    let third = Book::new("Dune", "Frank Herbert", 1965, 3);

    println!("{:?}", first);
    println!(
        "{} by {} ({}): {} available",
        first.title,
        first.author,
        first.year,
        first.available()
    );
    println!("first == second: {}", first == second);
    println!("first == third: {}", first == third);
    println!("first != third: {}", first != third);
}
```

```console runnable
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/structs/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/library`
Book { title: "Dune", author: "Frank Herbert", year: 1965, copies: 2, on_loan: 0 }
Dune by Frank Herbert (1965): 2 available
first == second: true
first == third: false
first != third: true
```

- `#[derive(Debug, PartialEq)]` asks for two abilities at once, separated by a comma. You met `Debug` in
  this module's second lesson: it lets `{:?}` print the value.
- **`PartialEq`** is the ability to be compared with `==` and `!=`. The derived one compares the two values
  field by field, and they are equal only when every field is equal. `first` and `second` were made from the
  same facts, so they are equal; `third` has 3 copies, and that one field is enough to make it different.
- The constructor sets `on_loan` to 0: a book the library has just bought is not out on loan, which keeps
  the invariant true from the start.
- `available` works the number out each time it is asked.

The name of an ability like `Debug` or `PartialEq` is, in Rust's words, a **trait**: a promise that a type
can do something. Deriving one asks the compiler to keep the promise for you, in the obvious way.
[[functions-as-values]] shows how to write such a promise yourself. "Partial" is there because of a few odd
values, such as the `f64` value "not a number", which is not equal even to itself; for your own structs,
read `PartialEq` as "can be compared with `==`".

Without the derive, Rust refuses `==`, because it cannot know what "the same book" should mean for a type
you invented:

```rust
struct Book {
    title: String,
    copies: u32,
}

fn main() {
    let first = Book { title: String::from("Dune"), copies: 2 };
    let second = Book { title: String::from("Dune"), copies: 2 };
    println!("{}", first == second);
}
```

```console runnable
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/structs/library)
error[E0369]: binary operation `==` cannot be applied to type `Book`
 --> src/main.rs:9:26
  |
9 |     println!("{}", first == second);
  |                    ----- ^^ ------ Book
  |                    |
  |                    Book
  |
note: an implementation of `PartialEq` might be missing for `Book`
 --> src/main.rs:1:1
  |
1 | struct Book {
  | ^^^^^^^^^^^ must implement `PartialEq`
help: consider annotating `Book` with `#[derive(PartialEq)]`
  |
1 + #[derive(PartialEq)]
2 | struct Book {
  |

For more information about this error, try `rustc --explain E0369`.
error: could not compile `library` (bin "library") due to 1 previous error
```

A **binary operation** is an operator with a value on each side, here `first == second`, and the marks under
the line show both sides are a `Book`. The note says what is missing, an **implementation** of `PartialEq`,
that is, the code that keeps the promise, and the help shows the line that writes it for you.

## A struct that holds structs

The library is the second thing in the description. Its one fact is its list of books, a `Vec<Book>`, and its
verbs are adding a book, lending one by title, and the evening report:

```rust
#[derive(Debug, PartialEq)]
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

    println!("lend Dune: {}", library.lend("Dune"));
    println!("lend The Hobbit: {}", library.lend("The Hobbit"));
    println!("lend The Hobbit again: {}", library.lend("The Hobbit"));
    println!("lend Emma: {}", library.lend("Emma"));
    library.report();
}
```

```console runnable
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/structs/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/library`
lend Dune: true
lend The Hobbit: true
lend The Hobbit again: false
lend Emma: false
Dune         Frank Herbert (1965): 1 of 2 in
The Hobbit   J. R. R. Tolkien (1937): 0 of 1 in
```

- `Library::new()` makes an empty library, and `add` pushes a book into its vector. `add` takes the `Book`
  itself, not a loan, because the library keeps it from then on.
- `lend` goes through the books with `for book in &mut self.books`. It is the `for item in &list` loop from
  [[lists]], with the lending to change from the Reading and changing fields lesson: each book in turn, lent
  so that it may be changed. Inside, `book.on_loan += 1` changes that book inside the library.
- `book.title == title` compares the book's `String` with the `&str` it was given; text compares by its
  characters, whichever of the two kinds it is.
- `return true` leaves the method at the first book that could be lent. If the loop ends without finding
  one, because the title is not there or no copy is in, the method returns `false`. The second Hobbit and
  Emma are both refused.
- `report` only looks, so it takes `&self` and goes through `&self.books`.

The whole model at the end of the program, drawn as boxes inside boxes:

```text
   library: Library
   +-------------------------------------------------------------------+
   | books: Vec<Book>                                                  |
   |   [0] Book { title: "Dune",       ... copies: 2, on_loan: 1 }     |
   |   [1] Book { title: "The Hobbit", ... copies: 1, on_loan: 1 }     |
   +-------------------------------------------------------------------+
```

## Why the rules matter

Every method that changes a value must keep its invariants, or the model stops telling the truth. Here is a
`give_back` method that forgets to check, called on a book with nothing out on loan:

```rust
struct Book {
    title: String,
    copies: u32,
    on_loan: u32,
}

impl Book {
    fn available(&self) -> u32 {
        self.copies - self.on_loan
    }

    fn give_back(&mut self) {
        self.on_loan -= 1;
    }
}

fn main() {
    let mut dune = Book { title: String::from("Dune"), copies: 2, on_loan: 0 };
    dune.give_back();
    println!("{}: {} available", dune.title, dune.available());
}
```

```console runnable
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/structs/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/library`

thread 'main' (57333) panicked at src/main.rs:13:9:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`on_loan` is a `u32`, which has no numbers below 0, so taking 1 from 0 does not fit: it is the overflow from
[[expressions-and-operators]], and the program stops with a panic, as in [[errors-and-debugging]]. The
number in brackets after `'main'` is one the system hands out each time a program runs, so yours will
differ; the place, `src/main.rs:13:9`, is the line that subtracts. The fix belongs in the method, not in
every place that calls it: `give_back` should only take one away when one is out, and say whether it did,
as `lend` does. That is the second task below.

```mistakes Common mistakes
- **`==` on a struct without `PartialEq`.** ``error[E0369]: binary operation `==` cannot be applied to type `Book` ``: add `PartialEq` to the derive line, `#[derive(Debug, PartialEq)]`.
- **Deriving on a struct whose fields cannot do it.** `#[derive(Debug)]` on `Library`, when `Book` has no `Debug`, gives ``error[E0277]: `Book` doesn't implement `Debug` ``, pointing at the `books` field. Every field's type must have the ability, so derive it on `Book` too.
- **A method that breaks an invariant.** Taking 1 from an `on_loan` of 0 panics with `attempt to subtract with overflow`. Check the rule in the method before changing the field.
- **Storing what can be worked out.** No compiler message warns you about an `available` field next to `copies` and `on_loan`; the program just starts telling lies the first time one of them changes alone. Make it a method.
- **Money in an `f64`.** No message either, until a total comes out a tiny fraction of a cent wrong. Count whole cents in an integer.
```

## Check yourself

````quiz
id: seats-equal
question: |
  What does this program print?

  ```rust
  #[derive(Debug, PartialEq)]
  struct Seat {
      row: u32,
      number: u32,
  }

  fn main() {
      let mine = Seat { row: 4, number: 12 };
      let yours = Seat { row: 4, number: 12 };
      let theirs = Seat { number: 4, row: 12 };
      println!("{} {}", mine == yours, mine == theirs);
  }
  ```
options:
  - text: "`true false`"
    correct: true
  - text: "`true true`"
    why: "`theirs` names its fields in another order, so look at the names: its row is 12 and its number is 4."
  - text: "`false false`"
    why: "`mine` and `yours` are two values, but the derived `==` compares their fields, and every field is equal."
explain: "The derived `PartialEq` compares field by field: row with row, number with number."
````

````quiz
id: bike-shop
question: |
  What does this program print?

  ```rust
  struct Bike {
      name: String,
      rented: bool,
  }

  struct Shop {
      bikes: Vec<Bike>,
  }

  impl Shop {
      fn rent(&mut self) -> bool {
          for bike in &mut self.bikes {
              if !bike.rented {
                  bike.rented = true;
                  println!("rented {}", bike.name);
                  return true;
              }
          }
          false
      }

      fn free(&self) -> u32 {
          let mut count = 0;
          for bike in &self.bikes {
              if !bike.rented {
                  count += 1;
              }
          }
          count
      }
  }

  fn main() {
      let mut shop = Shop {
          bikes: vec![
              Bike { name: String::from("red"), rented: true },
              Bike { name: String::from("blue"), rented: false },
              Bike { name: String::from("green"), rented: false },
          ],
      };
      let a = shop.rent();
      let b = shop.rent();
      let c = shop.rent();
      println!("{a} {b} {c} {}", shop.free());
  }
  ```
options:
  - text: "`rented blue`, `rented green`, then `true true false 0`"
    correct: true
  - text: "`rented red`, `rented blue`, `rented green`, then `true true true 0`"
    why: "The red bike is already rented, so `rent` skips it. Only two bikes are free."
  - text: "`rented blue`, `rented green`, then `true true false 1`"
    why: "Both free bikes were rented by the first two calls, so none is left for `free` to count."
explain: "Each `rent` changes the first free bike it finds and stops with `return true`. The third finds none and returns `false`."
````

```quiz
id: type-for-money
question: "A shop's model has a field for a product's price, such as 4.99 euros. Which type should it have?"
options:
  - text: "`u32`, holding the price in whole cents: 499"
    correct: true
  - text: "`f64`, holding 4.99"
    why: "`f64` is not exact for most decimals, so totals drift by tiny amounts. Money is counted in whole cents."
  - text: "`String`, holding \"4.99\""
    why: "Text cannot be added up or compared as an amount without turning it back into a number every time."
explain: "Whole cents in an integer are exact, and print as euros with `/ 100` and `% 100`, as the `Money` quiz in the last lesson did."
```

```quiz
id: derive-for-equality
question: "Which line lets you write `first == second` for two values of your struct `Book`?"
options:
  - text: "`#[derive(PartialEq)]` above `struct Book`"
    correct: true
  - text: "`#[derive(Debug)]` above `struct Book`"
    why: "`Debug` is for printing with `{:?}`. Comparing needs `PartialEq`."
  - text: Nothing; every struct can be compared with `==`
    why: "Without it, `==` is E0369, binary operation cannot be applied to type `Book`."
explain: "The derived `PartialEq` compares every field, and two books are equal only when all of them are."
```

```quiz
id: work-it-out
question: "A book has `copies` and `on_loan`. Why is `available` a method and not a third field?"
options:
  - text: "It is always `copies - on_loan`, and working it out means it can never disagree with them"
    correct: true
  - text: "Because a struct cannot have more than two number fields"
    why: "A struct can have as many fields as it needs."
  - text: "Because methods are faster than fields"
    why: "Reading a field is if anything quicker. The reason is that a stored copy of a fact can go stale."
explain: "Keep each fact in one place. A field that repeats other fields has to be changed with them every time, and one day it will not be."
```

```quiz
id: derive-needs-fields
question: "`#[derive(Debug)]` is on `struct Library { books: Vec<Book> }`, but not on `Book`. What happens?"
options:
  - text: "It does not build: E0277, `Book` doesn't implement `Debug`"
    correct: true
  - text: It builds, and prints the books as empty
    why: "The derived `Debug` prints every field, and it cannot print a `Book` without `Book`'s own `Debug`."
  - text: It builds, and `Book` gets `Debug` too
    why: "A derive applies only to the struct it is written on."
explain: "Deriving an ability needs every field's type to have it. Put `#[derive(Debug)]` on `Book` as well."
```

## Practice

The **Prepare the sandbox for this task** button makes each task's project in `~/lab/structs`, if it is
not there already, so pressing it again never throws away your work.

```task
id: model-a-parcel
title: Model a parcel from its description
goal: |
  The post office describes its parcels like this: *every parcel has a recipient's name, a weight in whole grams, and whether it goes express. Postage is 3 for a parcel up to 1000 grams, 5 for one up to 5000 grams, and 9 for anything heavier; express adds 4 to that.*

  `~/lab/structs/parcel` has a `main` that uses a `Parcel` type, which does not exist yet. Above `main`, write it from the description:

  - a struct `Parcel` with the fields `recipient: String`, `grams: u32` and `express: bool`, deriving `Debug` and `PartialEq`
  - a constructor `Parcel::new(recipient: &str, grams: u32, express: bool) -> Self`
  - a method `postage(&self) -> u32` that follows the rule above, where "up to" includes the number itself

  Leave `main` as it is. The program should then print this, with no warnings:

  ```text
  Ana pays 3
  Bo pays 9
  Cy pays 9
  Parcel { recipient: "Bo", grams: 4200, express: true }
  the same parcel: true
  ```
hints:
  - "Start with the struct and its derive line, then an `impl Parcel` block with `new` in it, as in the last lesson."
  - "In `postage`, choose the price by weight with `if`, `else if` and `else`, where \"up to 1000\" is `self.grams <= 1000`; then add 4 when `self.express` is true."
  - "The checks try the edges: 1000 grams is 3, 1001 is 5, 5000 is 5 and 5001 is 9."
folder: /home/learner/lab/structs/parcel
setup: |
  @include shared/modelling-a-real-thing.sh
checks:
  - name: The program prints the postage and the parcels
    run: sy-run /home/learner/lab/structs/parcel
    expect: |-
      Ana pays 3
      Bo pays 9
      Cy pays 9
      Parcel { recipient: "Bo", grams: 4200, express: true }
      the same parcel: true
  - name: Parcel::new fills in every field, and postage follows the rule at its edges
    run: |
      sy-test /home/learner/lab/structs/parcel <<'RS'
      include!("../src/main.rs");
      #[test]
      fn new_fills_every_field() {
          assert_eq!(Parcel::new("Dee", 1000, true), Parcel { recipient: String::from("Dee"), grams: 1000, express: true });
      }
      #[test]
      fn postage_by_weight() {
          assert_eq!(Parcel::new("a", 1, false).postage(), 3);
          assert_eq!(Parcel::new("a", 1000, false).postage(), 3);
          assert_eq!(Parcel::new("a", 1001, false).postage(), 5);
          assert_eq!(Parcel::new("a", 5000, false).postage(), 5);
          assert_eq!(Parcel::new("a", 5001, false).postage(), 9);
      }
      #[test]
      fn express_adds_four() {
          assert_eq!(Parcel::new("a", 1000, true).postage(), 7);
          assert_eq!(Parcel::new("a", 5000, true).postage(), 9);
          assert_eq!(Parcel::new("a", 5001, true).postage(), 13);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/parcel
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/parcel
  cat > src/main.rs <<'RS'
  #[derive(Debug, PartialEq)]
  struct Parcel {
      recipient: String,
      grams: u32,
      express: bool,
  }

  impl Parcel {
      fn new(recipient: &str, grams: u32, express: bool) -> Self {
          Self {
              recipient: String::from(recipient),
              grams,
              express,
          }
      }

      fn postage(&self) -> u32 {
          let mut price = 9;
          if self.grams <= 1000 {
              price = 3;
          } else if self.grams <= 5000 {
              price = 5;
          }
          if self.express {
              price += 4;
          }
          price
      }
  }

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
  cargo run
```

```task
id: give-books-back
title: Bring the books back
goal: |
  `~/lab/structs/lending` is the library from this lesson, with three books, and two `Library` methods left as `todo!()`. Write them, keeping the invariant that no book ever has more copies on loan than it has copies, or fewer than 0:

  - `give_back(&mut self, title: &str) -> bool`: a reader brings back a copy of the book with that title. If such a book has a copy out on loan, take one off its `on_loan` and return `true`. If no book has that title, or none of its copies is out, change nothing and return `false`.
  - `copies_out(&self) -> u32`: how many copies, of all the books together, are out on loan.

  The program should then print this, with no warnings:

  ```text
  out on loan: 3
  give back Dune: true
  give back The Hobbit: false
  give back Ulysses: false
  out on loan: 2
  Dune         Frank Herbert (1965): 1 of 2 in
  The Hobbit   J. R. R. Tolkien (1937): 1 of 1 in
  Emma         Jane Austen (1815): 2 of 3 in
  ```
hints:
  - "`give_back` looks like `lend`: go through `&mut self.books`, and change the first book whose title matches, but only when its `on_loan` is more than 0."
  - "For `copies_out`, start a total at 0 and add each book's `on_loan` to it, going through `&self.books`."
  - "The Hobbit has 1 copy and none out, so giving it back must return `false` and leave it alone, not panic."
folder: /home/learner/lab/structs/lending
setup: |
  @include shared/modelling-a-real-thing.sh
checks:
  - name: The program prints the loans, the returns and the report
    run: sy-run /home/learner/lab/structs/lending
    expect: |-
      out on loan: 3
      give back Dune: true
      give back The Hobbit: false
      give back Ulysses: false
      out on loan: 2
      Dune         Frank Herbert (1965): 1 of 2 in
      The Hobbit   J. R. R. Tolkien (1937): 1 of 1 in
      Emma         Jane Austen (1815): 2 of 3 in
  - name: give_back and copies_out keep the invariant in other libraries
    run: |
      sy-test /home/learner/lab/structs/lending <<'RS'
      include!("../src/main.rs");
      fn two_books() -> Library {
          let mut l = Library::new();
          l.add(Book::new("Emma", "Jane Austen", 1815, 3));
          l.add(Book::new("Ulysses", "James Joyce", 1922, 1));
          l
      }
      #[test]
      fn nothing_out_at_first() { assert_eq!(two_books().copies_out(), 0); }
      #[test]
      fn copies_out_counts_every_book() {
          let mut l = two_books();
          l.lend("Emma");
          l.lend("Emma");
          l.lend("Ulysses");
          assert_eq!(l.copies_out(), 3);
      }
      #[test]
      fn give_back_after_a_loan() {
          let mut l = two_books();
          l.lend("Ulysses");
          assert!(l.give_back("Ulysses"));
          assert_eq!(l.books[1].on_loan, 0);
          assert_eq!(l.copies_out(), 0);
      }
      #[test]
      fn give_back_with_nothing_out() {
          let mut l = two_books();
          assert!(!l.give_back("Emma"));
          assert_eq!(l.books[0].on_loan, 0);
      }
      #[test]
      fn give_back_an_unknown_title() {
          let mut l = two_books();
          l.lend("Emma");
          assert!(!l.give_back("Dune"));
          assert_eq!(l.copies_out(), 1);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/lending
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/lending
  cat > src/main.rs <<'RS'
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
          for book in &mut self.books {
              if book.title == title && book.on_loan > 0 {
                  book.on_loan -= 1;
                  return true;
              }
          }
          false
      }

      // how many copies, of all the books together, are out on loan
      fn copies_out(&self) -> u32 {
          let mut total = 0;
          for book in &self.books {
              total += book.on_loan;
          }
          total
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
  cargo run
```

## Words from this lesson

- **modelling**: turning a description of something real into types: structs, fields, methods and invariants.
- **model**: the types you get, a simplified copy of the real thing that keeps only what the program needs.
- **`PartialEq`**: the ability to be compared with `==` and `!=`; the derived one compares every field.
- **trait**: Rust's word for an ability a type promises to have, such as `Debug` or `PartialEq`.
- **implementation**: the code that makes a type keep a promise or do things, written by you or by a derive.
- **binary operation**: an operator with a value on each side, such as `first == second`.
