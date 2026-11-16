---
id: a-library-and-a-binary
title: A library and a binary
summary: "A package can hold a library, from `src/lib.rs`, and a program, from `src/main.rs`. The library holds the logic and the tests; `main.rs` uses it like any other crate and stays a short list of steps: read the input, call the library, print the result."
minutes: 35
objectives:
  - "Say what a package, a crate, a crate root, a binary crate and a library crate are"
  - "Put a program's logic in `src/lib.rs` and use it from `src/main.rs` with `use package_name::...`"
  - "Keep `main` thin: input, a call to the library, output and the exit code"
  - "Read what `cargo test` runs in a package with both crates"
sources:
  - title: The Rust Programming Language, Packages and Crates
    url: https://doc.rust-lang.org/book/ch07-01-packages-and-crates.html
  - title: The Rust Programming Language, Refactoring to Improve Modularity and Error Handling
    url: https://doc.rust-lang.org/book/ch12-03-improving-error-handling-and-modularity.html
  - title: The Cargo Book, Cargo Targets
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
resources:
  - title: The Rust Programming Language, Test Organization
    url: https://doc.rust-lang.org/book/ch11-03-test-organization.html
    kind: book
    note: "Why tests for a program go in its library, and how integration tests in a `tests` folder call it from outside."
  - title: E0432 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0432.html
    kind: reference
    note: "The unresolved import error, with the usual reasons a `use` path finds nothing."
---

## A program someone else wants to use

Your grade calculator works: it takes the scores on the command line and prints the average and a letter. Now a
friend writing a program for a whole class wants the same grade rules, and you want to test the rules without
typing scores into a terminal each time. Both are hard while the rules live in `main.rs` next to the code that
reads arguments and prints. The cure is to put the rules where other code can call them: in a library.

## The idea: two crates in one package

A few words first, since this lesson needs them exact.

- A **package** is a folder with a `Cargo.toml`, what `cargo new` makes. You have called it a project.
- A **crate** is what the compiler builds in one go. A package holds one or more crates.
- A **crate root** is the file the compiler starts a crate from. Everything else in the crate is reached from it
  through `mod` lines.
- A **binary crate** is a program you can run. It has a `main` function, and its crate root is `src/main.rs`.
- A **library crate** is code for other crates to use, with no `main`. Its crate root is `src/lib.rs`. You have
  finished functions in libraries since [[lists]]; the checks were the other crate that used them.

The Rust Book's rule: "A package can contain as many binary crates as you like, but at most only one library
crate." When a package has both `src/main.rs` and `src/lib.rs`, Cargo builds both, and both are named after the
package. The binary then uses the library the way it would use a crate written by someone else:

```text
package gradebook                        Cargo.toml
├── library crate gradebook              src/lib.rs     pub fn average, pub fn letter, pub fn parse_scores, tests
└── binary crate gradebook               src/main.rs    use gradebook::{...}; read the arguments, call, print
```

The library is the part worth keeping: the rules, the checks, the tests. The binary is the thin layer that connects
those rules to the outside world: it reads the command line, calls the library and prints what it gets back.

## A library and a binary, step by step

`cargo new` makes a binary package. Adding a `src/lib.rs` to it is all it takes to add a library:

```console
$ cd ~/lab/organizing-code
$ cargo new gradebook
    Creating binary (application) `gradebook` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd gradebook
$ ls src
main.rs
```

Then write `src/lib.rs`, the rules:

```rust
pub fn average(scores: &[u32]) -> u32 {
    let mut sum = 0;
    for score in scores {
        sum += score;
    }
    sum / scores.len() as u32
}

pub fn letter(score: u32) -> char {
    if score >= 90 {
        'A'
    } else if score >= 80 {
        'B'
    } else if score >= 70 {
        'C'
    } else {
        'F'
    }
}
```

and `src/main.rs`, which uses them:

```rust
use gradebook::{average, letter};

fn main() {
    let scores = [72, 88, 95, 81];
    let mean = average(&scores);
    println!("average {mean}, grade {}", letter(mean));
}
```

```console
$ ls src
lib.rs
main.rs
$ cargo run
   Compiling gradebook v0.1.0 (/home/learner/lab/organizing-code/gradebook)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/gradebook`
average 84, grade B
```

- No file says `mod lib;`. Cargo finds `src/lib.rs` by its name and builds it as the root of the library crate,
  which has no `main`.
- `use gradebook::{average, letter};` starts with the library crate's name, `gradebook`, the package's name. The
  curly brackets bring in several names from the same path in one line.
- The functions are `pub`. To `main.rs`, the library is outside code, so it sees only the library's public items.
- A package whose name has a dash, such as `report-card`, gives a library you write as `report_card` in code,
  because a dash is not allowed in a Rust name.

## Keeping `main` thin

The program above has its scores written in the code. A real one takes them from the command line and complains
about a bad one. All of that checking is logic too, so it goes in the library as well, as a function that returns
a `Result`. Add this to `src/lib.rs`:

```rust
pub fn parse_scores(args: &[String]) -> Result<Vec<u32>, String> {
    let mut scores = Vec::new();
    for arg in args {
        let score: u32 = match arg.parse() {
            Ok(number) => number,
            Err(_) => return Err(format!("not a score: {arg}")),
        };
        if score > 100 {
            return Err(format!("not a score: {arg}"));
        }
        scores.push(score);
    }
    if scores.is_empty() {
        return Err(String::from("give at least one score"));
    }
    Ok(scores)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn letters_at_the_edges() {
        assert_eq!(letter(90), 'A');
        assert_eq!(letter(89), 'B');
        assert_eq!(letter(69), 'F');
    }

    #[test]
    fn a_word_is_not_a_score() {
        let args = vec![String::from("72"), String::from("ten")];
        assert_eq!(parse_scores(&args), Err(String::from("not a score: ten")));
    }
}
```

and `src/main.rs` becomes a **thin main**: a short list of steps that reads the input, calls the library and
prints the result:

```rust
use std::process::ExitCode;

use gradebook::{average, letter, parse_scores};

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match parse_scores(&args) {
        Ok(scores) => {
            let mean = average(&scores);
            println!("average {mean}, grade {}", letter(mean));
            ExitCode::SUCCESS
        }
        Err(message) => {
            eprintln!("gradebook: {message}");
            ExitCode::FAILURE
        }
    }
}
```

```console
$ cargo run -- 72 88 95 81
   Compiling gradebook v0.1.0 (/home/learner/lab/organizing-code/gradebook)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/gradebook 72 88 95 81`
average 84, grade B
$ cargo run -- 72 ten
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/gradebook 72 ten`
gradebook: not a score: ten
```

`main` now does four things and decides nothing: it collects the arguments without the program's own name, as
`skip(1)` from [[functions-as-values]] does, hands them to the library, prints the answer, and on an error prints
the message on standard error and returns `ExitCode::FAILURE`, exit code 1, as in [[input-and-output]]. Every rule, "a score is a
whole number up to 100" and "90 is an A", is in the library, where a test can reach it. The Rust Book gives the same
advice for every program that grows: "Split your program into a main.rs file and a lib.rs file and move your
program's logic to lib.rs."

## What `cargo test` runs

```console
$ cargo test
   Compiling gradebook v0.1.0 (/home/learner/lab/organizing-code/gradebook)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running unittests src/lib.rs (target/debug/deps/gradebook-60ed997d6a7e6717)

running 2 tests
test tests::a_word_is_not_a_score ... ok
test tests::letters_at_the_edges ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/gradebook-04ced245ce311cdf)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests gradebook

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

```

Three lists, one for each thing Cargo tests: `unittests src/lib.rs` is the library's tests, `unittests src/main.rs`
the binary's (it has none, and needs none, since it decides nothing), and `Doc-tests` the examples in the
library's documentation, which the next lesson writes.

## When the binary cannot see the library

Inside `main.rs`, `crate::` means the binary crate, not the library. The library's functions are not in it:

```console
$ cargo build
   Compiling gradebook v0.1.0 (/home/learner/lab/organizing-code/gradebook)
error[E0432]: unresolved imports `crate::average`, `crate::letter`, `crate::parse_scores`
 --> src/main.rs:3:13
  |
3 | use crate::{average, letter, parse_scores};
  |             ^^^^^^^  ^^^^^^  ^^^^^^^^^^^^ no `parse_scores` in the root
  |             |        |
  |             |        no `letter` in the root
  |             no `average` in the root

For more information about this error, try `rustc --explain E0432`.
error: could not compile `gradebook` (bin "gradebook") due to 1 previous error
```

"No `average` in the root": the root of the binary crate is `main.rs`, and `average` is not there. Name the
library instead: `use gradebook::{average, letter, parse_scores};`.

And the binary sees only what the library makes public. With the `pub` taken off `letter`:

```console
$ cargo build
   Compiling gradebook v0.1.0 (/home/learner/lab/organizing-code/gradebook)
warning: function `letter` is never used
 --> src/lib.rs:9:4
  |
9 | fn letter(score: u32) -> char {
  |    ^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `gradebook` (lib) generated 1 warning
error[E0603]: function `letter` is private
 --> src/main.rs:3:26
  |
3 | use gradebook::{average, letter, parse_scores};
  |                          ^^^^^^ private function
  |
note: the function `letter` is defined here
 --> src/lib.rs:9:1
  |
9 | fn letter(score: u32) -> char {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `gradebook` (bin "gradebook") due to 1 previous error
```

The output shows the two crates being built one after the other. First the library, `(lib)`, with a warning: inside
the library nothing calls the private `letter`. Then the binary, `(bin "gradebook")`, which fails with E0603, the
same error as calling a private function in another module.

## Check yourself

A package `pantry` has this `src/lib.rs`:

```rust
pub fn label(item: &str, grams: u32) -> String {
    format!("{item}: {}", weight(grams))
}

fn weight(grams: u32) -> String {
    if grams >= 1000 {
        format!("{} kg", grams / 1000)
    } else {
        format!("{grams} g")
    }
}
```

and this `src/main.rs`:

```rust
use pantry::label;

fn main() {
    println!("{}", label("rice", 2000));
    println!("{}", label("salt", 500));
}
```

```quiz
id: predict-lib-and-bin
question: What does `cargo run` print?
options:
  - text: "`rice: 2 kg`, then `salt: 500 g`"
    correct: true
  - text: "E0603: function `weight` is private"
    why: "`main` never calls `weight`. `label` does, inside the library, which is allowed."
  - text: "`rice: 2000 g`, then `salt: 500 g`"
    why: "`weight` writes 1000 grams or more in kilograms: 2000 / 1000 is 2."
explain: "The binary calls the public `label`, and `label` uses the private helper from inside the library."
```

The same library, with `main.rs` changed to:

```rust
use pantry::label;

fn main() {
    println!("{}", label("rice", 2000));
    println!("{}", pantry::weight(500));
}
```

```quiz
id: predict-private-in-lib
question: What happens now?
options:
  - text: "E0603: function `weight` is private"
    correct: true
  - text: "It prints `rice: 2 kg`, then `500 g`"
    why: "To the binary, the library is another crate, and `weight` has no `pub`."
  - text: "It builds, because the library and the binary are in the same package"
    why: "Being in one package does not matter. The binary sees only the library's public items."
explain: "Add `pub` to `weight` if programs should use it; otherwise leave it as the library's own helper."
```

```quiz
id: crate-roots
question: Which files are crate roots in a package with `src/lib.rs`, `src/main.rs` and `src/rules.rs`, where `lib.rs` has `mod rules;`?
options:
  - text: "`src/lib.rs` and `src/main.rs`"
    correct: true
  - text: "All three"
    why: "`rules.rs` is a module inside the library crate, reached from `lib.rs` through `mod rules;`."
  - text: "Only `src/main.rs`"
    why: "A package with a `src/lib.rs` has a library crate too, and that file is its root."
explain: "Each crate has one root: `main.rs` for the binary and `lib.rs` for the library."
```

```quiz
id: package-name-with-dash
question: "A package is named `train-times`, and its library has `pub fn next_train()`. Which line in its `src/main.rs` brings the function in?"
options:
  - text: "`use train_times::next_train;`"
    correct: true
  - text: "`use train-times::next_train;`"
    why: "A dash is not allowed in a Rust name, so the library's name has an underscore instead."
  - text: "`use crate::next_train;`"
    why: "In `main.rs`, `crate` is the binary crate, which has no `next_train`."
explain: "Cargo turns each dash in the package's name into an underscore for the library's name in code."
```

```quiz
id: why-thin-main
question: Why keep the rules in `src/lib.rs` and only input and output in `src/main.rs`?
options:
  - text: Tests and other programs can call the library's functions, but nothing can call `main`'s code except by running the program
    correct: true
  - text: A library builds faster than a binary
    why: Both are compiled the same way. The gain is that the logic can be reached.
  - text: "`main.rs` cannot hold functions other than `main`"
    why: "It can, as `thermo_log` in the practice does; they are just out of reach of tests and other crates there."
explain: "\"Split your program into a main.rs file and a lib.rs file and move your program's logic to lib.rs.\""
```

## Practice

**Prepare the sandbox for this task** makes `thermo_log` and `marks` in `~/lab/organizing-code`, if they are not
there yet.

```task
id: move-the-logic-into-lib
title: Move the thermometer log's logic into a library
goal: |
  `~/lab/organizing-code/thermo_log` takes temperature readings as arguments and prints their average and the coldest one. Everything, the parsing and the arithmetic, is in `src/main.rs`. Move `parse_readings`, `average` and `coldest` into a new `src/lib.rs`, public, and leave only `main` in `src/main.rs`, using the library. It should still work as it does now:

      $ cargo run -q -- 12.5 14 9.5 11.2
      average 11.8, coldest 9.5
      $ cargo run -q
      no readings

  A reading that is not a number still prints an error on standard error and ends with exit code 1. The checks also call the three functions from outside, as `thermo_log::average` and so on, and the build must have no warnings.
hints:
  - "Make `src/lib.rs` with the three functions, each with `pub` in front of `fn`."
  - "In `src/main.rs`, `use thermo_log::{average, coldest, parse_readings};` brings them in. Keep `use std::process::ExitCode;` there: `main` still returns an `ExitCode`."
folder: /home/learner/lab/organizing-code/thermo_log
setup: |
  @include shared/library.sh
checks:
  - name: The program works as before, with readings, without, and with a bad one
    run: |
      sy-run /home/learner/lab/organizing-code/thermo_log 12.5 14 9.5 11.2
      sy-run /home/learner/lab/organizing-code/thermo_log
      sy-run /home/learner/lab/organizing-code/thermo_log 3 warm; echo "exit $?"
    expect: |-
      average 11.8, coldest 9.5
      no readings
      exit 1
  - name: The library's functions can be called from outside
    run: |
      sy-test /home/learner/lab/organizing-code/thermo_log <<'RS'
      use thermo_log::{average, coldest, parse_readings};
      #[test]
      fn averages() {
          assert_eq!(average(&[8.0, 10.0]), 9.0);
      }
      #[test]
      fn coldest_reading() {
          assert_eq!(coldest(&[3.5, -2.0, 7.0]), Some(-2.0));
          assert_eq!(coldest(&[]), None);
      }
      #[test]
      fn parsing() {
          let args = vec![String::from("4.5"), String::from("-1")];
          assert_eq!(parse_readings(&args), Ok(vec![4.5, -1.0]));
          assert!(parse_readings(&[String::from("warm")]).is_err());
      }
      RS
    expect: ok
  - name: main.rs has only main left
    run: grep -c -E '^[[:space:]]*(pub )?fn ' /home/learner/lab/organizing-code/thermo_log/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/thermo_log
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/thermo_log
  cat > src/lib.rs <<'RS'
  pub fn parse_readings(args: &[String]) -> Result<Vec<f64>, String> {
      let mut readings = Vec::new();
      for arg in args {
          match arg.parse::<f64>() {
              Ok(reading) => readings.push(reading),
              Err(_) => return Err(format!("not a reading: {arg}")),
          }
      }
      Ok(readings)
  }

  pub fn average(readings: &[f64]) -> f64 {
      let mut sum = 0.0;
      for reading in readings {
          sum += reading;
      }
      sum / readings.len() as f64
  }

  pub fn coldest(readings: &[f64]) -> Option<f64> {
      if readings.is_empty() {
          return None;
      }
      let mut low = readings[0];
      for reading in readings {
          if *reading < low {
              low = *reading;
          }
      }
      Some(low)
  }
  RS
  cat > src/main.rs <<'RS'
  use std::process::ExitCode;

  use thermo_log::{average, coldest, parse_readings};

  fn main() -> ExitCode {
      let args: Vec<String> = std::env::args().skip(1).collect();
      let readings = match parse_readings(&args) {
          Ok(readings) => readings,
          Err(message) => {
              eprintln!("thermo_log: {message}");
              return ExitCode::FAILURE;
          }
      };
      match coldest(&readings) {
          Some(low) => println!("average {:.1}, coldest {low}", average(&readings)),
          None => println!("no readings"),
      }
      ExitCode::SUCCESS
  }
  RS
  cargo run -q -- 12.5 14 9.5 11.2
```

```task
id: write-a-thin-main
title: Write the thin main for a finished library
goal: |
  In `~/lab/organizing-code/marks`, the library is done: `src/lib.rs` has `parse_marks`, which reads marks out of 100 from the arguments and returns a `Result`, and `summary`, which turns the marks into one line of text. `src/main.rs` is only a `todo!()`. Write a `main` that collects the program's arguments, passes them to `marks::parse_marks`, and then either prints `marks::summary` of the marks, or prints `marks: ` and the error message on standard error and ends with exit code 1. Write no other function in `main.rs`, and change nothing in `lib.rs`:

      $ cargo run -q -- 72 88 95
      count 3, best 95, average 85, grade B
      $ cargo run -q -- 72 lots
      marks: not a mark out of 100: lots
hints:
  - "The arguments after the program's name: `let args: Vec<String> = std::env::args().skip(1).collect();`"
  - "`fn main() -> ExitCode`, with `use std::process::ExitCode;` at the top. Then `match marks::parse_marks(&args)`: an `Ok(list)` arm prints `marks::summary(&list)` and gives `ExitCode::SUCCESS`, and an `Err(message)` arm uses `eprintln!` and gives `ExitCode::FAILURE`."
folder: /home/learner/lab/organizing-code/marks
setup: |
  @include shared/library.sh
checks:
  - name: The program prints the summary of the marks it is given
    run: |
      sy-run /home/learner/lab/organizing-code/marks 72 88 95
      sy-run /home/learner/lab/organizing-code/marks 100
    expect: |-
      count 3, best 95, average 85, grade B
      count 1, best 100, average 100, grade A
  - name: A bad mark or none prints the error on standard error and exits with 1
    run: |
      cd /home/learner/lab/organizing-code/marks
      cargo run -q --offline -- 72 lots 2>&1 >/dev/null; echo "exit $?"
      cargo run -q --offline 2>&1 >/dev/null; echo "exit $?"
    expect: |-
      marks: not a mark out of 100: lots
      exit 1
      marks: give at least one mark
      exit 1
  - name: main.rs has only main, and lib.rs is unchanged
    run: |
      cd /home/learner/lab/organizing-code/marks
      grep -c -E '^[[:space:]]*(pub )?fn ' src/main.rs
      grep -c -E '^(pub )?fn ' src/lib.rs
    expect: |-
      1
      3
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/marks
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/marks
  cat > src/main.rs <<'RS'
  use std::process::ExitCode;

  fn main() -> ExitCode {
      let args: Vec<String> = std::env::args().skip(1).collect();
      match marks::parse_marks(&args) {
          Ok(list) => {
              println!("{}", marks::summary(&list));
              ExitCode::SUCCESS
          }
          Err(message) => {
              eprintln!("marks: {message}");
              ExitCode::FAILURE
          }
      }
  }
  RS
  cargo run -q -- 72 88 95
```

```mistakes Common mistakes
- **`use crate::...` in `main.rs` to reach the library.** ``error[E0432]: unresolved imports `crate::average` `` with ``no `average` in the root``. In the binary, `crate` is the binary; the library is named after the package: `use gradebook::average;`.
- **Forgetting `pub` in the library.** ``error[E0603]: function `letter` is private``, and a `dead_code` warning from the library if nothing inside it calls the function either.
- **Writing the package's name with its dash.** A package `report-card` is `report_card` in a `use` line.
- **`mod lib;` in `main.rs`.** It builds the library's code a second time as a module of the binary, so there are two copies that do not share anything. Use the library by its name instead.
- **Logic creeping back into `main`.** An `if` that decides a grade inside `main` cannot be tested. Move it into a library function and call that.
```

## Words from this lesson

- **package**: a folder with a `Cargo.toml`, holding one or more crates.
- **crate**: what the compiler builds in one go, either a program or a library.
- **crate root**: the file a crate starts from: `src/main.rs` for a binary, `src/lib.rs` for a library.
- **binary crate**: a program you can run, with a `main` function.
- **library crate**: code for other crates to use, with no `main`; at most one per package.
- **thin main**: a `main` that only reads input, calls the library, prints the result and sets the exit code.
