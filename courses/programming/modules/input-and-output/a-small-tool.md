---
id: a-small-tool
title: A small tool
summary: "Everything in this module, in one program: `wordcount`, a word counter like the system's `wc`. It is planned from a written spec with the design recipe, its counting is written test first as a function that does no input or output, and `main` around it reads arguments, files and standard input, writes results and errors to the right streams and ends with the right exit code."
minutes: 50
objectives:
  - Plan a command-line tool from a written spec, with examples worked by hand first
  - Keep the work in a function that does no input or output, and test it before using it
  - Write a `main` that takes file names as arguments, reads standard input when there are none, and carries on past a file it cannot read
  - Check the tool against the system's `wc`, and explain where the two differ
sources:
  - title: The Rust Programming Language, An I/O Project
    url: https://doc.rust-lang.org/book/ch12-00-an-io-project.html
  - title: The standard library, std::io::read_to_string
    url: https://doc.rust-lang.org/std/io/fn.read_to_string.html
  - title: The standard library, str::split_whitespace
    url: https://doc.rust-lang.org/std/primitive.str.html#method.split_whitespace
  - title: GNU coreutils, wc invocation
    url: https://www.gnu.org/software/coreutils/manual/html_node/wc-invocation.html
resources:
  - title: The Rust Programming Language, Refactoring to Improve Modularity and Error Handling
    url: https://doc.rust-lang.org/book/ch12-03-improving-error-handling-and-modularity.html
    kind: guide
    note: "The Book's own small tool, `minigrep`, split the same way: the work in functions, the input and output in `main`."
  - title: Command Line Applications in Rust
    url: https://rust-cli.github.io/book/index.html
    kind: book
    note: A short book on writing real command-line tools in Rust, for after the Rust course.
---

## A tool of your own

Linux comes with **`wc`**, for word count: give it a file and it says how many lines, words and bytes the file has. In this lesson you build your own, `wordcount`. It is small, but it is a real tool: it takes file names as arguments, reads files, falls back to standard input, writes its results and its complaints to different places, and tells a script whether it worked.

It uses every lesson of this module, and the way of working from [[problem-solving]] and [[testing]]: the spec first, then examples by hand, then tests, then the code.

## The spec

The design recipe starts with the **spec**, short for the specification of [[testing]]: what the program must do, written down before any code, with its awkward cases:

```text
wordcount [FILE]...

  For each FILE, print its number of lines, words and characters, then its name:
      LINES WORDS CHARACTERS NAME
  With more than one FILE, print one more line that adds them up, named "total".
  With no FILE, count standard input instead, and print the three numbers with no name.

  A line is a line as lines() finds it. A word is a run of characters between whitespace,
  as split_whitespace() finds it. Every char is a character, line breaks included.

  A FILE that cannot be read: "wordcount: cannot read NAME: " and the error, on standard
  error; the other files are still counted. The exit code is then 1, and otherwise 0.
```

Every lesson of this module is in it: arguments (`FILE`), files, standard input, standard output for the results, standard error for the complaints, and the exit code.

## Examples by hand

Before code, work examples, as [[problem-solving]] taught, including the awkward ones:

| Text | Lines | Words | Characters | Why |
| --- | --- | --- | --- | --- |
| `"the cat sat\non the mat\n"` | 2 | 6 | 23 | 11 and 10 visible characters, and 2 line breaks |
| `""` | 0 | 0 | 0 | nothing at all is a fair input |
| `"  lots   of\tspace  \n\n"` | 2 | 3 | 21 | runs of spaces and tabs are not words; the empty second line is a line |
| `"café au lait\n"` | 1 | 3 | 13 | `é` is one character, though it is two bytes |

The system's `wc` can check the first one. Its third number is bytes, not characters, which for text with no accents is the same:

```console runnable
$ cd ~/lab/input-and-output && mkdir -p check && cd check
$ printf 'the cat sat\non the mat\n' > cat.txt
$ wc cat.txt
 2  6 23 cat.txt
$ cd ..
```

`wc` agrees: 2 lines, 6 words, 23 bytes.

````quiz
id: predict-counts-by-hand
question: |
  What does the finished `wordcount` print for this input, with no final line break?

  ```console
  $ printf 'one  two\n\nthree' | cargo run -q
  ```
options:
  - text: "`3 3 15`"
    correct: true
  - text: "`2 3 15`"
    why: "`lines()` counts the last line even without a `\\n` after it: `one  two`, the empty line and `three`."
  - text: "`3 4 15`"
    why: "The two spaces between `one` and `two` are one gap, not a word. `split_whitespace` finds 3 words."
  - text: "`3 3 13`"
    why: "Count every character: 8 in `one  two`, 2 line breaks and 5 in `three` make 15."
explain: "Three lines, three words, and 8 + 1 + 1 + 5 = 15 characters."
````

## The shape: a core with no I/O

The tool has two kinds of work. Counting is pure, as [[functions]] put it: give it a text and it gives back three numbers, the same every time, touching nothing outside. Everything else is I/O: reading arguments, files and standard input, printing, choosing the exit code. I/O can fail and is hard to test; counting cannot fail and is easy to test.

So keep them apart. Put the counting in one function that takes a `&str` and does no I/O at all, the program's **pure core**, and keep all the I/O in `main`, at the **edges** of the program:

```text
   arguments,                     count(text) -> Counts              standard output,
   files,           main reads    no I/O: the same text always       standard error,
   standard input  ===========>   gives the same numbers   ========> exit code
                                  tested with #[test]                 main writes and decides
```

`count` never needs to know whether its text came from a file, a pipe or a test. That is what lets the tests below call it with a plain string.

## Test first

Press **Prepare the sandbox for this task** below. It makes `~/lab/input-and-output/wordcount`, with a `Counts` struct for the three numbers, a `count` function that is still a `todo!`, a `main` that counts standard input, and four tests, the four examples from the table:

```rust
#[test]
fn two_lines() {
    let expected = Counts { lines: 2, words: 6, chars: 23 };
    assert_eq!(count("the cat sat\non the mat\n"), expected);
}
```

The tests come before the code, as in [[testing]]. Run them, and they fail, all four, at the `todo!`:

```console runnable
$ cd ~/lab/input-and-output/wordcount
$ cargo test
   Compiling wordcount v0.1.0 (/home/learner/lab/input-and-output/wordcount)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running unittests src/main.rs (target/debug/deps/wordcount-e1550a25e748f925)

running 4 tests
test accents_are_one_character ... FAILED
test nothing_at_all ... FAILED
test spaces_and_tabs ... FAILED
test two_lines ... FAILED

failures:

---- accents_are_one_character stdout ----

thread 'accents_are_one_character' (977509) panicked at src/main.rs:14:5:
not yet implemented: count the lines, words and characters of "café au lait\n"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

---- nothing_at_all stdout ----

thread 'nothing_at_all' (977510) panicked at src/main.rs:14:5:
not yet implemented: count the lines, words and characters of ""

---- spaces_and_tabs stdout ----

thread 'spaces_and_tabs' (977511) panicked at src/main.rs:14:5:
not yet implemented: count the lines, words and characters of "  lots   of\tspace  \n\n"

---- two_lines stdout ----

thread 'two_lines' (977512) panicked at src/main.rs:14:5:
not yet implemented: count the lines, words and characters of "the cat sat\non the mat\n"


failures:
    accents_are_one_character
    nothing_at_all
    spaces_and_tabs
    two_lines

test result: FAILED. 0 passed; 4 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin wordcount`
```

The `main` it came with already reads standard input in one line you have not seen yet:

- **`io::read_to_string(io::stdin())`** reads everything from standard input, up to the end of input, into one `String`, as `fs::read_to_string` does for a file. Like the other reads, it gives back an `io::Result`.

That is all the I/O the first task needs. The rest is the counting, and every method it needs is from [[text]]. When you have a first version, `cargo test` says which examples it gets wrong. A first try that counts characters with `text.len()` gets one wrong, and the test says by how much:

```console
$ cargo test
   Compiling wordcount v0.1.0 (/home/learner/lab/input-and-output/wordcount)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running unittests src/main.rs (target/debug/deps/wordcount-e1550a25e748f925)

running 4 tests
test accents_are_one_character ... FAILED
test spaces_and_tabs ... ok
test nothing_at_all ... ok
test two_lines ... ok

failures:

---- accents_are_one_character stdout ----

thread 'accents_are_one_character' (979443) panicked at src/main.rs:50:5:
assertion `left == right` failed
  left: Counts { lines: 1, words: 3, chars: 14 }
 right: Counts { lines: 1, words: 3, chars: 13 }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    accents_are_one_character

test result: FAILED. 3 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin wordcount`
```

`left` is what `count` gave back and `right` what the test expected: 14 is the number of bytes in `"café au lait\n"`, not the number of characters. That is exactly the mistake the awkward example was there to catch.

```task
id: count-a-text
title: Count a text
goal: |
  In `~/lab/input-and-output/wordcount`, write the body of `count` so that it gives back the lines, words and characters of `text` as the spec says, and the four tests in `src/main.rs` pass. Leave `main` and the tests as they are. Then `printf 'the cat sat\non the mat\n' | cargo run -q` prints `2 6 23`. The checks also feed it texts that are not in the tests, and the build has no warnings.
hints:
  - "`count` builds a `Counts` and gives it back: `Counts { lines: ..., words: ..., chars: ... }`."
  - "Each number is one method from [[text]] followed by `.count()`: `text.lines()`, `text.split_whitespace()` and `text.chars()`."
  - "`text.len()` counts bytes, and `é` is two of them."
folder: /home/learner/lab/input-and-output/wordcount
setup: |
  @include shared/tool.sh
checks:
  - name: The tests in src/main.rs pass
    run: cd /home/learner/lab/input-and-output/wordcount && cargo test --offline -q 2>&1 | grep '^test result'
    match: 'test result: ok\. [1-9][0-9]* passed; 0 failed.*'
  - name: The cat sat on the mat is 2 6 23
    run: printf 'the cat sat\non the mat\n' | sy-run /home/learner/lab/input-and-output/wordcount
    expect: 2 6 23
  - name: No input at all is 0 0 0
    run: printf '' | sy-run /home/learner/lab/input-and-output/wordcount
    expect: 0 0 0
  - name: Accents count as one character, and a last line without a line break still counts
    run: |
      printf 'café au lait\n' | sy-run /home/learner/lab/input-and-output/wordcount
      printf 'one  two\n\nthree' | sy-run /home/learner/lab/input-and-output/wordcount
      printf '\tTabs\tand  spaces \n' | sy-run /home/learner/lab/input-and-output/wordcount
    expect: |-
      1 3 13
      3 3 15
      1 3 19
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/wordcount
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/wordcount
  cat > src/main.rs <<'RS'
  use std::io;

  // what wordcount counts in one text
  #[derive(Debug, PartialEq)]
  struct Counts {
      lines: usize,
      words: usize,
      chars: usize,
  }

  // counts the lines, words and characters of `text`: a word is a run of characters between
  // whitespace, and every char counts as a character, line breaks too
  fn count(text: &str) -> Counts {
      Counts {
          lines: text.lines().count(),
          words: text.split_whitespace().count(),
          chars: text.chars().count(),
      }
  }

  // wordcount [FILE]...: for now it counts what comes in on standard input
  fn main() -> io::Result<()> {
      let text = io::read_to_string(io::stdin())?;
      let counts = count(&text);
      println!("{} {} {}", counts.lines, counts.words, counts.chars);
      Ok(())
  }

  #[test]
  fn two_lines() {
      let expected = Counts { lines: 2, words: 6, chars: 23 };
      assert_eq!(count("the cat sat\non the mat\n"), expected);
  }

  #[test]
  fn nothing_at_all() {
      let expected = Counts { lines: 0, words: 0, chars: 0 };
      assert_eq!(count(""), expected);
  }

  #[test]
  fn spaces_and_tabs() {
      let expected = Counts { lines: 2, words: 3, chars: 21 };
      assert_eq!(count("  lots   of\tspace  \n\n"), expected);
  }

  #[test]
  fn accents_are_one_character() {
      let expected = Counts { lines: 1, words: 3, chars: 13 };
      assert_eq!(count("café au lait\n"), expected);
  }
  RS
  cargo test
  printf 'the cat sat\non the mat\n' | cargo run -q
```

## The edges: files, totals and failures

With `count` tested, `main` is only plumbing. Plan it in plain words first, as [[problem-solving]] taught, one step for each rule of the spec:

1. Collect the arguments. The file names are everything after the program: `&args[1..]`.
2. When there are no names, read all of standard input, count it, print the three numbers, and end with 0.
3. Otherwise, for each name: read the file. When that works, count it, print the numbers and the name, and add them to a running total, as in [[repetition]]. When it does not, write the message on standard error, remember that something failed, and go on to the next name.
4. When there was more than one name, print the total.
5. End with 1 when any file failed, and 0 when none did.

Each step is something this module taught:

| Step | From the lesson |
| --- | --- |
| 1, the names | [Command-line arguments](#/learn/programming/input-and-output/command-line-arguments): `env::args()` and the slice `&args[1..]` |
| 2, standard input | [Reading what someone types](#/learn/programming/input-and-output/reading-the-keyboard), and `io::read_to_string` above |
| 3, each file | [Reading files](#/learn/programming/input-and-output/reading-files): a `match` on `fs::read_to_string(name)` |
| 3, the message, and 5 | [Exit codes and error output](#/learn/programming/input-and-output/exit-codes): `eprintln!` and `ExitCode` |

Two details are new. Step 3 says "go on": unlike the programs before, a failure here must not `return` from `main`, or the files after it would never be counted. Keep a `let mut failed = false;` instead, set it to `true`, and decide the exit code at the very end.

And the running total is a `Counts` too. A method on `Counts`, as in [[structs]], keeps the adding in one place:

```rust
impl Counts {
    // adds another text's counts to these, for the total
    fn add(&mut self, other: &Counts) {
        self.lines += other.lines;
        self.words += other.words;
        self.chars += other.chars;
    }
}
```

`&mut self` because adding changes the total; `other: &Counts` because it only reads the other counts, as in [[memory-and-ownership]].

````quiz
id: predict-one-bad-file
question: |
  The finished `wordcount` is run as `cargo run -q -- cat.txt nope.txt 2> /dev/null; echo $?`, where `cat.txt` is the file from the examples and there is no `nope.txt`. What does it print?
options:
  - text: "`2 6 23 cat.txt`, `2 6 23 total`, then `1`"
    correct: true
  - text: "`2 6 23 cat.txt`, then `1`"
    why: "Two names were given, so the spec asks for a total line, even though only one file could be counted."
  - text: "`2 6 23 cat.txt`, the cannot read message, `2 6 23 total`, then `1`"
    why: "The message goes to standard error, and `2> /dev/null` throws that away."
  - text: "`2 6 23 cat.txt`, `2 6 23 total`, then `0`"
    why: "A file could not be read, so the spec says the exit code is 1."
explain: "The readable file is counted, the total covers what could be counted, the message is thrown away with standard error, and the exit code reports the failure."
````

```task
id: count-files
title: Count files, with a total
goal: |
  Finish `wordcount` in `~/lab/input-and-output/wordcount` so that it does everything the spec in this lesson says. With `cat.txt` and `books.txt`, the two files in its folder, `cargo run -q -- cat.txt no-such-file.txt books.txt; echo $?` prints this, where the second line is on standard error and the rest on standard output:

  ```text
  2 6 23 cat.txt
  wordcount: cannot read no-such-file.txt: No such file or directory (os error 2)
  3 10 62 books.txt
  5 16 85 total
  1
  ```

  With no file names it still counts standard input, as before. Keep `count` and its tests, and leave no warnings.
hints:
  - "`main` now returns an `ExitCode`, so `?` no longer works in it: read standard input with a `match` on `io::read_to_string(io::stdin())`."
  - "`let names = &args[1..];`, then `if names.is_empty() { ... return ExitCode::SUCCESS; }` for standard input."
  - "Before the loop, `let mut total = Counts { lines: 0, words: 0, chars: 0 };` and `let mut failed = false;`. After it, `if names.len() > 1` print the total."
folder: /home/learner/lab/input-and-output/wordcount
setup: |
  @include shared/tool.sh
checks:
  - name: One file is counted, with its name
    run: |
      cd /home/learner/lab/input-and-output/wordcount && printf 'the cat sat\non the mat\n' > cat.txt
      sy-run . cat.txt < /dev/null
    expect: 2 6 23 cat.txt
  - name: Two files are counted, then the total
    run: |
      cd /home/learner/lab/input-and-output/wordcount && printf 'the cat sat\non the mat\n' > cat.txt && printf 'Matilda, Roald Dahl\nThe BFG, Roald Dahl\nMort, Terry Pratchett\n' > books.txt
      sy-run . cat.txt books.txt < /dev/null; echo "exit code $?"
    expect: |-
      2 6 23 cat.txt
      3 10 62 books.txt
      5 16 85 total
      exit code 0
  - name: A file that cannot be read is skipped, the rest are counted, and the exit code is 1
    run: |
      cd /home/learner/lab/input-and-output/wordcount && printf 'the cat sat\non the mat\n' > cat.txt && printf 'Matilda, Roald Dahl\nThe BFG, Roald Dahl\nMort, Terry Pratchett\n' > books.txt
      sy-run . cat.txt no-such-file.txt books.txt < /dev/null; echo "exit code $?"
    expect: |-
      2 6 23 cat.txt
      3 10 62 books.txt
      5 16 85 total
      exit code 1
  - name: The cannot read message is on standard error
    run: |
      cd /home/learner/lab/input-and-output/wordcount && sy-build . > /dev/null && ./target/debug/wordcount no-such-file.txt < /dev/null 2>&1 > /dev/null
    expect: "wordcount: cannot read no-such-file.txt: No such file or directory (os error 2)"
  - name: With no file names it still counts standard input
    run: printf 'one two\n' | sy-run /home/learner/lab/input-and-output/wordcount; echo "exit code $?"
    expect: |-
      1 2 8
      exit code 0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/wordcount
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/wordcount
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;
  use std::io;
  use std::process::ExitCode;

  // what wordcount counts in one text
  #[derive(Debug, PartialEq)]
  struct Counts {
      lines: usize,
      words: usize,
      chars: usize,
  }

  impl Counts {
      // adds another text's counts to these, for the total
      fn add(&mut self, other: &Counts) {
          self.lines += other.lines;
          self.words += other.words;
          self.chars += other.chars;
      }
  }

  // counts the lines, words and characters of `text`: a word is a run of characters between
  // whitespace, and every char counts as a character, line breaks too
  fn count(text: &str) -> Counts {
      Counts {
          lines: text.lines().count(),
          words: text.split_whitespace().count(),
          chars: text.chars().count(),
      }
  }

  // wordcount [FILE]...: counts each FILE, and a total when there are several, or standard input
  // when there are none
  fn main() -> ExitCode {
      let args: Vec<String> = env::args().collect();
      let names = &args[1..];

      if names.is_empty() {
          let text = match io::read_to_string(io::stdin()) {
              Ok(text) => text,
              Err(error) => {
                  eprintln!("wordcount: cannot read standard input: {error}");
                  return ExitCode::FAILURE;
              }
          };
          let counts = count(&text);
          println!("{} {} {}", counts.lines, counts.words, counts.chars);
          return ExitCode::SUCCESS;
      }

      let mut total = Counts { lines: 0, words: 0, chars: 0 };
      let mut failed = false;
      for name in names {
          match fs::read_to_string(name) {
              Ok(text) => {
                  let counts = count(&text);
                  println!("{} {} {} {name}", counts.lines, counts.words, counts.chars);
                  total.add(&counts);
              }
              Err(error) => {
                  eprintln!("wordcount: cannot read {name}: {error}");
                  failed = true;
              }
          }
      }
      if names.len() > 1 {
          println!("{} {} {} total", total.lines, total.words, total.chars);
      }
      if failed {
          ExitCode::FAILURE
      } else {
          ExitCode::SUCCESS
      }
  }

  #[test]
  fn two_lines() {
      let expected = Counts { lines: 2, words: 6, chars: 23 };
      assert_eq!(count("the cat sat\non the mat\n"), expected);
  }

  #[test]
  fn nothing_at_all() {
      let expected = Counts { lines: 0, words: 0, chars: 0 };
      assert_eq!(count(""), expected);
  }

  #[test]
  fn spaces_and_tabs() {
      let expected = Counts { lines: 2, words: 3, chars: 21 };
      assert_eq!(count("  lots   of\tspace  \n\n"), expected);
  }

  #[test]
  fn accents_are_one_character() {
      let expected = Counts { lines: 1, words: 3, chars: 13 };
      assert_eq!(count("café au lait\n"), expected);
  }
  RS
  cargo test
  cargo run -q -- cat.txt books.txt
```

## Checking it against wc

With both tasks done, compare your tool with the one Linux ships:

```console runnable
$ cargo run -q -- cat.txt books.txt
2 6 23 cat.txt
3 10 62 books.txt
5 16 85 total
$ wc cat.txt books.txt
 2  6 23 cat.txt
 3 10 62 books.txt
 5 16 85 total
```

The same numbers, and even the same `total` line; `wc` only lines its columns up. Where the two differ, the spec says why:

```console runnable
$ printf 'café\n' | cargo run -q
1 1 5
$ printf 'café\n' | wc
      1       1       6
$ printf 'one  two\n\nthree' | cargo run -q
3 3 15
$ printf 'one  two\n\nthree' | wc
      2       3      15
```

- `wc` counts bytes, and `é` is two of them; `wordcount` counts characters.
- `wc` counts line breaks, and the last line of the second text has none; `wordcount` counts lines as `lines()` finds them, and that last line is one.

Neither is wrong. Each does what its spec says, which is why a tool needs one, and why the awkward examples belong in it.

````quiz
id: predict-wc-bytes
question: |
  What do these two commands print?

  ```console
  $ printf 'naïve\n' | cargo run -q
  $ printf 'naïve\n' | wc
  ```
options:
  - text: "`1 1 6` from `wordcount`, and 1, 1 and 7 from `wc`"
    correct: true
  - text: "`1 1 6` from both"
    why: "`wc`'s third number is bytes. `ï` takes two bytes in UTF-8, so `wc` counts 7."
  - text: "`1 1 7` from both"
    why: "`wordcount` counts characters with `chars()`: n, a, ï, v, e and the line break are 6."
explain: "`naïve` is 5 characters and 6 bytes; with the line break, 6 characters and 7 bytes."
````

```quiz
id: why-pure-core
question: "Why does `count` take a `&str` instead of a file name?"
options:
  - text: "So that it does no I/O: the tests can call it with a plain string, and `main` can give it text from a file or from standard input alike"
    correct: true
  - text: "Because a function cannot open a file"
    why: "Any function can open a file. Keeping `count` free of I/O is a choice, and it is what makes it easy to test."
  - text: "Because `&str` is faster to count than a `String`"
    why: "Speed is not the point. A `count` that opened files itself could not count standard input, and every test would need a file."
explain: "Keep the work in functions with no I/O, and the I/O at the edges, in `main`."
```

```mistakes
- **Counting bytes as characters.** `text.len()` is the number of bytes, so `"café au lait\n"` counts 14 instead of 13, and the test says `left: Counts { lines: 1, words: 3, chars: 14 }`. Count characters with `text.chars().count()`.
- **Stopping at the first bad file.** A `return` in the `Err` arm leaves `main`, and the files after it are never counted. Remember the failure in a `mut` flag and decide the exit code at the end.
- **A method that changes `self` through `&self`.** `fn add(&self, other: &Counts)` is `error[E0594]`, "cannot assign to `self.lines`, which is behind a `&` reference", and rustc suggests `&mut self`.
- **Handing over the counts instead of lending them.** `total.add(counts)` is `error[E0308]: mismatched types`, "expected `&Counts`, found `Counts`"; rustc's help, "consider borrowing here", gives `total.add(&counts)`.
- **Reading standard input when files were named.** Then the program waits at the keyboard instead of counting the files. Look at the names first, and read standard input only when there are none.
- **Doing I/O inside `count`.** A `count` that opens a file or prints cannot be tested with a string, and cannot count standard input. Keep it pure, and do the reading and writing in `main`.
```

## Words from this lesson

- **`wc`**: the system's word count tool, which prints lines, words and bytes.
- **spec**: short for specification; what a program must do, written down before the code, with its awkward cases.
- **pure core**: the part of a program that does the work with no input or output, so it is easy to test.
- **edges**: the parts of a program that do the input and output, kept in `main`.
- **`io::read_to_string`**: reads everything from a stream such as standard input, up to its end, into one `String`.
