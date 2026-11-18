---
id: borrowing
title: Borrowing
summary: "A reference, written with `&`, lets a function or a variable look at a value without owning it, so the owner keeps it. You can lend a value to as many readers as you like, but a reader cannot change it, and the owner cannot give it away while it is lent."
minutes: 30
objectives:
  - "Lend a value to a function with `&` and take a reference as a parameter"
  - "Take `&str` and `&[T]` parameters, and follow a reference to its value with `*`"
  - "Read E0308, E0596 and E0505 when a borrow is used the wrong way"
sources:
  - title: The Rust Programming Language, References and Borrowing
    url: https://doc.rust-lang.org/book/ch04-02-references-and-borrowing.html
  - title: Rust by Example, Borrowing
    url: https://doc.rust-lang.org/rust-by-example/scope/borrow.html
  - title: E0505 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0505.html
resources:
  - title: The reference type in the standard library
    url: https://doc.rust-lang.org/std/primitive.reference.html
    kind: reference
    note: "What `&` and `&mut` are, and which things a reference does for you, such as comparing and printing."
  - title: E0596 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0596.html
    kind: reference
    note: "The error for changing something through a `&` reference, with its fixes."
---

## Lending instead of giving

When a friend wants to read your recipe book, you lend it. They read it, they give it back, and it is still yours. The last lesson's `shelve(title)` did something stranger: to let a function print a title, it gave the title away for good, and `main` could not use it again. Most functions only need to look at a value. Rust lets you lend it to them.

## References

`&title` makes a **reference** to `title`: a value that points at `title` without owning it. Making a reference is called **borrowing**, and the type of a reference to a `String` is written `&String`, said "a borrowed `String`" or "a reference to a `String`".

```rust
fn describe(book: &String) {
    println!("{book} is {} bytes long", book.len());
}

fn main() {
    let title = String::from("Dune");
    describe(&title);
    describe(&title);
    println!("still mine: {title}");
}
```

```console
$ cargo run
   Compiling lending v0.1.0 (/home/learner/lab/memory-and-ownership/lending)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/lending`
Dune is 4 bytes long
Dune is 4 bytes long
still mine: Dune
```

- `fn describe(book: &String)`: the parameter's type has a `&`, so `describe` asks for a borrowed `String`, not for one of its own.
- `describe(&title)`: the `&` at the call lends `title`. It is needed at both ends: the function says it borrows, and the caller says it lends.
- `book.len()` and `println!("{book}")` work through the reference as if `book` were the `String` itself.
- When `describe` returns, `book` goes away. It never owned the text, so nothing is dropped. `main` can lend `title` again, and print it at the end.

```text
 describe's frame               main's frame                          heap
 +---------------------+        +---------------------------+
 | book  address ------+------> | title  pointer  ----------+-----> "Dune"
 +---------------------+        |        length   4         |
                                |        capacity 4         |
                                +---------------------------+
```

A reference is a pointer, like the one inside the `String`, with one difference: the compiler checks every use of it, so it always points at a value that is still alive.

### Borrowed text and borrowed lists

In [[text]] you met `&str`, text you look at but do not own. Now you can read the `&`: a `&str` is borrowed text. When a function asks for a `&str`, Rust turns a `&String` into one by itself, so a function that takes `&str` accepts both a lent `String` and text written in quotes:

```rust
fn describe(book: &str) {
    println!("{book} is {} bytes long", book.len());
}

fn main() {
    let title = String::from("Dune");
    describe(&title);
    describe("Emma");
    println!("still mine: {title}");
}
```

```console
$ cargo run
   Compiling lending v0.1.0 (/home/learner/lab/memory-and-ownership/lending)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/lending`
Dune is 4 bytes long
Emma is 4 bytes long
still mine: Dune
```

Lists work the same way. A slice from [[lists]], `&[u32]`, is a borrowed run of items, and a `&Vec<u32>` turns into one by itself. So a function that only reads text takes `&str`, and one that only reads a list takes `&[T]`, where `T` stands for the type of the items, as in `&[u32]` or `&[String]`. Those take the most kinds of argument.

## Borrowing in loops and from lists

`for item in &groceries` borrows the list for the loop, which hands out a borrowed item, a `&String`, each turn. `&groceries[0]` borrows one item. The list stays where it is, with its owner:

```rust
fn main() {
    let groceries = vec![String::from("milk"), String::from("eggs")];
    let first = &groceries[0];
    for item in &groceries {
        println!("- {item}");
    }
    println!("{} items, first {first}", groceries.len());
}
```

```console
$ cargo run
   Compiling lending v0.1.0 (/home/learner/lab/memory-and-ownership/lending)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/lending`
- milk
- eggs
2 items, first milk
```

Here `first` and the loop borrow `groceries` at the same time. That is fine: you can lend a value to as many readers as you like at once, because none of them can change it.

## Following a reference with `*`

Borrowed numbers need one more step. This function counts the prices under a limit:

```rust
fn count_cheap(prices: &[u32], limit: u32) -> usize {
    let mut count = 0;
    for price in prices {
        if price < limit {
            count += 1;
        }
    }
    count
}

fn main() {
    let prices = vec![120, 45, 300, 80];
    println!("{} cheap", count_cheap(&prices, 100));
}
```

```console
$ cargo run
   Compiling lending v0.1.0 (/home/learner/lab/memory-and-ownership/lending)
error[E0308]: mismatched types
 --> src/main.rs:4:20
  |
4 |         if price < limit {
  |                    ^^^^^ expected `&u32`, found `u32`
  |
help: consider dereferencing the borrow
  |
4 |         if *price < limit {
  |            +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `lending` (bin "lending") due to 1 previous error
```

The loop goes over a borrowed list, so each `price` is a `&u32`, a reference to a number in the list, and `limit` is a `u32`, a number. Comparing the two is comparing different types. A `*` before a reference follows it to the value it points at, which is called **dereferencing**: `*price` is the `u32` itself.

```rust
fn count_cheap(prices: &[u32], limit: u32) -> usize {
    let mut count = 0;
    for price in prices {
        if *price < limit {
            count += 1;
        }
    }
    count
}

fn main() {
    let prices = vec![120, 45, 300, 80];
    println!("{} cheap", count_cheap(&prices, 100));
    println!("{} prices", prices.len());
}
```

```console
$ cargo run
   Compiling lending v0.1.0 (/home/learner/lab/memory-and-ownership/lending)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/lending`
2 cheap
4 prices
```

Printing and calling methods such as `len()` follow a reference by themselves, so you rarely need the `*` for them. Comparing a reference with a number does not, and the compiler's `help` puts the `*` exactly where it goes.

## What a borrower cannot do

A borrow is for looking. A function that tries to change what it borrowed with `&` does not build:

```rust
fn add_bread(list: &Vec<String>) {
    list.push(String::from("bread"));
}

fn main() {
    let list = vec![String::from("milk")];
    add_bread(&list);
    println!("{list:?}");
}
```

```console
$ cargo run
   Compiling lending v0.1.0 (/home/learner/lab/memory-and-ownership/lending)
error[E0596]: cannot borrow `*list` as mutable, as it is behind a `&` reference
 --> src/main.rs:2:5
  |
2 |     list.push(String::from("bread"));
  |     ^^^^ `list` is a `&` reference, so it cannot be borrowed as mutable
  |
help: consider changing this to be a mutable reference
  |
1 | fn add_bread(list: &mut Vec<String>) {
  |                     +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `lending` (bin "lending") due to 1 previous error
```

**Mutable** means "can be changed", as with `let mut`. `push` changes the list, and a `&` reference cannot change anything. The help suggests `&mut`, a reference that may change the value, which is the next lesson.

And the owner cannot give a value away while it is lent, just as you cannot sell a book a friend is still reading:

```rust
fn main() {
    let title = String::from("Emma");
    let loan = &title;
    let gift = title;
    println!("{loan} {gift}");
}
```

```console
$ cargo run
   Compiling lending v0.1.0 (/home/learner/lab/memory-and-ownership/lending)
error[E0505]: cannot move out of `title` because it is borrowed
 --> src/main.rs:4:16
  |
2 |     let title = String::from("Emma");
  |         ----- binding `title` declared here
3 |     let loan = &title;
  |                ------ borrow of `title` occurs here
4 |     let gift = title;
  |                ^^^^^ move out of `title` occurs here
5 |     println!("{loan} {gift}");
  |                ---- borrow later used here
  |
help: consider cloning the value if the performance cost is acceptable
  |
3 |     let loan = &title.clone();
  |                      ++++++++

For more information about this error, try `rustc --explain E0505`.
error: could not compile `lending` (bin "lending") due to 1 previous error
```

The three labels tell the story: the borrow starts on line 3, the move on line 4 would hand the text to `gift`, and line 5 still uses the borrow. If the move were allowed, `loan` would point at a `String` that no longer owns its text. Line 5 is what makes it an error: a borrow lasts until the last line that uses it, so without line 5 the program would build, with only warnings that `loan` and `gift` are never used.

The methods you wrote in [[structs]] used the same idea: `&self` means the method borrows the struct it is called on, to read it.

## Check yourself

What does this program print?

```rust
fn shout(text: &str) -> usize {
    println!("{text}!");
    text.len()
}

fn main() {
    let word = String::from("hello");
    let n = shout(&word);
    let m = shout(&word);
    println!("{word} {}", n + m);
}
```

```quiz
id: predict-lend-twice
question: What does the program above print?
options:
  - text: "`hello!`, `hello!`, then `hello 10`"
    correct: true
  - text: "`hello!`, then E0382 at the second call"
    why: "`shout` only borrows the text, so `word` still owns it and can lend it again."
  - text: "`hello!`, `hello!`, then `hello 5`"
    why: "Each call returns 5, and `n + m` adds both."
explain: "Lending with `&` leaves `word` as the owner, so it can be lent twice and printed at the end."
```

What does this program print?

```rust
fn main() {
    let prices = vec![4, 10, 7];
    let mut biggest = 0;
    for price in &prices {
        if *price > biggest {
            biggest = *price;
        }
    }
    println!("{biggest} of {}", prices.len());
}
```

```quiz
id: predict-biggest-price
question: What does the program above print?
options:
  - text: "`10 of 3`"
    correct: true
  - text: "E0382: the loop moved `prices`"
    why: "The loop goes over `&prices`, a borrow, so `prices` is still there after it."
  - text: "`7 of 3`"
    why: "The loop keeps the biggest so far: 4, then 10. 7 is not bigger than 10."
explain: "`*price` follows each borrowed item to its number, and `biggest` keeps the largest, 10."
```

What does this program print?

```rust
fn main() {
    let city = String::from("Oslo");
    let a = &city;
    let b = &city;
    let c = a;
    println!("{a} {b} {c} {city}");
}
```

```quiz
id: predict-many-readers
question: What happens when the program above is built and run?
options:
  - text: "It prints `Oslo Oslo Oslo Oslo`"
    correct: true
  - text: "E0382: `a` was moved into `c`"
    why: "A reference only reads, so giving it to another name copies it. `a` and `c` both point at `city`."
  - text: "E0505: `city` is borrowed three times"
    why: "Any number of readers may borrow a value at the same time."
explain: "All three references point at `city`, and `city` still owns the text."
```

What does this program print?

```rust
fn main() {
    let list = vec![String::from("tea")];
    let first = &list[0];
    let taken = list;
    println!("{first} {}", taken.len());
}
```

```quiz
id: predict-move-while-borrowed
question: What happens when the program above is built?
options:
  - text: "E0505, cannot move out of `list` because it is borrowed"
    correct: true
  - text: "It prints `tea 1`"
    why: "`first` points into the list, and line 5 still uses it after line 4 tried to give the list to `taken`."
  - text: "E0507, cannot move out of index"
    why: "`&list[0]` borrows the item instead of moving it out, which is allowed."
explain: "The owner cannot give a value away while a borrow of it is still to be used."
```

## Practice

**Prepare the sandbox for this task** makes `receipt` and `cold_days` in `~/lab/memory-and-ownership`, if they are not there yet.

```task
id: borrow-the-receipt
title: Print the receipt without giving it away
goal: |
  `~/lab/memory-and-ownership/receipt` passes the list of items to `print_receipt` and then counts them, but it does not build: `print_receipt` takes the list. Change `print_receipt` to borrow the list instead, and lend it at the call, with no `clone`, so that it prints:

      - tea
      - bread
      - jam
      3 items paid for
hints:
  - "The parameter's type changes from `Vec<String>` to a borrowed one: `&Vec<String>` works, and `&[String]` takes the most kinds of list."
  - "Then the call lends the list: `print_receipt(&items)`."
folder: /home/learner/lab/memory-and-ownership/receipt
setup: |
  @include shared/borrow.sh
checks:
  - name: The program prints the receipt and the count
    run: sy-run /home/learner/lab/memory-and-ownership/receipt
    expect: |-
      - tea
      - bread
      - jam
      3 items paid for
  - name: It builds with no clone, and print_receipt takes a reference
    run: |
      sy-build /home/learner/lab/memory-and-ownership/receipt
      grep -c clone /home/learner/lab/memory-and-ownership/receipt/src/main.rs
      grep -c -E 'fn print_receipt\([a-z_]+: &' /home/learner/lab/memory-and-ownership/receipt/src/main.rs
    expect: |-
      ok
      0
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/receipt
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/receipt
  cat > src/main.rs <<'RS'
  fn print_receipt(items: &[String]) {
      for item in items {
          println!("- {item}");
      }
  }

  fn main() {
      let items = vec![String::from("tea"), String::from("bread"), String::from("jam")];
      print_receipt(&items);
      println!("{} items paid for", items.len());
  }
  RS
  cargo run
```

```task
id: count-cold-readings
title: Count the cold readings
goal: |
  `~/lab/memory-and-ownership/cold_days` is a library with one function to finish. `count_cold(readings, limit)` gets a borrowed list of temperature readings and returns how many of them are below `limit` (a reading equal to the limit does not count). Its body is `todo!()`, a placeholder that stops the program if it runs. Replace it with a loop over the borrowed readings.

  The checks call it the way a program would, lending a list and using it again afterwards: with `let week = vec![3, -2, 5, 0, -4, 8, 1];`, `count_cold(&week, 1)` is 3 and `count_cold(&week, 6)` is 6.
hints:
  - "`for reading in readings` goes over the borrowed list, and each `reading` is a `&i32`."
  - "Compare the number the reference points at: `if *reading < limit`."
folder: /home/learner/lab/memory-and-ownership/cold_days
setup: |
  @include shared/borrow.sh
checks:
  - name: It counts the readings below the limit
    run: |
      sy-test /home/learner/lab/memory-and-ownership/cold_days <<'RS'
      use cold_days::count_cold;
      #[test]
      fn counts_below_the_limit() {
          let week = vec![3, -2, 5, 0, -4, 8, 1];
          assert_eq!(count_cold(&week, 1), 3);
          assert_eq!(count_cold(&week, 6), 6);
          assert_eq!(week.len(), 7);
      }
      RS
    expect: ok
  - name: A warm week and an empty list both count 0
    run: |
      sy-test /home/learner/lab/memory-and-ownership/cold_days <<'RS'
      use cold_days::count_cold;
      #[test]
      fn none_below() {
          let warm = vec![20, 21, 19];
          assert_eq!(count_cold(&warm, 10), 0);
          assert_eq!(count_cold(&warm, 19), 0);
      }
      #[test]
      fn empty() {
          let none: Vec<i32> = Vec::new();
          assert_eq!(count_cold(&none, 10), 0);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/cold_days
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/cold_days
  cat > src/lib.rs <<'RS'
  /// How many of the readings are below `limit`. The readings are only lent to the function.
  pub fn count_cold(readings: &[i32], limit: i32) -> usize {
      let mut count = 0;
      for reading in readings {
          if *reading < limit {
              count += 1;
          }
      }
      count
  }
  RS
```

```mistakes Common mistakes
- **Forgetting the `&` at the call.** A function that takes `&String`, called as `describe(title)`, gives ``error[E0308]: mismatched types`` with ``expected `&String`, found `String` `` and the help `consider borrowing here`.
- **Taking `&String` where `&str` would do.** `describe("Emma")` then fails with ``expected `&String`, found `&str` ``. A `&str` parameter accepts both.
- **Comparing a reference with a number.** ``expected `&u32`, found `u32` ``: write `*price < limit`.
- **Changing what you borrowed with `&`.** ``error[E0596]: cannot borrow `*list` as mutable, as it is behind a `&` reference``. A reader cannot change the value; the next lesson's `&mut` can.
- **Moving a value while it is still lent.** ``error[E0505]: cannot move out of `title` because it is borrowed``. Finish with the borrow first, or do not move the value.
```

## Words from this lesson

- **reference**: a value that points at another value without owning it, written `&name`.
- **borrow**: to make a reference to a value; the owner lends it and keeps it.
- **`&T`**: the type of a reference to a value of type `T`, where `T` stands for any type, such as `&String`; said "a borrowed `T`".
- **`&str`**: borrowed text; a `&String` turns into one by itself.
- **`&[T]`**: a borrowed run of list items, a slice; a `&Vec<T>` turns into one by itself.
- **dereference**: to follow a reference to the value it points at, with `*`.
- **mutable**: able to be changed.
