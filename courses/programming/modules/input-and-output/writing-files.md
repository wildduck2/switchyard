---
id: writing-files
title: Writing files
summary: "A program that writes a file leaves something behind for later. This lesson writes a whole file with `fs::write`, writes it line by line with `File::create` and `writeln!`, adds to the end of one with `OpenOptions` and `append`, and handles a file that cannot be written."
minutes: 40
objectives:
  - Create or replace a whole file with `fs::write`, and say what happens to what it held before
  - Write a file line by line with `File::create` and `writeln!`, passing each error up with `?`
  - Add lines to the end of a file, making it when it is not there, with `OpenOptions`
  - Turn a file that cannot be written into a clear message, and keep the writing in a function of its own
sources:
  - title: The standard library, std::fs::write
    url: https://doc.rust-lang.org/std/fs/fn.write.html
  - title: The standard library, File::create
    url: https://doc.rust-lang.org/std/fs/struct.File.html#method.create
  - title: The standard library, std::fs::OpenOptions
    url: https://doc.rust-lang.org/std/fs/struct.OpenOptions.html
  - title: The standard library, the writeln! macro
    url: https://doc.rust-lang.org/std/macro.writeln.html
resources:
  - title: Rust by Example, create
    url: https://doc.rust-lang.org/rust-by-example/std_misc/file/create.html
    kind: guide
    note: A short program that creates a file and writes to it, handling each error with a match.
  - title: The standard library, the std::io::Write trait
    url: https://doc.rust-lang.org/std/io/trait.Write.html
    kind: reference
    note: "The promise every writable thing keeps, files and standard output alike, and the methods it brings."
---

## Leaving something behind

A shopping list you type into a program is gone when the program ends. Written to a file, it is there tomorrow, for the same program or another one, or for you with `cat`. Every program that saves anything, a game's high scores, a diary, a bank's records, writes files.

The lesson before read files. This one writes them, in three ways that differ in one thing: what happens to what the file held before.

## Writing a whole file: fs::write

Make a project for this lesson:

```sh runnable
mkdir -p ~/lab/input-and-output && cd ~/lab/input-and-output && cargo new writing && cd writing
```

Then paste this into `src/main.rs`:

```rust
use std::fs;

fn main() {
    let list = "milk\neggs\nbread\n";
    fs::write("shopping.txt", list).expect("could not write shopping.txt");
    println!("wrote {} bytes", list.len());
}
```

```console runnable
$ ls
Cargo.toml  src
$ cargo run
   Compiling writing v0.1.0 (/home/learner/lab/input-and-output/writing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/writing`
wrote 16 bytes
$ cat shopping.txt
milk
eggs
bread
```

- `fs::write(path, text)` writes the text into the file at that path. When there is no such file it **creates** it, makes a new empty one first. It gives back a `Result<(), io::Error>`: nothing when it worked, an error when it did not.
- Each `\n` ends a line, so the file has three lines, and `cat` shows them. Without the last `\n`, the file would end in the middle of a line.

Run it a second time, and look at the file again:

```console runnable
$ cargo run -q
wrote 16 bytes
$ cat shopping.txt
milk
eggs
bread
```

Still three lines, not six. When the file is already there, `fs::write` **overwrites** it: it throws away everything the file held and puts the new text in its place. Change the list to `"tea\n"` and run it once more:

```console runnable
$ cargo run -q
wrote 4 bytes
$ cat shopping.txt
tea
```

Milk, eggs and bread are gone, with no question asked and no way to get them back. That is right for a file the program rebuilds from scratch each time, a report or a saved game. It is wrong for one it should add to.

````quiz
id: predict-write-twice
question: |
  What does this program print?

  ```rust
  use std::fs;

  fn main() {
      fs::write("note.txt", "one\n").expect("could not write note.txt");
      fs::write("note.txt", "two\n").expect("could not write note.txt");
      let text = fs::read_to_string("note.txt").expect("could not read note.txt");
      println!("{text:?}");
  }
  ```
options:
  - text: "`\"two\\n\"`"
    correct: true
  - text: "`\"one\\ntwo\\n\"`"
    why: "`fs::write` replaces what the file held. The second write throws away `one`."
  - text: "`\"one\\n\"`"
    why: "Both writes happen, in order, and the second replaces the first."
explain: "Every `fs::write` overwrites the whole file. Only the last one's text is left."
````

## Line by line: File::create and writeln!

`fs::write` needs the whole text ready first. Often a program works out its output a line at a time, in a loop, and it is simpler to write each line as it goes. For that, open the file and keep its handle:

```rust
use std::fs::File;
use std::io::{self, Write};

fn main() -> io::Result<()> {
    let mut file = File::create("table.txt")?;
    for i in 1..=5 {
        writeln!(file, "3 x {i} = {}", 3 * i)?;
    }
    println!("wrote table.txt");
    Ok(())
}
```

```console runnable
$ cargo run
   Compiling writing v0.1.0 (/home/learner/lab/input-and-output/writing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/writing`
wrote table.txt
$ cat table.txt
3 x 1 = 3
3 x 2 = 6
3 x 3 = 9
3 x 4 = 12
3 x 5 = 15
```

- `File::create(path)` opens a file for writing. It creates it when it is not there, and when it is, it **truncates** it: cuts it down to nothing, so it starts empty. So `File::create`, like `fs::write`, replaces what the file held, but straight away, before you have written a byte.
- `let mut file`: writing changes the file, so the handle has to be `mut`.
- **`writeln!`** works like `println!`, with the same `{}` and `{:?}`, but its first argument says where the line goes, here into `file`. It adds the `\n` at the end. **`write!`** is the same without the `\n`, as the quiz below shows.
- Each `writeln!` can fail (the disk can be full), so it gives back a `Result`, and the `?` passes an error up and out of `main`.
- `Write` in the `use` line is the trait that gives a file the power to be written to, as `BufRead` gave a reader its `lines()`. Without it, `writeln!` on a file does not build.

```text
  File::create("table.txt")      the file is now empty
  writeln!(file, "3 x 1 = 3")    "3 x 1 = 3\n"
  writeln!(file, "3 x 2 = 6")    "3 x 1 = 3\n3 x 2 = 6\n"
  ...                            each line goes on the end of the ones before
```

````quiz
id: predict-write-and-writeln
question: |
  What does this program print?

  ```rust
  use std::fs::{self, File};
  use std::io::{self, Write};

  fn main() -> io::Result<()> {
      let mut file = File::create("count.txt")?;
      for i in 1..=3 {
          write!(file, "{i}")?;
      }
      writeln!(file, " go")?;
      println!("{:?}", fs::read_to_string("count.txt")?);
      Ok(())
  }
  ```
options:
  - text: "`\"123 go\\n\"`"
    correct: true
  - text: "`\"1\\n2\\n3\\n go\\n\"`"
    why: "`write!` adds no line break; only `writeln!` does."
  - text: "`\"123 go\"`"
    why: "`writeln!` ends its line with `\\n`."
  - text: "`\" go\\n\"`"
    why: "The three `write!`s all go into the same open file, one after another. Only `File::create` empties it, once, at the start."
explain: "`write!` writes `1`, `2` and `3` with nothing between them, and `writeln!` adds ` go` and a line break."
````

````quiz
id: predict-create-empties
question: |
  `list.txt` holds `milk` and `eggs`, each on its own line. What does this program print?

  ```rust
  use std::fs::{self, File};
  use std::io;

  fn main() -> io::Result<()> {
      let before = fs::read_to_string("list.txt")?;
      let _file = File::create("list.txt")?;
      let after = fs::read_to_string("list.txt")?;
      println!("{} {}", before.len(), after.len());
      Ok(())
  }
  ```
options:
  - text: "`10 0`"
    correct: true
  - text: "`10 10`"
    why: "Nothing was written, but `File::create` truncates the file the moment it opens it."
  - text: "`9 0`"
    why: "`milk\\n` is 5 bytes and `eggs\\n` is 5 more."
explain: "`File::create` empties the file when it opens it. The list is gone even though the program never wrote a thing."
````

## Adding to the end: append

A diary, a log of readings or a list of orders grows: each run of the program adds to what is already there. That needs a third way to open a file. To **append** is to add to the end of a file, keeping everything it held. It is what `>>` does in the shell, as [[what-programming-is]] showed, where `>` replaces the file the way `fs::write` does.

`OpenOptions` opens a file with the switches you choose, one method each, and then `.open(path)`:

```rust
use std::env;
use std::fs::OpenOptions;
use std::io::{self, Write};

// adds one temperature reading to the end of log.txt: `cargo run -- 14`
fn main() -> io::Result<()> {
    let args: Vec<String> = env::args().collect();
    if args.len() != 2 {
        println!("usage: writing DEGREES");
        return Ok(());
    }
    let mut file = OpenOptions::new().append(true).create(true).open("log.txt")?;
    writeln!(file, "{}", args[1])?;
    println!("added {}", args[1]);
    Ok(())
}
```

```console runnable
$ cargo run -- 14
   Compiling writing v0.1.0 (/home/learner/lab/input-and-output/writing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running `target/debug/writing 14`
added 14
$ cargo run -q -- 17
added 17
$ cargo run -q -- 12
added 12
$ cat log.txt
14
17
12
```

- `OpenOptions::new()` starts with every switch off.
- `.append(true)` means: write at the end of the file, after what it holds, and never truncate it.
- `.create(true)` means: when the file is not there, create it. The first run made `log.txt`; the next two added to it.
- `return Ok(());` ends a `main` that returns a `Result`, early, saying all went well, as a plain `return;` did in a `main` without one.

Leave out `.create(true)`, delete the log, and run it: appending to a file that is not there is an error, and `?` passes it out of `main`:

```console runnable
$ rm -f log.txt
$ cargo run -q -- 14
Error: Os { code: 2, kind: NotFound, message: "No such file or directory" }
```

Here are the three ways side by side:

| To... | Write | When the file is there | When it is not |
| --- | --- | --- | --- |
| write a whole text at once | `fs::write(path, text)` | replaces it | creates it |
| write line by line, from empty | `File::create(path)`, then `writeln!` | empties it first | creates it |
| add lines at the end | `OpenOptions::new().append(true).create(true).open(path)` | keeps it, writes after | creates it |

````quiz
id: predict-append-runs
question: |
  There is no `visits.txt` yet. You run this program three times. What does the third run print?

  ```rust
  use std::fs::{self, OpenOptions};
  use std::io::{self, Write};

  fn main() -> io::Result<()> {
      let mut file = OpenOptions::new().append(true).create(true).open("visits.txt")?;
      writeln!(file, "visit")?;
      let text = fs::read_to_string("visits.txt")?;
      println!("{}", text.lines().count());
      Ok(())
  }
  ```
options:
  - text: "`3`"
    correct: true
  - text: "`1`"
    why: "That would be `File::create`, which empties the file each run. `append` keeps the lines from the runs before."
  - text: "An error, because `visits.txt` is not there"
    why: "`.create(true)` makes it on the first run. The second and third runs find it there."
explain: "Each run adds one line to the end. After three runs the file has three `visit` lines."
````

## When a file cannot be written

Writing fails for reasons outside the program, as reading did. Here are two, a folder that is not there and a folder the program may not write in:

```rust
use std::fs;

fn main() {
    for path in ["notes/today.txt", "/report.txt"] {
        match fs::write(path, "hello\n") {
            Ok(()) => println!("wrote {path}"),
            Err(error) => println!("cannot write {path}: {error}"),
        }
    }
}
```

```console runnable
$ cargo run
   Compiling writing v0.1.0 (/home/learner/lab/input-and-output/writing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/writing`
cannot write notes/today.txt: No such file or directory (os error 2)
cannot write /report.txt: Permission denied (os error 13)
```

- Creating a file does not create the folders on its path. `notes` does not exist, so neither can `notes/today.txt`; make the folder first, with `mkdir notes`.
- `/` is the root of the whole file system, and only the system's administrator may write there. You may write in your home folder and the folders under it.

A program for other people turns these into sentences, as the code above does. When it writes several lines, `?` keeps the writing short, but `?` only works in a function that returns a `Result`. So put the writing in a function of its own that returns an `io::Result`, and let `main` decide what to tell the person:

```text
  fn write_report(path, lines) -> io::Result<()>      main
      File::create(path)?                                match write_report(...) {
      writeln!(file, ...)?  for each line                    Ok(())     => "wrote 5 lines"
      Ok(())                                                 Err(error) => "cannot write ...: {error}"
                                                         }
```

That is the shape of the second task below.

```tip Replacing an important file
`fs::write` and `File::create` empty the old file before the new text is in. If the program stops halfway, the file is left half written. Programs that rewrite something precious write the new version under another name first, then put it in the old one's place with `fs::rename`, which swaps the name over in one step.
```

## Practice

```task
id: append-to-the-list
title: Add to the list, do not replace it
goal: |
  `~/lab/input-and-output/shopping_list` adds an item to a shopping list file: `cargo run -- list.txt milk` should add the line `milk` at the end of `list.txt` and print `added milk`. But each run replaces the whole list, so it only ever holds the last item. Make it append, keeping the items already there, and create the file when it is not there yet. Keep its messages as they are, and leave no warnings.
hints:
  - "`File::create` empties the file. `OpenOptions::new().append(true).create(true).open(name)` keeps it."
  - "Change `use std::fs::File;` to `use std::fs::OpenOptions;`, or the unused `File` is a warning."
folder: /home/learner/lab/input-and-output/shopping_list
setup: |
  @include shared/writing.sh
checks:
  - name: Three runs leave three items, in order
    run: |
      cd /home/learner/lab/input-and-output/shopping_list && rm -f check-list.txt
      sy-run . check-list.txt milk
      sy-run . check-list.txt eggs
      sy-run . check-list.txt 'olive oil'
      cat check-list.txt
      rm -f check-list.txt
    expect: |-
      added milk
      added eggs
      added olive oil
      milk
      eggs
      olive oil
  - name: An item is added after what the list already holds
    run: |
      cd /home/learner/lab/input-and-output/shopping_list && printf 'bread\n' > check-list.txt
      sy-run . check-list.txt jam > /dev/null
      cat check-list.txt
      rm -f check-list.txt
    expect: |-
      bread
      jam
  - name: A list in a folder that is not there gets a message
    run: sy-run /home/learner/lab/input-and-output/shopping_list no-such-folder/list.txt milk
    expect: "cannot add to no-such-folder/list.txt: No such file or directory (os error 2)"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/shopping_list
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/shopping_list
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs::OpenOptions;
  use std::io::Write;

  // adds ITEM as a new line at the end of the shopping list in FILE: `shopping_list list.txt milk`
  fn main() {
      let args: Vec<String> = env::args().collect();
      if args.len() != 3 {
          println!("usage: shopping_list FILE ITEM");
          return;
      }
      let name = &args[1];
      let item = &args[2];
      let mut file = match OpenOptions::new().append(true).create(true).open(name) {
          Ok(file) => file,
          Err(error) => {
              println!("cannot add to {name}: {error}");
              return;
          }
      };
      match writeln!(file, "{item}") {
          Ok(()) => println!("added {item}"),
          Err(error) => println!("cannot add to {name}: {error}"),
      }
  }
  RS
  cargo run -- list.txt milk
  cargo run -- list.txt eggs
  cat list.txt
```

```task
id: write-the-report
title: Write the report to a file
goal: |
  `~/lab/input-and-output/report` reads a class's grades, one `name grade` per line, and works out a report: each student with `pass` (50 or more) or `fail`, then the average. `main` is finished; it calls `write_report`, which is a `todo!`. Write `write_report` so that it writes each of its `lines` as one line of the file at `path`, replacing whatever the file held, and passes every error up with `?`. Then `cargo run -- grades.txt report.txt` prints `wrote 5 lines to report.txt`, and `report.txt` holds:

  ```text
  Ana: 72, pass
  Bo: 45, fail
  Kofi: 88, pass
  Lin: 50, pass
  average: 63.8
  ```

  The build has no warnings.
hints:
  - "`let mut file = File::create(path)?;`, then `for line in lines { writeln!(file, \"{line}\")?; }`, then `Ok(())`."
  - "You need `File` and the `Write` trait: `use std::fs::{self, File};` and `use std::io::{self, Write};`."
folder: /home/learner/lab/input-and-output/report
setup: |
  @include shared/writing.sh
checks:
  - name: The report is written, one line per student and the average
    run: |
      cd /home/learner/lab/input-and-output/report && printf 'Ana 72\nBo 45\nKofi 88\nLin 50\n' > grades.txt && rm -f report.txt
      sy-run . grades.txt report.txt
      cat report.txt
    expect: |-
      wrote 5 lines to report.txt
      Ana: 72, pass
      Bo: 45, fail
      Kofi: 88, pass
      Lin: 50, pass
      average: 63.8
  - name: An old, longer report is replaced, not added to
    run: |
      cd /home/learner/lab/input-and-output/report && printf 'Ana 72\nBo 45\nKofi 88\nLin 50\n' > grades.txt
      printf 'old\nold\nold\nold\nold\nold\nold\n' > report.txt
      sy-run . grades.txt report.txt > /dev/null
      cat report.txt
    expect: |-
      Ana: 72, pass
      Bo: 45, fail
      Kofi: 88, pass
      Lin: 50, pass
      average: 63.8
  - name: A report in a folder that is not there gets a message
    run: |
      cd /home/learner/lab/input-and-output/report && printf 'Ana 72\nBo 45\nKofi 88\nLin 50\n' > grades.txt
      sy-run . grades.txt no-such-folder/report.txt
    expect: "cannot write no-such-folder/report.txt: No such file or directory (os error 2)"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/report
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/report
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs::{self, File};
  use std::io::{self, Write};

  // writes each of `lines` as a line of the file at `path`, replacing what the file held
  fn write_report(path: &str, lines: &[String]) -> io::Result<()> {
      let mut file = File::create(path)?;
      for line in lines {
          writeln!(file, "{line}")?;
      }
      Ok(())
  }

  // reads a class's grades, one "name grade" per line, and writes a report: each student with
  // pass (50 or more) or fail, then the average
  fn main() {
      let args: Vec<String> = env::args().collect();
      if args.len() != 3 {
          println!("usage: report GRADES REPORT");
          return;
      }
      let text = match fs::read_to_string(&args[1]) {
          Ok(text) => text,
          Err(error) => {
              println!("cannot read {}: {error}", args[1]);
              return;
          }
      };

      let mut lines: Vec<String> = Vec::new();
      let mut total = 0;
      for line in text.lines() {
          let words: Vec<&str> = line.split_whitespace().collect();
          if words.len() != 2 {
              continue;
          }
          let Ok(grade) = words[1].parse::<u32>() else {
              continue;
          };
          let result = if grade >= 50 { "pass" } else { "fail" };
          lines.push(format!("{}: {grade}, {result}", words[0]));
          total += grade;
      }
      if !lines.is_empty() {
          let average = total as f64 / lines.len() as f64;
          lines.push(format!("average: {average:.1}"));
      }

      match write_report(&args[2], &lines) {
          Ok(()) => println!("wrote {} lines to {}", lines.len(), args[2]),
          Err(error) => println!("cannot write {}: {error}", args[2]),
      }
  }
  RS
  cargo run -- grades.txt report.txt
  cat report.txt
```

```mistakes
- **Replacing when you meant to add.** `fs::write` and `File::create` throw away what the file held, at once and for good. A log, a diary or a list that grows needs `OpenOptions` with `append(true)`.
- **Forgetting the `Write` trait.** `writeln!(file, ...)` without `use std::io::Write;` is `error[E0599]`, "cannot write into `File`", and rustc says "trait `Write` which provides `write_fmt` is implemented but not in scope; perhaps you want to import it".
- **A handle that is not `mut`.** `let file = File::create(...)?;` and then `writeln!(file, ...)` is `error[E0596]`, "cannot borrow `file` as mutable, as it is not declared as mutable". Write `let mut file`.
- **Ignoring what `writeln!` gives back.** `writeln!(file, "...");` with no `?` builds, with "warning: unused `Result` that must be used", and a full disk then goes unnoticed. End it with `?`, or `match` on it.
- **Appending to a file that is not there.** `OpenOptions::new().append(true)` alone fails with `NotFound` on the first run. Add `.create(true)`.
- **Forgetting the last line break.** `write!` adds none, so a file written with it ends in the middle of a line, and the next append joins onto that line. Use `writeln!` for lines.
- **Expecting the folders to be made for you.** Writing `notes/today.txt` when there is no `notes` folder is "No such file or directory (os error 2)". Make the folder first.
```

## Words from this lesson

- **create**: make a new, empty file at a path where there was none.
- **overwrite**: replace everything a file held with new text.
- **`fs::write`**: writes a whole text to a file, creating it or overwriting it.
- **`File::create`**: opens a file for writing, creating it, or truncating it when it is there.
- **truncate**: cut a file down to nothing, so it starts empty.
- **`writeln!`**: like `println!`, but writes the line into a file or other writer, and gives back a `Result`.
- **`write!`**: like `writeln!` without the line break at the end.
- **`Write`**: the trait that lets a file be written to; its name must be in scope for `write!` and `writeln!`.
- **append**: add to the end of a file, keeping what it held.
- **`OpenOptions`**: opens a file with the switches you choose, such as `append` and `create`.
