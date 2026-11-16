---
id: scope
title: Where a name lives
summary: Every name in a program can be used only in part of it, its scope. Learn where a variable's scope starts and ends, why one function cannot see another's variables, and which names every function can see, then fix the errors you get when a name is used outside its scope.
minutes: 35
objectives:
  - Say where a variable's scope starts and ends, in a block, an `if` and a loop
  - Explain why a function cannot use the variables of the function that called it, and pass them in as parameters
  - Tell a new variable in an inner block from a change to the outer one
  - Use a constant for a fixed value that every function needs
sources:
  - title: Rust by Example, Scope and Shadowing
    url: https://doc.rust-lang.org/rust-by-example/variable_bindings/scope.html
  - title: The Rust Reference, Scopes
    url: https://doc.rust-lang.org/reference/names/scopes.html
  - title: The Rust Programming Language, Variables and Mutability
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html
  - title: The rustc error index, E0425
    url: https://doc.rust-lang.org/error_codes/E0425.html
resources:
  - title: The Rust Reference, Constant items
    url: https://doc.rust-lang.org/reference/items/constant-items.html
    kind: reference
    note: What a `const` may hold and why it can be used from anywhere in the file.
  - title: Wikipedia, Scope (computer science)
    url: https://en.wikipedia.org/wiki/Scope_(computer_science)
    kind: article
    note: How scope works across languages, with the words other languages' books use for it.
---

## A note that only makes sense in its room

A note on the fridge at home that says "milk is low" is about the fridge it is stuck to. Nobody at the office reads it
and goes to check the office fridge. A program has the same need. A large one has thousands of names, and if every
name could be used from everywhere, two functions that both keep a `total` would change each other's totals, and you
could never understand a function without reading the whole program. So every name belongs to a part of the program,
and can be used only there.

## The idea: scope

You have met the word already: the part of a program where a name can be used is called its **scope**. For a
variable, the rule is short:

- Its scope starts at the `let` that makes it.
- It ends at the `}` that closes the block the `let` is in.
- Inside, it can be used, including inside any block nested in that block. Outside, it does not exist.

Picture each block as a box. Code inside a box can see the names in its own box and in every box around it, but not
into boxes inside it, and not into boxes beside it:

```text
  fn main() {                          +-- main's body --------------------------+
      let outside = 12;                |  outside                                |
      {                                |  +-- the inner block -----------------+ |
          let heating = 20 - outside;  |  |  heating    can see: outside too   | |
          ...                          |  +------------------------------------+ |
      }                                |  heating is gone; outside is still here |
      ...                              |                                         |
  }                                    +-----------------------------------------+
```

Looking out works. Looking in does not.

## A block keeps its names to itself

Make this lesson's project:

```console runnable
$ cd /home/learner/lab/functions
$ cargo new thermostat
    Creating binary (application) `thermostat` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd thermostat
```

A pair of curly brackets on their own makes a block. This program works out how much to heat a room when it is 12
degrees outside:

```rust
fn main() {
    let outside = 12;
    {
        let heating = 20 - outside;
        println!("Heat the room by {} degrees", heating);
    }
    println!("Outside it is {} degrees", outside);
}
```

```console runnable
$ cargo run
   Compiling thermostat v0.1.0 (/home/learner/lab/functions/thermostat)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/thermostat`
Heat the room by 8 degrees
Outside it is 12 degrees
```

The inner block uses `outside`, which was made outside it: looking out works. Now try to use `heating` after its
block has closed:

```rust
fn main() {
    let outside = 12;
    {
        let heating = 20 - outside;
        println!("Heat the room by {} degrees", heating);
    }
    println!("We heated by {} degrees", heating);
}
```

```console runnable
$ cargo build
   Compiling thermostat v0.1.0 (/home/learner/lab/functions/thermostat)
error[E0425]: cannot find value `heating` in this scope
 --> src/main.rs:7:41
  |
7 |     println!("We heated by {} degrees", heating);
  |                                         ^^^^^^^
  |
help: the binding `heating` is available in a different scope in the same function
 --> src/main.rs:4:13
  |
4 |         let heating = 20 - outside;
  |             ^^^^^^^

For more information about this error, try `rustc --explain E0425`.
error: could not compile `thermostat` (bin "thermostat") due to 1 previous error
```

- `error[E0425]`, "cannot find value `heating` in this scope": at line 7, column 41, there is no `heating`. "In this
  scope" means "at this point in the program".
- The help finds the `let` on line 4. A **binding** is rustc's word for a name given to a value with `let`; it was
  made "in a different scope", the inner block, which ended on line 6.

When a block ends, the variables made in it are gone, and their values with them.

## Blocks you already write

The bodies of `if`, `else`, `while`, `for` and `loop` are blocks too, and the same rule holds. A `let` inside an `if`
lives only until that `if`'s `}`:

```rust
fn main() {
    let reading = 31;
    if reading > 30 {
        let warning = "too hot";
    }
    println!("{}", warning);
}
```

```console runnable
$ cargo build
   Compiling thermostat v0.1.0 (/home/learner/lab/functions/thermostat)
error[E0425]: cannot find value `warning` in this scope
 --> src/main.rs:6:20
  |
6 |     println!("{}", warning);
  |                    ^^^^^^^
  |
help: the binding `warning` is available in a different scope in the same function
 --> src/main.rs:4:13
  |
4 |         let warning = "too hot";
  |             ^^^^^^^

For more information about this error, try `rustc --explain E0425`.
error: could not compile `thermostat` (bin "thermostat") due to 1 previous error
```

The fix is to make the variable outside the `if`, so that its scope is the rest of `main`. Using `if` as a value, as
in [[decisions]], does that and covers the case where the condition is false too:

```rust
let warning = if reading > 30 { "too hot" } else { "fine" };
```

A loop's variable belongs to the loop's body. `hour` here exists only during each turn of the `for`:

```rust
fn main() {
    for hour in 1..=3 {
        println!("Reading at hour {}", hour);
    }
    println!("Last hour: {}", hour);
}
```

```console runnable
$ cargo build
   Compiling thermostat v0.1.0 (/home/learner/lab/functions/thermostat)
error[E0425]: cannot find value `hour` in this scope
 --> src/main.rs:5:31
  |
5 |     println!("Last hour: {}", hour);
  |                               ^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `thermostat` (bin "thermostat") due to 1 previous error
```

A scope also starts at the `let`, not at the top of the block. `println!("{}", room);` on the line before
`let room = 17;` is the same error, "not found in this scope", because `room` does not exist yet.

## A new variable in a block, or a change to the outer one

In [[variables-and-state]] you reused a name with a second `let`. That is shadowing: the second `let` makes a new
variable that hides the old one, so the name means the new one. Inside a block, the new variable is gone at the `}`,
and the name means the outer variable again:

```rust
fn main() {
    let temperature = 15;
    {
        let temperature = temperature + 5;
        println!("Inside the block: {}", temperature);
    }
    println!("After the block: {}", temperature);
}
```

```console runnable
$ cargo run
   Compiling thermostat v0.1.0 (/home/learner/lab/functions/thermostat)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/thermostat`
Inside the block: 20
After the block: 15
```

Assigning is different. `total = total + rain;` inside a loop, with no `let`, changes the outer `mut` variable
itself, and the change stays after the loop. A `let` in a block makes a new name that dies with the block; an
assignment changes the one that is already there.

## Each function is its own world

A function's body is a block, but not one nested inside `main`. It cannot see `main`'s variables, even when `main` is
the function calling it:

```rust
fn main() {
    let target = 21;
    let room = 17;
    println!("Heat the room by {} degrees", degrees_to_heat(room));
    println!("The target is {} degrees", target);
}

fn degrees_to_heat(room: i32) -> i32 {
    target - room
}
```

```console runnable
$ cargo build
   Compiling thermostat v0.1.0 (/home/learner/lab/functions/thermostat)
error[E0425]: cannot find value `target` in this scope
 --> src/main.rs:9:5
  |
9 |     target - room
  |     ^^^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `thermostat` (bin "thermostat") due to 1 previous error
```

`degrees_to_heat` can see its own parameter, `room`, and nothing of `main`'s. That is the point: you can read a
function on its own and know everything it uses, because all of it is in its signature or its body. The parameters
are the only way in. Pass `target` in as a second parameter:

```rust
fn main() {
    let target = 21;
    let room = 17;
    println!("Heat the room by {} degrees", degrees_to_heat(room, target));
}

fn degrees_to_heat(room: i32, target: i32) -> i32 {
    target - room
}
```

```console runnable
$ cargo run
   Compiling thermostat v0.1.0 (/home/learner/lab/functions/thermostat)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/thermostat`
Heat the room by 4 degrees
```

There are now two variables named `room` and two named `target`: `main`'s, and the parameters of `degrees_to_heat`.
They have the same names because they mean the same thing, but they are separate variables in separate scopes. The
call copies the values from one to the other, as the last lesson showed.

## Names every function can see

Some names are not inside any function. They are written at the **top level** of the file, outside every function and
every block, and their scope is the whole file:

- **Functions.** That is why `main` can call `degrees_to_heat` at all, from anywhere in the file.
- **Constants**, made with `const` as in [[variables-and-state]]. A constant at the top of the file can be used by
  every function, which suits a fixed value the whole program shares:

```rust
const TARGET: i32 = 21;

fn main() {
    let room = 17;
    println!("Heat the room by {} degrees", degrees_to_heat(room));
    println!("The target is {} degrees", TARGET);
}

fn degrees_to_heat(room: i32) -> i32 {
    TARGET - room
}
```

```console runnable
$ cargo run
   Compiling thermostat v0.1.0 (/home/learner/lab/functions/thermostat)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/thermostat`
Heat the room by 4 degrees
The target is 21 degrees
```

A name whose scope is the whole program is called **global**, and one whose scope is a single function or block is
called **local**. Many languages also have global variables that any function can change, and they are a classic
source of bugs: when a value is wrong, any line in the program might have changed it. Rust does not let ordinary code
change a global value, so the globals you write in this course are constants and functions, and neither changes while
the program runs. A value that changes lives in a local variable and travels between functions as arguments and return
values.

## Why scope helps

- **You can read one function at a time.** Everything a function uses is in its signature, its body or the file's
  constants and functions.
- **Names do not collide.** Two functions can each have a `total` or a `count`, and neither can touch the other's.
- **Values do not outlive their use.** When a scope ends, its variables are gone and the memory that held them is free
  for other things. [[memory-and-ownership]] shows what that means for bigger values.
- **Fewer places to look for a bug.** A variable that lives for three lines can only have been changed on those three
  lines.

## Check yourself

```rust
fn main() {
    let count = 3;
    show(10);
    println!("main: {}", count);
}

fn show(count: u32) {
    println!("show: {}", count);
}
```

```quiz
id: predict-same-name
question: What does the program above print?
options:
  - text: "`show: 10`, then `main: 3`"
    correct: true
  - text: "`show: 3`, then `main: 3`"
    why: "`show` cannot see `main`'s `count`. Its own parameter `count` is the argument, 10."
  - text: "`show: 10`, then `main: 10`"
    why: "The parameter is a separate variable. Giving it 10 does not change `main`'s `count`."
  - text: It does not build, because two variables are named `count`
    why: They are in different scopes, one in each function, so the names do not clash.
explain: Each function has its own `count`. The same name in two scopes is two different variables.
```

```rust
fn main() {
    let mut level = 1;
    {
        let level = level + 10;
        println!("{}", level);
    }
    level = level + 1;
    println!("{}", level);
}
```

```quiz
id: predict-shadow-in-block
question: What does the program above print?
options:
  - text: "`11`, then `2`"
    correct: true
  - text: "`11`, then `12`"
    why: "The `let` in the block made a new `level` that ended at the `}`. After it, `level` is the outer one, still 1."
  - text: "`11`, then `11`"
    why: "After the block, `level` means the outer variable again, which is 1, and the assignment makes it 2."
explain: "A `let` in a block shadows the outer variable only until the block's `}`."
```

```rust
fn main() {
    let mut total = 0;
    for day in 1..=3 {
        let rain = day * 2;
        total = total + rain;
    }
    println!("{}", total);
}
```

```quiz
id: predict-assign-in-loop
question: What does the program above print?
options:
  - text: "12"
    correct: true
  - text: "0"
    why: "`total = total + rain;` has no `let`, so it changes the outer `total` itself, and the change stays."
  - text: "6"
    why: "`rain` is 2, 4 and 6 on the three turns, and `total` adds up all three."
  - text: It does not build, because `rain` is used outside its scope
    why: "`rain` is only used inside the loop's body, where it was made. That is within its scope."
explain: "`rain` is new on each turn and gone at the end of it, but `total` lives in `main`'s body, and every turn adds to it."
```

```quiz
id: which-names-visible
question: "A file has `const RATE: u32 = 15;` at the top, then `fn main()` with `let hours = 40;` in it, then `fn pay(days: u32) -> u32`. Which names can the body of `pay` use?"
options:
  - text: "`RATE`"
    correct: true
    why: A constant at the top level of the file is in scope in every function.
  - text: "`days`"
    correct: true
    why: A function's parameters are in scope in its whole body.
  - text: "`main`"
    correct: true
    why: Functions are at the top level of the file too, so any function can name any other.
  - text: "`hours`"
    why: "`hours` is local to `main`. To use its value, `main` has to pass it to `pay` as an argument."
explain: "Top-level names, the constants and functions, are in scope everywhere in the file; a function's own names are its parameters and the variables in its body."
```

```mistakes
- **Using a variable after its block has ended.** `E0425`, "cannot find value `heating` in this scope", with
  "help: the binding `heating` is available in a different scope in the same function". Make the variable in the
  outer block instead, often with `if` as a value.
- **Using the caller's variable in a function.** "cannot find value `target` in this scope" in the body of
  `degrees_to_heat`. Add a parameter and pass the value in the call, or, for a value that never changes, make it a
  `const` at the top of the file.
- **Using a variable before its `let`.** "cannot find value `room` in this scope": the scope starts at the `let`, so
  move the line below it.
- **Using a loop's variable after the loop.** `hour` in `for hour in 1..=3` exists only inside the loop. To remember
  the last one, make a `mut` variable before the loop and assign to it inside.
- **Expecting a `let` in a block to change the outer variable.** It makes a new one that is gone at the `}`. To change
  the outer variable, make it `mut` and assign without `let`.
```

## Practice

**Prepare the sandbox for this task** makes this lesson's projects in `~/lab/functions`, if they are not there yet:
`heatwave` and `payslip`.

```task
id: fix-the-advice
title: Advice for a hot day
goal: |
  `~/lab/functions/heatwave` gives advice for three temperatures, but it does not build: the advice is made inside the `if` and the `else`, and printed after them. Fix it so that it prints exactly this, with no warnings:

  ```text
  26 degrees: go for a walk
  30 degrees: go for a walk
  34 degrees: stay in the shade
  ```
hints:
  - "Read the error: which line uses `advice`, and where does its scope end?"
  - "Make `advice` with one `let` before the `println!`, whose value is the `if`: `let advice = if temperature > 30 { ... } else { ... };`."
folder: /home/learner/lab/functions/heatwave
setup: |
  @include shared/scope.sh
checks:
  - name: The program prints advice for 26, 30 and 34 degrees
    run: sy-run /home/learner/lab/functions/heatwave
    expect: |-
      26 degrees: go for a walk
      30 degrees: go for a walk
      34 degrees: stay in the shade
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/heatwave
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/heatwave
  cat > src/main.rs <<'RS'
  fn main() {
      for temperature in (26..=34).step_by(4) {
          let advice = if temperature > 30 {
              "stay in the shade"
          } else {
              "go for a walk"
          };
          println!("{} degrees: {}", temperature, advice);
      }
  }
  RS
  cargo run
```

```task
id: pass-the-rate
title: Pass the hourly rate in
goal: |
  `~/lab/functions/payslip` works out a week's pay, but `weekly_pay` uses `hourly_rate`, a variable of `main`, and does not build. Give `weekly_pay` a second parameter, `rate: u32`, after `hours`, use it in the body, and pass `hourly_rate` in both calls. The program must then print `Week 1: 570`, `Week 2: 600` and `Rate: 15 an hour`, each on its own line, with no warnings. The checks also call `weekly_pay(hours, rate)` with numbers of their own.
hints:
  - "The signature becomes `fn weekly_pay(hours: u32, rate: u32) -> u32`."
  - "Each call needs two arguments now, in the same order: `weekly_pay(38, hourly_rate)`."
folder: /home/learner/lab/functions/payslip
setup: |
  @include shared/scope.sh
checks:
  - name: The program prints two weeks of pay and the rate
    run: sy-run /home/learner/lab/functions/payslip
    expect: |-
      Week 1: 570
      Week 2: 600
      Rate: 15 an hour
  - name: weekly_pay multiplies the hours it is given by the rate it is given
    run: |
      @include shared/probe.sh
      probe /home/learner/lab/functions/payslip <<'RS'
      #[test]
      fn other_rates() { assert_eq!(weekly_pay(10, 12), 120); assert_eq!(weekly_pay(40, 20), 800); assert_eq!(weekly_pay(0, 15), 0); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/payslip
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/payslip
  cat > src/main.rs <<'RS'
  fn main() {
      let hourly_rate = 15;
      println!("Week 1: {}", weekly_pay(38, hourly_rate));
      println!("Week 2: {}", weekly_pay(40, hourly_rate));
      println!("Rate: {} an hour", hourly_rate);
  }

  /// What a week of work pays, at the hourly rate.
  fn weekly_pay(hours: u32, rate: u32) -> u32 {
      hours * rate
  }
  RS
  cargo run
```

## Words from this lesson

- **scope**: the part of a program where a name can be used; for a variable, from its `let` to the `}` of its block.
- **binding**: rustc's word for a name given to a value, such as the variable a `let` makes.
- **local**: a name whose scope is one function or block, such as a variable or a parameter.
- **global**: a name whose scope is the whole program, such as a function or a `const` at the top of the file.
- **top level**: the outside of a file, outside every function, where functions and constants are written.
