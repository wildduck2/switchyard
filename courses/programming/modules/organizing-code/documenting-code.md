---
id: documenting-code
title: Documenting code
summary: "Doc comments, `///` above an item and `//!` at the top of a file, say what code does for the people who use it. `cargo doc` turns them into web pages, and `cargo test` runs the examples in them, so the documentation cannot quietly go out of date."
minutes: 35
objectives:
  - "Write a doc comment that says what a function does, what its inputs mean and what it returns, with an `# Examples` section"
  - "Describe a whole library or module with `//!`, and build the pages with `cargo doc`"
  - "Run the examples in the documentation as tests with `cargo test`, and fix one that has gone stale"
  - "Ask the compiler for documentation on every public item with `#![warn(missing_docs)]`"
sources:
  - title: The Rust Programming Language, Making Useful Documentation Comments
    url: https://doc.rust-lang.org/book/ch14-02-publishing-to-crates-io.html
  - title: The rustdoc book, How to write documentation
    url: https://doc.rust-lang.org/rustdoc/how-to-write-documentation.html
  - title: The rustdoc book, Documentation tests
    url: https://doc.rust-lang.org/rustdoc/write-documentation/documentation-tests.html
  - title: The Cargo Book, cargo doc
    url: https://doc.rust-lang.org/cargo/commands/cargo-doc.html
resources:
  - title: The rustdoc book, What is rustdoc?
    url: https://doc.rust-lang.org/rustdoc/what-is-rustdoc.html
    kind: guide
    note: "The tool behind `cargo doc`, from a first page to the search box, in a few short pages."
  - title: rustc's lints that are off by default
    url: https://doc.rust-lang.org/rustc/lints/listing/allowed-by-default.html
    kind: reference
    note: "`missing_docs` and the other lints you can turn on yourself, each with an example."
---

## Code that someone else has to use

Six months from now you open your library again and find `pub fn fee(days_late: u32) -> u32`. Does it count the
day the book was due? Is the answer in cents or in euros? Is there a limit? You wrote it and you cannot remember.
A friend using your library has even less to go on. The code says *how* it works; the people calling it need to
know *what* it does, without reading it.

## The idea: a description that sits next to the code

In [[functions]] you met two kinds of **doc comment**, comments written for the people who use the code:

- `///` goes on the lines just above an item (a function, a struct, a constant) and describes that item.
- `//!` goes at the top of a file and describes what the file holds: the whole program in `main.rs`, the whole
  library in `lib.rs`, or one module in its own file.

A doc comment says what the item does, in plain words: what each input means, what comes back, and what happens at
the edges, such as an empty list or a number that is too big. It is the function's promise, written in words, the
same purpose statement the design recipe in [[problem-solving]] asked you to write before the code. Anyone who keeps
to the inputs it describes may rely on the result it describes.

Doc comments are written in **Markdown**, a simple way to mark up plain text: `` `fee` `` in backquotes is shown as
code, a line starting with `#` is a heading, and lines between two lines of three backquotes are a block of code.
Two conventions are worth copying from the standard library's own docs: start with one short sentence that says
what the item is or does, and put an example under a heading `# Examples`.

## A documented library

The library `~/lab/organizing-code/late_fees` works out what a late book costs. It was made with
`cargo new --lib late_fees`, which makes a library package, and its `src/lib.rs` replaced with:

```rust
//! Late fees for the town library.
//!
//! A book is due back 21 days after it is borrowed. Each day after that costs
//! [`DAILY_FEE`] cents, up to [`MAX_FEE`] for one loan.

/// The fee for one day late, in cents.
pub const DAILY_FEE: u32 = 25;

/// The most one loan can cost in late fees, in cents.
pub const MAX_FEE: u32 = 500;

/// The late fee, in cents, for a book returned `days_late` days after its due date.
///
/// The fee grows by [`DAILY_FEE`] a day and stops growing at [`MAX_FEE`].
///
/// # Examples
///
/// ```
/// use late_fees::fee;
///
/// assert_eq!(fee(0), 0);
/// assert_eq!(fee(3), 75);
/// assert_eq!(fee(365), 500);
/// ```
pub fn fee(days_late: u32) -> u32 {
    let fee = days_late.saturating_mul(DAILY_FEE);
    if fee > MAX_FEE { MAX_FEE } else { fee }
}
```

- The `//!` lines describe the whole library, so they come first in the file.
- Each public item has its own `///` comment. Its first sentence is a summary short enough for a list of items.
- `` [`DAILY_FEE`] `` in square brackets is a link: on the web page, it leads to the constant's own page.
- The example is real Rust code. It starts with `use late_fees::fee;` because it calls the library from outside,
  the way a user would.
- `saturating_mul` is the multiplying member of the `saturating_` family from [[expressions-and-operators]]: it
  multiplies but stops at the largest `u32` instead of overflowing, so even a silly number of days gives a fee and
  not a panic.

## Building the pages with `cargo doc`

**`cargo doc`** runs a tool called **rustdoc**, which reads every doc comment in the crate and writes **documentation**
as web pages:

```console
$ cargo doc
 Documenting late_fees v0.1.0 (/home/learner/lab/organizing-code/late_fees)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
   Generated /home/learner/lab/organizing-code/late_fees/target/doc/late_fees/index.html
$ ls target/doc/late_fees
all.html
constant.DAILY_FEE.html
constant.MAX_FEE.html
fn.fee.html
index.html
sidebar-items.js
```

- `Generated` names the library's first page, `index.html`. It shows the `//!` text and a list of the items with
  the first sentence of each.
- Each public item gets a page of its own, such as `fn.fee.html`, with the whole comment and the example. Private
  items get none: the pages are for users, who cannot call them anyway.
- These are the same kind of pages as the standard library's docs at doc.rust-lang.org/std, which were built by
  rustdoc from the standard library's own doc comments. Every crate published for others to use gets them too, at
  docs.rs.

The sandbox has no browser of its own. To read the pages in yours, serve the folder on one of the ports the sandbox
shares with your machine, 8080 to 8089, with a small web server that comes with Python:

```console
$ python3 -m http.server 8080 -d target/doc
Serving HTTP on 0.0.0.0 port 8080 (http://0.0.0.0:8080/) ...
```

Then open <http://localhost:8080/late_fees/index.html> on your own machine. The server keeps running until you stop
it with Ctrl+C, which prints `Keyboard interrupt received, exiting.` and gives you the prompt back. In the editor
you do not need the pages at all: hold the mouse pointer over `fee` anywhere it is used, and the same text appears.

## Examples that are tests

The example in a doc comment is more than text. `cargo test` compiles and runs every one of them, as a
**doc test**:

```console
$ cargo test
   Compiling late_fees v0.1.0 (/home/learner/lab/organizing-code/late_fees)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running unittests src/lib.rs (target/debug/deps/late_fees-f4fd8b6f0de45eee)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests late_fees

running 1 test
test src/lib.rs - fee (line 18) ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.07s; merged doctests compilation took 0.07s
```

`Doc-tests late_fees` is the list you saw empty in the last lesson. Its one test is named after the file, the item
and the line where the example starts: `src/lib.rs - fee (line 18)`.

Here is why that matters. The library raises its fee to 30 cents a day: `DAILY_FEE` becomes `30`, and nobody
remembers the example. `cargo test` notices:

```console
$ cargo test
   Compiling late_fees v0.1.0 (/home/learner/lab/organizing-code/late_fees)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running unittests src/lib.rs (target/debug/deps/late_fees-f4fd8b6f0de45eee)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests late_fees

running 1 test
test src/lib.rs - fee (line 18) ... FAILED

failures:

---- src/lib.rs - fee (line 18) stdout ----
Test executable failed (exit status: 101).

stderr:

thread 'main' (578796) panicked at /tmp/rustdoctestR8NYic/doctest_bundle_2024.rs:9:1:
assertion `left == right` failed
  left: 90
 right: 75
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace



failures:
    src/lib.rs - fee (line 18)

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

all doctests ran in 0.07s; merged doctests compilation took 0.07s
error: doctest failed, to rerun pass `--doc`
```

`left: 90` is what `fee(3)` returns now, and `right: 75` is what the example promised. The example ran from a file
rustdoc made in `/tmp`, which is why the panic points there and not at your code; the test's name tells you which
example it was. One of the two is wrong, and only you know which: here the code is right and the documentation is
stale, so the example becomes `assert_eq!(fee(3), 90);` and the first line of the crate's description stays true.
Documentation that is tested like this cannot drift away from the code without someone noticing.

## Asking for documentation everywhere

A line at the very top of `lib.rs` asks the compiler to check that every public item has a doc comment:

```rust
#![warn(missing_docs)]

pub const DAILY_FEE: u32 = 25;

pub const MAX_FEE: u32 = 500;

pub fn fee(days_late: u32) -> u32 {
    let fee = days_late.saturating_mul(DAILY_FEE);
    if fee > MAX_FEE { MAX_FEE } else { fee }
}
```

```console
$ cargo build
   Compiling late_fees v0.1.0 (/home/learner/lab/organizing-code/late_fees)
warning: missing documentation for the crate
  --> src/lib.rs:1:1
   |
 1 | / #![warn(missing_docs)]
 2 | |
 3 | | pub const DAILY_FEE: u32 = 25;
...  |
 9 | |     if fee > MAX_FEE { MAX_FEE } else { fee }
10 | | }
   | |_^
   |
note: the lint level is defined here
  --> src/lib.rs:1:9
   |
 1 | #![warn(missing_docs)]
   |         ^^^^^^^^^^^^

warning: missing documentation for a constant
 --> src/lib.rs:3:1
  |
3 | pub const DAILY_FEE: u32 = 25;
  | ^^^^^^^^^^^^^^^^^^^^^^^^

warning: missing documentation for a constant
 --> src/lib.rs:5:1
  |
5 | pub const MAX_FEE: u32 = 500;
  | ^^^^^^^^^^^^^^^^^^^^^^

warning: missing documentation for a function
 --> src/lib.rs:7:1
  |
7 | pub fn fee(days_late: u32) -> u32 {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

warning: `late_fees` (lib) generated 4 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `#![warn(missing_docs)]` is an **attribute**, an instruction to the compiler, like `#[derive(Debug)]` from
  [[structs]] and `#[test]` from [[testing]]. With `#!` it applies to everything it is inside, here the whole
  crate, so it goes at the top of the file.
- `missing_docs` is a **lint**, a check the compiler can run on top of the language's rules. This one is off
  unless you turn it on, and `warn` turns it on as warnings.
- The four warnings are the crate itself (no `//!`), the two constants and the function. Private items need no doc
  comment, because they are not part of what users see.

## Check yourself

What does `cargo build` say about this library?

```rust
#![warn(missing_docs)]

//! Parking charges for the station car park.

/// The charge in cents for parking `hours` hours.
pub fn charge(hours: u32) -> u32 {
    hours * HOURLY + entry_fee()
}

pub const HOURLY: u32 = 120;

// every stay pays this once
fn entry_fee() -> u32 {
    50
}
```

```quiz
id: predict-missing-docs
question: How many `missing documentation` warnings does it give?
options:
  - text: "One, for the constant `HOURLY`"
    correct: true
  - text: "Two, for `HOURLY` and `entry_fee`"
    why: "`entry_fee` is private, and `missing_docs` asks only for public items. Its `//` comment is fine for the next reader."
  - text: "None; the crate has a `//!` comment, which covers everything"
    why: "The `//!` documents the crate itself. Each public item needs its own `///`."
explain: "rustc says `missing documentation for a constant` at `pub const HOURLY`, and nothing else."
```

The same library, documented, with an example on `charge`:

```rust
//! Parking charges for the station car park.

/// The charge in cents for parking `hours` hours.
///
/// ```
/// assert_eq!(parking::charge(2), 240);
/// ```
pub fn charge(hours: u32) -> u32 {
    hours * HOURLY + entry_fee()
}

/// The charge for each hour, in cents.
pub const HOURLY: u32 = 120;

// every stay pays this once
fn entry_fee() -> u32 {
    50
}
```

```quiz
id: predict-doc-test
question: What does `cargo test` report for the doc test `src/lib.rs - charge (line 5)`?
options:
  - text: "`FAILED`, with `left: 290` and `right: 240`"
    correct: true
  - text: "`ok`"
    why: "Two hours are 240 cents, but `charge` adds the entry fee of 50, which the example forgot."
  - text: Nothing; doc comments are not run
    why: "`cargo test` compiles and runs every example in the doc comments."
explain: "The example and the code disagree by the entry fee. Here the example is wrong: the doc comment should say an entry fee is added, and the example expect 290."
```

```quiz
id: which-comment
question: "Which comment appears on the page `cargo doc` makes for `pub fn charge`?"
options:
  - text: "A `///` comment on the lines just above `pub fn charge`"
    correct: true
  - text: "A `//` comment on the line above it"
    why: "`//` is a note for someone reading the code. rustdoc skips it."
  - text: "A `//!` comment on the line above it"
    why: "`//!` describes the thing it is inside, such as the whole file, not the item after it."
explain: "`///` describes the next item; `//!` describes the module or crate it is written in."
```

```quiz
id: what-to-document
question: What should a function's doc comment say? Choose all that apply.
options:
  - text: What it does, in a short first sentence
    correct: true
  - text: What its inputs mean and what it returns, including the units, such as cents
    correct: true
  - text: What happens at the edges, such as a limit or an empty list
    correct: true
  - text: Each step of its code, line by line
    why: "That is how it works, which the code itself says. Users need what it does."
explain: "A doc comment is the function's promise to its users: the inputs it accepts and what it gives back."
```

## Practice

**Prepare the sandbox for this task** makes `fares` and `servings` in `~/lab/organizing-code`, if they are not there
yet. Both are libraries.

```task
id: document-the-fares
title: Document the fares library
goal: |
  `~/lab/organizing-code/fares` works out bus fares: a fixed `BASE_FARE` plus `PER_STOP` for every stop, and half of that for a child. Its first line, `#![warn(missing_docs)]`, asks for documentation, and there is none, so it builds with five warnings. Document it without changing the code:

  - a `//!` comment that describes the library, right under the `#![warn(missing_docs)]` line;
  - a `///` comment on each of the two constants and the two functions, saying what it is and that amounts are in cents;
  - under `fare`'s comment, an `# Examples` section with an example that checks a real fare with `assert_eq!`, such as `fare(3)`, which is 270.

  The build must have no warnings, and `cargo test` must run your example and pass.
hints:
  - "Build it and read the five warnings: each names the item that needs a comment."
  - "The example is a code block inside the comment: a `///` line with three backquotes, the code on `///` lines, then another `///` line with three backquotes. Start the code with `use fares::fare;`."
  - "`cargo test` shows the doc test as `src/lib.rs - fare (line ...)`."
folder: /home/learner/lab/organizing-code/fares
setup: |
  @include shared/docs.sh
checks:
  - name: The build has no missing documentation
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/fares
    expect: no warnings
  - name: The doc tests run, at least one, and pass
    run: cd /home/learner/lab/organizing-code/fares && cargo test -q --offline --doc 2>&1 | grep '^test result'
    match: 'test result: ok\. [1-9][0-9]* passed; 0 failed;.*'
  - name: An example checks a fare with assert_eq!
    run: grep -c -E '^[[:space:]]*///[[:space:]]*assert_eq!\((fares::)?(child_)?fare\(' /home/learner/lab/organizing-code/fares/src/lib.rs
    match: '[1-9][0-9]*'
  - name: The fares are unchanged
    run: |
      sy-test /home/learner/lab/organizing-code/fares <<'RS'
      use fares::{child_fare, fare};
      #[test]
      fn fares() {
          assert_eq!(fare(0), 150);
          assert_eq!(fare(3), 270);
          assert_eq!(child_fare(3), 135);
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/organizing-code/fares
  cat > src/lib.rs <<'RS'
  #![warn(missing_docs)]
  //! Bus fares: a fixed fare to get on, plus a charge for every stop. All amounts are in cents.

  /// What every journey costs before any stops, in cents.
  pub const BASE_FARE: u32 = 150;

  /// What each stop adds to the fare, in cents.
  pub const PER_STOP: u32 = 40;

  /// The adult fare in cents for a journey of `stops` stops.
  ///
  /// # Examples
  ///
  /// ```
  /// use fares::fare;
  ///
  /// assert_eq!(fare(0), 150);
  /// assert_eq!(fare(3), 270);
  /// ```
  pub fn fare(stops: u32) -> u32 {
      BASE_FARE + stops * PER_STOP
  }

  /// The child fare in cents for a journey of `stops` stops: half the adult fare, rounded down.
  pub fn child_fare(stops: u32) -> u32 {
      fare(stops) / 2
  }
  RS
  cargo test -q
```

```task
id: fix-the-stale-example
title: Bring the documentation up to date
goal: |
  `~/lab/organizing-code/servings` scales the grams of an ingredient from the number of people a recipe is for to another number. Someone changed `scale` to round to the nearest gram instead of rounding down, and forgot its doc comment: the comment still says "rounded down", and `cargo test` fails on the example. The code is right. Fix the documentation, not the code: say how it rounds now, and make the example expect what `scale(25, 4, 6)` really returns.
hints:
  - "Run `cargo test` and read the failing doc test: `left` is what the code returns and `right` what the example says."
  - "25 grams for 4 people is 37.5 for 6, which rounds to 38."
folder: /home/learner/lab/organizing-code/servings
setup: |
  @include shared/docs.sh
checks:
  - name: The doc tests pass
    run: cd /home/learner/lab/organizing-code/servings && cargo test -q --offline --doc 2>&1 | grep '^test result'
    match: 'test result: ok\. [1-9][0-9]* passed; 0 failed;.*'
  - name: The comment no longer says it rounds down
    run: grep -c 'rounded down' /home/learner/lab/organizing-code/servings/src/lib.rs
    expect: "0"
  - name: The code still rounds to the nearest gram
    run: |
      sy-test /home/learner/lab/organizing-code/servings <<'RS'
      use servings::scale;
      #[test]
      fn rounds_to_the_nearest_gram() {
          assert_eq!(scale(200, 4, 6), 300);
          assert_eq!(scale(25, 4, 6), 38);
          assert_eq!(scale(10, 3, 1), 3);
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/organizing-code/servings
  sed -i 's/rounded down to a whole gram/rounded to the nearest whole gram/; s/scale(25, 4, 6), 37)/scale(25, 4, 6), 38)/' src/lib.rs
  cargo test -q
```

```mistakes Common mistakes
- **A doc comment with nothing to describe.** A `///` comment must sit right above an item. At the end of a file, rustc gives `error: expected item after doc comment` with `this doc comment doesn't document anything`. Above a `let` inside a function, it warns `unused doc comment`, with the help ``use `//` for a plain comment``.
- **An example that calls the function without its crate's name.** A doc test runs from outside the library, so `charge(2)` alone fails the doc test with ``error[E0425]: cannot find function `charge` in this scope``. Start the example with `use parking::charge;`, or write `parking::charge(2)`.
- **A stale example.** `cargo test` reports the doc test `FAILED` with `left` and `right`. Decide which is wrong, the code or the promise, and fix that one.
- **`//!` below an item.** It describes what it is inside, so it belongs at the top of the file, before any item.
- **`#[warn(missing_docs)]` without the `!`.** Without `!` it applies only to the next item, so it checks that one item and nothing else. Write `#![warn(missing_docs)]` at the top of `lib.rs`.
```

## Words from this lesson

- **doc comment**: a comment for the people who use the code: `///` describes the next item, `//!` the file or module it is in.
- **documentation**: the pages that describe a crate for its users, built from its doc comments.
- **rustdoc**: the tool that turns doc comments into web pages; `cargo doc` runs it.
- **`cargo doc`**: builds a crate's documentation into `target/doc`.
- **Markdown**: a simple way to mark up text, with backquotes for code and `#` for headings, used in doc comments.
- **doc test**: an example in a doc comment, which `cargo test` compiles and runs.
- **attribute**: an instruction to the compiler written `#[...]`, or `#![...]` for the whole thing it is inside.
- **lint**: a check the compiler or another tool runs on code beyond the language's rules, such as `missing_docs`.
