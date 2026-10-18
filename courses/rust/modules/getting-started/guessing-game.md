---
id: guessing-game
title: "Project: a guessing game"
summary: "The Book's first project, built in the sandbox one step at a time: read a guess from standard input, add the `rand` crate and follow what Cargo does with it, compare two numbers with `match`, loop until the guess is right, and skip input that is not a number. Each step is a practice task, graded by playing your game."
minutes: 60
objectives:
  - Read a line from standard input, and handle the `Result` that `read_line` returns with `expect`
  - Add a crate to `[dependencies]`, and read what `cargo build`, `Cargo.lock`, `cargo tree` and `cargo update` say about it
  - Turn text into a number with `trim` and `parse`, and compare two numbers with `cmp` and `match`
  - Repeat with `loop`, leave with `break`, and skip bad input with `continue`
sources:
  - title: The Rust Programming Language, Programming a Guessing Game
    url: https://doc.rust-lang.org/book/ch02-00-guessing-game-tutorial.html
  - title: The Cargo Book, Specifying Dependencies
    url: https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html
  - title: The Cargo Book, cargo update
    url: https://doc.rust-lang.org/cargo/commands/cargo-update.html
  - title: std, BufRead::read_line
    url: https://doc.rust-lang.org/std/io/trait.BufRead.html#method.read_line
resources:
  - title: rand 0.10.3 on docs.rs
    url: https://docs.rs/rand/0.10.3/rand/
    kind: reference
    note: The crate's documentation, with its `prelude` and the `RngExt` trait; lesson 7 builds the same pages offline with `cargo doc`.
  - title: Cargo.toml vs Cargo.lock
    url: https://doc.rust-lang.org/cargo/guide/cargo-toml-vs-cargo-lock.html
    kind: guide
    note: What each file is for, and why a program keeps its `Cargo.lock` in version control.
  - title: Semantic Versioning
    url: https://semver.org/
    kind: spec
    note: The version numbers that requirements such as `"0.10.1"` are read against.
  - title: std::cmp::Ordering
    url: https://doc.rust-lang.org/std/cmp/enum.Ordering.html
    kind: reference
    note: The enum `cmp` returns, and the methods it has.
---

## The game

The Book's second chapter starts: "Let’s jump into Rust by working through a hands-on project together!" The project is a guessing game: "The program will generate a random integer between 1 and 100. It will then prompt the player to enter a guess. After a guess is entered, the program will indicate whether the guess is too low or too high. If the guess is correct, the game will print a congratulatory message and exit."

This lesson builds it the way the Book does, one step at a time, with the sandbox's real output at each step. Each step is one of the practice tasks at the end of the lesson: when you finish a step, press its task's **Check**, which plays your game by typing guesses into it. Write the code in the Editor tab (lesson 4); each task's **Open in the editor** opens VS Code on `~/lab/guessing_game`, and the terminal is for Cargo. From the second task on, **Prepare the sandbox for this task** makes the project as the step before leaves it, if `~/lab/guessing_game` is missing, so a task can also be done on its own. It never changes a project that is there.

The game uses a dozen features at once: `let`, functions, methods, references, enums, `match`, loops. This lesson says what each does here; [[common-concepts]], [[ownership]] and [[enums-and-patterns]] cover them in full.

## A new package

```console runnable
$ cd /home/learner/lab
$ cargo new guessing_game
    Creating binary (application) `guessing_game` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd guessing_game
$ cat Cargo.toml
[package]
name = "guessing_game"
version = "0.1.0"
edition = "2024"

[dependencies]
```

`cargo new` made the same files as in lesson 3. `[dependencies]` is empty: so far the game uses only the standard library.

## Read a guess

The first version asks for a guess and prints it back. Replace `src/main.rs` with this:

```rust title="src/main.rs"
use std::io;

fn main() {
    println!("Guess the number!");

    println!("Please input your guess.");

    let mut guess = String::new();

    io::stdin()
        .read_line(&mut guess)
        .expect("Failed to read line");

    println!("You guessed: {guess}");
}
```

Line by line:

- `use std::io;` brings the `io` module of the standard library, `std`, into scope, so the code can say `io::stdin()` instead of `std::io::stdin()`. Some items need no `use`: every program starts with std's **prelude** in scope, a small set of its most used items, `String`, `Vec`, `Option` and `Result` among them.
- `let mut guess = String::new();` makes a variable named `guess`. A variable cannot change unless it is declared with `mut`, and this one must: `read_line` writes into it. `String::new()` calls `new`, an **associated function** of the `String` type (the `::` says so), which returns a new, empty `String`, std's growable UTF-8 text.
- `io::stdin()` returns a `Stdin`, a handle to the program's standard input, and `.read_line(&mut guess)` reads one line from it. In the Book's words, "The full job of `read_line` is to take whatever the user types into standard input and append that into a string (without overwriting its contents)". `&mut guess` is a **mutable reference** to `guess`: it lets `read_line` change the string without taking it over. [[ownership]] covers references.
- `.expect("Failed to read line")` deals with failure. Reading can fail, so `read_line` returns a `Result`, which is either `Ok`, holding the number of bytes read, or `Err`, holding the error. `expect` returns what is in an `Ok`, and stops the program with its message on an `Err`.
- `println!("You guessed: {guess}");` prints the text with the value of `guess` in place of `{guess}`. Empty braces take the values after the text, in order: with `x` 5 and `y` 10, `println!("x = {x} and y + 2 = {}", y + 2);` prints `x = 5 and y + 2 = 12` (the Book's example).

The three method calls on `io::stdin()` are one statement over three lines; "one long line is difficult to read, so it’s best to divide it."

Run it with `cargo run`, type `6` and press Enter:

```console runnable
$ cargo run
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.31s
     Running `target/debug/guessing_game`
Guess the number!
Please input your guess.
6
You guessed: 6

```

The `6` is what was typed: the terminal shows it as you type. After `You guessed: 6` comes an empty line, and it is part of the guess. Enter typed a newline at the end of the line, `read_line` keeps it, so `guess` holds `"6\n"`; `println!` then ends the line it prints with a second newline. *Turn the guess into a number* below removes it.

### Leaving out expect

A `Result` that nothing looks at is a warning. Here is the same program with `io::stdin().read_line(&mut guess);` and no `expect`:

```console runnable
$ cargo build
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
warning: unused `Result` that must be used
  --> src/main.rs:10:5
   |
10 |     io::stdin().read_line(&mut guess);
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: this `Result` may be an `Err` variant, which should be handled
   = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
   |
10 |     let _ = io::stdin().read_line(&mut guess);
   |     +++++++

warning: `guessing_game` (bin "guessing_game") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.20s
```

Read it as in lesson 5. It is a warning without a code: unused `Result` that must be used. The span covers the whole call on line 10. The first note says why it matters: the `Result` may be an `Err`, which should be handled. The second names the lint, `unused_must_use`, part of the `unused` group, on by default. The help offers `let _ =`, which ignores the value on purpose and silences the warning. The program builds anyway: warnings never stop a build. The Book: "The right way to suppress the warning is to actually write error-handling code, but in our case we just want to crash this program when a problem occurs, so we can use `expect`." [[error-handling]] is about handling errors instead of crashing.

Put the `expect` back before going on.

## Add the rand crate

"Rust doesn’t yet include random number functionality in its standard library. However, the Rust team does provide a `rand` crate with said functionality." It is a library crate: "The `rand` crate is a library crate, which contains code that is intended to be used in other programs and can’t be executed on its own." Using one takes a line in `Cargo.toml`, and "Cargo’s coordination of external crates is where Cargo really shines."

Add `rand = "0.10.1"` under `[dependencies]`:

```console runnable
$ cat Cargo.toml
[package]
name = "guessing_game"
version = "0.1.0"
edition = "2024"

[dependencies]
rand = "0.10.1"
```

That line is a **dependency**: a crate's name and a version requirement. "The specifier `0.10.1` is actually shorthand for `^0.10.1`, which means any version that is at least 0.10.1 but below 0.11.0." Crates number their versions by Semantic Versioning: a release that can break the code that uses it gets a new major number, and while the major number is 0, as here, the minor number does that job. 0.10.3 can stand in for 0.10.1; 0.11.0 might not. Keep to `0.10.1`: code written for another series of `rand` may not build, as the mistakes at the end show.

Build:

```console runnable
$ cargo build
    Updating crates.io index
     Locking 8 packages to highest Rust 1.99.0 compatible versions
      Adding cfg-if v1.0.5
      Adding chacha20 v0.10.2
      Adding cpufeatures v0.3.1
      Adding getrandom v0.4.3
      Adding libc v0.2.190
      Adding r-efi v6.0.0
      Adding rand v0.10.3
      Adding rand_core v0.10.1
   Compiling libc v0.2.190
   Compiling getrandom v0.4.3
   Compiling rand_core v0.10.1
   Compiling cfg-if v1.0.5
   Compiling chacha20 v0.10.2
   Compiling rand v0.10.3
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 2.13s
```

- `Updating crates.io index`: Cargo read crates.io's index, which lists every version of every crate and what each version depends on, for `rand` and the crates it needs.
- `Locking 8 packages to highest Rust 1.99.0 compatible versions`: Cargo picked a version of each package, the highest that meets every requirement on it and works with Rust 1.99.0 (a crate can name the oldest Rust it needs), and wrote the choice to `Cargo.lock`. One `Adding` line per package.
- `rand` is at 0.10.3: the newest 0.10 release, since `"0.10.1"` is a minimum. The other seven are what `rand` needs, and what they need: `rand_core`, the traits that random number generators implement; `chacha20`, the ChaCha algorithm behind `rand`'s standard generator; `getrandom`, which gets random bytes from the operating system to seed it; `libc`, Rust's bindings to the C library; `cfg-if`, a helper for code that differs by platform; `cpufeatures` and `r-efi`.
- No `Downloaded` lines: the sandbox's image already has these crates, saved in `~/.cargo/registry` when the image was built. Elsewhere, the first build downloads each crate, with a `Downloaded` line apiece; *Updating a crate* below shows one.
- `Compiling`: each crate once, dependencies first and several at a time, then the game. Six of the eight: `cpufeatures` is only for x86 processors and `r-efi` only for UEFI firmware, so on an Arm machine, as here, neither is compiled. On an Intel or AMD machine, `cpufeatures` is.

Build again with nothing changed, then after a change:

```console runnable
$ cargo build
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ touch src/main.rs
$ cargo build
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
```

The first build had nothing to do. `touch` gives `src/main.rs` a new modification time, which Cargo counts as a change, and only the game is compiled again. The Book: "Cargo knows it has already downloaded and compiled the dependencies, and you haven’t changed anything about them in your Cargo.toml file."

### cargo tree

`cargo tree` draws the dependencies as Cargo resolved them:

```console runnable
$ cargo tree
guessing_game v0.1.0 (/home/learner/lab/guessing_game)
└── rand v0.10.3
    ├── chacha20 v0.10.2
    │   ├── cfg-if v1.0.5
    │   └── rand_core v0.10.1
    ├── getrandom v0.4.3
    │   ├── cfg-if v1.0.5
    │   ├── libc v0.2.190
    │   └── rand_core v0.10.1
    └── rand_core v0.10.1
```

Each line is a package at its locked version, and the lines under it are what it depends on. `cfg-if` and `rand_core` appear under several packages and are built once. `cpufeatures` and `r-efi` are missing: `cargo tree` shows what this machine builds.

### Cargo.lock

```console runnable
$ cat Cargo.lock
# This file is automatically @generated by Cargo.
# It is not intended for manual editing.
version = 4

[[package]]
name = "cfg-if"
version = "1.0.5"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "4e7648175b45a9a48536d676f68d918270699102aa8dab5496df06904c914600"

…
[[package]]
name = "guessing_game"
version = "0.1.0"
dependencies = [
 "rand",
]
…
[[package]]
name = "rand"
version = "0.10.3"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "65c9fb96cbc91e3478eaae79a69fcd3f1ae4ad052e471fe6732fff548984b4af"
dependencies = [
 "chacha20",
 "getrandom",
 "rand_core",
]
…
```

`version = 4` is the format of the file. Each `[[package]]` is one package: its `name`, the `version` Cargo chose, its `source` (`registry+` and the name of the crates.io registry, which stays its name although Cargo reads the index from `index.crates.io`), a `checksum`, the SHA-256 hash that Cargo checks a download against, and its `dependencies`. The game's own entry has no `source` and no `checksum`: it is the package being built.

"When you build your project in the future, Cargo will see that the Cargo.lock file exists and will use the versions specified there rather than doing all the work of figuring out versions again. This lets you have a reproducible build automatically." For a program, keep `Cargo.lock` in version control with the code.

### Updating a crate

To see the lock file at work, move `rand` back to 0.10.1, as if the project had been made before 0.10.3 came out. `cargo update rand --precise 0.10.1` sets one package to an exact version:

```console runnable
$ grep -A1 'name = "rand"' Cargo.lock
name = "rand"
version = "0.10.3"
$ cargo update rand --precise 0.10.1
    Updating crates.io index
 Downgrading rand v0.10.3 -> v0.10.1
$ grep -A1 'name = "rand"' Cargo.lock
name = "rand"
version = "0.10.1"
$ cargo build
 Downloading crates ...
  Downloaded rand v0.10.1
   Compiling rand v0.10.1
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.93s
$ cargo update
    Updating crates.io index
     Locking 1 package to highest Rust 1.99.0 compatible version
    Updating rand v0.10.1 -> v0.10.3
$ grep -A1 'name = "rand"' Cargo.lock
name = "rand"
version = "0.10.3"
```

- `Downgrading rand v0.10.3 -> v0.10.1`: only `Cargo.lock` changed. `Cargo.toml` still says `"0.10.1"`, which both versions meet.
- `cargo build` uses the version in the lock file. The image does not have 0.10.1, so Cargo downloads it, `Downloaded rand v0.10.1`, and compiles it. Every build from now on uses 0.10.1, on any machine, until `Cargo.lock` changes.
- `cargo update` with no package named looks at all of them: it ignores the versions in `Cargo.lock`, picks the highest that `Cargo.toml` allows, and writes those: `Updating rand v0.10.1 -> v0.10.3`. It never moves to 0.11.0; that takes a new requirement in `Cargo.toml`.

`cargo update` and the download need the network.

### Building without a network

The sandbox normally reaches crates.io. When it cannot, a build that needs the index stops right after `Updating crates.io index`, with an error that starts failed to get `rand` as a dependency of package. `--offline` tells Cargo to use only what is on disk, and the image has every crate this course uses. Here is a copy of the game named `offline_game`, with no `Cargo.lock` and no `target/`, built with `--offline`:

```console runnable
$ cargo build --offline
     Locking 8 packages to highest Rust 1.99.0 compatible versions
   Compiling libc v0.2.190
   Compiling cfg-if v1.0.5
   Compiling getrandom v0.4.3
   Compiling rand_core v0.10.1
   Compiling chacha20 v0.10.2
   Compiling rand v0.10.3
   Compiling offline_game v0.1.0 (/home/learner/lab/offline_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.53s
```

Cargo locked the same eight packages from the versions it already had, and built. There are no `Adding` lines because there was no lock file to add to. The practice tasks build your game this way, so their checks work with or without the network.

## A secret number

```rust title="src/main.rs"
use std::io;

use rand::prelude::*;

fn main() {
    println!("Guess the number!");

    let secret_number = rand::rng().random_range(1..=100);

    println!("The secret number is: {secret_number}");

    println!("Please input your guess.");

    let mut guess = String::new();

    io::stdin()
        .read_line(&mut guess)
        .expect("Failed to read line");

    println!("You guessed: {guess}");
}
```

- `use rand::prelude::*;` brings in `rand`'s **prelude**, a module with the crate's most used items: `*`, a glob, brings in everything in it. One of those is the `RngExt` trait, which provides the `random_range` method. A trait's methods can be called only where the trait is in scope, which is what this line is for. [[generics-and-traits]] covers traits.
- `rand::rng()` returns a random number generator "that is local to the current thread of execution and is seeded by the operating system".
- `.random_range(1..=100)` returns a random number from the range `1..=100`, which includes both ends. `1..100` would stop at 99.
- The second `println!` prints the secret, which helps while testing. The last step removes it.

Run it twice:

```console runnable
$ cargo run
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.17s
     Running `target/debug/guessing_game`
Guess the number!
The secret number is: 96
Please input your guess.
4
You guessed: 4

$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
     Running `target/debug/guessing_game`
Guess the number!
The secret number is: 10
Please input your guess.
5
You guessed: 5

```

A different secret each time, 96 and then 10. The second run has no `Compiling` line, since nothing had changed. The empty line after the guess is still there.

## Compare the guess

```rust title="src/main.rs"
use std::cmp::Ordering;
use std::io;

use rand::prelude::*;

fn main() {
    println!("Guess the number!");

    let secret_number = rand::rng().random_range(1..=100);

    println!("The secret number is: {secret_number}");

    println!("Please input your guess.");

    let mut guess = String::new();

    io::stdin()
        .read_line(&mut guess)
        .expect("Failed to read line");

    println!("You guessed: {guess}");

    match guess.cmp(&secret_number) {
        Ordering::Less => println!("Too small!"),
        Ordering::Greater => println!("Too big!"),
        Ordering::Equal => println!("You win!"),
    }
}
```

- `use std::cmp::Ordering;` brings in `Ordering`, an **enum**: a type whose value is one of a fixed set of **variants**. Its three, `Less`, `Greater` and `Equal`, are "the three outcomes that are possible when you compare two values."
- `guess.cmp(&secret_number)` compares `guess` with `secret_number`, given by reference, and returns an `Ordering`.
- `match` takes that value and runs the first **arm** whose **pattern** matches it. Each arm is a pattern, `=>`, and the code to run. Say the guess is 50 and the secret 38: `cmp` returns `Ordering::Greater`, the first arm's pattern `Ordering::Less` does not match, the second does, and the game prints `Too big!`. A `match` has to cover every possible value, so none of the three can be left out.

It does not build yet:

```console runnable
$ cargo build
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
error[E0308]: mismatched types
    --> src/main.rs:23:21
     |
  23 |     match guess.cmp(&secret_number) {
     |                 --- ^^^^^^^^^^^^^^ expected `&String`, found `&{integer}`
     |                 |
     |                 arguments to this method are incorrect
     |
     = note: expected reference `&String`
                found reference `&{integer}`
note: method defined here
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cmp.rs:1012:8
     |
1012 |     fn cmp(&self, other: &Self) -> Ordering;
     |        ^^^

For more information about this error, try `rustc --explain E0308`.
error: could not compile `guessing_game` (bin "guessing_game") due to 1 previous error
```

- E0308, mismatched types, at line 23, column 21: `&secret_number`.
- The primary label: expected `&String`, found `&{integer}`. `guess` is a `String`, and `secret_number` is an integer whose exact type rustc has not settled yet, which it writes `{integer}`.
- The secondary label, under `cmp`: arguments to this method are incorrect.
- The note shows `cmp`'s definition, `fn cmp(&self, other: &Self) -> Ordering;`. `Self` is the type of the value `cmp` is called on, so `other` must be a reference to the same type: a `&String`, here. The line comes from std's own source in the toolchain's folder, which the sandbox has as the `rust-src` component (lesson 2). The toolchain's name has `aarch64` on an Arm machine and `x86_64` on an Intel or AMD one.

"Rust has a strong, static type system. However, it also has type inference." It will not compare text with a number, so the guess has to become a number.

## Turn the guess into a number

```rust title="src/main.rs"
use std::cmp::Ordering;
use std::io;

use rand::prelude::*;

fn main() {
    println!("Guess the number!");

    let secret_number = rand::rng().random_range(1..=100);

    println!("The secret number is: {secret_number}");

    println!("Please input your guess.");

    let mut guess = String::new();

    io::stdin()
        .read_line(&mut guess)
        .expect("Failed to read line");

    let guess: u32 = guess.trim().parse().expect("Please type a number!");

    println!("You guessed: {guess}");

    match guess.cmp(&secret_number) {
        Ordering::Less => println!("Too small!"),
        Ordering::Greater => println!("Too big!"),
        Ordering::Equal => println!("You win!"),
    }
}
```

The new line is `let guess: u32 = guess.trim().parse().expect("Please type a number!");`:

- `let guess` makes a second variable with the same name. It **shadows** the first: the code after this line sees only the new one. "Shadowing lets us reuse the `guess` variable name rather than forcing us to create two unique variables". [[common-concepts]] covers shadowing.
- `guess.trim()`, on the old `guess`, the `String`, returns its text without the whitespace at the start and the end, the newline included.
- `.parse()` turns text into another type. Which type is not written on `parse`: it comes from `: u32`, the type given to the new `guess`, an unsigned 32-bit integer, 0 to 4294967295. Parsing can fail, so `parse` returns a `Result` too, and `expect` stops the program on an `Err`.
- `guess` is a `u32` now, and `cmp` needs the same type on both sides, so rustc infers that `secret_number` is a `u32` as well.

```console runnable
$ cargo run
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.18s
     Running `target/debug/guessing_game`
Guess the number!
The secret number is: 7
Please input your guess.
76
You guessed: 76
Too big!
$ cargo run -q
Guess the number!
The secret number is: 72
Please input your guess.
  76  
You guessed: 76
Too big!
```

The second run had spaces before and after `76`; `trim` took them off with the newline. `-q`, short for `--quiet`, hides Cargo's own lines.

Now type something that is not a `u32`:

```console runnable
$ cargo run -q
Guess the number!
The secret number is: 77
Please input your guess.
-5

thread 'main' (1837) panicked at src/main.rs:21:43:
Please type a number!: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q
Guess the number!
The secret number is: 84
Please input your guess.
abc

thread 'main' (1843) panicked at src/main.rs:21:43:
Please type a number!: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Both end in a **panic**, Rust's way of stopping a program that cannot go on:

- `thread 'main' (1837) panicked at src/main.rs:21:43:` names the thread, `main`, the only one here, with its ID, and the place: line 21, column 43, where `.expect` is called.
- `Please type a number!: ParseIntError { kind: InvalidDigit }` is `expect`'s message, then the error that was in the `Err`: `parse` met a character that cannot be part of a `u32`. A `u32` has no negative numbers, so the `-` of `-5` is such a character, and so is the `a` of `abc`.
- The note: setting the environment variable `RUST_BACKTRACE=1` adds the chain of function calls that led to the panic.
- A panic ends the program with exit status 101.

## Loop until the guess is right

```rust title="src/main.rs"
use std::cmp::Ordering;
use std::io;

use rand::prelude::*;

fn main() {
    println!("Guess the number!");

    let secret_number = rand::rng().random_range(1..=100);

    println!("The secret number is: {secret_number}");

    loop {
        println!("Please input your guess.");

        let mut guess = String::new();

        io::stdin()
            .read_line(&mut guess)
            .expect("Failed to read line");

        let guess: u32 = guess.trim().parse().expect("Please type a number!");

        println!("You guessed: {guess}");

        match guess.cmp(&secret_number) {
            Ordering::Less => println!("Too small!"),
            Ordering::Greater => println!("Too big!"),
            Ordering::Equal => println!("You win!"),
        }
    }
}
```

`loop { … }` runs its body again and again, forever. Everything from the prompt on moved into it, four spaces further in. A game:

```console runnable
$ cargo run
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.16s
     Running `target/debug/guessing_game`
Guess the number!
The secret number is: 70
Please input your guess.
50
You guessed: 50
Too small!
Please input your guess.
75
You guessed: 75
Too big!
Please input your guess.
62
You guessed: 62
Too small!
Please input your guess.
68
You guessed: 68
Too small!
Please input your guess.
71
You guessed: 71
Too big!
Please input your guess.
69
You guessed: 69
Too small!
Please input your guess.
70
You guessed: 70
You win!
Please input your guess.
quit

thread 'main' (1850) panicked at src/main.rs:22:47:
Please type a number!: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Each guess halves the range the secret can be in: 50, then 75, the middle of 51 to 100, then 62, and so on. That finds any number from 1 to 100 in at most seven guesses. After `You win!` the game asks again, because nothing ends the loop. `quit` is not a number, so `expect` panics; that, or Ctrl-C, is the only way out.

### Leave the loop with break

Change the `Equal` arm:

```console runnable
$ sed -n '/match guess/,$p' src/main.rs
        match guess.cmp(&secret_number) {
            Ordering::Less => println!("Too small!"),
            Ordering::Greater => println!("Too big!"),
            Ordering::Equal => {
                println!("You win!");
                break;
            }
        }
    }
}
```

An arm's code can be a block, `{ … }`, with several statements in it. `break` leaves the loop, and since the loop is the last thing in `main`, the program ends:

```console runnable
$ cargo run
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.17s
     Running `target/debug/guessing_game`
Guess the number!
The secret number is: 74
Please input your guess.
50
You guessed: 50
Too small!
Please input your guess.
75
You guessed: 75
Too big!
Please input your guess.
62
You guessed: 62
Too small!
Please input your guess.
68
You guessed: 68
Too small!
Please input your guess.
71
You guessed: 71
Too small!
Please input your guess.
73
You guessed: 73
Too small!
Please input your guess.
74
You guessed: 74
You win!
```

## Skip what is not a number

The final version sends `parse`'s result through a `match` instead of `expect`, and no longer prints the secret:

```rust title="src/main.rs"
use std::cmp::Ordering;
use std::io;

use rand::prelude::*;

fn main() {
    println!("Guess the number!");

    let secret_number = rand::rng().random_range(1..=100);

    loop {
        println!("Please input your guess.");

        let mut guess = String::new();

        io::stdin()
            .read_line(&mut guess)
            .expect("Failed to read line");

        let guess: u32 = match guess.trim().parse() {
            Ok(num) => num,
            Err(_) => continue,
        };

        println!("You guessed: {guess}");

        match guess.cmp(&secret_number) {
            Ordering::Less => println!("Too small!"),
            Ordering::Greater => println!("Too big!"),
            Ordering::Equal => {
                println!("You win!");
                break;
            }
        }
    }
}
```

- `match guess.trim().parse() { … }` looks at the `Result` itself.
- `Ok(num) => num`: the pattern `Ok(num)` matches an `Ok` and gives the number inside it the name `num`. The arm's value is `num`, which makes it the value of the whole `match`, and that becomes the new `guess`.
- `Err(_) => continue`: "The underscore, `_`, is a catch-all value", so this arm takes every `Err`, whatever is in it. `continue` goes straight back to the top of the loop, to the next prompt.
- Both arms have to give the `match` a `u32`. `continue` gives no value at all, since nothing after it runs, and rustc accepts that wherever a value is expected.

```console runnable
$ cargo run
   Compiling guessing_game v0.1.0 (/home/learner/lab/guessing_game)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.17s
     Running `target/debug/guessing_game`
Guess the number!
Please input your guess.
50
You guessed: 50
Too small!
Please input your guess.
foo
Please input your guess.
75
You guessed: 75
Too big!
Please input your guess.
62
You guessed: 62
Too big!
Please input your guess.
56
You guessed: 56
Too big!
Please input your guess.
53
You guessed: 53
Too big!
Please input your guess.
51
You guessed: 51
Too small!
Please input your guess.
52
You guessed: 52
You win!
```

`foo` got only a new prompt, and the game is done.

## Playing from a pipe

The game reads standard input, which does not have to be a keyboard. `seq 1 100` prints the numbers 1 to 100, one per line, and the game takes each line as a guess:

```console runnable
$ seq 1 100 | cargo run -q | tail -n 3
Please input your guess.
You guessed: 16
You win!
```

1 to 100 includes the secret, so the game always wins, after as many guesses as the secret: 16 this time. `tail -n 3` shows only the last three lines. The practice tasks check your game this way.

Input that runs out before the secret is found is another story:

```console runnable
$ printf '50\n' | cargo run -q | head -n 8
Guess the number!
Please input your guess.
You guessed: 50
Too big!
Please input your guess.
Please input your guess.
Please input your guess.
Please input your guess.

thread 'main' (2010) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/io/stdio.rs:1168:9:
failed printing to stdout: Broken pipe (os error 32)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

After `50` there is no more input, and `read_line` returns `Ok(0)`. std's documentation says what that means: "If this function returns `Ok(0)`, the stream has reached EOF." EOF is the end of the input. `guess` stays empty, `parse` fails on the empty text, `continue` asks again, and so on, forever. `head -n 8` stops reading after eight lines, so the game's next `println!` fails (failed printing to stdout: Broken pipe), and a `println!` that fails panics.

In a terminal, Ctrl-D on an empty line ends the input for one `read_line`: the game asks once more and waits again. Ctrl-C stops it.

The last practice task makes the game stop at the end of its input, using the number of bytes `read_line` returns. Finished, it does this:

```console runnable
$ printf '50\n' | cargo run -q
Guess the number!
Please input your guess.
You guessed: 50
Too big!
Please input your guess.
Bye!
$ seq 1 100 | cargo run -q | tail -n 2
You guessed: 2
You win!
```

```quiz
id: caret-range
question: "`Cargo.toml` has `rand = \"0.10.1\"`. Which version of `rand` can `cargo update` move `Cargo.lock` to?"
options:
  - text: 0.10.3
    correct: true
  - text: 0.11.0
    why: "`\"0.10.1\"` stops below 0.11.0: while the major number is 0, a new minor number can break the code that uses the crate, so moving to it takes a new requirement in `Cargo.toml`."
  - text: 0.10.0
    why: The requirement's lowest version is 0.10.1.
explain: "`\"0.10.1\"` is short for `^0.10.1`: any 0.10 release from 0.10.1 on. `cargo update` picks the highest one there is."
```

```quiz
id: blank-line
question: "Before `trim` was added, where did the empty line after `You guessed: 6` come from?"
options:
  - text: "`read_line` keeps the newline that Enter typed, so `guess` was `\"6\\n\"`, and `println!` added its own newline after it"
    correct: true
  - text: "`println!` always prints an empty line after its text"
    why: "`println!` ends its text with one newline; once `trim` is there, the empty line is gone."
  - text: "`read_line` adds an empty line to what it reads"
    why: It appends the line as it was typed, newline included, and nothing else.
explain: The newline is part of the line that was read. `trim` removes it with any spaces around the guess.
```

```quiz
id: skip-foo
question: In the final game, what happens when you type `foo`?
options:
  - text: "`parse` returns an `Err`, the `Err(_)` arm runs `continue`, and the game asks for another guess"
    correct: true
  - text: "The game panics with `ParseIntError { kind: InvalidDigit }`"
    why: That was the version with `expect`. The `match` handles the `Err` instead.
  - text: "`guess` becomes 0 and the game says `Too small!`"
    why: Nothing after `continue` runs for that line, so there is no guess to compare.
explain: "`continue` goes back to the top of the loop: the only output for `foo` is the next prompt."
```

```quiz
id: read-line-appends
question: "`io::stdin().read_line(&mut guess)` — why the `&mut`, and what is in the `Ok` it returns?"
options:
  - text: "`read_line` appends to the string without overwriting it, so it needs a mutable reference — and the `Ok` holds the number of bytes read"
    correct: true
  - text: "The `&mut` is how the string is passed by value, and the `Ok` holds the line"
    why: "A mutable reference lends the string; the line goes into the string, not into the result."
  - text: "The `&mut` lets `read_line` replace the string, and the `Ok` holds the previous contents"
    why: "It appends rather than replaces, which is why reading twice into one string gives two lines."
  - text: "The `&mut` is required by `expect`, and the `Ok` holds nothing"
    why: "`expect` is on the `Result`; the byte count is what the `Ok` carries, and the last task of the lesson uses it."
explain: "That byte count is how a program tells the end of the input: a zero means there was nothing left to read."
```

```quiz
id: shadowing-the-parse
question: "`let guess: u32 = guess.trim().parse().expect(\"Please type a number!\");` — there was already a `guess`. What happens to it, and where does `parse` learn what to produce?"
options:
  - text: "The new `guess` shadows the old one, so later code sees only the number — and `parse` takes its target type from the `: u32` annotation"
    correct: true
  - text: "The `String` is changed in place into a number, which is why no `mut` is needed"
    why: "A `String` cannot become a `u32`; this is a second variable with the same name."
  - text: "It is an error to declare `guess` twice without a block between them"
    why: "Shadowing is allowed in the same scope, and reusing the name is the reason the Book writes it this way."
  - text: "`parse` infers `u32` from the type of `secret_number`"
    why: "It is the other way round: `cmp` needs both sides to match, so the annotation here is what makes `secret_number` a `u32`."
explain: "Shadowing is why the trimmed text and the number can share one good name, instead of needing `guess` and `guess_num`."
```

```quiz
id: eof-is-ok-zero
question: "The game is fed one line from a pipe and keeps asking forever. What did `read_line` return after that line?"
options:
  - text: "`Ok(0)`: the end of the input is a successful read of nothing, so `guess` stayed empty, `parse` failed, and the loop asked again"
    correct: true
  - text: "An `Err`, which `expect` would have turned into a panic"
    why: "The end of the input is not an error; that is exactly why a naive loop does not notice it."
  - text: "`Ok(1)`, the newline, over and over"
    why: "There is nothing left to read at all — not even a newline."
  - text: "It blocked, waiting for more input"
    why: "A pipe that has been closed does not block; it reports the end at once."
explain: "The run only stops because `head` closes the output and a failing `println!` panics. A program that reads until the end checks that byte count."
```

```command
id: update-rand
question: "In the game's folder, move only `rand` in `Cargo.lock` to the highest version `Cargo.toml` allows."
accept: [cargo update rand]
pattern: '^cargo update( -p| --package)? rand$'
placeholder: cargo …
```

```mistakes Common mistakes
- **Leaving out `mut`.** With `let guess = String::new();`, `&mut guess` gives error[E0596]: cannot borrow `guess` as mutable, as it is not declared as mutable. The help shows where the `mut` goes.
- **Code for another `rand`.** Older tutorials, and older copies of the Book, use `rand::thread_rng().gen_range(1..=100)` from rand 0.8. With `rand = "0.10.1"` that gives error[E0425]: cannot find function `thread_rng` in crate `rand`. Keep `use rand::prelude::*;` and `rand::rng().random_range(1..=100)`.
- **`1..100` for 1 to 100.** That range stops at 99. `1..=100` includes 100.
- **A negative guess.** A `u32` cannot be negative, so `-5` panics with `InvalidDigit` in the version with `expect`, and is skipped in the final one.
- **Building with no network.** The first build after adding a crate reads crates.io's index; without the network it fails with failed to get `rand` as a dependency of package. `cargo build --offline` uses the crates the sandbox already has.
- **Piping in input that runs out.** At the end of its input the final game asks again forever. Give it every number up to 100, as `seq 1 100` does, or make it stop, as the last practice task does.
```

## Practice

Each task is one step of the game, and the checks play it: they type guesses into `~/lab/guessing_game` and read what it prints. A task's checks still pass after the steps that come after it.

```task
id: read-a-guess
title: Read a guess
goal: |
  Make the package `guessing_game` in `~/lab` with `cargo new`, and give it the program from *Read a guess*: it prints `Guess the number!` and `Please input your guess.`, reads a line, and prints `You guessed: ` and the line.
hints:
  - "`cargo new guessing_game` in `~/lab` makes the package; the code goes in `src/main.rs`."
  - "`echo 6 | cargo run` types 6 into the game for you."
folder: /home/learner/lab/guessing_game
checks:
  - name: The package is named guessing_game
    run: grep -c '^name = "guessing_game"$' /home/learner/lab/guessing_game/Cargo.toml
    expect: "1"
  - name: Given 6, the game greets you, asks for a guess and prints it
    run: |
      @include shared/play.sh
      { echo 6; seq 1 100; } | play | grep -v '^The secret number is: ' | head -n 3
    expect: |
      Guess the number!
      Please input your guess.
      You guessed: 6
solution: |
  cd /home/learner/lab
  cargo new guessing_game
  cd guessing_game
  cat > src/main.rs <<'RS'
  use std::io;

  fn main() {
      println!("Guess the number!");

      println!("Please input your guess.");

      let mut guess = String::new();

      io::stdin()
          .read_line(&mut guess)
          .expect("Failed to read line");

      println!("You guessed: {guess}");
  }
  RS
  echo 6 | cargo run
```

```task
id: add-rand
title: A secret number
goal: |
  In `~/lab/guessing_game`, add `rand = "0.10.1"` under `[dependencies]`, and make the game pick a secret number from 1 to 100 with `rand::rng().random_range(1..=100)` and print it, as in *A secret number*.
hints:
  - "The line goes under `[dependencies]` in `Cargo.toml`."
  - "`random_range` needs `use rand::prelude::*;` at the top of `src/main.rs`."
folder: /home/learner/lab/guessing_game
setup: |
  @include shared/game.sh
  game 1
checks:
  - name: Cargo.toml asks for rand 0.10
    run: |
      cd /home/learner/lab/guessing_game && RUSTUP_AUTO_INSTALL=0 cargo metadata --offline --no-deps --format-version 1 2>/dev/null |
        jq -r '[.packages[0].dependencies[] | select(.name == "rand") | .req] | if length == 0 then "no rand in [dependencies]" else "rand " + .[0] end'
    match: 'rand \^0\.10(\.\d+)?'
  - name: The secret number is random, from 1 to 100
    run: |
      @include shared/play.sh
      for i in 1 2 3 4 5 6; do secret; done | awk '
        {seen = seen " " $0}
        /^[0-9]+$/ && $0 >= 1 && $0 <= 100 {ok++; if (!($0 in d)) {d[$0]; n++}}
        END {print (ok == 6 && n > 1) ? "ok" : "the secret numbers of six games:" seen}'
    expect: ok
solution: |
  cd /home/learner/lab/guessing_game
  echo 'rand = "0.10.1"' >> Cargo.toml
  cat > src/main.rs <<'RS'
  use std::io;

  use rand::prelude::*;

  fn main() {
      println!("Guess the number!");

      let secret_number = rand::rng().random_range(1..=100);

      println!("The secret number is: {secret_number}");

      println!("Please input your guess.");

      let mut guess = String::new();

      io::stdin()
          .read_line(&mut guess)
          .expect("Failed to read line");

      println!("You guessed: {guess}");
  }
  RS
  echo 6 | cargo run
```

```task
id: compare-guesses
title: Compare the guess
goal: |
  Make the game turn the guess into a `u32` and compare it with the secret number, printing `Too small!`, `Too big!` or `You win!`, as in *Compare the guess* and *Turn the guess into a number*. Spaces around a guess must not matter.
hints:
  - "`guess.cmp(&secret_number)` needs both sides to be the same type: shadow `guess` with `let guess: u32 = …`."
  - "`trim` before `parse` removes the spaces and the newline."
folder: /home/learner/lab/guessing_game
setup: |
  @include shared/game.sh
  game 2
checks:
  - name: A guess of 0 is too small
    run: |
      @include shared/play.sh
      { echo 0; seq 1 100; } | play | grep -m 1 -E '^(Too small!|Too big!|You win!|build failed.*|There is no.*)$'
    expect: Too small!
  - name: A guess of 101 is too big
    run: |
      @include shared/play.sh
      { echo 101; seq 1 100; } | play | grep -m 1 -E '^(Too small!|Too big!|You win!|build failed.*|There is no.*)$'
    expect: Too big!
  - name: Spaces around a guess do not count
    run: |
      @include shared/play.sh
      { echo '  42  '; seq 1 100; } | play | grep -m 1 -E '^(You guessed: .*|build failed.*|There is no.*)$'
    expect: "You guessed: 42"
solution: |
  cd /home/learner/lab/guessing_game
  cat > src/main.rs <<'RS'
  use std::cmp::Ordering;
  use std::io;

  use rand::prelude::*;

  fn main() {
      println!("Guess the number!");

      let secret_number = rand::rng().random_range(1..=100);

      println!("The secret number is: {secret_number}");

      println!("Please input your guess.");

      let mut guess = String::new();

      io::stdin()
          .read_line(&mut guess)
          .expect("Failed to read line");

      let guess: u32 = guess.trim().parse().expect("Please type a number!");

      println!("You guessed: {guess}");

      match guess.cmp(&secret_number) {
          Ordering::Less => println!("Too small!"),
          Ordering::Greater => println!("Too big!"),
          Ordering::Equal => println!("You win!"),
      }
  }
  RS
  echo 50 | cargo run
```

```task
id: loop-until-win
title: Loop until the guess is right
goal: |
  Make the game ask again after every wrong guess, and stop after `You win!`, as in *Loop until the guess is right*.
hints:
  - "Everything from `println!(\"Please input your guess.\");` on goes inside `loop { … }`."
  - "The `Equal` arm becomes a block: `{ println!(\"You win!\"); break; }`."
folder: /home/learner/lab/guessing_game
setup: |
  @include shared/game.sh
  game 3
checks:
  - name: Typing 0 to 100 in order ends the game with You win!
    run: |
      @include shared/play.sh
      seq 0 100 | play | tail -n 1
    expect: You win!
solution: |
  cd /home/learner/lab/guessing_game
  cat > src/main.rs <<'RS'
  use std::cmp::Ordering;
  use std::io;

  use rand::prelude::*;

  fn main() {
      println!("Guess the number!");

      let secret_number = rand::rng().random_range(1..=100);

      println!("The secret number is: {secret_number}");

      loop {
          println!("Please input your guess.");

          let mut guess = String::new();

          io::stdin()
              .read_line(&mut guess)
              .expect("Failed to read line");

          let guess: u32 = guess.trim().parse().expect("Please type a number!");

          println!("You guessed: {guess}");

          match guess.cmp(&secret_number) {
              Ordering::Less => println!("Too small!"),
              Ordering::Greater => println!("Too big!"),
              Ordering::Equal => {
                  println!("You win!");
                  break;
              }
          }
      }
  }
  RS
  seq 1 100 | cargo run -q | tail -n 3
```

```task
id: skip-bad-input
title: Skip what is not a number
goal: |
  Make the game skip a guess that is not a number, instead of stopping, and stop printing the secret number, as in *Skip what is not a number*.
hints:
  - "Replace `.expect(\"Please type a number!\")` with a `match` on `guess.trim().parse()`."
  - "`Err(_) => continue` goes back to the prompt."
folder: /home/learner/lab/guessing_game
setup: |
  @include shared/game.sh
  game 4
checks:
  - name: A word, an empty line and a negative number are skipped
    run: |
      @include shared/play.sh
      { echo quit; echo; echo -5; seq 0 100; } | play | tail -n 1
    expect: You win!
  - name: The game does not print the secret number
    run: |
      @include shared/play.sh
      seq 0 100 | play | grep -c -E '^(The secret number is|build failed|There is no)'
    expect: "0"
solution: |
  cd /home/learner/lab/guessing_game
  cat > src/main.rs <<'RS'
  use std::cmp::Ordering;
  use std::io;

  use rand::prelude::*;

  fn main() {
      println!("Guess the number!");

      let secret_number = rand::rng().random_range(1..=100);

      loop {
          println!("Please input your guess.");

          let mut guess = String::new();

          io::stdin()
              .read_line(&mut guess)
              .expect("Failed to read line");

          let guess: u32 = match guess.trim().parse() {
              Ok(num) => num,
              Err(_) => continue,
          };

          println!("You guessed: {guess}");

          match guess.cmp(&secret_number) {
              Ordering::Less => println!("Too small!"),
              Ordering::Greater => println!("Too big!"),
              Ordering::Equal => {
                  println!("You win!");
                  break;
              }
          }
      }
  }
  RS
  seq 1 100 | cargo run -q | tail -n 3
```

```task
id: end-of-input
title: Stop at the end of the input
goal: |
  When its input runs out, make the game print `Bye!` and stop, instead of asking again forever. `read_line` returns the number of bytes it read, and 0 at the end of the input.
hints:
  - "Keep what `.expect(\"Failed to read line\")` returns: `let bytes = io::stdin()…`."
  - "`if bytes == 0 { … }` with a `println!` and a `break` in it, before the `parse`."
folder: /home/learner/lab/guessing_game
setup: |
  @include shared/game.sh
  game 5
checks:
  - name: At the end of the input the game prints Bye! and stops
    run: |
      @include shared/play.sh
      printf 'foo\n0\n' | play | tail -n 1
    expect: Bye!
  - name: The game still ends with You win!
    run: |
      @include shared/play.sh
      seq 0 100 | play | tail -n 1
    expect: You win!
solution: |
  cd /home/learner/lab/guessing_game
  cat > src/main.rs <<'RS'
  use std::cmp::Ordering;
  use std::io;

  use rand::prelude::*;

  fn main() {
      println!("Guess the number!");

      let secret_number = rand::rng().random_range(1..=100);

      loop {
          println!("Please input your guess.");

          let mut guess = String::new();

          let bytes = io::stdin()
              .read_line(&mut guess)
              .expect("Failed to read line");

          if bytes == 0 {
              println!("Bye!");
              break;
          }

          let guess: u32 = match guess.trim().parse() {
              Ok(num) => num,
              Err(_) => continue,
          };

          println!("You guessed: {guess}");

          match guess.cmp(&secret_number) {
              Ordering::Less => println!("Too small!"),
              Ordering::Greater => println!("Too big!"),
              Ordering::Equal => {
                  println!("You win!");
                  break;
              }
          }
      }
  }
  RS
  printf 'foo\n0\n' | cargo run -q
```
