---
id: indexing-and-bounds
title: Indexing and its limits
summary: An index past the end of a list stops a Rust program instead of reading memory it should not. See what the panic says, why that matters for security, and how get, first and last ask safely.
minutes: 30
objectives:
  - Say which indexes are valid for a list, and read the panic Rust gives for one that is not
  - Explain why reading past the end of a list is a security problem, and what Rust's bounds check prevents
  - Use `get`, `first` and `last` with a `match` when an index may be out of range or the list may be empty
sources:
  - title: The Rust Programming Language, Invalid Array Element Access
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#invalid-array-element-access
  - title: The Rust Programming Language, Reading Elements of Vectors
    url: https://doc.rust-lang.org/book/ch08-01-vectors.html#reading-elements-of-vectors
  - title: Primitive type slice, method get
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.get
  - title: Error code E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
resources:
  - title: "CWE-125: Out-of-bounds Read"
    url: https://cwe.mitre.org/data/definitions/125.html
    kind: reference
    note: The catalogue entry for this kind of bug, with real examples of the damage it has done.
  - title: The Heartbleed Bug
    url: https://heartbleed.com/
    kind: article
    note: The page that explained Heartbleed to the world in 2014, written by the people who found it.
---

A library's catalogue program is asked for the book on shelf 5. The library has three shelves. What should the program do? Print nothing? Make up a book? Many older languages simply read whatever happens to lie in memory after the list, and carry on as if nothing were wrong. This lesson is about what Rust does instead, and how to ask for an item that may not be there.

## Which indexes are valid

A list of length `n` has items at indexes `0` to `n - 1`. Any other index is **out of bounds**: past the end of the list.

```text
books   index:     0        1         2
              +--------+--------+-----------+
              | "Dune" | "Emma" | "Ulysses" |    len() is 3
              +--------+--------+-----------+
                                              3, 4, 5, ...  out of bounds
```

A list of three has no index 3. That is the most common mistake with lists, because people count from 1 and programs count from 0.

## What Rust does with a bad index

```rust
fn main() {
    let books = vec!["Dune", "Emma", "Ulysses"];
    let shelf = 5;

    println!("looking on shelf {}", shelf);
    println!("found {}", books[shelf]);
    println!("done");
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/lists/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/library`
looking on shelf 5

thread 'main' (65604) panicked at src/main.rs:6:31:
index out of bounds: the len is 3 but the index is 5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The program built and started, printed its first line, then stopped with a panic, the planned crash you read in [[errors-and-debugging]]. The message names the line and column, `src/main.rs:6:31`, the `books[shelf]` on line 6, and says exactly what was wrong: the list's length is 3 and the index was 5. `done` never printed: a panic stops the program there.

Before it reads an item, Rust compares the index with the list's length. That comparison is a **bounds check**, and an index that fails it panics. When the index is a plain number written into the code and the list is an array, whose length the compiler knows, the mistake is caught before the program even runs:

```rust
fn main() {
    let books = ["Dune", "Emma", "Ulysses"];
    println!("found {}", books[5]);
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/lists/library)
error: this operation will panic at runtime
 --> src/main.rs:3:26
  |
3 |     println!("found {}", books[5]);
  |                          ^^^^^^^^ index out of bounds: the length is 3 but the index is 5
  |
  = note: `#[deny(unconditional_panic)]` on by default

error: could not compile `library` (bin "library") due to 1 previous error
```

A vector's length is only known when the program runs, and so is an index kept in a variable, so most bad indexes are caught by the panic, not by the compiler.

## Why a crash is the better outcome

A panic is not friendly, but think about the other choice. C and C++, two languages much of the world's software is written in, do not check indexes. Reading past the end of a list there does not stop the program: it hands back whatever bytes come next in memory, which may be other variables, other people's data or passwords. That kind of bug is called an **out-of-bounds read**.

```figure lists-out-of-bounds
C reads whatever lies past the end of the list, while Rust compares the index with the length first and stops.
```

In 2014 a bug named Heartbleed was found in OpenSSL, the code many web servers used to keep their traffic secret. A message could ask the server to send back a piece of data and say how long that piece was. The server trusted the length without checking it against the real data, and sent back that many bytes: up to about 64 kilobytes of whatever lay in memory after the data, including passwords and the server's secret keys. Anyone on the internet could ask, again and again.

Written in Rust, the same mistake would have panicked: the server would have stopped instead of leaking. The habit to take from this is a **security mindset**: when a number comes from outside your program (a person typing it, a file, a message from the network), assume it may be wrong, even wrong on purpose, and check it before you use it as an index. [[errors-as-values]] comes back to checking input.

## Asking safely with get

When an index may be out of bounds, ask with `get` instead of square brackets. `get` never panics. Like `pop` in the vectors lesson, it answers `Some(item)` when there is an item at that index, or `None` when there is not, and a `match` handles both:

```rust
fn main() {
    let books = vec!["Dune", "Emma", "Ulysses"];

    for shelf in [1, 5] {
        match books.get(shelf) {
            Some(title) => println!("shelf {}: {}", shelf, title),
            None => println!("shelf {}: there is no shelf {}", shelf, shelf),
        }
    }
    println!("done");
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/lists/library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/library`
shelf 1: Emma
shelf 5: there is no shelf 5
done
```

`for shelf in [1, 5]` runs the loop once for each number in the array `[1, 5]`: first with `shelf` set to 1, then to 5, the way a `for` over a range gives one number per turn. The lesson on looping over a list covers this kind of loop in full.

`books.get(1)` is `Some("Emma")`, and the arm `Some(title)` names the book `title`. `books.get(5)` is `None`, so the program prints a message and carries on to `done`. Use square brackets when the index cannot be wrong, such as an index the program just worked out from the length, and `get` when it can. [[enums-and-options]] shows what `Some` and `None` are and the shorter ways to handle them.

## Indexes are usize

An index has its own type: **`usize`**, the unsigned whole number (one that cannot be negative) from [[how-computers-store-data]] that has as many bits as a memory address, 64 on this machine. `len()` returns a `usize` too. A plain number written as an index becomes a `usize` by itself, but a variable of another type does not:

```rust
fn main() {
    let books = vec!["Dune", "Emma", "Ulysses"];
    let shelf: i32 = 1;
    println!("{}", books[shelf]);
}
```

```console
$ cargo run
   Compiling library v0.1.0 (/home/learner/lab/lists/library)
error[E0277]: the type `[&str]` cannot be indexed by `i32`
   --> src/main.rs:4:26
    |
  4 |     println!("{}", books[shelf]);
    |                          ^^^^^ slice indices are of type `usize` or ranges of `usize`
    |
    = help: the trait `SliceIndex<[&str]>` is not implemented for `i32`
help: `usize` implements trait `SliceIndex<T>`
   --> /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/index.rs:179:1
    |
179 | const unsafe impl<T> SliceIndex<[T]> for usize {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SliceIndex<[T]>`
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/bstr/traits.rs:197:1
    |
197 | unsafe impl SliceIndex<ByteStr> for usize {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SliceIndex<ByteStr>`
    = note: required for `Vec<&str>` to implement `Index<i32>`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `library` (bin "library") due to 1 previous error
```

The long middle part points into Rust's own library code; only the first lines matter here. "Cannot be indexed by `i32`" and "slice indices are of type `usize`" say it all: declare the variable as `let shelf: usize = 1;`. Because a `usize` cannot be negative, there is no index -1 either, which some other languages use for the last item. rustc knows people try it, and says how to reach the last item instead:

```text
error: negative integers cannot be used to index on a `Vec<&str>`
 --> src/main.rs:3:26
  |
3 |     println!("{}", books[-1]);
  |                          ^^ cannot use a negative integer for indexing on `Vec<&str>`
  |
help: to access an element starting from the end of the `Vec<&str>`, compute the index
  |
3 |     println!("{}", books[books.len() -1]);
  |                          +++++++++++
```

## The last item of a list that may be empty

The help's `books.len() - 1` is the index of the last item, but only when there is one. For an empty list, `len()` is 0, and 0 - 1 is not a `usize`. That is the overflow from [[expressions-and-operators]], and in a debug build it panics:

```rust
fn main() {
    let orders: Vec<u32> = Vec::new();
    println!("{} orders today", orders.len());
    let last = orders[orders.len() - 1];
    println!("last order: {}", last);
}
```

```console
$ cargo run
   Compiling orders v0.1.0 (/home/learner/lab/lists/orders)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/orders`
0 orders today

thread 'main' (65885) panicked at src/main.rs:4:23:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The list was empty on a quiet day, and the program crashed before even trying the index. `last()` and `first()` ask for the last and first item and answer, like `get`, with `Some` or `None`:

```rust
fn main() {
    let monday = vec![12, 30, 7];
    let tuesday: Vec<u32> = Vec::new();

    match monday.last() {
        Some(order) => println!("last order on Monday: {}", order),
        None => println!("no orders on Monday"),
    }
    match tuesday.last() {
        Some(order) => println!("last order on Tuesday: {}", order),
        None => println!("no orders on Tuesday"),
    }
    match monday.first() {
        Some(order) => println!("first order on Monday: {}", order),
        None => println!("no orders on Monday"),
    }
}
```

```console
$ cargo run
   Compiling orders v0.1.0 (/home/learner/lab/lists/orders)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/orders`
last order on Monday: 7
no orders on Tuesday
first order on Monday: 12
```

An empty list is easy to forget, because the examples you think of first all have items in them. Every time you write a list program, ask what it does with an empty list.

## Check yourself

```rust
fn main() {
    let scores = vec![40, 75, 90];
    match scores.get(3) {
        Some(score) => println!("score: {}", score),
        None => println!("no score"),
    }
    match scores.get(0) {
        Some(score) => println!("score: {}", score),
        None => println!("no score"),
    }
}
```

```quiz
id: predict-get
question: "What does this program print? (Two lines.)"
options:
  - text: "`no score`, then `score: 40`"
    correct: true
  - text: "`score: 90`, then `score: 40`"
    why: "Index 3 is the fourth item, and there are only three. The last, 90, is at index 2."
  - text: "It panics: index out of bounds"
    why: "`get` never panics. Past the end, it answers `None`."
  - text: "`no score`, then `no score`"
    why: "Index 0 is the first item, 40."
explain: "`get(3)` is `None` for a list of three; `get(0)` is `Some(40)`."
```

```rust
fn main() {
    let scores = vec![40, 75, 90];
    let mut i = 0;
    while i <= scores.len() {
        println!("{}", scores[i]);
        i += 1;
    }
}
```

```quiz
id: predict-off-by-one
question: What happens when this program runs?
options:
  - text: "It prints 40, 75 and 90, then panics: index out of bounds, the len is 3 but the index is 3"
    correct: true
  - text: "It prints 40, 75 and 90, and ends normally"
    why: "With `<=`, the loop also runs when `i` is 3, and there is no index 3."
  - text: "It does not compile"
    why: "The compiler cannot see the value of `i` ahead of time, and a vector's length is only known when it runs."
  - text: "It panics before printing anything"
    why: "Indexes 0, 1 and 2 are fine, so those lines print first."
explain: "The off-by-one error from [[repetition]]: the condition should be `i < scores.len()`."
```

```rust
fn main() {
    let mut queue = vec!["Ana", "Ben", "Cy"];
    queue.remove(3);
    println!("{:?}", queue);
}
```

```quiz
id: predict-remove-past-end
question: What happens when this program runs?
options:
  - text: "It panics: `removal index (is 3) should be < len (is 3)`"
    correct: true
  - text: "It prints `[\"Ana\", \"Ben\"]`"
    why: "Index 3 is past the end. `remove(2)` would take out Cy."
  - text: "It prints `[\"Ana\", \"Ben\", \"Cy\"]`, since there was nothing to remove"
    why: "`remove` does not skip a bad index; it panics, as indexing does."
explain: "`remove`, like square brackets, checks the index and panics when it is out of bounds."
```

```quiz
id: last-valid-index
question: "A vector holds 6 items. Which call can panic?"
options:
  - text: "`v[6]`"
    correct: true
    why: "The indexes of 6 items are 0 to 5, so 6 is out of bounds."
  - text: "`v.get(6)`"
    why: "`get` answers `None` for an index past the end; it never panics."
  - text: "`v[5]`"
    why: "5 is the last valid index of a list of 6."
  - text: "`v.last()`"
    why: "`last` answers `Some` with the last item, or `None` for an empty list."
explain: "Square brackets check the index and panic on a bad one. `get`, `first` and `last` answer with `Some` or `None` instead."
```

## Practice

```task
id: open-lockers
title: Open the lockers safely
goal: |
  `~/lab/lists/lockers` opens the lockers people ask for, but it panics on locker 7, which does not exist. Read each locker with `get` instead of square brackets, and print `locker 7 does not exist` for a locker that is not there. The program should print `locker 3: helmet`, `locker 1: bag`, `locker 7 does not exist` and `locker 0: coat`, with no warnings. Keep the `asked` list as it is.
hints:
  - "`lockers.get(number)` answers `Some(item)` or `None`."
  - "Put a `match` with two arms inside the loop, each with its own `println!`."
folder: /home/learner/lab/lists/lockers
setup: |
  @include shared/indexing.sh
checks:
  - name: The program opens every locker that exists and reports the one that does not
    run: sy-run /home/learner/lab/lists/lockers
    expect: |-
      locker 3: helmet
      locker 1: bag
      locker 7 does not exist
      locker 0: coat
  - name: lockers is never indexed with square brackets
    run: grep -c 'lockers\[' /home/learner/lab/lists/lockers/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/lockers
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/lockers
  cat > src/main.rs <<'RS'
  fn main() {
      // what is in each locker, by locker number
      let lockers = vec!["coat", "bag", "umbrella", "helmet"];
      // the lockers people asked to open today
      let asked = [3, 1, 7, 0];

      for number in asked {
          match lockers.get(number) {
              Some(item) => println!("locker {}: {}", number, item),
              None => println!("locker {} does not exist", number),
          }
      }
  }
  RS
  cargo run
```

```task
id: last-orders
title: The last order of a quiet day
goal: |
  `~/lab/lists/last_orders` prints the last order of each day, and panics on Tuesday, when nobody ordered anything. Make it print `Tuesday: no orders` for the empty day, using `last()` instead of `len() - 1`. The program should print `Monday: last order 7`, `Tuesday: no orders` and `Wednesday: last order 25`, with no warnings and no `len() - 1` left.
hints:
  - "`monday.last()` answers `Some(order)` or `None`."
  - "Each day needs its own `match` with two arms."
folder: /home/learner/lab/lists/last_orders
setup: |
  @include shared/indexing.sh
checks:
  - name: The program prints every day's last order, or that there were none
    run: sy-run /home/learner/lab/lists/last_orders
    expect: |-
      Monday: last order 7
      Tuesday: no orders
      Wednesday: last order 25
  - name: No len() - 1 is left
    run: grep -c -F 'len() - 1' /home/learner/lab/lists/last_orders/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/last_orders
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/last_orders
  cat > src/main.rs <<'RS'
  fn main() {
      // the order numbers taken each day, in the order they came in
      let monday = vec![12, 30, 7];
      let tuesday: Vec<u32> = Vec::new();
      let wednesday = vec![25];

      match monday.last() {
          Some(order) => println!("Monday: last order {}", order),
          None => println!("Monday: no orders"),
      }
      match tuesday.last() {
          Some(order) => println!("Tuesday: last order {}", order),
          None => println!("Tuesday: no orders"),
      }
      match wednesday.last() {
          Some(order) => println!("Wednesday: last order {}", order),
          None => println!("Wednesday: no orders"),
      }
  }
  RS
  cargo run
```

````mistakes Common mistakes with indexes
- **`<=` where `<` belongs.** A loop `while i <= list.len()` runs once too often and ends in `index out of bounds: the len is 3 but the index is 3`. The last valid index is one less than the length.
- **An index of the wrong type.** An index must be a `usize`. A variable declared `i32` gives:

  ```text
  error[E0277]: the type `[&str]` cannot be indexed by `i32`
  ```

  Declare it `usize`, the type `len()` gives.
- **Index -1 for the last item.** Rust has no negative indexes: `negative integers cannot be used to index on a Vec<&str>`. Use `last()`.
- **`len() - 1` on a list that may be empty.** It panics with `attempt to subtract with overflow` before the index is even tried. Use `last()`, or check `is_empty()` first.
- **Trusting an index that came from outside.** A number a person typed, or one read from a file or the network, can be anything. Ask with `get`, so a bad one gives `None` and not a crash, or worse, in a language without bounds checks, a leak.
````

## Words from this lesson

- **out of bounds**: an index that is not a position in the list, 0 to `len() - 1`.
- **bounds check**: the comparison of an index with the length that Rust makes before reading an item; a failed one panics.
- **out-of-bounds read**: reading memory past the end of a list, a security bug in languages without bounds checks.
- **security mindset**: the habit of asking what wrong or hostile input could do, and checking it at the door.
- **`get`**: asks for the item at an index, answering `Some(item)` or `None` instead of panicking.
- **`first`** and **`last`**: ask for the first or last item, answering `None` for an empty list.
- **`usize`**: the unsigned whole-number type of indexes and lengths, as wide as a memory address.
