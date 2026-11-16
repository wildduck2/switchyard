---
id: the-spec
title: The spec
summary: "The capstone is a whole program: a budget tracker you run from the terminal, which keeps what you spend in a file and reports where it went. Like real programs, it starts from a written spec, which you read, question, work through by hand, break into parts and plan function by function, turning the first function's examples into tests before its body exists."
minutes: 45
objectives:
  - Read a program's spec and restate its inputs, outputs and errors
  - Find the questions a spec answers and the ones it leaves open
  - Break the tracker into parts and plan each function with a signature and a purpose
  - Turn a spec's examples into tests before the function's body is written
sources:
  - title: How to Design Programs, Designing Functions
    url: https://htdp.org/2026-5-28/Book/part_one.html
  - title: The Rust Programming Language, An I/O Project
    url: https://doc.rust-lang.org/book/ch12-00-an-io-project.html
  - title: The Rust Programming Language, Test Organization
    url: https://doc.rust-lang.org/book/ch11-03-test-organization.html
  - title: Macro std::todo
    url: https://doc.rust-lang.org/std/macro.todo.html
resources:
  - title: Command Line Interface Guidelines
    url: https://clig.dev/
    kind: guide
    note: How good command-line programs behave, from their error messages to their exit codes; the tracker's spec follows its advice.
  - title: Rust by Example, Unit testing
    url: https://doc.rust-lang.org/rust-by-example/testing/unit_testing.html
    kind: guide
    note: Tests in a `mod tests` next to the code, with `assert_eq!` and `assert!`, the way this module writes them.
---

## A program of your own

Every program in this course so far was small and did one job. In this module you build a whole one: a **budget tracker**, a program you run from the terminal that keeps a record of the money you spend and tells you where it went. It uses nearly everything in the course: structs and enums for the data, text and `Result` to read it, a map for the totals, files to keep it, tests to prove it, modules to organize it. Real programs of any size start the same way this one does, from a written description of what they must do, read slowly and questioned before anyone writes a line of code.

## What a spec is

A **spec**, short for **specification**, is a written description of what a program must do, as seen from outside it: what you type, what it prints, what it keeps, and what happens when something is wrong. It says *what* the program does, never *how*. Someone who has never seen the code can sit down with the spec and the program and check one against the other.

[[problem-solving]] started from a problem in a few sentences, such as a car park's sign. A spec is the same thing written out in full, so that the person who wants the program and the person who writes it agree before the work starts. When they disagree later, the spec settles it: either the program is wrong, or the spec is, and then the spec is changed first.

Here is the tracker's spec. Read all of it once, slowly. The rest of this lesson takes it apart.

## The budget tracker, version 1

### What it is for

`budget` keeps a record of the money you spend, one **entry** for each thing you pay for, and reports where the money went. You use it from the terminal, one command at a time.

### Entries

An entry has four parts:

- a **date**, written `YYYY-MM-DD`: four digits for the year, two for the month, two for the day, such as `2026-11-03`. The month is 1 to 12 and the day 1 to 31.
- a **category**, one of `food`, `rent`, `transport`, `bills`, `fun` and `other`, in lowercase.
- an **amount** of money, more than 0 and at most `999999.99`, with at most two decimal places: `12.50`, `12` and `12.5` are all twelve and a half. Amounts are exact: adding them never loses a cent.
- a **note**: a few words about it, which may be empty.

### Commands

- `budget add DATE CATEGORY AMOUNT NOTE...` adds an entry and prints `added: ` and the entry. Every word after the amount is part of the note, joined by single spaces; with none, the note is empty.
- `budget list` prints every entry, numbered from 1 in the order they were added, one a line: the number, the date, the category, the amount with two decimal places and the note, in columns. With no entries, it prints `no entries yet`.
- `budget remove NUMBER` removes the entry with that number in the list and prints `removed: ` and the entry. The entries after it move up one.
- `budget report` prints the total spent in each month, the earliest first, then in each category, in the order listed above, then the total of everything. With no entries, it prints `no entries yet`.

### The file

The entries live in a file named `budget.txt` in the folder you run `budget` in, one entry a line: the date, the category, the amount with two decimal places and the note, separated by commas, such as `2026-11-03,food,12.50,Lunch with Sam`. The note comes last, so it may hold commas of its own. Blank lines are skipped. When there is no `budget.txt`, there are no entries yet, and the first `add` makes the file.

### When something is wrong

The tracker changes nothing, prints `budget: ` and the problem to standard error, and exits with code 1:

| Problem | It prints, after `budget: ` |
| --- | --- |
| no command | `no command given` |
| a command it does not know | ``unknown command `lst` `` |
| `add` with fewer than three words after it | `add needs a date, a category and an amount` |
| a date not written `YYYY-MM-DD` | ``date `3/11/2026` should look like 2026-11-03`` |
| a month not from 1 to 12 | ``date `2026-13-01` has no month 13`` |
| a day not from 1 to 31 | ``date `2026-11-32` has no day 32`` |
| a category it does not know | ``unknown category `toys` (use food, rent, transport, bills, fun or other)`` |
| an amount that is not digits with one decimal point at most | ``amount `12,50` should look like 12.50`` |
| more than two decimal places | ``amount `12.345` has more than two decimal places`` |
| more than six digits before the point | ``amount `1000000` is over the largest, 999999.99`` |
| an amount of zero | ``amount `0` must be more than 0.00`` |
| `list` or `report` with words after it | `list takes nothing after it` |
| `remove` without exactly one word after it | `remove needs one entry number` |
| `remove` with a word that is not a number from 1 | ``entry number `two` should be a whole number from 1`` |
| `remove` with a number past the end | `there is no entry 7; the list has 3` |
| a line in `budget.txt` it cannot read | ``budget.txt line 3: amount `12;50` should look like 12.50`` |

### A session

```console
$ budget list
no entries yet
$ budget add 2026-11-01 rent 650 November rent
added: 2026-11-01 rent 650.00 November rent
$ budget add 2026-11-03 food 12.50 Lunch with Sam
added: 2026-11-03 food 12.50 Lunch with Sam
$ budget add 2026-11-04 transport 2.75
added: 2026-11-04 transport 2.75
$ budget add 2026-10-28 food 20 Market
added: 2026-10-28 food 20.00 Market
$ budget list
  1  2026-11-01  rent          650.00  November rent
  2  2026-11-03  food           12.50  Lunch with Sam
  3  2026-11-04  transport       2.75
  4  2026-10-28  food           20.00  Market
$ budget remove 3
removed: 2026-11-04 transport 2.75
$ budget list
  1  2026-11-01  rent          650.00  November rent
  2  2026-11-03  food           12.50  Lunch with Sam
  3  2026-10-28  food           20.00  Market
$ budget report
by month
  2026-10        20.00
  2026-11       662.50
by category
  food           32.50
  rent          650.00
total           682.50
$ cat budget.txt
2026-11-01,rent,650.00,November rent
2026-11-03,food,12.50,Lunch with Sam
2026-10-28,food,20.00,Market
$ budget add 2026-11-05 toys 5
budget: unknown category `toys` (use food, rent, transport, bills, fun or other)
```

### Not in version 1

Money coming in, more than one currency, changing an entry in place, budgets and limits, and the length of each month: `2026-02-30` is accepted.

## Reading it like a programmer

That session is the finished program's real output: by the end of this module, your program prints exactly that. First, **restate** the spec: say in your own words what goes in and what comes out, as [[problem-solving]] did with the car park.

| Goes in | Comes out |
| --- | --- |
| the words typed after `budget` | what it prints on standard output: `added:`, `removed:`, the list or the report |
| what is in `budget.txt` | a new `budget.txt`, after `add` and `remove` |
| | on a problem: `budget: ` and the problem on standard error, and exit code 1 |

Two inputs and three outputs. That is already most of the shape of the program. **Standard error** and **exit codes** are from [[input-and-output]]: a program's results go to standard output, its complaints to standard error, and the exit code tells whoever started it whether it worked.

## The questions a spec answers

A good spec answers the questions you would otherwise get wrong. Before reading on, try to find these answers in it yourself.

- **Why must amounts be exact?** You met the reason in [[how-computers-store-data]]: a decimal number in binary is not exact, so a tracker that kept `f64`s would sooner or later be a cent out. The tracker keeps every amount as a whole number of **cents**, the hundredths of a unit of money, in a `u64`, and `12.50` is 1250 cents. Whole numbers add up exactly.
- **What if a note has a comma in it, when commas separate the fields?** The note is the last field, so the program splits a line at its first three commas only, and everything after the third is the note, commas and all.
- **What happens to the numbers after `remove`?** They move up: the old entry 4 becomes entry 3. A number names a place in today's list, not an entry forever.
- **What if `budget.txt` is not there?** It holds no entries yet. That is how the very first `list` works.
- **What if someone edits `budget.txt` by hand and breaks a line?** The tracker refuses to go on, names the line, and changes nothing, so a person can open the file and fix it.

And a spec says what it leaves out, so nobody mistakes a missing feature for a bug: `2026-02-30` is accepted on purpose in version 1, and the spec says so.

## Working examples by hand

Before code, work examples, as [[problem-solving]] taught: pick a starting state and a command, and write down what should happen. Each row starts from the file the row before it left.

| `budget.txt` before | Command | Prints | `budget.txt` after |
| --- | --- | --- | --- |
| no file | `list` | `no entries yet` | no file |
| no file | `add 2026-11-01 rent 650 November rent` | `added: 2026-11-01 rent 650.00 November rent` | 1 line |
| 1 line | `add 2026-11-04 transport 2.75` | `added: 2026-11-04 transport 2.75` | 2 lines, the second with an empty note: `2026-11-04,transport,2.75,` |
| 2 lines | `remove 1` | `removed: 2026-11-01 rent 650.00 November rent` | 1 line, the transport entry |
| 1 line | `remove 2` | on standard error: `budget: there is no entry 2; the list has 1` | unchanged |

The working is where you notice things. `650` becomes `650.00` both in what is printed and in the file, so the program must turn the text `650` into a number and back into text with two decimal places. An empty note still leaves its comma at the end of the line, so the line always has four fields.

## Breaking it down

The program is too big to write at once, so break it into parts, as [[problem-solving]] did, until each part is small enough to write and test on its own. Follow one command through the program:

```text
  the words you type                    budget.txt
  add 2026-11-03 food 12.50 Lunch       2026-11-01,rent,650.00,November rent
           |                                     |
           v                                     v
    commands: parse_args              store: load reads each line
    words into a Command              into an Entry
           |                                     |
           +----------------+--------------------+
                            v
              commands: run does the command
                 on the list of entries
                            |
          +-----------------+------------------+
          v                                    v
  store: save writes the            the text to print:
  entries back to budget.txt        added: ..., the list or the report
```

Under every part sit two more that each of them uses: the data itself, entries with their dates and categories, and money, the amounts and how they are written. That gives one Rust **module** per part, each in its own file, the way [[organizing-code]] split a program up:

| File | What it holds | Written in |
| --- | --- | --- |
| `money.rs` | amounts in cents, and how they are written and read | this lesson and the next |
| `entry.rs` | `Category`, `Date` and `Entry` | The data model |
| `store.rs` | turning lines into entries and back, and the file | Saving and loading |
| `commands.rs` | `Command`, reading the words, doing the command | The commands |
| `report.rs` | the totals and the report | Reports |
| `lib.rs` | the list of modules | every lesson |
| `main.rs` | reads the words, calls `run`, prints, exits | The commands |

The **library**, `lib.rs` and its modules, holds all the logic, and the **binary**, `main.rs`, stays thin: it only connects the library to the terminal. That split, from [[organizing-code]], is what makes the tracker testable, because tests can call every library function directly. The parts are built from the bottom up: money first, which everything uses, then the data, the file, the commands and the reports.

## The plan, function by function

The **design recipe** from [[problem-solving]] has six steps, the same for every function: the data; the **signature** (its name, what it takes and what it gives back) with a **purpose statement** (one sentence saying what it computes) and a stub body; examples; a template from the shape of the input; the body; and tests. Most of the data, the entries and their parts, is the next lesson's job. Writing the signature and purpose of every function in advance is the plan:

| Function | Purpose |
| --- | --- |
| `money::format_amount(cents: u64) -> String` | cents written as money: 1250 is `12.50` |
| `money::parse_amount(text: &str) -> Result<u64, String>` | the cents in `text`, such as `12.50`, or what is wrong with it |
| `Category::parse(text: &str) -> Result<Category, String>` | the category called `text`, or an error naming it |
| `Category::name(&self) -> &str` | the category's name, as the file writes it |
| `Date::parse(text: &str) -> Result<Date, String>` | the date written `YYYY-MM-DD` in `text`, or what is wrong |
| `Date::to_text(&self) -> String` and `Date::year_month(&self) -> String` | the date as `2026-11-03`, and its month as `2026-11` |
| `Entry::describe(&self) -> String` | the entry on one line for people |
| `store::parse_line` and `store::to_line` | one line of the file into an entry, and back |
| `store::parse_file` and `store::to_file` | the whole file's text into entries, and back |
| `store::load(path)` and `store::save(path, entries)` | the file on disk into entries, and back |
| `commands::parse_args(args: &[String]) -> Result<Command, String>` | the words typed into a command |
| `commands::list` and `commands::remove` | the numbered table, and taking an entry out by its number |
| `commands::run(args, path) -> Result<String, String>` | the whole program: read, do, save, and the text to print |
| `report::totals_by_month`, `report::totals_by_category` and `report::report` | the totals, and the report's text |

Every function that can fail returns a `Result` whose error is a `String`, the message for people, word for word from the spec's table. Only `main` prints the message, on standard error, and exits. Nothing panics on bad input.

## The recipe once through: format_amount

Here is the recipe for the first function in the plan, step by step.

1. **Data**: an amount is cents, a whole number that is never negative, so a `u64`.
2. **Signature and purpose**: `pub fn format_amount(cents: u64) -> String`, which takes cents and gives back text, and `/// Cents written as money, with two decimal places: 1250 is 12.50.` As a `///` doc comment, the purpose statement stays above the function for good.
3. **Examples**, ordinary and awkward:

   | Cents | Working | Expected |
   | --- | --- | --- |
   | 1250 | 12 whole, 50 cents | `12.50` |
   | 1205 | 12 whole, 5 cents: the 5 needs a 0 in front | `12.05` |
   | 5 | 0 whole, 5 cents | `0.05` |
   | 65000 | 650 whole, 0 cents | `650.00` |

4. **Template and body**: the input is one number, with no fields or variants to walk through, so the body is one expression. The whole part is `cents / 100`, integer division from [[expressions-and-operators]], and the cents left over are `cents % 100`. `{:02}` prints a number at least two digits wide, filling with zeros, so 5 prints as `05`:

   ```rust
   pub fn format_amount(cents: u64) -> String {
       format!("{}.{:02}", cents / 100, cents % 100)
   }
   ```

5. **Tests**: the examples table, as `assert_eq!` lines in a test.

Press **Prepare the sandbox for this task** on the task at the end of this lesson. It makes the project in `~/lab/capstone/budget`, with `format_amount` already written as above, in `src/money.rs`. Open it with **Open in the editor**. `src/lib.rs` has one line, `pub mod money;`, and `src/main.rs` calls the library once, to show that the two are connected:

```rust
fn main() {
    println!("{}", budget::money::format_amount(1250));
}
```

```console runnable
$ cd ~/lab/capstone/budget
$ cargo run
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/budget`
12.50
```

`budget::money::format_amount` is the path from [[organizing-code]]: the library is named after the package, `budget`, and `money` is its module. The tests sit at the bottom of `money.rs`:

```rust
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn format_amount_writes_two_decimal_places() {
        assert_eq!(format_amount(1250), "12.50");
        assert_eq!(format_amount(1205), "12.05");
        assert_eq!(format_amount(5), "0.05");
        assert_eq!(format_amount(65000), "650.00");
    }
}
```

- `#[cfg(test)] mod tests` is a **test module**: a module, as in [[organizing-code]], that is built only by `cargo test` and left out of the program. [[testing]] said most Rust projects keep their tests in one like this.
- `use super::*;` brings every name from the file around it, `money.rs`, into the test module. Without it, `format_amount` is not in scope inside `tests`.

```console runnable
$ cargo test
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

running 1 test
test money::tests::format_amount_writes_two_decimal_places ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/budget-976bd2a089a05c95)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests budget

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`cargo test` ran three sets of tests: the library's, where the one test passed, `main.rs`'s, which has none, and the doc tests, examples inside doc comments, which this project does not have. The long number after `budget-` changes from machine to machine. The test's full name, `money::tests::format_amount_writes_two_decimal_places`, is the module path to it.

`money.rs` also has a small helper the plan needs in two places, `all_digits`, which says whether a piece of text is one or more digits and nothing else, and the start of the next function:

```rust
/// The amount of money written in `text`, such as `12.50`, in cents, or what is wrong with it.
pub fn parse_amount(text: &str) -> Result<u64, String> {
    todo!("the cents in {text:?}")
}
```

**`todo!`** is a placeholder for a body you have not written yet. The program builds with it, because `todo!` fits wherever any value is expected, and if it ever runs, the program panics with `not yet implemented:` and the message. It lets you write a signature and a purpose today and the body tomorrow.

## Examples before the body: parse_amount

`parse_amount` is the recipe's steps 1 and 2 done, and nothing else. Now step 3, its examples, straight from the spec:

| Text | Working | Expected |
| --- | --- | --- |
| `12.50` | 12 whole, 50 cents | `Ok(1250)` |
| `12` | no point: 12 whole, 0 cents | `Ok(1200)` |
| `12.5` | one decimal place is tenths: 5 tenths is 50 cents | `Ok(1250)` |
| `0.99` | | `Ok(99)` |
| `999999.99` | the largest the spec allows | `Ok(99999999)` |
| `12,50` | a comma is not a decimal point | an error |
| `12.345` | three decimal places | an error |
| `-3` and the empty text | not digits | an error |
| `0` | not more than 0 | an error |
| `1000000` | seven digits before the point | an error |

**Test first**, as [[testing]] taught, means writing those examples as tests now, before the body exists, so the tests describe exactly what the body must do. The ordinary examples become one test:

```rust
    #[test]
    fn parse_amount_reads_money() {
        assert_eq!(parse_amount("12.50"), Ok(1250));
        assert_eq!(parse_amount("12"), Ok(1200));
        assert_eq!(parse_amount("12.5"), Ok(1250));
        assert_eq!(parse_amount("0.99"), Ok(99));
        assert_eq!(parse_amount("999999.99"), Ok(99999999));
    }
```

`parse_amount` returns a `Result`, so each expected value is an `Ok`, as in [[errors-as-values]]. Add the test inside `mod tests`, under the first one, and run only the tests whose names contain `parse_amount`, by giving `cargo test` part of a name:

```console runnable
$ cargo test parse_amount
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

running 1 test
test money::tests::parse_amount_reads_money ... FAILED

failures:

---- money::tests::parse_amount_reads_money stdout ----

thread 'money::tests::parse_amount_reads_money' (1997575) panicked at src/money.rs:13:5:
not yet implemented: the cents in "12.50"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    money::tests::parse_amount_reads_money

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 1 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

The test failed at the first example, because `todo!` panicked: `not yet implemented: the cents in "12.50"`. That is exactly where test first wants you: a test that describes the job, failing because the job is not done. `1 filtered out` is the `format_amount` test, which did not run because its name does not contain `parse_amount`.

For the examples that must be errors, the exact message does not matter yet, only that there is one. `is_err()` is `true` for an `Err` of any kind, and `assert!` checks it:

```rust
        assert!(parse_amount("12,50").is_err());
```

The task below asks you for the rest. The next lesson writes the body that makes them pass.

## Check yourself

````quiz
id: why-cents
question: |
  Why does the tracker keep amounts as whole cents? What does this program print?

  ```rust
  fn main() {
      let total = 0.1 + 0.2;
      println!("{total}");
      let cents = 10 + 20;
      println!("{}.{:02}", cents / 100, cents % 100);
  }
  ```
shuffle: false
options:
  - text: "`0.30000000000000004`, then `0.30`"
    correct: true
  - text: "`0.3`, then `0.30`"
    why: "0.1 and 0.2 have no exact binary form, so their `f64` sum is a tiny bit more than 0.3, and `{}` shows every digit it needs."
  - text: "`0.30000000000000004`, then `0.3`"
    why: "`{:02}` prints the remainder, 30, at least two digits wide; it is already two digits, so it prints `30`, and the line is `0.30`."
explain: "Whole cents add up exactly. The spec's \"amounts are exact\" is why `format_amount` and `parse_amount` work in cents."
````

````quiz
id: trace-format
question: |
  What does this program print?

  ```rust
  fn main() {
      let cents = 1205;
      println!("{}.{:02}", cents / 100, cents % 100);
      println!("{}.{}", cents / 100, cents % 100);
      let cents = 7;
      println!("{}.{:02}", cents / 100, cents % 100);
  }
  ```
shuffle: false
options:
  - text: "`12.05`, `12.5` and `0.07`"
    correct: true
  - text: "`12.05`, `12.05` and `0.07`"
    why: "Without `:02`, the remainder 5 prints as `5`, so the second line is `12.5`: twelve and a half, the wrong amount. That is why the second example in the table is 1205."
  - text: "`12.05`, `12.5` and `.07`"
    why: "`7 / 100` is 0 in integer division, and `{}` prints the 0."
explain: "1205 / 100 is 12 and 1205 % 100 is 5. Only `{:02}` writes the 5 as `05`."
````

```quiz
id: remove-renumbers
question: "`budget list` shows entries 1 to 4. You run `budget remove 2`, then `budget list` again. What number does the entry that was number 4 have now?"
options:
  - text: "3"
    correct: true
  - text: "4"
    why: "The spec says the entries after the removed one move up one. A number is a place in today's list."
  - text: "2"
    why: "Only the entries after the removed one move, and each moves up by one: 3 becomes 2 and 4 becomes 3."
explain: "That is why `remove` asks for the number `list` shows now, not a number the entry keeps."
```

```quiz
id: comma-in-note
question: "The file has the line `2026-11-03,food,12.50,Lunch, with Sam`. What is the entry's note?"
options:
  - text: "`Lunch, with Sam`"
    correct: true
  - text: "`Lunch`"
    why: "That would drop the rest of the note. The spec splits a line at its first three commas only, so the note keeps its own."
  - text: "The line is an error: it has five fields"
    why: "Only the first three commas separate fields, because the note comes last."
explain: "Putting the one free-text field last is a choice the spec makes so that a note can hold anything but a line break."
```

```quiz
id: what-a-spec-says
question: Which of these belongs in a spec?
options:
  - text: "`remove` with a number past the end prints `there is no entry 7; the list has 3` and changes nothing"
    correct: true
  - text: "`remove` uses `Vec::remove` on the list of entries"
    why: "That is how the program does it, a choice inside the code. A spec says what the program does as seen from outside, so the code can change without the spec changing."
  - text: "`remove` should be fast"
    why: "Too vague to check. A spec says something a person can test the program against."
explain: "A spec describes behaviour you can check from outside: what you type, what it prints, what it keeps."
```

```command
id: test-by-name
question: In the tracker's folder, run only the tests whose names contain `parse_amount`.
accept: [cargo test parse_amount]
pattern: '^cargo test parse_amount$'
placeholder: cargo …
```

## Practice

The task's **Prepare the sandbox for this task** button makes `~/lab/capstone/budget` if it is not there, and never changes it once it is: everything you write in it stays, lesson after lesson.

```task
id: amount-tests
title: Write parse_amount's tests first
goal: |
  In `~/lab/capstone/budget/src/money.rs`, `parse_amount` is still `todo!`. Write its tests now, in the `tests` module: the ordinary examples from this lesson's table, which must give `Ok` with the right cents, and the awkward ones, which must be errors. Do not write the body yet.

  The checks swap in versions of `parse_amount` and run your tests against them: a right one, which they must pass, and three wrong ones, each missing one rule of the spec, which they must catch. Your tests catch a version when at least one of them fails.
hints:
  - "Add test functions inside `mod tests`, under the `format_amount` test, each with `#[test]` above it."
  - "`assert_eq!(parse_amount(\"12.50\"), Ok(1250));` checks an ordinary example; `assert!(parse_amount(\"12,50\").is_err());` checks one that must fail."
  - "Every row of the table is a rule. A version that takes `12.345`, `0` or `1000000` as money is wrong, so a test should say each of them is an error."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/spec.sh
checks:
  - name: Your tests pass with a parse_amount that is right
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget money.rs '' parse_amount <<'RS'
      @include shared/sol/bug-amount-ok.rs
      RS
    match: '[1-9][0-9]* passed, 0 failed'
  - name: Your tests catch a parse_amount that takes 12.345 as 12.34
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget money.rs '' parse_amount <<'RS'
      @include shared/sol/bug-amount-three-places.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
  - name: Your tests catch a parse_amount that takes 0 as money
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget money.rs '' parse_amount <<'RS'
      @include shared/sol/bug-amount-zero.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
  - name: Your tests catch a parse_amount that takes 1000000 as money
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget money.rs '' parse_amount <<'RS'
      @include shared/sol/bug-amount-too-large.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/money.rs <<'RS'
  @include shared/sol/money-1.rs
  RS
  cargo test parse_amount
```

````mistakes
- **Leaving out `use super::*;`.** The test module is a module of its own, so it does not see the file's functions by itself. Every call in it is an error, nine of them here, each like the first:

  ```console
  $ cargo test
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0425]: cannot find function `format_amount` in this scope
    --> src/money.rs:22:20
     |
  22 |         assert_eq!(format_amount(1250), "12.50");
     |                    ^^^^^^^^^^^^^ not found in this scope
     |
  help: consider importing this function
     |
  20 +     use crate::money::format_amount;
     |
  ```

  The help would work, one name at a time; `use super::*;` brings them all in at once.
- **Comparing a `Result` with a number.** `parse_amount` gives back a `Result`, never a bare number:

  ```console
  $ cargo test
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0308]: mismatched types
    --> src/money.rs:30:43
     |
  30 |         assert_eq!(parse_amount("12.50"), 1250);
     |                                           ^^^^ expected `Result<u64, String>`, found integer
     |
     = note: expected enum `Result<u64, String>`
                found type `{integer}`
  help: try wrapping the expression in `Ok`
     |
  30 |         assert_eq!(parse_amount("12.50"), Ok(1250));
     |                                           +++    +

  For more information about this error, try `rustc --explain E0308`.
  error: could not compile `budget` (lib test) due to 1 previous error
  ```

- **Comparing an error with a `&str`.** The error is a `String`, and `"..."` is a `&str`, so `Err("...")` is the wrong type of `Result`:

  ```console
  $ cargo test
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0308]: mismatched types
    --> src/money.rs:30:39
     |
  30 |         assert_eq!(parse_amount("0"), Err("amount `0` must be more than 0.00"));
     |                                       ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected `Result<u64, String>`, found `Result<_, &str>`
     |
     = note: expected enum `Result<u64, String>`
                found enum `Result<_, &str>`

  For more information about this error, try `rustc --explain E0308`.
  error: could not compile `budget` (lib test) due to 1 previous error
  ```

  Write ``Err("amount `0` must be more than 0.00".to_string())``, or check only that it is an error with `is_err()`.
- **Writing the body first "to see if it works".** Then the tests only check what the body already does. Written first, from the spec, they check what it must do.
- **Testing only the ordinary examples.** A `parse_amount` that turns everything into some number passes them all. The awkward examples are the ones that catch wrong versions.
````

## Words from this lesson

- **spec** (**specification**): a written description of what a program must do, seen from outside: what you type, what it prints and keeps, and what happens when something is wrong.
- **budget tracker**: the program this module builds, which records money spent and reports where it went.
- **entry**: one thing money was spent on: a date, a category, an amount and a note.
- **restate**: say what a problem asks in your own words, with its inputs and outputs.
- **cents**: hundredths of a unit of money; the tracker keeps every amount as a whole number of them, so sums are exact.
- **design recipe**: six steps in order for every function: data, signature and purpose, examples, template, body, tests.
- **signature**: a function's name, what it takes and what it gives back.
- **purpose statement**: one sentence saying what a function computes, kept as its `///` doc comment.
- **library** and **binary**: the logic in `lib.rs` and its modules, and the thin `main.rs` that connects it to the terminal.
- **test module**: a `#[cfg(test)] mod tests` block, built only by `cargo test`.
- **`todo!`**: a placeholder body that builds and panics with `not yet implemented` if it runs.
- **test first**: writing a function's tests from its examples before writing its body.
