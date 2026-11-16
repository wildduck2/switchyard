---
id: the-call-stack
title: The call stack
summary: When one function calls another, the computer has to remember where to come back to and what every unfinished call was holding. It keeps a stack of frames, one per call. Learn to draw that stack step by step, and see Rust print the real one.
minutes: 35
objectives:
  - Explain what a stack frame holds and why the computer needs one for every unfinished call
  - Draw the call stack of a program at any line, with the values each frame holds
  - Say what happens to a call's variables when it returns, and why only the return value survives
  - Find the functions on the stack in a backtrace that Rust prints
sources:
  - title: The Rust Programming Language, The Stack and the Heap
    url: https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html#the-stack-and-the-heap
  - title: The Rust Programming Language, Unrecoverable Errors with panic!
    url: https://doc.rust-lang.org/book/ch09-01-unrecoverable-errors-with-panic.html
  - title: The standard library, std::backtrace
    url: https://doc.rust-lang.org/std/backtrace/index.html
resources:
  - title: Wikipedia, Call stack
    url: https://en.wikipedia.org/wiki/Call_stack
    kind: article
    note: What a stack frame holds on a real machine, with a drawing of frames in memory.
  - title: Python Tutor
    url: https://pythontutor.com/
    kind: tool
    note: Runs a short program a line at a time in the browser and draws each frame as it is pushed and popped; it takes Python, Java, C and JavaScript, not Rust, but the stack works the same way.
---

## Keeping your place

A lasagne recipe says "make the white sauce (page 12)". You keep a finger in the lasagne page and turn to page 12,
which says "first make a roux (page 30)". Now you keep a second finger in page 12 and turn to page 30. When the roux
is done, you go back to page 12, finish the sauce, then go back to the lasagne and carry on from the step you left.
You always go back to the most recent page you left, and each page remembers its own progress: how much milk you have
added to the sauce has nothing to do with how many layers the lasagne has.

A program that calls functions has the same problem, and the computer solves it the same way, with a pile of
bookmarks called the call stack.

## The idea: a stack of frames

When a call starts, the computer makes a **stack frame**, or **frame** for short, for it: a small record that holds

- the call's parameters, with the values the call handed in,
- the call's own variables, as they are made,
- where to go back to when the call is done: the place in the caller where it is waiting.

The frames are kept in a **stack**. A stack is a pile where you only ever add to the top or take from the top, like a
pile of plates. Adding a frame to the top is called **pushing** it, and taking the top one off is called **popping**
it. Each call is one push and, when it returns, one pop:

- When a function is called, a frame for that call is pushed. The function on top is the one running.
- Every frame below it belongs to a call that is waiting for the call above it to finish.
- When the function returns, its frame is popped, its return value is handed to the frame below, and that call carries
  on from where it was waiting.

The last frame pushed is always the first one popped. That is why a program always comes back from calls in the
reverse order it made them, as the receipt did in the first lesson of this module. The whole pile is the
**call stack**. When `main` starts, its frame is the only one; when `main` returns, the stack is empty and the
program ends.

## Watching the stack grow and shrink

Make this lesson's project:

```console runnable
$ cd /home/learner/lab/functions
$ cargo new cafe
    Creating binary (application) `cafe` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd cafe
```

This café program works out a bill for 2 coffees at 3 each and 3 cakes at 4 each. Each function prints a line when it
starts and when it returns, indented by how deep it is, so the output shows the stack:

```rust
fn main() {
    println!("main starts");
    let bill = order_total(2, 3);
    println!("main gets {}", bill);
}

fn order_total(coffees: u32, cakes: u32) -> u32 {
    println!("  order_total starts: coffees = {coffees}, cakes = {cakes}");
    let drinks = price_of(coffees, 3);
    let food = price_of(cakes, 4);
    println!("  order_total returns {}", drinks + food);
    drinks + food
}

fn price_of(count: u32, each: u32) -> u32 {
    println!("    price_of starts: count = {count}, each = {each}");
    println!("    price_of returns {}", count * each);
    count * each
}
```

```console runnable
$ cargo run
   Compiling cafe v0.1.0 (/home/learner/lab/functions/cafe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/cafe`
main starts
  order_total starts: coffees = 2, cakes = 3
    price_of starts: count = 2, each = 3
    price_of returns 6
    price_of starts: count = 3, each = 4
    price_of returns 12
  order_total returns 18
main gets 18
```

Here is the stack at each step, with the top of the stack drawn at the top. A variable that has not been made yet is
not in its frame:

```text
  1. main starts                   2. main calls order_total(2, 3)  3. that calls price_of(2, 3)

                                                                    +---------------------------+
                                                                    | price_of  <- running      |
                                                                    |   count 2, each 3         |
                                   +---------------------------+    +---------------------------+
                                   | order_total               |    | order_total               |
                                   |   coffees 2, cakes 3      |    |   coffees 2, cakes 3      |
  +---------------------------+    +---------------------------+    +---------------------------+
  | main                      |    | main                      |    | main                      |
  +---------------------------+    +---------------------------+    +---------------------------+

  4. price_of returns 6            5. it calls price_of(3, 4)       6. price_of returns 12

                                   +---------------------------+
                                   | price_of  <- running      |
                                   |   count 3, each 4         |
  +---------------------------+    +---------------------------+    +---------------------------+
  | order_total               |    | order_total               |    | order_total               |
  |   coffees 2, cakes 3      |    |   coffees 2, cakes 3      |    |   coffees 2, cakes 3      |
  |   drinks 6                |    |   drinks 6                |    |   drinks 6, food 12       |
  +---------------------------+    +---------------------------+    +---------------------------+
  | main                      |    | main                      |    | main                      |
  +---------------------------+    +---------------------------+    +---------------------------+

  7. order_total returns 18

  +---------------------------+
  | main                      |
  |   bill 18                 |
  +---------------------------+
```

- In step 3, three calls have started and not finished, so there are three frames. `main` is waiting on line 3 for
  `order_total`, and `order_total` is waiting on line 9 for `price_of`.
- In step 4, `price_of` returns 6. Its frame is popped, with `count` and `each` in it, and the 6 becomes `drinks` in
  the frame of `order_total`.
- In step 5, the second call of `price_of` gets a brand new frame, with `count` 3 and `each` 4. Nothing of the first
  call is left: each call has its own frame, and so its own variables.
- In step 7, `order_total` returns 18 and its frame is popped. `drinks` and `food` are gone, and only the 18 reaches
  `main`, as `bill`.

This is the scope rule from the last lesson seen from the machine's side: a function's variables live in its frame, so
they exist from the call until the return, and no other call can reach them.

## A call's variables are gone when it returns

`main` cannot ask for `drinks` after `order_total` has returned, because the frame that held it no longer exists. The
compiler knows this before the program runs, and says it in the words of scope:

```rust
fn main() {
    let bill = order_total(2, 3);
    println!("main gets {}", bill);
    println!("The drinks were {}", drinks);
}

fn order_total(coffees: u32, cakes: u32) -> u32 {
    let drinks = price_of(coffees, 3);
    let food = price_of(cakes, 4);
    drinks + food
}

fn price_of(count: u32, each: u32) -> u32 {
    count * each
}
```

```console runnable
$ cargo build
   Compiling cafe v0.1.0 (/home/learner/lab/functions/cafe)
error[E0425]: cannot find value `drinks` in this scope
 --> src/main.rs:4:36
  |
4 |     println!("The drinks were {}", drinks);
  |                                    ^^^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `cafe` (bin "cafe") due to 1 previous error
```

The only thing that crosses from a returning call back to its caller is the return value. If `main` needs the price of
the drinks, a function has to return it.

## The real stack, printed by Rust

You do not have to take the drawing on trust: Rust can print the stack. When a program hits a problem it cannot carry
on from, it panics: it stops at once and prints why. In [[expressions-and-operators]] you saw one way to cause a
panic, a number too big for its type. Change the café to `u8`, whose largest value is 255, and order 100 cakes, so that
100 times 4 does not fit:

```rust
fn main() {
    println!("main starts");
    let bill = order_total(2, 100);
    println!("main gets {}", bill);
}

fn order_total(coffees: u8, cakes: u8) -> u8 {
    let drinks = price_of(coffees, 3);
    let food = price_of(cakes, 4);
    drinks + food
}

fn price_of(count: u8, each: u8) -> u8 {
    count * each
}
```

Run it with `RUST_BACKTRACE=1` in front of the command. That is an **environment variable**, a named setting the
terminal hands to the program it starts; this one asks Rust to print the stack when it panics. A list of the frames on
the stack is called a **backtrace**:

```console runnable
$ RUST_BACKTRACE=1 cargo run
   Compiling cafe v0.1.0 (/home/learner/lab/functions/cafe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/cafe`
main starts

thread 'main' (67725) panicked at src/main.rs:14:5:
attempt to multiply with overflow
stack backtrace:
   0: __rustc::rust_begin_unwind
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
   1: core::panicking::panic_fmt
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:80:14
   2: core::panicking::panic_const::panic_const_mul_overflow
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:175:17
   3: cafe::price_of
             at ./src/main.rs:14:5
   4: cafe::order_total
             at ./src/main.rs:9:16
   5: cafe::main
             at ./src/main.rs:3:16
   6: <fn() as core::ops::function::FnOnce<()>>::call_once
             at /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/function.rs:250:5
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
```

The number in parentheses after `thread 'main'` changes from run to run. The backtrace lists the stack from the top
down:

- Frames 3, 4 and 5 are yours, the same three as in step 5 of the drawing. `cafe::price_of` is on top, stopped at
  line 14, `count * each`. Below it, `cafe::order_total` is waiting at line 9, column 16, the second call of
  `price_of`, the one for the cakes. At the bottom, `cafe::main` is waiting at line 3, its call of `order_total`.
  `cafe::` in front of each name is the name of the program.
- Frames 0 to 2 are Rust's own code, which `price_of` called to stop the program, and frame 6 is the Rust code that
  called `main` in the first place.

[[errors-and-debugging]] reads backtraces in full and shows the stack in a debugger while the program runs. For now,
a backtrace tells you two things at a glance: which function stopped, and the chain of calls that led to it.

## How deep can it go

Every frame takes some memory, and the stack has a limit, a few megabytes on most machines. Ordinary programs use only
a little of it, because their frames are popped as fast as they are pushed. [[recursion]] shows a way to push frames
without end, and what happens when the stack runs out.

## Check yourself

```rust
fn main() {
    println!("start");
    wash(2);
    println!("end");
}

fn wash(plates: u32) {
    for plate in 1..=plates {
        println!("wash plate {}", plate);
        dry(plate);
    }
}

fn dry(plate: u32) {
    println!("dry plate {}", plate);
}
```

```quiz
id: predict-wash-and-dry
question: What does the program above print?
options:
  - text: "`start`, `wash plate 1`, `dry plate 1`, `wash plate 2`, `dry plate 2`, `end`"
    correct: true
  - text: "`start`, `wash plate 1`, `wash plate 2`, `dry plate 1`, `dry plate 2`, `end`"
    why: "Each call of `dry` runs to the end before the loop in `wash` goes on to its next turn."
  - text: "`start`, `end`, `wash plate 1`, `dry plate 1`, `wash plate 2`, `dry plate 2`"
    why: "`main` waits for `wash` to return before it prints `end`."
explain: "A caller waits while its call runs. `wash` waits for each `dry`, and `main` waits for `wash`."
```

```command
id: stack-at-the-second-price
question: "In the café program, the line `price_of returns 12` is printed. Which functions have a frame on the stack at that moment? Type their names from the top of the stack down, separated by spaces."
accept: [price_of order_total main]
pattern: '^price_of,? order_total,? main$'
placeholder: top first, then the rest
```

```command
id: frames-at-the-deepest
question: "What is the largest number of frames the café program ever has on its stack at once? Type the number."
accept: ["3"]
pattern: '^3$'
placeholder: a number
```

```rust
fn main() {
    let n = 1;
    let a = step(n);
    let b = step(a);
    println!("{} {} {}", n, a, b);
}

fn step(n: u32) -> u32 {
    let n = n * 10;
    n + 1
}
```

```quiz
id: predict-fresh-frames
question: What does the program above print?
options:
  - text: "`1 11 111`"
    correct: true
  - text: "`10 11 111`"
    why: "The `let n = n * 10;` in `step` makes a variable in the frame of `step`. `main`'s `n` stays 1."
  - text: "`1 11 21`"
    why: "The second call gets `a`, which is 11, as its `n`: 11 times 10 is 110, plus 1 is 111."
explain: "Each call of `step` gets its own frame with its own `n`: the first holds 1 then 10, the second 11 then 110."
```

```quiz
id: what-a-return-keeps
question: "`order_total` has the local variables `drinks` and `food`, and returns `drinks + food`. What is left of its frame after it returns?"
options:
  - text: Nothing; only the return value, 18, is handed to the caller
    correct: true
  - text: "`drinks` and `food` stay, so `main` can use them later"
    why: The frame is popped when the call returns, and the variables in it go with it.
  - text: "The frame stays on the stack until `main` returns"
    why: "Frames come off as soon as their call returns. If they stayed, a program that calls a function in a loop would run out of stack."
explain: "Popping a frame removes its parameters and variables. The caller gets the return value and nothing else."
```

```mistakes
- **Using a variable of a call that has returned.** `main` printing `drinks` from `order_total` is `E0425`, "cannot
  find value `drinks` in this scope": that frame is gone. Return what the caller needs.
- **Expecting the caller to go on while the call runs.** The caller always waits. If a line seems to print too early or
  too late, draw the stack and follow the calls one at a time.
- **Thinking two calls of the same function share their variables.** Each call has a fresh frame. A second call of
  `price_of` starts with nothing from the first, which is why a function cannot count how many times it was called in
  a local variable.
- **Reading a backtrace from the bottom.** The function that stopped is near the top. Skip Rust's own frames, those not
  named after your program, and the first one with your program's name, here `cafe::price_of`, is where it stopped. Its
  message, "attempt to multiply with overflow", says why.
```

## Practice

**Prepare the sandbox for this task** makes the project `tea` in `~/lab/functions`, if it is not there yet.

```task
id: make-the-tea
title: Make the tea
goal: |
  `~/lab/functions/tea` has four functions, and each prints a line when it runs, indented by how deep it is on the stack. Right now `make_tea` calls nothing, and `boil_water` and `brew` are never called. Add calls so that `make_tea` boils the water, then brews for 4 minutes, between its two lines, and the program prints exactly this, with no warnings:

  ```text
  main: I want tea
    make_tea: start
      boil_water: the kettle is on
      brew: steep for 4 minutes
    make_tea: done
  main: tea is ready
  ```
hints:
  - "The lines of `boil_water` and `brew` appear between `make_tea: start` and `make_tea: done`, so the calls go in the body of `make_tea`, between its two `println!` lines."
  - "`brew` has a parameter, so its call needs an argument: `brew(4);`."
folder: /home/learner/lab/functions/tea
setup: |
  @include shared/stack.sh
checks:
  - name: The program prints the calls in stack order
    run: sy-run /home/learner/lab/functions/tea
    expect: |-
      main: I want tea
        make_tea: start
          boil_water: the kettle is on
          brew: steep for 4 minutes
        make_tea: done
      main: tea is ready
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/tea
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/tea
  cat > src/main.rs <<'RS'
  fn main() {
      println!("main: I want tea");
      make_tea();
      println!("main: tea is ready");
  }

  fn make_tea() {
      println!("  make_tea: start");
      boil_water();
      brew(4);
      println!("  make_tea: done");
  }

  fn boil_water() {
      println!("    boil_water: the kettle is on");
  }

  fn brew(minutes: u32) {
      println!("    brew: steep for {minutes} minutes");
  }
  RS
  cargo run
```

## Words from this lesson

- **stack frame**, or **frame**: the record for one call that has started and not finished: its parameters, its
  variables and where to go back to.
- **stack**: a pile you add to and take from only at the top, so the last thing in is the first out.
- **push**: put a frame on top of the stack, when a call starts.
- **pop**: take the top frame off the stack, when its call returns.
- **call stack**: the stack of frames of every call in progress; the top one is running and the rest are waiting.
- **environment variable**: a named setting the terminal hands to a program it starts, such as `RUST_BACKTRACE=1`.
- **backtrace**: a list of the frames on the call stack, top first, that Rust prints when a program panics.
