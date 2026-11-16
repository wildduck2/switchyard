---
id: exit-codes
title: Exit codes and error output
summary: "A program tells whoever started it whether it worked with an exit code, 0 for success and anything else for failure, and writes its complaints to standard error, so they never mix with its real output. This lesson reads exit codes with `$?`, chooses them with `ExitCode`, and moves error messages to `eprintln!`."
minutes: 40
objectives:
  - Say what an exit code is, read the last one with `echo $?`, and name the codes a Rust program ends with by itself
  - Choose a program's exit code by returning an `ExitCode` from `main`, following 0, 1 and 2
  - Write error messages to standard error with `eprintln!`, and say why they do not belong on standard output
  - Send standard output and standard error to different places with `>`, `2>` and `/dev/null`
sources:
  - title: The standard library, std::process::ExitCode
    url: https://doc.rust-lang.org/std/process/struct.ExitCode.html
  - title: The standard library, the eprintln! macro
    url: https://doc.rust-lang.org/std/macro.eprintln.html
  - title: The Rust Programming Language, Writing Error Messages to Standard Error
    url: https://doc.rust-lang.org/book/ch12-06-writing-to-stderr-instead-of-stdout.html
  - title: The standard library, std::process::exit
    url: https://doc.rust-lang.org/std/process/fn.exit.html
resources:
  - title: The Bash manual, Exit Status
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
    kind: reference
    note: What the shell does with exit codes, and which numbers mean what by convention.
  - title: The Bash manual, Redirections
    url: https://www.gnu.org/software/bash/manual/html_node/Redirections.html
    kind: reference
    note: "Every way to point a command's input and outputs somewhere else, including `2>` and `2>&1`; zsh does the same."
---

## Did it work?

A program's words are for people. When another program starts yours, a script, a grader like the checks in this course, or the shell running `cargo build && cargo run`, it cannot read "cannot read notes.txt" and understand it. It needs a plain answer: did it work or not?

And people need something too. When they save a program's output in a file, or pipe it into another program, the complaints should not end up in the middle of the data. They should still appear on the screen, where someone will see them.

This lesson gives your programs both: an exit code for the first, and standard error for the second.

## Exit codes

An **exit code**, also called an **exit status**, is a whole number from 0 to 255 that a program hands back to whoever started it, when it ends. **0 means it worked.** Any other number means it failed, and programs use different numbers to say how.

The shell keeps the last command's exit code in `$?`, a **shell variable**: a name the shell holds a value under, the way a Rust program holds one in a `let`. `echo $?` prints it. In your terminal, go into the `files` project or any other, and try `ls` on a folder that is there and one that is not:

```console runnable
$ ls src
main.rs
$ echo $?
0
$ ls nope
ls: cannot access 'nope': No such file or directory
$ echo $?
2
```

`ls` found `src` and said so with 0. It did not find `nope`, printed a message for you and handed back 2 for whatever started it. `$?` changes after every command, so look at it straight after the one you care about.

This is what makes `&&` work. `A && B` runs `B` only when `A` ended with 0:

```console runnable
$ ls src && echo "found it"
main.rs
found it
$ ls nope && echo "found it"
ls: cannot access 'nope': No such file or directory
```

`cargo build && cargo run` relies on it: when the build fails, Cargo ends with a code other than 0, and the run never starts.

## The codes a Rust program gives by itself

Make a project for this lesson and paste in a program that ends in three different ways, depending on its argument:

```sh runnable
mkdir -p ~/lab/input-and-output && cd ~/lab/input-and-output && cargo new exits && cd exits
```

```rust
use std::env;
use std::num::ParseIntError;

fn main() -> Result<(), ParseIntError> {
    let args: Vec<String> = env::args().collect();
    let count: u32 = args[1].parse()?;
    println!("count is {count}");
    Ok(())
}
```

Build it once with `cargo build`, then run it each way, with `echo $?` after each run, on the same line after a `;`, which separates two commands:

```console runnable
$ cargo run -q -- 5; echo $?
count is 5
0
$ cargo run -q -- five; echo $?
Error: ParseIntError { kind: InvalidDigit }
1
$ cargo run -q; echo $?

thread 'main' (882426) panicked at src/main.rs:6:26:
index out of bounds: the len is 1 but the index is 1
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
101
```

| How `main` ends | Exit code |
| --- | --- |
| it returns normally, or with `Ok` | 0 |
| it returns an `Err` | 1 |
| the program panics | 101 |

So every program you have written was already telling the shell something. The pancake recipe of [Command-line arguments](#/learn/programming/input-and-output/command-line-arguments) returned normally after its usage message, so it ended with 0 and claimed it had worked. That is the next thing to fix.

````quiz
id: predict-panic-code
question: |
  What does `echo $?` print straight after this program has run?

  ```rust
  fn main() {
      let prices = [250, 400];
      println!("{}", prices[0]);
      let index = prices.len();
      println!("{}", prices[index]);
  }
  ```
options:
  - text: "`101`"
    correct: true
  - text: "`0`"
    why: "The program printed `250` first, but it did not end normally: `prices[2]` is out of bounds and panics."
  - text: "`1`"
    why: "1 is what a Rust program ends with when `main` returns an `Err`. A panic is 101."
  - text: "`2`"
    why: "2 is the usual code for a program used wrongly, which a program chooses itself. A panic always gives 101."
explain: "Any panic ends a Rust program with exit code 101."
````

## Standard error

Every program has a third stream besides standard input and standard output. **Standard error**, or **stderr**, is the one [[errors-and-debugging]] used for `dbg!`: it is for messages about the program itself, such as what went wrong, warnings and progress. In the terminal it goes to the screen too, so there the two outputs look the same.

**`eprintln!`**, from the same lesson, works exactly like `println!`, but writes to standard error. Until now you used it for debugging; here it carries the messages a program's users should see.

```text
                         standard output (1)  ===>  the results: what was asked for
   standard input  ===>  your program
                         standard error  (2)  ===>  messages: what went wrong
                         exit code            --->  0 worked, 1 failed, 2 used wrongly
```

Go back to `~/lab/input-and-output/pancakes`, the recipe from the arguments lesson. This version sends its complaints to standard error and ends with exit code 2 when it was used wrongly:

```rust
use std::env;
use std::process::ExitCode;

// a pancake recipe for one person, scaled to the number of people in the first argument
fn main() -> ExitCode {
    let args: Vec<String> = env::args().collect();
    if args.len() != 2 {
        eprintln!("usage: pancakes PEOPLE");
        return ExitCode::from(2);
    }
    let people = match args[1].parse::<u32>() {
        Ok(people) => people,
        Err(_) => {
            eprintln!("pancakes: PEOPLE must be a whole number, like 4, not {:?}", args[1]);
            return ExitCode::from(2);
        }
    };
    if people == 0 {
        eprintln!("pancakes: PEOPLE must be at least 1");
        return ExitCode::from(2);
    }
    println!("pancakes for {people}:");
    println!("flour: {} g", 60 * people);
    println!("milk: {} ml", 125 * people);
    println!("eggs: {people}");
    ExitCode::SUCCESS
}
```

```console runnable
$ cd ~/lab/input-and-output/pancakes
$ cargo run -- 4; echo $?
   Compiling pancakes v0.1.0 (/home/learner/lab/input-and-output/pancakes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/pancakes 4`
pancakes for 4:
flour: 240 g
milk: 500 ml
eggs: 4
0
$ cargo run -q -- four; echo $?
pancakes: PEOPLE must be a whole number, like 4, not "four"
2
```

On the screen it looks the same as before, apart from the exit code. The difference shows when the output goes somewhere else.

### Two outputs, two places

`>` sends a program's standard output into a file, as in [[what-programming-is]]. Only standard output: standard error still goes to the screen. Save the recipe, then try to save a bad one:

```console runnable
$ cargo run -q -- 4 > recipe.txt
$ cat recipe.txt
pancakes for 4:
flour: 240 g
milk: 500 ml
eggs: 4
$ cargo run -q -- four > recipe.txt
pancakes: PEOPLE must be a whole number, like 4, not "four"
$ cat recipe.txt
```

- The good run printed nothing on the screen: all its output was results, and they went into the file.
- The bad run's complaint still reached the screen, where you see it. Had it gone to standard output, it would have been hidden in `recipe.txt`, posing as a recipe.
- `recipe.txt` is empty after the bad run: `>` emptied it, and the program wrote no results. `cat` printed nothing.

The streams have numbers: standard input is 0, standard output 1 and standard error 2. `>` is short for `1>`, and **`2>`** sends standard error to a file instead:

```console runnable
$ cargo run -q -- four 2> errors.txt
$ cat errors.txt
pancakes: PEOPLE must be a whole number, like 4, not "four"
```

**`/dev/null`** is a special file that throws away everything written to it. `2> /dev/null` hides a program's standard error. Try it on `cargo run` without `-q`, after changing nothing:

```console runnable
$ touch src/main.rs
$ cargo run -- 4 2> /dev/null
pancakes for 4:
flour: 240 g
milk: 500 ml
eggs: 4
```

The `Compiling`, `Finished` and `Running` lines are gone. Cargo writes them to standard error, because they are messages about the build, not the program's results. (`touch` changed the file's time, so Cargo built it again and had those lines to print.)

````quiz
id: predict-redirect
question: |
  What appears on the screen, and what is in `out.txt`, after `cargo run -q > out.txt`?

  ```rust
  fn main() {
      println!("first");
      eprintln!("second");
      println!("third");
  }
  ```
options:
  - text: "The screen shows `second`; `out.txt` holds `first` and `third`"
    correct: true
  - text: "The screen shows nothing; `out.txt` holds all three lines"
    why: "`>` redirects standard output only. `eprintln!` writes to standard error, which still goes to the screen."
  - text: "The screen shows `first` and `third`; `out.txt` holds `second`"
    why: "It is the other way round: `>` takes standard output, the `println!` lines, into the file."
explain: "`println!` goes to standard output, which `>` sent into the file. `eprintln!` goes to standard error, which stayed on the screen."
````

```command
id: hide-standard-error
question: "Run the program in the current folder with `cargo run -q -- 4`, throwing away everything it writes to standard error."
accept: [cargo run -q -- 4 2> /dev/null, cargo run -q -- 4 2>/dev/null]
pattern: '^cargo run -q -- 4 2> ?/dev/null$'
placeholder: cargo run -q -- 4 …
```

## Choosing the exit code

`fn main() -> ExitCode` lets the program choose the code it ends with. **`ExitCode`**, from `std::process`, is the type of an exit code:

- `ExitCode::SUCCESS` is 0, and `ExitCode::FAILURE` is 1.
- `ExitCode::from(2)` is any code you choose, from 0 to 255.
- `return ExitCode::from(2);` ends `main` early with that code; the last line, `ExitCode::SUCCESS`, is what `main` gives back when it gets to the end.

Which number? Most command-line programs follow the same habit, and so should yours:

| Code | Means | For example |
| --- | --- | --- |
| 0 | it worked | the recipe was printed |
| 1 | it failed at its job | a file it had to read was not there |
| 2 | it was used wrongly | a missing argument, or a word where a number goes |

Two more habits:

- **Start each error message with the program's name**, as in `pancakes: PEOPLE must be...`. When a script runs several programs, the name says which one is complaining. The usage message names it already.
- **Print nothing on standard output when the program fails**, unless it is part of the answer. A script that saves the output should not save half a result.

````quiz
id: predict-exitcode-failure
question: |
  What does `cargo run -q 2> /dev/null; echo $?` print?

  ```rust
  use std::process::ExitCode;

  fn main() -> ExitCode {
      let seats = 0;
      if seats == 0 {
          eprintln!("no seats left");
          return ExitCode::FAILURE;
      }
      println!("booked");
      ExitCode::SUCCESS
  }
  ```
options:
  - text: "`1` only"
    correct: true
  - text: "`no seats left`, then `1`"
    why: "`2> /dev/null` throws standard error away, so the message never reaches the screen."
  - text: "`booked`, then `0`"
    why: "`seats` is 0, so `main` returns early, before `booked`."
  - text: "`2` only"
    why: "`ExitCode::FAILURE` is 1. For 2, write `ExitCode::from(2)`."
explain: "The message went to standard error, which was thrown away, and `main` ended with `ExitCode::FAILURE`, which is 1."
````

### Ending at once: process::exit

`std::process::exit(code)` ends the whole program on the spot, with that code, from any function, without going back to `main`:

````quiz
id: predict-process-exit
question: |
  What does `cargo run -q; echo $?` print?

  ```rust
  use std::process;

  fn check(balance: i32) {
      if balance < 0 {
          println!("overdrawn");
          process::exit(3);
      }
      println!("fine");
  }

  fn main() {
      check(20);
      check(-5);
      println!("done");
  }
  ```
options:
  - text: "`fine`, `overdrawn`, then `3`"
    correct: true
  - text: "`fine`, `overdrawn`, `done`, then `3`"
    why: "`process::exit` does not return to `check`'s caller. The program ends inside `check`, and `done` never prints."
  - text: "`fine`, `overdrawn`, `done`, then `0`"
    why: "The program stops at `process::exit(3)`, with the code 3."
explain: "`process::exit(3)` ends the program right there, from inside `check`, with exit code 3."
````

That is handy, and also why it is easy to misuse: code that a reader expects to run after the call never does, and things a function would normally finish on its way out are skipped. Prefer to return an `ExitCode` from `main`, and let the functions below it return a `Result`, as in [[errors-as-values]], so that `main` decides how the program ends.

```quiz
id: which-exit-code
question: "`convert` turns kilometres into miles: `convert 12` prints `7.46`. Someone runs `convert` with no argument. Which ending is right?"
options:
  - text: "A usage message on standard error, and exit code 2"
    correct: true
  - text: "A usage message on standard output, and exit code 0"
    why: "0 says it worked, and a script would carry on with the usage message as if it were the answer."
  - text: "A panic, which ends with exit code 101"
    why: "A missing argument is a mistake the person can fix. Tell them how, and choose the code."
  - text: "A usage message on standard error, and exit code 0"
    why: "The message is in the right place, but 0 still says the program did its job."
explain: "The program was used wrongly: say how to use it, on standard error, and end with 2."
```

## Practice

The checks run your programs and look at three things separately: what they print on standard output, what they print on standard error, and their exit code.

```task
id: count-lines-codes
title: Fail properly
goal: |
  `~/lab/input-and-output/count_lines` prints how many lines the file in its first argument has: `cargo run -- notes.txt`. Its messages are right, but they go to standard output, and it always ends with exit code 0. Make it end like a proper command-line program:

  - a file it can read: the number of lines on standard output, exit code 0;
  - a file it cannot read: `count_lines: cannot read NAME: ` and the error on standard error, nothing on standard output, exit code 1;
  - no argument, or more than one: `usage: count_lines FILE` on standard error, nothing on standard output, exit code 2.

  The build has no warnings.
hints:
  - "`use std::process::ExitCode;`, then `fn main() -> ExitCode`, and end `main` with `ExitCode::SUCCESS`."
  - "Change the `println!` of each message to `eprintln!`."
  - "`return ExitCode::from(2);` after the usage message. In the `match`, make each arm a block that prints, then gives `ExitCode::SUCCESS` or `ExitCode::FAILURE` as its value."
folder: /home/learner/lab/input-and-output/count_lines
setup: |
  @include shared/exits.sh
checks:
  - name: A file with three lines prints 3 and ends with 0
    run: |
      cd /home/learner/lab/input-and-output/count_lines && printf 'one\ntwo\nthree\n' > three.txt
      sy-run . three.txt; echo "exit code $?"
    expect: |-
      3
      exit code 0
  - name: A missing file prints nothing on standard output and ends with 1
    run: sy-run /home/learner/lab/input-and-output/count_lines no-such-file.txt; echo "exit code $?"
    expect: exit code 1
  - name: The cannot read message is on standard error
    run: |
      cd /home/learner/lab/input-and-output/count_lines && sy-build . > /dev/null && ./target/debug/count_lines no-such-file.txt 2>&1 > /dev/null
    expect: "count_lines: cannot read no-such-file.txt: No such file or directory (os error 2)"
  - name: Wrong arguments end with 2
    run: |
      sy-run /home/learner/lab/input-and-output/count_lines; echo "exit code $?"
      sy-run /home/learner/lab/input-and-output/count_lines a.txt b.txt; echo "exit code $?"
    expect: |-
      exit code 2
      exit code 2
  - name: The usage message is on standard error
    run: |
      cd /home/learner/lab/input-and-output/count_lines && sy-build . > /dev/null && ./target/debug/count_lines 2>&1 > /dev/null
    expect: "usage: count_lines FILE"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/count_lines
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/count_lines
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;
  use std::process::ExitCode;

  // prints how many lines the file in the first argument has: `count_lines notes.txt`
  fn main() -> ExitCode {
      let args: Vec<String> = env::args().collect();
      if args.len() != 2 {
          eprintln!("usage: count_lines FILE");
          return ExitCode::from(2);
      }
      let name = &args[1];
      match fs::read_to_string(name) {
          Ok(text) => {
              println!("{}", text.lines().count());
              ExitCode::SUCCESS
          }
          Err(error) => {
              eprintln!("count_lines: cannot read {name}: {error}");
              ExitCode::FAILURE
          }
      }
  }
  RS
  cargo run -- src/main.rs
```

```task
id: keep-the-data-clean
title: Keep the data clean
goal: |
  `~/lab/input-and-output/doubler` reads whole numbers from standard input, one per line, and prints each one doubled. When a line is not a whole number, it prints `skipping "x": not a whole number`, and carries on. But it prints that on standard output, in the middle of the numbers, so a file made with `>` holds the complaint as if it were a number. Make it:

  - print only the doubled numbers on standard output;
  - print each `skipping ...` message, unchanged, on standard error;
  - end with exit code 1 when it skipped at least one line, and 0 when it did not.

  Fed `1`, `x` and `3`, it prints `2` and `6` on standard output, the message for `"x"` on standard error, and ends with 1. The build has no warnings.
hints:
  - "`eprintln!` instead of `println!` for the message, and count the skipped lines in a `mut` variable."
  - "`main` cannot use `?` once it returns an `ExitCode`. Take each line out with `let Ok(line) = line else { ...; return ExitCode::FAILURE; };`."
  - "At the end: `if skipped > 0 { ExitCode::FAILURE } else { ExitCode::SUCCESS }`."
folder: /home/learner/lab/input-and-output/doubler
setup: |
  @include shared/exits.sh
checks:
  - name: Only the doubled numbers are on standard output
    run: printf '1\nx\n3\n' | sy-run /home/learner/lab/input-and-output/doubler
    expect: |-
      2
      6
  - name: The skipping message is on standard error
    run: |
      cd /home/learner/lab/input-and-output/doubler && sy-build . > /dev/null && printf '1\nx\n3\n' | ./target/debug/doubler 2>&1 > /dev/null
    expect: 'skipping "x": not a whole number'
  - name: The exit code is 0 with no bad lines and 1 with one
    run: |
      printf '1\n-2\n' | sy-run /home/learner/lab/input-and-output/doubler > /dev/null; echo "exit code $?"
      printf '1\nx\n' | sy-run /home/learner/lab/input-and-output/doubler > /dev/null; echo "exit code $?"
    expect: |-
      exit code 0
      exit code 1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/doubler
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/doubler
  cat > src/main.rs <<'RS'
  use std::io;
  use std::process::ExitCode;

  // doubles every whole number on standard input, one per line, and skips the lines that are not
  fn main() -> ExitCode {
      let mut skipped = 0;
      for line in io::stdin().lines() {
          let Ok(line) = line else {
              eprintln!("doubler: cannot read standard input");
              return ExitCode::FAILURE;
          };
          let text = line.trim();
          match text.parse::<i64>() {
              Ok(number) => println!("{}", number * 2),
              Err(_) => {
                  eprintln!("skipping {text:?}: not a whole number");
                  skipped += 1;
              }
          }
      }
      if skipped > 0 {
          ExitCode::FAILURE
      } else {
          ExitCode::SUCCESS
      }
  }
  RS
  printf '1\nx\n3\n' | cargo run
```

```mistakes
- **Complaining on standard output.** A message printed with `println!` ends up in the file or the next program along with the real results. Print messages about problems with `eprintln!`.
- **Ending with 0 after a failure.** A program that prints an error and then returns normally tells every script it worked. Return `ExitCode::FAILURE`, or `ExitCode::from(2)` when it was used wrongly.
- **Forgetting the success at the end.** A `fn main() -> ExitCode` whose last line is a `println!` is `error[E0308]: mismatched types`, "expected `ExitCode`, found `()`". End it with `ExitCode::SUCCESS`.
- **Using `?` in a `main` that returns `ExitCode`.** That is `error[E0277]`, "the `?` operator can only be used in a function that returns `Result` or `Option`", and rustc points at it: "cannot use the `?` operator in a function that returns `ExitCode`". Take values out with `match` or `let ... else`, or do the work in a function that returns a `Result` and `match` on it in `main`.
- **Reading `$?` too late.** `$?` is the exit code of the command just before. `echo` in between replaces it with `echo`'s own 0.
- **Calling `process::exit` deep inside a program.** The code after it never runs, which surprises whoever reads it. Return an error to `main` and choose the exit code there.
```

## Words from this lesson

- **exit code (exit status)**: the number from 0 to 255 a program hands back when it ends; 0 means it worked.
- **`$?`**: the shell variable that holds the last command's exit code.
- **shell variable**: a name the shell keeps a value under.
- **`&&`**: in the shell, runs the next command only when the one before ended with 0.
- **standard error (stderr)**: the stream for messages about the program, kept apart from its results; the screen, unless redirected.
- **`eprintln!`**: like `println!`, but writes to standard error.
- **`2>`**: sends a command's standard error to a file.
- **`/dev/null`**: a special file that throws away everything written to it.
- **`ExitCode`**: the type of an exit code; `main` can return one.
- **`ExitCode::SUCCESS` and `ExitCode::FAILURE`**: exit codes 0 and 1.
- **`process::exit`**: ends the whole program at once, from any function, with the code it is given.
