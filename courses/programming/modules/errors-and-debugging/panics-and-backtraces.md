---
id: panics-and-backtraces
title: Panics and backtraces
summary: "Some mistakes only show up while a program runs. Rust then stops the program with a panic, a message that says what went wrong and on which line. This lesson reads panic messages, makes programs panic on purpose and by accident, and follows a backtrace to the call that caused it."
minutes: 30
objectives:
  - Tell a compile error from a run-time error, and say what a panic does
  - Read a panic message to the file, line and reason
  - Run a program with a backtrace and find the calls that led to the panic
  - Fix a panic by deciding what the program should do in that case
sources:
  - title: The Rust Programming Language, Unrecoverable Errors with panic!
    url: https://doc.rust-lang.org/book/ch09-01-unrecoverable-errors-with-panic.html
  - title: Macro std::panic
    url: https://doc.rust-lang.org/std/macro.panic.html
  - title: Module std::backtrace
    url: https://doc.rust-lang.org/std/backtrace/index.html
resources:
  - title: Rust by Example, panic!
    url: https://doc.rust-lang.org/rust-by-example/std/panic.html
    kind: guide
    note: A short example of a function that panics on purpose, and what the program prints.
  - title: The rustc book, Deny-by-default lints
    url: https://doc.rust-lang.org/rustc/lints/listing/deny-by-default.html
    kind: reference
    note: "The lints that turn a panic the compiler can already see, such as dividing by a zero it knows about, into an error."
---

## A program that stops halfway

A weather station's program prints the average rainfall for each day. It builds with no errors and no warnings. You run it, it prints the first day, and then it stops with a message instead of the second:

```rust
fn average(total: u32, count: u32) -> u32 {
    total / count
}

fn report(day: u32, total: u32, count: u32) {
    println!("day {}: average {} mm", day, average(total, count));
}

fn main() {
    report(1, 12, 3);
    report(2, 0, 0);
    report(3, 8, 2);
}
```

```console
$ cargo run
   Compiling rainfall v0.1.0 (/home/learner/lab/errors-and-debugging/rainfall)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
     Running `target/debug/rainfall`
day 1: average 4 mm

thread 'main' (26841) panicked at src/main.rs:2:5:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The compiler could not have stopped this one: the program is fine as written, and the trouble is the values it gets while it runs. **Run time** is the time while a program is running, as opposed to **compile time**, while the compiler builds it. A **run-time error** is a problem that can only be found at run time, such as dividing by a number that turns out to be 0.

## What a panic is

When Rust meets something a program cannot do at run time, it **panics**: it prints a message, cleans up, and ends the program at once. The Rust book: "By default, these panics will print a failure message, unwind, clean up the stack, and quit." To **unwind** is to end each unfinished call in turn, from the newest back to `main`. Day 3 is never reported, because nothing after the panic runs.

That can look harsh, but the other choices are worse. There is no right whole number for 0 divided by 0. A program that made one up and carried on would print an average nobody measured, and every number computed from it would be wrong too. Stopping at the exact line is the safe thing to do. Other languages call a similar event an **exception**, and people often call it a crash; Rust's own way of handling errors a program expects, without stopping, is the subject of [[errors-as-values]].

Read the message line by line:

```text
thread 'main' (26841) panicked at src/main.rs:2:5:   <- who panicked, and where
attempt to divide by zero                            <- why
note: run with `RUST_BACKTRACE=1` ...                <- how to see more
```

- **`thread 'main'`**: a **thread** is one line of work inside a program; your programs have one, called `main`. The number in brackets is an ID the system gave it, and it is different on every run.
- **`panicked at src/main.rs:2:5`**: the file, line and column, as in a compiler error. Line 2 is `total / count`.
- **`attempt to divide by zero`**: the reason.
- **`note:`**: a way to see which calls led here, which the rest of this lesson uses.

A program that panics also ends with a different **exit code**, the number every program hands back to the terminal when it ends: 0 means it finished normally. `echo $?` prints the exit code of the command before it, and `-q` (quiet) asks Cargo to leave out its own lines:

```console
$ cargo run -q
day 1: average 4 mm

thread 'main' (27664) panicked at src/main.rs:2:5:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ echo $?
101
```

101 is the code a Rust program ends with after a panic. Scripts and the checks in this course can tell from it that something went wrong.

## Three ways to panic

**Dividing by zero**, as above. The remainder `%` by zero panics too, with `attempt to calculate the remainder with a divisor of zero`.

**Overflow**: a number too big or too small for its type, as in [[expressions-and-operators]]. A `u8` holds 0 to 255:

```rust
fn main() {
    let mut score: u8 = 0;
    for round in 1..=6 {
        score = score + 50;
        println!("after round {}: {} points", round, score);
    }
}
```

```console
$ cargo run
   Compiling points v0.1.0 (/home/learner/lab/errors-and-debugging/points)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/points`
after round 1: 50 points
after round 2: 100 points
after round 3: 150 points
after round 4: 200 points
after round 5: 250 points

thread 'main' (31278) panicked at src/main.rs:4:17:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Round 6 would make 300. Column 17 of line 4 is the `score + 50`. A **debug build**, the kind `cargo run` makes, checks every sum like this one.

**On purpose, with `panic!`**. Like `println!`, `panic!` is a **macro**: a command whose name ends in `!`, which Rust turns into more code before it compiles your program. It takes the same `{}` placeholders as `println!`, but its message becomes the panic's reason. Use it for a situation that must never happen, so that if it does, the program stops right there:

```rust
fn set_heating(celsius: i32) {
    if celsius > 30 {
        panic!("heating set to {} degrees, but the most is 30", celsius);
    }
    println!("heating set to {} degrees", celsius);
}

fn main() {
    set_heating(21);
    set_heating(45);
    set_heating(19);
}
```

```console
$ cargo run
   Compiling heating v0.1.0 (/home/learner/lab/errors-and-debugging/heating)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/heating`
heating set to 21 degrees

thread 'main' (31178) panicked at src/main.rs:3:9:
heating set to 45 degrees, but the most is 30
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The location is the `panic!` itself, and the reason is your own message. Write it so that someone reading it later knows what happened and with which value.

### The compiler catches what it can see

When the zero is right there in the code, rustc does not wait for run time:

```rust
fn main() {
    let total = 12;
    let count = 0;
    println!("average: {}", total / count);
}
```

```console
$ cargo run
   Compiling divzero v0.1.0 (/home/learner/lab/errors-and-debugging/divzero)
error: this operation will panic at runtime
 --> src/main.rs:4:29
  |
4 |     println!("average: {}", total / count);
  |                             ^^^^^^^^^^^^^ attempt to divide `12_i32` by zero
  |
  = note: `#[deny(unconditional_panic)]` on by default

error: could not compile `divzero` (bin "divzero") due to 1 previous error
```

`deny` means this lint gives an error, not a warning. `12_i32` is 12 written with its type. In the rainfall program the zero arrived as a function's argument, which rustc does not follow, so the program built and panicked when it ran.

## The backtrace

The panic in the rainfall program names line 2, inside `average`. But `average` is called from `report`, and `report` is called three times from `main`. Which call went wrong? The note says how to find out. An **environment variable** is a named setting that a program can read when it starts; writing `NAME=value` in front of a command sets it for that one command:

```console
$ RUST_BACKTRACE=1 cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/rainfall`
day 1: average 4 mm

thread 'main' (27615) panicked at src/main.rs:2:5:
attempt to divide by zero
stack backtrace:
   0: __rustc::rust_begin_unwind
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
   1: core::panicking::panic_fmt
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:80:14
   2: core::panicking::panic_const::panic_const_div_by_zero
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:175:17
   3: rainfall::average
             at ./src/main.rs:2:5
   4: rainfall::report
             at ./src/main.rs:6:44
   5: rainfall::main
             at ./src/main.rs:11:5
   6: <fn() as core::ops::function::FnOnce<()>>::call_once
             at /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/function.rs:250:5
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
```

A **backtrace** is the call stack from [[functions]] at the moment of the panic: "a list of all the functions that have been called to get to this point," in the Rust book's words. Each numbered entry is a **frame**, one function call that had not finished yet, with the file and line it had reached. The newest call is at the top, number 0.

- Frames 0 to 2 are inside the **standard library**, the code that comes with Rust for every program to use, in files under `/rustc/...`. They are the code that runs a panic; you did not write them.
- Frame 3, **`rainfall::average at ./src/main.rs:2:5`**: the first frame from your program. `rainfall` is the name of your package, Cargo's word for a project, so `rainfall::average` is your function `average`. This is where it panicked.
- Frame 4: `average` was called by `report`, at line 6.
- Frame 5: `report` was called by `main`, at **line 11**. Line 11 is `report(2, 0, 0)`, the call with no readings.
- Frame 6 is Rust starting your `main`.

The book gives the rule: "The key to reading the backtrace is to start from the top and read until you see files you wrote. That's the spot where the problem originated." Then read on down to see who called it.

```text
 the backtrace         the call stack it describes

 3: average  line 2    ┌──────────────────────────┐
 4: report   line 6    │ average  total 0 count 0 │  <- panicked
 5: main     line 11   ├──────────────────────────┤
                       │ report   day 2           │
                       ├──────────────────────────┤
                       │ main     at report(2,0,0)│
                       └──────────────────────────┘
```

`RUST_BACKTRACE=full` prints more frames and more detail; `1` is enough for your own programs.

## Fixing a panic

A panic tells you where the program met a case it did not handle. Finding the line is half the job; the other half is a question about the program, not about Rust: what should happen in that case? For the rainfall program, a day with no readings has no average, so the honest output is to say so instead of dividing. For the heating program, the panic is the right behaviour: the bug is in whatever asked for 45 degrees. Deleting the line that panicked is never the fix.

```command
id: backtrace-command
question: Type the command that runs the current Cargo project with a backtrace if it panics.
accept: [RUST_BACKTRACE=1 cargo run]
pattern: '^RUST_BACKTRACE=(1|full) cargo run( -q)?$'
placeholder: RUST_BACKTRACE=…
explain: "The setting goes before the command, with no spaces around `=`, and lasts only for that command."
```

## Check yourself

```quiz
id: compile-or-run
question: "A program builds with no errors, prints two lines, and then stops with `attempt to subtract with overflow`. What kind of error is it?"
options:
  - text: A run-time error, a panic
    correct: true
  - text: A compile error
    why: "The program was built and ran. Compile errors stop the build, so nothing would print."
  - text: A warning
    why: "A warning never stops a running program. This one stopped with a message, a panic."
explain: "The values that caused it only existed while the program ran."
```

```quiz
id: predict-heating
question: "In the heating program above, `main` calls `set_heating` with 21, 45 and 19. Which of its own lines does it print before it stops?"
options:
  - text: "Only `heating set to 21 degrees`"
    correct: true
  - text: "`heating set to 21 degrees` and `heating set to 19 degrees`"
    why: "A panic ends the whole program. The call with 19 never happens."
  - text: None; it panics as it starts
    why: "The program runs line by line. The first call is fine and prints."
explain: "Nothing after a panic runs."
```

```rust
fn main() {
    let mut tickets: u32 = 3;
    for buyer in 1..=5 {
        tickets = tickets - 1;
        println!("buyer {}: {} tickets left", buyer, tickets);
    }
}
```

```quiz
id: predict-tickets
question: "Trace the program above. How many `buyer` lines does it print before it panics?"
options:
  - text: "3, the last one `buyer 3: 0 tickets left`"
    correct: true
  - text: "5, then the loop ends normally"
    why: "Buyer 4 would take `tickets` from 0 to -1, and a `u32` cannot be negative."
  - text: "4, the last one `buyer 4: -1 tickets left`"
    why: "The subtraction panics before the `println!` of buyer 4 can run."
explain: "It prints 2, 1 and 0 tickets left, then panics with `attempt to subtract with overflow` at line 4."
```

```quiz
id: first-own-frame
question: "In a backtrace, frames 0 to 2 are in files under `/rustc/...` and frame 3 is `rainfall::average at ./src/main.rs:2:5`. Where did the panic start in your code?"
options:
  - text: "In `average`, at line 2, frame 3"
    correct: true
  - text: "In frame 0, the first one"
    why: "Frames 0 to 2 are the standard library's code that runs the panic, not yours."
  - text: "In `main`, the last of your frames"
    why: "`main` is where the chain of calls started. The newest of your frames, at the top, is where it went wrong."
explain: "Read from the top until you see a file you wrote. The frames below it are the calls that led there."
```

```quiz
id: which-call
question: "Frame 5 of the rainfall backtrace says `rainfall::main at ./src/main.rs:11:5`. What does line 11 tell you?"
options:
  - text: "Which of the three calls to `report` led to the panic: the one on line 11"
    correct: true
  - text: The line that divided by zero
    why: "The division is in `average`, frame 3, at line 2. Frame 5 is the call in `main` that led there."
  - text: The last line of `main`
    why: "It is the line `main` had reached when the panic happened, not the end of the function."
explain: "Each frame shows the line its function had reached, which for every frame but the top one is a call."
```

```quiz
id: known-zero
question: "`let count = 0;` and then `println!(\"{}\", 12 / count);`. What happens?"
options:
  - text: "It does not build: `this operation will panic at runtime`"
    correct: true
  - text: It builds, and panics when it runs
    why: "The zero is in the code itself, so rustc sees the division can only panic, and refuses."
  - text: "It prints `0`"
    why: "There is no answer to 12 divided by 0. Rust never makes one up."
explain: "A deny-by-default lint, `unconditional_panic`, turns a panic rustc can see into an error."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes the lesson's packages in `~/lab/errors-and-debugging`, `timetable` and `books`, if they are not there yet.

```task
id: past-midnight
title: A train past midnight
goal: |
  `~/lab/errors-and-debugging/timetable` prints how many minutes each train trip takes. Times are minutes after midnight, so 540 is 09:00 and 1380 is 23:00. The second train leaves at 23:00 and arrives at 01:30, and the program panics. Run it with a backtrace to find the function and the call. Then fix the function: when a train arrives at an earlier time than it left, its trip crossed midnight and takes `arrives + 1440 - leaves` minutes (a day has 1440 minutes). The program must print `train 1: 70 minutes`, `train 2: 150 minutes` and `train 3: 45 minutes`, with no warnings, and the function must be right for any trip of less than a day.
hints:
  - "`RUST_BACKTRACE=1 cargo run`, then read down from the top to your first frame. Which function, and which call in `main`?"
  - "`minutes_between` does `arrives - leaves`. For train 2, `arrives` is 90 and `leaves` is 1380."
  - "An `if arrives < leaves { ... } else { ... }` in `minutes_between` handles both kinds of trip."
folder: /home/learner/lab/errors-and-debugging/timetable
setup: |
  @include shared/panics.sh
checks:
  - name: The program prints all three trips
    run: sy-run /home/learner/lab/errors-and-debugging/timetable
    expect: |-
      train 1: 70 minutes
      train 2: 150 minutes
      train 3: 45 minutes
  - name: minutes_between is right for other trips, past midnight or not
    run: |
      @include shared/hidden.sh
      hidden /home/learner/lab/errors-and-debugging/timetable <<'RS'
      #[test]
      fn other_trips() {
          assert_eq!(minutes_between(1430, 10), 20);
          assert_eq!(minutes_between(0, 1439), 1439);
          assert_eq!(minutes_between(600, 600), 0);
          assert_eq!(minutes_between(1200, 1201), 1);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-and-debugging/timetable
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/timetable
  cat > src/main.rs <<'RS'
  // times are minutes after midnight: 540 is 09:00
  fn minutes_between(leaves: u32, arrives: u32) -> u32 {
      if arrives < leaves {
          arrives + 1440 - leaves
      } else {
          arrives - leaves
      }
  }

  fn print_trip(train: u32, leaves: u32, arrives: u32) {
      println!("train {}: {} minutes", train, minutes_between(leaves, arrives));
  }

  fn main() {
      print_trip(1, 540, 610);
      print_trip(2, 1380, 90);
      print_trip(3, 1020, 1065);
  }
  RS
  cargo run
```

```task
id: no-books
title: A month with no books
goal: |
  `~/lab/errors-and-debugging/books` prints the average number of pages per book for each month of a reading log. In month 2 no books were read, and the program panics. Make `report` print `month 2: no books read` for a month with no books, and the average as before for the others, so that the program prints `month 1: 250 pages per book`, `month 2: no books read`, `month 3: 180 pages per book` and `month 4: 300 pages per book`, with no warnings.
hints:
  - "The panic message names the line that divided. Who called it, with which values?"
  - "Decide before you divide: an `if books == 0 { ... } else { ... }` in `report`."
folder: /home/learner/lab/errors-and-debugging/books
setup: |
  @include shared/panics.sh
checks:
  - name: The program reports every month, including the one with no books
    run: sy-run /home/learner/lab/errors-and-debugging/books
    expect: |-
      month 1: 250 pages per book
      month 2: no books read
      month 3: 180 pages per book
      month 4: 300 pages per book
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-and-debugging/books
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/books
  cat > src/main.rs <<'RS'
  fn pages_per_book(pages: u32, books: u32) -> u32 {
      pages / books
  }

  fn report(month: u32, pages: u32, books: u32) {
      if books == 0 {
          println!("month {}: no books read", month);
      } else {
          println!("month {}: {} pages per book", month, pages_per_book(pages, books));
      }
  }

  fn main() {
      report(1, 750, 3);
      report(2, 0, 0);
      report(3, 540, 3);
      report(4, 600, 2);
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Starting at the top of a backtrace.** `0: __rustc::rust_begin_unwind` and `1: core::panicking::panic_fmt` are the standard library running the panic. Read down to the first frame with your package's name and `./src/main.rs`.
- **Fixing the line instead of the case.** For `attempt to divide by zero`, deleting the division or dividing by 1 makes the panic go away and the output wrong. Decide what the program should say when the count is 0, and test for it before dividing.
- **Typing the setting after the command.** `cargo run RUST_BACKTRACE=1` hands `RUST_BACKTRACE=1` to your program as an argument (Cargo prints ``Running `target/debug/rainfall RUST_BACKTRACE=1` ``), and the same `` note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace `` comes back. The setting goes first: `RUST_BACKTRACE=1 cargo run`.
- **Making a type bigger without asking why.** `attempt to add with overflow` on a `u8` score is fixed by `u32` when scores really can pass 255. When the value should never have been that big, the bug is wherever it came from.
- **Reading the thread ID as a line number.** In `thread 'main' (31278) panicked at src/main.rs:4:17:`, the number in brackets changes every run; the location after `at` is the one to read.
```

## Words from this lesson

- **compile time**: while the compiler builds the program.
- **run time**: while the program runs.
- **run-time error**: a problem that only shows up while the program runs, with the values it has then.
- **panic**: Rust stopping a program at once, with a message saying where and why.
- **unwind**: end each unfinished call in turn, newest first, as a panic does.
- **exception**: what many other languages call an error that stops the normal run of a program, much like a panic.
- **macro**: a command whose name ends in `!`, such as `println!` or `panic!`, which Rust turns into more code before compiling.
- **`panic!`**: the macro that makes a program panic on purpose, with your own message.
- **standard library**: the code that comes with Rust for every program to use.
- **thread**: one line of work inside a program; yours have one, called `main`.
- **exit code**: the number a program hands back when it ends: 0 when it finished normally, 101 after a Rust panic.
- **debug build**: the kind of program `cargo run` builds, which checks every sum for overflow.
- **environment variable**: a named setting a program reads when it starts, set for one command by writing `NAME=value` before it.
- **backtrace**: the list of calls that led to a panic, newest first.
- **frame**: one call in a backtrace or a call stack that had not finished, with the line it had reached.
