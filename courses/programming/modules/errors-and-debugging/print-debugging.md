---
id: print-debugging
title: Print debugging and dbg!
summary: "When a program runs and prints the wrong answer, there is no error message to read. Make the program tell you what it is doing instead: print its values with labels, or wrap them in dbg!, which shows the file, the line, the code and the value. This lesson finds two bugs that way and cleans up after."
minutes: 30
objectives:
  - Print a program's values with labels, at the lines that matter, to compare them with what you expected
  - Use dbg! on a variable and in the middle of an expression, and read what it prints
  - Tell standard output from standard error, and remove debugging prints when the bug is fixed
sources:
  - title: Macro std::dbg
    url: https://doc.rust-lang.org/std/macro.dbg.html
  - title: Macro std::eprintln
    url: https://doc.rust-lang.org/std/macro.eprintln.html
  - title: The Rust Programming Language, An Example Program Using Structs
    url: https://doc.rust-lang.org/book/ch05-02-example-structs.html
resources:
  - title: Rust by Example, Formatted print
    url: https://doc.rust-lang.org/rust-by-example/hello/print.html
    kind: guide
    note: "Every way to print a value with `println!`, `eprintln!` and their placeholders."
  - title: CS50x, Week 2 notes
    url: https://cs50.harvard.edu/x/notes/2/
    kind: article
    note: "Harvard's beginner course on debugging with print statements, a debugger and a rubber duck, in C."
---

## A wrong answer with no error

A quiz app shows each score as a percentage. The program builds with no warnings, runs, and says that 18 right answers out of 20 is 0%:

```rust
fn percent(correct: u32, questions: u32) -> u32 {
    correct / questions * 100
}

fn main() {
    println!("quiz 1: {}%", percent(18, 20));
    println!("quiz 2: {}%", percent(20, 20));
    println!("quiz 3: {}%", percent(9, 12));
}
```

```console
$ cargo run
   Compiling scores v0.1.0 (/home/learner/lab/errors-and-debugging/scores)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/scores`
quiz 1: 0%
quiz 2: 100%
quiz 3: 0%
```

A **bug** is a mistake that makes a program do something other than what it should. This one is a **logic error**: the program is valid Rust and runs to the end, but its steps do not compute what you meant. Nothing tells you where it is. You have to look inside the program while it runs, and the simplest way to look is to make it print what it is doing.

## Print debugging

**Print debugging** means adding `println!` lines that show the values a program has at the moments you care about, then comparing them with the values you expected. It is the state table from [[variables-and-state]], written by the program itself.

```rust
fn percent(correct: u32, questions: u32) -> u32 {
    println!("percent got correct = {}, questions = {}", correct, questions);
    let share = correct / questions;
    println!("share = {}", share);
    share * 100
}

fn main() {
    println!("quiz 1: {}%", percent(18, 20));
    println!("quiz 2: {}%", percent(20, 20));
    println!("quiz 3: {}%", percent(9, 12));
}
```

```console
$ cargo run -q
percent got correct = 18, questions = 20
share = 0
quiz 1: 0%
percent got correct = 20, questions = 20
share = 1
quiz 2: 100%
percent got correct = 9, questions = 12
share = 0
quiz 3: 0%
```

To print a value from the middle of the formula, the formula was split, with a new variable `share` for its first step. Then the prints tell the story:

- The arguments arrive as expected: 18 and 20. The bug is not in the call.
- `share = 0`: 18 divided by 20 is 0 in whole numbers, because integer division throws the remainder away, as [[expressions-and-operators]] showed. Everything after that multiplies 0.

Each print has a **label**, the text before the value, such as `share =`. (This is a different label from the rows of `^` under a compiler error.) Without labels, a column of numbers is hard to match to the code that printed them. The fix is to multiply first, while the numbers are still big, and divide last: `correct * 100 / questions` gives 90, 100 and 75.

## dbg!

Writing labels by hand is slow, so Rust has a macro that does it for you. The standard library describes it: "Prints and returns the value of a given expression for quick and dirty debugging." Put it around the expression you want to see:

```rust
fn percent(correct: u32, questions: u32) -> u32 {
    dbg!(correct / questions) * 100
}

fn main() {
    println!("quiz 1: {}%", percent(18, 20));
    println!("quiz 2: {}%", percent(20, 20));
    println!("quiz 3: {}%", percent(9, 12));
}
```

```console
$ cargo run
   Compiling scores v0.1.0 (/home/learner/lab/errors-and-debugging/scores)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/scores`
[src/main.rs:2:5] correct / questions = 0
quiz 1: 0%
[src/main.rs:2:5] correct / questions = 1
quiz 2: 100%
[src/main.rs:2:5] correct / questions = 0
quiz 3: 0%
```

Each `dbg!` line has three parts:

```text
[src/main.rs:2:5]  correct / questions  =  0
 └── where ──┘     └── the code ─────┘     └ its value
```

- **Where**: the file, line and column of the `dbg!`, so you can always find it again.
- **The code**: the expression exactly as you wrote it, which is the label.
- **The value**, written the way `{:?}` writes it, as in [[values-and-types]].

`dbg!` also **hands the value back**, so it can sit in the middle of an expression without changing what the expression computes. Above, `dbg!(correct / questions) * 100` is still `correct / questions * 100`; the program prints the same percentages as before. Nothing had to be split into a new variable.

Give `dbg!` a plain variable and the label is its name. Give it several values, separated by commas, and it prints one line for each.

## Two places to print to

A program has two places to send its text: **standard output**, for the results it was written to produce, and **standard error**, for messages about how it is running. `println!` writes to standard output. `dbg!` writes to standard error, and so does `eprintln!`, which is `println!` for standard error. In the terminal both show up, in the order they were printed:

```rust
fn main() {
    eprintln!("counting the apples");
    println!("3 apples");
}
```

```console
$ cargo run -q
counting the apples
3 apples
```

They are still two separate streams of text. `2>/dev/null` after a command throws standard error away, and only the program's results are left:

```console
$ cargo run -q 2>/dev/null
3 apples
```

That is why debugging messages belong on standard error: another program reading your program's results, such as the checks in this course, which read only standard output, never sees them. They are still clutter, though, and the next person to read your code does not want them. When the bug is fixed, delete them.

## Watching a loop

A savings plan puts 20 aside every week. The program says the total after four weeks is 20:

```rust
fn main() {
    for week in 1..=4 {
        let mut saved = 0;
        saved = saved + 20;
        println!("week {}: {} saved so far", week, saved);
    }
}
```

```console
$ cargo run
   Compiling piggy_bank v0.1.0 (/home/learner/lab/errors-and-debugging/piggy_bank)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/piggy_bank`
week 1: 20 saved so far
week 2: 20 saved so far
week 3: 20 saved so far
week 4: 20 saved so far
```

To see what each turn of the loop starts from, put a `dbg!` at the top of the loop, before the change:

```rust
fn main() {
    for week in 1..=4 {
        let mut saved = 0;
        dbg!(week, saved);
        saved = saved + 20;
        println!("week {}: {} saved so far", week, saved);
    }
}
```

```console
$ cargo run -q
[src/main.rs:4:9] week = 1
[src/main.rs:4:9] saved = 0
week 1: 20 saved so far
[src/main.rs:4:9] week = 2
[src/main.rs:4:9] saved = 0
week 2: 20 saved so far
[src/main.rs:4:9] week = 3
[src/main.rs:4:9] saved = 0
week 3: 20 saved so far
[src/main.rs:4:9] week = 4
[src/main.rs:4:9] saved = 0
week 4: 20 saved so far
```

You expected `saved` to start each week where the last one ended: 0, 20, 40, 60. It starts at 0 every time. That points at the line that sets it to 0: `let mut saved = 0;` is inside the loop, so it runs on every turn and makes a new `saved`, as [[functions]] showed for names declared inside a block. Move it above the `for`, delete the `dbg!`, and the totals grow:

```rust
fn main() {
    let mut saved = 0;
    for week in 1..=4 {
        saved = saved + 20;
        println!("week {}: {} saved so far", week, saved);
    }
}
```

```console
$ cargo run -q
week 1: 20 saved so far
week 2: 40 saved so far
week 3: 60 saved so far
week 4: 80 saved so far
```

## Where to put a print

- **At the start of a function**, for its arguments: was it called with what you think?
- **Just before and just after a line you suspect**: the bug is between two prints where the values go from right to wrong.
- **Inside a loop**, to see every turn, not only the end.
- **Before a value is changed**, as with `saved`, to see what each step starts from.

Each print splits the program into a part before it and a part after it. If the value is already wrong at a print, the bug is above it; if it is still right, the bug is below. Move the prints towards the place where right turns into wrong.

## Check yourself

```rust
fn main() {
    let price = 30;
    let total = dbg!(price * 2) + 5;
    println!("total: {}", total);
}
```

```quiz
id: predict-dbg-value
question: "What does the program above print, `dbg!` line included?"
options:
  - text: "`[src/main.rs:3:17] price * 2 = 60`, then `total: 65`"
    correct: true
  - text: "`[src/main.rs:3:17] price * 2 = 60`, then `total: 5`"
    why: "`dbg!` hands back the value it printed, 60, so the sum is 60 + 5."
  - text: "`[src/main.rs:3:17] total = 65`, then `total: 65`"
    why: "The label is the code inside the brackets, `price * 2`, and its value is printed before the `+ 5`."
explain: "`dbg!` prints the expression and its value, then gives the value back to the code around it."
```

```rust
fn main() {
    let mut lamps = 0;
    for room in 1..=3 {
        lamps = lamps + room;
        dbg!(lamps);
    }
    println!("lamps: {}", lamps);
}
```

```quiz
id: predict-dbg-loop
question: "Trace the program above. Which values does `dbg!` print for `lamps`?"
options:
  - text: "1, 3 and 6"
    correct: true
  - text: "1, 2 and 3"
    why: "Those are the values of `room`. `lamps` adds each room to what it already had."
  - text: "Only 6"
    why: "The `dbg!` is inside the loop, so it runs on each of the three turns."
explain: "0 + 1 is 1, 1 + 2 is 3, 3 + 3 is 6. Then `lamps: 6` is printed once, after the loop."
```

```quiz
id: predict-piggy
question: "In the first savings program, `let mut saved = 0;` is inside the `for` loop. What does week 3 print?"
options:
  - text: "`week 3: 20 saved so far`"
    correct: true
  - text: "`week 3: 60 saved so far`"
    why: "That is what was meant. But each turn makes a new `saved` that starts at 0."
  - text: "error[E0384]: cannot assign twice"
    why: "`saved` is declared with `mut`, so it can change."
explain: "A `let` inside a loop runs on every turn."
```

```quiz
id: dbg-location
question: "`dbg!` prints `[src/main.rs:7:13] fee = 4`. What is `7:13`?"
options:
  - text: "The line and column of the `dbg!` in your code"
    correct: true
  - text: "The value of `fee` on two turns of a loop"
    why: "The value is after the `=`. The part in square brackets is always a place in the file."
  - text: "The time the line was printed"
    why: "`dbg!` prints where it is in the code, so you can find it and delete it later."
explain: "The location is the same on every turn of a loop, because it is where the `dbg!` is written."
```

```quiz
id: dbg-stream
question: "A program's results are checked by reading its standard output. You leave a `dbg!` in it. What do the checks see?"
options:
  - text: "Only the results: `dbg!` writes to standard error"
    correct: true
  - text: "The results with the `dbg!` lines mixed in"
    why: "The terminal shows both streams, but a program reading standard output gets only `println!`'s text."
  - text: "Nothing; a program with `dbg!` in it does not build"
    why: "It builds and runs. `dbg!` works in every build."
explain: "Delete it anyway when the bug is fixed: it is clutter for every person who reads the code."
```

```quiz
id: between-prints
question: "A print at line 5 shows the right value, and a print at line 12 shows a wrong one. Where is the bug most likely to be?"
options:
  - text: "Between lines 5 and 12"
    correct: true
  - text: "Above line 5"
    why: "At line 5 the value is still right, so whatever goes wrong happens later."
  - text: "In the print at line 12"
    why: "A print shows a value; it does not change it. The value was already wrong when it got there."
explain: "Move a print to the middle, line 8 or so, and you have halved the lines to look at."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes the lesson's packages in `~/lab/errors-and-debugging`, `loan` and `fahrenheit`, if they are not there yet.

```task
id: watch-the-interest
title: Watch the interest
goal: |
  `~/lab/errors-and-debugging/loan` follows a loan of 500 for six months and prints only what is still owed at the end, 141. Add one `dbg!` inside the loop, after `interest` is worked out, that shows `month` and then `interest` on every turn, so that the program's standard error has a `month = ...` line and an `interest = ...` line for each of the six months. Leave what it prints on standard output as it is.
hints:
  - "`dbg!` takes several values, separated by commas, and prints one line for each, in that order."
  - "It goes on the line after `let interest = owed / 50;`, so that `interest` exists and has this month's value."
folder: /home/learner/lab/errors-and-debugging/loan
setup: |
  @include shared/printing.sh
checks:
  - name: Standard error shows month and interest for every month
    run: |
      cd /home/learner/lab/errors-and-debugging/loan || exit
      cargo build --offline -q 2>/dev/null || { echo "build failed: $(sy-build .)"; exit; }
      ./target/debug/loan 2>&1 >/dev/null | sed -n 's/^\[src\/main\.rs:[0-9]*:[0-9]*\] //p'
    expect: |-
      month = 1
      interest = 10
      month = 2
      interest = 8
      month = 3
      interest = 7
      month = 4
      interest = 7
      month = 5
      interest = 5
      month = 6
      interest = 4
  - name: Standard output is unchanged
    run: sy-run /home/learner/lab/errors-and-debugging/loan
    expect: "still owed after 6 months: 141"
solution: |
  cd /home/learner/lab/errors-and-debugging/loan
  cat > src/main.rs <<'RS'
  fn main() {
      let mut owed = 500;
      for month in 1..=6 {
          let interest = owed / 50;
          dbg!(month, interest);
          // month 3 is a payment holiday: no payment, but the interest is still added
          if month == 3 {
              owed = owed + interest;
          } else {
              owed = owed + interest - 80;
          }
      }
      println!("still owed after 6 months: {}", owed);
  }
  RS
  cargo run
```

```task
id: fix-fahrenheit
title: Find the step that goes wrong
goal: |
  `~/lab/errors-and-debugging/fahrenheit` converts temperatures from Celsius to Fahrenheit with the rule "multiply by 9, divide by 5, add 32", but only 0 °C comes out right. Use `dbg!` to see the value of each part of the formula, find the step that goes wrong, and fix the formula, so that the program prints `-40 C is -40 F`, `0 C is 32 F`, `25 C is 77 F` and `100 C is 212 F`. When it is right, delete every `dbg!`, and leave no warnings.
hints:
  - "`dbg!(9 / 5)` shows what the brackets in the formula work out to."
  - "Integer division throws away the remainder. Multiply by 9 before dividing by 5, not after."
folder: /home/learner/lab/errors-and-debugging/fahrenheit
setup: |
  @include shared/printing.sh
checks:
  - name: The program converts all four temperatures
    run: sy-run /home/learner/lab/errors-and-debugging/fahrenheit
    expect: |-
      -40 C is -40 F
      0 C is 32 F
      25 C is 77 F
      100 C is 212 F
  - name: to_fahrenheit is right for other temperatures too
    run: |
      @include shared/hidden.sh
      hidden /home/learner/lab/errors-and-debugging/fahrenheit <<'RS'
      #[test]
      fn other_temperatures() {
          assert_eq!(to_fahrenheit(-10), 14);
          assert_eq!(to_fahrenheit(30), 86);
          assert_eq!(to_fahrenheit(37), 98);
      }
      RS
    expect: ok
  - name: No dbg! is left and the build has no warnings
    run: |
      @include shared/warns.sh
      echo "dbg left: $(grep -c 'dbg!' /home/learner/lab/errors-and-debugging/fahrenheit/src/main.rs)"
      warns /home/learner/lab/errors-and-debugging/fahrenheit
    expect: |-
      dbg left: 0
      no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/fahrenheit
  cat > src/main.rs <<'RS'
  fn to_fahrenheit(celsius: i32) -> i32 {
      celsius * 9 / 5 + 32
  }

  fn main() {
      println!("-40 C is {} F", to_fahrenheit(-40));
      println!("0 C is {} F", to_fahrenheit(0));
      println!("25 C is {} F", to_fahrenheit(25));
      println!("100 C is {} F", to_fahrenheit(100));
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Printing without a label.** A column of `0`, `1`, `0` is hard to match to the code. `println!("share = {}", share)` or `dbg!(share)` says which value it is.
- **Printing after the change you are looking for.** A `dbg!(saved)` after `saved = saved + 20` shows 20 every week, which hides that `saved` starts at 0 each time. Print before the change too.
- **Printing a name that does not exist yet.** A `dbg!(interest)` above `let interest = owed / 50;` stops the build with `` error[E0425]: cannot find value `interest` in this scope ``. Put it after the `let`.
- **Leaving the prints in.** `dbg!` lines in finished code are noise for every reader. Search the file for `dbg!` with the editor's Find, <kbd>Ctrl</kbd>+<kbd>F</kbd>, and delete each one.
- **Changing several things at once.** If you move a line and change a formula in one go and the output is right, you do not know which change fixed it, or whether the other broke something. One change, then run.
```

## Words from this lesson

- **bug**: a mistake that makes a program do something other than what it should.
- **logic error**: a bug in a program that builds and runs, but whose steps do not compute what was meant.
- **print debugging**: adding prints that show a program's values while it runs, to compare them with what you expected.
- **label**: the text printed before a value that says which value it is, not the `^` label of a compiler error.
- **`dbg!`**: a macro that prints its file, line, code and value to standard error, and hands the value back.
- **standard output**: where a program writes its results; `println!` writes there.
- **standard error**: where a program writes messages about how it is running; `dbg!` and `eprintln!` write there.
- **`eprintln!`**: `println!` for standard error.
