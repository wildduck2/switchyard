---
id: when-a-number-does-not-fit
title: When a number does not fit
summary: Every integer type has a smallest and a largest value. See what Rust does when a result goes past them, in a debug build and a release build, and choose what should happen instead.
minutes: 30
objectives:
  - Say what overflow is, and find the range of an integer type with `MIN` and `MAX`
  - Say what Rust does about overflow when it compiles the program, in a debug build and in a release build
  - Prevent overflow with a bigger type, or choose what happens with `saturating_` and `wrapping_` methods
sources:
  - title: The Rust Programming Language, Integer Overflow
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#integer-overflow
  - title: The Rust Reference, Overflow
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#overflow
  - title: Primitive type u8
    url: https://doc.rust-lang.org/std/primitive.u8.html
resources:
  - title: The Cargo Book, overflow-checks
    url: https://doc.rust-lang.org/cargo/reference/profiles.html#overflow-checks
    kind: reference
    note: The setting that keeps the overflow checks on in a release build, for programs where a wrong number is worse than a stop.
  - title: The Rust Programming Language, Integer Types
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#integer-types
    kind: book
    note: The table of every integer type, its size and the range of values it holds.
---

A car's odometer with six digits counts up to 999999, and one more kilometre turns it back to 000000. The car has not gone back in time: the counter ran out of room. In 2014 the music video Gangnam Style became the first on YouTube to be watched more than 2,147,483,647 times, the largest number an `i32` can hold, and YouTube had to move its view counter to a bigger type. Numbers in a program have a fixed amount of room too, and you need to know what happens when they run out of it.

## Every integer type has a range

As you saw in [[values-and-types]], an integer type stores its number in a fixed number of binary digits, so it can only hold numbers in a certain **range**, from its smallest to its largest value. Each type has its limits as **constants**, written after the type's name and `::`: `u8::MIN` and `u8::MAX`. Make a project for this lesson and print a few:

```console runnable
$ cd ~/lab/expressions-and-operators
$ cargo new overflow
    Creating binary (application) `overflow` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd overflow
```

```rust
fn main() {
    println!("u8:  {} to {}", u8::MIN, u8::MAX);
    println!("i8:  {} to {}", i8::MIN, i8::MAX);
    println!("u32: {} to {}", u32::MIN, u32::MAX);
    println!("i32: {} to {}", i32::MIN, i32::MAX);
    println!("i64: {} to {}", i64::MIN, i64::MAX);
}
```

```console runnable
$ cargo run -q
u8:  0 to 255
i8:  -128 to 127
u32: 0 to 4294967295
i32: -2147483648 to 2147483647
i64: -9223372036854775808 to 9223372036854775807
```

A `u` type is **unsigned**: it has no minus sign, so it starts at 0. An `i` type is **signed**: it can be negative, and pays for that with a largest value about half as big, so an `i8` stops at 127 where a `u8` goes on to 255. The number is how many binary digits it uses: a `u8` has 8 and holds 256 different values, 0 to 255. An `i32`, the type Rust picks for a whole number when nothing says otherwise, goes up to about 2.1 billion. [[how-computers-store-data]] shows how the digits make these numbers.

When a result is too big for its type, or too small, the calculation **overflows**:

```text
a u8 has room for the 256 values from 0 to 255

0   1   2   ...   253   254   255 | 256   257   258   259   260
|------------- fits ------------| | no room: these overflow

250 + 10 is 260, and 260 does not fit
```

## What Rust does about it

Many languages let an overflow happen quietly and give you a wrong number. Rust tries to tell you, in one of three ways, depending on when it can see the problem.

**1. While compiling, when rustc can see the numbers.** Here both numbers are right there in the code:

```rust
fn main() {
    let visitors: u8 = 250;
    let tomorrow = visitors + 10;
    println!("visitors tomorrow: {tomorrow}");
}
```

```console runnable
$ cargo run
   Compiling overflow v0.1.0 (/home/learner/lab/expressions-and-operators/overflow)
error: this arithmetic operation will overflow
 --> src/main.rs:3:20
  |
3 |     let tomorrow = visitors + 10;
  |                    ^^^^^^^^^^^^^ attempt to compute `250_u8 + 10_u8`, which would overflow
  |
  = note: `#[deny(arithmetic_overflow)]` on by default

error: could not compile `overflow` (bin "overflow") due to 1 previous error
```

rustc worked out `250_u8 + 10_u8` itself, saw that it does not fit, and refused to build a program that would go wrong every time. The same happens with a number written in the code that is too big for its type, such as `let big = 3_000_000_000;`, which does not fit in an `i32`.

**2. While running, in a debug build.** When rustc cannot be sure while compiling, the check happens when the program runs. Make `visitors` a variable that changes:

```rust
fn main() {
    let mut visitors: u8 = 250;
    println!("visitors: {visitors}");
    visitors += 10;
    println!("visitors: {visitors}");
}
```

```console runnable
$ cargo run
   Compiling overflow v0.1.0 (/home/learner/lab/expressions-and-operators/overflow)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/overflow`
visitors: 250

thread 'main' (53806) panicked at src/main.rs:4:5:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The program built, printed the first line, and panicked at line 4, the `visitors += 10`, with `attempt to add with overflow`. Look at Cargo's `Finished` line: `dev` profile. `cargo run` makes a **debug build**, the kind you use while you write and test a program. A debug build includes a check on every `+`, `-` and `*`, and stops the program the moment a result does not fit. A stop with a message that names the line is far easier to fix than a wrong number found weeks later.

**3. While running, in a release build.** When a program is finished, you build it for the people who will use it with `--release`. A **release build** is optimized: the compiler spends longer making it run fast, and it leaves the overflow checks out.

```console runnable
$ cargo run --release
   Compiling overflow v0.1.0 (/home/learner/lab/expressions-and-operators/overflow)
    Finished `release` profile [optimized] target(s) in 0.03s
     Running `target/release/overflow`
visitors: 250
visitors: 4
```

No panic, and a wrong answer: 250 + 10 gave 4. The number **wrapped around**, like the odometer: after 255 a `u8` starts again at 0, so 256 is 0, 257 is 1, and 260 is 4. The program goes on as if nothing happened, with 4 visitors instead of 260. That is why the checks in a debug build matter: test your programs with plain `cargo run`, and the overflow shows up as a panic before anyone else runs the program.

```figure expressions-and-operators-u8-wraps
After 255 a u8 has nowhere to go: a debug build stops there with a panic, and a release build carries on from 0, so 250 + 10 lands on 4.
```

## Going below zero

An unsigned type has no negative numbers, so taking away more than it holds overflows too. A booking system has 3 free seats and someone books 5:

```rust
fn main() {
    let mut seats: u32 = 3;
    println!("free seats: {seats}");
    seats -= 5;
    println!("free seats: {seats}");
}
```

```console runnable
$ cargo run
   Compiling overflow v0.1.0 (/home/learner/lab/expressions-and-operators/overflow)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/overflow`
free seats: 3

thread 'main' (55539) panicked at src/main.rs:4:5:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`attempt to subtract with overflow`: 3 - 5 is -2, and a `u32` cannot hold -2. The panic is right: a booking system that sells seats it does not have is broken, and the program should not carry on.

## Making it fit, or choosing what happens

When a number does not fit, decide what should happen instead. There are three good answers.

**Use a bigger type**, when the number really can be that big. The seconds in a century do not fit in an `i32`:

```rust
fn main() {
    // the seconds in a century, leaving out leap days
    let century = 100 * 365 * 24 * 60 * 60;
    println!("seconds in a century: {century}");
}
```

```console runnable
$ cargo run
   Compiling overflow v0.1.0 (/home/learner/lab/expressions-and-operators/overflow)
error: this arithmetic operation will overflow
 --> src/main.rs:3:19
  |
3 |     let century = 100 * 365 * 24 * 60 * 60;
  |                   ^^^^^^^^^^^^^^^^^^^^^^^^ attempt to compute `52560000_i32 * 60_i32`, which would overflow
  |
  = note: `#[deny(arithmetic_overflow)]` on by default

error: could not compile `overflow` (bin "overflow") due to 1 previous error
```

Nothing said what type `century` is, so Rust used `i32`, and the last `* 60` went past its 2,147,483,647. Give it a type with room, `let century: i64 = 100 * 365 * 24 * 60 * 60;`, and every number in the calculation becomes an `i64`:

```console runnable
$ cargo run -q
seconds in a century: 3153600000
```

**Stop at the edge**, when going past it makes no sense. A volume knob at the top stays at the top. The method `saturating_add` adds, but stops at the type's largest value instead of overflowing, and `saturating_sub` stops at the smallest. **Saturating** means "filled up to the limit".

**Go round on purpose**, when wrapping is what you want. `wrapping_add` adds and wraps around, as a release build would, but on purpose and in every build.

```rust
fn main() {
    let volume: u8 = 240;
    println!("{}", volume.saturating_add(30));
    println!("{}", volume.wrapping_add(30));

    let seats: u32 = 3;
    println!("{}", seats.saturating_sub(5));
}
```

```console runnable
$ cargo run -q
255
14
0
```

240 + 30 is 270. `saturating_add` stops at 255, a `u8`'s largest value. `wrapping_add` goes round: 270 - 256 is 14. And `saturating_sub` stops 3 - 5 at 0, the smallest a `u32` can be. Rust has a fourth family, `checked_add` and friends, which tells you whether the result fit; it needs a type you will meet in [[enums-and-options]].

## Thinking like an attacker

Overflow is not only a source of wrong answers. Programs have been broken into through it: someone gives a program a number so large that a calculation wraps around to a small one, a price becomes tiny, or a size check passes when it should not. Thinking about security starts with a question you can ask of every calculation: **what is the largest and the smallest value that could ever reach this line?** If the answer does not fit the type, pick a bigger type or decide with a `saturating_` or `checked_` method what happens. A project can also keep the overflow checks on in release builds; the Cargo Book link in the resources shows the setting.

## Predict the output

```rust
fn main() {
    let level: u8 = 200;
    println!("{}", level.saturating_add(100));
}
```

```quiz
id: predict-saturating
question: What does this program print?
options:
  - text: "255"
    correct: true
  - text: "300"
    why: A `u8` cannot hold 300; its largest value is 255.
  - text: "44"
    why: "That is what `wrapping_add` gives. `saturating_add` stops at the top instead."
explain: "200 + 100 is 300, past the top of a `u8`, so `saturating_add` gives 255, the largest a `u8` can hold."
```

```rust
fn main() {
    let level: u8 = 200;
    println!("{}", level.wrapping_add(100));
}
```

```quiz
id: predict-wrapping
question: What does this program print?
options:
  - text: "44"
    correct: true
  - text: "255"
    why: "That is `saturating_add`. `wrapping_add` goes past 255 and starts again from 0."
  - text: It panics with attempt to add with overflow
    why: "`wrapping_add` asks for wrapping, so it never panics, in any build."
explain: "300 goes round once past 255: 300 - 256 is 44."
```

```rust
fn main() {
    let mut tickets: u32 = 2;
    println!("tickets: {tickets}");
    tickets -= 3;
    println!("tickets: {tickets}");
}
```

```quiz
id: predict-subtract-panic
question: What does `cargo run` show for this program?
options:
  - text: "`tickets: 2`, then a panic: attempt to subtract with overflow"
    correct: true
  - text: "`tickets: 2` and `tickets: -1`"
    why: "A `u32` is unsigned: it cannot hold -1."
  - text: "`tickets: 2` and `tickets: 4294967295`"
    why: "That is what wrapping would give, in a release build. `cargo run` makes a debug build, which checks."
  - text: It does not build
    why: "rustc does not catch every overflow while compiling. This one builds, and the check happens while the program runs."
explain: The first line prints, then the debug build's check stops the program at the subtraction.
```

```rust
fn main() {
    let mut count: u8 = 255;
    println!("{count}");
    count += 1;
    println!("{count}");
}
```

```quiz
id: predict-release-wrap
question: What does this program print with `cargo run -q --release`?
options:
  - text: "255, then 0"
    correct: true
  - text: "255, then 256"
    why: "A `u8` cannot hold 256."
  - text: "255, then a panic: attempt to add with overflow"
    why: That is the debug build. A release build leaves the overflow checks out.
explain: "In a release build, the `u8` wraps around: one past 255 is 0."
```

```quiz
id: predict-big-literal
question: "What happens with `let big = 3_000_000_000;` and then `println!(\"{big}\");`?"
options:
  - text: "It does not build: error: literal out of range for `i32`"
    correct: true
  - text: It prints 3000000000
    why: "With no type written, a whole number is an `i32`, whose largest value is 2147483647."
  - text: It builds and panics when it runs
    why: rustc sees the number in the code while compiling, so it never gets that far.
explain: "rustc's note says the literal does not fit into `i32`, and its help suggests `u32`, which goes up to 4294967295."
```

## Practice

```task
id: a-bigger-type
title: Room for a year of milliseconds
goal: |
  `~/lab/expressions-and-operators/trial_length` should print how many milliseconds a 365-day trial lasts, but it does not build. Change the type of `trial` so that the program prints `milliseconds in 365 days: 31536000000`, with no warnings. Keep the multiplication `365 * 24 * 60 * 60 * 1000` as it is.
hints:
  - "Read rustc's error: which calculation would overflow, and for which type?"
  - "31536000000 is past an `i32`'s 2147483647, and past a `u32`'s 4294967295 too. Try a type with 64 binary digits."
folder: /home/learner/lab/expressions-and-operators/trial_length
setup: |
  @include shared/overflow.sh
checks:
  - name: The program prints 31536000000 milliseconds
    run: sy-run /home/learner/lab/expressions-and-operators/trial_length
    expect: "milliseconds in 365 days: 31536000000"
  - name: trial still gets its value from the multiplication
    run: grep -c -F '= 365 * 24 * 60 * 60 * 1000;' /home/learner/lab/expressions-and-operators/trial_length/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/trial_length
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/trial_length
  cat > src/main.rs <<'RS'
  fn main() {
      // a 365-day trial, counted in milliseconds
      let trial: i64 = 365 * 24 * 60 * 60 * 1000;
      println!("milliseconds in 365 days: {trial}");
  }
  RS
  cargo run
```

```task
id: stop-at-empty
title: A battery that stops at empty
goal: |
  `~/lab/expressions-and-operators/battery` has a drone's battery at 20 percent and a flight that uses 35. It panics with `attempt to subtract with overflow`. A battery cannot go below empty, so make the charge stop at 0: change the subtraction so that the program prints `charge: 20` and then `charge: 0`, with no warnings. Keep the 20, the 35 and the `u8`: the check also starts the battery at 50 and expects `charge: 50` and `charge: 15`.
hints:
  - "There is a method that subtracts and stops at the smallest value the type can hold."
  - "`charge = charge.saturating_sub(35);`"
folder: /home/learner/lab/expressions-and-operators/battery
setup: |
  @include shared/overflow.sh
checks:
  - name: The program prints charge 20, then charge 0
    run: sy-run /home/learner/lab/expressions-and-operators/battery
    expect: |-
      charge: 20
      charge: 0
  - name: Starting at 50, it prints charge 50, then charge 15
    run: |
      p=/home/learner/lab/expressions-and-operators/battery
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-battery
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let mut charge: u8 = 20;/let mut charge: u8 = 50;/' $d/src/main.rs
      sy-run $d
    expect: |-
      charge: 50
      charge: 15
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/battery
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/battery
  cat > src/main.rs <<'RS'
  fn main() {
      // a drone's battery charge in percent; it can never go below 0
      let mut charge: u8 = 20;
      println!("charge: {charge}");

      // the next flight uses 35 percent
      charge = charge.saturating_sub(35);
      println!("charge: {charge}");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Forgetting the default type.** `let century = 100 * 365 * 24 * 60 * 60;` is an `i32`, and stops with `error: this arithmetic operation will overflow`. Write the type you need: `let century: i64 = ...`.
- **A number in the code that is too big.** `let big = 3_000_000_000;` stops with ``error: literal out of range for `i32` ``, and the help names a type it fits in.
- **Taking away more than an unsigned number holds.** `seats -= 5` with 3 seats panics with `attempt to subtract with overflow`. Use a signed type if the number really can be negative, or `saturating_sub` if it should stop at 0.
- **Trusting a release build to catch it.** `cargo run --release` printed `visitors: 4` for 250 + 10, with no message at all. Test with a debug build, plain `cargo run`.
- **Picking a type by habit.** A `u8` is fine for a percentage and wrong for a population. Before you choose a type, ask how large and how small the value could ever be.
```

## Words from this lesson

- **range**: all the values a type can hold, from its smallest to its largest.
- **constant**: a fixed value with a name, such as `u8::MAX`.
- **unsigned** and **signed**: integer types without a minus sign (`u8`, `u32`) and with one (`i8`, `i32`).
- **overflow**: when the result of a calculation does not fit in its type.
- **debug build**: what `cargo run` makes, with checks that stop the program on overflow.
- **release build**: what `cargo run --release` makes, faster and without the overflow checks.
- **wrap around**: to start again from the other end of the range, as an odometer goes from 999999 to 000000.
- **saturating**: stopping at the edge of the range instead of going past it.
