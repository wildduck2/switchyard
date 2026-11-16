---
id: reading-files
title: Reading files
summary: "A file keeps data after a program ends. This lesson reads one whole with `fs::read_to_string`, goes through it line by line, finds it by a path relative to where the program runs, turns a missing or unreadable file into a clear message with `ErrorKind`, and reads a file a line at a time with a `BufReader`."
minutes: 40
objectives:
  - Read a whole file into a `String` with `fs::read_to_string` and go through its lines
  - Say where a relative path is looked for, and give a program the path of the file to read
  - Handle a file that is missing or cannot be read, and tell those cases apart with `error.kind()`
  - Read a file line by line with `File::open` and a `BufReader`, and say when that is the better choice
sources:
  - title: The Rust Programming Language, Reading a File
    url: https://doc.rust-lang.org/book/ch12-02-reading-a-file.html
  - title: The standard library, std::fs::read_to_string
    url: https://doc.rust-lang.org/std/fs/fn.read_to_string.html
  - title: The standard library, std::io::ErrorKind
    url: https://doc.rust-lang.org/std/io/enum.ErrorKind.html
  - title: The standard library, std::io::BufReader
    url: https://doc.rust-lang.org/std/io/struct.BufReader.html
resources:
  - title: Rust by Example, read lines
    url: https://doc.rust-lang.org/rust-by-example/std_misc/file/read_lines.html
    kind: guide
    note: "Reading a file line by line, first the simple way and then with a `BufReader`, as in this lesson."
  - title: The Rust Programming Language, Matching on Different Errors
    url: https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html#matching-on-different-errors
    kind: guide
    note: "The Book's example of `File::open` with a `match` on `error.kind()`, in more depth."
---

## Data that stays

A thermometer by a window records the temperature every morning. A program that reads the readings from the keyboard forgets them when it ends, and someone has to type them all again tomorrow. A **file** keeps them: a named piece of data on the computer's **disk**, its long-term storage, that stays there after the program that wrote it has ended, and that any program can read later.

You have made files since [[what-programming-is]]: `echo` and `>` wrote them, `cat` printed them, and `src/main.rs` is one. This lesson reads them from your own programs.

## Reading a whole file

Make a project, and a file of readings in it, one day and temperature per line:

```sh runnable
mkdir -p ~/lab/input-and-output && cd ~/lab/input-and-output && cargo new files && cd files
```

```console runnable
$ printf 'mon 14\ntue 17\nwed 12\nthu 19\nfri 16\n' > readings.txt
$ cat readings.txt
mon 14
tue 17
wed 12
thu 19
fri 16
```

Then paste this into `src/main.rs`:

```rust
use std::fs;

fn main() {
    let text = fs::read_to_string("readings.txt").expect("could not read readings.txt");
    println!("{text:?}");
    for line in text.lines() {
        println!("line: {line}");
    }
}
```

```console runnable
$ cargo run
   Compiling files v0.1.0 (/home/learner/lab/input-and-output/files)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/files`
"mon 14\ntue 17\nwed 12\nthu 19\nfri 16\n"
line: mon 14
line: tue 17
line: wed 12
line: thu 19
line: fri 16
```

- **`std::fs`** is the part of the standard library for the **file system**: the files and folders on the disk, and the tree of paths that names them.
- `fs::read_to_string("readings.txt")` opens the file, reads everything in it into one `String`, and closes it again. It gives back a `Result`, because a file may not be there; `expect` takes the text out, for now.
- `{text:?}` shows that the file is just text with a `\n` at the end of each line, the same as standard input was in the lesson before.
- `text.lines()` splits it into lines without their `\n`, as in [[text]].

So reading a file gives you a `String`, and everything [[text]] taught about strings works on it.

## Which file? Paths

`"readings.txt"` is a relative path, as [[what-programming-is]] said: it does not start with `/`, so it is looked for in the working directory, which for a program is the folder it was started in. `cargo run` starts the program in the folder you ran it in, here the project folder, which is where `readings.txt` is.

A program should not decide by itself which file to read. Take the path from the first argument, as in the lesson before, so the same program can read any log. And this time, handle the `Err` instead of expecting it away:

```rust
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 2 {
        println!("usage: files FILE");
        return;
    }
    let name = &args[1];
    let text = match fs::read_to_string(name) {
        Ok(text) => text,
        Err(error) => {
            println!("cannot read {name}: {error}");
            return;
        }
    };
    println!("{name} has {} lines", text.lines().count());
}
```

```console runnable
$ cargo run -- readings.txt
   Compiling files v0.1.0 (/home/learner/lab/input-and-output/files)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/files readings.txt`
readings.txt has 5 lines
```

Now the ways it can go wrong. A file that is not there, a folder instead of a file, and a file you are not allowed to read:

```console runnable
$ cargo run -q -- nope.txt
cannot read nope.txt: No such file or directory (os error 2)
$ cargo run -q -- src
cannot read src: Is a directory (os error 21)
```

```console runnable
$ printf 'my diary\n' > secret.txt
$ chmod 000 secret.txt
$ cargo run -q -- secret.txt
cannot read secret.txt: Permission denied (os error 13)
$ rm -f secret.txt
```

- `{error}` prints an `io::Error` as a sentence for people. The sentence comes from the **operating system**, the program that runs the computer and looks after its files (Linux, in the sandbox), and `os error 2` is its own number for "no such file".
- `chmod 000` takes away everyone's permission to read or change the file, so that the read fails. File permissions are part of the Linux course; here they only make an error to look at. `rm -f` deletes the file without asking.

None of these is a bug in the program. A file is outside the program, like typed input, so the program has to be ready for it not to be what it expected.

### Telling the errors apart

Every `io::Error` has a **kind**, an enum from [[enums-and-options]] that says what sort of failure it was: `ErrorKind::NotFound`, `ErrorKind::PermissionDenied`, `ErrorKind::IsADirectory` and more. `error.kind()` gives it, and a `match` can give each one its own message. Change the `Err` arm:

```rust
use std::env;
use std::fs;
use std::io::ErrorKind;

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 2 {
        println!("usage: files FILE");
        return;
    }
    let name = &args[1];
    let text = match fs::read_to_string(name) {
        Ok(text) => text,
        Err(error) => {
            match error.kind() {
                ErrorKind::NotFound => println!("there is no file called {name}"),
                ErrorKind::PermissionDenied => println!("you are not allowed to read {name}"),
                _ => println!("cannot read {name}: {error}"),
            }
            return;
        }
    };
    println!("{name} has {} lines", text.lines().count());
}
```

```console runnable
$ cargo run -- nope.txt
   Compiling files v0.1.0 (/home/learner/lab/input-and-output/files)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/files nope.txt`
there is no file called nope.txt
$ cargo run -q -- src
cannot read src: Is a directory (os error 21)
```

The `_` arm catches every other kind, so the `match` covers them all and the message for those stays the operating system's. Use your own words for the cases you can explain better, and keep the system's sentence for the rest.

### A path from somewhere else

The working directory is where the program was started, not where the program file is. Go up one folder and run the same program by its path:

```console runnable
$ cd ..
$ pwd
/home/learner/lab/input-and-output
$ ./files/target/debug/files readings.txt
there is no file called readings.txt
$ ./files/target/debug/files files/readings.txt
files/readings.txt has 5 lines
$ ./files/target/debug/files /home/learner/lab/input-and-output/files/readings.txt
/home/learner/lab/input-and-output/files/readings.txt has 5 lines
$ cd files
```

- From `input-and-output`, `readings.txt` means `input-and-output/readings.txt`, which is not there.
- `files/readings.txt` is relative too, from the new working directory, and finds it.
- The absolute path, starting with `/`, means the same file wherever the program is started.

````quiz
id: predict-file-lines
question: |
  The file was made with `printf 'apples\npears\n\nplums' > shopping.txt`. What does this program print?

  ```rust
  use std::fs;

  fn main() {
      let text = fs::read_to_string("shopping.txt").expect("could not read shopping.txt");
      println!("{}", text.lines().count());
      for line in text.lines() {
          println!("[{line}]");
      }
  }
  ```
options:
  - text: "`4`, then `[apples]`, `[pears]`, `[]`, `[plums]`"
    correct: true
  - text: "`3`, then `[apples]`, `[pears]`, `[plums]`"
    why: "The empty line between `pears` and `plums` is a line too, and `lines()` gives it as `\"\"`."
  - text: "`4`, then `[apples\\n]`, `[pears\\n]`, `[\\n]`, `[plums]`"
    why: "`lines()` takes the line breaks off. Only `read_line` keeps them."
explain: "The file's text is `\"apples\\npears\\n\\nplums\"`: four lines, one of them empty, and the last one with no line break after it."
````

````quiz
id: predict-missing-file
question: |
  The folder the program runs in has no `notes.txt`. What does this program print? And what does it print after `echo "Buy milk" > notes.txt`?

  ```rust
  use std::fs;

  fn main() {
      match fs::read_to_string("notes.txt") {
          Ok(text) => println!("{} bytes", text.len()),
          Err(error) => println!("{error}"),
      }
  }
  ```
options:
  - text: "`No such file or directory (os error 2)`, then `9 bytes`"
    correct: true
  - text: "A panic, then `9 bytes`"
    why: "Nothing panics: the `Err` arm prints the error and the program ends normally."
  - text: "`No such file or directory (os error 2)`, then `8 bytes`"
    why: "`echo` ends the line with a `\\n`, so the file holds `Buy milk` and one more byte."
  - text: "`0 bytes`, then `9 bytes`"
    why: "A missing file is not an empty one. `read_to_string` gives an `Err`, not an empty `String`."
explain: "A missing file is an `Err`, and `{error}` prints the operating system's sentence. With the file there, the text is `\"Buy milk\\n\"`, 9 bytes."
````

````quiz
id: predict-error-kind
question: |
  What does this program print when there is no `menu.txt`, and what when `menu.txt` is a folder?

  ```rust
  use std::fs;

  fn main() {
      match fs::read_to_string("menu.txt") {
          Ok(text) => println!("{}", text.trim()),
          Err(error) => println!("{:?}", error.kind()),
      }
  }
  ```
options:
  - text: "`NotFound`, then `IsADirectory`"
    correct: true
  - text: "`No such file or directory (os error 2)`, then `Is a directory (os error 21)`"
    why: "That is what `{error}` prints. `error.kind()` is the enum, and `{:?}` prints the name of its variant."
  - text: "`NotFound` both times"
    why: "A folder is there; it is just not a file. Its kind is `IsADirectory`."
explain: "`error.kind()` is an `ErrorKind`, an enum, and `{:?}` prints the variant's name."
````

```quiz
id: relative-path-where
question: "A program reads `data/prices.txt`. You start it from `/home/learner/lab`. Which file does it read?"
options:
  - text: "`/home/learner/lab/data/prices.txt`"
    correct: true
  - text: "The `data/prices.txt` next to the program's own file in `target/debug`"
    why: "A relative path starts from the working directory, where the program was started, not where its file is."
  - text: "`/data/prices.txt`"
    why: "That is an absolute path, with a `/` at the start. `data/prices.txt` has none."
explain: "A relative path is looked for from the working directory. Start the program somewhere else, or give it an absolute path, and it finds another file or none."
```

## Line by line, with a BufReader

`read_to_string` reads the whole file into memory before your code sees the first line. For a list of temperatures that is nothing. For a log file of several gigabytes, it is more memory than the computer may have, and a program that only needs the first lines reads all the rest for nothing.

A **`BufReader`** reads a file a piece at a time instead. It keeps a **buffer**, a small part of memory that it fills with the next big piece of the file, then hands out lines from it, and fills it again when it runs out. Only one piece of the file is ever in memory at once:

```text
  file on disk:  [ mon 14\ntue 17\nwed 12\n ... thousands more lines ... ]
                    |
                    v  one read from the disk fills the buffer
  BufReader:     [ mon 14\ntue 17\nwed 12\nthu ]
                    |
                    v  .lines() hands them out one at a time
  your loop:     "mon 14", then "tue 17", then "wed 12", ...
```

```rust
use std::fs::File;
use std::io::{self, BufRead, BufReader};

fn main() -> io::Result<()> {
    let file = File::open("readings.txt")?;
    let reader = BufReader::new(file);
    for (number, line) in reader.lines().enumerate() {
        let line = line?;
        println!("{}: {line}", number + 1);
    }
    Ok(())
}
```

```console runnable
$ cargo run
   Compiling files v0.1.0 (/home/learner/lab/input-and-output/files)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/files`
1: mon 14
2: tue 17
3: wed 12
4: thu 19
5: fri 16
```

- `use std::io::{self, BufRead, BufReader};` brings in three names from `std::io` at once: `io` itself (that is what `self` means here), `BufRead` and `BufReader`.
- `File::open(path)` opens a file for reading and gives back a `File`, a handle to it, in a `Result`. `?` returns the error from `main` if the file cannot be opened.
- `BufReader::new(file)` wraps the handle in a reader with a buffer.
- `reader.lines()` gives the lines one at a time, each a `Result<String, io::Error>`, just like `io::stdin().lines()` in the first lesson. Standard input has a buffer too; that is where its `lines()` comes from.
- `.enumerate()` counts them from 0, so `number + 1` numbers the lines from 1, as people count.

`lines()` is not a method of `BufReader` itself. It comes from **`BufRead`**, a **trait**: as [[functions-as-values]] put it, a promise a type keeps, here the promise "I can be read line by line". The method can only be used when the trait's name is in scope, which is why `BufRead` is in the `use` line even though the code never writes it again.

When the file is missing, `?` returns the error from `main`, and Rust prints it for a programmer, not a person:

```console runnable
$ mv readings.txt r.txt
$ cargo run -q
Error: Os { code: 2, kind: NotFound, message: "No such file or directory" }
$ mv r.txt readings.txt
```

That is fine for a quick tool of your own. A program for other people uses a `match` and prints a sentence, as above.

**Which to use?** Most files a program reads, a settings file, a list, a day's log, fit easily in memory, and `fs::read_to_string` is the simplest. Use `File::open` and a `BufReader` when the file may be very large, or when the program can stop before the end, with `break`.

## Practice

The folders of these tasks hold the files they read: `week.txt` and `empty.txt` for the first, `books.txt` for the second. Look at them with `cat`.

```task
id: missing-log
title: A log that is not there
goal: |
  `~/lab/input-and-output/temps` reads a thermometer log, one temperature per line, from the file named in its first argument, and prints how many readings it has, the highest and the lowest: `cargo run -- week.txt` prints `5 readings, highest 19, lowest -3`. It panics when the file cannot be read, and for a file with no readings, such as `empty.txt`, it prints nonsense. Make it:

  - print `cannot read NAME: ` and the error, for `cargo run -- no-such-file.txt` exactly `cannot read no-such-file.txt: No such file or directory (os error 2)`;
  - print `no readings in empty.txt` for a file with no readings;
  - and print nothing else in either case.

  The build has no warnings.
hints:
  - "Replace the `.unwrap()` with a `match` on `fs::read_to_string(name)`, and print `{error}` in the `Err` arm."
  - "After the loop, `count == 0` means there were no readings: print the message and `return`."
folder: /home/learner/lab/input-and-output/temps
setup: |
  @include shared/reading.sh
checks:
  - name: A week of readings gives the count, highest and lowest
    run: |
      cd /home/learner/lab/input-and-output/temps && printf '14\n17\n-3\n19\n\n16\n' > week.txt
      sy-run /home/learner/lab/input-and-output/temps week.txt
    expect: 5 readings, highest 19, lowest -3
  - name: A missing file gets the cannot read message
    run: sy-run /home/learner/lab/input-and-output/temps no-such-file.txt
    expect: "cannot read no-such-file.txt: No such file or directory (os error 2)"
  - name: A folder gets the cannot read message too
    run: sy-run /home/learner/lab/input-and-output/temps src
    expect: "cannot read src: Is a directory (os error 21)"
  - name: A file with no readings says so
    run: |
      cd /home/learner/lab/input-and-output/temps && : > empty.txt
      sy-run /home/learner/lab/input-and-output/temps empty.txt
    expect: no readings in empty.txt
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/temps
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/temps
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;

  // prints the highest and lowest temperature in a thermometer log, one reading per line
  fn main() {
      let args: Vec<String> = env::args().collect();
      if args.len() != 2 {
          println!("usage: temps FILE");
          return;
      }
      let name = &args[1];
      let text = match fs::read_to_string(name) {
          Ok(text) => text,
          Err(error) => {
              println!("cannot read {name}: {error}");
              return;
          }
      };

      let mut count = 0;
      let mut highest = i32::MIN;
      let mut lowest = i32::MAX;
      for line in text.lines() {
          let Ok(degrees) = line.trim().parse::<i32>() else {
              continue;
          };
          count += 1;
          if degrees > highest {
              highest = degrees;
          }
          if degrees < lowest {
              lowest = degrees;
          }
      }

      if count == 0 {
          println!("no readings in {name}");
          return;
      }
      println!("{count} readings, highest {highest}, lowest {lowest}");
  }
  RS
  cargo run -- week.txt
```

```task
id: find-a-word
title: Find the lines with a word
goal: |
  `~/lab/input-and-output/find_word` checks its two arguments, a word and a file, and stops at a `todo!`. Finish it: open the file with `File::open`, read it line by line with a `BufReader`, not all at once, and print every line that contains the word, with its line number counted from 1. `cargo run -- Dahl books.txt` prints:

  ```text
  2: Matilda, Roald Dahl
  3: The BFG, Roald Dahl
  ```

  When no line has the word, it prints `no lines with "Austen"` (with the word it was given). When the file cannot be opened, it prints `cannot open NAME: ` and the error. The build has no warnings.
hints:
  - "You need `use std::fs::File;` and `use std::io::{BufRead, BufReader};`."
  - "`match File::open(name)` like the `match` on `read_to_string` in this lesson, then `for (index, line) in BufReader::new(file).lines().enumerate()`."
  - "Each `line` is a `Result`: take the `String` out with a `match`, then `line.contains(word)`. Count the lines you print, to know whether there were none."
folder: /home/learner/lab/input-and-output/find_word
setup: |
  @include shared/reading.sh
checks:
  - name: The lines with Dahl are printed with their numbers
    run: |
      cd /home/learner/lab/input-and-output/find_word && printf 'The Hobbit, J. R. R. Tolkien\nMatilda, Roald Dahl\nThe BFG, Roald Dahl\nSmall Gods, Terry Pratchett\nMort, Terry Pratchett\n' > books.txt
      sy-run /home/learner/lab/input-and-output/find_word Dahl books.txt
    expect: |-
      2: Matilda, Roald Dahl
      3: The BFG, Roald Dahl
  - name: A word with a space in it, and the first and last lines, work too
    run: |
      cd /home/learner/lab/input-and-output/find_word && printf 'The Hobbit, J. R. R. Tolkien\nMatilda, Roald Dahl\nThe BFG, Roald Dahl\nSmall Gods, Terry Pratchett\nMort, Terry Pratchett\n' > books.txt
      sy-run /home/learner/lab/input-and-output/find_word 'The ' books.txt
      sy-run /home/learner/lab/input-and-output/find_word Mort books.txt
    expect: |-
      1: The Hobbit, J. R. R. Tolkien
      3: The BFG, Roald Dahl
      5: Mort, Terry Pratchett
  - name: A word in no line says so
    run: sy-run /home/learner/lab/input-and-output/find_word Austen books.txt
    expect: no lines with "Austen"
  - name: A missing file gets the cannot open message
    run: sy-run /home/learner/lab/input-and-output/find_word Dahl no-such-file.txt
    expect: "cannot open no-such-file.txt: No such file or directory (os error 2)"
  - name: src/main.rs uses a BufReader and not read_to_string
    run: |
      grep -c 'BufReader::new' /home/learner/lab/input-and-output/find_word/src/main.rs
      grep -c 'read_to_string' /home/learner/lab/input-and-output/find_word/src/main.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/find_word
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/find_word
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs::File;
  use std::io::{BufRead, BufReader};

  // prints each line of FILE that contains WORD, with its line number: `find_word Dahl books.txt`
  fn main() {
      let args: Vec<String> = env::args().collect();
      if args.len() != 3 {
          println!("usage: find_word WORD FILE");
          return;
      }
      let word = &args[1];
      let name = &args[2];
      let file = match File::open(name) {
          Ok(file) => file,
          Err(error) => {
              println!("cannot open {name}: {error}");
              return;
          }
      };

      let mut found = 0;
      for (index, line) in BufReader::new(file).lines().enumerate() {
          let line = match line {
              Ok(line) => line,
              Err(error) => {
                  println!("cannot read {name}: {error}");
                  return;
              }
          };
          if line.contains(word) {
              println!("{}: {line}", index + 1);
              found += 1;
          }
      }
      if found == 0 {
          println!("no lines with {word:?}");
      }
  }
  RS
  cargo run -- Dahl books.txt
```

```mistakes
- **Expecting the file to be there.** `fs::read_to_string(name).unwrap()` panics the first time someone gives a wrong name. A missing file is a normal event: `match` on the `Result` and say which file could not be read and why.
- **Looking in the wrong folder.** A relative path is found from the working directory, where the program was started. "No such file or directory" for a file you can see often means you ran the program from another folder: check with `pwd`, or give an absolute path.
- **Forgetting the trait.** `reader.lines()` without `use std::io::BufRead;` is `error[E0599]`, "no method named `lines` found for struct `BufReader<R>` in the current scope", and rustc says "trait `BufRead` which provides `lines` is implemented but not in scope; perhaps you want to import it".
- **Forgetting that each line is a `Result`.** `reader.lines()` gives `Result<String, io::Error>` items, so `line.contains(word)` on one is an error until you take the `String` out with `?` or a `match`.
- **Reading a huge file whole.** `read_to_string` on a file of several gigabytes needs that much memory. Read it with a `BufReader` instead.
- **Printing the `?` error to people.** `Error: Os { code: 2, kind: NotFound, message: "No such file or directory" }` is for programmers. Print `{error}` in a sentence of your own.
```

## Words from this lesson

- **file**: a named piece of data on the disk that stays after the program that wrote it ends.
- **disk**: the computer's long-term storage, where files are kept.
- **`std::fs`**: the part of the standard library for the file system.
- **file system**: the files and folders on the disk, and the paths that name them.
- **`fs::read_to_string`**: reads a whole file into a `String`, in a `Result`.
- **operating system**: the program that runs the computer and looks after its files; Linux in the sandbox.
- **`ErrorKind`**: the enum that says what sort of failure an `io::Error` was, such as `NotFound` or `PermissionDenied`.
- **`File::open`**: opens a file for reading and gives back a handle to it, in a `Result`.
- **`BufReader`**: reads a file a piece at a time through a buffer, and hands out lines with `lines()`.
- **buffer**: a small part of memory that holds the next piece of a file, so the program does not go back to the disk for every line.
- **`BufRead`**: the trait that gives `lines()`; its name must be in scope with `use` to call it.
- **trait**: a promise a type keeps, such as "I can be read line by line".
