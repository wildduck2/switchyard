---
id: coverage-and-test-doubles
title: "Coverage and test doubles"
summary: "A function that reads the system clock and prints can only be tested by waiting, and its output can't be checked. This lesson puts the clock and the printing behind traits. A test then passes in a clock stopped at the time it chooses, or one it moves, and a notifier that keeps what it's sent. Then it measures which lines the tests ran: it builds them with `-C instrument-coverage`, merges the profiles with llvm-profdata, and reads llvm-cov's report, its line counts and its HTML. Coverage finds the real clock that no test ran, and stays the same when the checks are deleted and a bug is planted."
minutes: 50
objectives:
  - "Put a dependency such as the clock behind a trait, and pass the code a test double in tests"
  - "Write a stub, a fake and a double that records, with `Cell` or `RefCell` when the trait takes `&self`"
  - "Measure coverage with `-C instrument-coverage`, `llvm-profdata merge`, and `llvm-cov report` and `show`"
  - "Read a coverage report's regions, functions and lines, and say what coverage doesn't measure"
sources:
  - title: The Rust Programming Language, RefCell<T> and the Interior Mutability Pattern
    url: https://doc.rust-lang.org/book/ch15-05-interior-mutability.html
  - title: The rustc book, Instrumentation-based Code Coverage
    url: https://doc.rust-lang.org/rustc/instrument-coverage.html
  - title: The Cargo Book, cargo test
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
resources:
  - title: cargo-llvm-cov
    url: https://github.com/taiki-e/cargo-llvm-cov
    kind: tool
    note: "A Cargo subcommand that runs this lesson's steps in one command: the instrumented build, the tests, the merge and llvm-cov."
  - title: LLVM, llvm-cov
    url: https://llvm.org/docs/CommandGuide/llvm-cov.html
    kind: reference
    note: "Every option of `llvm-cov show`, `report` and `export`, such as `--name`, `--ignore-filename-regex` and `--format=html`."
---

## A test that has to wait

The Rust Book, on a test of code that sends messages: "Mock objects are specific types of test doubles that record what happens during a test so that you can assert that the correct actions took place." A test double takes the place of a type the code uses, in tests. This lesson starts from code that has none: a library that keeps reminders, and sends those that are due.

```console runnable
$ cat src/lib.rs
use std::time::{SystemTime, UNIX_EPOCH};

pub struct Reminder {
    pub text: String,
    /// When it's due, in seconds since the Unix epoch.
    pub due: u64,
}

/// Prints every reminder that's due, and keeps the others.
pub fn send_due(reminders: &mut Vec<Reminder>) {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    reminders.retain(|r| {
        if r.due <= now {
            println!("reminder: {}", r.text);
            false
        } else {
            true
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::thread;
    use std::time::Duration;

    #[test]
    fn sends_a_reminder_when_it_is_due() {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs();
        let mut reminders = vec![Reminder {
            text: "stand up".to_string(),
            due: now + 2,
        }];
        send_due(&mut reminders);
        assert_eq!(reminders.len(), 1);
        thread::sleep(Duration::from_secs(2));
        send_due(&mut reminders);
        assert!(reminders.is_empty());
    }
}
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 2.00s

$ cargo test -q --lib -- --nocapture

running 1 test
reminder: stand up
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 2.01s
```

- `send_due` asks the system for the time, `SystemTime::now()`, in seconds since the Unix epoch, and prints each reminder that's due.
- To see a reminder sent, the test makes one due in 2 seconds, and sleeps: each run took 2 seconds. A test of a reminder for next week would wait a week.
- It checks that the reminder left the list, but not what was sent. The line goes to the terminal, where `--nocapture` shows it, and the test never sees it.

## The clock and the printing behind traits

The library can ask for what it needs instead of reaching for it: a `Clock` that tells the time, and a `Notifier` that sends a message. The real ones are a few lines each, and a program passes them in, `send_due(&mut reminders, &SystemClock, &Stdout)`:

```console runnable
$ cat src/lib.rs
use std::time::{SystemTime, UNIX_EPOCH};

/// Tells the time.
pub trait Clock {
    /// Seconds since the Unix epoch.
    fn now(&self) -> u64;
}

/// Sends a message to the user.
pub trait Notifier {
    fn notify(&self, message: &str);
}

/// The system's clock.
pub struct SystemClock;

impl Clock for SystemClock {
    fn now(&self) -> u64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs()
    }
}

/// Prints each message on stdout.
pub struct Stdout;

impl Notifier for Stdout {
    fn notify(&self, message: &str) {
        println!("{message}");
    }
}

pub struct Reminder {
    pub text: String,
    /// When it's due, in seconds since the Unix epoch.
    pub due: u64,
}

/// Sends every reminder that's due, and keeps the others.
pub fn send_due(reminders: &mut Vec<Reminder>, clock: &impl Clock, notifier: &impl Notifier) {
    let now = clock.now();
    reminders.retain(|r| {
        if r.due <= now {
            notifier.notify(&format!("reminder: {}", r.text));
            false
        } else {
            true
        }
    });
}
$ sed -n '54,99p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    /// A clock stopped at one time.
    struct FixedClock(u64);

    impl Clock for FixedClock {
        fn now(&self) -> u64 {
            self.0
        }
    }

    /// Keeps the messages instead of sending them.
    #[derive(Default)]
    struct Recorder {
        sent: RefCell<Vec<String>>,
    }

    impl Notifier for Recorder {
        fn notify(&self, message: &str) {
            self.sent.borrow_mut().push(message.to_string());
        }
    }

    fn reminder(text: &str, due: u64) -> Reminder {
        Reminder {
            text: text.to_string(),
            due,
        }
    }

    #[test]
    fn sends_the_due_reminders_and_keeps_the_others() {
        let mut reminders = vec![reminder("stand up", 100), reminder("lunch", 200)];
        let recorder = Recorder::default();
        send_due(&mut reminders, &FixedClock(150), &recorder);
        assert_eq!(*recorder.sent.borrow(), ["reminder: stand up"]);
        assert_eq!(reminders.len(), 1);
        assert_eq!(reminders[0].text, "lunch");
    }

    #[test]
    fn a_reminder_is_due_at_its_time() {
        let mut reminders = vec![reminder("stand up", 100)];
$ cargo test -q --lib

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `send_due` takes `&impl Clock` and `&impl Notifier`, any types that implement the traits. The code that decides what's due didn't change.
- `FixedClock` is a stub: it answers with the time the test chose, and does nothing else. The first test is at `150`, between the two reminders, and the second at `100`, the second the reminder is due.
- `Recorder` is the Book's mock object. It records the messages, and the tests check them, their text too.
- `notify` takes `&self`: to the code that uses it, sending doesn't change the notifier. To push to its list through `&self`, `Recorder` keeps the list in a `RefCell`. [[smart-pointers]] shows why, and the panic when two borrows overlap.
- The tests ran in `0.00s`.

## A clock the test moves

A test of time passing doesn't have to wait either. `ManualClock` keeps its time in a `Cell`, and `advance` moves it:

```console runnable
$ sed -n '68,81p' src/lib.rs
    /// A clock that moves only when the test moves it.
    struct ManualClock(Cell<u64>);

    impl ManualClock {
        fn advance(&self, seconds: u64) {
            self.0.set(self.0.get() + seconds);
        }
    }

    impl Clock for ManualClock {
        fn now(&self) -> u64 {
            self.0.get()
        }
    }
$ sed -n '121,132p' src/lib.rs
    fn a_reminder_waits_for_its_time() {
        let clock = ManualClock(Cell::new(1000));
        let mut reminders = vec![reminder("stand up", 1002)];
        let recorder = Recorder::default();
        send_due(&mut reminders, &clock, &recorder);
        assert!(recorder.sent.borrow().is_empty());
        clock.advance(2);
        send_due(&mut reminders, &clock, &recorder);
        assert_eq!(*recorder.sent.borrow(), ["reminder: stand up"]);
        assert!(reminders.is_empty());
    }
}
$ cargo test -q --lib

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- The test sends at `1000`, when nothing's due, moves the clock 2 seconds, and sends again: the reminder goes. That's the first test of the lesson, with no sleep.
- `ManualClock` is a fake: a working clock, simpler than the real one, that the test drives. A stub answers, a recording double such as `Recorder` remembers, and a fake works.

## Where a double belongs

- At the edges of the program: the time, random numbers, the network, other programs, and files where a temporary directory won't do. Code of your own that's fast and gives the same answer each time needs no double. Test it as it is.
- Keep the real implementations thin, as `SystemClock` and `Stdout` are, with nothing in them to get wrong. Coverage, below, finds them untested. Tests that run the whole program, as in the last lesson, run them.
- A double keeps the trait's promises. `Clock::now` says seconds since the Unix epoch: a fake that counted milliseconds would let the tests pass and the program send reminders at the wrong time.
- `&impl Clock` is generic. The compiler makes a copy of `send_due` for each clock and notifier type it's called with, [[generics-and-traits]]. `&dyn Clock` works as well, with one copy that calls through a vtable, [[trait-objects-and-advanced-traits]]. A struct that keeps its clock takes it as a type parameter, `struct Scheduler<C: Clock>`, or as a `Box<dyn Clock>`.

## The coverage tools

Coverage counts which code the tests ran. rustc counts it, with the flag `-C instrument-coverage`; the rustc book: "When running a coverage-instrumented program, the counter values are written to a profraw file at program termination." LLVM's tools read the counts. They come in the rustup component llvm-tools, which the rustc book calls by its older name, `llvm-tools-preview`:

```console runnable
$ rustup component add llvm-tools-preview
info: component llvm-tools is up to date
$ rustup component list --installed | grep llvm
llvm-tools-aarch64-unknown-linux-gnu
$ tools=$(rustc --print sysroot)/lib/rustlib/$(rustc --print host-tuple)/bin
$ ls $tools
gcc-ld
llc
llvm-ar
llvm-as
llvm-cov
llvm-dis
llvm-link
llvm-nm
llvm-objcopy
llvm-objdump
llvm-profdata
llvm-readobj
llvm-size
llvm-strip
opt
rust-lld
rust-objcopy
wasm-component-ld
```

- `rustup component add` installs the component, or says it's up to date. The older name gets the same component.
- The tools aren't on the `PATH`. They're in the toolchain, under `lib/rustlib/<target>/bin`: `rustc --print sysroot` prints the toolchain's folder, and `rustc --print host-tuple` the target, `aarch64-unknown-linux-gnu` here. The lesson keeps the path in `tools`.
- The rustc book warns that which tools there are, and their options, aren't covered by Rust's stability guarantees.

## Tests with counters

```console runnable
$ RUSTFLAGS="-C instrument-coverage" cargo test --tests
   Compiling reminders v0.1.0 (/home/learner/lab/reminders)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running unittests src/lib.rs (target/debug/deps/reminders-779f358ebf291740)

running 3 tests
test tests::a_reminder_waits_for_its_time ... ok
test tests::a_reminder_is_due_at_its_time ... ok
test tests::sends_the_due_reminders_and_keeps_the_others ... ok

test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ ls
Cargo.lock
Cargo.toml
default_5037648459405426788_0_232251.profraw
src
target
```

- `RUSTFLAGS` adds flags to every `rustc` that Cargo runs. `--tests` runs the unit and integration tests, and leaves out the doc tests: "The previous examples run cargo test with --tests, which excludes doc tests." Their coverage takes nightly Rust's `-Z unstable-options`.
- The test binary is the path after `Running`, `target/debug/deps/reminders-779f358ebf291740`. llvm-cov needs it.
- The run left a `default_…profraw` file in the package: "You should have one or more .profraw files now, one for each test binary." `LLVM_PROFILE_FILE` gives the files another name. The rustc book says to keep `%m` and `%p` in it, the binary's signature and the process ID, so that two test binaries don't write the same file.

The tests built without the flag are still there:

```console runnable
$ cargo test --lib
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/lib.rs (target/debug/deps/reminders-daaec7bffa84377e)

running 3 tests
test tests::a_reminder_is_due_at_its_time ... ok
test tests::a_reminder_waits_for_its_time ... ok
test tests::sends_the_due_reminders_and_keeps_the_others ... ok

test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- Without `RUSTFLAGS`, Cargo ran the build it had, `reminders-daaec7bffa84377e`, and compiled nothing. The instrumented build is another binary beside it, so switching between the two recompiles nothing.

## The report

```console runnable
$ $tools/llvm-profdata merge -sparse default_*.profraw -o reminders.profdata
$ $tools/llvm-cov report --instr-profile=reminders.profdata --object target/debug/deps/reminders-779f358ebf291740
Filename                                   Regions    Missed Regions     Cover   Functions  Missed Functions  Executed       Lines      Missed Lines     Cover    Branches   Missed Branches     Cover
------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
/home/learner/lab/reminders/src/lib.rs         107                 8    92.52%          12                 2    83.33%          62                 9    85.48%           0                 0         -
------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
TOTAL                                          107                 8    92.52%          12                 2    83.33%          62                 9    85.48%           0                 0         -
```

- `llvm-profdata merge -sparse` adds up the counts of every profile it's given, here one, into `reminders.profdata`.
- `llvm-cov report` reads the counts, and the binary, which holds the map from each counter to the source code. It sums up each file.
- Lines: "Only executable lines within function bodies are considered to be code lines." 9 of the 62 never ran: `85.48%`.
- Functions: 2 of 12 never ran. The tests and the doubles are functions too. `-C instrument-coverage` "instruments all functions, including unused functions and unused generics", so a function no test calls is counted as missed, not left out.
- Regions: pieces of code with a counter each, smaller than a line where a line has a condition. 8 of 107 never ran. "Of these four statistics, function coverage is usually the least granular while region coverage is the most granular."
- Branches: none. Counting each side of a condition takes `-Z coverage-options`, an unstable option of nightly Rust.
- In a package with dependencies, their code is in the report too. `--ignore-filename-regex='/.cargo/registry'` leaves it out.

## The lines that never ran

```console runnable
$ $tools/llvm-cov show --instr-profile=reminders.profdata --object target/debug/deps/reminders-779f358ebf291740 --show-line-counts --show-instantiations=false --sources src/lib.rs
   17|       |impl Clock for SystemClock {
   18|      0|    fn now(&self) -> u64 {
   19|      0|        SystemTime::now()
   20|      0|            .duration_since(UNIX_EPOCH)
   21|      0|            .unwrap()
   22|      0|            .as_secs()
   23|      0|    }
   24|       |}
   25|       |
   26|       |/// Prints each message on stdout.
   27|       |pub struct Stdout;
   28|       |
   29|       |impl Notifier for Stdout {
   30|      0|    fn notify(&self, message: &str) {
   31|      0|        println!("{message}");
   32|      0|    }
   33|       |}
   34|       |
   35|       |pub struct Reminder {
   36|       |    pub text: String,
   37|       |    /// When it's due, in seconds since the Unix epoch.
   38|       |    pub due: u64,
   39|       |}
   40|       |
   41|       |/// Sends every reminder that's due, and keeps the others.
   42|      4|pub fn send_due(reminders: &mut Vec<Reminder>, clock: &impl Clock, notifier: &impl Notifier) {
   43|      4|    let now = clock.now();
   44|      5|    reminders.retain(|r| {
   45|      5|        if r.due <= now {
   46|      3|            notifier.notify(&format!("reminder: {}", r.text));
   47|      3|            false
   48|       |        } else {
   49|      2|            true
   50|       |        }
   51|      5|    });
   52|      4|}
```

- `llvm-cov show` prints the source with the number of times each line ran. `--sources src/lib.rs` picks the file, and the numbers on the left are its line numbers.
- `0`: `SystemClock::now` and `Stdout::notify`, the 9 lines. Every test used a double.
- `send_due` ran 4 times, and its closure 5, once for each reminder in a list. Line 46 ran 3 times and line 49 twice: each side of the `if` ran.
- Without `--show-instantiations=false`, `show` adds each copy of the generic `send_due`, one for `FixedClock` and one for `ManualClock`, under their mangled names.

The same view, as web pages:

```console runnable
$ $tools/llvm-cov show --instr-profile=reminders.profdata --object target/debug/deps/reminders-779f358ebf291740 --format=html --output-dir=target/coverage
$ ls target/coverage
control.js
coverage
index.html
style.css
```

- `--format=html` writes `index.html`, a table of the files that links to a page for each, under `coverage`. Open it in a browser.

## A test for the real clock

```console runnable
$ sed -n '134,137p' src/lib.rs
    fn the_system_clock_is_after_2025() {
        // 2025-01-01, in seconds since the Unix epoch
        assert!(SystemClock.now() > 1_735_689_600);
    }
$ rm default_*.profraw reminders.profdata
$ RUSTFLAGS="-C instrument-coverage" cargo test --tests -q

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ $tools/llvm-profdata merge -sparse default_*.profraw -o reminders.profdata
$ $tools/llvm-cov report --instr-profile=reminders.profdata --object target/debug/deps/reminders-779f358ebf291740
Filename                                   Regions    Missed Regions     Cover   Functions  Missed Functions  Executed       Lines      Missed Lines     Cover    Branches   Missed Branches     Cover
------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
/home/learner/lab/reminders/src/lib.rs         111                 3    97.30%          13                 1    92.31%          65                 3    95.38%           0                 0         -
------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
TOTAL                                          111                 3    97.30%          13                 1    92.31%          65                 3    95.38%           0                 0         -
```

- It can't check the time, which changes, but a clock that counted from the wrong date, or always said 0, fails it.
- `rm` first: `llvm-profdata merge` merges every file the glob matches, those of the last run too.
- The test binary kept its path. 3 lines never ran now, of 65, all in `Stdout::notify`: 1 function and 3 regions.
- 100% isn't the aim. Those three lines print, and running the program checks them.

## What coverage doesn't measure

A bug: `<` for `<=`, so a reminder goes out a second after its time. And every `assert` of the tests deleted, but for the system clock's:

```console runnable
$ sed -n '45,45p' src/lib.rs
        if r.due < now {
$ sed -n '103,107p' src/lib.rs
    fn sends_the_due_reminders_and_keeps_the_others() {
        let mut reminders = vec![reminder("stand up", 100), reminder("lunch", 200)];
        let recorder = Recorder::default();
        send_due(&mut reminders, &FixedClock(150), &recorder);
    }
$ sed -n '110,114p' src/lib.rs
    fn a_reminder_is_due_at_its_time() {
        let mut reminders = vec![reminder("stand up", 100)];
        let recorder = Recorder::default();
        send_due(&mut reminders, &FixedClock(100), &recorder);
    }
$ RUSTFLAGS="-C instrument-coverage" cargo test --tests -q

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ $tools/llvm-profdata merge -sparse default_*.profraw -o reminders.profdata
$ $tools/llvm-cov report --instr-profile=reminders.profdata --object target/debug/deps/reminders-779f358ebf291740
Filename                                   Regions    Missed Regions     Cover   Functions  Missed Functions  Executed       Lines      Missed Lines     Cover    Branches   Missed Branches     Cover
------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
/home/learner/lab/reminders/src/lib.rs          95                 3    96.84%          13                 1    92.31%          58                 3    94.83%           0                 0         -
------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
TOTAL                                           95                 3    96.84%          13                 1    92.31%          58                 3    94.83%           0                 0         -
```

- The tests pass: they check nothing.
- The report has the same 3 missed lines. It counts 58 lines, not 65, because the 7 lines of `assert`s are gone.
- Coverage counts what ran, not what was checked. A line that ran in a test with no `assert` counts as much as one that ten `assert`s check. Use coverage to find code that no test reaches, such as the clock and the printing here, and judge the tests by the bugs they catch.

## Check yourself

```quiz
id: stub
question: "`FixedClock` answers `now` with a time the test set, and does nothing else. What kind of test double is it?"
options:
  - text: "A stub"
    correct: true
  - text: "A double that records"
    why: "That keeps what it's given, for the test to check, as `Recorder` keeps the messages. `FixedClock` is given nothing."
  - text: "A fake"
    why: "A fake works, as `ManualClock` does: its time moves when the test advances it."
explain: "The three kinds can be mixed in one double, but each one's purpose is clear: answer, remember, or work."
```

```quiz
id: refcell-recorder
question: "Why does `Recorder` keep its messages in a `RefCell<Vec<String>>`, not a `Vec<String>`?"
options:
  - text: "`notify` takes `&self`, and pushing to a `Vec` takes `&mut`"
    correct: true
  - text: "So that the tests can share it between threads"
    why: "A `RefCell` can't be shared between threads at all: it isn't `Sync`."
  - text: "A struct in a test can't have a `Vec` field"
    why: "It can. The field just can't be changed through `&self`, which is all `notify` has."
explain: "`Cell` does the same for a `Copy` value, such as `ManualClock`'s time."
```

```quiz
id: tests-flag
question: "What does `--tests` do in `RUSTFLAGS=\"-C instrument-coverage\" cargo test --tests`?"
options:
  - text: "It runs the unit and integration tests, and leaves out the doc tests, whose coverage takes nightly Rust"
    correct: true
  - text: "It builds the tests with coverage"
    why: "`RUSTFLAGS` does that, for every crate Cargo builds."
  - text: "It runs only the integration tests in `tests/`"
    why: "The run above has only unit tests, and ran them. `--test NAME` picks one integration test."
explain: "Each test binary that runs writes a profraw file. Doc tests are built by rustdoc, which takes its flags from `RUSTDOCFLAGS`."
```

```quiz
id: zero-count
question: "`llvm-cov show` prints `0` beside a line. What does that say?"
options:
  - text: "No test ran it"
    correct: true
  - text: "No test checked it"
    why: "Coverage can't tell: the tests with their `assert`s deleted ran the same lines."
  - text: "It isn't code"
    why: "Lines that aren't code, such as a comment or a struct's fields, have no count: the column is empty."
explain: "Each count is how many times the line ran, in all the tests together."
```

```quiz
id: full-coverage-means
question: "Every line of a function ran in the tests. What does that show?"
options:
  - text: "That no line of it was left out by every test, and nothing about what the tests check"
    correct: true
  - text: "That the function has no bugs"
    why: "With the comparison wrong and no `assert`s, the tests passed, with the same coverage."
  - text: "That every side of every condition was taken"
    why: "Lines are coarser than that. Regions are finer, and counting each side of a condition takes nightly's `-Z coverage-options`."
explain: "Coverage finds what isn't tested. Whether the tests are good is the bugs they catch."
```

```quiz
id: a-double-keeps-the-promise
question: "`Clock::now` is documented as seconds since the Unix epoch. A fake returns milliseconds. What goes wrong?"
options:
  - text: "The tests pass and the program sends its reminders at the wrong time: a double has to keep the trait's promises, because that is all the code under test knows"
    correct: true
  - text: "The fake will not compile, since the unit is part of the type"
    correct: false
  - text: "Nothing, as long as every test uses the same fake"
    correct: false
  - text: "The real implementation catches it, because both are tested together"
    correct: false
explain: "A double is a second implementation of a promise written down in prose. Everything the tests prove is relative to it, which is why the units, the ranges and the error cases have to match the real one."
```

```command
id: run-instrumented
question: "Run the unit and integration tests with coverage counters."
accept: ['RUSTFLAGS="-C instrument-coverage" cargo test --tests']
pattern: '^RUSTFLAGS=("-C instrument-coverage"|''-C instrument-coverage'') cargo test( -q)? --tests( -q)?$'
placeholder: RUSTFLAGS=… cargo test …
```

```command
id: merge-profiles
question: "Merge the profiles `default_*.profraw` into `app.profdata`, with the llvm-profdata in `$tools`."
accept: ['$tools/llvm-profdata merge -sparse default_*.profraw -o app.profdata']
pattern: '^\$tools/llvm-profdata merge (-sparse )?default_\*\.profraw -o app\.profdata$'
placeholder: $tools/llvm-profdata …
```

## Practice

```task
id: clock-seam
title: A clock the tests control
goal: |
  `~/lab/crates/trial` has `days_left(started)`: the days left in a 14-day trial that started at `started`, in seconds since the Unix epoch. It reads the system clock, so its one test checks the first day, and a test of any other day would have to wait for it.

  Put the clock behind a trait, and test the days with a clock of the tests' own:

  - `pub trait Clock`, with `fn now(&self) -> u64`, the seconds since the Unix epoch
  - `pub struct SystemClock;`, which implements `Clock` with the system's clock
  - `pub fn days_left(started: u64, clock: &impl Clock) -> u64`, or with `&dyn Clock`, which reads the time from `clock`
  - tests in `mod tests`, none of them sleeping, of: 14 days on the first day, until a whole day has passed; 1 on the last day, 13 days after the start; 0 once 14 days have passed, and long after; and 14 when the start is in the future, as when the system's clock is wrong

  `days_left` still returns what it did. The tests pass, and fail if `days_left` gets the days wrong, or reads the system clock instead of `clock`.
hints:
  - "The trait and `SystemClock` are the lesson's, with the starter's `SystemTime::now()…as_secs()` moved into `now`. `days_left` calls `clock.now()` instead."
  - "`struct FixedClock(u64);`, with `impl Clock for FixedClock` returning `self.0`, is a clock stopped where the test puts it: `days_left(START, &FixedClock(START + 13 * DAY))`."
  - "`saturating_sub` stops at 0 instead of overflowing. `now - started`, with a start in the future, panics in a test."
folder: /home/learner/lab/crates/trial
setup: |
  @include shared/coverage-and-test-doubles.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/trial || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|left:|right:|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: days_left, Clock and SystemClock are as the task says
    run: |
      cd /home/learner/lab/crates/trial || exit 1
      w=/var/cache/sy-grade/testing-trial-api
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      mkdir -p tests && cat > tests/sy_grade.rs <<'RS'
      use std::time::{SystemTime, UNIX_EPOCH};
      use trial::{Clock, SystemClock, days_left};

      struct At(u64);

      impl Clock for At {
          fn now(&self) -> u64 {
              self.0
          }
      }

      const DAY: u64 = 86_400;

      #[test]
      fn days() {
          let start = 1_900_000_000;
          assert_eq!(days_left(start, &At(start)), 14, "on the first day");
          assert_eq!(days_left(start, &At(start + DAY - 1)), 14, "a second before a day has passed");
          assert_eq!(days_left(start, &At(start + 13 * DAY)), 1, "13 days after the start");
          assert_eq!(days_left(start, &At(start + 14 * DAY)), 0, "14 days after the start");
          assert_eq!(days_left(start, &At(start + 1000 * DAY)), 0, "1000 days after the start");
          assert_eq!(days_left(start, &At(start - 5 * DAY)), 14, "5 days before the start");
      }

      #[test]
      fn system_clock() {
          let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs();
          let told = SystemClock.now();
          assert!(told.abs_diff(now) <= 5, "SystemClock.now() is {told}, and the system's clock says {now}");
      }
      RS
      if out=$(CARGO_TARGET_DIR=$w/target cargo test --offline -q --test sy_grade 2>&1); then echo ok
      else printf '%s\n' "$out" | grep -E '^error|^ *--> |assertion|left:|right:|SystemClock.now\(\) is' | head -12; fi
    expect: ok
    timeout: 300
  - name: no test sleeps
    run: |
      cd /home/learner/lab/crates/trial || exit 1
      if grep -n -E 'sleep' src/*.rs tests/*.rs 2>/dev/null; then echo "A test waits: give it a clock instead"; else echo ok; fi
    expect: ok
  - name: the tests catch each bug
    run: |
      cd /home/learner/lab/crates/trial || exit 1
      w=/var/cache/sy-grade/testing-trial
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      grep -q -E '^pub fn days_left[(<]' $w/lib.rs || { echo "src/lib.rs has no pub fn days_left"; exit 0; }
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the code as it is"; exit 0; }
      plant() {
        printf 'pub fn days_left(started: u64, clock: &(impl Clock + ?Sized)) -> u64 {\n    %s\n}\n' "$1" > $w/bug.rs
        awk -v f="$w/bug.rs" '/^pub fn days_left[(<]/ { while ((getline l < f) > 0) print l; skip = 1; next } skip && /^}/ { skip = 0; next } !skip' $w/lib.rs > src/lib.rs
      }
      missed=0
      while read -r bug && read -r body; do
        plant "$body"
        if t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      days_left reads the system clock, not the clock it's given
      let _ = clock; let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs(); 14u64.saturating_sub(now.saturating_sub(started) / 86_400)
      the first day has 13 days left
      13u64.saturating_sub(clock.now().saturating_sub(started) / 86_400)
      the days are counted in hours
      14u64.saturating_sub(clock.now().saturating_sub(started) / 3_600)
      a trial that has ended has 1 day left
      14u64.saturating_sub(clock.now().saturating_sub(started) / 86_400).max(1)
      a start in the future overflows
      14u64.saturating_sub((clock.now() - started) / 86_400)
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/trial
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/trial
  cat > src/lib.rs <<'RS'
  use std::time::{SystemTime, UNIX_EPOCH};

  /// Seconds in a day.
  const DAY: u64 = 24 * 60 * 60;

  /// How long a trial lasts, in days.
  pub const TRIAL_DAYS: u64 = 14;

  /// Tells the time.
  pub trait Clock {
      /// Seconds since the Unix epoch.
      fn now(&self) -> u64;
  }

  /// The system's clock.
  pub struct SystemClock;

  impl Clock for SystemClock {
      fn now(&self) -> u64 {
          SystemTime::now()
              .duration_since(UNIX_EPOCH)
              .unwrap()
              .as_secs()
      }
  }

  /// Days left in a trial that started at `started`, in seconds since the Unix epoch: 14 on the
  /// day it starts, and 0 once it has ended.
  pub fn days_left(started: u64, clock: &impl Clock) -> u64 {
      let days = clock.now().saturating_sub(started) / DAY;
      TRIAL_DAYS.saturating_sub(days)
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      /// A clock stopped at one time.
      struct FixedClock(u64);

      impl Clock for FixedClock {
          fn now(&self) -> u64 {
              self.0
          }
      }

      /// 2027-01-15, in seconds since the Unix epoch.
      const START: u64 = 1_800_000_000;

      #[test]
      fn fourteen_days_on_the_first_day() {
          assert_eq!(days_left(START, &FixedClock(START)), 14);
          assert_eq!(days_left(START, &FixedClock(START + DAY - 1)), 14);
      }

      #[test]
      fn one_day_on_the_last_day() {
          assert_eq!(days_left(START, &FixedClock(START + 13 * DAY)), 1);
      }

      #[test]
      fn none_once_it_has_ended() {
          assert_eq!(days_left(START, &FixedClock(START + 14 * DAY)), 0);
          assert_eq!(days_left(START, &FixedClock(START + 400 * DAY)), 0);
      }

      #[test]
      fn a_start_in_the_future_has_all_the_days() {
          assert_eq!(days_left(START, &FixedClock(START - DAY)), 14);
      }
  }
  RS
  cargo test -q
```

```task
id: recording-notifier
title: A notifier that records
goal: |
  `~/lab/crates/budget` watches spending against a limit. `Budget::new(limit, &notifier)` makes one, and `spend(amount)` adds to what's spent. It sends a message through the `Notifier` trait when the spending reaches 80% of the limit, and when it goes over the limit. Don't change the code. Write tests in `src/lib.rs`, in `mod tests`, with a notifier of your own that keeps the messages it's sent, so that each test checks them:

  - nothing is sent while the spending stays under 80% of the limit
  - reaching 80% sends `80% of the budget spent: SPENT of LIMIT`, once: spending more, up to the limit, sends nothing else
  - going over the limit sends `over budget: SPENT of LIMIT`, once, and spending exactly the limit isn't over it
  - a spend that goes from under 80% to over the limit sends only `over budget: …`

  The tests pass, and fail if any of these bugs were in `spend`:

  - no warning when the spending is exactly 80% of the limit
  - the 80% warning sent again with each spend after it
  - `over budget` with the amount of the last spend instead of all that's spent
  - `over budget` when the spending is exactly the limit
  - both warnings sent by a spend that crosses both
hints:
  - "`notify` takes `&self`, so the notifier can't push to a `Vec` field. A `RefCell<Vec<String>>` can: `self.sent.borrow_mut().push(message.to_string())`."
  - "`#[derive(Default)]` on the notifier makes an empty one with `Recorder::default()`. Pass it to `Budget::new(100, &recorder)`, spend, then check `*recorder.sent.borrow()`."
  - "`assert_eq!(*recorder.sent.borrow(), [\"over budget: 105 of 100\"])` checks all the messages, in order: a `Vec<String>` compares with an array of `&str`."
folder: /home/learner/lab/crates/budget
setup: |
  @include shared/coverage-and-test-doubles.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/budget || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|left:|right:|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: the tests have a notifier of their own
    run: |
      cd /home/learner/lab/crates/budget || exit 1
      if sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs | grep -q -E 'impl(<[^>]*>)? *Notifier for'; then echo ok; else echo "mod tests has no type that implements Notifier"; fi
    expect: ok
  - name: the tests catch each bug
    run: |
      cd /home/learner/lab/crates/budget || exit 1
      w=/var/cache/sy-grade/testing-budget
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the code as it is"; exit 0; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "spend has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      there's no warning at exactly 80% of the limit
      s/self.spent >= warn_at/self.spent > warn_at/
      the 80% warning is sent again with each spend after it
      s/} else if before < warn_at && self.spent >= warn_at {/} else if self.spent >= warn_at {/
      over budget has the amount of the last spend
      s/"over budget: {} of {}", self.spent/"over budget: {} of {}", amount/
      spending exactly the limit is over budget
      s/self.spent > self.limit/self.spent >= self.limit/
      a spend that crosses both sends both warnings
      s/} else if before < warn_at/}\n        if before < warn_at/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/budget
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/budget
  cat > src/lib.rs <<'RS'
  /// Sends a message to whoever watches the budget.
  pub trait Notifier {
      fn notify(&self, message: &str);
  }

  /// Spending against a limit, with a warning at 80% of it and another past it.
  pub struct Budget<'a, N: Notifier> {
      limit: u32,
      spent: u32,
      notifier: &'a N,
  }

  impl<'a, N: Notifier> Budget<'a, N> {
      pub fn new(limit: u32, notifier: &'a N) -> Budget<'a, N> {
          Budget {
              limit,
              spent: 0,
              notifier,
          }
      }

      /// Adds `amount` to what's spent, and sends a warning when the spending reaches 80% of the
      /// limit, or goes over it.
      pub fn spend(&mut self, amount: u32) {
          let before = self.spent;
          self.spent += amount;
          let warn_at = self.limit * 4 / 5;
          if before <= self.limit && self.spent > self.limit {
              let message = format!("over budget: {} of {}", self.spent, self.limit);
              self.notifier.notify(&message);
          } else if before < warn_at && self.spent >= warn_at {
              let message = format!("80% of the budget spent: {} of {}", self.spent, self.limit);
              self.notifier.notify(&message);
          }
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use std::cell::RefCell;

      /// Keeps the messages instead of sending them.
      #[derive(Default)]
      struct Recorder {
          sent: RefCell<Vec<String>>,
      }

      impl Notifier for Recorder {
          fn notify(&self, message: &str) {
              self.sent.borrow_mut().push(message.to_string());
          }
      }

      #[test]
      fn nothing_below_80_percent() {
          let recorder = Recorder::default();
          let mut budget = Budget::new(100, &recorder);
          budget.spend(50);
          budget.spend(29);
          assert!(recorder.sent.borrow().is_empty());
      }

      #[test]
      fn warns_once_at_80_percent() {
          let recorder = Recorder::default();
          let mut budget = Budget::new(100, &recorder);
          budget.spend(80);
          budget.spend(10);
          assert_eq!(
              *recorder.sent.borrow(),
              ["80% of the budget spent: 80 of 100"]
          );
      }

      #[test]
      fn warns_once_over_the_limit() {
          let recorder = Recorder::default();
          let mut budget = Budget::new(100, &recorder);
          budget.spend(80);
          budget.spend(20);
          budget.spend(5);
          budget.spend(5);
          assert_eq!(
              *recorder.sent.borrow(),
              [
                  "80% of the budget spent: 80 of 100",
                  "over budget: 105 of 100"
              ]
          );
      }

      #[test]
      fn only_over_budget_when_one_spend_crosses_both() {
          let recorder = Recorder::default();
          let mut budget = Budget::new(100, &recorder);
          budget.spend(10);
          budget.spend(120);
          assert_eq!(*recorder.sent.borrow(), ["over budget: 130 of 100"]);
      }
  }
  RS
  cargo test -q
```

```task
id: full-coverage
title: Every line run
goal: |
  `~/lab/crates/shipping` has `shipping_cost(weight_grams, express)`, the cost of sending a parcel, and two tests. Don't change `shipping_cost`. Measure what the tests run, and add tests to `mod tests` until every line of `src/lib.rs` runs:

  - run the tests with `-C instrument-coverage`, merge the profiles, and read `llvm-cov report` and `show` to find the lines no test runs
  - add tests that run them, and check what `shipping_cost` returns there, the error messages too
  - save what `llvm-cov report` prints for your tests in `coverage.txt`, in the package folder: its `TOTAL` line has 0 missed lines

  The tests pass, and fail if `shipping_cost` returned `Ok(0)` for a parcel of 0 g or one over 30 kg, or if a parcel over 2 kg cost 1100 instead of 1200.
hints:
  - "The lesson's steps: `RUSTFLAGS=\"-C instrument-coverage\" cargo test --tests`, then `$tools/llvm-profdata merge -sparse default_*.profraw -o shipping.profdata`, then `$tools/llvm-cov report --instr-profile=shipping.profdata --object` and the test binary's path, from the `Running` line."
  - "`tools=$(rustc --print sysroot)/lib/rustlib/$(rustc --print host-tuple)/bin` finds the tools. `llvm-cov show` with `--show-line-counts --sources src/lib.rs` marks the lines that never ran with `0`."
  - "Delete `default_*.profraw` before each run, so the merge counts only the last one. `> coverage.txt` after the report command saves it."
folder: /home/learner/lab/crates/shipping
setup: |
  @include shared/coverage-and-test-doubles.sh
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/crates/shipping || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|left:|right:|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: every line of src/lib.rs runs in the tests
    run: |
      cd /home/learner/lab/crates/shipping || exit 1
      w=/var/cache/sy-grade/testing-shipping-cov
      rm -rf $w/prof && mkdir -p $w/copy $w/prof && rsync -rlpD --checksum --delete --exclude /target --exclude '*.profraw' --exclude '*.profdata' ./ $w/copy/ && cd $w/copy || exit 1
      export RUSTFLAGS="-C instrument-coverage" CARGO_TARGET_DIR=$w/target LLVM_PROFILE_FILE="$w/prof/%m_%p.profraw"
      cargo test --tests --offline -q >/dev/null 2>&1 || { echo "The tests fail"; exit 0; }
      objs=$(cargo test --tests --offline --no-run --message-format=json 2>/dev/null | jq -r 'select(.profile.test == true) | .executable // empty' | sed 's/^/--object=/')
      tools=$(rustc --print sysroot)/lib/rustlib/$(rustc --print host-tuple)/bin
      $tools/llvm-profdata merge -sparse $w/prof/*.profraw -o $w/all.profdata
      $tools/llvm-cov report --instr-profile=$w/all.profdata $objs > $w/report.txt 2>&1
      missed=$(awk '$1 ~ /\/src\/lib\.rs$/ { print $9 }' $w/report.txt)
      if [ -z "$missed" ]; then echo "llvm-cov has no line for src/lib.rs:"; head -5 $w/report.txt
      elif [ "$missed" = 0 ]; then echo ok
      else echo "$missed lines of src/lib.rs run in no test"; fi
    expect: ok
    timeout: 300
  - name: coverage.txt is llvm-cov's report, with no missed lines
    run: |
      cd /home/learner/lab/crates/shipping || exit 1
      if [ ! -s coverage.txt ]; then echo "There's no coverage.txt in ~/lab/crates/shipping"
      elif ! grep -q '^TOTAL ' coverage.txt; then echo "coverage.txt has no TOTAL line: save what llvm-cov report prints"
      elif [ "$(awk '$1 == "TOTAL" { print $9 }' coverage.txt)" != 0 ]; then echo "coverage.txt counts missed lines:"; grep '^TOTAL ' coverage.txt
      else echo ok; fi
    expect: ok
  - name: the tests catch each bug
    run: |
      cd /home/learner/lab/crates/shipping || exit 1
      w=/var/cache/sy-grade/testing-shipping
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target --exclude '*.profraw' --exclude '*.profdata' ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the code as it is"; exit 0; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "shipping_cost has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      a parcel of 0 g costs 0
      s/return Err("a parcel weighs something".to_string());/return Ok(0);/
      a parcel over 30 kg costs 0
      s/return Err(format!("{weight_grams} g is over the 30 kg limit"));/return Ok(0);/
      a parcel over 2 kg costs 1100
      s/_ => 1_200,/_ => 1_100,/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shipping
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/shipping
  cat > src/lib.rs <<'RS'
  /// The cost of shipping a parcel, in cents, or why it can't be shipped.
  pub fn shipping_cost(weight_grams: u32, express: bool) -> Result<u32, String> {
      if weight_grams == 0 {
          return Err("a parcel weighs something".to_string());
      }
      if weight_grams > 30_000 {
          return Err(format!("{weight_grams} g is over the 30 kg limit"));
      }
      let base = match weight_grams {
          1..=500 => 450,
          501..=2_000 => 700,
          _ => 1_200,
      };
      Ok(if express { base * 2 } else { base })
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn a_small_parcel() {
          assert_eq!(shipping_cost(500, false), Ok(450));
      }

      #[test]
      fn a_medium_parcel_by_express() {
          assert_eq!(shipping_cost(1_000, true), Ok(1_400));
      }

      #[test]
      fn a_heavy_parcel() {
          assert_eq!(shipping_cost(30_000, false), Ok(1_200));
      }

      #[test]
      fn nothing_weighs_nothing() {
          assert_eq!(
              shipping_cost(0, false),
              Err("a parcel weighs something".to_string())
          );
      }

      #[test]
      fn too_heavy() {
          assert_eq!(
              shipping_cost(30_001, true),
              Err("30001 g is over the 30 kg limit".to_string())
          );
      }
  }
  RS
  rm -f default_*.profraw
  RUSTFLAGS="-C instrument-coverage" cargo test --tests -q
  tools=$(rustc --print sysroot)/lib/rustlib/$(rustc --print host-tuple)/bin
  $tools/llvm-profdata merge -sparse default_*.profraw -o shipping.profdata
  bin=$(RUSTFLAGS="-C instrument-coverage" cargo test --tests --no-run 2>&1 | sed -n 's/.*Executable unittests src\/lib.rs (\(.*\))$/\1/p')
  $tools/llvm-cov report --instr-profile=shipping.profdata --object $bin > coverage.txt
  cat coverage.txt
```
