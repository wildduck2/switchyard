---
id: the-commands
title: The commands
summary: "The parts can read and write entries, and nothing yet connects them to what you type. This lesson turns the words after `budget` into a Command enum, writes the numbered list and removal by number, ties everything together in one run function in the library, and leaves main.rs three jobs: read the words, print the result, and report failure on standard error with exit code 1."
minutes: 50
objectives:
  - Turn the words typed after the program's name into a command, and refuse wrong words with the spec's message
  - Print the numbered list in columns, and take an entry out by the number the list shows
  - Tie the parts together in run, so that a failed command never changes the file
  - Keep main to reading the arguments and reporting the result, with an exit code
sources:
  - title: Function std::env::args
    url: https://doc.rust-lang.org/std/env/fn.args.html
  - title: Function std::process::exit
    url: https://doc.rust-lang.org/std/process/fn.exit.html
  - title: Module std::fmt, Width and Fill / Alignment
    url: https://doc.rust-lang.org/std/fmt/index.html#width
  - title: Struct std::vec::Vec, remove
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#method.remove
resources:
  - title: The Rust Programming Language, Writing Error Messages to Standard Error
    url: https://doc.rust-lang.org/book/ch12-06-writing-to-stderr-instead-of-stdout.html
    kind: book
    note: Why errors go to standard error, and how to see the difference with a redirect.
  - title: Rust by Example, Program arguments
    url: https://doc.rust-lang.org/rust-by-example/std_misc/arg.html
    kind: guide
    note: Reading `env::args` and matching on the words, in a small program you can run.
---

## Connecting the parts

The tracker can read a date, a category and an amount, and it can load and save a file of entries. Nothing yet connects any of that to what you type. This lesson does, in three layers: the words become a **command**, a value that says what to do; one function, `run`, does it; and `main` connects `run` to the terminal. It all goes in a new module, `src/commands.rs`, with `pub mod commands;` in `src/lib.rs`, except `main`, which is in `src/main.rs`.

## Words into a command

A command is one of a few kinds, and some carry data: `add` carries the entry to add, `remove` the number to remove, and `list` nothing. That is an enum whose variants carry data, from [[enums-and-options]]:

```rust
use crate::entry::{Category, Date, Entry};
use crate::money::parse_amount;

/// What the person asked the tracker to do.
#[derive(Debug, PartialEq)]
pub enum Command {
    Add(Entry),
    List,
    Remove(usize),
}
```

`report` joins it in the next lesson. Reading the words into a `Command` is all checking and no doing, so it can be tested without a file: a `Command::Add` already holds an `Entry` that is right, and nothing has been saved yet. **`usize`** is the type Rust uses for positions and counts in a list, from [[lists]], so an entry number is one.

The words come in as a list of `String`s, the arguments from [[input-and-output]] without the program's own name:

```text
budget  add      2026-11-03  food     12.50    Lunch  with  Sam
        args[0]  args[1]     args[2]  args[3]  args[4..] = ["Lunch", "with", "Sam"]
```

```rust
/// The command that `args`, the words typed after the program's name, ask for, or what is wrong
/// with them.
pub fn parse_args(args: &[String]) -> Result<Command, String> {
    if args.len() == 0 {
        return Err("no command given".to_string());
    }
    match args[0].as_str() {
        "add" => {
            if args.len() < 4 {
                return Err("add needs a date, a category and an amount".to_string());
            }
            let date = Date::parse(&args[1])?;
            let category = Category::parse(&args[2])?;
            let amount = parse_amount(&args[3])?;
            let note = args[4..].join(" ");
            Ok(Command::Add(Entry {
                date,
                category,
                amount,
                note,
            }))
        }
        other => Err(format!("unknown command `{other}`")),
    }
}
```

- The empty list has no `args[0]`, and indexing past the end panics, as in [[lists]], so the empty case comes first.
- `args[0]` is a `String`, and the arms are `&str`s. `as_str()` gives a `&str` view of the `String`, which `match` can compare with them.
- `args[4..]` is a slice of every word from the fifth on, and `join(" ")` puts them back together with a space between each. With no words after the amount, the slice is empty, and so is the note.
- `other` is a pattern that matches anything and names it, so the message can say what was typed.

The `list` and `remove` arms are the first task. `list` takes nothing after it. `remove` takes exactly one word, which must be a whole number from 1: `parse::<usize>()` refuses `two` and `-1`, and a match guard, as in the last lesson, refuses 0.

## The list and removing

`list` makes the table the spec shows. Each line is a `format!` with widths, from [[values-and-types]]: `{:>3}` puts the number on the right of 3 places, `{:<9}` puts the category on the left of 9, the width of `transport`, and `{:>9}` puts the amount on the right of 9, so the decimal points line up:

```text
{:>3}  {}          {:<9}      {:>9}  {}
  1  2026-11-01  rent          650.00  November rent
  3  2026-11-04  transport       2.75
```

With an empty note, the line would end in two spaces, so `list` takes them off with `trim_end()` before adding the line break. Its signature takes a slice, `pub fn list(entries: &[Entry]) -> String`, since it only reads them.

`remove` needs to change the list, so it borrows it to change, `&mut`, as in [[memory-and-ownership]]: `pub fn remove(entries: &mut Vec<Entry>, number: usize) -> Result<Entry, String>`. The number people see starts at 1, and a `Vec`'s positions at 0, so entry `number` is at position `number - 1`. `Vec::remove` takes the item out, moves the ones after it up, which is exactly the spec's renumbering, and gives back what it took. It panics for a position past the end, so `remove` checks first and gives back the spec's error instead: ``there is no entry 7; the list has 3``.

## run: doing the command

`run` is the whole program in one function, in the library, where tests can call it:

```rust
use crate::store::{load, save};

/// Carries out what `args` ask for on the entries in the file at `path`, and returns the text to
/// print.
pub fn run(args: &[String], path: &str) -> Result<String, String> {
    let command = parse_args(args)?;
    let mut entries = load(path)?;
    match command {
        Command::Add(entry) => {
            let text = format!("added: {}\n", entry.describe());
            entries.push(entry);
            save(path, &entries)?;
            Ok(text)
        }
        Command::List => Ok(list(&entries)),
        Command::Remove(number) => todo!("remove entry {number}, save, and say what was removed"),
    }
}
```

The order is the point:

1. **Read the words first.** A wrong command fails before the file is even read.
2. **Load.** A file with a bad line fails here, before anything is changed.
3. **Do the command.** `add` describes the entry before pushing it, because `push` moves the entry into the list, and after that the name `entry` cannot be used, as in [[memory-and-ownership]].
4. **Save only when something changed**, and only after the command worked.
5. **Give back the text to print**, each line ending with `\n`, without printing it: `run` decides what to say, and `main` decides where it goes.

Every `?` leaves `run` early with the error, before step 4, and that is how the spec's "the tracker changes nothing" holds on every error at once. `path` is a parameter rather than `"budget.txt"` written inside, so a test can run the whole program on a file of its own. The `Remove` arm is yours, in the third task: `remove`, then `save`, then the text `removed: ` and the entry.

## main: the thin part

```rust
use std::env;
use std::process;

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    match budget::commands::run(&args, "budget.txt") {
        Ok(text) => print!("{text}"),
        Err(message) => {
            eprintln!("budget: {message}");
            process::exit(1);
        }
    }
}
```

- `env::args()` gives the words the program was started with, its own name first, as [[input-and-output]] showed. `skip(1)` leaves out the name, and `collect()` gathers the rest into a `Vec<String>`.
- `print!`, not `println!`: the text from `run` already ends with a line break.
- `eprintln!` prints to standard error, and `process::exit(1)` ends the program with exit code 1, which says to the shell, or to a script that ran it, that it failed. Reaching the end of `main` exits with 0.

There is nothing in `main` left to test: every decision is in `run`.

## Trying it

With all three tasks done, the tracker works, apart from `report`. Run it in `~/lab/capstone/budget`, where it keeps its `budget.txt`. The words after `--` go to the program instead of to Cargo, and `-q` hides Cargo's own lines after the first run:

```console runnable
$ cd ~/lab/capstone/budget
$ cargo run -- list
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.26s
     Running `target/debug/budget list`
no entries yet
$ cargo run -q -- add 2026-11-01 rent 650 November rent
added: 2026-11-01 rent 650.00 November rent
$ cargo run -q -- add 2026-11-03 food 12.5 Lunch with Sam
added: 2026-11-03 food 12.50 Lunch with Sam
$ cargo run -q -- add 2026-11-04 transport 2.75
added: 2026-11-04 transport 2.75
$ cargo run -q -- list
  1  2026-11-01  rent          650.00  November rent
  2  2026-11-03  food           12.50  Lunch with Sam
  3  2026-11-04  transport       2.75
$ cargo run -q -- remove 2
removed: 2026-11-03 food 12.50 Lunch with Sam
$ cargo run -q -- list
  1  2026-11-01  rent          650.00  November rent
  2  2026-11-04  transport       2.75
$ cat budget.txt
2026-11-01,rent,650.00,November rent
2026-11-04,transport,2.75,
```

And when something is wrong, the message and the exit code, which `echo $?` prints, as in [[input-and-output]]:

```console runnable
$ cargo run -q -- remove 5
budget: there is no entry 5; the list has 2
$ echo $?
1
$ cargo run -q -- list
  1  2026-11-01  rent          650.00  November rent
  2  2026-11-04  transport       2.75
$ echo $?
0
$ cargo run -q -- lst 2>/dev/null
$ echo $?
1
```

`2>/dev/null` sends standard error nowhere, and nothing is left on the screen: the message went to standard error, not standard output, as the spec says. The list is unchanged after the failed `remove`.

## Check yourself

````quiz
id: note-slice
question: |
  What does this program print?

  ```rust
  fn main() {
      let words = ["add", "2026-11-03", "food", "12.50", "Lunch", "with", "Sam"];
      let args: Vec<String> = words.iter().map(|word| word.to_string()).collect();
      println!("{}", args[4..].join(" "));
      println!("{:?}", args[7..].join(" "));
      println!("{}", args.len());
  }
  ```
shuffle: false
options:
  - text: "`Lunch with Sam`, then `\"\"`, then `7`"
    correct: true
  - text: "`Lunch with Sam`, then it panics"
    why: "`args[7..]` with 7 words is the empty slice after the last one, which is allowed. Only a start past the end, such as `args[8..]`, panics."
  - text: "`Lunchwithsam`, then `\"\"`, then `7`"
    why: "`join(\" \")` puts a space between each pair of words."
explain: "That is how `add` with no words after the amount gets an empty note without a special case."
````

````quiz
id: widths
question: |
  What does this program print?

  ```rust
  fn main() {
      println!("[{:>3}] [{:<9}] [{:>9}]", 1, "food", "12.50");
      println!("[{:>3}] [{:<9}] [{:>9}]", 12, "transport", "650.00");
  }
  ```
shuffle: false
options:
  - text: "`[  1] [food     ] [    12.50]` and `[ 12] [transport] [   650.00]`"
    correct: true
  - text: "`[1  ] [     food] [12.50    ]` and `[12 ] [transport] [650.00   ]`"
    why: "`>` puts the value on the right of its width and `<` on the left; these are the other way round."
  - text: "`[1] [food] [12.50]` and `[12] [transport] [650.00]`"
    why: "A width fills with spaces up to that many characters, so the columns line up."
explain: "Right-aligned amounts put their decimal points under each other, as in the spec's list."
````

````quiz
id: entry-number
question: |
  What does this program print?

  ```rust
  fn main() {
      for word in ["3", "0", "-1", "two"] {
          match word.parse::<usize>() {
              Ok(number) if number >= 1 => println!("{word}: entry {number}"),
              _ => println!("{word}: not an entry number"),
          }
      }
  }
  ```
shuffle: false
options:
  - text: "`3: entry 3`, then `not an entry number` for `0`, `-1` and `two`"
    correct: true
  - text: "`3: entry 3` and `0: entry 0`, then `not an entry number` for `-1` and `two`"
    why: "`\"0\".parse::<usize>()` is `Ok(0)`, but the guard `number >= 1` fails, so the `_` arm runs."
  - text: "It does not build: a `usize` cannot be negative"
    why: "It builds. `\"-1\".parse::<usize>()` is an `Err` at run time, because a `usize` has no negative numbers."
explain: "`parse` refuses what is not a whole number of the type; the guard refuses the one number the spec does not allow."
````

````quiz
id: vec-remove
question: |
  What does this program print?

  ```rust
  fn main() {
      let mut notes = vec!["rent", "lunch", "bus", "market"];
      let number = 3;
      let removed = notes.remove(number - 1);
      println!("{removed} {notes:?}");
  }
  ```
shuffle: false
options:
  - text: "`bus [\"rent\", \"lunch\", \"market\"]`"
    correct: true
  - text: "`market [\"rent\", \"lunch\", \"bus\"]`"
    why: "That is position 3, the fourth item. Entry 3 is at position 2."
  - text: "`bus [\"rent\", \"lunch\", \"\", \"market\"]`"
    why: "`remove` takes the item out and moves the ones after it up; no gap is left."
explain: "`Vec::remove` gives back what it took, so `remove` can say `removed:` and which entry."
````

```quiz
id: nothing-changes
question: "`budget.txt` has two entries. You run `budget add 2026-11-05 toys 5`. What happens to the file?"
options:
  - text: Nothing; `parse_args` refuses `toys` before the file is even read
    correct: true
  - text: The entry is saved with the category `other`
    why: "The tracker never guesses. An unknown category is an error, with the list of the right ones."
  - text: The file is read and saved again, unchanged
    why: "`run` reads the words first, and its `?` returns at the first error, before `load` and long before `save`."
explain: "Checking everything before doing anything is what makes \"the tracker changes nothing\" true for every error."
```

## Practice

The three tasks work in `~/lab/capstone/budget`, as the last lesson left it. If you skipped a task there, finish it first; or move your folder aside (`mv ~/lab/capstone/budget ~/lab/capstone/budget-before-commands`) and press **Prepare the sandbox for this task**, which makes the course's version only when the folder is missing.

```task
id: parse-args
title: Words into a command
goal: |
  Make `src/commands.rs` with the `Command` enum and `parse_args` from this lesson, add `pub mod commands;` to `src/lib.rs`, and add the two missing arms: `list`, which takes nothing after it, and `remove`, which takes exactly one whole number from 1. Each wrong use gives the spec's message.
hints:
  - "`\"list\" => { if args.len() > 1 { return Err(...); } Ok(Command::List) }`"
  - "`\"remove\"`: check `args.len() != 2` first, then `match args[1].parse::<usize>()` with `Ok(number) if number >= 1 => Ok(Command::Remove(number))` and `_ => Err(format!(...))`."
  - "The messages are in the spec's table: `list takes nothing after it`, `remove needs one entry number` and ``entry number `two` should be a whole number from 1``."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/commands.sh
checks:
  - name: add reads its entry, note and all
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::commands::{parse_args, Command};
      use budget::entry::{Category, Date, Entry};
      fn words(text: &str) -> Vec<String> { text.split(' ').map(|word| word.to_string()).collect() }
      #[test]
      fn add() {
          assert_eq!(parse_args(&words("add 2026-11-03 food 12.50 Lunch with Sam")), Ok(Command::Add(Entry { date: Date { year: 2026, month: 11, day: 3 }, category: Category::Food, amount: 1250, note: "Lunch with Sam".to_string() })));
          assert_eq!(parse_args(&words("add 2026-11-04 transport 2.75")), Ok(Command::Add(Entry { date: Date { year: 2026, month: 11, day: 4 }, category: Category::Transport, amount: 275, note: String::new() })));
      }
      #[test]
      fn add_errors() {
          assert_eq!(parse_args(&words("add 2026-11-03 food")), Err("add needs a date, a category and an amount".to_string()));
          assert_eq!(parse_args(&words("add")), Err("add needs a date, a category and an amount".to_string()));
          assert_eq!(parse_args(&words("add 2026-11-03 toys 5")), Err("unknown category `toys` (use food, rent, transport, bills, fun or other)".to_string()));
          assert_eq!(parse_args(&words("add 3/11/2026 food 5")), Err("date `3/11/2026` should look like 2026-11-03".to_string()));
          assert_eq!(parse_args(&words("add 2026-11-03 food 12,50")), Err("amount `12,50` should look like 12.50".to_string()));
      }
      RS
    expect: ok
  - name: list and remove read their words, and refuse wrong ones
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::commands::{parse_args, Command};
      fn words(text: &str) -> Vec<String> { text.split(' ').map(|word| word.to_string()).collect() }
      #[test]
      fn list_and_remove() {
          assert_eq!(parse_args(&words("list")), Ok(Command::List));
          assert_eq!(parse_args(&words("list all")), Err("list takes nothing after it".to_string()));
          assert_eq!(parse_args(&words("remove 2")), Ok(Command::Remove(2)));
          assert_eq!(parse_args(&words("remove")), Err("remove needs one entry number".to_string()));
          assert_eq!(parse_args(&words("remove 1 2")), Err("remove needs one entry number".to_string()));
          for word in ["two", "0", "-1", "1.5"] {
              assert_eq!(parse_args(&words(&format!("remove {word}"))), Err(format!("entry number `{word}` should be a whole number from 1")));
          }
      }
      RS
    expect: ok
  - name: No command, or one the tracker does not know, is an error
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::commands::parse_args;
      fn words(text: &str) -> Vec<String> { text.split(' ').map(|word| word.to_string()).collect() }
      #[test]
      fn no_or_unknown_command() {
          assert_eq!(parse_args(&[]), Err("no command given".to_string()));
          assert_eq!(parse_args(&words("lst")), Err("unknown command `lst`".to_string()));
          assert_eq!(parse_args(&words("LIST")), Err("unknown command `LIST`".to_string()));
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-9.rs
  RS
  cat > src/commands.rs <<'RS'
  @include shared/sol/commands-9.rs
  RS
  cargo test commands
```

```task
id: list-and-remove
title: The list, and removing by number
goal: |
  Add `pub fn list(entries: &[Entry]) -> String` and `pub fn remove(entries: &mut Vec<Entry>, number: usize) -> Result<Entry, String>` to `src/commands.rs`. `list` gives back the spec's table, one line per entry with no spaces at the end, each line ending in a line break, or `no entries yet` and a line break. `remove` takes entry `number`, counting from 1, out of the list and gives it back, or, for a number that is not in the list, changes nothing and gives back ``there is no entry 7; the list has 3``.
hints:
  - "`format!(\"{:>3}  {}  {:<9}  {:>9}  {}\", index + 1, ...)`: two spaces between columns."
  - "`for (index, entry) in entries.iter().enumerate()`, and `text.push_str(line.trim_end())` then `text.push('\\n')`."
  - "In `remove`, check `number < 1 || number > entries.len()` before `entries.remove(number - 1)`. `list` needs `format_amount`: `use crate::money::{format_amount, parse_amount};`."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/commands.sh
checks:
  - name: list writes the spec's table
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::commands::list;
      use budget::store::parse_file;
      #[test]
      fn lists() {
          assert_eq!(list(&[]), "no entries yet\n");
          let entries = parse_file("2026-11-01,rent,650.00,November rent\n2026-11-03,food,12.50,Lunch with Sam\n2026-11-04,transport,2.75,\n").unwrap();
          assert_eq!(list(&entries), "  1  2026-11-01  rent          650.00  November rent\n  2  2026-11-03  food           12.50  Lunch with Sam\n  3  2026-11-04  transport       2.75\n");
      }
      RS
    expect: ok
  - name: remove takes out entry N, counting from 1
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::commands::remove;
      use budget::store::parse_file;
      #[test]
      fn removes() {
          let mut entries = parse_file("2026-11-01,rent,650.00,A\n2026-11-03,food,12.50,B\n2026-11-04,transport,2.75,C\n").unwrap();
          assert_eq!(remove(&mut entries, 2).unwrap().note, "B");
          assert_eq!(entries.len(), 2);
          assert_eq!(entries[1].note, "C");
          assert_eq!(remove(&mut entries, 2).unwrap().note, "C");
          assert_eq!(remove(&mut entries, 1).unwrap().note, "A");
          assert!(entries.is_empty());
      }
      RS
    expect: ok
  - name: remove of a number that is not in the list changes nothing and says why
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::commands::remove;
      use budget::store::parse_file;
      #[test]
      fn remove_errors() {
          let mut entries = parse_file("2026-11-01,rent,650.00,A\n2026-11-03,food,12.50,B\n2026-11-04,transport,2.75,C\n").unwrap();
          assert_eq!(remove(&mut entries, 7), Err("there is no entry 7; the list has 3".to_string()));
          assert_eq!(remove(&mut entries, 4), Err("there is no entry 4; the list has 3".to_string()));
          assert_eq!(remove(&mut entries, 0), Err("there is no entry 0; the list has 3".to_string()));
          assert_eq!(entries.len(), 3);
          let mut none = Vec::new();
          assert_eq!(remove(&mut none, 1), Err("there is no entry 1; the list has 0".to_string()));
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-9.rs
  RS
  cat > src/commands.rs <<'RS'
  @include shared/sol/commands-10.rs
  RS
  cargo test commands
```

```task
id: run-it
title: Run the tracker
goal: |
  Add `pub fn run(args: &[String], path: &str) -> Result<String, String>` to `src/commands.rs`, with its `Remove` arm, which removes the entry, saves, and gives back `removed: ` and the entry. Then replace `src/main.rs` with the `main` from this lesson. The checks run the program in a folder of their own, with a `budget.txt` they write first, and look at what it prints, its exit code, and the file it leaves.
hints:
  - "The `Remove` arm: `let entry = remove(&mut entries, number)?;`, then `save(path, &entries)?;`, then `Ok(format!(\"removed: {}\\n\", entry.describe()))`."
  - "`run` needs `use crate::store::{load, save};` at the top of `commands.rs`."
  - "`main` prints `run`'s text with `print!`, since it ends with a line break, and an error with `eprintln!(\"budget: {message}\")` and `process::exit(1)`."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/commands.sh
checks:
  - name: add says what it added, and saves it after the entries already there
    run: |
      @include shared/bt.sh
      printf '2026-11-01,rent,650.00,November rent\n' | bt out /home/learner/lab/capstone/budget add 2026-11-03 food 12.5 Lunch with Sam
      printf '2026-11-01,rent,650.00,November rent\n' | bt file /home/learner/lab/capstone/budget add 2026-11-03 food 12.5 Lunch with Sam
      printf '' | bt file /home/learner/lab/capstone/budget add 2026-11-04 transport 2.75
    expect: |-
      added: 2026-11-03 food 12.50 Lunch with Sam
      2026-11-01,rent,650.00,November rent
      2026-11-03,food,12.50,Lunch with Sam
      2026-11-04,transport,2.75,
  - name: list prints the table, or no entries yet
    run: |
      @include shared/bt.sh
      printf '2026-11-01,rent,650.00,November rent\n\n2026-11-04,transport,2.75,\n' | bt out /home/learner/lab/capstone/budget list
      printf '' | bt out /home/learner/lab/capstone/budget list
    expect: |-
      1  2026-11-01  rent          650.00  November rent
        2  2026-11-04  transport       2.75
      no entries yet
  - name: remove says what it removed, and saves the rest
    run: |
      @include shared/bt.sh
      printf '2026-11-01,rent,650.00,A\n2026-11-03,food,12.50,B\n2026-11-04,transport,2.75,C\n' | bt out /home/learner/lab/capstone/budget remove 2
      printf '2026-11-01,rent,650.00,A\n2026-11-03,food,12.50,B\n2026-11-04,transport,2.75,C\n' | bt file /home/learner/lab/capstone/budget remove 2
    expect: |-
      removed: 2026-11-03 food 12.50 B
      2026-11-01,rent,650.00,A
      2026-11-04,transport,2.75,C
  - name: An error goes to standard error after budget, with exit code 1
    run: |
      @include shared/bt.sh
      printf '2026-11-01,rent,650.00,A\n' | bt err /home/learner/lab/capstone/budget remove 9
      printf '' | bt err /home/learner/lab/capstone/budget lst
      printf '2026-11-01,rent,650.00,A\nbad\n' | bt err /home/learner/lab/capstone/budget list
      printf '' | bt err /home/learner/lab/capstone/budget list
    expect: |-
      budget: there is no entry 9; the list has 1
      exit 1
      budget: unknown command `lst`
      exit 1
      budget: budget.txt line 2: a line needs 4 fields separated by commas, found 1
      exit 1
      exit 0
  - name: After an error, nothing is printed on standard output and the file is unchanged
    run: |
      @include shared/bt.sh
      printf '2026-11-01,rent,650.00,A\n' | bt out /home/learner/lab/capstone/budget remove 9 | wc -c
      printf '2026-11-01,rent,650.00,A\n' | bt file /home/learner/lab/capstone/budget add 2026-11-03 toys 5
      printf '' | bt file /home/learner/lab/capstone/budget add 2026-11-03 food 0
    expect: |-
      0
      2026-11-01,rent,650.00,A
      no budget.txt
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-9.rs
  RS
  cat > src/commands.rs <<'RS'
  @include shared/sol/commands-11.rs
  RS
  cat > src/main.rs <<'RS'
  @include shared/sol/main-11.rs
  RS
  cargo run -q -- list
```

````mistakes
- **Matching a `String` against words in quotes.** The arms are `&str`s and `args[0]` is a `String`, two different types. The first of the errors, one for each arm:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0308]: mismatched types
    --> src/commands.rs:20:9
     |
  19 |     match args[0] {
     |           ------- this expression has type `String`
  20 |         "add" => {
     |         ^^^^^ expected `String`, found `&str`
     |
  help: consider converting the `String` to a `&str` using `.as_str()`
     |
  19 |     match args[0].as_str() {
     |                  +++++++++
  ```

- **`entries.remove(number)` instead of `number - 1`.** Every `remove` takes out the entry after the one asked for, and the last one panics instead of being removed:

  ```console
  $ cargo run -q -- remove 2

  thread 'main' (1249868) panicked at src/commands.rs:86:16:
  removal index (is 2) should be < len (is 2)
  note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
  ```

  The off-by-one error from [[repetition]], between a person's count from 1 and a list's from 0.
- **`println!` in `main`.** `run`'s text already ends with a line break, so `println!` adds a second, an empty line under every result:

  ```console
  $ cargo run -q -- list
    1  2026-11-01  rent          650.00  November rent
    2  2026-11-04  transport       2.75

  ```

- **Forgetting `skip(1)`.** Then the program's own name is the first word, and it is not a command:

  ```console
  $ cargo run -q -- list
  budget: unknown command `target/debug/budget`
  ```

- **Printing the error with `println!`.** It looks the same in the terminal, but a script that keeps a program's output, with `>` or a pipe, would keep the error as if it were a result. Errors go to standard error, with `eprintln!`, and `2>/dev/null` shows the difference.
- **Saving before checking.** A `save` before `remove` has said yes would write the file even when the number is wrong. Do the command, then save.
````

## Words from this lesson

- **command**: a value that says what the program was asked to do, here the `Command` enum.
- **`usize`**: the type Rust uses for positions and counts in a list.
- **`as_str()`**: gives a `&str` view of a `String`, for a `match` against words in quotes.
- **`join`**: puts a list of strings together into one, with the given text between each.
- **`trim_end()`**: takes the spaces off the end of a piece of text.
- **`process::exit`**: ends the program at once with the given exit code.
- **`--`**: after `cargo run`, marks where Cargo's own options end and the program's words begin.
