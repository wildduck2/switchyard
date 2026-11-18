---
id: command-line-arguments
title: Command-line arguments
summary: "The words typed after a program's name when it starts are its arguments. This lesson reads them with `env::args()`, passes them through Cargo after `--`, turns the ones that are numbers into numbers, and answers missing or wrong arguments with a clear message instead of a panic."
minutes: 35
objectives:
  - Read a program's arguments into a `Vec<String>` with `env::args()`, and say what the first one is
  - Pass arguments to a program through `cargo run --`, with quotes around an argument that has spaces
  - Check how many arguments there are and whether each one makes sense, and print a usage message when they do not
sources:
  - title: The Rust Programming Language, Accepting Command Line Arguments
    url: https://doc.rust-lang.org/book/ch12-01-accepting-command-line-arguments.html
  - title: The standard library, std::env::args
    url: https://doc.rust-lang.org/std/env/fn.args.html
  - title: The Cargo Book, cargo run
    url: https://doc.rust-lang.org/cargo/commands/cargo-run.html
resources:
  - title: Rust by Example, Program arguments
    url: https://doc.rust-lang.org/rust-by-example/std_misc/arg.html
    kind: guide
    note: A short program that reads its arguments and matches on how many there are.
  - title: Command Line Interface Guidelines
    url: https://clig.dev/
    kind: guide
    note: How good command-line programs behave, from usage messages to error messages; worth reading once you write tools for others.
---

## Words after the name

You have been giving programs extra words since your first day in the terminal. In `cd lab`, the word `lab` tells `cd` where to go. In `cargo new keyboard`, `new` and `keyboard` tell Cargo what to do and what to call it. [[what-programming-is]] called these words arguments.

Your own programs can take them too. A recipe program could take the number of people, `pancakes 4`, and a unit converter the amount and the unit, `convert 12 km`. The program is built once, and each run gets its own words.

## Arguments are a list of texts

A **command-line argument** is one word typed after a program's name when it is started. The shell, the program in the terminal that runs your commands, splits the line you type at its spaces, and hands the program the words, in order. Every argument is text, even one that looks like a number.

Rust gives a program its arguments through **`std::env`**, the part of the standard library about the program's **environment**: what it was given by whoever started it. `env::args()` gives them one at a time, as an iterator from [[functions-as-values]], and `.collect()` gathers them into a `Vec<String>`.

Make a project to try it, and paste this into its `src/main.rs`:

```sh runnable
mkdir -p ~/lab/input-and-output && cd ~/lab/input-and-output && cargo new arguments && cd arguments
```

```rust
use std::env;

fn main() {
    let args: Vec<String> = env::args().collect();
    println!("number of arguments: {}", args.len());
    for (i, arg) in args.iter().enumerate() {
        println!("{i}: {arg:?}");
    }
}
```

To give arguments to a program you start with `cargo run`, put them after `--`:

```console runnable
$ cargo run -- 3 eggs
   Compiling arguments v0.1.0 (/home/learner/lab/input-and-output/arguments)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/arguments 3 eggs`
number of arguments: 3
0: "target/debug/arguments"
1: "3"
2: "eggs"
```

- `let args: Vec<String> = env::args().collect();` reads every argument into a vector. The type has to be written out: `collect` can gather into many kinds of collection, and the type says which.
- The first argument, at index 0, is the program itself: the path of the file Cargo built, `target/debug/arguments`. The words you typed start at index 1.
- `"3"` is in quotes: it is the text `"3"`, not the number 3. Turning it into a number is your job, with `parse`.
- Cargo's `Running` line shows the exact command it ran: the program, then your arguments.

Here is the same list drawn as the vector it is:

```text
  cargo run -- 3 eggs

  args   index 0                     index 1   index 2
        +--------------------------+---------+---------+
        | "target/debug/arguments" |  "3"    | "eggs"  |
        +--------------------------+---------+---------+
          the program itself         what you typed after --
```

### Spaces, quotes and no arguments

The shell splits at spaces, so an argument with a space in it needs quotes around it. The quotes are not part of the argument; they only tell the shell to keep the words together:

```console runnable
$ cargo run -- "olive oil" 2
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/arguments 'olive oil' 2`
number of arguments: 3
0: "target/debug/arguments"
1: "olive oil"
2: "2"
```

With nothing after `cargo run`, the list still has one item, the program:

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/arguments`
number of arguments: 1
0: "target/debug/arguments"
```

Cargo is only one way to start the program. The file it built is a program like any other, and you can run it yourself by its path. Then argument 0 is the path exactly as you typed it:

```console runnable
$ ./target/debug/arguments milk
number of arguments: 2
0: "./target/debug/arguments"
1: "milk"
```

`./` means "in this folder", as in [[what-programming-is]]: `./target/debug/arguments` is the file `arguments` in the folder `target/debug` under the one you are in.

### Why the `--`

`cargo run` has arguments of its own, such as `-q`. The `--` says "Cargo's arguments end here; everything after this is for the program". Without it, Cargo reads an argument that starts with `-` as one of its own, and refuses one it does not know:

```console runnable
$ cargo run --count 3
error: unexpected argument '--count' found

  tip: a similar argument exists: '--config'
  tip: to pass '--count' as a value, use '-- --count'

Usage: cargo run --config <KEY=VALUE|PATH> [ARGS]...

For more information, try '--help'.
```

```console runnable
$ cargo run -- --count 3
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/arguments --count 3`
number of arguments: 3
0: "target/debug/arguments"
1: "--count"
2: "3"
```

Cargo's own tip says it: `use '-- --count'`. Always putting `--` before your program's arguments saves you from guessing which ones Cargo would take.

````quiz
id: predict-count
question: |
  What does this program print when it is run as `cargo run -q -- 2 large pizzas`?

  ```rust
  use std::env;

  fn main() {
      let args: Vec<String> = env::args().collect();
      println!("{}", args.len());
      println!("{}", args[1]);
  }
  ```
options:
  - text: "`4`, then `2`"
    correct: true
  - text: "`3`, then `2`"
    why: "There are three words after `--`, but the program itself is argument 0, so the vector has 4."
  - text: "`4`, then `large`"
    why: "Index 0 is the program and index 1 is the first word you typed, `2`."
  - text: "`3`, then `large`"
    why: "Both are one off: the list starts with the program, at index 0."
explain: "`args` is the program's path, `\"2\"`, `\"large\"` and `\"pizzas\"`: four items, and `args[1]` is `\"2\"`."
````

````quiz
id: predict-quotes
question: |
  What does the same program print when it is run as `cargo run -q -- "2 large" pizzas`?

  ```rust
  use std::env;

  fn main() {
      let args: Vec<String> = env::args().collect();
      println!("{}", args.len());
      println!("{}", args[1]);
  }
  ```
options:
  - text: "`3`, then `2 large`"
    correct: true
  - text: "`4`, then `2`"
    why: "The quotes keep `2 large` together as one argument, so there are only two words after `--`."
  - text: "`3`, then `\"2 large\"`, with the quotes"
    why: "The quotes are for the shell, which removes them. The argument is the text `2 large`."
explain: "The shell splits at spaces outside quotes, so the arguments are the program, `2 large` and `pizzas`."
````

## Turning arguments into values

Here is a recipe that makes pancakes for the number of people given as its first argument. Make a project for it and paste it in:

```sh runnable
cd ~/lab/input-and-output && cargo new pancakes && cd pancakes
```

```rust
use std::env;

// a pancake recipe for one person, scaled to the number of people in the first argument
fn main() {
    let args: Vec<String> = env::args().collect();
    let people: u32 = args[1].parse().expect("PEOPLE should be a number");
    println!("pancakes for {people}:");
    println!("flour: {} g", 60 * people);
    println!("milk: {} ml", 125 * people);
    println!("eggs: {people}");
}
```

```console runnable
$ cargo run -- 4
   Compiling pancakes v0.1.0 (/home/learner/lab/input-and-output/pancakes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/pancakes 4`
pancakes for 4:
flour: 240 g
milk: 500 ml
eggs: 4
```

`args[1].parse()` turns the text `"4"` into a `u32`, which the `let people: u32` asks for. That works when the person typed what the program expected. Now the two runs every program with arguments gets sooner or later, one with nothing after it and one with a word where a number should be:

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/pancakes`

thread 'main' (631818) panicked at src/main.rs:6:27:
index out of bounds: the len is 1 but the index is 1
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

```console runnable
$ cargo run -- four
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/pancakes four`

thread 'main' (631836) panicked at src/main.rs:6:39:
PEOPLE should be a number: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- With no argument, `args` has only index 0, and `args[1]` is outside the vector: the out-of-bounds panic from [[lists]].
- With `four`, `parse` gives an `Err`, and `expect` panics with its message and the error.

Both are the person's mistake, not a bug, and both are easy to fix by typing it again. A panic with a thread number and a line of source code does not tell them how. As [[errors-as-values]] said, a mistake a person can fix should get a message, not a panic.

## Complaining clearly

A program that takes arguments checks them before it uses them, the way [[errors-as-values]] checked input at the edge. When they are wrong, it says what it expected.

The usual way to say what it expected is a **usage message**: one line that shows how to run the program, such as `usage: pancakes PEOPLE`. A word in capitals stands for a value you fill in, so `PEOPLE` means "put the number of people here". `NUMBER...`, with three dots, means "one number or more".

```rust
use std::env;

// a pancake recipe for one person, scaled to the number of people in the first argument
fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 2 {
        println!("usage: pancakes PEOPLE");
        return;
    }
    let people = match args[1].parse::<u32>() {
        Ok(people) => people,
        Err(_) => {
            println!("PEOPLE must be a whole number, like 4, not {:?}", args[1]);
            return;
        }
    };
    if people == 0 {
        println!("PEOPLE must be at least 1");
        return;
    }
    println!("pancakes for {people}:");
    println!("flour: {} g", 60 * people);
    println!("milk: {} ml", 125 * people);
    println!("eggs: {people}");
}
```

```console runnable
$ cargo run -- 4
   Compiling pancakes v0.1.0 (/home/learner/lab/input-and-output/pancakes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/pancakes 4`
pancakes for 4:
flour: 240 g
milk: 500 ml
eggs: 4
```

And the four ways to get it wrong, with `-q` so that only the program speaks:

```console runnable
$ cargo run -q
usage: pancakes PEOPLE
$ cargo run -q -- four
PEOPLE must be a whole number, like 4, not "four"
$ cargo run -q -- 4 people
usage: pancakes PEOPLE
$ cargo run -q -- 0
PEOPLE must be at least 1
```

- `args.len() != 2` is checked first: the program and one argument is exactly 2. Too few and too many both get the usage message, and `return` ends `main` there.
- Only after that check is `args[1]` sure to exist, so the indexing can no longer panic.
- The `match` on `parse` turns a bad number into a message that repeats what was typed, with `{:?}` so that spaces and empty text show, as in [[errors-as-values]].
- `0` is a number, but no recipe is for nobody, so that is a rule of its own.

For now these complaints go to the same place as the recipe, standard output, and the program ends as if all went well. The lesson [Exit codes and error output](#/learn/programming/input-and-output/exit-codes) later in this module sends them to a place of their own and makes the program report that it failed.

````quiz
id: predict-text-length
question: |
  What does this program print when it is run as `cargo run -q -- 1000`?

  ```rust
  use std::env;

  fn main() {
      let args: Vec<String> = env::args().collect();
      let price = &args[1];
      println!("{}", price.len());
  }
  ```
options:
  - text: "`4`"
    correct: true
  - text: "`1000`"
    why: "`price` is the text `\"1000\"`, and `len()` on text counts its bytes. It is only a number after `parse`."
  - text: "`2`"
    why: "That is the number of items in `args`. `price` is one of them, the text `\"1000\"`."
explain: "An argument is always text. `\"1000\"` has four characters, each one byte."
````

````quiz
id: predict-empty-slice
question: |
  What does this program print when it is run as `cargo run -q`, with no arguments?

  ```rust
  use std::env;

  fn main() {
      let args: Vec<String> = env::args().collect();
      for arg in &args[1..] {
          println!("[{arg}]");
      }
      println!("done");
  }
  ```
options:
  - text: "`done` only"
    correct: true
  - text: "A panic: index out of bounds"
    why: "`args[1]` would panic, but the slice `&args[1..]` starts at the end of a vector of length 1, and a slice that starts at the end is empty."
  - text: "The program's path in brackets, then `done`"
    why: "`1..` starts at index 1 and leaves out the program at index 0."
explain: "`&args[1..]` is every argument after the program, as a slice from [[lists]]. With none, it is empty, the loop runs zero times, and only `done` prints."
````

```command
id: run-with-dash-argument
question: "Run the program in the current folder through Cargo, giving it the two arguments `--from` and `Oslo`."
accept: [cargo run -- --from Oslo]
pattern: '^cargo run( -q)? -- --from Oslo$'
placeholder: cargo run …
```

## Practice

The checks run your programs with arguments, the way `cargo run --` does.

```task
id: times-table-usage
title: A times table that explains itself
goal: |
  `~/lab/input-and-output/times_table` prints the times table, from 1 to 10, of the number in its first argument: `cargo run -- 7` prints `7 x 1 = 7` to `7 x 10 = 70`. With no argument it panics, and with `seven` it panics too. Make it answer wrong arguments with a message instead, and print nothing else:

  - with no argument, or more than one: `usage: times_table NUMBER`
  - with one that is not a whole number, such as `seven`: `NUMBER must be a whole number, not "seven"`

  A good number still prints the table, and the build has no warnings.
hints:
  - "Check `args.len() != 2` first, print the usage message, and `return`."
  - "Then `match args[1].parse()` with the arms `Ok(number) => number,` and `Err(_) => { ...; return; }`."
  - "`{:?}` prints the argument with its quotes: `println!(\"NUMBER must be a whole number, not {:?}\", args[1]);`."
folder: /home/learner/lab/input-and-output/times_table
setup: |
  @include shared/arguments.sh
checks:
  - name: "times_table 7 prints the table of 7"
    run: sy-run /home/learner/lab/input-and-output/times_table 7
    expect: |-
      7 x 1 = 7
      7 x 2 = 14
      7 x 3 = 21
      7 x 4 = 28
      7 x 5 = 35
      7 x 6 = 42
      7 x 7 = 49
      7 x 8 = 56
      7 x 9 = 63
      7 x 10 = 70
  - name: No argument and two arguments print the usage message
    run: |
      sy-run /home/learner/lab/input-and-output/times_table
      sy-run /home/learner/lab/input-and-output/times_table 3 4
    expect: |-
      usage: times_table NUMBER
      usage: times_table NUMBER
  - name: A word instead of a number gets a clear message
    run: sy-run /home/learner/lab/input-and-output/times_table seven
    expect: NUMBER must be a whole number, not "seven"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/times_table
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/times_table
  cat > src/main.rs <<'RS'
  use std::env;

  // prints the times table of the number in the first argument, from 1 to 10
  fn main() {
      let args: Vec<String> = env::args().collect();
      if args.len() != 2 {
          println!("usage: times_table NUMBER");
          return;
      }
      let number: u32 = match args[1].parse() {
          Ok(number) => number,
          Err(_) => {
              println!("NUMBER must be a whole number, not {:?}", args[1]);
              return;
          }
      };
      for i in 1..=10 {
          println!("{number} x {i} = {}", number * i);
      }
  }
  RS
  cargo run -- 7
```

```task
id: add-up-arguments
title: Add up the arguments
goal: |
  `~/lab/input-and-output/add_up` is a stub. Finish `main` so that the program adds up every whole number it is given as an argument and prints the total, and nothing else:

  - `add_up 3 4 5` prints `12`, and `add_up 10 -4 -1` prints `5`: negative numbers count too.
  - With no arguments at all, it prints `usage: add_up NUMBER...`.
  - When one argument is not a whole number, it prints, for `add_up 3 x 5`, `"x" is not a whole number`, and no total.

  The build has no warnings.
hints:
  - "The numbers are everything after the program: loop over `&args[1..]`."
  - "Use `i64` for the numbers and the total, so that negative numbers parse."
  - "On an `Err`, print the message and `return` before the total is printed."
folder: /home/learner/lab/input-and-output/add_up
setup: |
  @include shared/arguments.sh
checks:
  - name: "add_up 3 4 5 prints 12"
    run: sy-run /home/learner/lab/input-and-output/add_up 3 4 5
    expect: "12"
  - name: Negative numbers and a single number add up too
    run: |
      sy-run /home/learner/lab/input-and-output/add_up 10 -4 -1
      sy-run /home/learner/lab/input-and-output/add_up 7
    expect: |-
      5
      7
  - name: No arguments print the usage message
    run: sy-run /home/learner/lab/input-and-output/add_up
    expect: "usage: add_up NUMBER..."
  - name: An argument that is not a whole number is named, with no total
    run: sy-run /home/learner/lab/input-and-output/add_up 3 x 5
    expect: '"x" is not a whole number'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/add_up
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/add_up
  cat > src/main.rs <<'RS'
  use std::env;

  // adds up the whole numbers given as arguments: `add_up 3 4 5` prints 12
  fn main() {
      let args: Vec<String> = env::args().collect();
      if args.len() < 2 {
          println!("usage: add_up NUMBER...");
          return;
      }
      let mut total: i64 = 0;
      for arg in &args[1..] {
          match arg.parse::<i64>() {
              Ok(number) => total += number,
              Err(_) => {
                  println!("{arg:?} is not a whole number");
                  return;
              }
          }
      }
      println!("{total}");
  }
  RS
  cargo run -- 3 4 5
```

```mistakes
- **Forgetting that argument 0 is the program.** The first word you typed is `args[1]`. A program that reads `args[0]` as its first argument tries to parse `"target/debug/..."`.
- **Indexing before checking.** `args[1]` with no arguments panics with "index out of bounds: the len is 1 but the index is 1". Check `args.len()` first.
- **Leaving out the type.** `let args = env::args().collect();` is `error[E0282]: type annotations needed`, because `collect` can build many kinds of collection. Write `let args: Vec<String> = ...`.
- **Using an argument as a number.** `if args[1] == 5` is `error[E0277]`, "can't compare `String` with `{integer}`": an argument is text. `parse` it first.
- **Leaving out `use std::env;`.** Then `env::args()` is `error[E0433]`, "cannot find module or crate `env` in this scope", and rustc suggests the `use` line.
- **Forgetting the `--`.** `cargo run --count 3` is Cargo's "error: unexpected argument '--count' found", because Cargo thinks the argument is for it. Write `cargo run -- --count 3`.
- **A space without quotes.** `cargo run -- olive oil` gives the program two arguments, `olive` and `oil`. Write `"olive oil"` to keep them together.
```

## Words from this lesson

- **command-line argument**: one word typed after a program's name when it is started, handed to the program as text.
- **`std::env`**: the part of the standard library about what the program was given when it started.
- **environment**: what a program receives from whoever starts it, such as its arguments.
- **`env::args()`**: gives the program's arguments one at a time, starting with the program itself.
- **argument 0**: the program's own path, always first in the list.
- **`--`**: tells `cargo run` that the arguments after it are for the program, not for Cargo.
- **quotes**: keep words with spaces between them together as one argument; the shell removes them.
- **usage message**: one line that shows how to run a program, with the values to fill in written in capitals.
