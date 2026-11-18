---
id: finishing-touches
title: Finishing touches
summary: "The tracker works, and finished is more than working: a user's bug report is reproduced, shrunk to a failing test and fixed for good, a test drives the whole program end to end, every public item is documented, and Clippy and rustfmt have nothing left to say. Along the way, what a programmer owes the people who use their program."
minutes: 50
objectives:
  - Take a bug report from reproducing it to a failing test, a fix and a test that keeps it fixed
  - Test the whole program end to end, the way a person uses it, on a file of the test's own
  - Document every public item and build the documentation with cargo doc
  - Make the project lint-clean with Clippy and rustfmt, and say what you owe the people who use it
sources:
  - title: The rustc book, missing-docs
    url: https://doc.rust-lang.org/rustc/lints/listing/allowed-by-default.html#missing-docs
  - title: The rustdoc book, How to write documentation
    url: https://doc.rust-lang.org/rustdoc/how-to-write-documentation.html
  - title: Clippy's lints, len_zero
    url: https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#len_zero
  - title: Function std::fs::rename
    url: https://doc.rust-lang.org/std/fs/fn.rename.html
resources:
  - title: ACM Code of Ethics and Professional Conduct
    url: https://www.acm.org/code-of-ethics
    kind: reference
    note: "Section 2.1, \"Strive to achieve high quality in both the processes and products of professional work\", is this lesson's last section in the words of the profession."
  - title: The Clippy book, Usage
    url: https://doc.rust-lang.org/clippy/usage.html
    kind: docs
    note: Running Clippy, choosing which lints are on, and applying its fixes with `--fix`.
---

## Working is not finished

The tracker does everything the spec asks. Before anyone else relies on it, four things are left, the ones that separate a program that works today from one that keeps working: a bug a user found, fixed so it cannot come back; a test of the whole program, end to end; tidy code that the next person, very often you in six months, can read and change; and documentation. Each is a task below.

This lesson works in `~/lab/capstone/budget` too. If your project is behind, move it aside (`mv ~/lab/capstone/budget ~/lab/capstone/budget-before-finishing`) and press **Prepare the sandbox for this task**, which makes the course's version with every command working.

## A bug report

Someone using the tracker writes:

> I pasted a note from a message, "Coffee" and "and cake" on two lines, and now `budget` says line 6 is wrong. It will not list, it will not even remove the entry. All my records are stuck.

The method from [[errors-and-debugging]]: **reproduce**, **shrink**, **guess**, **check**, then fix and confirm. First, reproduce it. In the shell, `"$(printf 'Coffee\nand cake')"` is one word that holds a line break, as a pasted note can:

```console runnable
$ cargo run -q -- add 2026-11-05 food 4.20 "$(printf 'Coffee\nand cake')"
added: 2026-11-05 food 4.20 Coffee
and cake
$ cargo run -q -- list
budget: budget.txt line 6: a line needs 4 fields separated by commas, found 1
$ cargo run -q -- remove 5
budget: budget.txt line 6: a line needs 4 fields separated by commas, found 1
$ cat budget.txt
2026-11-01,rent,650.00,November rent
2026-11-04,transport,2.75,
2026-10-28,food,20.00,Market
2026-11-03,food,12.50,Lunch with Sam
2026-11-05,food,4.20,Coffee
and cake
```

That is the file the Reports lesson left, with the new entry at the end; if yours holds other entries, the line number is different. Shrink it: the file shows the problem by itself. The note's line break split one entry over two lines, and the second, `and cake`, has no commas at all. Guess: `parse_args` accepts any note, and `save` writes it as it is. The tracker wrote a file it cannot read, and since every command loads the file first, every command now fails, even the `remove` that would fix it. Nothing was lost, but the person cannot reach their own records without editing the file by hand.

The rule it broke: **never write what you cannot read back.** The round trip from *Saving and loading* holds for every note except one with a line break, and nobody wrote that example down.

Check the guess with a test, written before the fix, as [[testing]] taught. It fails for exactly the reason the guess says:

```rust
    #[test]
    fn a_note_cannot_hold_a_line_break() {
        assert_eq!(
            parse_args(&words("add 2026-11-03 food 1.00 two\nlines")),
            Err("a note cannot hold a line break".to_string())
        );
    }
```

```console runnable
$ cargo test line_break
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.21s
     Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

running 1 test
test commands::tests::a_note_cannot_hold_a_line_break ... FAILED

failures:

---- commands::tests::a_note_cannot_hold_a_line_break stdout ----

thread 'commands::tests::a_note_cannot_hold_a_line_break' (1465130) panicked at src/commands.rs:161:9:
assertion `left == right` failed
  left: Ok(Add(Entry { date: Date { year: 2026, month: 11, day: 3 }, category: Food, amount: 100, note: "two\nlines" }))
 right: Err("a note cannot hold a line break")
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    commands::tests::a_note_cannot_hold_a_line_break

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 16 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

`words` splits at spaces only, so `two\nlines` stays one word with a line break in it, and `left` shows it was accepted. The fix is in `parse_args`, at the edge, before an entry exists: a note that `contains` a `'\n'`, or a `'\r'`, the other half of a Windows line break, is refused with the new message. The first task makes the test pass. Then the reproduction says what the spec now says:

```console
$ cargo run -q -- add 2026-11-05 food 4.20 "$(printf 'Coffee\nand cake')"
budget: a note cannot hold a line break
```

The test stays in the project for good, so this bug cannot come back without a test failing. The broken file still has to be mended by hand: open `budget.txt` in the editor and delete the two lines of the broken entry. The error message's line number is what makes that easy. Add the new row to the spec's table of errors too: the spec and the program change together.

## A test from end to end

Every test so far checks one function. The bug above lived between them: `parse_args` was right by its own tests, and so were `to_line` and `parse_line`. An **end-to-end test** drives the whole program the way a person does, command after command, and checks what each prints and what the file holds afterwards. `run` takes the file's path, so a test can give it a file of its own in the temporary folder, and never touch your real `budget.txt`:

```rust
    #[test]
    fn the_tracker_end_to_end() {
        let file = std::env::temp_dir().join("budget-end-to-end.txt");
        let path = file.to_str().unwrap();
        let _ = std::fs::remove_file(path);
        assert_eq!(run(&words("list"), path), Ok("no entries yet\n".to_string()));
        assert_eq!(
            run(&words("add 2026-11-01 rent 650 November rent"), path),
            Ok("added: 2026-11-01 rent 650.00 November rent\n".to_string())
        );
        run(&words("add 2026-11-03 food 12.50 Lunch"), path).unwrap();
        assert_eq!(
            run(&words("remove 1"), path),
            Ok("removed: 2026-11-01 rent 650.00 November rent\n".to_string())
        );
        assert_eq!(
            run(&words("list"), path),
            Ok("  1  2026-11-03  food           12.50  Lunch\n".to_string())
        );
        std::fs::remove_file(path).unwrap();
    }
```

- `let _ = ...` runs the expression and drops its result on purpose. The file may not be there yet, and that error does not matter; writing `let _ =` says so, where `.unwrap()` would panic.
- The last `list` reads the file that `remove` saved, so a `run` that forgot to save after a `remove` fails here, though every function on its own is right.
- The file is removed at the end, so the next run starts the same way.

```console runnable
$ cargo test end_to_end
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

running 1 test
test commands::tests::the_tracker_end_to_end ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 17 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/budget-976bd2a089a05c95)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

```

## Lint-clean

**Clippy**, from [[organizing-code]], knows hundreds of ways code can be shorter, clearer or more likely right. On the course's version of the tracker, after the first two tasks:

```console runnable
$ cargo clippy
    Checking budget v0.1.0 (/home/learner/lab/capstone/budget)
warning: length comparison to zero
  --> src/commands.rs:18:8
   |
18 |     if args.len() == 0 {
   |        ^^^^^^^^^^^^^^^ help: using `is_empty` is clearer and more explicit: `args.is_empty()`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#len_zero
   = note: `#[warn(clippy::len_zero)]` on by default

warning: length comparison to zero
  --> src/commands.rs:70:8
   |
70 |     if entries.len() == 0 {
   |        ^^^^^^^^^^^^^^^^^^ help: using `is_empty` is clearer and more explicit: `entries.is_empty()`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#len_zero

warning: manual `!RangeInclusive::contains` implementation
  --> src/entry.rs:68:12
   |
68 |         if month < 1 || month > 12 {
   |            ^^^^^^^^^^^^^^^^^^^^^^^ help: use: `!(1..=12).contains(&month)`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#manual_range_contains
   = note: `#[warn(clippy::manual_range_contains)]` on by default

warning: manual `!RangeInclusive::contains` implementation
  --> src/entry.rs:71:12
   |
71 |         if day < 1 || day > 31 {
   |            ^^^^^^^^^^^^^^^^^^^ help: use: `!(1..=31).contains(&day)`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#manual_range_contains

warning: `budget` (lib) generated 4 warnings (run `cargo clippy --fix --lib -p budget -- ` to apply 4 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
```

Yours may say more or less. Each warning names a **lint**, one check for one kind of mistake or unclear code, and says what it would write instead. `args.is_empty()` says what it asks; `!(1..=12).contains(&month)` reads "the month is not in 1 to 12", which is the spec's own rule, where `month < 1 || month > 12` makes the reader work it out. You can make each change by hand, which is the way to learn what Clippy wants, or let Clippy make the changes it is sure of. It refuses at first, because your project is a Git repository with work not yet saved in it, and a tool that rewrites files could lose some; `--allow-dirty` says you accept that:

```console runnable
$ cargo clippy --fix --allow-dirty
    Checking budget v0.1.0 (/home/learner/lab/capstone/budget)
       Fixed src/commands.rs (2 fixes)
       Fixed src/entry.rs (2 fixes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
```

Then **rustfmt**, the formatter: `cargo fmt --check` shows where the layout differs from Rust's standard style, as a diff, without changing anything, and `cargo fmt` changes it. Two of the course's tests have a line written by hand that rustfmt wants spread out:

```console runnable
$ cargo fmt --check
Diff in /home/learner/lab/capstone/budget/src/commands.rs:172:
         let file = std::env::temp_dir().join("budget-end-to-end.txt");
         let path = file.to_str().unwrap();
         let _ = std::fs::remove_file(path);
-        assert_eq!(run(&words("list"), path), Ok("no entries yet\n".to_string()));
+        assert_eq!(
+            run(&words("list"), path),
+            Ok("no entries yet\n".to_string())
+        );
         assert_eq!(
             run(&words("add 2026-11-01 rent 650 November rent"), path),
             Ok("added: 2026-11-01 rent 650.00 November rent\n".to_string())
Diff in /home/learner/lab/capstone/budget/src/entry.rs:127:
     #[test]
     fn date_parses_and_writes_back() {
         let date = Date::parse("2026-11-03").unwrap();
-        assert_eq!(date, Date { year: 2026, month: 11, day: 3 });
+        assert_eq!(
+            date,
+            Date {
+                year: 2026,
+                month: 11,
+                day: 3
+            }
+        );
         assert_eq!(date.to_text(), "2026-11-03");
         assert_eq!(date.year_month(), "2026-11");
     }
$ cargo fmt
$ cargo fmt --check
```

The second `--check` prints nothing: nothing is left to change. A project is **lint-clean** when Clippy and rustfmt have nothing left to report. The task's check runs Clippy on the tests too, with every warning counted as an error, then rustfmt's check, so run `cargo clippy --all-targets` as well:

```console runnable
$ cargo clippy --all-targets
    Checking budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
```

## Documentation

Every function has had a purpose statement since its first line, as a `///` doc comment, from [[organizing-code]]. What has none yet: the enum variants, the struct fields, the modules in `lib.rs`, and the **crate** as a whole, the library itself. The compiler can list every public item without documentation, if it is asked to. The compiler's lint `missing_docs`, which is off unless it is turned on, does it; turn it on for the whole library with this line at the very top of `src/lib.rs`:

```rust
#![warn(missing_docs)]
```

`#!` with `!` makes it an **inner attribute**: it applies to the thing it is inside, the whole library, rather than to the item after it. Build, and the compiler lists what is missing, 23 items in all. The first two warnings, and the count near the end:

```console
$ cargo build
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
warning: missing documentation for the crate
 --> src/lib.rs:1:1
  |
1 | / #![warn(missing_docs)]
2 | |
3 | | pub mod commands;
4 | | pub mod entry;
5 | | pub mod money;
6 | | pub mod report;
7 | | pub mod store;
  | |______________^
  |
note: the lint level is defined here
 --> src/lib.rs:1:9
  |
1 | #![warn(missing_docs)]
  |         ^^^^^^^^^^^^

warning: missing documentation for a module
 --> src/lib.rs:3:1
  |
3 | pub mod commands;
  | ^^^^^^^^^^^^^^^^

warning: `budget` (lib) generated 23 warnings
```

The rest are the four other modules, the four `Command` variants, the six `Category` variants and the seven fields of `Date` and `Entry`. The crate's own documentation is `//!` at the very top of `lib.rs`, an inner doc comment for the thing it is inside; each `pub mod` line gets a `///` above it; and each variant and field gets a `///` line saying what it holds:

```rust
//! A budget tracker: the money you spend, one entry a line in a text file, with commands to add,
//! list and remove entries and a report of where the money went.
#![warn(missing_docs)]

/// The commands, from the words typed after `budget` to the text it prints.
pub mod commands;
```

```rust
pub struct Date {
    /// The year, such as 2026.
    pub year: u32,
```

Then `cargo doc` builds the documentation as web pages, the same kind as the standard library's:

```console runnable
$ cargo doc
 Documenting budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
   Generated /home/learner/lab/capstone/budget/target/doc/budget/index.html
```

`index.html` is the library's front page, with the crate's `//!` text and a link to each module. A good doc comment says what a thing is for and what it promises, the words a person needs before they use it, not a description of the code under it.

## Whose problem is a bug?

Once people use a program, its bugs are their problems: a stuck file, a wrong total, a lost month of records. Most software licences, as [[organizing-code]] showed, say the code comes "without warranty", which limits what the law can make its author pay. It does not change who is best placed to prevent the harm. A programmer who ships a program owes the people who rely on it a few things, and the tracker now shows each one:

- **Say what it does, and what it does not.** The spec is that promise, and its "Not in version 1" list says honestly that `2026-02-30` is accepted.
- **Check it before others depend on it.** Tests from the spec's examples, the awkward ones most of all, and one test of the whole program.
- **Fail safely.** Refuse bad input with a message a person can act on, and never change the file on an error, or write one that cannot be read back.
- **Own the bugs.** Reproduce the report, add the test that catches it, fix it, and tell the person how to mend what it broke.

One more failure is worth guarding against, and the optional task does it. `fs::write` replaces the file's text in place, so a program stopped halfway through a save, by a power cut or a full disk, can leave half a file behind. Writing the new text to a second file, `budget.txt.new`, and then renaming it over the old one with `fs::rename` means the file is always either the old one, whole, or the new one, whole, because a rename on the same disk happens in one step.

## Check yourself

````quiz
id: broken-line
question: |
  What does this program print?

  ```rust
  fn main() {
      let note = "Coffee\nand cake";
      let line = format!("2026-11-05,food,4.20,{note}");
      for (index, part) in line.lines().enumerate() {
          println!("{} {part}", index + 1);
      }
      println!("{}", note.contains('\n'));
  }
  ```
shuffle: false
options:
  - text: "`1 2026-11-05,food,4.20,Coffee`, `2 and cake`, then `true`"
    correct: true
  - text: "`1 2026-11-05,food,4.20,Coffee and cake`, then `true`"
    why: "`format!` puts the line break into the text as it is, and `lines()` splits at it: one entry becomes two lines, the way it did in the file."
  - text: "`1 2026-11-05,food,4.20,Coffee`, `2 and cake`, then `false`"
    why: "`'\\n'` is the line break character, and the note has one."
explain: "That is the bug in two lines: what `to_line` wrote, `lines()` reads as two lines, and the second has no commas."
````

````quiz
id: same-rule
question: |
  Clippy suggests `!(1..=12).contains(&month)` for `month < 1 || month > 12`. What does this program print?

  ```rust
  fn main() {
      for month in [0, 1, 12, 13] {
          println!("{month}: {} {}", month < 1 || month > 12, !(1..=12).contains(&month));
      }
  }
  ```
shuffle: false
options:
  - text: "`0: true true`, `1: false false`, `12: false false`, `13: true true`"
    correct: true
  - text: "`0: true true`, `1: false false`, `12: false true`, `13: true true`"
    why: "`1..=12`, with `=`, includes 12, so 12 is in the range and `!` makes it `false`, the same as the comparison."
  - text: "`0: true false`, `1: false true`, `12: false true`, `13: true false`"
    why: "The `!` in front turns \"is in 1 to 12\" into \"is not\", the same question as the comparison asks."
explain: "Clippy's changes keep what the code does and change how it reads. The tests are what prove that, so run them after every fix."
````

````quiz
id: let-underscore
question: |
  `/tmp/no-such-budget.txt` does not exist. What does this program print?

  ```rust
  use std::fs;

  fn main() {
      let _ = fs::remove_file("/tmp/no-such-budget.txt");
      println!("still here");
      let result = fs::remove_file("/tmp/no-such-budget.txt");
      println!("{}", result.is_err());
  }
  ```
shuffle: false
options:
  - text: "`still here`, then `true`"
    correct: true
  - text: "It panics before printing anything"
    why: "`remove_file` gives back an `Err`; it does not panic. `let _ =` drops that `Err` without looking at it."
  - text: "`still here`, then `false`"
    why: "Removing a file that is not there is an error, so `is_err()` is `true`."
explain: "`let _ =` says \"this result does not matter here\", as the end-to-end test does before it starts."
````

```quiz
id: end-to-end-catches
question: "Every function's own tests pass, but `run` forgets to `save` after a `remove`. Which test finds it?"
options:
  - text: "An end-to-end test that removes an entry, then lists, and checks the entry is gone"
    correct: true
  - text: "The test of `remove` with a list in memory"
    why: "`remove` itself is right: it takes the entry out of the list it is given. The bug is that the list is never written back."
  - text: "The test of `save` on its own"
    why: "`save` is right too, when it is called. Nothing calls it."
explain: "A bug between functions is found by a test that goes through them all, the way a person does."
```

```quiz
id: owe-users
question: Which of these is the programmer's job before others rely on the tracker, whatever its licence says?
options:
  - text: Test it from the spec's examples, refuse bad input safely, and say plainly what it does not do
    correct: true
  - text: Nothing; the licence says the code comes without warranty
    why: "A licence limits what the law can ask. The people using the program still depend on it working, and the programmer is the one who can make sure it does."
  - text: Make it accept anything, so it never shows an error
    why: "Accepting anything is how the line-break bug happened. A clear refusal protects the person's records."
explain: "Say what it does, check it, fail safely, and own the bugs that get through anyway."
```

## Practice

```task
id: line-break
title: Fix the line-break bug
goal: |
  Make `budget add` refuse a note that holds a line break, `\n` or `\r`, with `budget: a note cannot hold a line break` and exit code 1, so that the tracker never writes a file it cannot read back. Add the lesson's test, `a_note_cannot_hold_a_line_break`, to the tests in `src/commands.rs` before you fix `parse_args`, and see it fail first.

  The checks run the program with such a note, and swap in versions of `parse_args` to see that your tests catch the one without the fix.
hints:
  - "The check belongs in `parse_args`'s `add` arm, after the note is joined and before the `Ok(Command::Add(...))`."
  - "`if note.contains('\\n') || note.contains('\\r') { return Err(\"a note cannot hold a line break\".to_string()); }`"
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/finish.sh
checks:
  - name: A note with a line break is refused, and the file is not touched
    run: |
      @include shared/bt.sh
      printf '2026-11-01,rent,650.00,A\n' | bt err /home/learner/lab/capstone/budget add 2026-11-05 food 4.20 "$(printf 'Coffee\nand cake')"
      printf '2026-11-01,rent,650.00,A\n' | bt file /home/learner/lab/capstone/budget add 2026-11-05 food 4.20 "$(printf 'Coffee\nand cake')"
      printf '' | bt err /home/learner/lab/capstone/budget add 2026-11-05 food 4.20 "$(printf 'Coffee\rand cake')"
    expect: |-
      budget: a note cannot hold a line break
      exit 1
      2026-11-01,rent,650.00,A
      budget: a note cannot hold a line break
      exit 1
  - name: parse_args refuses a line break and keeps every other note
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::commands::{parse_args, Command};
      #[test]
      fn line_breaks() {
          let args = |note: &str| -> Vec<String> { vec!["add".to_string(), "2026-11-05".to_string(), "food".to_string(), "4.20".to_string(), note.to_string()] };
          assert_eq!(parse_args(&args("Coffee\nand cake")), Err("a note cannot hold a line break".to_string()));
          assert_eq!(parse_args(&args("Coffee\r")), Err("a note cannot hold a line break".to_string()));
          let Ok(Command::Add(entry)) = parse_args(&args("Coffee, and cake")) else { panic!("a note with a comma was refused") };
          assert_eq!(entry.note, "Coffee, and cake");
      }
      RS
    expect: ok
  - name: Your tests pass with a parse_args that is right
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget commands.rs '' parse_args <<'RS'
      @include shared/sol/bug-args-ok.rs
      RS
    match: '[1-9][0-9]* passed, 0 failed'
  - name: Your tests catch a parse_args that lets a line break through
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget commands.rs '' parse_args <<'RS'
      @include shared/sol/bug-args-line-break.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/commands.rs <<'RS'
  @include shared/sol/commands-14.rs
  RS
  cargo test line_break
```

```task
id: end-to-end
title: A test from end to end
goal: |
  Add an end-to-end test to the tests in `src/commands.rs`: it calls `run` with a file of its own in the temporary folder, as the lesson's test does, adds entries, removes one, and checks what each command gives back and what `list` shows afterwards.

  The checks swap in versions of `run`: a right one, which your tests must pass, and two that forget to save, one after `add` and one after `remove`, which they must catch.
hints:
  - "`let file = std::env::temp_dir().join(\"budget-my-test.txt\"); let path = file.to_str().unwrap();` gives a path of the test's own."
  - "`let _ = std::fs::remove_file(path);` first, so the test starts with no file even if an earlier run left one."
  - "A forgotten save shows up only when a later command reads the file again: `list` after the `add`s, and `list` after the `remove`."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/finish.sh
checks:
  - name: Your tests pass with a run that is right
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget commands.rs '' run <<'RS'
      @include shared/sol/bug-run-ok.rs
      RS
    match: '[1-9][0-9]* passed, 0 failed'
  - name: Your tests catch a run that does not save after add
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget commands.rs '' run <<'RS'
      @include shared/sol/bug-run-add-unsaved.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
  - name: Your tests catch a run that does not save after remove
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget commands.rs '' run <<'RS'
      @include shared/sol/bug-run-remove-unsaved.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
  - name: Every test in the project passes
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/capstone/budget 6
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/commands.rs <<'RS'
  @include shared/sol/commands-15.rs
  RS
  cargo test end_to_end
```

```task
id: lint-clean
title: Lint-clean
goal: |
  Make the whole project, tests included, pass Clippy with every warning counted as an error, and rustfmt's check, with every test still passing.
hints:
  - "`cargo clippy --all-targets` lists what is left, tests included. Fix each by hand, or with `cargo clippy --fix --allow-dirty --all-targets`."
  - "`cargo fmt` formats every file; `cargo fmt --check` then prints nothing."
  - "Run `cargo test` after the fixes: a change that makes Clippy happy must not change what the program does."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/finish.sh
checks:
  - name: Clippy and rustfmt have nothing to say
    run: sy-lint /home/learner/lab/capstone/budget
    expect: ok
  - name: Every test in the project still passes
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/capstone/budget 6
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cargo clippy --fix --allow-dirty --all-targets -q
  cargo fmt
  cargo clippy --all-targets
  cargo test -q
```

```task
id: documented
title: Document every public item
goal: |
  Put `#![warn(missing_docs)]` at the top of `src/lib.rs`, under a `//!` comment that says what the crate is, and give every module, variant and field the compiler then lists a `///` comment, until `cargo build` has no warnings. Then build the documentation with `cargo doc`.
hints:
  - "The `//!` lines come first, then `#![warn(missing_docs)]`, then the `pub mod` lines, each with a `///` above it."
  - "A variant or field gets its `///` on the line above it, indented like it."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/finish.sh
checks:
  - name: src/lib.rs turns on missing_docs, once
    run: grep -c '^#!\[warn(missing_docs)\]' /home/learner/lab/capstone/budget/src/lib.rs
    expect: "1"
  - name: The build has no warnings, so nothing public is undocumented
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/capstone/budget
    expect: no warnings
  - name: cargo doc builds the documentation without warnings
    run: |
      cd /home/learner/lab/capstone/budget && cargo doc --offline --no-deps 2>&1 | grep -c '^warning'
      test -f /home/learner/lab/capstone/budget/target/doc/budget/index.html && echo built
    expect: |-
      0
      built
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-16.rs
  RS
  cat > src/entry.rs <<'RS'
  @include shared/sol/entry-16.rs
  RS
  cat > src/commands.rs <<'RS'
  @include shared/sol/commands-16.rs
  RS
  cargo build
  cargo doc
```

```task
id: save-safely
title: Save safely
optional: true
goal: |
  Change `save` in `src/store.rs` so that a save cut off halfway can never leave half a file: write the text to `budget.txt.new`, the path with `.new` after it, then rename that file over the path with `fs::rename`. Nothing else is left behind, and an error still says `cannot write ` and the path.
hints:
  - "`let new = format!(\"{path}.new\");` then `fs::write(&new, to_file(entries))`, and if that worked, `fs::rename(&new, path)`."
  - "`if let Err(error) = fs::write(...) { return Err(...); }` handles the first step's error without a full `match`."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/finish.sh
checks:
  - name: save goes through a new file and a rename
    run: grep -c 'rename(' /home/learner/lab/capstone/budget/src/store.rs
    match: '[1-9][0-9]*'
  - name: After a save, the file holds the new entries and no .new file is left
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::store::{parse_file, save};
      use std::fs;
      #[test]
      fn saves_through_a_new_file() {
          let dir = std::env::temp_dir().join("budget-grade-safe");
          let _ = fs::remove_dir_all(&dir);
          fs::create_dir_all(&dir).unwrap();
          let p = dir.join("budget.txt").to_str().unwrap().to_string();
          fs::write(&p, "2026-11-01,rent,650.00,old\n").unwrap();
          save(&p, &parse_file("2026-11-03,food,12.50,new\n").unwrap()).unwrap();
          assert_eq!(fs::read_to_string(&p).unwrap(), "2026-11-03,food,12.50,new\n");
          assert!(!dir.join("budget.txt.new").exists());
          assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
          assert!(save("/no/such/folder/budget.txt", &[]).unwrap_err().starts_with("cannot write /no/such/folder/budget.txt"));
      }
      RS
    expect: ok
  - name: save replaces the file with a rename instead of writing into it
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::store::{parse_file, save};
      use std::fs;
      #[test]
      fn replaces_the_file() {
          let dir = std::env::temp_dir().join("budget-grade-replace");
          let _ = fs::remove_dir_all(&dir);
          fs::create_dir_all(&dir).unwrap();
          let p = dir.join("budget.txt").to_str().unwrap().to_string();
          fs::write(&p, "2026-11-01,rent,650.00,old\n").unwrap();
          let mut read_only = fs::metadata(&p).unwrap().permissions();
          read_only.set_readonly(true);
          fs::set_permissions(&p, read_only).unwrap();
          let saved = save(&p, &parse_file("2026-11-03,food,12.50,new\n").unwrap());
          assert_eq!(saved, Ok(()), "a file that cannot be written into can still be replaced by renaming a new one over it");
          assert_eq!(fs::read_to_string(&p).unwrap(), "2026-11-03,food,12.50,new\n");
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/store.rs <<'RS'
  @include shared/sol/store-safe.rs
  RS
  cargo test store
```

````mistakes
- **`#![warn(missing_docs)]` below the first item.** An inner attribute belongs to the thing it is inside, so it must come before anything else in the file:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error: an inner attribute is not permitted in this context
   --> src/lib.rs:2:1
    |
  2 | #![warn(missing_docs)]
    | ^^^^^^^^^^^^^^^^^^^^^^
  3 | pub mod entry;
    | -------------- the inner attribute doesn't annotate this module
    |
    = note: inner attributes, like `#![no_std]`, annotate the item enclosing them, and are usually found at the beginning of source files
  help: to annotate the module, change the attribute from inner to outer style
    |
  2 - #![warn(missing_docs)]
  2 + #[warn(missing_docs)]
    |

  error: could not compile `budget` (lib) due to 1 previous error
  ```

  The help is the wrong fix here: it would turn the lint on for one module only. Move the line to the top instead.
- **`///` for the crate's documentation.** `///` documents the item after it, and nothing may come between it and that item, so it cannot sit above an inner attribute:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error: an inner attribute is not permitted following an outer doc comment
   --> src/lib.rs:2:1
    |
  1 | /// A budget tracker.
    | --------------------- previous doc comment
  2 | #![warn(missing_docs)]
    | ^^^^^^^^^^^^^^^^^^^^^^ not permitted following an outer doc comment
  3 |
  4 | pub mod commands;
    | ----------------- the inner attribute doesn't annotate this module
    |
    = note: inner attributes, like `#![no_std]`, annotate the item enclosing them, and are usually found at the beginning of source files
  help: to annotate the module, change the attribute from inner to outer style
    |
  2 - #![warn(missing_docs)]
  2 + #[warn(missing_docs)]
    |

  error: could not compile `budget` (lib) due to 1 previous error
  ```

  The crate's documentation is `//!`, an inner doc comment, like the attribute.
- **`cargo clippy --fix` in a project with unsaved Git work.** It stops before changing anything:

  ```console
  $ cargo clippy --fix
  error: the working directory of this package has uncommitted changes, and `cargo fix` can potentially perform destructive changes; if you'd like to suppress this error pass `--allow-dirty`, or commit the changes to these files:

    * .gitignore (dirty)
    * Cargo.lock (dirty)
    * Cargo.toml (dirty)
    * budget.txt (dirty)
    * src/ (dirty)
  ```

  `cargo new` made the project a Git repository, which the Git course covers. `--allow-dirty` goes ahead; read the changes afterwards, and run the tests.
- **An end-to-end test on the real `budget.txt`.** A test that runs `run(..., "budget.txt")` adds and removes entries in your own records. Give every test its own file in the temporary folder, with its own name: tests run at the same time, and two tests sharing one file would get in each other's way, passing one run and failing the next.
- **Fixing the code and leaving the broken file.** The fix stops new broken lines; the ones already written are still there, and the tracker still refuses the file until they are mended.
````

## Words from this lesson

- **reproduce**, **shrink**, **guess**, **check**: the method for any bug, from making it happen again to proving its cause with a test.
- **end-to-end test**: a test that drives the whole program the way a person does, command after command.
- **`let _ =`**: runs an expression and drops its result on purpose.
- **crate**: the library or program the compiler builds as one, here `budget`.
- **lint**: a check for a kind of mistake or unclear code, from the compiler or from Clippy.
- **inner attribute**: `#![...]`, which applies to the thing it is inside, such as the whole crate.
- **`//!`**: an inner doc comment, which documents the thing it is inside.
- **rustfmt**: the tool that formats Rust code in the standard style; `cargo fmt` runs it.
- **lint-clean**: with nothing left for Clippy or rustfmt to report.
- **without warranty**: a licence's words for "no promise that it works", which limit the author's legal liability.
