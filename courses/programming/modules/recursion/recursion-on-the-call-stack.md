---
id: recursion-on-the-call-stack
title: Recursion on the call stack
summary: "Every call of a recursive function gets its own frame on the call stack, with its own parameters. Draw the stack as the calls go down to the base case and come back up, make a program print it sideways, see that work after the call happens in reverse order, and read the real stack in a backtrace."
minutes: 35
objectives:
  - Draw the call stack of a recursive function as it grows to the base case and shrinks back
  - Make a recursive function print its own calls, indented by how deep they are
  - Predict the order of work done before and after the recursive call
  - Find the recursive calls in a backtrace
sources:
  - title: The Rust Programming Language, The Stack and the Heap
    url: https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html#the-stack-and-the-heap
  - title: The standard library, std::backtrace
    url: https://doc.rust-lang.org/std/backtrace/index.html
resources:
  - title: Python Tutor
    url: https://pythontutor.com/
    kind: tool
    note: Draws the frames of a recursive function step by step as it runs, in Python, C or Java, the same picture as this lesson's.
  - title: Wikipedia, Call stack
    url: https://en.wikipedia.org/wiki/Call_stack
    kind: article
    note: What a frame holds on a real machine, and how recursion fills the stack with frames of one function.
---

## The same page, many fingers

In [[functions]] you followed a lasagne recipe that sent you to the white sauce page, which sent you to the roux page,
with a finger left in each page you were not done with. A recursive recipe sends you back to its own page: "a
pyramid of 4 rows: lay a row of 4, then build a pyramid of 3 rows (see this page)". You end up with several fingers in
the same page, each at the same step, each remembering a different number of rows. The computer keeps those fingers on
the call stack, and seeing them is the surest way to understand what a recursive function does.

## Every call gets its own frame

[[functions]] showed that each call gets a stack frame, a record of its parameters, its variables and where to go
back to, pushed on top of the call stack when the call starts and popped when it returns. Recursion changes nothing
about that. A recursive call is a call like any other, so it pushes a new frame, with its own copy of the parameters,
even though the frame below belongs to the same function.

Take `tins` from the first lesson, called from `main`:

```rust
fn tins(rows: u32) -> u32 {
    if rows == 0 {
        0
    } else {
        rows + tins(rows - 1)
    }
}

fn main() {
    let total = tins(3);
    println!("main gets {total}");
}
```

At the deepest moment, when `tins(0)` is running, there are four frames of `tins` on the stack, and each holds a
different `rows`:

```text
  +---------------------------+
  | tins   rows 0             |  <- running: the base case, about to return 0
  +---------------------------+
  | tins   rows 1             |  waiting in rows + tins(rows - 1), to add its 1
  +---------------------------+
  | tins   rows 2             |  waiting, to add its 2
  +---------------------------+
  | tins   rows 3             |  waiting, to add its 3
  +---------------------------+
  | main                      |  waiting in let total = tins(3)
  +---------------------------+
```

From the start to the end, the stack grows by one frame per call until the base case, then shrinks by one frame per
return. Here it is at every step, with the top of the stack at the top:

```text
  step     0       1        2        3        4        5        6        7        8

                                              tins(0)
                                     tins(1)  tins(1)  tins(1)
                            tins(2)  tins(2)  tins(2)  tins(2)  tins(2)
                   tins(3)  tins(3)  tins(3)  tins(3)  tins(3)  tins(3)  tins(3)
           main    main     main     main     main     main     main     main     main

  popped                                               tins(0)  tins(1)  tins(2)  tins(3)
  returned                                             0        1        3        6
```

- Steps 1 to 4 are the calls going down. Each one pushes a frame, and nothing has been added yet.
- Step 4 is the base case. `tins(0)` makes no call, so the stack stops growing.
- Steps 5 to 8 are the returns. `tins(0)` returns 0 and is popped; `tins(1)` carries on from where it was waiting,
  works out 1 + 0, returns 1 and is popped; `tins(2)` returns 2 + 1 = 3; `tins(3)` returns 3 + 3 = 6 to `main`.

The shrinking half, where the waiting calls finish one by one from the top, is called **unwinding** the stack. The
number of frames a function has on the stack at once is how deep the recursion goes: `tins(3)` goes 4 calls deep,
and `tins(n)` goes n + 1 deep.

## Making the program draw its stack

You do not have to take the drawing on trust. Give the function a second parameter, `depth`, that says how deep the
call is, and print each line indented by it. Make this lesson's project:

```console runnable
$ mkdir -p ~/lab/recursion
$ cd ~/lab/recursion
$ cargo new stack
    Creating binary (application) `stack` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd stack
```

And put this in `src/main.rs`:

```rust
fn tins(rows: u32, depth: usize) -> u32 {
    let indent = "  ".repeat(depth);
    println!("{indent}tins({rows}) starts");
    let answer = if rows == 0 {
        0
    } else {
        rows + tins(rows - 1, depth + 1)
    };
    println!("{indent}tins({rows}) returns {answer}");
    answer
}

fn main() {
    let total = tins(3, 0);
    println!("main gets {total}");
}
```

```console runnable
$ cargo run
   Compiling stack v0.1.0 (/home/learner/lab/recursion/stack)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/stack`
tins(3) starts
  tins(2) starts
    tins(1) starts
      tins(0) starts
      tins(0) returns 0
    tins(1) returns 1
  tins(2) returns 3
tins(3) returns 6
main gets 6
```

- `"  ".repeat(depth)`, from [[text]], is two spaces for each level: none for the first call, six for the fourth.
- `main` passes 0 for the first call, and each recursive call passes `depth + 1`, one level deeper than itself, so
  the fourth call, `tins(0)`, has `depth` 3.
- Each call prints `starts` when its frame is pushed and `returns` just before it is popped, at the same indent.
- `let answer = if ... else ...;` keeps the answer in a variable, so the function can print it before it returns it.

The output is the stack drawing turned on its side. Each `starts` line is a push and each `returns` line a pop, the
lines going right are the stack growing, and the lines coming back left are the stack unwinding. A pair of lines at
the same indent is one call, and everything between them happened while that call was waiting. This trick works on
any recursive function: when one confuses you, add a `depth` and print.

## Work on the way down and on the way back up

Where the work sits in the function, before or after the recursive call, decides when it happens. A line before the
call runs on the way down, while the stack grows. A line after the call runs on the way back up, while it unwinds,
and so in the reverse order. Climb down a ladder and back up again:

```rust
fn ladder(rung: u32) {
    if rung == 0 {
        println!("at the bottom");
    } else {
        println!("down past rung {rung}");
        ladder(rung - 1);
        println!("up past rung {rung}");
    }
}

fn main() {
    ladder(3);
}
```

```console runnable
$ cargo run
   Compiling stack v0.1.0 (/home/learner/lab/recursion/stack)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/stack`
down past rung 3
down past rung 2
down past rung 1
at the bottom
up past rung 1
up past rung 2
up past rung 3
```

`ladder(3)` prints its `down` line, then waits for `ladder(2)`, which does the same, down to `ladder(0)` at the
bottom. Only when `ladder(1)` gets back control does it print `up past rung 1`, and `ladder(3)`, the first call, is
the last to print. Each frame kept its own `rung` while it waited, which is why the numbers come back in reverse.

## The real stack, in a backtrace

Rust can print the stack too. In [[functions]] a panic with `RUST_BACKTRACE=1` printed a backtrace, the list of
frames on the stack when the program stopped. To see the stack at the deepest moment, make the base case stop the
program on purpose with `panic!` from [[errors-and-debugging]]:

```rust
fn tins(rows: u32) -> u32 {
    if rows == 0 {
        panic!("stop at the base case to see the stack");
    } else {
        rows + tins(rows - 1)
    }
}

fn main() {
    println!("{}", tins(3));
}
```

```console runnable
$ RUST_BACKTRACE=1 cargo run
   Compiling stack v0.1.0 (/home/learner/lab/recursion/stack)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/stack`

thread 'main' (763940) panicked at src/main.rs:3:9:
stop at the base case to see the stack
stack backtrace:
   0: __rustc::rust_begin_unwind
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
   1: core::panicking::panic_fmt
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:80:14
   2: stack::tins
             at ./src/main.rs:3:9
   3: stack::tins
             at ./src/main.rs:5:16
   4: stack::tins
             at ./src/main.rs:5:16
   5: stack::tins
             at ./src/main.rs:5:16
   6: stack::main
             at ./src/main.rs:10:20
   7: <fn() as core::ops::function::FnOnce<()>>::call_once
             at /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/function.rs:250:5
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
```

Read it from the top, skipping Rust's own frames 0 and 1:

- Frame 2 is `stack::tins` at line 3, the `panic!`: the call with `rows` 0, the base case. `stack::` is the program's
  name.
- Frames 3, 4 and 5 are `stack::tins` again, all waiting at line 5, column 16, the recursive call `tins(rows - 1)`.
  They are the calls with `rows` 1, 2 and 3, from the top down. A backtrace does not show the parameters, but their
  order on the stack tells you which is which.
- Frame 6 is `main`, waiting at line 10 for `tins(3)`.

Four frames of the same function, exactly as drawn above. The panic stopped the program before any of them returned,
so no addition was ever done. Take the `panic!` out again before you go on: a base case that panics was only for the
picture.

## Check yourself

What does this program print?

```rust
fn spell(n: u32) {
    if n > 0 {
        spell(n / 10);
        println!("{}", n % 10);
    }
}

fn main() {
    spell(472);
}
```

```quiz
id: predict-spell-after
question: What does the program above print?
options:
  - text: "`4`, `7`, `2`, each on its own line"
    correct: true
  - text: "`2`, `7`, `4`, each on its own line"
    why: "The `println!` comes after the recursive call, so it runs on the way back up. The last call to print is the first, `spell(472)`, with its 2."
  - text: "`472`, `47`, `4`, each on its own line"
    why: "`n % 10` is only the last digit of each `n`, and `spell(0)` prints nothing."
explain: "The calls go `spell(472)`, `spell(47)`, `spell(4)`, `spell(0)`. Unwinding, `spell(4)` prints 4, then `spell(47)` prints 7, then `spell(472)` prints 2."
```

Now the `println!` is moved before the call:

```rust
fn spell(n: u32) {
    if n > 0 {
        println!("{}", n % 10);
        spell(n / 10);
    }
}

fn main() {
    spell(472);
}
```

```quiz
id: predict-spell-before
question: What does the program above print?
options:
  - text: "`2`, `7`, `4`, each on its own line"
    correct: true
  - text: "`4`, `7`, `2`, each on its own line"
    why: "Now each call prints before it calls, on the way down, starting with `spell(472)` and its last digit, 2."
  - text: "`2`, `7`, `4`, `0`, each on its own line"
    why: "`spell(0)` is the base case: `n > 0` is false, so it prints nothing."
explain: "Moving one line from after the call to before it reverses the order: the way down meets the digits from the end of the number."
```

What does this program print?

```rust
fn echo(word: &str, times: u32) {
    if times > 0 {
        println!("{word}");
        echo(word, times - 1);
        println!("{times}");
    }
}

fn main() {
    echo("hello", 2);
}
```

```quiz
id: predict-echo
question: What does the program above print?
options:
  - text: "`hello`, `hello`, `1`, `2`"
    correct: true
  - text: "`hello`, `2`, `hello`, `1`"
    why: "Each call prints its number only after the call it made has returned, so both `hello` lines come first."
  - text: "`hello`, `hello`, `2`, `1`"
    why: "The deepest call, the one with `times` 1, finishes first, so it prints its 1 before the first call prints 2."
explain: "Going down: `echo(.., 2)` and `echo(.., 1)` each print `hello`. `echo(.., 0)` prints nothing. Coming back up: 1, then 2."
```

```command
id: tins-frames-at-the-bottom
question: "When `main` calls `tins(3)` from this lesson, how many frames of `tins` are on the stack at the moment `tins(0)` runs? Type the number."
accept: ["4"]
pattern: '^4$'
placeholder: a number
```

```quiz
id: first-to-return
question: "`main` calls `tins(3)`. Which call of `tins` returns first?"
options:
  - text: "`tins(0)`, the base case"
    correct: true
  - text: "`tins(3)`, the first call"
    why: "`tins(3)` cannot finish its addition until `tins(2)` has answered. It is the last to return."
  - text: "They all return at the same time"
    why: "Each call waits for the one it made. The returns come one by one, from the top of the stack down."
explain: "The last frame pushed is the first popped. The base case is called last, so it returns first, and the stack unwinds from there."
```

## Practice

**Prepare the sandbox for this task** makes the projects `round_trip` and `folding_trace` in `~/lab/recursion`, if
they are not there yet.

````task
id: lift-round-trip
title: Up and back down
goal: |
  `~/lab/recursion/round_trip` takes a lift from floor 1 up to the top floor, 4, but never comes back down. Add one line to `visit`, so that each call also prints `going down to floor N` with its own floor on the way back, and the program prints exactly this, with no loop and no warnings:

  ```text
  going up from floor 1
  going up from floor 2
  going up from floor 3
  top floor 4, doors open
  going down to floor 3
  going down to floor 2
  going down to floor 1
  ```
hints:
  - "A line after the recursive call runs on the way back up, in the reverse order, as in the ladder."
  - "Put `println!(\"going down to floor {floor}\");` in the `else` arm, after `visit(floor + 1, top);`."
folder: /home/learner/lab/recursion/round_trip
setup: |
  @include shared/stack.sh
checks:
  - name: The lift goes up to floor 4 and back down to floor 1
    run: sy-run /home/learner/lab/recursion/round_trip
    expect: |-
      going up from floor 1
      going up from floor 2
      going up from floor 3
      top floor 4, doors open
      going down to floor 3
      going down to floor 2
      going down to floor 1
  - name: visit calls itself, and there is no loop
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/round_trip/src/main.rs visit
      loops /home/learner/lab/recursion/round_trip/src/main.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/round_trip
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/round_trip
  cat > src/main.rs <<'RS'
  fn visit(floor: u32, top: u32) {
      if floor == top {
          println!("top floor {floor}, doors open");
      } else {
          println!("going up from floor {floor}");
          visit(floor + 1, top);
          println!("going down to floor {floor}");
      }
  }

  fn main() {
      visit(1, 4);
  }
  RS
  cargo run
````

````task
id: trace-the-folds
title: Draw the stack of the paper folds
goal: |
  `~/lab/recursion/folding_trace` has the paper-folding function from the first lesson, printing a line when each call starts and returns, but every line starts at the left edge, so you cannot see the stack. Give `layers` a second parameter, `depth`, and indent each of its lines by two spaces per level, as this lesson did with `tins`, so that the program prints exactly this, with no warnings:

  ```text
  layers(3) starts
    layers(2) starts
      layers(1) starts
        layers(0) starts
        layers(0) returns 1
      layers(1) returns 2
    layers(2) returns 4
  layers(3) returns 8
  3 folds make 8 layers
  ```
hints:
  - "The signature becomes `fn layers(folds: u32, depth: usize) -> u32`, and the first line of the body `let indent = \"  \".repeat(depth);`, with `{indent}` at the start of both `println!` texts."
  - "Every call needs the new argument: `layers(3, 0)` in `main`, and `layers(folds - 1, depth + 1)` in the recursive case."
folder: /home/learner/lab/recursion/folding_trace
setup: |
  @include shared/stack.sh
checks:
  - name: The trace is indented by how deep each call is
    run: sy-run /home/learner/lab/recursion/folding_trace
    expect: |-
      layers(3) starts
        layers(2) starts
          layers(1) starts
            layers(0) starts
            layers(0) returns 1
          layers(1) returns 2
        layers(2) returns 4
      layers(3) returns 8
      3 folds make 8 layers
  - name: layers calls itself, and there is no loop
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/folding_trace/src/main.rs layers
      loops /home/learner/lab/recursion/folding_trace/src/main.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/folding_trace
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/folding_trace
  cat > src/main.rs <<'RS'
  fn layers(folds: u32, depth: usize) -> u32 {
      let indent = "  ".repeat(depth);
      println!("{indent}layers({folds}) starts");
      let answer = if folds == 0 { 1 } else { 2 * layers(folds - 1, depth + 1) };
      println!("{indent}layers({folds}) returns {answer}");
      answer
  }

  fn main() {
      println!("3 folds make {} layers", layers(3, 0));
  }
  RS
  cargo run
````

```mistakes
- **Adding a parameter and leaving a call without it.** Give `tins` a `depth` and keep `tins(rows - 1)` in the
  recursive case, and rustc says `error[E0061]: this function takes 2 arguments but 1 argument was supplied`, with
  ``argument #2 of type `usize` is missing``. The recursive call is a call like `main`'s, and needs the new argument
  too.
- **Passing `depth` instead of `depth + 1`.** It builds and runs, but every line comes out at the same indent, because
  every call thinks it is at the first level. Each call is one level deeper than the call that made it.
- **Thinking the calls share their parameters.** Each call has its own frame, so `tins(1)` changing nothing in
  `tins(3)` is not luck. If a trace seems to need one variable that all the calls see, draw the frames, one `rows` in
  each.
- **Expecting work after the call to happen in the order of the calls.** A line after the recursive call runs as the
  stack unwinds, from the deepest call back to the first. Moving it before the call reverses the order.
```

## Words from this lesson

- **depth**: how many calls of a recursive function are on the stack at once; `tins(3)` goes 4 calls deep.
- **unwinding**: the stack shrinking as the waiting calls finish one by one, from the top down, after the base case.
- **on the way down**: while the stack grows, before the recursive call; work there runs in the order of the calls.
- **on the way back up**: while the stack unwinds, after the recursive call; work there runs in reverse order.
