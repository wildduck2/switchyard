---
id: clone-and-copy
title: Clone and copy
summary: "Small values that own no heap memory, such as numbers, are copied when you give them away, and both names keep working. Values that own heap memory move instead, and `clone` makes a full, independent copy of one when you really need two, at a cost that grows with its size."
minutes: 30
objectives:
  - "Tell the types that copy from the types that move"
  - "Make an independent copy with `clone`, and say what it costs"
  - "Derive `Clone` and `Copy` for your own struct, and know when `Copy` is not allowed"
  - Choose between borrowing and cloning
sources:
  - title: The Rust Programming Language, What Is Ownership? (Variables and Data Interacting with Clone)
    url: https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html
  - title: Trait std::marker::Copy
    url: https://doc.rust-lang.org/std/marker/trait.Copy.html
  - title: Trait std::clone::Clone
    url: https://doc.rust-lang.org/std/clone/trait.Clone.html
resources:
  - title: Rust by Example, Clone
    url: https://doc.rust-lang.org/rust-by-example/trait/clone.html
    kind: guide
    note: "A struct with and without `Clone`, copied, cloned and moved in one short program."
  - title: E0204 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0204.html
    kind: reference
    note: "Why a type with a `String` or `Vec` field cannot be `Copy`."
---

## The photocopier

Photocopying a recipe card is cheap, and sensible when a friend wants to keep it and scribble on it. Photocopying a whole cookbook so a friend can read one page is a waste: lending it would do. Rust's photocopier is called `clone`. It makes a real, independent copy, and it costs as much as the thing you copy, so Rust never runs it unless you ask.

## Types that copy, types that move

In the last lessons, numbers were copied and `String`s moved. The difference starts with whether the value owns heap memory.

- **Copy types** own no heap memory, so copying their bytes copies the whole value: all whole numbers and decimals, `bool`, `char`, tuples and arrays made only of these, and shared references `&T`. Giving one to another variable or to a function copies it, and both names keep working.
- **Move types** are the rest: `String`, `Vec`, the maps from [[maps-and-sets]], any struct or tuple that has one of them inside, and, until you say otherwise, every struct you define yourself, as you will see below. Giving one away moves it.

```rust
fn main() {
    let celsius = 21.5;
    let copy = celsius;
    let point = (3, 4);
    let other = point;
    let days = [1, 2, 3];
    let more_days = days;
    let ok = true;
    let also_ok = ok;
    println!("{celsius} {copy}");
    println!("{point:?} {other:?}");
    println!("{days:?} {more_days:?}");
    println!("{ok} {also_ok}");
}
```

```console
$ cargo run
   Compiling copies v0.1.0 (/home/learner/lab/memory-and-ownership/copies)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/copies`
21.5 21.5
(3, 4) (3, 4)
[1, 2, 3] [1, 2, 3]
true true
```

Every name still works after its value was given to another, because each `let` made a copy. Why can a `String` not work this way? Copying its 24 bytes would copy its pointer, and two names would own one heap block: the double free from the lesson on moves.

## `clone`: a full copy

`clone()` is a method that makes a second value with its own copy of everything, heap data included:

```rust
fn main() {
    let original = vec![String::from("flour"), String::from("eggs")];
    let mut copy = original.clone();
    copy.push(String::from("sugar"));
    println!("original: {original:?}");
    println!("copy:     {copy:?}");
}
```

```console
$ cargo run
   Compiling copies v0.1.0 (/home/learner/lab/memory-and-ownership/copies)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/copies`
original: ["flour", "eggs"]
copy:     ["flour", "eggs", "sugar"]
```

The two lists are independent: adding `"sugar"` to the copy did not touch the original, and each list owns its own items.

```text
 original  | pointer ---> [ "flour" | "eggs" ]                 each item's text in its own block
 copy      | pointer ---> [ "flour" | "eggs" | "sugar" ]       new blocks for the list and every item
```

You can see the new heap block in the addresses. A clone's text is somewhere else; a move keeps it where it was:

```rust
fn main() {
    let original = String::from("flour");
    println!("original's text is at {:p}", original.as_ptr());
    let copy = original.clone();
    println!("copy's text is at     {:p}", copy.as_ptr());
    let moved = original;
    println!("moved's text is at    {:p}", moved.as_ptr());
}
```

```console
$ cargo run
   Compiling copies v0.1.0 (/home/learner/lab/memory-and-ownership/copies)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/copies`
original's text is at 0x55cc26b4ed50
copy's text is at     0x55cc26b4ed70
moved's text is at    0x55cc26b4ed50
```

### What a clone costs

A move always copies the same 24 bytes, whatever the `String` or `Vec` holds. A clone does work in proportion to the size of what it copies: cloning a `String` asks the allocator for a new block and copies every byte of text, and cloning a `Vec<String>` makes a new block for the list and a new block for every string in it. A list of 1,000 names is 1,001 new heap blocks and every letter copied. [[efficiency]] shows how to time that. For now, the rule: a clone is right when you need two values, and waste when you only need to look.

## Your own types: deriving `Clone` and `Copy`

A struct moves by default, even when all its fields are numbers:

```rust
struct Reading {
    hour: u32,
    celsius: i32,
}

fn show(reading: Reading) {
    println!("{}:00 {} C", reading.hour, reading.celsius);
}

fn main() {
    let morning = Reading { hour: 8, celsius: 14 };
    show(morning);
    show(morning);
}
```

```console
$ cargo run
   Compiling copies v0.1.0 (/home/learner/lab/memory-and-ownership/copies)
error[E0382]: use of moved value: `morning`
  --> src/main.rs:13:10
   |
11 |     let morning = Reading { hour: 8, celsius: 14 };
   |         ------- move occurs because `morning` has type `Reading`, which does not implement the `Copy` trait
12 |     show(morning);
   |          ------- value moved here
13 |     show(morning);
   |          ^^^^^^^ value used here after move
   |
note: consider changing this parameter type in function `show` to borrow instead if owning the value isn't necessary
  --> src/main.rs:6:18
   |
 6 | fn show(reading: Reading) {
   |    ----          ^^^^^^^ this parameter takes ownership of the value
   |    |
   |    in this function
note: if `Reading` implemented `Clone`, you could clone the value
  --> src/main.rs:1:1
   |
 1 | struct Reading {
   | ^^^^^^^^^^^^^^ consider implementing `Clone` for this type
...
12 |     show(morning);
   |          ------- you could clone this value

For more information about this error, try `rustc --explain E0382`.
error: could not compile `copies` (bin "copies") due to 1 previous error
```

A new type makes no promises until you give them. `Copy` and `Clone` are both traits, promises a type makes, and `#[derive(...)]`, which you used in [[structs]] for `Debug` and `PartialEq`, asks Rust to write the code that keeps them. A `Reading` is two numbers, so copying its bytes is a complete copy, and it can promise `Copy`:

```rust
#[derive(Clone, Copy)]
struct Reading {
    hour: u32,
    celsius: i32,
}

fn show(reading: Reading) {
    println!("{}:00 {} C", reading.hour, reading.celsius);
}

fn main() {
    let morning = Reading { hour: 8, celsius: 14 };
    show(morning);
    show(morning);
}
```

```console
$ cargo run
   Compiling copies v0.1.0 (/home/learner/lab/memory-and-ownership/copies)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/copies`
8:00 14 C
8:00 14 C
```

Both names are needed: every `Copy` type must also be `Clone` (for a `Copy` type, `clone()` simply copies the bytes). A struct with a `String` field cannot be `Copy`, because copying its bytes would make two owners of the text:

```rust
#[derive(Clone, Copy)]
struct Book {
    title: String,
    pages: u32,
}

fn main() {
    let book = Book { title: String::from("Emma"), pages: 474 };
    let copy = book;
    println!("{} {}", book.pages, copy.title);
}
```

```console
$ cargo run
   Compiling copies v0.1.0 (/home/learner/lab/memory-and-ownership/copies)
error[E0204]: the trait `Copy` cannot be implemented for this type
 --> src/main.rs:2:8
  |
1 | #[derive(Clone, Copy)]
  |                 ---- in this derive macro expansion
2 | struct Book {
  |        ^^^^
3 |     title: String,
  |     ------------- this field does not implement `Copy`

For more information about this error, try `rustc --explain E0204`.
error: could not compile `copies` (bin "copies") due to 1 previous error
```

Such a struct can still promise `Clone`, and then copying it is something you ask for with `.clone()`, where everyone reading the code can see it:

```rust
#[derive(Clone)]
struct Book {
    title: String,
    pages: u32,
}

fn main() {
    let book = Book { title: String::from("Emma"), pages: 474 };
    let mut copy = book.clone();
    copy.title.push_str(" (second copy)");
    println!("{} {}", book.title, book.pages);
    println!("{} {}", copy.title, copy.pages);
}
```

```console
$ cargo run
   Compiling copies v0.1.0 (/home/learner/lab/memory-and-ownership/copies)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/copies`
Emma 474
Emma (second copy) 474
```

## Borrow or clone?

When the compiler says a value has moved, there are usually three ways out. Pick the first one that fits:

1. **Reorder** so the value is used before it moves, as in the lesson on moves.
2. **Borrow** with `&` or `&mut` when the other side only needs to look or to change it in place.
3. **Clone** when you need two values that will go separate ways: a backup kept before a change, a starting point you change while keeping the original, or a function that must keep its own copy while you keep yours.

The compiler's `help: consider cloning the value if the performance cost is acceptable` is always offered, because a clone always builds. That is not the same as being right.

## Check yourself

What does this program print?

```rust
fn main() {
    let mut a = vec![1, 2];
    let b = a.clone();
    a.push(3);
    println!("{} {}", a.len(), b.len());
}
```

```quiz
id: predict-clone-independent
question: What does the program above print?
options:
  - text: "`3 2`"
    correct: true
  - text: "`3 3`"
    why: "`b` is a separate list. Pushing to `a` after the clone does not change it."
  - text: "E0382: `a` was moved into `b`"
    why: "`clone` copies the list and leaves `a` as it was, still the owner of its own."
explain: "The clone was made when `a` had two items. From then on, the two lists are independent."
```

What does this program print?

```rust
#[derive(Clone, Copy)]
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let start = Point { x: 1, y: 2 };
    let mut end = start;
    end.x = 10;
    println!("start ({}, {}), end ({}, {})", start.x, start.y, end.x, end.y);
}
```

```quiz
id: predict-copy-struct
question: What does the program above print?
options:
  - text: "`start (1, 2), end (10, 2)`"
    correct: true
  - text: "`start (10, 2), end (10, 2)`"
    why: "`let mut end = start;` copied the point. Changing the copy does not change `start`."
  - text: "E0382: `start` was moved into `end`"
    why: "`Point` derives `Copy`, so the assignment copies it instead of moving it."
explain: "A `Copy` type is copied whole by `=`, and the two values are separate from then on."
```

What does this program print?

```rust
fn main() {
    let mut name = String::from("Sam");
    let backup = name.clone();
    name.push_str("antha");
    let n = name.len() + backup.len();
    println!("{name} {backup} {n}");
}
```

```quiz
id: predict-backup
question: What does the program above print?
options:
  - text: "`Samantha Sam 11`"
    correct: true
  - text: "`Samantha Samantha 16`"
    why: "The backup was cloned before the change and does not follow it."
  - text: "`Samantha Sam 8`"
    why: "`n` adds both lengths: 8 bytes in `Samantha` and 3 in `Sam`."
explain: "A clone made before a change keeps the old value: here, a backup of the name."
```

```quiz
id: which-types-copy
question: "Which of these types are `Copy`, so that `let b = a;` leaves `a` usable? Pick every one."
options:
  - text: "`f64`"
    correct: true
  - text: "`(u8, char)`"
    correct: true
    why: A tuple made only of `Copy` types is `Copy`.
  - text: "`[i32; 4]`"
    correct: true
    why: An array of `Copy` items is `Copy`.
  - text: "`String`"
    why: "A `String` owns heap memory, so it moves."
  - text: "`Vec<i32>`"
    why: "The numbers are `Copy`, but the list owns a heap block, so it moves."
explain: "A type is `Copy` when copying its bytes copies the whole value, which is never true of a type that owns heap memory."
```

```quiz
id: copy-with-a-string
question: "`#[derive(Clone, Copy)]` on `struct Book { title: String, pages: u32 }`. What does rustc say?"
options:
  - text: "E0204: the trait `Copy` cannot be implemented for this type"
    correct: true
  - text: "Nothing; `Book` becomes `Copy` and `title` is cloned when it is copied"
    why: "A `Copy` copy is only ever a copy of the bytes. It never runs code such as a clone."
  - text: "E0382: `title` was moved"
    why: "The error comes from the `derive`, before any value is made."
explain: "The `String` field owns heap memory, and copying its bytes would make two owners. Derive `Clone` alone and call `.clone()`."
```

## Practice

**Prepare the sandbox for this task** makes `readings` and `sale_prices` in `~/lab/memory-and-ownership`, if they are not there yet.

```task
id: copy-the-reading
title: A reading that copies
goal: |
  `~/lab/memory-and-ownership/readings` copies a morning temperature reading, changes the copy to a later reading, and prints both and the difference, but it does not build: E0382, because a `Reading` moves. A `Reading` is only two numbers, so it can be a `Copy` type. Make it one, and change nothing else, so that it prints:

      8:00 14 C
      9:00 16 C
      change: 2 degrees
hints:
  - "A struct moves until it promises `Copy`. Put a `#[derive(...)]` line just above `struct Reading`."
  - "`Copy` needs `Clone` too: `#[derive(Clone, Copy)]`."
folder: /home/learner/lab/memory-and-ownership/readings
setup: |
  @include shared/copies.sh
checks:
  - name: The program prints both readings and the change
    run: sy-run /home/learner/lab/memory-and-ownership/readings
    expect: |-
      8:00 14 C
      9:00 16 C
      change: 2 degrees
  - name: Reading derives Copy
    run: grep -c -E 'derive\(.*Copy' /home/learner/lab/memory-and-ownership/readings/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/readings
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/readings
  cat > src/main.rs <<'RS'
  #[derive(Clone, Copy)]
  struct Reading {
      hour: u32,
      celsius: i32,
  }

  fn describe(reading: Reading) -> String {
      format!("{}:00 {} C", reading.hour, reading.celsius)
  }

  fn main() {
      let morning = Reading { hour: 8, celsius: 14 };
      let mut later = morning;
      later.hour = 9;
      later.celsius = 16;
      println!("{}", describe(morning));
      println!("{}", describe(later));
      println!("change: {} degrees", later.celsius - morning.celsius);
  }
  RS
  cargo run
```

```task
id: keep-the-old-prices
title: Keep the old prices
goal: |
  `~/lab/memory-and-ownership/sale_prices` makes a sale price list by halving every price, and then prints the prices before the sale and during it, but it does not build: E0382, because `let mut sale = prices;` moved the list. Here the program really needs two lists that go separate ways. Add exactly one `clone` so that it prints:

      before: [40, 18, 7]
      in the sale: [20, 9, 3]
hints:
  - "Borrowing cannot help: `halve` changes the sale list, and the old prices must stay as they were."
  - "`let mut sale = prices.clone();` gives the sale its own copy to change."
folder: /home/learner/lab/memory-and-ownership/sale_prices
setup: |
  @include shared/copies.sh
checks:
  - name: The program prints both price lists
    run: sy-run /home/learner/lab/memory-and-ownership/sale_prices
    expect: |-
      before: [40, 18, 7]
      in the sale: [20, 9, 3]
  - name: It builds, with exactly one clone
    run: |
      sy-build /home/learner/lab/memory-and-ownership/sale_prices
      grep -c clone /home/learner/lab/memory-and-ownership/sale_prices/src/main.rs
    expect: |-
      ok
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/sale_prices
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/sale_prices
  cat > src/main.rs <<'RS'
  fn halve(prices: &mut Vec<u32>) {
      for price in prices {
          *price /= 2;
      }
  }

  fn main() {
      let prices = vec![40, 18, 7];
      let mut sale = prices.clone();
      halve(&mut sale);
      println!("before: {prices:?}");
      println!("in the sale: {sale:?}");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Deriving `Copy` for a struct that owns heap memory.** ``error[E0204]: the trait `Copy` cannot be implemented for this type``, pointing at the field with ``this field does not implement `Copy` ``. Derive `Clone` only, and call `.clone()`.
- **Deriving `Copy` without `Clone`.** `#[derive(Copy)]` alone gives ``error[E0277]: the trait bound `Point: Clone` is not satisfied``. Write `#[derive(Clone, Copy)]`.
- **Expecting a struct of numbers to copy by itself.** It moves until it derives `Copy`: ``error[E0382]: use of moved value: `morning` ``.
- **Cloning to make the compiler stop.** `for item in list.clone()` builds, and copies the whole list and every item in it to read it once. `for item in &list` reads it for free.
- **Expecting a clone to follow the original.** A clone is independent from the moment it is made: a change to one never shows in the other.
```

## Words from this lesson

- **Copy type**: a type whose values are copied, not moved, when given away, because copying their bytes copies everything.
- **move type**: a type whose values move when given away, usually because it owns heap memory.
- **`Copy`**: the trait a type promises to be a Copy type.
- **clone**: a full, independent copy of a value, heap data included, made with `.clone()`.
- **`Clone`**: the trait a type promises to have a `.clone()` method.
- **derive**: to ask Rust, with `#[derive(...)]`, to write the code a trait needs for your type.
