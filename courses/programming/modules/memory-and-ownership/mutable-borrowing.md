---
id: mutable-borrowing
title: Borrowing to change
summary: "A mutable reference, written `&mut`, lends a value so the borrower can change it. Rust allows either one writer or any number of readers at a time, never both, and that one rule stops a reference from pointing at memory that has moved or been freed."
minutes: 35
objectives:
  - "Lend a value with `&mut` so a function can change it, and change a number through it with `*`"
  - "State the one-writer rule and read E0499 and E0502"
  - "Explain why a reference into a `Vec` cannot survive a `push`, and reorder code so a borrow ends in time"
sources:
  - title: The Rust Programming Language, References and Borrowing (Mutable References)
    url: https://doc.rust-lang.org/book/ch04-02-references-and-borrowing.html
  - title: Rust by Example, Mutability
    url: https://doc.rust-lang.org/rust-by-example/scope/borrow/mut.html
  - title: E0502 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0502.html
resources:
  - title: Rust by Example, Aliasing
    url: https://doc.rust-lang.org/rust-by-example/scope/borrow/alias.html
    kind: guide
    note: "Readers and a writer of the same value, and how the order of the lines decides what builds."
  - title: E0499 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0499.html
    kind: reference
    note: "Two mutable borrows at once, with the fix of finishing with the first before making the second."
---

## A list on the fridge

A shopping list on the fridge can be read by everyone in the house at once. Trouble starts when people write: two people writing on it at the same moment make a mess, and if someone rewrites the list while you are copying an item from it, what you copied may no longer be there. Rust's rule for borrowing to change is the same house rule: any number of readers, or one writer, never both.

## Lending to change: `&mut`

A **mutable reference**, written `&mut`, lends a value so the borrower can change it. The plain `&` from the last lesson is called a **shared reference**: it can be shared among many readers, and none of them can change the value.

```rust
fn add_item(list: &mut Vec<String>, item: &str) {
    list.push(String::from(item));
}

fn main() {
    let mut list = Vec::new();
    add_item(&mut list, "milk");
    add_item(&mut list, "eggs");
    println!("{list:?}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/changing`
["milk", "eggs"]
```

`mut` appears in three places, and each one is a promise someone has to make:

- `let mut list`: the owner agrees that the list may change.
- `&mut list` at each call: the owner lends it to be changed.
- `list: &mut Vec<String>` in the function: the function says it will change what it borrows.

Leave out the first, and the owner has not agreed:

```rust
fn add_item(list: &mut Vec<String>, item: &str) {
    list.push(String::from(item));
}

fn main() {
    let list = Vec::new();
    add_item(&mut list, "milk");
    println!("{list:?}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
error[E0596]: cannot borrow `list` as mutable, as it is not declared as mutable
 --> src/main.rs:7:14
  |
7 |     add_item(&mut list, "milk");
  |              ^^^^^^^^^ cannot borrow as mutable
  |
help: consider changing this to be mutable
  |
6 |     let mut list = Vec::new();
  |         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `changing` (bin "changing") due to 1 previous error
```

## Changing a number through a reference

To change a number someone lent you, follow the reference with `*`, as you did to read one, and assign to what it points at:

```rust
fn add_points(score: &mut u32, points: u32) {
    *score += points;
}

fn main() {
    let mut score = 0;
    add_points(&mut score, 10);
    add_points(&mut score, 5);
    println!("score: {score}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/changing`
score: 15
```

`*score += points` adds to `main`'s `score`, the number the reference points at. Without the `*`, Rust reads `score += points` as adding to the reference itself, which makes no sense:

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
error[E0368]: binary assignment operation `+=` cannot be applied to type `&mut u32`
 --> src/main.rs:2:5
  |
2 |     score += points;
  |     -----^^^^^^^^^^
  |     |
  |     cannot use `+=` on type `&mut u32`
  |
help: `+=` can be used on `u32` if you dereference the left-hand side
  |
2 |     *score += points;
  |     +

For more information about this error, try `rustc --explain E0368`.
error: could not compile `changing` (bin "changing") due to 1 previous error
```

### A copy is not a loan

What if the function takes the number itself, `score: u32`, and tries to change it?

```rust
fn add_points(score: u32, points: u32) {
    score += points;
}

fn main() {
    let score = 0;
    add_points(score, 10);
    println!("score: {score}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
error[E0384]: cannot assign to immutable argument `score`
 --> src/main.rs:2:5
  |
2 |     score += points;
  |     ^^^^^^^^^^^^^^^ cannot assign to immutable argument
  |
help: consider making this binding mutable
  |
1 | fn add_points(mut score: u32, points: u32) {
  |               +++

warning: variable `score` is assigned to, but never used
 --> src/main.rs:1:15
  |
1 | fn add_points(score: u32, points: u32) {
  |               ^^^^^
  |
  = note: consider using `_score` instead
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: value assigned to `score` is never read
 --> src/main.rs:2:5
  |
2 |     score += points;
  |     ^^^^^^^^^^^^^^^
  |
  = help: maybe it is overwritten before being read?
  = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0384`.
warning: `changing` (bin "changing") generated 2 warnings
error: could not compile `changing` (bin "changing") due to 1 previous error; 2 warnings emitted
```

The help's fix, `mut score: u32`, makes it build, and the warnings explain why that is the wrong fix: with it, the program prints `score: 0`. A `u32` is copied into the parameter, so the function changes its own copy, which is dropped when it returns. To change the caller's number, the function has to borrow it with `&mut`. Warnings like ``value assigned to `score` is never read`` are often the compiler telling you this.

## Changing every item

A `for` loop over `&mut list` lends each item to be changed, one turn at a time:

```rust
fn main() {
    let mut prices = vec![100, 250, 40];
    for price in &mut prices {
        *price = *price * 9 / 10;
    }
    println!("{prices:?}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/changing`
[90, 225, 36]
```

Each `price` is a `&mut u32` into the list. `*price * 9 / 10` reads the number, and `*price = ...` writes the new one back into the list: every price is 10% lower, rounded down by whole-number division.

## The one-writer rule

The Rust Book puts the rule this way: "At any given time, you can have *either* one mutable reference *or* any number of immutable references." Immutable references are the shared `&` ones. Two writers at once do not build:

```rust
fn main() {
    let mut list = vec![String::from("milk")];
    let a = &mut list;
    let b = &mut list;
    a.push(String::from("eggs"));
    b.push(String::from("bread"));
    println!("{list:?}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
error[E0499]: cannot borrow `list` as mutable more than once at a time
 --> src/main.rs:4:13
  |
3 |     let a = &mut list;
  |             --------- first mutable borrow occurs here
4 |     let b = &mut list;
  |             ^^^^^^^^^ second mutable borrow occurs here
5 |     a.push(String::from("eggs"));
  |     - first borrow later used here

For more information about this error, try `rustc --explain E0499`.
error: could not compile `changing` (bin "changing") due to 1 previous error
```

Nor does a reader and a writer at once. This is the case that matters most:

```rust
fn main() {
    let mut list = vec![String::from("milk")];
    let first = &list[0];
    list.push(String::from("eggs"));
    println!("first: {first}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
error[E0502]: cannot borrow `list` as mutable because it is also borrowed as immutable
 --> src/main.rs:4:5
  |
3 |     let first = &list[0];
  |                  ---- immutable borrow occurs here
4 |     list.push(String::from("eggs"));
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ mutable borrow occurs here
5 |     println!("first: {first}");
  |                       ----- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `changing` (bin "changing") due to 1 previous error
```

`push` needs a `&mut` borrow of the list, because it changes it, while `first` is still a reader. Why should that matter? Think back to the first lesson of this module: when a `Vec` is full, `push` can move every item to a bigger block and free the old one.

```text
 first --> [ milk ]                     old block, room for 1

 list.push("eggs"): the list needs room for 2, so it
   1. asks for a new block, 2. copies "milk" across, 3. frees the old block

 first --> [ freed memory ]             first still points here
 list  --> [ milk | eggs ]              the list's new block
```

After the push, `first` would point at memory that has been freed and may already hold something else. A reference like that is called a **dangling reference**. In C and C++ this program compiles, and may print garbage, crash, or seem to work until the day it does not. Rust does not try to work out whether this particular push would move the items; it refuses any writer while a reader is alive, and the problem cannot happen.

### A borrow lasts until its last use

The fix is usually to reorder lines. A borrow lasts from the line that makes it to the last line that uses it, not to the end of the block. Print `first` before the push, and its borrow is over by then:

```rust
fn main() {
    let mut list = vec![String::from("milk")];
    let first = &list[0];
    println!("first: {first}");
    list.push(String::from("eggs"));
    println!("{list:?}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/changing`
first: milk
["milk", "eggs"]
```

### Changing a list while you loop over it

A `for` loop over `&list` is a reader for the whole loop, so the loop cannot push to the same list:

```rust
fn main() {
    let mut list = vec![String::from("milk"), String::from("eggs")];
    for item in &list {
        if item == "milk" {
            list.push(String::from("cereal"));
        }
    }
    println!("{list:?}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
error[E0502]: cannot borrow `list` as mutable because it is also borrowed as immutable
 --> src/main.rs:5:13
  |
3 |       for item in &list {
  |       -           -----
  |       |           |
  |       |           immutable borrow occurs here
  |  _____|           immutable borrow later used here
  | |
4 | |         if item == "milk" {
5 | |             list.push(String::from("cereal"));
  | |             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ mutable borrow occurs here
6 | |         }
7 | |     }
  | |_____- this for loop borrows `list` immutably, preventing mutation within its body
  |
  = help: consider using an index-based loop instead, or collecting modifications into a separate collection

For more information about this error, try `rustc --explain E0502`.
error: could not compile `changing` (bin "changing") due to 1 previous error
```

The help gives the usual fix, "collecting modifications into a separate collection": gather the new items in another list during the loop, and add them once the loop, and its borrow, has ended:

```rust
fn main() {
    let mut list = vec![String::from("milk"), String::from("eggs")];
    let mut extra = Vec::new();
    for item in &list {
        if item == "milk" {
            extra.push(String::from("cereal"));
        }
    }
    for item in extra {
        list.push(item);
    }
    println!("{list:?}");
}
```

```console
$ cargo run
   Compiling changing v0.1.0 (/home/learner/lab/memory-and-ownership/changing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/changing`
["milk", "eggs", "cereal"]
```

The methods in [[structs]] that took `&mut self` follow the same rule: the method borrows the struct to change it, so it can only be called on a `let mut` variable, and not while a reader of the struct is still in use. Inside such a method, `self.balance += amount` needs no `*`: a dot follows a reference by itself. A field of any struct lent with `&mut` is changed the same way, so with `book: &mut Book`, `book.on_loan = true;` changes the caller's book.

## Check yourself

What does this program print?

```rust
fn double(n: &mut i32) {
    *n *= 2;
}

fn main() {
    let mut x = 3;
    double(&mut x);
    double(&mut x);
    println!("{x}");
}
```

```quiz
id: predict-double-twice
question: What does the program above print?
options:
  - text: "`12`"
    correct: true
  - text: "`6`"
    why: "`double` is called twice, and each call changes `main`'s `x`: 3, then 6, then 12."
  - text: "`3`"
    why: "`&mut x` lends `x` itself, not a copy, so the changes stay."
explain: "Each call follows the reference with `*n` and doubles the number `x` holds."
```

What does this program print?

```rust
fn main() {
    let mut scores = vec![5, 8, 2];
    for s in &mut scores {
        *s += 10;
    }
    let total = scores[0] + scores[2];
    println!("{scores:?} {total}");
}
```

```quiz
id: predict-change-every-item
question: What does the program above print?
options:
  - text: "`[15, 18, 12] 27`"
    correct: true
  - text: "`[5, 8, 2] 7`"
    why: "The loop goes over `&mut scores`, so `*s += 10` changes the items in the list."
  - text: "`[15, 18, 12] 33`"
    why: "`scores[0] + scores[2]` is the first and the third: 15 and 12."
explain: "Every item gets 10 more, then the first and third are added: 15 + 12 = 27."
```

What does this program print?

```rust
fn main() {
    let mut balance = 100;
    let r = &mut balance;
    *r -= 30;
    println!("{balance}");
    balance += 5;
    println!("{balance}");
}
```

```quiz
id: predict-borrow-ends
question: What happens when the program above is built and run?
options:
  - text: "It prints `70`, then `75`"
    correct: true
  - text: "E0502: `balance` is borrowed by `r` when it is printed"
    why: "`r` is last used on line 4. Its borrow ends there, before `balance` is read."
  - text: "It prints `100`, then `105`"
    why: "`*r -= 30` changes `balance` itself through the reference."
explain: "A borrow lasts until its last use, so once `*r -= 30` has run, `balance` is free to be read and changed again."
```

What happens in this shorter version, where `balance` is printed before the reference's last use?

```rust
fn main() {
    let mut balance = 100;
    let r = &mut balance;
    println!("{balance}");
    *r -= 30;
}
```

```quiz
id: predict-reader-while-writer
question: What happens when the program above is built?
options:
  - text: "E0502, cannot borrow `balance` as immutable because it is also borrowed as mutable"
    correct: true
  - text: "It prints `100`"
    why: "Printing reads `balance` while `r`, a writer, is still to be used on line 5."
  - text: "E0499, cannot borrow `balance` as mutable more than once"
    why: "There is only one mutable borrow. Printing is a shared one, a reader."
explain: "One writer or many readers, never both. Here the writer `r` is alive when the reader comes."
```

```quiz
id: why-push-is-refused
question: "`let first = &list[0];` then `list.push(...)` then a use of `first`. Why does Rust refuse it?"
options:
  - text: "The push may move every item to a new block and free the old one, leaving `first` pointing at freed memory"
    correct: true
  - text: "A list cannot be read and changed in the same function"
    why: "It can, one after the other. The problem is a reader that is still in use while the list changes."
  - text: "`push` takes ownership of the list"
    why: "`push` borrows the list with `&mut` for the length of the call and gives it back."
explain: "That is a dangling reference. Rust refuses every writer while a reader is alive, so it cannot happen."
```

## Practice

**Prepare the sandbox for this task** makes `till`, `discounts` and `shop_log` in `~/lab/memory-and-ownership`, if they are not there yet.

```task
id: record-the-takings
title: Add up the takings
goal: |
  `~/lab/memory-and-ownership/till` should add three sales to the day's total with `record_sale`, but it does not build: E0384, `record_sale` tries to change its own copy of the total. Make `record_sale` change `main`'s total through a mutable reference, keep the three calls, and make it print `takings: 769 cents` with no warnings.
hints:
  - "The compiler's help, `mut total: u32`, builds but prints 0: the function would change a copy. It has to borrow `main`'s total instead."
  - "The parameter becomes `total: &mut u32`, the body `*total += amount;`, and each call `record_sale(&mut total, 250);`."
folder: /home/learner/lab/memory-and-ownership/till
setup: |
  @include shared/mutborrow.sh
checks:
  - name: The program prints takings of 769 cents
    run: sy-run /home/learner/lab/memory-and-ownership/till
    expect: "takings: 769 cents"
  - name: record_sale takes a &mut u32, and main calls it three times
    run: |
      grep -c -E 'fn record_sale\([a-z_]+: &mut u32' /home/learner/lab/memory-and-ownership/till/src/main.rs
      grep -c -E 'record_sale\(&mut ' /home/learner/lab/memory-and-ownership/till/src/main.rs
    expect: |-
      1
      3
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/till
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/till
  cat > src/main.rs <<'RS'
  fn record_sale(total: &mut u32, amount: u32) {
      *total += amount;
  }

  fn main() {
      let mut total = 0;
      record_sale(&mut total, 250);
      record_sale(&mut total, 399);
      record_sale(&mut total, 120);
      println!("takings: {total} cents");
  }
  RS
  cargo run
```

```task
id: discount-every-price
title: A discount on every price
goal: |
  `~/lab/memory-and-ownership/discounts` is a library with one function to finish. `apply_discount(prices, percent)` borrows a list of prices in cents, to change it, and lowers every price by `percent` percent: each price becomes `price * (100 - percent) / 100`, in whole cents. Replace its `todo!()` with a loop that changes each price in place.

  The checks lend a list and look at it afterwards: with `let mut prices = vec![100, 250, 40];`, after `apply_discount(&mut prices, 10)` the list is `[90, 225, 36]`.
hints:
  - "`for price in prices` goes over the borrowed list, and each `price` is a `&mut u32` into it."
  - "Assign through the reference: `*price = *price * (100 - percent) / 100;`."
folder: /home/learner/lab/memory-and-ownership/discounts
setup: |
  @include shared/mutborrow.sh
checks:
  - name: Ten percent off three prices
    run: |
      sy-test /home/learner/lab/memory-and-ownership/discounts <<'RS'
      use discounts::apply_discount;
      #[test]
      fn ten_percent() {
          let mut prices = vec![100, 250, 40];
          apply_discount(&mut prices, 10);
          assert_eq!(prices, vec![90, 225, 36]);
      }
      RS
    expect: ok
  - name: It rounds down, and 0% and 100% work
    run: |
      sy-test /home/learner/lab/memory-and-ownership/discounts <<'RS'
      use discounts::apply_discount;
      #[test]
      fn rounds_down() {
          let mut prices = vec![99, 1, 0, 1000];
          apply_discount(&mut prices, 15);
          assert_eq!(prices, vec![84, 0, 0, 850]);
      }
      #[test]
      fn nothing_and_everything() {
          let mut prices = vec![500, 20];
          apply_discount(&mut prices, 0);
          assert_eq!(prices, vec![500, 20]);
          apply_discount(&mut prices, 100);
          assert_eq!(prices, vec![0, 0]);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/discounts
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/discounts
  cat > src/lib.rs <<'RS'
  /// Lowers every price in the list by `percent` percent: each price becomes
  /// price * (100 - percent) / 100, in whole cents.
  pub fn apply_discount(prices: &mut [u32], percent: u32) {
      for price in prices {
          *price = *price * (100 - percent) / 100;
      }
  }
  RS
```

```task
id: first-entry-in-time
title: The first entry in the log
goal: |
  `~/lab/memory-and-ownership/shop_log` keeps a reference to the first entry of a log, adds two more entries, and then prints the first one and the count, but it does not build: E0502. Keep both `push` lines and do not use `clone`; change the order of the lines so that it prints:

      first entry: 08:00 shop opened
      3 entries
hints:
  - "`first` is a reader of `log`, and each `push` is a writer. A writer cannot come while a reader is still to be used."
  - "A borrow lasts until its last use: print `first` right after you make it, before the pushes, or make it after the pushes."
folder: /home/learner/lab/memory-and-ownership/shop_log
setup: |
  @include shared/mutborrow.sh
checks:
  - name: The program prints the first entry and 3 entries
    run: sy-run /home/learner/lab/memory-and-ownership/shop_log
    expect: |-
      first entry: 08:00 shop opened
      3 entries
  - name: It builds with no clone, and still pushes two entries
    run: |
      sy-build /home/learner/lab/memory-and-ownership/shop_log
      grep -c clone /home/learner/lab/memory-and-ownership/shop_log/src/main.rs
      grep -c 'log.push(' /home/learner/lab/memory-and-ownership/shop_log/src/main.rs
    expect: |-
      ok
      0
      2
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/shop_log
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/shop_log
  cat > src/main.rs <<'RS'
  fn main() {
      let mut log = vec![String::from("08:00 shop opened")];
      let first = &log[0];
      println!("first entry: {first}");
      log.push(String::from("09:30 first customer"));
      log.push(String::from("12:00 lunch break"));
      println!("{} entries", log.len());
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Lending as mutable a variable that is not `mut`.** ``error[E0596]: cannot borrow `list` as mutable, as it is not declared as mutable``. Add `mut` to the `let`.
- **Forgetting the `*`.** ``error[E0368]: binary assignment operation `+=` cannot be applied to type `&mut u32` ``. Change the number, not the reference: `*score += points`.
- **Taking the compiler's `mut` on a parameter.** For E0384, `cannot assign to immutable argument`, `mut score: u32` builds, but changes a copy; the warning ``value assigned to `score` is never read`` says so. Borrow the caller's value with `&mut`.
- **Two writers at once.** ``error[E0499]: cannot borrow `list` as mutable more than once at a time``. Finish with the first `&mut` before making the second.
- **Keeping a reference into a list across a `push`.** ``error[E0502]: cannot borrow `list` as mutable because it is also borrowed as immutable``. Use the reference before the push, or take it after.
- **Pushing to a list inside a loop over it.** E0502 again, with ``this for loop borrows `list` immutably, preventing mutation within its body``. Collect the new items in another list, and add them after the loop.
```

## Words from this lesson

- **mutable reference**: a reference that may change the value it points at, written `&mut name`; only one at a time.
- **shared reference**: a plain `&` reference, which can only read; any number at a time.
- **immutable reference**: another name for a shared reference.
- **one-writer rule**: at any moment, a value has either one mutable reference or any number of shared ones, never both.
- **dangling reference**: a reference to memory that has been freed or moved; Rust refuses to build code that could make one.
