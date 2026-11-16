---
id: a-function-that-calls-itself
title: A function that calls itself
summary: "Some problems hold a smaller copy of themselves: a pyramid of 4 rows is a row of 4 with a pyramid of 3 rows on top. A function can solve one by calling itself on the smaller copy. Write two such functions, a countdown and a tin counter, and trace them by hand."
minutes: 30
objectives:
  - Say what recursion is, and spot a problem that holds a smaller copy of itself
  - Write a function that calls itself, with a case that makes no call
  - Trace a recursive function by hand, writing each call as what it returns
sources:
  - title: The Rust Programming Language, Functions
    url: https://doc.rust-lang.org/book/ch03-03-how-functions-work.html
  - title: Hello Algo, recursion in Rust
    url: https://github.com/krahets/hello-algo/blob/main/en/codes/rust/chapter_computational_complexity/recursion.rs
resources:
  - title: CS50x, week 3 notes
    url: https://cs50.harvard.edu/x/notes/3/
    kind: guide
    note: Harvard's beginner course builds the same pyramid with recursion, in C, then uses recursion to sort.
  - title: Wikipedia, Recursion (computer science)
    url: https://en.wikipedia.org/wiki/Recursion_(computer_science)
    kind: article
    note: Recursion across many languages, with factorials, folders and the other classic examples.
---

## A pyramid of tins

A supermarket stacks tins of beans into a pyramid for a display: the top row has 1 tin, and each row below has one
more than the row above. How many tins does a pyramid of 4 rows need? You could count them all. Or you could notice
that a pyramid of 4 rows is a bottom row of 4 tins with a pyramid of 3 rows sitting on it, and that a pyramid of 3
rows is a row of 3 with a pyramid of 2 rows on it, and so on, down to the pyramid with no rows at all, which needs no
tins.

## The idea: a problem with a smaller copy inside

```text
          [ ]                  <- a pyramid of 1 row
        [ ] [ ]                <- a pyramid of 2 rows is these 2 with the 1 on top
      [ ] [ ] [ ]              <- a pyramid of 3 rows is these 3 with the 2 on top
    [ ] [ ] [ ] [ ]            <- a pyramid of 4 rows is these 4 with the 3 on top

    tins for 4 rows  =  4  +  tins for 3 rows
```

The question "how many tins for 4 rows?" has a smaller copy of itself inside: "how many tins for 3 rows?". Solving a
problem by solving a smaller copy of the same problem is called **recursion**. In a program, recursion is a function
that calls itself. Such a function is a **recursive function**, and the place where it calls itself is a
**recursive call**.

That sounds as if it could go on for ever, and it would, if the copies never stopped getting smaller. They stop at a
pyramid so small that the answer needs no more thinking: no rows, no tins. So a recursive function always has two
parts:

- a case it answers straight away, without calling itself;
- a case where it calls itself on a smaller copy of the problem, and uses that answer to build its own.

Rust needs nothing special for this. In [[functions]] you saw that a function can call any function, and that includes
itself. Almost every programming language allows it in the same way.

## A countdown that calls itself

Start with a function that prints, before one that returns a value. Make this lesson's project. `mkdir -p` makes the
folder `~/lab/recursion` if it is not there yet, and prints nothing:

```console runnable
$ mkdir -p ~/lab/recursion
$ cd ~/lab/recursion
$ cargo new calls_itself
    Creating binary (application) `calls_itself` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd calls_itself
```

Put this rocket countdown in `src/main.rs`:

```rust
fn countdown(seconds: u32) {
    if seconds == 0 {
        println!("Liftoff!");
    } else {
        println!("{seconds}...");
        countdown(seconds - 1);
    }
}

fn main() {
    countdown(3);
}
```

```console runnable
$ cargo run
   Compiling calls_itself v0.1.0 (/home/learner/lab/recursion/calls_itself)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/calls_itself`
3...
2...
1...
Liftoff!
```

There is no loop in this program, yet it printed four lines. Follow it call by call:

| Call | `seconds` | Prints | Then |
| --- | --- | --- | --- |
| `countdown(3)`, from `main` | 3 | `3...` | calls `countdown(2)` |
| `countdown(2)` | 2 | `2...` | calls `countdown(1)` |
| `countdown(1)` | 1 | `1...` | calls `countdown(0)` |
| `countdown(0)` | 0 | `Liftoff!` | calls nothing, so the chain ends |

- `if seconds == 0` is the case answered straight away. It prints `Liftoff!` and makes no call.
- The `else` arm is the case that calls itself: it prints the number, then calls `countdown(seconds - 1)`, the same
  countdown with one second less.
- Each call has its own `seconds`. When `countdown(2)` runs, the `seconds` of `countdown(3)` is still 3; it is a
  different call with a different parameter, as every call in [[functions]] was.
- Because each call takes 1 off, the number has to reach 0, and there the calls stop.

## A function that returns a value

Back to the tins. Write in words what the picture said:

- a pyramid of 0 rows needs 0 tins;
- a pyramid of any other number of rows needs that many tins for its bottom row, plus the tins for a pyramid one row
  shorter.

Each line becomes one arm of an `if`. Replace `src/main.rs` with this:

```rust
fn tins(rows: u32) -> u32 {
    if rows == 0 {
        0
    } else {
        rows + tins(rows - 1)
    }
}

fn main() {
    println!("3 rows: {} tins", tins(3));
    println!("4 rows: {} tins", tins(4));
    println!("10 rows: {} tins", tins(10));
}
```

```console runnable
$ cargo run
   Compiling calls_itself v0.1.0 (/home/learner/lab/recursion/calls_itself)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/calls_itself`
3 rows: 6 tins
4 rows: 10 tins
10 rows: 55 tins
```

- `fn tins(rows: u32) -> u32`: a function that takes a number of rows and returns a number of tins, like any function
  from [[functions]].
- `if rows == 0 { 0 }`: no rows, no tins. This arm answers without calling anything.
- `rows + tins(rows - 1)`: the bottom row's tins plus the answer for the pyramid one row shorter. The `if` is the last
  expression in the body, so its value is what `tins` returns.

## Tracing it by hand

To see what `tins(4)` does, write each call as what it returns, one step at a time, until no call is left. Each line
replaces the call on the right with its body for that number:

```text
tins(4) = 4 + tins(3)
        = 4 + 3 + tins(2)
        = 4 + 3 + 2 + tins(1)
        = 4 + 3 + 2 + 1 + tins(0)
        = 4 + 3 + 2 + 1 + 0          tins(0) is the case with no call: 0
        = 10
```

Notice the order. `tins(4)` cannot do its addition yet: it needs the answer of `tins(3)` first, which needs
`tins(2)`, and so on. The calls go all the way down to `tins(0)` before a single addition happens. Then the answers
come back up: `tins(1)` is 1 + 0, `tins(2)` is 2 + 1, `tins(3)` is 3 + 3, and `tins(4)` is 4 + 6, which is 10.
[[functions]] showed that a caller waits while its call runs; here every call is waiting on a smaller copy of itself.
This module's third lesson draws those waiting calls on the call stack.

The way to trace any recursive function by hand:

1. Write the first call.
2. Replace it with what the body does for that value: which arm runs, and what it calls.
3. Repeat until you reach the case that makes no call.
4. Work the answers out, from that last call back to the first.

## Check yourself

What does this program print? Folding a sheet of paper in half doubles its layers, and a sheet that is not folded is
1 layer.

```rust
fn layers(folds: u32) -> u32 {
    if folds == 0 {
        1
    } else {
        2 * layers(folds - 1)
    }
}

fn main() {
    println!("{}", layers(5));
}
```

```quiz
id: predict-paper-folds
question: What does the program above print?
options:
  - text: "`32`"
    correct: true
  - text: "`10`"
    why: "Each fold doubles the layers, it does not add 2. `layers(5)` is 2 * 2 * 2 * 2 * 2 * 1."
  - text: "`16`"
    why: "There are five doublings before `layers(0)` answers 1: 2, 4, 8, 16, then 32."
explain: "`layers(5)` = 2 * `layers(4)` = 2 * 2 * `layers(3)` ... = 2 * 2 * 2 * 2 * 2 * 1 = 32."
```

What does this program print? A pizza is cut in half, then each half in half again, as long as there is more than one
slice.

```rust
fn halve(slices: u32) {
    println!("{slices} slices");
    if slices > 1 {
        halve(slices / 2);
    }
}

fn main() {
    halve(12);
}
```

```quiz
id: predict-halving
question: What does the program above print?
options:
  - text: "`12 slices`, `6 slices`, `3 slices`, `1 slices`"
    correct: true
  - text: "`12 slices`, `6 slices`, `3 slices`"
    why: "`halve(3)` prints its line, and 3 is more than 1, so it calls `halve(1)`, which prints `1 slices` and stops."
  - text: "`12 slices`, `6 slices`, `3 slices`, `1 slices`, `0 slices`"
    why: "`halve(1)` prints, then checks `1 > 1`, which is false, so it makes no call."
explain: "Whole-number division drops the remainder, so 3 / 2 is 1. The case with no call is `slices > 1` being false."
```

```command
id: count-the-countdown-calls
question: "In the countdown program, `main` calls `countdown(3)`. How many times is `countdown` called in all, counting that first call? Type the number."
accept: ["4"]
pattern: '^4$'
placeholder: a number
```

What does this program print? It counts the ways to line people up in a queue: the first place can go to any of
them, and the rest are lined up the same way.

```rust
fn line_ups(people: u32) -> u32 {
    if people == 1 {
        1
    } else {
        people * line_ups(people - 1)
    }
}

fn main() {
    println!("{}", line_ups(4));
}
```

```quiz
id: predict-line-ups
question: What does the program above print?
options:
  - text: "`24`"
    correct: true
  - text: "`10`"
    why: "That would be 4 + 3 + 2 + 1. This function multiplies: 4 * 3 * 2 * 1."
  - text: "`12`"
    why: "The calls go on down to `line_ups(1)`: 4 * 3 * 2 * 1, not just 4 * 3."
explain: "4 * 3 * 2 * 1 = 24. Multiplying all the whole numbers from 1 up to a number is called its factorial; this is the factorial of 4."
```

```quiz
id: what-makes-it-recursive
question: Which of these makes a function recursive?
options:
  - text: Its body contains a call of the function itself
    correct: true
  - text: Its body contains a loop
    why: "A loop repeats code inside one call. Recursion repeats by making a new call."
  - text: It calls another function that you wrote
    why: "Calling another function is an ordinary call. Recursive means the function calls itself."
explain: "A recursive function solves its problem by calling itself on a smaller copy of the problem."
```

## Practice

**Prepare the sandbox for this task** makes the project `ground_floor` and the library `oranges` in
`~/lab/recursion`, if they are not there yet.

````task
id: lift-to-the-ground-floor
title: Take the lift down
goal: |
  `~/lab/recursion/ground_floor` has a lift that should go down from floor 3, one floor at a time, but `go_down` only prints the floor it starts on. Make `go_down` call itself, with no loop, so that the program prints exactly this, with no warnings:

  ```text
  floor 3
  floor 2
  floor 1
  ground floor, doors open
  ```
hints:
  - "The countdown in this lesson has the same shape: an `if` with a case that makes no call, and an `else` that prints and calls itself with a smaller number."
  - "Floor 0 is the ground floor. When `floor == 0`, print `ground floor, doors open` and call nothing; otherwise print the floor and call `go_down(floor - 1)`."
folder: /home/learner/lab/recursion/ground_floor
setup: |
  @include shared/itself.sh
checks:
  - name: The lift goes down floor by floor to the ground floor
    run: sy-run /home/learner/lab/recursion/ground_floor
    expect: |-
      floor 3
      floor 2
      floor 1
      ground floor, doors open
  - name: go_down calls itself, and there is no loop
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/ground_floor/src/main.rs go_down
      loops /home/learner/lab/recursion/ground_floor/src/main.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/ground_floor
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/ground_floor
  cat > src/main.rs <<'RS'
  fn go_down(floor: u32) {
      if floor == 0 {
          println!("ground floor, doors open");
      } else {
          println!("floor {floor}");
          go_down(floor - 1);
      }
  }

  fn main() {
      go_down(3);
  }
  RS
  cargo run
````

```task
id: square-pyramid-of-oranges
title: A pyramid of oranges
goal: |
  A greengrocer stacks oranges in a square pyramid: 1 orange on top, a square of 2 by 2 under it, then 3 by 3, and so on. `~/lab/recursion/oranges` is a library whose function `oranges(layers)` should return how many oranges a pyramid of that many layers needs: 0 layers need 0, 1 layer needs 1, 2 layers need 1 + 4 = 5, and 3 layers need 1 + 4 + 9 = 14. Its body is `todo!()`, a placeholder that stops the program if it runs.

  Write the body so that `oranges` calls itself, with no loop. The bottom layer of a pyramid of `layers` layers is a square of `layers` by `layers`.
hints:
  - "It is the tins function with one change: the bottom layer holds `layers * layers` oranges, not `layers`."
  - "A pyramid of 0 layers needs 0 oranges. Any other pyramid needs `layers * layers` plus `oranges(layers - 1)`."
folder: /home/learner/lab/recursion/oranges
setup: |
  @include shared/itself.sh
checks:
  - name: Small pyramids need the right number of oranges
    run: |
      sy-test /home/learner/lab/recursion/oranges <<'RS'
      use oranges::oranges;
      #[test]
      fn small() {
          assert_eq!(oranges(0), 0);
          assert_eq!(oranges(1), 1);
          assert_eq!(oranges(2), 5);
          assert_eq!(oranges(3), 14);
      }
      RS
    expect: ok
  - name: Bigger pyramids need the right number of oranges
    run: |
      sy-test /home/learner/lab/recursion/oranges <<'RS'
      use oranges::oranges;
      #[test]
      fn bigger() {
          assert_eq!(oranges(4), 30);
          assert_eq!(oranges(10), 385);
          assert_eq!(oranges(100), 338350);
      }
      RS
    expect: ok
  - name: oranges calls itself, and there is no loop
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/oranges/src/lib.rs oranges
      loops /home/learner/lab/recursion/oranges/src/lib.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/oranges
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/oranges
  cat > src/lib.rs <<'RS'
  /// How many oranges a square pyramid with this many layers needs. The top layer is 1 orange, and
  /// each layer below it is a square one orange wider than the layer above: 1, then 4, then 9.
  pub fn oranges(layers: u32) -> u32 {
      if layers == 0 {
          0
      } else {
          layers * layers + oranges(layers - 1)
      }
  }
  RS
```

```mistakes
- **A semicolon after the recursive case.** `rows + tins(rows - 1);` with a `;` turns the sum into a statement, and the
  arm's value into `()`: `error[E0308]: mismatched types`, with ``expected `u32`, found `()` `` and
  `help: remove this semicolon to return this value`. The arm's last line is its value, so leave the `;` off, as in
  [[expressions-and-operators]].
- **Calling itself without the argument.** `rows + tins()` is
  `error[E0061]: this function takes 1 argument but 0 arguments were supplied`. A recursive call is an ordinary call,
  and needs every argument, here the smaller number of rows: `tins(rows - 1)`.
- **No case that makes no call.** Write the body as only `rows + tins(rows - 1)`, and rustc warns
  `function cannot return without recursing`: every way through the function calls it again. When it runs, `tins(3)`
  calls `tins(2)`, `tins(1)` and then `tins(0)`, which tries `0 - 1` and panics with
  `attempt to subtract with overflow`. The last lesson of this module is about this mistake and its relatives.
- **Expecting the work to happen on the way down.** In `rows + tins(rows - 1)`, nothing is added until the smaller
  call has answered. When a trace gives the wrong total, write it out line by line, as above, and work the answers
  back up.
```

## Words from this lesson

- **recursion**: solving a problem by solving a smaller copy of the same problem; in a program, a function that calls
  itself.
- **recursive function**: a function that calls itself.
- **recursive call**: the place where a recursive function calls itself, with a smaller input.
- **factorial**: a number multiplied by every whole number below it down to 1; the factorial of 4 is 4 * 3 * 2 * 1,
  which is 24.
