---
id: saving-and-loading
title: Saving and loading
summary: "A tracker that forgets everything when it stops is no use, so the entries live in budget.txt, and whatever the tracker writes there it must read back exactly. This lesson writes the file format both ways, one line and then the whole file, with the line number in any error, then the two thin functions that touch the disk, where a missing file holds no entries."
minutes: 45
objectives:
  - Turn one line of the file into an entry and back, so that what is written reads back the same
  - Read the text of a whole file into entries, skipping blank lines and naming a bad line by its number
  - Load entries from a file that may not exist yet, and save them back
  - Keep the code that touches the disk apart from the code that only computes, and test each
sources:
  - title: Primitive type str, splitn
    url: https://doc.rust-lang.org/std/primitive.str.html#method.splitn
  - title: Primitive type str, lines
    url: https://doc.rust-lang.org/std/primitive.str.html#method.lines
  - title: Function std::fs::read_to_string
    url: https://doc.rust-lang.org/std/fs/fn.read_to_string.html
  - title: Function std::fs::write
    url: https://doc.rust-lang.org/std/fs/fn.write.html
  - title: Enum std::io::ErrorKind
    url: https://doc.rust-lang.org/std/io/enum.ErrorKind.html
resources:
  - title: Rust by Example, File I/O
    url: https://doc.rust-lang.org/rust-by-example/std_misc/file.html
    kind: guide
    note: Opening, creating and reading files, with the errors each can give.
  - title: The Rust Programming Language, Reading a File
    url: https://doc.rust-lang.org/book/ch12-02-reading-a-file.html
    kind: book
    note: The Book's own command-line project reading its file, the step this lesson takes for the tracker.
---

## A tracker that remembers

Each time you run `budget`, it is a new program that starts with nothing and stops when the command is done. Everything it knows between runs is in `budget.txt`. So the file is the tracker's memory, and the code that reads and writes it decides whether your records survive. The **file format**, the exact way the program writes its data in the file, is a promise: whatever the program writes, it must be able to read back, exactly, next time.

This lesson's code goes in a new module, `src/store.rs`, with `pub mod store;` added to `src/lib.rs`, and works in four layers, from one line up to the disk:

```text
  budget.txt on disk
        |  load: fs::read_to_string            ^  save: fs::write
        v                                      |
  the file's text, "2026-11-01,rent,650.00,November rent\n2026-11-03,..."
        |  parse_file: line by line            ^  to_file: a line each, each with \n
        v                                      |
  each line, "2026-11-03,food,12.50,Lunch"
        |  parse_line                          ^  to_line
        v                                      |
  Entry { date, category, amount, note }  ----+
```

Only the top layer touches the disk. The three below it take text and give back entries, or the other way, and nothing else: they are **pure functions**, from [[functions]], and pure functions are the easy ones to test, because a test hands them text and checks what comes back.

## One line: parse_line and to_line

A line has four fields separated by commas, and the note, the last one, may hold commas of its own. `split(',')` would cut the note too. **`splitn(4, ',')`** splits at most 3 times, into at most 4 pieces, so everything after the third comma stays in the fourth piece, commas and all:

```text
"2026-11-03,food,12.50,Lunch, with Sam"
            splitn(4, ',')
["2026-11-03", "food", "12.50", "Lunch, with Sam"]
   Date::parse  Category::parse  parse_amount  the note, as it is
```

```rust
use crate::entry::{Category, Date, Entry};
use crate::money::{format_amount, parse_amount};

/// The entry on one line of the file, such as `2026-11-03,food,12.50,Lunch`, or what is wrong
/// with the line.
pub fn parse_line(line: &str) -> Result<Entry, String> {
    let fields: Vec<&str> = line.splitn(4, ',').collect();
    if fields.len() != 4 {
        return Err(format!(
            "a line needs 4 fields separated by commas, found {}",
            fields.len()
        ));
    }
    let date = Date::parse(fields[0])?;
    let category = Category::parse(fields[1])?;
    let amount = parse_amount(fields[2])?;
    let note = fields[3].to_string();
    Ok(Entry {
        date,
        category,
        amount,
        note,
    })
}
```

- With fewer than three commas there are fewer than four pieces, and the message says how many it found.
- `?`, from [[errors-as-values]]: if `Date::parse` gives back an `Err`, `parse_line` returns that same `Err` at once; if it gives back `Ok`, `?` takes the date out of it. The three `parse` functions from the last lesson already have the spec's messages, so `parse_line` passes them up untouched.
- `Entry { date, category, amount, note }` is the struct shorthand from [[structs]]: a field and a variable with the same name are written once.

`to_line` goes the other way: the date with `to_text`, the category with `name`, the amount with `format_amount` and the note, joined with commas by `format!`. That gives a **round trip**: an entry written with `to_line` and read back with `parse_line` is the same entry. The course's test for it:

```rust
    #[test]
    fn a_line_and_back() {
        let line = "2026-11-03,food,12.50,Lunch, with Sam";
        let entry = parse_line(line).unwrap();
        assert_eq!(entry.amount, 1250);
        assert_eq!(entry.note, "Lunch, with Sam");
        assert_eq!(to_line(&entry), line);
        assert!(parse_line("2026-11-03,food").is_err());
    }
```

```console runnable
$ cargo test line
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

running 1 test
test store::tests::a_line_and_back ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 7 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/budget-976bd2a089a05c95)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

```

A `.unwrap()` in a test is fine: if the line does not parse, the test panics, and a panicking test fails, which is what it should do. The text does not always come back byte for byte: a line written by hand as `2026-11-01,rent,650,` reads as 65000 cents and is written back as `2026-11-01,rent,650.00,`. The entry is the same; the text is the tracker's own way of writing it.

## The whole file: parse_file and to_file

The file's text is many lines. `lines()` hands them back one at a time, without their line breaks, and `enumerate()` numbers them from 0, as in [[lists]]:

```rust
/// Every entry in `text`, the whole of a file, skipping blank lines; a bad line is an error that
/// starts with its line number.
pub fn parse_file(text: &str) -> Result<Vec<Entry>, String> {
    let mut entries = Vec::new();
    for (index, line) in text.lines().enumerate() {
        if line.trim().is_empty() {
            continue;
        }
        match parse_line(line) {
            Ok(entry) => entries.push(entry),
            Err(problem) => return Err(format!("line {}: {problem}", index + 1)),
        }
    }
    Ok(entries)
}
```

- People count lines from 1, and so do editors, so the message says `index + 1`. A blank line still counts, so the number is the one a person sees in the editor.
- `line.trim().is_empty()` is `true` for an empty line and for one of only spaces. The spec says blank lines are skipped, and `continue`, from [[repetition]], skips to the next one.
- `match` instead of `?` here, because the error needs the line number in front of it before it is returned.

`lines()` also handles a file written on Windows, where every line ends with `\r\n` instead of `\n`: it takes off the `\r` too, so a note never ends with an invisible character. `to_file` is the other way: `to_line` for each entry, each followed by `'\n'`, pushed onto one `String`, as in [[text]]. Every line of the file ends with a line break, the last one too, which is what text files on Linux do.

## The disk: load and save

Now the only two functions that touch the disk. Reading a file can fail in ways the spec cares about differently: a file that is not there yet is fine, the tracker's very first run, but a file that cannot be read for any other reason, such as a folder named `budget.txt`, is a problem to report.

```rust
use std::fs;
use std::io::ErrorKind;

/// The entries in the file at `path`; a file that is not there yet holds none.
pub fn load(path: &str) -> Result<Vec<Entry>, String> {
    let text = match fs::read_to_string(path) {
        Ok(text) => text,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => return Err(format!("cannot read {path}: {error}")),
    };
    match parse_file(&text) {
        Ok(entries) => Ok(entries),
        Err(problem) => Err(format!("{path} {problem}")),
    }
}
```

- `fs::read_to_string` reads a whole file into a `String`, as in [[input-and-output]], and gives back a `Result` whose error is an `io::Error`.
- The second arm has a **match guard**, `if` and a condition after the pattern, as in [[enums-and-options]]: it matches only an error whose `kind()` is `ErrorKind::NotFound`, a file that is not there. Then there are no entries yet.
- Any other error becomes the tracker's own message, with the error's description after it.
- A bad line gets the file's path in front of it, which makes the spec's ``budget.txt line 3: amount `12;50` should look like 12.50``.

`save` is the mirror: `fs::write(path, to_file(entries))` writes the whole text, replacing what the file held, and its error becomes ``cannot write …: `` and the description. `save` writes the whole file every time, even to add one line, which keeps it simple and is quick for a file the size of anyone's spending.

These two are not pure, so they are kept as short as possible and tested with a real file, in the **temporary folder**, a folder for files that are not meant to last. `std::env::temp_dir()` names it; on Linux it is `/tmp`:

```rust
    #[test]
    fn save_then_load() {
        let file = std::env::temp_dir().join("budget-save-then-load.txt");
        let path = file.to_str().unwrap();
        let entries = parse_file("2026-11-03,food,12.50,Lunch\n").unwrap();
        save(path, &entries).unwrap();
        assert_eq!(load(path), Ok(entries));
        fs::remove_file(path).unwrap();
        assert_eq!(load(path), Ok(Vec::new()));
    }
```

`join` adds a file name to a folder's path, and `to_str` gives the path as a `&str`. The test saves, loads back the same entries, then removes the file and checks that a missing file loads as none.

```console runnable
$ cargo test store
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

running 4 tests
test store::tests::a_bad_line_names_its_number ... ok
test store::tests::a_file_and_back ... ok
test store::tests::a_line_and_back ... ok
test store::tests::save_then_load ... ok

test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 7 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/budget-976bd2a089a05c95)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

```

`cargo test store` runs every test whose full name contains `store`, which is every test in `store.rs`, because their names start with `store::tests::`.

## Check yourself

````quiz
id: splitn-pieces
question: |
  What does this program print?

  ```rust
  fn main() {
      let line = "2026-11-03,food,12.50,Lunch, with Sam";
      let all: Vec<&str> = line.split(',').collect();
      let four: Vec<&str> = line.splitn(4, ',').collect();
      println!("{} {}", all.len(), four.len());
      println!("{:?}", four[3]);
      let short: Vec<&str> = "2026-11-03,food".splitn(4, ',').collect();
      println!("{}", short.len());
  }
  ```
shuffle: false
options:
  - text: "`5 4`, then `\"Lunch, with Sam\"`, then `2`"
    correct: true
  - text: "`5 4`, then `\"Lunch\"`, then `2`"
    why: "`splitn(4, ...)` stops after three cuts, so the fourth piece is the rest of the line, with its comma."
  - text: "`5 4`, then `\"Lunch, with Sam\"`, then `4`"
    why: "`splitn(4, ...)` gives at most 4 pieces, never more than the text has: one comma makes 2 pieces."
explain: "That is how `parse_line` keeps a note's commas, and how it counts the fields of a short line."
````

````quiz
id: lines-numbered
question: |
  What does this program print?

  ```rust
  fn main() {
      let text = "first\n\nthird\r\n";
      for (index, line) in text.lines().enumerate() {
          println!("{} {:?}", index + 1, line);
      }
  }
  ```
shuffle: false
options:
  - text: "`1 \"first\"`, `2 \"\"` and `3 \"third\"`"
    correct: true
  - text: "`1 \"first\"` and `2 \"third\"`"
    why: "`lines()` gives the empty line too. `parse_file` skips it itself, and it still counts, so the third line is called line 3."
  - text: "`1 \"first\"`, `2 \"\"` and `3 \"third\\r\"`"
    why: "`lines()` takes off a `\\r` before the `\\n` as well, so a file written on Windows reads the same."
explain: "`lines()` gives every line, blank ones included, without its line break. The text ends with a line break, and no empty fourth line follows it."
````

````quiz
id: to-file-text
question: |
  `to_file` builds its text like this. What does the program print?

  ```rust
  fn main() {
      let mut text = String::new();
      for line in ["a,1", "b,2"] {
          text.push_str(line);
          text.push('\n');
      }
      println!("{:?}", text);
      println!("{}", text.lines().count());
  }
  ```
shuffle: false
options:
  - text: "`\"a,1\\nb,2\\n\"`, then `2`"
    correct: true
  - text: "`\"a,1\\nb,2\"`, then `2`"
    why: "Each line gets its `\\n`, the last one too."
  - text: "`\"a,1\\nb,2\\n\"`, then `3`"
    why: "A line break ends a line; it does not start a new one. Two line breaks, two lines."
explain: "`{:?}` shows a `\\n` as the two characters `\\n`, so you can see where each line ends."
````

```quiz
id: missing-file
question: "The tracker runs `budget list` in a folder with no `budget.txt`. What does `load(\"budget.txt\")` give back?"
options:
  - text: "`Ok` with an empty list"
    correct: true
  - text: "``Err(\"cannot read budget.txt: No such file or directory (os error 2)\")``"
    why: "That is what an error of any other kind would give. The match guard picks out `ErrorKind::NotFound`, a file that is not there, and the spec says that means no entries yet."
  - text: "It makes an empty `budget.txt`"
    why: "`load` only reads. The file appears when `save` first writes it, after an `add`."
explain: "Telling one kind of error from the others is what `error.kind()` is for."
```

```quiz
id: why-pure
question: Why are `parse_file` and `to_file` separate from `load` and `save`?
options:
  - text: They only compute, from text to entries and back, so tests can check them with text and no file on disk
    correct: true
  - text: Rust does not allow a function that reads a file to also parse it
    why: "It allows it. Keeping them apart is a choice, made so that most of the code is easy to test."
  - text: To make the program faster
    why: "Splitting functions does not make it faster; it makes it easier to test and to change."
explain: "Push the part that touches the outside world to the edge, keep it thin, and test the rest with plain values."
```

## Practice

The three tasks work in `~/lab/capstone/budget`, as the last lesson left it. If you skipped a task there, finish it first; or move your folder aside (`mv ~/lab/capstone/budget ~/lab/capstone/budget-before-store`) and press **Prepare the sandbox for this task**, which makes the course's version only when the folder is missing.

They build `src/store.rs` one layer at a time. Each needs `pub mod store;` in `src/lib.rs` and `use crate::entry::{Category, Date, Entry};` and `use crate::money::{format_amount, parse_amount};` at the top of `store.rs`.

```task
id: lines
title: One line and back
goal: |
  Make `src/store.rs` with `pub fn parse_line(line: &str) -> Result<Entry, String>` and `pub fn to_line(entry: &Entry) -> String`, as this lesson describes, so that a line of the file becomes an entry, a wrong line becomes the spec's message, and an entry becomes its line again.
hints:
  - "`line.splitn(4, ',')`, then `collect()` into a `Vec<&str>`, then check there are 4 fields."
  - "`?` after each `parse` passes its error up as it is."
  - "`format!(\"{},{},{},{}\", ...)` with `to_text()`, `name()`, `format_amount(...)` and the note."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/store.sh
checks:
  - name: parse_line reads a line, commas in the note and all
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::entry::{Category, Date, Entry};
      use budget::store::parse_line;
      #[test]
      fn reads_a_line() {
          let entry = parse_line("2026-11-03,food,12.50,Lunch with Sam").unwrap();
          assert_eq!(entry, Entry { date: Date { year: 2026, month: 11, day: 3 }, category: Category::Food, amount: 1250, note: "Lunch with Sam".to_string() });
          assert_eq!(parse_line("2026-11-04,transport,2.75,").unwrap().note, "");
          assert_eq!(parse_line("2026-11-03,food,12.50,Lunch, with Sam, and Ana").unwrap().note, "Lunch, with Sam, and Ana");
      }
      RS
    expect: ok
  - name: A wrong line gives the spec's message
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::store::parse_line;
      #[test]
      fn bad_lines() {
          assert_eq!(parse_line("2026-11-03,food"), Err("a line needs 4 fields separated by commas, found 2".to_string()));
          assert_eq!(parse_line(""), Err("a line needs 4 fields separated by commas, found 1".to_string()));
          assert_eq!(parse_line("2026-11-03,food,12;50,Lunch"), Err("amount `12;50` should look like 12.50".to_string()));
          assert_eq!(parse_line("2026-11-03,toys,5,"), Err("unknown category `toys` (use food, rent, transport, bills, fun or other)".to_string()));
          assert_eq!(parse_line("3/11/2026,food,5,"), Err("date `3/11/2026` should look like 2026-11-03".to_string()));
      }
      RS
    expect: ok
  - name: to_line writes the line, and a line comes back as it was
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::entry::{Category, Date, Entry};
      use budget::store::{parse_line, to_line};
      #[test]
      fn writes_a_line() {
          let entry = Entry { date: Date { year: 2026, month: 11, day: 1 }, category: Category::Rent, amount: 65000, note: "November rent".to_string() };
          assert_eq!(to_line(&entry), "2026-11-01,rent,650.00,November rent");
          for line in ["2026-11-04,transport,2.75,", "2026-11-03,food,12.50,Lunch, with Sam"] {
              assert_eq!(to_line(&parse_line(line).unwrap()), line);
          }
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-6.rs
  RS
  cat > src/store.rs <<'RS'
  @include shared/sol/store-6.rs
  RS
  cargo test line
```

```task
id: whole-file
title: The whole file, tests first
goal: |
  Add `pub fn parse_file(text: &str) -> Result<Vec<Entry>, String>` and `pub fn to_file(entries: &[Entry]) -> String` to `src/store.rs`. `parse_file` skips blank lines and puts `line N: ` in front of a bad line's message, counting lines from 1, blank ones included. `to_file` writes each entry's line followed by a line break.

  Write tests for `parse_file` first, with a blank line and a bad line in their text. The checks swap in a right `parse_file`, which your tests must pass, and two wrong ones, which they must catch.
hints:
  - "`for (index, line) in text.lines().enumerate()`, and `index + 1` is the line's number."
  - "A test like `assert_eq!(parse_file(\"...\\n\\n...bad...\\n\"), Err(\"line 3: ...\".to_string()))` catches both wrong versions: one counts from 0, the other does not skip blank lines."
  - "`to_file`: `let mut text = String::new();` then `push_str(&to_line(entry))` and `push('\\n')` for each entry."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/store.sh
checks:
  - name: parse_file reads a file, skipping blank lines
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::store::parse_file;
      #[test]
      fn reads_a_file() {
          let entries = parse_file("2026-11-01,rent,650.00,November rent\n\n2026-11-03,food,12.50,Lunch\n   \n2026-11-04,transport,2.75,\n").unwrap();
          assert_eq!(entries.len(), 3);
          assert_eq!(entries[2].amount, 275);
          assert_eq!(parse_file(""), Ok(Vec::new()));
          assert_eq!(parse_file("2026-11-03,food,12.50,Lunch\r\n").unwrap()[0].note, "Lunch");
      }
      #[test]
      fn names_the_bad_line() {
          assert_eq!(parse_file("2026-11-01,rent,650.00,\n\n2026-11-03,food,12;50,Lunch\n"), Err("line 3: amount `12;50` should look like 12.50".to_string()));
          assert_eq!(parse_file("oops\n"), Err("line 1: a line needs 4 fields separated by commas, found 1".to_string()));
      }
      RS
    expect: ok
  - name: to_file writes one line each, each with its line break
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::store::{parse_file, to_file};
      #[test]
      fn writes_a_file() {
          let text = "2026-11-01,rent,650.00,November rent\n2026-11-04,transport,2.75,\n";
          assert_eq!(to_file(&parse_file(text).unwrap()), text);
          assert_eq!(to_file(&[]), "");
      }
      RS
    expect: ok
  - name: Your tests pass with a parse_file that is right
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget store.rs '' parse_file <<'RS'
      @include shared/sol/bug-file-ok.rs
      RS
    match: '[1-9][0-9]* passed, 0 failed'
  - name: Your tests catch a parse_file that counts lines from 0
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget store.rs '' parse_file <<'RS'
      @include shared/sol/bug-file-from-zero.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
  - name: Your tests catch a parse_file that does not skip blank lines
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget store.rs '' parse_file <<'RS'
      @include shared/sol/bug-file-blank.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-6.rs
  RS
  cat > src/store.rs <<'RS'
  @include shared/sol/store-7.rs
  RS
  cargo test store
```

```task
id: load-and-save
title: Load and save
goal: |
  Add `pub fn load(path: &str) -> Result<Vec<Entry>, String>` and `pub fn save(path: &str, entries: &[Entry]) -> Result<(), String>` to `src/store.rs`. `load` gives back no entries for a file that is not there; puts the path in front of a bad line's message, as in ``budget.txt line 2: …``; and turns any other error into `cannot read ` and the path, a colon and the error. `save` writes `to_file`'s text in place of what the file held, and turns an error into `cannot write ` and the path, a colon and the error.
hints:
  - "`use std::fs;` and `use std::io::ErrorKind;` at the top of `store.rs`."
  - "`Err(error) if error.kind() == ErrorKind::NotFound => return Ok(Vec::new()),` comes before the arm for any other error."
  - "`?` cannot turn an `io::Error` into a `String` by itself; `match` the result and build the message with `format!`."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/store.sh
checks:
  - name: load reads a file, and a missing one holds no entries
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::store::load;
      use std::fs;
      fn path(name: &str) -> String {
          let dir = std::env::temp_dir().join("budget-grade");
          fs::create_dir_all(&dir).unwrap();
          dir.join(name).to_str().unwrap().to_string()
      }
      #[test]
      fn a_missing_file_holds_none() {
          let p = path("missing.txt");
          let _ = fs::remove_file(&p);
          assert_eq!(load(&p), Ok(Vec::new()));
      }
      #[test]
      fn loads_a_file() {
          let p = path("load.txt");
          fs::write(&p, "2026-11-01,rent,650.00,November rent\n\n2026-11-03,food,12.50,\n").unwrap();
          let entries = load(&p).unwrap();
          assert_eq!(entries.len(), 2);
          assert_eq!(entries[1].amount, 1250);
      }
      #[test]
      fn a_bad_file_says_where() {
          let p = path("bad.txt");
          fs::write(&p, "2026-11-01,rent,650.00,\n2026-11-03,food,12;50,Lunch\n").unwrap();
          assert_eq!(load(&p), Err(format!("{p} line 2: amount `12;50` should look like 12.50")));
          let folder = std::env::temp_dir().join("budget-grade");
          let folder = folder.to_str().unwrap();
          assert!(load(folder).unwrap_err().starts_with(&format!("cannot read {folder}: ")));
      }
      RS
    expect: ok
  - name: save writes the file, and what it writes loads back
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::store::{load, parse_file, save};
      use std::fs;
      #[test]
      fn saves_a_file() {
          let dir = std::env::temp_dir().join("budget-grade");
          fs::create_dir_all(&dir).unwrap();
          let p = dir.join("save.txt").to_str().unwrap().to_string();
          let entries = parse_file("2026-11-01,rent,650,November rent\n2026-11-03,food,12.5,Lunch, with Sam\n").unwrap();
          save(&p, &entries).unwrap();
          assert_eq!(fs::read_to_string(&p).unwrap(), "2026-11-01,rent,650.00,November rent\n2026-11-03,food,12.50,Lunch, with Sam\n");
          assert_eq!(load(&p), Ok(entries));
          save(&p, &[]).unwrap();
          assert_eq!(fs::read_to_string(&p).unwrap(), "");
          assert!(save("/no/such/folder/budget.txt", &[]).unwrap_err().starts_with("cannot write /no/such/folder/budget.txt: "));
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-6.rs
  RS
  cat > src/store.rs <<'RS'
  @include shared/sol/store-8.rs
  RS
  cargo test store
```

````mistakes
- **`split(',')` instead of `splitn(4, ',')`.** Every note with a comma becomes a fifth field, and the line is refused. The round-trip test finds it:

  ```console
  $ cargo test line
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
      Finished `test` profile [unoptimized + debuginfo] target(s) in 0.08s
       Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

  running 1 test
  test store::tests::a_line_and_back ... FAILED

  failures:

  ---- store::tests::a_line_and_back stdout ----

  thread 'store::tests::a_line_and_back' (1167154) panicked at src/store.rs:44:38:
  called `Result::unwrap()` on an `Err` value: "a line needs 4 fields separated by commas, found 5"
  note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


  failures:
      store::tests::a_line_and_back

  test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 7 filtered out; finished in 0.00s

  error: test failed, to rerun pass `--lib`
  ```

- **Forgetting the `?`.** `Date::parse` gives back a `Result`, not a `Date`, and the struct's field wants a `Date`:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0308]: mismatched types
    --> src/store.rs:19:9
     |
  19 |         date,
     |         ^^^^ expected `Date`, found `Result<Date, String>`
     |
     = note: expected struct `Date`
                  found enum `Result<Date, String>`
  help: use the `?` operator to extract the `Result<Date, String>` value, propagating a `Result::Err` value to the caller
     |
  19 |         date: date?,
     |             +++++++

  For more information about this error, try `rustc --explain E0308`.
  error: could not compile `budget` (lib) due to 1 previous error
  ```

  The help works, but the clearer fix is the `?` on the line that calls `Date::parse`.
- **`?` on a file error in a function that returns a `String` error.** `?` can turn one error type into another only when the second says how, and `String` does not know how to come from an `io::Error`:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  warning: unused import: `std::io::ErrorKind`
   --> src/store.rs:2:5
    |
  2 | use std::io::ErrorKind;
    |     ^^^^^^^^^^^^^^^^^^
    |
    = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

  error[E0277]: `?` couldn't convert the error to `String`
    --> src/store.rs:68:40
     |
  67 | pub fn load(path: &str) -> Result<Vec<Entry>, String> {
     |                            -------------------------- expected `String` because of this
  68 |     let text = fs::read_to_string(path)?;
     |                ------------------------^ the trait `From<std::io::Error>` is not implemented for `String`
     |                |
     |                this can't be annotated with `?` because it has type `Result<_, std::io::Error>`
     |
     = note: the question mark operation (`?`) implicitly performs a conversion on the error value using the `From` trait
     = help: `String` implements trait `From<T>`:
               From<&String>
               From<&mut str>
               From<&str>
               From<Box<str>>
               From<Cow<'_, str>>
               From<char>

  For more information about this error, try `rustc --explain E0277`.
  warning: `budget` (lib) generated 1 warning
  error: could not compile `budget` (lib) due to 1 previous error; 1 warning emitted
  ```

  A `match` is needed anyway, to treat a missing file as no entries; building the message there fixes both. `From` is a trait, a promise a type keeps, as in [[functions-as-values]]: here, the promise to be made from another type.
- **Leaving out `use std::fs;`.** The first of the errors:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0433]: cannot find module or crate `fs` in this scope
    --> src/store.rs:68:22
     |
  68 |     let text = match fs::read_to_string(path) {
     |                      ^^ use of unresolved module or unlinked crate `fs`
     |
     = help: if you wanted to use a crate named `fs`, use `cargo add fs` to add it to your `Cargo.toml`
  help: consider importing this module
     |
   2 + use std::fs;
     |
  ```

  Ignore the `cargo add` help: `fs` is part of the standard library, not a crate to download.
- **Counting lines from 0.** `enumerate` starts at 0, people at 1, so a bad third line is reported as line 2:

  ```console
  thread 'store::tests::a_bad_line_names_its_number' (1175494) panicked at src/store.rs:104:9:
  assertion `left == right` failed
    left: Err("line 2: amount `12;50` should look like 12.50")
   right: Err("line 3: amount `12;50` should look like 12.50")
  ```

  Someone who opens the file at line 2 finds nothing wrong there. `index + 1`.
````

## Words from this lesson

- **file format**: the exact way a program writes its data in a file, and the promise to read back what it writes.
- **round trip**: writing a value and reading it back, which must give the same value.
- **`splitn`**: splits text into at most a given number of pieces, leaving the rest in the last one.
- **`lines()`**: hands back a text's lines one by one, without their line breaks, `\r\n` included.
- **match guard**: `if` and a condition after a pattern in a `match` arm, so the arm matches only when both hold.
- **`ErrorKind::NotFound`**: the kind of file error that means the file is not there.
- **temporary folder**: a folder for files that are not meant to last, such as a test's; `std::env::temp_dir()` names it.
