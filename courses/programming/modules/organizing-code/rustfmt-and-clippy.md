---
id: rustfmt-and-clippy
title: Rustfmt and Clippy
summary: "Rustfmt lays code out in Rust's one standard style, so nobody has to argue about spaces. Clippy reads code for hundreds of mistakes and clumsy habits the compiler lets through, and says how to fix each one. Running both before you share code keeps it easy to read and catches real bugs."
minutes: 30
objectives:
  - "Format a package with `cargo fmt`, and check it with `cargo fmt --check`"
  - "Run `cargo clippy`, read a lint's message and its help, and fix the code it points at"
  - "Tell a style lint from a correctness lint, and say when `#[allow(...)]` is right"
sources:
  - title: The Rust Programming Language, Useful Development Tools
    url: https://doc.rust-lang.org/book/appendix-04-useful-development-tools.html
  - title: The Clippy book
    url: https://doc.rust-lang.org/clippy/
  - title: The Rust Style Guide
    url: https://doc.rust-lang.org/style-guide/
resources:
  - title: Clippy's list of lints
    url: https://rust-lang.github.io/rust-clippy/
    kind: reference
    note: "Every lint with what it catches, why it matters and an example; each Clippy warning links to its entry."
  - title: The Clippy book, Usage
    url: https://doc.rust-lang.org/clippy/usage.html
    kind: guide
    note: "Running Clippy, turning lints up or down for a crate, and fixing suggestions automatically."
  - title: rustfmt
    url: https://github.com/rust-lang/rustfmt
    kind: tool
    note: "The formatter's own page, with its settings for the rare team that changes the defaults."
---

## Code is read more than it is written

A program is written once and read many times: by you next month, by a teammate fixing a bug, by a reviewer before
it ships. Code laid out four different ways by four people is slow to read, and arguments about where a bracket
goes waste everyone's time. Mistakes the compiler accepts, such as a swap that does not swap, are worse. Rust comes
with two tools for both problems.

## The idea: one layout, and a second pair of eyes

A program's **style** is how it is written beyond what the compiler needs: indentation, spaces, line length, and
choices such as `is_empty()` over `len() == 0`. Rust has one official style, written down in the Rust Style Guide.

- **rustfmt** is a **formatter**: it rewrites code into that layout. It changes only spaces, line breaks and similar
  details, never what the code does. `cargo fmt` runs it on every file in the package.
- **Clippy** is a **linter**: a tool that reads code and points out lints, patterns that are likely mistakes, harder
  to read than they need to be, or slower than they could be. `cargo clippy` runs it. It does not change your code;
  it explains each problem and suggests a fix.

Both come with Rust and run in the sandbox without the internet.

## Formatting with `cargo fmt`

Here is a shopping total written in a hurry, in `~/lab/organizing-code/tidy`. It builds and runs, but its layout is
all over the place:

```rust
fn total(prices:&[u32])->u32{
let mut sum=0;
    for price in prices { sum+=price; }
  sum
}

fn main() {
    let basket = [250,120,   310];
        println!("total: {}",total(&basket));
}
```

`cargo fmt --check` reports what rustfmt would change, without changing anything:

```console
$ cargo fmt --check
Diff in /home/learner/lab/organizing-code/tidy/src/main.rs:1:
-fn total(prices:&[u32])->u32{
-let mut sum=0;
-    for price in prices { sum+=price; }
-  sum
+fn total(prices: &[u32]) -> u32 {
+    let mut sum = 0;
+    for price in prices {
+        sum += price;
+    }
+    sum
 }
 
 fn main() {
Diff in /home/learner/lab/organizing-code/tidy/src/main.rs:8:
-    let basket = [250,120,   310];
-        println!("total: {}",total(&basket));
+    let basket = [250, 120, 310];
+    println!("total: {}", total(&basket));
 }
 
$ echo $?
1
```

This is a **diff**, a list of the differences between two versions of a file. A line starting with `-` is how the
file is now, a line starting with `+` is how rustfmt would write it, and a line starting with a space is the same in
both, shown so you can see where you are. `Diff in ...main.rs:1:` says the change starts at line 1. `echo $?` prints
the exit code of the last command: 1 means "the files are not formatted", so a check can tell.

`cargo fmt`, without `--check`, makes the changes:

```console
$ cargo fmt
$ cat src/main.rs
fn total(prices: &[u32]) -> u32 {
    let mut sum = 0;
    for price in prices {
        sum += price;
    }
    sum
}

fn main() {
    let basket = [250, 120, 310];
    println!("total: {}", total(&basket));
}
$ cargo fmt --check
$ echo $?
0
$ cargo run -q
total: 680
```

Four spaces for each level of indentation, a space on each side of `=`, `->` and `+=`, one statement on each line,
and the same output as before. `cargo fmt --check` now prints nothing and exits with 0. The editor in the sandbox
runs rustfmt every time a Rust file is saved, which is why the code you saved there has always looked tidy; the
command does the same for files written any other way.

## Linting with `cargo clippy`

This program in `~/lab/organizing-code/comfort` is formatted and correct, and `cargo build` has nothing to say
about it:

```rust
fn average(readings: &Vec<f64>) -> f64 {
    let mut sum = 0.0;
    for i in 0..readings.len() {
        sum += readings[i];
    }
    return sum / readings.len() as f64;
}

fn is_comfortable(celsius: f64) -> bool {
    celsius >= 18.0 && celsius <= 24.0
}

fn main() {
    let readings = vec![17.5, 21.0, 23.5, 25.0];
    if readings.len() == 0 {
        println!("no readings");
        return;
    }
    println!("average {:.1}", average(&readings));
    for reading in &readings {
        if is_comfortable(*reading) == true {
            println!("{reading} is comfortable");
        }
    }
}
```

```console
$ cargo build
   Compiling comfort v0.1.0 (/home/learner/lab/organizing-code/comfort)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
$ cargo run -q
average 21.8
21 is comfortable
23.5 is comfortable
```

Clippy has six things to say:

```console
$ cargo clippy
    Checking comfort v0.1.0 (/home/learner/lab/organizing-code/comfort)
warning: unneeded `return` statement
 --> src/main.rs:6:5
  |
6 |     return sum / readings.len() as f64;
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_return
  = note: `#[warn(clippy::needless_return)]` on by default
help: remove `return`
  |
6 -     return sum / readings.len() as f64;
6 +     sum / readings.len() as f64
  |

warning: writing `&Vec` instead of `&[_]` involves a new object where a slice will do
 --> src/main.rs:1:22
  |
1 | fn average(readings: &Vec<f64>) -> f64 {
  |                      ^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#ptr_arg
  = note: `#[warn(clippy::ptr_arg)]` on by default
help: change this to
  |
1 - fn average(readings: &Vec<f64>) -> f64 {
1 + fn average(readings: &[f64]) -> f64 {
  |

warning: the loop variable `i` is only used to index `readings`
 --> src/main.rs:3:14
  |
3 |     for i in 0..readings.len() {
  |              ^^^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_range_loop
  = note: `#[warn(clippy::needless_range_loop)]` on by default
help: consider using an iterator
  |
3 -     for i in 0..readings.len() {
3 +     for <item> in &readings {
  |

warning: manual `RangeInclusive::contains` implementation
  --> src/main.rs:10:5
   |
10 |     celsius >= 18.0 && celsius <= 24.0
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ help: use: `(18.0..=24.0).contains(&celsius)`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#manual_range_contains
   = note: `#[warn(clippy::manual_range_contains)]` on by default

warning: length comparison to zero
  --> src/main.rs:15:8
   |
15 |     if readings.len() == 0 {
   |        ^^^^^^^^^^^^^^^^^^^ help: using `is_empty` is clearer and more explicit: `readings.is_empty()`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#len_zero
   = note: `#[warn(clippy::len_zero)]` on by default

warning: equality checks against true are unnecessary
  --> src/main.rs:21:12
   |
21 |         if is_comfortable(*reading) == true {
   |            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ help: try: `is_comfortable(*reading)`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#bool_comparison
   = note: `#[warn(clippy::bool_comparison)]` on by default

warning: `comfort` (bin "comfort") generated 6 warnings (run `cargo clippy --fix --bin "comfort" -p comfort -- ` to apply 4 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
```

`Checking` means Clippy reads the code the way the compiler does, without building a program. Each warning has the
same parts as a compiler warning, plus the lint's name in `#[warn(clippy::...)]` and a link to its page. In order:

- **`needless_return`**: a function's last expression is already its value, as in [[functions]], so `return` there
  is noise. Keep `return` for leaving early.
- **`ptr_arg`**: `&[f64]`, a slice, accepts a borrowed `Vec`, an array or part of either, as in
  [[memory-and-ownership]]. `&Vec<f64>` accepts only a `Vec`.
- **`needless_range_loop`**: counting `i` only to write `readings[i]` is the loop from [[lists]] with an index to
  get wrong. `for reading in readings` gives each item directly. `<item>` in the help is a name for you to choose.
- **`manual_range_contains`**: `(18.0..=24.0).contains(&celsius)` says "is it in this range" in one piece, so
  nobody has to check that both comparisons point the right way.
- **`len_zero`**: `is_empty()` says what you mean.
- **`bool_comparison`**: `is_comfortable(...)` is already `true` or `false`; `== true` adds nothing.

The fixed program does exactly what the old one did, and reads better:

```rust
fn average(readings: &[f64]) -> f64 {
    let mut sum = 0.0;
    for reading in readings {
        sum += reading;
    }
    sum / readings.len() as f64
}

fn is_comfortable(celsius: f64) -> bool {
    (18.0..=24.0).contains(&celsius)
}

fn main() {
    let readings = vec![17.5, 21.0, 23.5, 25.0];
    if readings.is_empty() {
        println!("no readings");
        return;
    }
    println!("average {:.1}", average(&readings));
    for reading in &readings {
        if is_comfortable(*reading) {
            println!("{reading} is comfortable");
        }
    }
}
```

```console
$ cargo clippy
    Checking comfort v0.1.0 (/home/learner/lab/organizing-code/comfort)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ cargo run -q
average 21.8
21 is comfortable
23.5 is comfortable
```

The last line of the warnings mentioned `cargo clippy --fix`, which makes the changes it is sure of by itself. Fix
them by hand while you learn: each fix teaches you the better way to write it.

## Lints that find bugs

The warnings above were about style. Some lints find code that is almost certainly wrong, and those are errors.
This program means to put two numbers in order, smaller first:

```rust
fn main() {
    let mut low = 30;
    let mut high = 10;
    if low > high {
        low = high;
        high = low;
    }
    println!("from {low} to {high}");
}
```

```console
$ cargo run
   Compiling swap v0.1.0 (/home/learner/lab/organizing-code/swap)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/swap`
from 10 to 10
$ cargo clippy
    Checking swap v0.1.0 (/home/learner/lab/organizing-code/swap)
error: this looks like you are trying to swap `low` and `high`
 --> src/main.rs:5:9
  |
5 | /         low = high;
6 | |         high = low;
  | |__________________^ help: try: `std::mem::swap(&mut low, &mut high)`
  |
  = note: or maybe you should use `std::mem::replace`?
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#almost_swapped
  = note: `#[deny(clippy::almost_swapped)]` on by default

error: could not compile `swap` (bin "swap") due to 1 previous error
```

The compiler built it without a word, and it printed `from 10 to 10`: once `low = high` has run, `low` is 10, and
`high = low` copies that 10 back. Clippy saw the pattern. `#[deny(...)]` instead of `#[warn(...)]` means this
lint's **level** is deny: it is an error, because code like this is wrong far more often than it is meant.
`std::mem::swap` from the standard library swaps two values through `&mut` borrows, as the help says:

```rust
fn main() {
    let mut low = 30;
    let mut high = 10;
    if low > high {
        std::mem::swap(&mut low, &mut high);
    }
    println!("from {low} to {high}");
}
```

```console
$ cargo clippy
    Checking swap v0.1.0 (/home/learner/lab/organizing-code/swap)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ cargo run -q
from 10 to 30
```

## When you disagree with a lint

Now and then a lint is wrong for your code. An attribute turns it off for one item, and a comment says why:

```rust
// the index is printed as the reading's hour, so it is needed
#[allow(clippy::needless_range_loop)]
fn print_hours(readings: &[f64]) {
    for hour in 0..readings.len() {
        println!("{hour}:00 {}", readings[hour]);
    }
}
```

`allow` turns the lint off, for that function only. Use it rarely, and never to silence a lint you have not
understood. Here the better fix is usually `for (hour, reading) in readings.iter().enumerate()`, from [[lists]],
which Clippy is happy with.

## Before you share code

The checks in this course's last lessons run `sy-lint`, a short script in the sandbox that runs Clippy with every
warning made an error, then `cargo fmt --check`. It prints `ok`, or the lints that fired and the files rustfmt would
change. On the `comfort` program before and after the fixes:

```console
$ sy-lint
clippy::bool_comparison
clippy::len_zero
clippy::manual_range_contains
clippy::needless_range_loop
clippy::needless_return
clippy::ptr_arg
$ sy-lint
ok
```

Make it a habit: `cargo fmt`, then `cargo clippy`, then `cargo test`, before you share code with anyone.

## Check yourself

This program swaps through a third variable:

```rust
fn main() {
    let mut low = 40;
    let mut high = 25;
    if low > high {
        let old_low = low;
        low = high;
        high = old_low;
    }
    println!("from {low} to {high}");
}
```

```quiz
id: predict-manual-swap
question: What do `cargo run -q` and then `cargo clippy` show?
options:
  - text: "`from 25 to 40`, then a warning that suggests `std::mem::swap(&mut low, &mut high);`"
    correct: true
  - text: "`from 25 to 25`, then the `almost_swapped` error"
    why: "`old_low` keeps the 40 before `low` changes, so `high` gets 40. This swap works."
  - text: "`from 40 to 25`, then nothing"
    why: "40 is greater than 25, so the `if` runs and the two values change places."
explain: "A swap through a third variable is correct, so Clippy only warns, with the lint `manual_swap` and the message ``this looks like you are swapping `low` and `high` manually``, and suggests the shorter standard way."
```

This program is formatted, and builds with no warnings:

```rust
fn count_cold(readings: &[i32]) -> usize {
    let mut count = 0;
    for reading in readings {
        if *reading < 0 {
            count += 1;
        }
    }
    return count;
}

fn main() {
    println!("{}", count_cold(&[3, -2, 5, -4]));
}
```

```quiz
id: predict-clippy-return
question: What do `cargo run -q` and then `cargo clippy` show?
options:
  - text: "`2`, then a `needless_return` warning on `return count;`"
    correct: true
  - text: "`2`, then nothing"
    why: "The `return` at the end of the function is the pattern `needless_return` looks for."
  - text: "Nothing, because Clippy stops the build"
    why: "`needless_return` is a warning, not an error. The program builds and prints 2."
explain: "Clippy's help would be ``remove `return` ``, leaving `count` as the last expression."
```

```quiz
id: fmt-check
question: "What does `cargo fmt --check` do on a package whose files are not formatted?"
options:
  - text: It prints a diff of what it would change, changes nothing, and exits with 1
    correct: true
  - text: It formats the files and prints what it changed
    why: "That is `cargo fmt` without `--check`, and it prints nothing."
  - text: It refuses to build the package
    why: "rustfmt never builds anything. It only reads and writes the layout."
explain: "`--check` is for checks: a script can test its exit code."
```

```quiz
id: rustfmt-changes
question: Which of these can rustfmt change? Choose all that apply.
options:
  - text: The indentation of a line
    correct: true
  - text: The spaces around `=` and `->`
    correct: true
  - text: Splitting a long line into several
    correct: true
  - text: "`len() == 0` into `is_empty()`"
    why: "That changes the code itself, which a formatter never does. It is Clippy's `len_zero` lint, and you make the change."
explain: "rustfmt changes layout only; what the program does stays exactly the same."
```

```command
id: run-clippy
question: Type the command that runs Clippy on the package in the current folder.
accept: [cargo clippy]
placeholder: cargo …
```

## Practice

**Prepare the sandbox for this task** makes `tidy_receipt` and `lap_times` in `~/lab/organizing-code`, if they are
not there yet.

```task
id: tidy-the-receipt
title: Make the receipt formatted and lint-clean
goal: |
  `~/lab/organizing-code/tidy_receipt` prints a receipt for a shopping basket. It works, but it is not formatted, and Clippy has four warnings about it. Make `sy-lint` print `ok`: format the code and fix each lint, without `#[allow(...)]`. It should still print:

      - 2.50
      - 1.20
      - 3.10
      total 6.80
hints:
  - "`cargo fmt` fixes the layout. Then `cargo clippy` shows the four lints, each with its help."
  - "`total` can take `&[u32]` and loop with `for price in prices`, and `basket.is_empty()` replaces `basket.len() == 0`."
folder: /home/learner/lab/organizing-code/tidy_receipt
setup: |
  @include shared/lint.sh
checks:
  - name: Clippy and rustfmt have nothing to say
    run: sy-lint /home/learner/lab/organizing-code/tidy_receipt
    expect: ok
  - name: The receipt is unchanged
    run: sy-run /home/learner/lab/organizing-code/tidy_receipt
    expect: |-
      - 2.50
      - 1.20
      - 3.10
      total 6.80
  - name: No lint is switched off
    run: grep -c 'allow' /home/learner/lab/organizing-code/tidy_receipt/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/organizing-code/tidy_receipt
  cat > src/main.rs <<'RS'
  fn total(prices: &[u32]) -> u32 {
      let mut sum = 0;
      for price in prices {
          sum += price;
      }
      sum
  }

  fn money(cents: u32) -> String {
      format!("{}.{:02}", cents / 100, cents % 100)
  }

  fn main() {
      let basket = vec![250, 120, 310];
      if basket.is_empty() {
          println!("empty basket");
          return;
      }
      for price in &basket {
          println!("- {}", money(*price));
      }
      println!("total {}", money(total(&basket)));
  }
  RS
  sy-lint
```

```task
id: fix-what-clippy-found
title: Fix the lap times bug Clippy found
goal: |
  `~/lab/organizing-code/lap_times` is a library with two functions for a running club: `in_order(a, b)` returns two lap times with the smaller first, and `count_between(times, low, high)` counts the times from `low` to `high`, both included. It builds, but `in_order(58, 52)` gives `(52, 52)`, and `cargo clippy` stops with an error and has four warnings. Fix the error and the warnings, without `#[allow(...)]`, so that `sy-lint` prints `ok` and both functions do what their doc comments say. The checks call them with lap times of their own.
hints:
  - "Read the error first: Clippy says what `first = second; second = first;` looks like you meant."
  - "`in_order` can also return the answer directly: `if a > b { (b, a) } else { (a, b) }`."
  - "In `count_between`: take `&[u32]`, loop over the times themselves, write `count += 1`, and leave `count` as the last expression."
folder: /home/learner/lab/organizing-code/lap_times
setup: |
  @include shared/lint.sh
checks:
  - name: in_order puts the smaller time first
    run: |
      sy-test /home/learner/lab/organizing-code/lap_times <<'RS'
      use lap_times::in_order;
      #[test]
      fn orders_two_times() {
          assert_eq!(in_order(58, 52), (52, 58));
          assert_eq!(in_order(52, 58), (52, 58));
          assert_eq!(in_order(60, 60), (60, 60));
      }
      RS
    expect: ok
  - name: count_between counts the times in the range, both ends included
    run: |
      sy-test /home/learner/lab/organizing-code/lap_times <<'RS'
      use lap_times::count_between;
      #[test]
      fn counts() {
          let laps = vec![61, 55, 58, 70, 52, 58];
          assert_eq!(count_between(&laps, 55, 60), 3);
          assert_eq!(count_between(&laps, 52, 52), 1);
          assert_eq!(count_between(&laps, 80, 90), 0);
          assert_eq!(count_between(&[], 0, 100), 0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt have nothing to say
    run: sy-lint /home/learner/lab/organizing-code/lap_times
    expect: ok
  - name: No lint is switched off
    run: grep -c 'allow' /home/learner/lab/organizing-code/lap_times/src/lib.rs
    expect: "0"
solution: |
  cd /home/learner/lab/organizing-code/lap_times
  cat > src/lib.rs <<'RS'
  /// The two times in order, the smaller first.
  pub fn in_order(a: u32, b: u32) -> (u32, u32) {
      if a > b { (b, a) } else { (a, b) }
  }

  /// How many of the lap times, in seconds, are from `low` to `high`, both included.
  pub fn count_between(times: &[u32], low: u32, high: u32) -> usize {
      let mut count = 0;
      for time in times {
          if (low..=high).contains(time) {
              count += 1;
          }
      }
      count
  }
  RS
  sy-lint
```

```mistakes Common mistakes
- **Expecting `cargo build` to catch what Clippy catches.** The compiler accepted `low = high; high = low;` without a warning; only `cargo clippy` says ``this looks like you are trying to swap `low` and `high` ``. Run both.
- **Fixing the format by hand.** Run `cargo fmt`; then `cargo fmt --check` prints nothing.
- **Switching a lint off to make it quiet.** `#[allow(clippy::...)]` hides the lint without fixing anything. Use it only for a lint you understand and disagree with, with a comment saying why.
- **Taking `&Vec<T>` or `&String` as a parameter.** Clippy's `ptr_arg`: ``writing `&Vec` instead of `&[_]` involves a new object where a slice will do``. Take `&[T]` or `&str`.
- **Looping over indexes only to index.** `needless_range_loop`: ``the loop variable `i` is only used to index `prices` ``. Loop over the items.
```

## Words from this lesson

- **style**: how code is written beyond what the compiler needs, such as its layout and its choice of words.
- **rustfmt**: Rust's formatter; `cargo fmt` runs it on a package.
- **formatter**: a tool that rewrites code into a standard layout without changing what it does.
- **`cargo fmt --check`**: reports, as a diff, what rustfmt would change, and exits with 1 if anything.
- **diff**: a list of the differences between two versions of a file, with `-` for old lines and `+` for new ones.
- **Clippy**: Rust's linter; `cargo clippy` runs it.
- **linter**: a tool that reads code and points out likely mistakes and clumsy patterns.
- **lint level**: how a lint is reported: `allow` (off), `warn` (a warning) or `deny` (an error).
- **`#[allow(...)]`**: an attribute that turns a lint off for one item.
