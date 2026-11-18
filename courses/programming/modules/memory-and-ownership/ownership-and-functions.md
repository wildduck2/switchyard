---
id: ownership-and-functions
title: Ownership across functions
summary: "A function's signature says what it does with each thing it is given: borrows it to read (`&`), borrows it to change (`&mut`), or takes it to keep (no `&`). A function that makes something new returns it, and never a reference to its own local variable."
minutes: 35
objectives:
  - "Choose `&T`, `&mut T` or `T` for a parameter from what the function does with it"
  - Return a new value from a function by moving it out, and fix a returned reference to a local variable
  - "Choose `&self`, `&mut self` or `self` for a method"
sources:
  - title: The Rust Programming Language, What Is Ownership? (Ownership and Functions, Return Values and Scope)
    url: https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html
  - title: The Rust Programming Language, Method Syntax
    url: https://doc.rust-lang.org/book/ch05-03-method-syntax.html
  - title: E0515 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0515.html
  - title: E0106 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0106.html
resources:
  - title: The Rust Programming Language, The Slice Type
    url: https://doc.rust-lang.org/book/ch04-03-slices.html
    kind: book
    note: "Why `&str` and `&[T]` make better parameters than `&String` and `&Vec<T>`, with a function that returns a borrowed word."
  - title: Rust by Example, Methods
    url: https://doc.rust-lang.org/rust-by-example/fn/methods.html
    kind: guide
    note: "Methods that take `self`, `&self` and `&mut self` side by side, with what each allows."
---

## A signature is a promise

When you call a function you did not write, its first line, called its **signature**, tells you what will happen to what you give it. `fn count_by(shelf: &[Book], author: &str) -> usize` will only look at the shelf. `fn add_book(shelf: &mut Vec<Book>, book: Book)` will change the shelf and keep the book. The compiler holds both sides to that promise. Choosing these types is part of designing a function, and this lesson is about choosing them well.

## Four choices

In this table `T` stands for any type, as it did for `&[T]` in the lesson on borrowing: `String`, `Vec<u32>`, a struct of your own.

| The function... | Write the parameter as | The caller writes | After the call, the caller |
| --- | --- | --- | --- |
| only reads it | `&T`, or `&str` and `&[T]` | `f(&x)` | still has `x`, unchanged |
| changes it in place | `&mut T` | `f(&mut x)` | still has `x`, changed |
| keeps it, or turns it into something else | `T` | `f(x)` | no longer has `x`, unless it is a Copy type |
| makes a new value | returns `T` | `let y = f(...)` | owns `y` |

All four in one small library program:

```rust
fn new_title(name: &str, year: u32) -> String {
    format!("{name} ({year})")
}

fn count_long(shelf: &[String], min: usize) -> usize {
    let mut count = 0;
    for title in shelf {
        if title.len() >= min {
            count += 1;
        }
    }
    count
}

fn add_book(shelf: &mut Vec<String>, title: String) {
    shelf.push(title);
}

fn main() {
    let mut shelf = Vec::new();
    let dune = new_title("Dune", 1965);
    add_book(&mut shelf, dune);
    add_book(&mut shelf, new_title("Middlemarch", 1871));
    println!("{shelf:?}");
    println!("long titles: {}", count_long(&shelf, 15));
}
```

```console
$ cargo run
   Compiling signatures v0.1.0 (/home/learner/lab/memory-and-ownership/signatures)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/signatures`
["Dune (1965)", "Middlemarch (1871)"]
long titles: 1
```

- `new_title` makes a new `String` and returns it. It only reads its text, so it borrows that as a `&str`.
- `count_long` only reads the shelf: `&[String]`. `main` can lend it and still have the shelf.
- `add_book` changes the shelf, so it borrows it with `&mut`, and it keeps the title, putting it on the shelf, so it takes the `String` itself. After `add_book(&mut shelf, dune)`, `dune` has moved onto the shelf.
- `add_book(&mut shelf, new_title(...))` moves the new title straight from one function into the other, with no variable in between.

## Returning a value moves it out

When a function returns a `String`, the value moves out to the caller. The function's stack frame goes away, but the heap block does not, because it has a new owner:

```rust
fn make_label(name: &str, cents: u32) -> String {
    let label = format!("{name}: {cents} cents");
    label
}

fn main() {
    let bread = make_label("bread", 250);
    let jam = make_label("jam", 399);
    println!("{bread}");
    println!("{jam}");
}
```

```console
$ cargo run
   Compiling signatures v0.1.0 (/home/learner/lab/memory-and-ownership/signatures)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/signatures`
bread: 250 cents
jam: 399 cents
```

```text
 while make_label runs                    after it returns

 make_label | label  pointer --+          main | bread  pointer --+
 main       | bread  (not set) |                                  |
                               v                                  v
              heap:  "bread: 250 cents"            heap:  "bread: 250 cents"
```

Only the 24 bytes move into `bread`; the text stays where `format!` put it.

### Never a reference to your own variable

A beginner's reflex is to return a reference, to avoid a move. It does not build:

```rust
fn make_label(name: &str, cents: u32) -> &String {
    let label = format!("{name}: {cents} cents");
    &label
}

fn main() {
    println!("{}", make_label("bread", 250));
}
```

```console
$ cargo run
   Compiling signatures v0.1.0 (/home/learner/lab/memory-and-ownership/signatures)
error[E0515]: cannot return reference to local variable `label`
 --> src/main.rs:3:5
  |
3 |     &label
  |     ^^^^^^ returns a reference to data owned by the current function

For more information about this error, try `rustc --explain E0515`.
error: could not compile `signatures` (bin "signatures") due to 1 previous error
```

`label` is a **local variable**, one made inside the function, so its scope ends when the function returns and its text is dropped right then. A reference to it would be a dangling reference, pointing at freed memory, before the caller even got to use it. The fix is the version above: return the `String` itself.

A function that is lent nothing gets a different message for the same mistake:

```rust
fn today() -> &String {
    let day = String::from("Monday");
    &day
}

fn main() {
    println!("{}", today());
}
```

```console
$ cargo run
   Compiling signatures v0.1.0 (/home/learner/lab/memory-and-ownership/signatures)
error[E0106]: missing lifetime specifier
 --> src/main.rs:1:15
  |
1 | fn today() -> &String {
  |               ^ expected named lifetime parameter
  |
  = help: this function's return type contains a borrowed value, but there is no value for it to be borrowed from
help: consider using the `'static` lifetime, but this is uncommon unless you're returning a borrowed value from a `const` or a `static`
  |
1 | fn today() -> &'static String {
  |                +++++++
help: instead, you are more likely to want to return an owned value
  |
1 - fn today() -> &String {
1 + fn today() -> String {
  |

For more information about this error, try `rustc --explain E0106`.
error: could not compile `signatures` (bin "signatures") due to 1 previous error
```

A **lifetime** is how long a reference stays valid, and every returned reference must borrow from something that outlives the call. The help line says it plainly: "there is no value for it to be borrowed from". Ignore the `'static` suggestion and take the last one, "return an owned value". A function can return a reference into something it was lent, such as one item of a borrowed list; how Rust checks that is the subject of lifetimes, in [the Rust course's Ownership module](#/learn/rust/ownership/dangling-references) and the modules after it.

## Taking and giving back

A function can take ownership, change the value, and hand it back as its result:

```rust
fn add_exclamation(mut text: String) -> String {
    text.push('!');
    text
}

fn main() {
    let greeting = String::from("hello");
    let greeting = add_exclamation(greeting);
    println!("{greeting}");
}
```

```console
$ cargo run
   Compiling signatures v0.1.0 (/home/learner/lab/memory-and-ownership/signatures)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/signatures`
hello!
```

`mut text` makes the parameter a variable the function may change, like `let mut`. The text moves in, gets its `!`, and moves back out, and `main` shadows the old name with the result, as in [[variables-and-state]]. When the caller wants to keep the value anyway, `fn add_exclamation(text: &mut String)` does the same job with less moving. Taking and giving back fits best when the result is a new kind of thing, or when the caller should no longer use the old one.

## Text and list parameters

As the lesson on borrowing showed, `&str` accepts a lent `String` and text in quotes, and `&[T]` accepts a lent `Vec` and a slice of one. Prefer them:

```rust
fn count_vowels(word: &str) -> usize {
    let mut count = 0;
    for c in word.chars() {
        if "aeiou".contains(c) {
            count += 1;
        }
    }
    count
}

fn total_length(words: &[String]) -> usize {
    let mut total = 0;
    for word in words {
        total += word.len();
    }
    total
}

fn main() {
    let fruit = String::from("banana");
    println!("{}", count_vowels(&fruit));
    println!("{}", count_vowels("kiwi"));

    let basket = vec![String::from("pear"), String::from("plum"), String::from("fig")];
    println!("{}", total_length(&basket));
    println!("{}", total_length(&basket[1..]));
}
```

```console
$ cargo run
   Compiling signatures v0.1.0 (/home/learner/lab/memory-and-ownership/signatures)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/signatures`
3
2
11
7
```

`total_length(&basket[1..])` works only because the parameter is a slice: it measures `plum` and `fig`, the list from index 1 on. A `&Vec<String>` parameter would refuse it.

## Methods: `&self`, `&mut self` and `self`

A method's first parameter is the value it is called on, its **receiver**, and it makes the same three choices:

```rust
struct Account {
    owner: String,
    balance: u32,
}

impl Account {
    fn balance(&self) -> u32 {
        self.balance
    }

    fn deposit(&mut self, amount: u32) {
        self.balance += amount;
    }

    fn close(self) -> u32 {
        println!("closing {}'s account", self.owner);
        self.balance
    }
}

fn main() {
    let mut account = Account { owner: String::from("Ada"), balance: 10 };
    account.deposit(25);
    println!("balance: {}", account.balance());
    let paid_out = account.close();
    println!("paid out: {paid_out}");
}
```

```console
$ cargo run
   Compiling signatures v0.1.0 (/home/learner/lab/memory-and-ownership/signatures)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/signatures`
balance: 35
closing Ada's account
paid out: 35
```

- `balance(&self)` reads the account: a shared borrow.
- `deposit(&mut self, ...)` changes it: a mutable borrow, so `account` must be `let mut`.
- `close(self)` takes the whole account. After `account.close()`, the account is gone, which is what closing should mean. Try to read it after closing:

```rust
struct Account {
    owner: String,
    balance: u32,
}

impl Account {
    fn close(self) -> u32 {
        println!("closing {}'s account", self.owner);
        self.balance
    }
}

fn main() {
    let account = Account { owner: String::from("Ada"), balance: 10 };
    let paid_out = account.close();
    println!("paid out: {paid_out}");
    println!("balance: {}", account.balance);
}
```

```console
$ cargo run
   Compiling signatures v0.1.0 (/home/learner/lab/memory-and-ownership/signatures)
error[E0382]: borrow of moved value: `account`
  --> src/main.rs:17:29
   |
14 |     let account = Account { owner: String::from("Ada"), balance: 10 };
   |         ------- move occurs because `account` has type `Account`, which does not implement the `Copy` trait
15 |     let paid_out = account.close();
   |                            ------- `account` moved due to this method call
16 |     println!("paid out: {paid_out}");
17 |     println!("balance: {}", account.balance);
   |                             ^^^^^^^^^^^^^^^ value borrowed here after move
   |
note: `Account::close` takes ownership of the receiver `self`, which moves `account`
  --> src/main.rs:7:14
   |
 7 |     fn close(self) -> u32 {
   |              ^^^^

For more information about this error, try `rustc --explain E0382`.
error: could not compile `signatures` (bin "signatures") due to 1 previous error
```

The note names the cause: `close` takes ownership of its receiver. The compiler stops you from using an account after it was closed, a whole kind of bug ruled out by one choice of receiver.

## How to choose

For each parameter, ask what the function does with it:

1. **Only reads it?** Borrow: `&str` for text, `&[T]` for a list, `&T` otherwise. This is the most common answer.
2. **Changes it, and the caller keeps it?** Borrow to change: `&mut T`.
3. **Keeps it, by putting it in a list or a struct, or uses it up?** Take it: `T`.

And for the result: if the function makes something new, return it as an owned value, never a reference to its own variable. When in doubt, start with a borrow: the compiler tells you if the function needs more.

## Check yourself

What does this program print?

```rust
fn shout(mut text: String) -> String {
    text.push_str("!!");
    text
}

fn main() {
    let greeting = String::from("hello");
    let loud = shout(greeting);
    println!("{loud} {}", loud.len());
}
```

```quiz
id: predict-take-and-give-back
question: What does the program above print?
options:
  - text: "`hello!! 7`"
    correct: true
  - text: "`hello!! 5`"
    why: "`len()` is measured after the two `!` were added: 7 bytes."
  - text: "E0382: `greeting` moved into `shout`"
    why: "It did move, but the program uses `loud`, the value `shout` handed back, not `greeting`."
explain: "The text moves into `shout`, gets `!!`, and moves out again into `loud`. Printing `greeting` instead would be E0382."
```

What does this program print?

```rust
fn count(list: Vec<u32>) -> usize {
    list.len()
}

fn main() {
    let a = vec![1, 2, 3];
    let n = count(a);
    let b = vec![4, 5];
    let m = count(b.clone());
    println!("{n} {m} {}", b.len());
}
```

```quiz
id: predict-clone-into-function
question: What happens when the program above is built and run?
options:
  - text: "It prints `3 2 2`"
    correct: true
  - text: "E0382: `b` moved into `count`"
    why: "`count(b.clone())` gives the function a copy and keeps `b`."
  - text: "E0382: `a` moved into `count`"
    why: "`a` did move, but nothing uses it afterwards."
explain: "This works, but `count` only reads its list. With `list: &[u32]`, neither the move of `a` nor the clone of `b` would be needed."
```

What does this program print?

```rust
struct Counter {
    count: u32,
}

impl Counter {
    fn tick(&mut self) {
        self.count += 1;
    }

    fn get(&self) -> u32 {
        self.count
    }

    fn finish(self) -> u32 {
        self.count * 10
    }
}

fn main() {
    let mut c = Counter { count: 0 };
    c.tick();
    c.tick();
    let now = c.get();
    c.tick();
    let last = c.finish();
    println!("{now} {last}");
}
```

```quiz
id: predict-receivers
question: What does the program above print?
options:
  - text: "`2 30`"
    correct: true
  - text: "`3 30`"
    why: "`now` is read after two ticks. The third tick comes after it."
  - text: "`2 20`"
    why: "There are three ticks before `finish`, so `count` is 3 and `finish` returns 30."
  - text: "E0382: `finish` takes `c`"
    why: "`finish` does take `c`, but it is the last thing that uses it."
explain: "`tick` borrows to change, `get` borrows to read, and `finish` takes the counter for good."
```

```quiz
id: choose-reads-only
question: "A function returns how many books on a shelf are by a given author. The caller keeps the shelf. Which signature fits best?"
options:
  - text: "`fn count_by(shelf: &[Book], author: &str) -> usize`"
    correct: true
  - text: "`fn count_by(shelf: Vec<Book>, author: String) -> usize`"
    why: "The function would take the shelf away, and every caller would lose it or have to clone it."
  - text: "`fn count_by(shelf: &mut Vec<Book>, author: &str) -> usize`"
    why: "It works, but it asks for the right to change the shelf without needing it, and it blocks every other reader while it runs."
explain: "A function that only reads takes shared borrows, as `&[T]` and `&str` so it accepts the most callers."
```

```quiz
id: choose-keeps-it
question: "A function puts a new book on a shelf. Which signature fits?"
options:
  - text: "`fn add_book(shelf: &mut Vec<Book>, book: Book)`"
    correct: true
  - text: "`fn add_book(shelf: &mut Vec<Book>, book: &Book)`"
    why: "A shelf of `Book`s must own each book. With a borrow, the function would have to clone it to store it."
  - text: "`fn add_book(shelf: Vec<Book>, book: Book)`"
    why: "The shelf would move into the function, get the book, and be dropped when the function returns, so the caller's shelf would be gone."
explain: "The shelf changes and stays the caller's: `&mut`. The book is kept: taken by value."
```

## Practice

**Prepare the sandbox for this task** makes `library`, `labels` and `bank_account` in `~/lab/memory-and-ownership`, if they are not there yet.

```task
id: choose-the-signatures
title: The right signatures for a library
goal: |
  `~/lab/memory-and-ownership/library` is a library package with a `Book` struct and four functions whose bodies work, but every parameter takes ownership. Change the parameter types, and only what has to change with them, so that a program can call them like this:

  - `new_book("Emma", "Jane Austen")` makes a `Book` from text in quotes, not on loan;
  - `count_by(&shelf, "Jane Austen")` counts a shelf's books by an author, and the shelf can be used afterwards;
  - `lend(&mut shelf[0])` marks that book on loan, on the shelf itself;
  - `add_book(&mut shelf, book)` puts a book at the end of the shelf.

  The checks call each function that way.
hints:
  - "`new_book` and `count_by` read text: `&str`. A `Book` still needs owned `String` fields, so `new_book` makes them with `String::from(title)`."
  - "`count_by` only reads the shelf: `&[Book]`. `lend` changes one book: `&mut Book`. `add_book` changes the shelf and keeps the book: `&mut Vec<Book>` and `Book`."
folder: /home/learner/lab/memory-and-ownership/library
setup: |
  @include shared/signatures.sh
checks:
  - name: new_book makes a book from text in quotes
    run: |
      sy-test /home/learner/lab/memory-and-ownership/library <<'RS'
      use library::new_book;
      #[test]
      fn from_text() {
          let book = new_book("Emma", "Jane Austen");
          assert_eq!(book.title, "Emma");
          assert_eq!(book.author, "Jane Austen");
          assert!(!book.on_loan);
      }
      RS
    expect: ok
  - name: count_by borrows the shelf
    run: |
      sy-test /home/learner/lab/memory-and-ownership/library <<'RS'
      use library::{count_by, Book};
      fn book(title: &str, author: &str) -> Book {
          Book { title: String::from(title), author: String::from(author), on_loan: false }
      }
      #[test]
      fn counts_and_keeps_the_shelf() {
          let shelf = vec![book("Emma", "Jane Austen"), book("Dracula", "Bram Stoker"), book("Persuasion", "Jane Austen")];
          assert_eq!(count_by(&shelf, "Jane Austen"), 2);
          assert_eq!(count_by(&shelf, "Mary Shelley"), 0);
          assert_eq!(shelf.len(), 3);
      }
      RS
    expect: ok
  - name: lend changes the book on the shelf
    run: |
      sy-test /home/learner/lab/memory-and-ownership/library <<'RS'
      use library::{lend, Book};
      fn book(title: &str, author: &str) -> Book {
          Book { title: String::from(title), author: String::from(author), on_loan: false }
      }
      #[test]
      fn lends_in_place() {
          let mut shelf = vec![book("Emma", "Jane Austen"), book("Dracula", "Bram Stoker")];
          lend(&mut shelf[1]);
          assert!(!shelf[0].on_loan);
          assert!(shelf[1].on_loan);
      }
      RS
    expect: ok
  - name: add_book puts the book on the caller's shelf
    run: |
      sy-test /home/learner/lab/memory-and-ownership/library <<'RS'
      use library::{add_book, Book};
      fn book(title: &str, author: &str) -> Book {
          Book { title: String::from(title), author: String::from(author), on_loan: false }
      }
      #[test]
      fn adds_at_the_end() {
          let mut shelf = Vec::new();
          add_book(&mut shelf, book("Emma", "Jane Austen"));
          add_book(&mut shelf, book("Dracula", "Bram Stoker"));
          assert_eq!(shelf.len(), 2);
          assert_eq!(shelf[1].title, "Dracula");
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/memory-and-ownership/library
  cat > src/lib.rs <<'RS'
  pub struct Book {
      pub title: String,
      pub author: String,
      pub on_loan: bool,
  }

  /// A new book, not on loan.
  pub fn new_book(title: &str, author: &str) -> Book {
      Book { title: String::from(title), author: String::from(author), on_loan: false }
  }

  /// How many books on the shelf are by `author`.
  pub fn count_by(shelf: &[Book], author: &str) -> usize {
      let mut count = 0;
      for book in shelf {
          if book.author == author {
              count += 1;
          }
      }
      count
  }

  /// Marks the book as lent out.
  pub fn lend(book: &mut Book) {
      book.on_loan = true;
  }

  /// Puts the book at the end of the shelf.
  pub fn add_book(shelf: &mut Vec<Book>, book: Book) {
      shelf.push(book);
  }
  RS
```

```task
id: return-the-label
title: Return the label itself
goal: |
  `~/lab/memory-and-ownership/labels` prints the library's name and two shelf labels, but neither function builds: one is E0106 and the other E0515, because each returns a reference to its own local variable. Make both return an owned `String` so that it prints:

      Riverside Library
      Dune, shelf 4
      Emma, shelf 9
hints:
  - "Each function's variable is dropped when the function returns, so a reference to it would point at freed memory."
  - "Change each `-> &String` to `-> String`, and return the variable itself, `name` and `label`, without the `&`."
folder: /home/learner/lab/memory-and-ownership/labels
setup: |
  @include shared/signatures.sh
checks:
  - name: The program prints the name and both labels
    run: sy-run /home/learner/lab/memory-and-ownership/labels
    expect: |-
      Riverside Library
      Dune, shelf 4
      Emma, shelf 9
  - name: Both functions return a String
    run: grep -c -E '\) -> String' /home/learner/lab/memory-and-ownership/labels/src/main.rs
    expect: "2"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/labels
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/labels
  cat > src/main.rs <<'RS'
  fn library_name() -> String {
      let name = String::from("Riverside Library");
      name
  }

  fn shelf_label(title: &str, shelf: u32) -> String {
      let label = format!("{title}, shelf {shelf}");
      label
  }

  fn main() {
      println!("{}", library_name());
      println!("{}", shelf_label("Dune", 4));
      println!("{}", shelf_label("Emma", 9));
  }
  RS
  cargo run
```

```task
id: borrow-the-account
title: An account that stays open
goal: |
  `~/lab/memory-and-ownership/bank_account` prints a report, makes a deposit and prints the report again, but it does not build: both methods take `self`, so the first `report` uses up the account, and `deposit` cannot change it. Give each method the receiver it needs so that it prints:

      Sam: 500 cents
      Sam: 750 cents
hints:
  - "`report` only reads the account; `deposit` changes it."
  - "`fn report(&self)` and `fn deposit(&mut self, amount: u32)`. The calls in `main` stay as they are."
folder: /home/learner/lab/memory-and-ownership/bank_account
setup: |
  @include shared/signatures.sh
checks:
  - name: The program prints both reports
    run: sy-run /home/learner/lab/memory-and-ownership/bank_account
    expect: |-
      Sam: 500 cents
      Sam: 750 cents
  - name: report takes &self and deposit takes &mut self
    run: |
      grep -c -F 'fn report(&self)' /home/learner/lab/memory-and-ownership/bank_account/src/main.rs
      grep -c -F 'fn deposit(&mut self' /home/learner/lab/memory-and-ownership/bank_account/src/main.rs
    expect: |-
      1
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/bank_account
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/bank_account
  cat > src/main.rs <<'RS'
  struct Account {
      owner: String,
      balance: u32,
  }

  impl Account {
      fn report(&self) -> String {
          format!("{}: {} cents", self.owner, self.balance)
      }

      fn deposit(&mut self, amount: u32) {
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
  cargo run
```

```mistakes Common mistakes
- **Returning a reference to a local variable.** ``error[E0515]: cannot return reference to local variable `label` `` when the function was lent something, ``error[E0106]: missing lifetime specifier`` when it was not. Return the owned value.
- **Taking `String` where `&str` would do.** Every caller has to give their text away or clone it, and the note `this parameter takes ownership of the value` appears in their E0382.
- **Changing the struct in a `&self` method.** ``error[E0594]: cannot assign to `self.balance`, which is behind a `&` reference``. A method that changes takes `&mut self`.
- **Using a value after a method that takes `self`.** E0382 with ``note: `Account::close` takes ownership of the receiver `self` ``. Give the method `&self` or `&mut self` unless using the value up is the point.
- **Asking for `&mut` when `&` would do.** It builds, but every caller needs `let mut`, and no one else can read the value while the function has it. Borrow to change only what the function changes.
```

## Words from this lesson

- **signature**: a function's first line, with its name, parameter types and result type; it says what the function does with what it is given.
- **local variable**: a variable made inside a function, dropped when the function returns.
- **lifetime**: how long a reference stays valid; a returned reference must borrow from something that outlives the call.
- **receiver**: the value a method is called on, taken as `self`, `&self` or `&mut self`.
