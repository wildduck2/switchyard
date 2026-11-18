---
id: when-recursion-goes-wrong
title: When recursion goes wrong
summary: "A recursive function that never reaches a base case keeps pushing frames until the call stack runs out, and the program dies with a stack overflow. See the three ways it happens: no base case, a base case the calls never reach, and recursion that is right but too deep. Read the messages, and fix each one."
minutes: 35
objectives:
  - Recognize a stack overflow from its message, and say why it has no backtrace
  - Read rustc's warning for a function with no base case, and know which mistakes it cannot see
  - Fix a base case the calls never reach, by checking that every step gets closer to it
  - Replace recursion that is too deep for the stack with a loop
sources:
  - title: The rustc book, warn-by-default lints, unconditional-recursion
    url: https://doc.rust-lang.org/rustc/lints/listing/warn-by-default.html#unconditional-recursion
  - title: The standard library, std::thread, Stack size
    url: https://doc.rust-lang.org/std/thread/index.html#stack-size
  - title: Wikipedia, Recursion (computer science), Stack space
    url: https://en.wikipedia.org/wiki/Recursion_(computer_science)#Stack_space
resources:
  - title: Wikipedia, Stack overflow
    url: https://en.wikipedia.org/wiki/Stack_overflow
    kind: article
    note: What a stack overflow is on a real machine, and why infinite and very deep recursion are its usual causes.
  - title: E0384 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0384.html
    kind: reference
    note: "The error you meet when you turn recursion into a loop and change a parameter without `mut`."
---

## A program that falls over

You write a recursive function, run it, and instead of an answer the terminal says
`thread 'main' has overflowed its stack`. There is no line number, no backtrace, and nothing your program printed
explains it. That message almost always means recursion that did not stop, and this lesson teaches you to read it,
find the cause, and fix it.

## The idea: the stack is not endless

Each call that has not returned keeps a frame on the call stack, as the third lesson drew. The stack is a block of
memory set aside when the program starts, and it has a size: on this machine, the main thread of a program gets
8 MB. **Thread** is the name for one line of work running in a program; every program has a main thread, the one that
runs `main`, and the tests that check your tasks run in threads of their own, which Rust gives 2 MB each. A frame is
small, a few dozen bytes for these functions, so the stack holds many of them, but not an endless number.

When calls keep coming and none return, the frames fill the block. The next push has nowhere to go: that is a
**stack overflow**. Rust cannot carry on safely, so it stops the program at once, harder than a panic. There are three
ways to get there:

1. No base case at all: every call makes another.
2. A base case the calls never reach.
3. A right recursion that is simply too deep for the stack.

## How deep is deep?

Make this lesson's project, and measure it:

```console runnable
$ mkdir -p ~/lab/recursion
$ cd ~/lab/recursion
$ cargo new going_wrong
    Creating binary (application) `going_wrong` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd going_wrong
```

This function has no base case on purpose. It counts how deep it is, and prints a line every 20,000 calls:

```rust
fn dive(depth: u64) -> u64 {
    if depth % 20_000 == 0 {
        println!("{depth} calls deep");
    }
    1 + dive(depth + 1)
}

fn main() {
    println!("{}", dive(1));
}
```

```console runnable
$ cargo run
   Compiling going_wrong v0.1.0 (/home/learner/lab/recursion/going_wrong)
warning: function cannot return without recursing
 --> src/main.rs:1:1
  |
1 | fn dive(depth: u64) -> u64 {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^ cannot return without recursing
...
5 |     1 + dive(depth + 1)
  |         --------------- recursive call site
  |
  = help: a `loop` may express intention better if this is on purpose
  = note: `#[warn(unconditional_recursion)]` on by default

warning: `going_wrong` (bin "going_wrong") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/going_wrong`
20000 calls deep
40000 calls deep
60000 calls deep
80000 calls deep
100000 calls deep

thread 'main' (911515) has overflowed its stack
fatal runtime error: stack overflow, aborting
[1]    911515 IOT instruction (core dumped)  cargo run
```

A little over 100,000 calls, then the end. The exact number depends on the machine and on how big each frame is, so
it can differ in your sandbox. Read the messages from the top:

- **The warning.** Before running anything, rustc saw that every way through `dive` calls `dive` again:
  `function cannot return without recursing`. The `...` means lines left out of the picture. The help is right that a
  `loop` is the way to repeat for ever on purpose.
- **`thread 'main' (911515) has overflowed its stack`**: the main thread's stack is full. The number in brackets
  changes from run to run.
- **`fatal runtime error: stack overflow, aborting`**: Rust stops the program on the spot. To **abort** is to stop at
  once, without the tidying a panic does, and without a backtrace, even with `RUST_BACKTRACE=1`: the stack it would
  read is the one that is full, so Rust prints only these two lines and stops.
- **`[1]    911515 IOT instruction (core dumped)  cargo run`** is not from Rust but from the terminal's shell, zsh:
  `IOT instruction` is its name for the way the program was stopped, an abort. **Core dumped** means the system was asked to save a copy of the
  program's memory for a debugger; you can ignore it.

## Mistake 1: no base case

The tins function from the first lesson, with its base case left out and its rows made an `i64`, which can go below 0:

```rust
fn tins(rows: i64) -> i64 {
    rows + tins(rows - 1)
}

fn main() {
    println!("4 rows: {} tins", tins(4));
}
```

```console runnable
$ cargo run
   Compiling going_wrong v0.1.0 (/home/learner/lab/recursion/going_wrong)
warning: function cannot return without recursing
 --> src/main.rs:1:1
  |
1 | fn tins(rows: i64) -> i64 {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^ cannot return without recursing
2 |     rows + tins(rows - 1)
  |            -------------- recursive call site
  |
  = help: a `loop` may express intention better if this is on purpose
  = note: `#[warn(unconditional_recursion)]` on by default

warning: `going_wrong` (bin "going_wrong") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/going_wrong`

thread 'main' (903817) has overflowed its stack
fatal runtime error: stack overflow, aborting
[1]    903817 IOT instruction (core dumped)  cargo run
```

The calls go 4, 3, 2, 1, 0, -1, -2 and on, and nothing stops them. With `rows: u32`, as in the first lesson, the
program stops sooner, with a panic: `0 - 1` does not fit in a `u32`, so you get `attempt to subtract with overflow`
after five calls instead of a stack overflow after a hundred thousand. Either way, the warning said it before you ran
anything. **Treat `function cannot return without recursing` as an error**: it is never what you meant. The fix is
the base case: `if rows == 0 { 0 } else { ... }`.

## Mistake 2: a base case the calls never reach

The dancers from the second lesson, with only the `dancers == 0` base case, and an `i32`:

```rust
fn everyone_paired(dancers: i32) -> bool {
    if dancers == 0 {
        true
    } else {
        everyone_paired(dancers - 2)
    }
}

fn main() {
    println!("6 dancers: {}", everyone_paired(6));
    println!("7 dancers: {}", everyone_paired(7));
}
```

```console runnable
$ cargo run
   Compiling going_wrong v0.1.0 (/home/learner/lab/recursion/going_wrong)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/going_wrong`
6 dancers: true

thread 'main' (909173) has overflowed its stack
fatal runtime error: stack overflow, aborting
[1]    909173 IOT instruction (core dumped)  cargo run
```

No warning this time. There is a way through the function that returns, the `dancers == 0` arm, so the compiler is
satisfied; it cannot know which numbers will reach it. 6 reaches 0. 7 goes 5, 3, 1, -1, -3 and away from 0 for ever.
This is the dangerous kind: it builds cleanly and works for the inputs you happened to try.

The step can miss the base case in three ways, and question 3 from the second lesson catches each:

- **It jumps over it**: a step of 2 from an odd number never lands on 0. Add a base case where it can land last, or a
  range such as `dancers <= 1`.
- **It goes the wrong way**: `n + 1` when the base case is below. Check that the step goes towards the base case.
- **It stops moving**: `n / 2` when `n` is 0 gives 0 again, so a call on 0 calls itself on 0 for ever. Check the
  smallest inputs, 0 and 1, by hand.

## Mistake 3: right, but too deep

Some recursion has a perfect base case and still overflows. Adding up a list one item at a time, as in the fourth
lesson, goes one call deep per item. A step counter on a fitness band records one reading a minute, more than a million
in two years:

```rust
fn total(readings: &[u64]) -> u64 {
    if readings.is_empty() {
        0
    } else {
        readings[0] + total(&readings[1..])
    }
}

fn main() {
    let short = vec![1; 10_000];
    println!("10000 readings: {}", total(&short));
    let long = vec![1; 1_000_000];
    println!("1000000 readings: {}", total(&long));
}
```

`vec![1; 10_000]` is a vector of 10,000 ones, written like the array `[0; 24]` in [[lists]].

```console runnable
$ cargo run
   Compiling going_wrong v0.1.0 (/home/learner/lab/recursion/going_wrong)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/going_wrong`
10000 readings: 10000

thread 'main' (911646) has overflowed its stack
fatal runtime error: stack overflow, aborting
[1]    911646 IOT instruction (core dumped)  cargo run
```

Ten thousand calls fit; a million do not. Nothing is wrong with the logic, only with the depth. Now try a **release build**, the
optimized build from [[expressions-and-operators]]:

```console runnable
$ cargo run --release
   Compiling going_wrong v0.1.0 (/home/learner/lab/recursion/going_wrong)
    Finished `release` profile [optimized] target(s) in 0.04s
     Running `target/release/going_wrong`
10000 readings: 10000
1000000 readings: 1000000
```

It works. To make a release build faster, the compiler is allowed to rewrite code, and here it noticed it could turn
the recursion into a loop. But nothing promises it will: change the function a little and it may not, and the tests
for your tasks run without optimizing. Do not count on it. When the input can be large, write the loop yourself, as in
the last lesson; for a list, `for reading in readings`, or `readings.iter().sum()` from [[functions-as-values]], adds
it up in one frame.

## Finding the cause

A stack overflow has no line number, so find the function first:

1. Read the warnings from the build. `function cannot return without recursing` names the function and the line.
2. If there is no warning, look for the recursive functions the program calls, and for each, ask the three questions
   from the second lesson again, with the input that crashed.
3. Still lost? Print the parameter at the start of the function, with a `depth` as in the third lesson, and run
   `cargo run | tail -5`. The `|` hands everything the program prints to the command `tail -5`, which shows only the
   last 5 lines, the calls just before the crash. They show where the calls were heading.

And before you run a new recursive function, check it:

| Question | If not |
| --- | --- |
| Is there a base case? | add it; rustc's warning finds this one |
| Is it checked before the recursive call? | move the call into the `else` arm |
| Does every step get closer to a base case, from every input? | change the step, or add a base case where it can land |
| Can the base case be jumped over? | test a range, `n <= 1`, instead of one value |
| How deep will it go for the largest input? | if it is tens of thousands or more, use a loop |

## Check yourself

```quiz
id: overflow-message
question: "A program stops with `thread 'main' has overflowed its stack`. What is the most likely cause?"
options:
  - text: A recursive function that kept calling itself until the call stack was full
    correct: true
  - text: "A number too big for its type, such as `255 + 1` in a `u8`"
    why: "That panics with `attempt to add with overflow`, at a line and column. Overflowing the stack is about too many frames, not too big a number."
  - text: A list that grew too long to fit in memory
    why: "A list keeps its items on the heap, not on the stack. The stack fills up with frames of calls that have not returned."
explain: "Each call that has not returned holds a frame. Recursion that does not stop is the usual way to push frames until there is no room."
```

What does this program print, before anything goes wrong?

```rust
fn steps_of_three(n: u32) -> u32 {
    if n == 0 {
        0
    } else {
        1 + steps_of_three(n - 3)
    }
}

fn main() {
    println!("{}", steps_of_three(9));
    println!("{}", steps_of_three(10));
}
```

```quiz
id: predict-steps-of-three
question: What happens when the program above runs?
options:
  - text: "It prints `3`, then panics with `attempt to subtract with overflow`"
    correct: true
  - text: "It prints `3` and `4`"
    why: "10 goes 7, 4, 1, and then `1 - 3`. The step of 3 jumps over 0, and a `u32` cannot go below it."
  - text: "It prints `3`, then overflows the stack"
    why: "With a `u32`, the subtraction panics as soon as it would go below 0, long before the stack fills."
explain: "9 lands on 0 after three steps; 10 jumps over it. With an `i32` it would go on below 0 until the stack overflowed."
```

What does this program print, before anything goes wrong?

```rust
fn halvings(n: u32) -> u32 {
    if n == 1 {
        0
    } else {
        1 + halvings(n / 2)
    }
}

fn main() {
    println!("{}", halvings(8));
    println!("{}", halvings(0));
}
```

```quiz
id: predict-halvings-of-zero
question: What happens when the program above runs?
options:
  - text: "It prints `3`, then overflows the stack"
    correct: true
  - text: "It prints `3` and `0`"
    why: "0 is not 1, so `halvings(0)` calls `halvings(0 / 2)`, which is `halvings(0)` again, for ever."
  - text: "rustc warns `function cannot return without recursing`, and it does not build"
    why: "There is a way through that returns, the `n == 1` arm, so there is no warning, and a warning would not stop the build anyway."
explain: "8 goes 4, 2, 1: three halvings. For 0 the step stops moving. A base case of `n <= 1` fixes both."
```

```quiz
id: release-build-fix
question: "A recursive function overflows the stack with `cargo run` but works with `cargo run --release`. Is it fixed?"
options:
  - text: "No: the release build happened to turn it into a loop, which nothing promises"
    correct: true
  - text: "Yes: release builds have no stack limit"
    why: "Release builds have the same stack. The optimizer removed the deep recursion this time."
  - text: "Yes: debug builds are only for finding mistakes"
    why: "Tests and `cargo run` build without optimizing. A program that only works when optimized is still wrong."
explain: "If the input can be deep, write the loop yourself."
```

```quiz
id: which-gets-a-warning
question: Which of these mistakes does rustc warn about before the program runs?
options:
  - text: "A function with no base case, such as `fn tins(rows: i64) -> i64 { rows + tins(rows - 1) }`"
    correct: true
  - text: "A base case the step can jump over, such as `dancers == 0` with a step of 2"
    why: "The function can return, through the base case, so the compiler has nothing to warn about. Which inputs reach it is up to you."
  - text: A right recursion on a list of a million items
    why: "The depth depends on the list, which the compiler does not know. Nothing is wrong with the code itself."
explain: "`function cannot return without recursing` appears only when every way through the function calls it again."
```

## Practice

**Prepare the sandbox for this task** makes the project `rocket` and the libraries `tournament` and `step_log` in
`~/lab/recursion`, if they are not there yet.

```task
id: rocket-base-case
title: Give the countdown a base case
goal: |
  `~/lab/recursion/rocket` counts down to a launch, but `countdown` has no base case: rustc warns `function cannot return without recursing`, and the program prints `0...` and then panics with `attempt to subtract with overflow`. Give `countdown` a base case, keeping the recursion and with no loop, so that the program prints `3...`, `2...` and `1...` on their own lines, then `Liftoff!`, with no warnings.
hints:
  - "`main` prints `Liftoff!` once `countdown(3)` has returned, so `countdown(0)` should print nothing and make no call."
  - "Wrap the two lines of the body in `if seconds > 0 { ... }`, so a call with 0 seconds does nothing."
folder: /home/learner/lab/recursion/rocket
setup: |
  @include shared/wrong.sh
checks:
  - name: The countdown stops at 1 and the rocket lifts off
    run: sy-run /home/learner/lab/recursion/rocket
    expect: |-
      3...
      2...
      1...
      Liftoff!
  - name: countdown calls itself, and there is no loop
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/rocket/src/main.rs countdown
      loops /home/learner/lab/recursion/rocket/src/main.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/rocket
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/rocket
  cat > src/main.rs <<'RS'
  fn countdown(seconds: u32) {
      if seconds > 0 {
          println!("{seconds}...");
          countdown(seconds - 1);
      }
  }

  fn main() {
      countdown(3);
      println!("Liftoff!");
  }
  RS
  cargo run
```

```task
id: tournament-of-nobody
title: A tournament of nobody
goal: |
  `~/lab/recursion/tournament` is a library whose `rounds(players)` says how many rounds a knockout tournament needs: 16 players need 4 rounds, and 5 players need 3, since an odd player out sits a round out and goes on. It is right for every number of players from 1 up, but the checks also ask for 0 players, which should need no rounds, and `rounds(0)` overflows the stack: the test run stops with `error: test failed`. Find why the calls never reach the base case from 0, and fix it, keeping the recursion.
hints:
  - "Trace `rounds(0)` by hand: 0 is not 1, so it calls `rounds((0 + 1) / 2)`. What is `(0 + 1) / 2` in whole numbers?"
  - "The step stops moving at 0. Make the base case a range that holds both 0 and 1: `players <= 1`."
folder: /home/learner/lab/recursion/tournament
setup: |
  @include shared/wrong.sh
checks:
  - name: A tournament of 0 players needs 0 rounds, without overflowing the stack
    run: |
      sy-test /home/learner/lab/recursion/tournament <<'RS'
      use tournament::rounds;
      #[test]
      fn nobody() {
          assert_eq!(rounds(0), 0);
      }
      RS
    expect: ok
  - name: Tournaments of 1 to 1000 players need the right number of rounds
    run: |
      sy-test /home/learner/lab/recursion/tournament <<'RS'
      use tournament::rounds;
      #[test]
      fn some_players() {
          assert_eq!(rounds(1), 0);
          assert_eq!(rounds(2), 1);
          assert_eq!(rounds(5), 3);
          assert_eq!(rounds(16), 4);
          assert_eq!(rounds(17), 5);
          assert_eq!(rounds(1000), 10);
      }
      RS
    expect: ok
  - name: rounds still calls itself, and there is no loop
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/tournament/src/lib.rs rounds
      loops /home/learner/lab/recursion/tournament/src/lib.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/tournament
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/tournament
  cat > src/lib.rs <<'RS'
  /// How many rounds a knockout tournament of this many players needs. Each round pairs the players
  /// up and the winners go on; with an odd number, one player sits the round out and goes on too. A
  /// tournament of 1 player, or of none, needs no rounds.
  pub fn rounds(players: u32) -> u32 {
      if players <= 1 {
          0
      } else {
          1 + rounds((players + 1) / 2)
      }
  }
  RS
```

```task
id: step-log-too-deep
title: Two years of steps
goal: |
  `~/lab/recursion/step_log` is a library whose `total_steps(readings)` adds up a fitness band's step readings by calling itself on the rest of the list. It is right, but a log of two years holds more than a million readings, and on a log that long it overflows the stack: the checks run it in a test thread, whose stack is 2 MB. Rewrite it so that it adds up a list of any length: `total_steps(&[120, 0, 45])` is 165, the empty log is 0, and a million readings of 3 steps are 3000000.
hints:
  - "A loop needs only one frame however long the list is: start a total at 0 and add each reading."
  - "`for reading in readings { total += reading; }` works on the borrowed slice; `readings.iter().sum()` does the same in one line."
folder: /home/learner/lab/recursion/step_log
setup: |
  @include shared/wrong.sh
checks:
  - name: Short logs and a log of a million readings add up, without overflowing the stack
    run: |
      sy-test /home/learner/lab/recursion/step_log <<'RS'
      use step_log::total_steps;
      #[test]
      fn short_and_long() {
          assert_eq!(total_steps(&[]), 0);
          assert_eq!(total_steps(&[120, 0, 45]), 165);
          let two_years = vec![3; 1_000_000];
          assert_eq!(total_steps(&two_years), 3_000_000);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/step_log
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/step_log
  cat > src/lib.rs <<'RS'
  /// The steps in a log of readings, added up. A fitness band writes one reading a minute, so a log
  /// of two years holds more than a million of them.
  pub fn total_steps(readings: &[u64]) -> u64 {
      let mut total = 0;
      for reading in readings {
          total += reading;
      }
      total
  }
  RS
```

```mistakes
- **No base case.** rustc warns `function cannot return without recursing`, at the function's first line, with the
  `recursive call site` marked. With a `u32` parameter the program panics with `attempt to subtract with overflow`;
  with a signed type it overflows the stack. Add the base case.
- **A base case the step jumps over.** No warning, and `thread 'main' has overflowed its stack` only for some inputs:
  odd dancers, 0 halvings. Trace the smallest inputs and the ones next to the base case by hand.
- **Calling itself before checking the base case.** The call runs for every input, base case or not, and rustc warns
  `function cannot return without recursing`. Put the recursive call inside the arm that needs it.
- **Looking for a backtrace.** A stack overflow aborts, and prints none even with `RUST_BACKTRACE=1`. Use the warnings,
  the three questions and a printed `depth` instead.
- **Trusting a release build.** `cargo run --release` may turn the recursion into a loop and hide the overflow. The
  tests and `cargo run` do not, and nothing promises the next release build will.
```

## Words from this lesson

- **stack overflow**: running out of room on the call stack, usually from recursion that does not stop; Rust aborts
  the program.
- **thread**: one line of work running in a program; `main` runs in the main thread, which gets 8 MB of stack here.
- **abort**: to stop a program at once, without the tidying and the backtrace a panic gives.
- **core dumped**: the shell's note that the system was asked to save the stopped program's memory for a debugger.
- **release build**: the faster build `cargo run --release` makes, in which the compiler may rewrite your code.
