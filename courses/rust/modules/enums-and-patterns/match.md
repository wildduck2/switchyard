---
id: match
title: The match expression
summary: "`match` compares a value against a list of patterns, top to bottom, and runs the code of the first one that fits. Write matches on enums, use them as expressions whose arms share one type (E0308), bind the data inside variants to names, and let the compiler prove every case is covered: E0004 names the variant or the numbers a match misses. Then finish a match with a catch-all that binds the value or with `_`, which ignores it, see why a catch-all goes last, and match on a reference to keep the value (E0382)."
minutes: 35
objectives:
  - Write a `match` on an enum, and use it as an expression whose arms all have one type
  - Bind the data inside a variant to names in a pattern, and ignore parts of it with `_`
  - Read E0004 and make a match exhaustive, for a missing variant, a missing `None` and missing numbers
  - Finish a match with a binding catch-all or `_`, put it last, and match on a reference to keep the value
sources:
  - title: The Rust Programming Language, 6.2 The match Control Flow Construct
    url: https://doc.rust-lang.org/book/ch06-02-match.html
  - title: The Rust Reference, Match expressions
    url: https://doc.rust-lang.org/reference/expressions/match-expr.html
resources:
  - title: Rust by Example, match
    url: https://doc.rust-lang.org/rust-by-example/flow_control/match.html
    kind: reference
    note: "Short examples of `match` on numbers, tuples, enums, pointers and structs."
  - title: Clippy lint single_match
    url: https://rust-lang.github.io/rust-clippy/master/index.html#single_match
    kind: reference
    note: "Why a `match` with one useful arm and `_ => ()` reads better as an `if` or `if let`."
---

## A coin-sorting machine

`match` takes a value and a list of **arms**. Each arm has a **pattern** and the code to run when the value fits it. The Book compares it to a coin-sorting machine: "each coin falls through the first hole it encounters that it fits into". The examples run in `~/lab/enums`.

```console runnable
$ cat src/main.rs
enum Coin {
    Penny,
    Nickel,
    Dime,
    Quarter,
}

fn value_in_cents(coin: Coin) -> u8 {
    match coin {
        Coin::Penny => 1,
        Coin::Nickel => 5,
        Coin::Dime => 10,
        Coin::Quarter => 25,
    }
}

fn main() {
    let purse = [
        Coin::Quarter,
        Coin::Dime,
        Coin::Penny,
        Coin::Penny,
        Coin::Nickel,
    ];
    let mut total = 0;
    for coin in purse {
        total += value_in_cents(coin) as u32;
    }
    println!("{total} cents");
}
$ cargo run -q
42 cents
```

- `match coin { … }` names the value to look at, which the Reference calls the **scrutinee**. It can be any expression; here it is the variable `coin`.
- Each arm is a pattern, `=>`, and an expression, with a comma before the next arm: `Coin::Penny => 1,`. The pattern `Coin::Penny` fits only a penny.
- The arms are tried in order, and the first that fits runs. Nothing after it is tried.
- The `match` is the last expression of `value_in_cents`, so its value is what the function returns: a `u8`, 1, 5, 10 or 25.
- `main` adds up a quarter, a dime, two pennies and a nickel: 25 + 10 + 1 + 1 + 5 is 42. `as u32` widens each `u8` so the sum cannot overflow, and the `for` loop takes each `Coin` out of the array by value.

An arm that needs more than one expression gets a block, `{ … }`, and the block's last expression is the arm's value:

```console runnable
$ cat src/main.rs
enum Coin {
    Penny,
    Nickel,
    Dime,
    Quarter,
}

fn value_in_cents(coin: Coin) -> u8 {
    match coin {
        Coin::Penny => {
            println!("Lucky penny!");
            1
        }
        Coin::Nickel => 5,
        Coin::Dime => 10,
        Coin::Quarter => 25,
    }
}

fn main() {
    for coin in [
        Coin::Penny,
        Coin::Dime,
        Coin::Penny,
        Coin::Nickel,
        Coin::Quarter,
    ] {
        println!("{}", value_in_cents(coin));
    }
}
$ cargo run -q
Lucky penny!
1
10
Lucky penny!
1
5
25
```

The penny arm prints "Lucky penny!" and then gives `1`. After a block the comma is optional, and `cargo fmt` leaves it out.

## match is an expression

A `match` has a value, so it can sit wherever a value goes: on the right of a `let`, or as an argument:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Coin {
    Penny,
    Nickel,
    Dime,
    Quarter,
}

fn main() {
    for coin in [Coin::Penny, Coin::Nickel, Coin::Dime, Coin::Quarter] {
        let name = match coin {
            Coin::Penny => "penny",
            Coin::Nickel => "nickel",
            Coin::Dime => "dime",
            Coin::Quarter => "quarter",
        };
        println!(
            "{coin:?} is called a {name}, worth {}",
            match coin {
                Coin::Penny => 1,
                Coin::Nickel => 5,
                Coin::Dime => 10,
                Coin::Quarter => 25,
            }
        );
    }
}
$ cargo run -q
Penny is called a penny, worth 1
Nickel is called a nickel, worth 5
Dime is called a dime, worth 10
Quarter is called a quarter, worth 25
```

- `let name = match coin { … };` stores the matching arm's `&str` in `name`. The `;` ends the `let`, not the match.
- The second `match` sits inside the `println!` arguments, and gives the coin's worth.
- `coin` is matched twice, and printed. A pattern that binds nothing only reads the value, so the `match` leaves `coin` as it was; `Coin` derives `Debug` alone, without `Copy`.

Since the whole `match` has one type, every arm must give that type:

```console runnable
$ cat src/main.rs
enum Coin {
    Penny,
    Quarter,
}

fn main() {
    let coin = Coin::Penny;
    let value = match coin {
        Coin::Penny => 1,
        Coin::Quarter => "twenty-five",
    };
    println!("{value}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0308]: `match` arms have incompatible types
  --> src/main.rs:10:26
   |
 8 |       let value = match coin {
   |  _________________-
 9 | |         Coin::Penny => 1,
   | |                        - this is found to be of type `{integer}`
10 | |         Coin::Quarter => "twenty-five",
   | |                          ^^^^^^^^^^^^^ expected integer, found `&str`
11 | |     };
   | |_____- `match` arms have incompatible types

For more information about this error, try `rustc --explain E0308`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html), "`match` arms have incompatible types". The first arm "is found to be of type `{integer}`", and that sets the type, so the second arm's `"twenty-five"` is "expected integer, found `&str`". The bracket on the left spans the whole `match`.

## Binding the data inside

A pattern can name the data a variant carries. In the Book's example, a quarter carries the US state on its back:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum UsState {
    Alabama,
    Alaska,
}

enum Coin {
    Penny,
    Nickel,
    Dime,
    Quarter(UsState),
}

fn value_in_cents(coin: Coin) -> u8 {
    match coin {
        Coin::Penny => 1,
        Coin::Nickel => 5,
        Coin::Dime => 10,
        Coin::Quarter(state) => {
            println!("State quarter from {state:?}!");
            25
        }
    }
}

fn main() {
    let coins = [
        Coin::Quarter(UsState::Alaska),
        Coin::Dime,
        Coin::Quarter(UsState::Alabama),
        Coin::Nickel,
        Coin::Penny,
    ];
    for coin in coins {
        println!("{}", value_in_cents(coin));
    }
}
$ cargo run -q
State quarter from Alaska!
25
10
State quarter from Alabama!
25
5
1
```

- `Coin::Quarter(UsState)` is a tuple variant holding a `UsState`.
- The pattern `Coin::Quarter(state)` fits any quarter and **binds** the state inside it to the name `state`, a new variable that exists in that arm only. For the first coin `state` is `UsState::Alaska`, for the third `UsState::Alabama`.
- A pattern without a name, `Coin::Dime`, fits a dime and binds nothing.

Patterns follow the shape of the variant, so struct and tuple variants each have their own way to bind:

```console runnable
$ cat src/main.rs
enum Message {
    Quit,
    Move { x: i32, y: i32 },
    Write(String),
    ChangeColor(u8, u8, u8),
}

fn handle(msg: Message) {
    match msg {
        Message::Quit => println!("quit"),
        Message::Move { x, y: 0 } => println!("move along the x axis to {x}"),
        Message::Move { x: across, y: down } => println!("move {across} across and {down} down"),
        Message::Write(text) => println!("write {} bytes: {text}", text.len()),
        Message::ChangeColor(0, g, 0) => println!("pure green {g}"),
        Message::ChangeColor(r, _, b) => println!("red {r}, blue {b}, green ignored"),
    }
}

fn main() {
    handle(Message::Move { x: 4, y: 0 });
    handle(Message::Move { x: 4, y: 2 });
    handle(Message::Write(String::from("hello")));
    handle(Message::ChangeColor(0, 200, 0));
    handle(Message::ChangeColor(255, 160, 0));
    handle(Message::Quit);
}
$ cargo run -q
move along the x axis to 4
move 4 across and 2 down
write 5 bytes: hello
pure green 200
red 255, blue 0, green ignored
quit
```

| Pattern | Fits | Binds |
| --- | --- | --- |
| `Message::Quit` | a `Quit` | nothing |
| `Message::Move { x, y: 0 }` | a `Move` whose `y` is 0 | `x` |
| `Message::Move { x: across, y: down }` | any `Move` | `across` and `down`, renamed from `x` and `y` |
| `Message::Write(text)` | any `Write` | `text`, the `String` |
| `Message::ChangeColor(0, g, 0)` | a `ChangeColor` with red and blue 0 | `g` |
| `Message::ChangeColor(r, _, b)` | any `ChangeColor` | `r` and `b`; `_` fits the middle value and binds nothing |

- `Move { x, y: 0 }` mixes a binding with a literal: `y: 0` fits only when `y` is 0, so `Move { x: 4, y: 0 }` takes that arm and `Move { x: 4, y: 2 }` falls through to the next. `{ x, y }` is short for `{ x: x, y: y }`, the same shorthand struct literals use.
- `Move { x: across, y: down }` binds the fields to other names.
- `_` in a pattern position fits anything and does not bind it. `ChangeColor(0, 200, 0)` takes the "pure green" arm; `ChangeColor(255, 160, 0)` does not, since its red is 255, and takes the arm that ignores green.

Patterns have more forms than these: ranges, `|`, guards and more. They have a lesson of their own later in this module.

`Option` is an enum like any other, and the Book's `plus_one` matches it:

```console runnable
$ cat src/main.rs
fn plus_one(x: Option<i32>) -> Option<i32> {
    match x {
        None => None,
        Some(i) => Some(i + 1),
    }
}

fn main() {
    let five = Some(5);
    let six = plus_one(five);
    let none = plus_one(None);
    println!("{five:?} {six:?} {none:?}");
}
$ cargo run -q
Some(5) Some(6) None
```

`plus_one(Some(5))` skips `None`, fits `Some(i)` with `i` bound to 5, and returns `Some(6)`. `plus_one(None)` fits the first arm and returns `None`. This is the general way to use an `Option`: one arm for the value, one for its absence.

## Matches are exhaustive

The arms must cover every value the scrutinee can have. Leave out `None`:

```console runnable
$ cat src/main.rs
fn plus_one(x: Option<i32>) -> Option<i32> {
    match x {
        Some(i) => Some(i + 1),
    }
}

fn main() {
    println!("{:?}", plus_one(Some(5)));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0004]: non-exhaustive patterns: `None` not covered
   --> src/main.rs:2:11
    |
  2 |     match x {
    |           ^ pattern `None` not covered
    |
note: `Option<i32>` defined here
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/option.rs:598:1
    |
598 | pub enum Option<T> {
    | ^^^^^^^^^^^^^^^^^^
...
602 |     None,
    |     ---- not covered
    = note: the matched value is of type `Option<i32>`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
    |
  3 ~         Some(i) => Some(i + 1),
  4 ~         None => todo!(),
    |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0004](https://doc.rust-lang.org/error_codes/E0004.html), "non-exhaustive patterns: `None` not covered". The note shows where `Option` is defined, in the standard library's source on the sandbox, and marks the `None` variant "not covered". The help writes the missing arm for you, `None => todo!(),`, with `todo!()` standing in for the code you have yet to decide on; it panics if it runs.

Exhaustive matching pays off when an enum grows. Add a `HalfDollar` variant, and every `match` on `Coin` that does not handle it stops building:

```console runnable
$ cat src/main.rs
#[derive(Debug, Clone, Copy)]
enum Coin {
    Penny,
    Nickel,
    Dime,
    Quarter,
    HalfDollar,
}

fn value_in_cents(coin: Coin) -> u8 {
    match coin {
        Coin::Penny => 1,
        Coin::Nickel => 5,
        Coin::Dime => 10,
        Coin::Quarter => 25,
    }
}

fn name(coin: Coin) -> &'static str {
    match coin {
        Coin::Penny => "penny",
        Coin::Nickel => "nickel",
        Coin::Dime | Coin::Quarter => "silver",
    }
}

fn main() {
    let coin = Coin::HalfDollar;
    println!("{coin:?} {} {}", value_in_cents(coin), name(coin));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0004]: non-exhaustive patterns: `Coin::HalfDollar` not covered
  --> src/main.rs:11:11
   |
11 |     match coin {
   |           ^^^^ pattern `Coin::HalfDollar` not covered
   |
note: `Coin` defined here
  --> src/main.rs:2:6
   |
 2 | enum Coin {
   |      ^^^^
...
 7 |     HalfDollar,
   |     ---------- not covered
   = note: the matched value is of type `Coin`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
15 ~         Coin::Quarter => 25,
16 ~         Coin::HalfDollar => todo!(),
   |

error[E0004]: non-exhaustive patterns: `Coin::HalfDollar` not covered
  --> src/main.rs:20:11
   |
20 |     match coin {
   |           ^^^^ pattern `Coin::HalfDollar` not covered
   |
note: `Coin` defined here
  --> src/main.rs:2:6
   |
 2 | enum Coin {
   |      ^^^^
...
 7 |     HalfDollar,
   |     ---------- not covered
   = note: the matched value is of type `Coin`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
23 ~         Coin::Dime | Coin::Quarter => "silver",
24 ~         Coin::HalfDollar => todo!(),
   |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `enums` (bin "enums") due to 2 previous errors
```

Two E0004 errors, one per `match`, each naming `Coin::HalfDollar` and showing where to add its arm. `name`'s match has `Coin::Dime | Coin::Quarter`, a pattern that fits either; the `|` form returns in the pattern syntax lesson. No `match` is missed, and no coin is silently priced by a default, which is what happens when a forgotten case falls into the last `else` of an `if`/`else if` chain.

Exhaustiveness covers every type, not only enums. An `i32` has about four billion values:

```console runnable
$ cat src/main.rs
fn describe(n: i32) -> &'static str {
    match n {
        1 => "one",
        2 => "two",
        3 => "three",
    }
}

fn main() {
    println!("{}", describe(2));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0004]: non-exhaustive patterns: `i32::MIN..=0_i32` and `4_i32..=i32::MAX` not covered
 --> src/main.rs:2:11
  |
2 |     match n {
  |           ^ patterns `i32::MIN..=0_i32` and `4_i32..=i32::MAX` not covered
  |
  = note: the matched value is of type `i32`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern, a match arm with multiple or-patterns as shown, or multiple match arms
  |
5 ~         3 => "three",
6 ~         i32::MIN..=0_i32 | 4_i32..=i32::MAX => todo!(),
  |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

The arms cover 1, 2 and 3, and the error names what is left as two ranges: `i32::MIN..=0_i32`, from the smallest `i32` up to 0, and `4_i32..=i32::MAX`, from 4 up. `..=` is an inclusive range and `_i32` a type suffix on the literal. Listing every number is not the way out; a catch-all arm is.

## Catch-all arms

An arm whose pattern is a plain name fits every value and binds it to that name. The Book's dice game gives a hat on a 3, takes it away on a 7, and moves the player on any other roll:

```console runnable
$ cat src/main.rs
fn add_fancy_hat() {
    println!("  a fancy hat");
}

fn remove_fancy_hat() {
    println!("  no more hat");
}

fn move_player(num_spaces: u8) {
    println!("  move {num_spaces} spaces");
}

fn main() {
    for dice_roll in [3, 9, 7] {
        println!("rolled {dice_roll}");
        match dice_roll {
            3 => add_fancy_hat(),
            7 => remove_fancy_hat(),
            other => move_player(other),
        }
    }
}
$ cargo run -q
rolled 3
  a fancy hat
rolled 9
  move 9 spaces
rolled 7
  no more hat
```

- `other => move_player(other)` fits any roll that the arms above did not take, and binds it to `other`, so `move_player` gets the number: 9 here.
- The name is up to you. A name in a pattern is a new variable, never a comparison with a variable of that name outside the `match`.
- The match on a `u8` is now exhaustive, with no E0004.

When the arm does not need the value, `_` fits anything and binds nothing:

```console runnable
$ cat src/main.rs
fn add_fancy_hat() {
    println!("  a fancy hat");
}

fn remove_fancy_hat() {
    println!("  no more hat");
}

fn reroll() {
    println!("  roll again");
}

fn main() {
    for dice_roll in [3, 9, 7] {
        println!("rolled {dice_roll}");
        match dice_roll {
            3 => add_fancy_hat(),
            7 => remove_fancy_hat(),
            _ => reroll(),
        }
        match dice_roll {
            3 => println!("  and a bonus"),
            _ => (),
        }
    }
}
$ cargo run -q
rolled 3
  a fancy hat
  and a bonus
rolled 9
  roll again
rolled 7
  no more hat
```

- `_ => reroll()` handles every other roll without naming it.
- `_ => ()` does nothing: `()` is the unit value, an expression with no data, so the arm compiles and has no effect. The second `match` prints "and a bonus" only for a 3.

Clippy flags that second `match`:

```console runnable
$ cargo clippy -q
warning: you seem to be trying to use `match` for an equality check. Consider using `if`
  --> src/main.rs:21:9
   |
21 | /         match dice_roll {
22 | |             3 => println!("  and a bonus"),
23 | |             _ => (),
24 | |         }
   | |_________^ help: try: `if dice_roll == 3 { println!("  and a bonus") }`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#single_match
   = note: `#[warn(clippy::single_match)]` on by default
```

clippy::single_match: a `match` with one arm that does something and `_ => ()` reads better as `if dice_roll == 3 { … }`. The next lesson's `if let` is the same idea for patterns that bind values.

## The catch-all goes last

Arms are tried from the top, and a catch-all fits everything, so arms after it can never run:

```console runnable
$ cat src/main.rs
fn main() {
    for dice_roll in [3, 9, 7] {
        let action = match dice_roll {
            other => format!("move {other}"),
            3 => String::from("fancy hat"),
            7 => String::from("no hat"),
        };
        println!("{dice_roll}: {action}");
    }
}
$ cargo run -q
warning: unreachable pattern
 --> src/main.rs:5:13
  |
4 |             other => format!("move {other}"),
  |             ----- matches any value
5 |             3 => String::from("fancy hat"),
  |             ^ no value can reach this
  |
  = note: `#[warn(unreachable_patterns)]` (part of `#[warn(unused)]`) on by default

warning: unreachable pattern
 --> src/main.rs:6:13
  |
4 |             other => format!("move {other}"),
  |             ----- matches any value
5 |             3 => String::from("fancy hat"),
6 |             7 => String::from("no hat"),
  |             ^ no value can reach this

3: move 3
9: move 9
7: move 7
```

Two "unreachable pattern" warnings, one for the `3` arm and one for the `7` arm, each pointing back at `other`, which "matches any value". The program still builds and runs, and every roll moves the player, even 3 and 7. Read the warning as an error: put the catch-all last.

## Matching without moving

A binding takes the data out of the value, and for a type that is not `Copy`, such as `String`, that is a move:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Message {
    Quit,
    Write(String),
}

fn main() {
    let msg = Message::Write(String::from("hello"));
    match msg {
        Message::Quit => println!("quit"),
        Message::Write(text) => println!("write {text}"),
    }
    println!("{msg:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0382]: borrow of partially moved value: `msg`
  --> src/main.rs:13:16
   |
11 |         Message::Write(text) => println!("write {text}"),
   |                        ---- value partially moved here
12 |     }
13 |     println!("{msg:?}");
   |                ^^^ value borrowed here after partial move
   |
   = note: partial move occurs because value has type `String`, which does not implement the `Copy` trait
help: borrow this binding in the pattern to avoid moving the value
   |
11 |         Message::Write(ref text) => println!("write {text}"),
   |                        +++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0382](https://doc.rust-lang.org/error_codes/E0382.html), "borrow of partially moved value: `msg`". `Message::Write(text)` moved the `String` out of `msg` into `text`, so `msg` is left without its data, "partially moved", and cannot be printed afterwards. Match on a reference instead, `match &msg`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Message {
    Quit,
    Write(String),
}

fn main() {
    for msg in [Message::Write(String::from("hello")), Message::Quit] {
        match &msg {
            Message::Quit => println!("quit"),
            Message::Write(text) => println!("write {text}, {} bytes", text.len()),
        }
        println!("{msg:?} is still here");
    }
}
$ cargo run -q
write hello, 5 bytes
Write("hello") is still here
quit
Quit is still here
```

- The scrutinee `&msg` is a `&Message`, and the patterns are still written as `Message::Quit` and `Message::Write(text)`. Rust fits them to the reference and makes each binding a reference too: `text` is a `&String`, which `println!` and `len` can use.
- `msg` keeps its data, and prints afterwards.

The help in the E0382 offered `ref text`, a keyword that binds by reference from inside the pattern. Matching on `&msg` is the usual way to write it; how Rust decides when bindings become references, its **binding modes**, is in the pattern syntax lesson. The methods in the last two lessons did the same thing with `match self` on a `&self`.

## Matching two values at once

The scrutinee can be a tuple, which lets one `match` look at two values together:

```console runnable
$ cat src/main.rs
fn add(a: Option<i32>, b: Option<i32>) -> Option<i32> {
    match (a, b) {
        (Some(x), Some(y)) => Some(x + y),
        _ => None,
    }
}

fn main() {
    println!("{:?}", add(Some(2), Some(3)));
    println!("{:?}", add(Some(2), None));
    println!("{:?}", add(None, None));
}
$ cargo run -q
Some(5)
None
None
```

`(a, b)` builds a tuple of the two options, and `(Some(x), Some(y))` fits only when both hold a value. Everything else, three combinations with a `None` in them, falls to `_`. This is the std docs' longhand for what `?` did in the last lesson.

## Check yourself

```quiz
id: first-arm-wins
question: "`match n { 1 => \"one\", _ => \"many\", 2 => \"two\" }` with `n` set to 2. What is the result, and what does the compiler say?"
options:
  - text: "\"many\", with an unreachable pattern warning for the `2` arm"
    correct: true
  - text: "\"two\", since it is the exact match"
    why: "Arms are tried in order. `_` fits every value and comes first, so `2` is never reached."
  - text: "It does not compile: `x` and `2` overlap"
    why: "Overlapping arms compile. The compiler warns that the `2` arm is unreachable."
explain: "The first arm that fits wins. Put specific arms first and the catch-all last."
```

```quiz
id: exhaustive-new-variant
question: "You add a variant `Coin::HalfDollar`. Which `match` on `Coin` still compiles without change?"
options:
  - text: "One that ends with `_ => 0`"
    correct: true
  - text: "One with an arm for each of the four old coins"
    why: "E0004: `Coin::HalfDollar` not covered. Every match without a catch-all must add the new arm."
  - text: "None of them; adding a variant always breaks every match"
    why: "A catch-all arm covers new variants too, which is both its convenience and its risk."
explain: "Explicit arms make the compiler find every match to update; a catch-all hides the new variant behind its default."
```

```quiz
id: bind-or-ignore
question: "Which arm both covers every `u8` and makes the value available as `n`?"
options:
  - text: "`n => …`"
    correct: true
  - text: "`_ => …`"
    why: "`_` fits every value but binds nothing, so there is no `n`."
  - text: "`_n => …`, it is the same as `_`"
    why: "`_n` is a binding with a name that starts with an underscore; it binds, and only silences the unused-variable warning. The answer that names the value `n` is `n`."
explain: "A plain name in a pattern is a catch-all that binds the value; `_` is a catch-all that does not."
```

```quiz
id: match-reference
question: "`msg` is a `Message` holding a `String`. After `match msg { Message::Write(text) => …, _ => () }`, `println!(\"{msg:?}\")` fails with E0382. Which change keeps `msg` usable?"
options:
  - text: "`match &msg`, so that `text` is a `&String`"
    correct: true
  - text: "Use `_` instead of `text` in the pattern, and print `msg` inside the arm"
    why: "`_` would not move, but the arm then cannot use the text. Matching on `&msg` keeps both."
  - text: "Add `#[derive(Copy)]` to `Message`"
    why: "A type holding a `String` cannot be `Copy`: E0204, as in the derivable traits lesson."
explain: "Matching on a reference makes the bindings references, so nothing moves out of the value."
```

```quiz
id: arm-types
question: "Why is `let v = match coin { Coin::Penny => 1, Coin::Quarter => \"25\" };` an error?"
options:
  - text: "Every arm of a `match` must have the same type, and `1` and `\"25\"` differ"
    correct: true
  - text: "A `match` cannot be assigned to a variable"
    why: "It can: `match` is an expression, and `let v = match …;` is the usual way to use one."
  - text: "The `match` is not exhaustive"
    why: "If `Coin` has only these two variants, it is. The error is E0308, about the arm types."
explain: "E0308, \"`match` arms have incompatible types\": the first arm sets the type, and the others must match it."
```

```quiz
id: exhaustive-beyond-enums
question: "A `match` on an `i32` has arms for 1, 2 and 3 and nothing else. What does the compiler say?"
options:
  - text: "E0004, naming what is left as two ranges (from the smallest `i32` up to 0, and from 4 up to the largest): exhaustiveness is about every type, not only enums"
    correct: true
  - text: "Nothing: exhaustiveness is only checked for enums, where the variants are known"
    correct: false
  - text: "A warning that the match is not exhaustive, which the program may ignore"
    correct: false
  - text: "E0004 naming every value from `i32::MIN` to `i32::MAX` that is not covered"
    correct: false
explain: "The compiler describes the gap as ranges rather than values, which is also how it will describe the gap in a match over characters or over a tuple of two numbers."
```

```command
id: explain-e0004
question: Ask the compiler to explain E0004, the error for a match that does not cover every value.
accept: [rustc --explain E0004]
pattern: '^rustc --explain E0004$'
placeholder: rustc …
```

## Practice

```task
id: pay-the-half-dollar
title: Pay the half dollar
goal: |
  `~/lab/variants/coins` added a `HalfDollar` variant to `Coin`, and `value_in_cents` no longer builds (E0004). Add an arm for it, worth 50 cents, as an explicit arm and not a `_` catch-all, so that the program prints each coin's value and the total, 91.
hints:
  - "E0004's help shows where the new arm goes and what it looks like."
  - "The arm is `Coin::HalfDollar => 50,`, after the quarter's."
  - "A `_ => 50` would compile too, and would price the next variant anyone adds at 50 without a word from the compiler."
folder: /home/learner/lab/variants/coins
setup: |
  @include shared/match.sh
checks:
  - name: cargo run prints every coin and the total
    run: sy-run /home/learner/lab/variants/coins
    expect: |
      HalfDollar 50
      Quarter 25
      Dime 10
      Nickel 5
      Penny 1
      total 91
  - name: the match has no catch-all
    run: grep -c '_ =>' /home/learner/lab/variants/coins/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/coins
    expect: ok
solution: |
  cd /home/learner/lab/variants/coins
  sed -i 's/^        Coin::Quarter => 25,$/        Coin::Quarter => 25,\n        Coin::HalfDollar => 50,/' src/main.rs
  cargo build
```

```task
id: area-of-a-shape
title: The area of a shape
goal: |
  `~/lab/variants/shapes` has a `Shape` enum with three struct variants, and its `area` method is `todo!()`, so the program panics before it prints. Write `area` as a `match self` that binds each variant's fields and computes its area: π r² for a circle, width times height for a rectangle, and half the base times the height for a triangle. The program then prints `3.14`, `6.00` and `5.00`.
hints:
  - "`match self { Shape::Circle { r } => …, … }`: the pattern names the fields it binds, with the same names as the variant's fields."
  - "`self` is a `&Shape`, so `r` is a `&f64`. Arithmetic works on it as it is: `PI * r * r`."
  - "The file already has `use std::f64::consts::PI;`, unused until `area` uses it."
folder: /home/learner/lab/variants/shapes
setup: |
  @include shared/match.sh
checks:
  - name: cargo run prints the three areas
    run: sy-run /home/learner/lab/variants/shapes
    expect: |
      3.14
      6.00
      5.00
  - name: no todo!() is left
    run: grep -c 'todo!' /home/learner/lab/variants/shapes/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/shapes
    expect: ok
solution: |
  cd /home/learner/lab/variants/shapes
  cat > src/main.rs <<'RS'
  use std::f64::consts::PI;

  enum Shape {
      Circle { r: f64 },
      Rect { w: f64, h: f64 },
      Triangle { base: f64, height: f64 },
  }

  impl Shape {
      fn area(&self) -> f64 {
          match self {
              Shape::Circle { r } => PI * r * r,
              Shape::Rect { w, h } => w * h,
              Shape::Triangle { base, height } => base * height / 2.0,
          }
      }
  }

  fn main() {
      let shapes = [
          Shape::Circle { r: 1.0 },
          Shape::Rect { w: 2.0, h: 3.0 },
          Shape::Triangle {
              base: 4.0,
              height: 2.5,
          },
      ];
      for shape in &shapes {
          println!("{:.2}", shape.area());
      }
  }
  RS
  cargo build
```

```task
id: dice-moves
title: Fix the dice moves
goal: |
  `~/lab/variants/dice` turns a dice roll into an action, but every roll prints `move`, and the build warns about unreachable patterns. Reorder the arms and change the catch-all so that it binds the roll, so that a 3 gives `fancy hat`, a 7 gives `lose hat`, and any other roll gives `move` followed by the number.
hints:
  - "The `_` arm is first, and it fits every roll, so the `3` and `7` arms never run. Move it to the end."
  - "`_` binds nothing. A name, such as `other`, fits every roll and binds it."
  - "`format!(\"move {other}\")` builds the `String` with the number in it."
folder: /home/learner/lab/variants/dice
setup: |
  @include shared/match.sh
checks:
  - name: cargo run prints the four actions
    run: sy-run /home/learner/lab/variants/dice
    expect: |
      3: fancy hat
      5: move 5
      7: lose hat
      12: move 12
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/dice
    expect: ok
solution: |
  cd /home/learner/lab/variants/dice
  cat > src/main.rs <<'RS'
  fn action(roll: u8) -> String {
      match roll {
          3 => String::from("fancy hat"),
          7 => String::from("lose hat"),
          other => format!("move {other}"),
      }
  }

  fn main() {
      for roll in [3, 5, 7, 12] {
          println!("{roll}: {}", action(roll));
      }
  }
  RS
  cargo build
```
