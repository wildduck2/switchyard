---
id: loop-and-break
title: Loop and break
summary: "Make a program do the same steps again and again with `loop`, leave the loop with `break` at the moment you choose, and hand a value out of the loop as it ends."
minutes: 25
objectives:
  - Repeat a block of code with `loop`, and say what one turn of a loop is
  - Leave a loop with `break` at the right moment, and say which line runs next
  - Hand a value out of a loop with `break` and a value
  - Stop a program whose loop never ends with Ctrl+C
sources:
  - title: The Rust Programming Language, Repetition with Loops
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html#repetition-with-loops
  - title: Rust by Example, loop
    url: https://doc.rust-lang.org/rust-by-example/flow_control/loop.html
  - title: The Rust Reference, Infinite loops
    url: https://doc.rust-lang.org/reference/expressions/loop-expr.html#infinite-loops
resources:
  - title: Rust by Example, Returning from loops
    url: https://doc.rust-lang.org/rust-by-example/flow_control/loop/return.html
    kind: guide
    note: A short runnable example of a loop that hands back a value with break.
  - title: Keyword break
    url: https://doc.rust-lang.org/std/keyword.break.html
    kind: reference
    note: What break does in each kind of loop, with small examples.
---

## Doing the same thing again

A kettle does not know how many minutes it will need. It heats the water a little, checks whether the water is hot enough, and if not, heats it a little more. It stops when the water boils. Programs need the same thing all the time: keep adding interest until the savings have doubled, keep asking until the password is right, keep folding until the paper is thick enough.

So far every program in this course ran each line at most once, from top to bottom. This module teaches the second big idea of programming after decisions: **repetition**, running the same lines many times.

## The idea: repeat until

A **loop** is a part of a program that runs again and again. The lines inside it are its **body**. One run through the body, from its first line to its last, is one **turn** of the loop. Programmers also call a turn an **iteration**, and you will see both words.

A loop on its own would repeat forever, so a loop that is meant to stop needs a way out. In Rust that way out is **`break`**: when the program reaches `break`, it leaves the loop at once and goes on with the first line after it. Here is the kettle as a picture:

```text
   temperature is 20, minutes is 0
                 │
                 ▼
  ┌──► heat by 15, add a minute, print   ◄── the body: one turn
  │              │
  │      100 or more? ── yes ──► break ──► the line after the loop
  │              │ no
  └──────────────┘
```

Each time round the circle is one turn. The question in the middle decides whether there is another.

## `loop` in Rust

This module's programs live in a folder of their own, `~/lab/repetition`. Make it and a new project for the kettle:

```console runnable
$ mkdir -p ~/lab/repetition
$ cd ~/lab/repetition
$ cargo new kettle
    Creating binary (application) `kettle` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

`mkdir -p` makes the folder, and says nothing if it is already there. Open `kettle/src/main.rs` in the editor, replace everything in it with this program, and save:

```rust
fn main() {
    let mut temperature = 20;
    let mut minutes = 0;

    loop {
        temperature = temperature + 15;
        minutes = minutes + 1;
        println!("minute {}: {} degrees", minutes, temperature);

        if temperature >= 100 {
            break;
        }
    }

    println!("The water boils after {} minutes.", minutes);
}
```

Run it:

```console runnable
$ cd ~/lab/repetition/kettle
$ cargo run
   Compiling kettle v0.1.0 (/home/learner/lab/repetition/kettle)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/kettle`
minute 1: 35 degrees
minute 2: 50 degrees
minute 3: 65 degrees
minute 4: 80 degrees
minute 5: 95 degrees
minute 6: 110 degrees
The water boils after 6 minutes.
```

Line by line:

- `let mut temperature = 20;` and `let mut minutes = 0;` come before the loop. They need `mut`, as in [[variables-and-state]], because the loop changes them on every turn.
- `loop {` starts the loop. Everything up to its matching `}` is the body.
- `temperature = temperature + 15;` makes the water 15 degrees hotter, and `minutes = minutes + 1;` counts the minute.
- `println!` shows the state after this turn, so you can watch the loop work.
- `if temperature >= 100 { break; }` is the way out. While the water is under 100 degrees the `if` does nothing and the body ends, so the next turn starts at the top of the body again. On the turn where it reaches 100 or more, `break` runs.
- `break` jumps to the first line after the loop's closing `}`: the last `println!`, which reports the minutes.

You can trace this by hand with a state table, as in [[variables-and-state]]. Each row is the state at the end of one turn:

| turn | `temperature` | `minutes` | `temperature >= 100` |
| --- | --- | --- | --- |
| before the loop | 20 | 0 | |
| 1 | 35 | 1 | false |
| 2 | 50 | 2 | false |
| 3 | 65 | 3 | false |
| 4 | 80 | 4 | false |
| 5 | 95 | 5 | false |
| 6 | 110 | 6 | true, so `break` |

### A shorter way to write "add one"

Lines like `minutes = minutes + 1` are so common in loops that you will mostly write them the short way, with the compound assignments from [[expressions-and-operators]]: `minutes += 1` means exactly the same, and `-=`, `*=` and `/=` work the same way for the other operators. The rest of this module uses the short forms.

## Where the check goes

The `if` with the `break` can sit anywhere in the body, and where you put it matters. A ball dropped from 160 cm bounces back to half its height each time. This program counts the bounces until the ball is under 10 cm, with the check at the top of the body. In `~/lab/repetition`, make a project `ball` with `cargo new ball` the same way, and give it this `src/main.rs`:

```rust
fn main() {
    // a ball dropped from 160 cm bounces back to half its height each time
    let mut height = 160;
    let mut bounces = 0;

    loop {
        if height < 10 {
            break;
        }
        height = height / 2;
        bounces += 1;
        println!("bounce {}: {} cm", bounces, height);
    }

    println!("It is under 10 cm after {} bounces.", bounces);
}
```

```console runnable
$ cd ~/lab/repetition/ball
$ cargo run
   Compiling ball v0.1.0 (/home/learner/lab/repetition/ball)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/ball`
bounce 1: 80 cm
bounce 2: 40 cm
bounce 3: 20 cm
bounce 4: 10 cm
bounce 5: 5 cm
It is under 10 cm after 5 bounces.
```

`height / 2` is whole-number division from [[expressions-and-operators]], so 5 halves to 2, not 2.5. On the sixth turn `height` is 5, the check at the top is true, and `break` runs before any more work.

Now change `160` to `8` on the third line and run it again:

```console
$ cargo run
   Compiling ball v0.1.0 (/home/learner/lab/repetition/ball)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/ball`
It is under 10 cm after 0 bounces.
```

The check ran first, found 8 under 10, and left before the body did anything. That is the rule to remember:

- A check at the **top** of the body runs before the work, so the work may happen zero times.
- A check at the **bottom** runs after the work, as in the kettle, so the work always happens at least once.

```figure repetition-check-top-or-bottom
With the check at the top the body can be skipped completely; with the check at the bottom it always runs once before anything is checked.
```

Pick the one that matches the situation. A ball held below 10 cm never bounces at all; a kettle always heats for at least one minute.

## A loop that never stops

Take the way out away and the loop has nothing to stop it. Make a project `again` with this program:

```rust
fn main() {
    loop {
        println!("Are we there yet?");
    }
}
```

Run it, and as soon as the screen fills up, hold <kbd>Ctrl</kbd> and press <kbd>C</kbd>:

```console
$ cd ~/lab/repetition/again
$ cargo run
   Compiling again v0.1.0 (/home/learner/lab/repetition/again)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/again`
Are we there yet?
Are we there yet?
Are we there yet?
...
Are we there yet?
Are we there yet?
^C
```

The real run printed more than two and a half million lines in a second and a half; the `...` stands for the lines left out here. A loop that never ends is an **infinite loop**. Ctrl+C, from [[what-programming-is]], stops the program that is running in the terminal, and the terminal shows it as `^C`. After it you get your prompt back and can type again. Ctrl+C is the first thing to try whenever a program seems stuck. The last lesson of this module is about loops that run away by accident, and how to find out why.

## A loop that hands back a value

A loop often exists to work out one number: how many years, how many folds. `break` can carry that value out of the loop. A sheet of paper is about 100 micrometres thick (a micrometre is a thousandth of a millimetre), and each fold doubles it. How many folds until it is thicker than a metre, which is 1,000,000 micrometres? Make a project `folds`:

```rust
fn main() {
    // a sheet of paper is 100 micrometres thick, and each fold doubles it
    let mut thickness = 100;
    let mut folds = 0;

    let needed = loop {
        thickness = thickness * 2;
        folds += 1;
        if thickness > 1_000_000 {
            break folds;
        }
    };

    println!("{} folds make it thicker than a metre: {} micrometres.", needed, thickness);
}
```

```console runnable
$ cd ~/lab/repetition/folds
$ cargo run
   Compiling folds v0.1.0 (/home/learner/lab/repetition/folds)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/folds`
14 folds make it thicker than a metre: 1638400 micrometres.
```

- `let needed = loop { ... };` puts the whole loop on the right of a `let`, the way [[decisions]] put an `if` there. The loop is an expression, and its value is whatever its `break` hands out.
- `break folds;` leaves the loop and makes `folds`, 14 at that moment, the loop's value, so `needed` is 14.
- The `;` after the loop's closing `}` ends the `let` statement, as it would after `let needed = 14;`.
- `1_000_000` is one million. Rust ignores the underscores in a number, so you can group the digits to read them.

Only `loop` can hand out a value like this. The next lesson shows why `while` cannot.

## Predict the output

Tracing a loop by hand, turn by turn, is the most useful skill in this module. Work each program out on paper with a state table before you answer.

```rust
fn main() {
    let mut n = 1;

    loop {
        n = n * 3;
        if n > 50 {
            break;
        }
    }

    println!("{}", n);
}
```

```quiz
id: predict-triple
question: What does the program above print?
options:
  - text: "`81`"
    correct: true
    why: "`n` goes 3, 9, 27, 81. The check runs after each multiplication, and 81 is the first value over 50."
  - text: "`27`"
    why: "27 is not over 50, so the loop does another turn."
  - text: "`50`"
    why: "`n` is only ever a power of 3, and 50 is not one."
  - text: "`3`, `9`, `27` and `81` on four lines"
    why: "The only `println!` is after the loop, so it prints once."
explain: "Each turn multiplies first and checks second, so the loop stops on the first value that passes 50: 81."
```

```rust
fn main() {
    let mut count = 0;

    loop {
        count += 1;
        if count == 3 {
            break;
        }
        println!("turn {}", count);
    }

    println!("done");
}
```

```quiz
id: predict-break-before-print
question: What does the program above print?
options:
  - text: "`turn 1`, `turn 2`, `done`"
    correct: true
    why: "On the third turn `count` becomes 3 and `break` runs before the `println!` in the body."
  - text: "`turn 1`, `turn 2`, `turn 3`, `done`"
    why: "The check comes before the print, so turn 3 leaves before it can print."
  - text: "`turn 0`, `turn 1`, `turn 2`, `done`"
    why: "`count += 1` runs before the print, so the first turn prints 1."
  - text: "`done` only"
    why: "The first two turns get past the `if`, because `count` is 1 and then 2."
explain: "Lines after the `break` in the body are skipped on the turn that breaks. The program goes straight to the line after the loop."
```

```rust
fn main() {
    // a book of 150 pages, read 40 pages a day
    let mut pages = 0;
    let mut days = 0;

    let days_needed = loop {
        pages += 40;
        days += 1;
        if pages >= 150 {
            break days;
        }
    };

    println!("{} days, {} pages", days_needed, pages);
}
```

```quiz
id: predict-break-value
question: What does the program above print?
options:
  - text: "`4 days, 160 pages`"
    correct: true
    why: "`pages` goes 40, 80, 120, 160. On day 4 it passes 150 and `break days` hands out 4."
  - text: "`3 days, 120 pages`"
    why: "120 is not 150 or more, so the loop goes on for a fourth day."
  - text: "`4 days, 150 pages`"
    why: "`pages` grows by 40 at a time, so it jumps from 120 to 160 and is never exactly 150."
  - text: "It does not build, because a loop has no value"
    why: "A `loop` takes the value its `break` hands out."
explain: "`break days` ends the loop and makes `days`, 4, the value of the whole `loop` expression."
```

```quiz
id: where-after-break
question: "When `break` runs inside a `loop`, which line runs next?"
options:
  - text: The first line after the loop's closing `}`
    correct: true
  - text: The first line of the loop's body, to start the next turn
    why: "That is what happens when the body ends without a `break`."
  - text: The line right after the `break`
    why: "The rest of the body is skipped on the turn that breaks."
  - text: The program ends
    why: "Only the loop ends. The lines after it still run, like the kettle's last `println!`."
explain: "`break` leaves the loop it is in, and the program carries on below it."
```

```quiz
id: check-at-top
question: "A loop's body starts with `if height < 10 { break; }`. `height` is 8 when the loop starts. How many times does the rest of the body run?"
options:
  - text: "0"
    correct: true
  - text: "1"
    why: "That would be true with the check at the bottom of the body, after the work."
  - text: It runs forever
    why: "The check is true straight away, so `break` runs on the first turn."
explain: "A check at the top runs before the work, so the work can happen zero times. The ball program printed `It is under 10 cm after 0 bounces.`"
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its project in `~/lab/repetition`, if it is not there yet. **Open in the editor** opens the project, so you can change `src/main.rs`, and the checks build and run it.

```task
id: fix-rumour
title: Make the rumour build
goal: |
  `~/lab/repetition/rumour` works out how long a rumour takes to reach 1000 people, if the number of people who know it doubles every hour. It does not build. Read the error, fix the program, and make `cargo run` print `After 10 hours, 1024 people know the rumour.` with no warnings.
hints:
  - "Run `cargo run` in the project's folder and read the first error: it names the variable and the line."
  - "A variable that a loop changes needs `mut` where it is made with `let`. Two variables change here."
folder: /home/learner/lab/repetition/rumour
setup: |
  @include shared/loops.sh
checks:
  - name: The program prints how many hours and people
    run: timeout 10 sy-run /home/learner/lab/repetition/rumour | head -n 20
    expect: After 10 hours, 1024 people know the rumour.
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/rumour
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/rumour
  cat > src/main.rs <<'RS'
  fn main() {
      // one person starts a rumour, and every hour each person who knows it tells one more person
      let mut people = 1;
      let mut hours = 0;

      loop {
          people = people * 2;
          hours = hours + 1;
          if people >= 1000 {
              break;
          }
      }

      println!("After {} hours, {} people know the rumour.", hours, people);
  }
  RS
  cargo run
```

```task
id: savings-break
title: Stop when the money has doubled
goal: |
  `~/lab/repetition/savings` adds 10% interest to 1000 every year and prints the balance, but it never stops by itself: it prints years until the number is too big for its type and the program crashes. Add a check with a `break`, so that it stops at the first year the balance is 2000 or more. It should print every year up to that one, from `year 1: 1100` to `year 8: 2142`, and then `The money has doubled after 8 years.`, with no warnings.
hints:
  - "The compiler's warning tells you something: the last `println!` can never run, because nothing leaves the loop."
  - "Put `if balance >= 2000 { break; }` in the body, after the `println!`, so the last year is printed before the loop ends."
folder: /home/learner/lab/repetition/savings
setup: |
  @include shared/loops.sh
checks:
  - name: The program prints the years up to 2000 or more, then stops
    run: timeout 10 sy-run /home/learner/lab/repetition/savings | head -n 40
    expect: |-
      year 1: 1100
      year 2: 1210
      year 3: 1331
      year 4: 1464
      year 5: 1610
      year 6: 1771
      year 7: 1948
      year 8: 2142
      The money has doubled after 8 years.
  - name: The program uses a break
    run: grep -c -w break /home/learner/lab/repetition/savings/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/savings
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/savings
  cat > src/main.rs <<'RS'
  fn main() {
      // 1000 in a savings account that adds 10% interest at the end of every year
      let mut balance = 1000;
      let mut year = 0;

      loop {
          balance = balance + balance / 10;
          year += 1;
          println!("year {}: {}", year, balance);
          if balance >= 2000 {
              break;
          }
      }

      println!("The money has doubled after {} years.", year);
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **Leaving out `mut`.** A loop changes its variables, so they need `let mut`. Without it you get:

  ```text
  error[E0384]: cannot assign twice to immutable variable `temperature`
  ...
  help: consider making this binding mutable
    |
  2 |     let mut temperature = 20;
    |         +++
  ```

  The help line shows exactly where `mut` goes.
- **A `break` with no loop around it.** `break` only means something inside a loop. Writing it inside a plain `if` gives error[E0268]: `break` outside of a loop or labeled block.
- **Forgetting the `;` after a loop with a value.** `let needed = loop { ... }` is a `let` statement, so it ends with `;` after the loop's `}`. Without it, rustc says error: expected `;`, found `println`, and points at the spot with help: add `;` here.
- **No way out.** A `loop` with no `break` that can run never ends, and the code after it can never run. rustc notices and says warning: unreachable statement, with "any code following this expression is unreachable" under the loop. Treat that warning as a bug report.
- **The check on the wrong side of the work.** A check at the top of the body can skip the work completely; a check at the bottom always does it once. Trace the first turn to see which one your program needs.
````

## Words from this lesson

- **repetition**: running the same lines of a program many times.
- **loop**: a part of a program that runs again and again; in Rust, also the keyword `loop`, which repeats its body until a `break`.
- **body**: the lines between a loop's `{` and its matching `}`.
- **turn** (or **iteration**): one run through a loop's body, from its first line to its last.
- **`break`**: leaves the loop at once; the program goes on with the first line after the loop. `break value` also hands a value out of a `loop`.
- **infinite loop**: a loop that never ends, because nothing in it can reach a `break`.
