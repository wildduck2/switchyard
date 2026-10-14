---
id: panic
title: "Unrecoverable errors with panic!"
summary: "A panic stops a program that has found a bug in itself: it prints a message and the line it came from, unwinds the stack, dropping every value on the way, and exits with status 101. This lesson makes panics by hand, meets the ones the standard library raises, reads a backtrace down to the line that caused it, and switches a profile from unwinding to aborting."
minutes: 40
objectives:
  - Panic with `panic!` and a formatted message, and read the thread, location and exit status it reports
  - Recognize the panics the standard library raises, from indexing, `unwrap`, `expect`, arithmetic, `assert_eq!`, `unreachable!` and `todo!`
  - Read a backtrace from `RUST_BACKTRACE=1` down to the first frame in your own code, and see what a release build leaves of it
  - See unwinding drop the values of every function it leaves, and make a profile abort instead with `panic = "abort"`
sources:
  - title: The Rust Programming Language, Unrecoverable Errors with panic!
    url: https://doc.rust-lang.org/book/ch09-01-unrecoverable-errors-with-panic.html
  - title: The standard library, the panic! macro
    url: https://doc.rust-lang.org/std/macro.panic.html
  - title: The standard library, std::error
    url: https://doc.rust-lang.org/std/error/index.html
  - title: The standard library, std::backtrace
    url: https://doc.rust-lang.org/std/backtrace/index.html
  - title: The Cargo Book, Profiles
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
resources:
  - title: The Rust Reference, the track_caller attribute
    url: https://doc.rust-lang.org/reference/attributes/codegen.html#the-track_caller-attribute
    kind: reference
    note: "Why a panic in `unwrap` or in indexing reports the line that called it: the attribute that hands a function its caller's location, and how it carries through a chain of such functions."
  - title: The standard library, std::panic::set_hook
    url: https://doc.rust-lang.org/std/panic/fn.set_hook.html
    kind: reference
    note: "The hook that prints a panic's message: how to replace it with your own, and what it receives about the panic."
  - title: The rustc book, Codegen options, panic
    url: https://doc.rust-lang.org/rustc/codegen-options/index.html#panic
    kind: reference
    note: "The `-C panic` flag that Cargo's `panic` setting passes to the compiler, with its two values."
  - title: The Rustonomicon, Unwinding
    url: https://doc.rust-lang.org/nomicon/unwinding.html
    kind: book
    note: "What unwinding costs and guarantees, and why a panic should never cross into code written in another language."
---

## Two kinds of errors

Rust splits errors into two kinds, and gives each its own machinery. The standard library's `std::error` docs:

- "The components of the first system, the panic runtime and interfaces, are most commonly used to represent bugs that have been detected in your program."
- "The components of the second system, Result, the error traits, and user defined types, are used to represent anticipated runtime failure modes of your program."

A file that isn't there, or a line a user typed wrong, is an anticipated failure: the program should expect it and deal with it, with `Result`, from the next lesson on. An index past the end of a vector is a bug: the code asked for something that cannot be, and there is no sensible way to carry on. For that, Rust **panics**. This lesson is about panics.

## A panic by hand

A new package, `panic`, in `~/lab`, whose `main` does nothing but panic:

```console runnable
$ cargo new panic
    Creating binary (application) `panic` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    panic!("crash and burn");
}
$ cargo run; echo "exit status $?"
   Compiling panic v0.1.0 (/home/learner/lab/panic)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/panic`

thread 'main' (7605) panicked at src/main.rs:2:5:
crash and burn
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status 101
```

- `panic!("crash and burn")` is a macro, like `println!`. It stops the program here.
- `thread 'main' (7605) panicked at src/main.rs:2:5:` names the thread that panicked, `main`, the only one this program has, with its ID, and the place: `src/main.rs`, line 2, column 5, where the `panic!` call starts.
- `crash and burn` is the message passed to `panic!`.
- The `note:` says how to see the chain of calls that led here. That is the next section but one.
- `exit status 101`: the macro's docs say "If the main thread panics it will terminate all your threads and end your program with code 101." `cargo run` exits with the status of the program it ran, and `echo "exit status $?"` prints it.

The message is a format string, with the same `{}` placeholders as `println!`, and the code after a panic never runs:

```console runnable
$ cat src/main.rs
fn main() {
    let width = 0;
    let height = 12;
    if width == 0 {
        panic!("a {width}x{height} board has no squares");
    }
    println!("board ready");
}
$ cargo run -q

thread 'main' (7642) panicked at src/main.rs:5:9:
a 0x12 board has no squares
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`board ready` is never printed. The docs: "In Rust 2021 and later, panic! always requires a format string and the applicable format arguments". This package is edition 2024, so `{width}` and `{height}` are filled in, and a `{` that should print as itself has to be written `{{`.

## Panics you didn't write

Most panics come from the standard library, when a program breaks a rule it can't check at compile time. One program, with a case for each, picked by the word after `--`:

```console runnable
$ cat src/main.rs
use std::env;

fn main() {
    let what = env::args().nth(1).unwrap_or_default();
    let v = vec![1, 2, 3];
    let empty: Vec<i32> = Vec::new();
    let zero = v.len() - 3;
    let big: u8 = 250;
    match what.as_str() {
        "index" => println!("{}", v[99]),
        "unwrap" => println!("{}", empty.first().unwrap()),
        "expect" => println!("{}", empty.first().expect("the list should not be empty")),
        "divide" => println!("{}", 10 / zero),
        "overflow" => println!("{}", big + v.len() as u8 * 2),
        "assert" => assert_eq!(v.len(), 4, "v should hold four numbers"),
        "unreachable" => unreachable!("no case is called {what}"),
        "todo" => todo!(),
        _ => panic!(),
    }
}
$ cargo build -q
$ cargo run -q -- index

thread 'main' (7707) panicked at src/main.rs:10:36:
index out of bounds: the len is 3 but the index is 99
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q -- unwrap

thread 'main' (7713) panicked at src/main.rs:11:50:
called `Option::unwrap()` on a `None` value
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q -- expect

thread 'main' (7719) panicked at src/main.rs:12:50:
the list should not be empty
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q -- divide

thread 'main' (7725) panicked at src/main.rs:13:36:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q -- overflow

thread 'main' (7731) panicked at src/main.rs:14:38:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q -- assert

thread 'main' (7737) panicked at src/main.rs:15:21:
assertion `left == right` failed: v should hold four numbers
  left: 3
 right: 4
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q -- unreachable

thread 'main' (7743) panicked at src/main.rs:16:26:
internal error: entered unreachable code: no case is called unreachable
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q -- todo

thread 'main' (7749) panicked at src/main.rs:17:19:
not yet implemented
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q

thread 'main' (7755) panicked at src/main.rs:18:14:
explicit panic
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `v[99]` on a vector of 3 panics with `index out of bounds: the len is 3 but the index is 99`. Slicing past the end panics too, as the slices lesson in [[ownership]] showed.
- `unwrap()` on a `None` panics with ``called `Option::unwrap()` on a `None` value``.
- `expect("the list should not be empty")` on a `None` panics with that message instead. On a `Result`, `unwrap` and `expect` add the error that was in the `Err`, which the next lesson shows.
- `10 / zero` panics with `attempt to divide by zero`. `zero` is `v.len() - 3`, worked out when the program runs. A literal `10 / 0` doesn't compile: the compiler sees that it will panic, and its `unconditional_panic` lint is an error by default.
- `big + v.len() as u8 * 2` is `250 + 6`, past the 255 a `u8` holds, so it panics with `attempt to add with overflow`.
- `assert_eq!(v.len(), 4, "…")` panics when its two values differ, with your message and both values, `left` and `right`. `assert!(condition, "…")` does the same for a condition that is `false`.
- `unreachable!(…)` says this line should never run. It panics with `internal error: entered unreachable code:` and your message.
- `todo!()` marks code not written yet. It panics with `not yet implemented`.
- `panic!()` with no message panics with `explicit panic`.

Every location is a line of `src/main.rs`, even though the code that panicked is inside the standard library. `unwrap`, `expect` and indexing are marked `#[track_caller]`, which hands them the location of the line that called them, and their panics report that line: column 36 of line 10 is the `[99]` of `v[99]`, and column 50 of line 11 is `unwrap()`.

One of these depends on the profile. A release build doesn't check for overflow, but it does check division by zero:

```console runnable
$ cargo run -q --release -- overflow
0
$ cargo run -q --release -- divide

thread 'main' (7780) panicked at src/main.rs:13:36:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`250 + 6` wraps around to `0`, as [[common-concepts]] showed for integers. The division still panics.

## Reading a backtrace

A panic's location is where it happened, which isn't always where the mistake is. This program adds up ages from lines like `ada,36`:

```console runnable
$ cat src/main.rs
fn main() {
    let lines = ["ada,36", "grace,85", "alan"];
    let total = total_age(&lines);
    println!("total age: {total}");
}

fn total_age(lines: &[&str]) -> u32 {
    let mut total = 0;
    for line in lines {
        total += age(line);
    }
    total
}

fn age(line: &str) -> u32 {
    let fields: Vec<&str> = line.split(',').collect();
    fields[1].parse().expect("the age should be a number")
}
$ cargo run -q

thread 'main' (7791) panicked at src/main.rs:17:11:
index out of bounds: the len is 1 but the index is 1
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The panic is at line 17, `fields[1]` in `age`: the line `alan` has no comma, so splitting it gives one field, and there's no `fields[1]`. But `age` is called for every line, and which call passed the bad one? The environment variable `RUST_BACKTRACE` makes the panic print a **backtrace**, the chain of function calls that led to it:

```console runnable
$ RUST_BACKTRACE=1 cargo run -q

thread 'main' (7833) panicked at src/main.rs:17:11:
index out of bounds: the len is 1 but the index is 1
stack backtrace:
   0: __rustc::rust_begin_unwind
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
   1: core::panicking::panic_fmt
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:80:14
   2: core::panicking::panic_bounds_check
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:271:5
   3: <usize as core::slice::index::SliceIndex<[&str]>>::index
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/index.rs:238:10
   4: <[&str] as core::ops::index::Index<usize>>::index
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/index.rs:19:15
   5: <alloc::vec::Vec<&str> as core::ops::index::Index<usize>>::index
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs:3934:9
   6: panic::age
             at ./src/main.rs:17:11
   7: panic::total_age
             at ./src/main.rs:10:18
   8: panic::main
             at ./src/main.rs:3:17
   9: <fn() as core::ops::function::FnOnce<()>>::call_once
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/function.rs:250:5
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
```

Each numbered **frame** is a function that was running, the innermost first. The Book: "The key to reading the backtrace is to start from the top and read until you see files you wrote."

- Frames 0 to 2 are the panic itself: `rust_begin_unwind` starts it, and `panic_bounds_check` is the check that found the index too big.
- Frames 3 to 5 are the standard library's indexing: `Vec<&str>` indexes by handing over to the slice `[&str]`, which hands over to `usize`'s `SliceIndex` impl. Their files are in the toolchain's copy of the library source.
- Frame 6, `panic::age at ./src/main.rs:17:11`, is the first frame in a file you wrote. `panic` is the crate, named after the package, and `age` the function. This is where to start looking.
- Frame 7, `panic::total_age at ./src/main.rs:10:18`, is the call to `age`, inside the loop. Frame 8, `panic::main at ./src/main.rs:3:17`, is the call to `total_age`.
- Frame 9 is the standard library calling `main`.
- The last line: some frames are left out. `RUST_BACKTRACE=full` keeps them.

So the bad data came in through `main`'s `lines`, and the fix belongs either there or in `age`, which could check its line before indexing. With `full`, every frame shows, each with its address, and each crate name carries a hash in brackets, which tells apart two crates of the same name. Trimmed, with `…` where frames are left out:

```console runnable
$ RUST_BACKTRACE=full cargo run -q

thread 'main' (7839) panicked at src/main.rs:17:11:
index out of bounds: the len is 1 but the index is 1
stack backtrace:
   0:     0xaaaab2a27298 - std[ad1da5b0f5a79652]::backtrace_rs::backtrace::libunwind::trace
                               at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/../../backtrace/src/backtrace/libunwind.rs:117:9
…
  14:     0xaaaab2a1610c - __rustc[9d087a5ab36ea756]::rust_begin_unwind
                               at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
…
  20:     0xaaaab2a092b8 - panic[d24f1c1f3c035889]::age
                               at /home/learner/lab/panic/src/main.rs:17:11
  21:     0xaaaab2a09458 - panic[d24f1c1f3c035889]::total_age
                               at /home/learner/lab/panic/src/main.rs:10:18
  22:     0xaaaab2a093b0 - panic[d24f1c1f3c035889]::main
                               at /home/learner/lab/panic/src/main.rs:3:17
…
  34:     0xaaaab2a23700 - std[ad1da5b0f5a79652]::rt::lang_start_internal
                               at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/rt.rs:171:5
  35:     0xaaaab2a0ad5c - std[ad1da5b0f5a79652]::rt::lang_start::<()>
                               at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/rt.rs:205:5
  36:     0xaaaab2a094c8 - main
  37:     0xffff81692f1c - __libc_start_call_main
                               at ./csu/../sysdeps/nptl/libc_start_call_main.h:59:16
  38:     0xffff8169305c - __libc_start_main_impl
                               at ./csu/../csu/libc-start.c:360:3
  39:     0xaaaab2a08970 - _start
  40:                0x0 - <unknown>
```

The short backtrace left out two stretches. Frames 0 to 13 are the panic's own machinery: the hook printing this message and backtrace, and the code that calls it. Frames 24 to 40 are how a program starts: the C library's `_start` and `__libc_start_main`, a `main` that the compiler writes, and `lang_start`, the standard library's start-up code, which calls your `main`.

A release build makes a poorer backtrace:

```console runnable
$ RUST_BACKTRACE=1 cargo run -q --release

thread 'main' (7845) panicked at src/main.rs:17:11:
index out of bounds: the len is 1 but the index is 1
stack backtrace:
   0: __rustc::rust_begin_unwind
   1: core::panicking::panic_fmt
   2: core::panicking::panic_bounds_check
   3: panic::main
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
```

`age` and `total_age` are gone: the optimizer copied their code into `main`, and the functions no longer exist on their own. No frame has a file and line either, because a release build has no debug info. The Book: "In order to get backtraces with this information, debug symbols must be enabled. Debug symbols are enabled by default when using cargo build or cargo run without the --release flag". When a panic needs tracking down, reproduce it in a debug build.

`RUST_BACKTRACE` is read when the program runs, so it works on any Rust program, not just under `cargo run`: `RUST_BACKTRACE=1 ./target/debug/panic` prints the same. `export RUST_BACKTRACE=1` turns it on for every program the shell starts after.

## Unwinding

What happens between the message and the exit? `Noisy` from [[ownership]] prints when it is dropped, and `main` calls a function that panics:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let _a = Noisy('a');
    inner();
    println!("main ends");
}

fn inner() {
    let _b = Noisy('b');
    panic!("inner gives up");
}
$ cargo run -q; echo "exit status $?"

thread 'main' (7868) panicked at src/main.rs:17:5:
inner gives up
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
drop b
drop a
exit status 101
```

The message comes first, then `drop b`, then `drop a`, and `main ends` never prints. After the message, the panic **unwinds** the stack: it leaves `inner` and drops its value `_b`, as a return would, then leaves `main` and drops `_a`, and only then ends the program. The Book: "Rust walks back up the stack and cleans up the data from each function it encounters." Everything `Drop` does still happens: a file is closed, a buffer is written out, a lock is released.

## Aborting instead

Unwinding is the default. The other strategy is to **abort**: end the process at once, with no cleanup. A profile picks one with its `panic` setting. The Cargo Book:

- "The panic setting controls the -C panic flag which controls which panic strategy to use."
- `"unwind"`: "Unwind the stack upon panic." `"abort"`: "Terminate the process upon panic."

`[profile.dev]` in `Cargo.toml` is the profile `cargo build` and `cargo run` use:

```console runnable
$ tail -3 Cargo.toml

[profile.dev]
panic = "abort"
$ cargo run -q; echo "exit status $?"

thread 'main' (7894) panicked at src/main.rs:17:5:
inner gives up
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Aborted
exit status 134
$ ./target/debug/panic; echo "exit status $?"

thread 'main' (7917) panicked at src/main.rs:17:5:
inner gives up
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Aborted
exit status 134
```

The message still prints, because the panic **hook** that prints it runs before either strategy. But no `drop` line follows: the process is killed by the signal `SIGABRT`, number 6, and `Aborted` is the shell saying so. The exit status of a process killed by a signal is 128 plus its number, 134. Running the binary directly, without Cargo, gives the same. The operating system takes back the process's memory and closes its files, but none of the program's own cleanup runs: a value that had output still waiting to be written loses it.

Why abort? The Book's reason is size: "If in your project you need to make the resultant binary as small as possible, you can switch from unwinding to aborting upon a panic". The usual place is the release profile, and only that. This package, with the `[profile.dev]` lines taken back out, built for release with each strategy:

```console runnable
$ cargo build -q --release && ls -l target/release/panic
-rwxr-xr-x 2 learner learner 469224 Oct 14 00:32 target/release/panic
$ tail -3 Cargo.toml

[profile.release]
panic = "abort"
$ cargo build -q --release && ls -l target/release/panic
-rwxr-xr-x 2 learner learner 464384 Oct 14 00:32 target/release/panic
$ cargo run -q; echo "exit status $?"

thread 'main' (7962) panicked at src/main.rs:17:5:
inner gives up
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
drop b
drop a
exit status 101
$ cargo run -q --release; echo "exit status $?"

thread 'main' (7968) panicked at src/main.rs:17:5:
inner gives up
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Aborted
exit status 134
```

- With `[profile.release]` set, the release binary is 4,840 bytes smaller. The standard library comes already compiled, with its unwinding code in it, so the setting changes only the code compiled here, and this crate is one small `main`. A program with many functions saves more.
- `cargo run`, the dev profile, still unwinds and drops `b` and `a`, and exits with 101.
- `cargo run --release` aborts with 134.

Two things ignore the setting. The Cargo Book: "Tests, benchmarks, build scripts, and proc macros ignore the panic setting. The rustc test harness currently requires unwind behavior." A test that panics fails, and the harness goes on to the next one, which needs unwinding. And whichever you pick, a panic is still the end of the thread: neither strategy is a way to recover from an error. That is what `Result` is for.

## Check yourself

```quiz
id: panic-exit-status
question: "A program's `main` panics. What exit status does the process end with, under the default `unwind` strategy?"
options:
  - text: "101"
    correct: true
  - text: "1"
    why: "1 is the usual status for a failure, but a panic in the main thread ends the program with 101."
  - text: "134"
    why: "134 is 128 plus SIGABRT's 6: the status of an aborting panic, under `panic = \"abort\"`."
explain: "The `panic!` docs: \"If the main thread panics it will terminate all your threads and end your program with code 101.\""
```

```quiz
id: track-caller-location
question: "`let first = names.first().expect(\"names should not be empty\");` is line 9 of `src/main.rs`, and `names` is empty. Which location does the panic report?"
options:
  - text: "Line 9 of `src/main.rs`, where `expect` is called"
    correct: true
  - text: "A line inside the standard library's `option.rs`, where `expect` calls `panic!`"
    why: "`expect` is marked `#[track_caller]`, so its panic reports the location of the line that called it."
  - text: "No location: only the message is printed"
    why: "Every panic message says where it happened, after `panicked at`."
explain: "`unwrap`, `expect` and indexing carry `#[track_caller]`, so their panics point at your code, and the backtrace shows the frames inside the library."
```

```quiz
id: read-a-backtrace
question: "A backtrace lists frames from the standard library, then `shop::price` in `./src/main.rs`, then `shop::checkout` and `shop::main`. Where do you start looking?"
options:
  - text: "At `shop::price`, the first frame in a file you wrote"
    correct: true
  - text: "At frame 0, where the panic started"
    why: "Frame 0 is the panic machinery itself, `rust_begin_unwind`, the same for every panic. The Book: start from the top and read until you see files you wrote."
  - text: "At `shop::main`, the last frame from your code"
    why: "`main` only started the chain. The innermost of your frames is the closest to what went wrong; the frames below it say how the program got there."
explain: "Frames run from the innermost call out. The first frame in your own code is where your code handed the standard library something it couldn't do."
```

```quiz
id: release-backtrace
question: "Why does the release build's backtrace show only `panic::main`, with no file or line, where the debug build showed `age`, `total_age` and `main`?"
options:
  - text: "The optimizer copied `age` and `total_age` into `main`, and a release build has no debug info"
    correct: true
  - text: "`RUST_BACKTRACE` only works in debug builds"
    why: "The release build did print a backtrace. It just has fewer frames, and no files or lines."
  - text: "A release build aborts instead of unwinding, so it can't walk the stack"
    why: "The release profile unwinds unless it sets `panic = \"abort\"`, and even an aborting program prints a backtrace from its panic hook."
explain: "Inlining removes functions as separate frames, and without debug symbols a frame has no file or line. Track a panic down in a debug build."
```

```quiz
id: unwinding-drops
question: "`main` holds a `Noisy('a')` and calls `inner`, which holds a `Noisy('b')` and panics. What does `drop` print, in the dev profile with its default settings?"
options:
  - text: "`drop b`, then `drop a`, after the panic message"
    correct: true
  - text: "Nothing: a panic ends the program before anything is dropped"
    why: "That is `panic = \"abort\"`. Unwinding, the default, drops every value of each function it leaves."
  - text: "`drop a`, then `drop b`"
    why: "Unwinding leaves the innermost function first, so `inner`'s `b` is dropped before `main`'s `a`."
explain: "Unwinding walks back up the stack the way returns would, dropping each function's values on the way out, and then ends the program with status 101."
```

```quiz
id: debug-only-panics
question: "Which of these panics in a debug build but not in a release build, with the default profiles?"
options:
  - text: "`a + b` on two `u8`s whose sum is past 255"
    correct: true
  - text: "`a / b` with `b` equal to 0"
    why: "Integer division by zero panics in every profile."
  - text: "`v[i]` with `i` past the end of `v`"
    why: "Indexing is checked in every profile: Rust never reads past the end of a vector."
explain: "The dev profile checks for overflow and the release profile doesn't, so in release `250u8 + 6` wraps around to 0. The other two are checked everywhere."
```

```quiz
id: abort-profile
question: "Where does `panic = \"abort\"` go, so that release builds abort and `cargo run` and `cargo test` still unwind?"
options:
  - text: "Under `[profile.release]` in `Cargo.toml`"
    correct: true
  - text: "Under `[profile.dev]` in `Cargo.toml`"
    why: "That makes `cargo run` abort. The release profile doesn't take its settings from the dev profile, and keeps unwinding."
  - text: "Under `[package]` in `Cargo.toml`"
    why: "`panic` is a profile setting: each profile has its own."
explain: "`cargo test` ignores the setting either way: \"The rustc test harness currently requires unwind behavior.\""
```

```command
id: run-with-backtrace
question: Run the package's program with `cargo run`, printing a backtrace if it panics.
accept: [RUST_BACKTRACE=1 cargo run]
pattern: '^RUST_BACKTRACE=(1|full) cargo run( -q| --quiet)?$'
placeholder: RUST_BACKTRACE=…
```

## Practice

```task
id: refuse-an-empty-grid
title: Refuse an impossible grid
goal: |
  `~/lab/crates/grid` is a library with a `Grid` type: `width` cells across and `height` cells down, numbered from 0 row by row. Its docs promise two panics that it doesn't keep. `Grid::new(0, 5)` makes a grid with no cells at all, and `position` turns any number into a column and row, even one past the last cell. Make both panic with these messages, the numbers filled in:

  - `Grid::new(0, 5)`: `a grid needs at least one column and one row, got 0x5`
  - `position(6)` on a 3x2 grid: `cell 6 is outside a 3x2 grid`
hints:
  - "`panic!(\"… got {width}x{height}\")` fills in the two arguments by name."
  - "Panic in `new` before making the `Grid`, when `width == 0 || height == 0`. In `position`, a grid's cells are numbered `0` to `self.cells() - 1`."
  - "In `position`, `self.width` is a field, not a variable: write `{}x{}` and pass `self.width, self.height` after the format string."
folder: /home/learner/lab/crates/grid
setup: |
  @include shared/panic.sh
checks:
  - name: Grid passes the tests
    run: |
      sy-test /home/learner/lab/crates/grid <<'RS'
      use grid::Grid;

      #[test]
      fn a_grid_has_width_times_height_cells() {
          assert_eq!(Grid::new(3, 2).cells(), 6);
          assert_eq!(Grid::new(1, 1).cells(), 1);
      }

      #[test]
      fn positions_run_row_by_row() {
          let g = Grid::new(3, 2);
          assert_eq!(g.position(0), (0, 0));
          assert_eq!(g.position(4), (1, 1));
          assert_eq!(g.position(5), (2, 1));
      }

      #[test]
      #[should_panic(expected = "a grid needs at least one column and one row, got 0x5")]
      fn no_columns_panics() {
          Grid::new(0, 5);
      }

      #[test]
      #[should_panic(expected = "a grid needs at least one column and one row, got 4x0")]
      fn no_rows_panics() {
          Grid::new(4, 0);
      }

      #[test]
      #[should_panic(expected = "cell 6 is outside a 3x2 grid")]
      fn the_cell_after_the_last_panics() {
          Grid::new(3, 2).position(6);
      }

      #[test]
      #[should_panic(expected = "cell 40 is outside a 1x1 grid")]
      fn a_cell_far_past_the_end_panics() {
          Grid::new(1, 1).position(40);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/grid
    expect: ok
solution: |
  cd /home/learner/lab/crates/grid
  cat > src/lib.rs <<'RS'
  /// A grid of cells, `width` cells across and `height` cells down. Cells are numbered from 0,
  /// row by row: in a 3x2 grid, cells 0 to 2 are the top row and cell 4 is in column 1 of row 1.
  pub struct Grid {
      width: u32,
      height: u32,
  }

  impl Grid {
      /// A grid `width` cells across and `height` cells down.
      ///
      /// # Panics
      ///
      /// When `width` or `height` is 0.
      pub fn new(width: u32, height: u32) -> Grid {
          if width == 0 || height == 0 {
              panic!("a grid needs at least one column and one row, got {width}x{height}");
          }
          Grid { width, height }
      }

      /// How many cells the grid has.
      pub fn cells(&self) -> u32 {
          self.width * self.height
      }

      /// The column and row of cell `index`, both counted from 0.
      ///
      /// # Panics
      ///
      /// When the grid has no cell `index`.
      pub fn position(&self, index: u32) -> (u32, u32) {
          if index >= self.cells() {
              panic!(
                  "cell {index} is outside a {}x{} grid",
                  self.width, self.height
              );
          }
          (index % self.width, index / self.width)
      }
  }
  RS
  cargo build
```

```task
id: follow-the-backtrace
title: Follow the backtrace
goal: |
  `~/lab/crates/teams` should print each team's average score, rounded down:

  ```
  red: 10
  blue: 9
  green: 10
  ```

  Instead it panics with `attempt to divide by zero` in `average`. `average` is right to panic: its docs say it panics on an empty list. Run the program with a backtrace to see which call gave it an empty list, and fix the function that is at fault.
hints:
  - "`RUST_BACKTRACE=1 cargo run` shows `teams::average`, then the function that called it. That caller built the empty list."
  - "`team_average` looks for `\"red\"` in games played by `\"Red\"`. Its docs say the case of the name doesn't matter, and `==` compares exactly."
  - "`name.eq_ignore_ascii_case(team)` compares two strings ignoring ASCII case."
folder: /home/learner/lab/crates/teams
setup: |
  @include shared/panic.sh
checks:
  - name: cargo run prints each team's average
    run: sy-run /home/learner/lab/crates/teams
    expect: |
      red: 10
      blue: 9
      green: 10
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/teams
    expect: ok
solution: |
  cd /home/learner/lab/crates/teams
  cat > src/main.rs <<'RS'
  fn main() {
      let games = [
          ("Red", 12),
          ("Blue", 7),
          ("Red", 9),
          ("Green", 15),
          ("Blue", 11),
          ("Green", 6),
      ];
      for team in ["red", "blue", "green"] {
          println!("{team}: {}", team_average(&games, team));
      }
  }

  /// The average score of `team` in `games`, whatever the case of the team's name.
  fn team_average(games: &[(&str, u32)], team: &str) -> u32 {
      let mut scores = Vec::new();
      for (name, score) in games {
          if name.eq_ignore_ascii_case(team) {
              scores.push(*score);
          }
      }
      average(&scores)
  }

  /// The average of `scores`, rounded down.
  ///
  /// # Panics
  ///
  /// When `scores` is empty.
  fn average(scores: &[u32]) -> u32 {
      let mut sum = 0;
      for score in scores {
          sum += score;
      }
      sum / scores.len() as u32
  }
  RS
  cargo run
```

```task
id: abort-in-release
title: Abort in release builds
goal: |
  `~/lab/crates/relay` holds a connection that prints `closing upstream` when it is dropped, and then panics. Make its release builds abort on a panic, so that `cargo run --release` ends at once with status 134 and closes nothing, while `cargo run` still unwinds, prints `closing upstream` and exits with 101. Leave `src/main.rs` as it is.
hints:
  - "The strategy is a profile setting in `Cargo.toml`, and each profile has its own."
  - "Add a `[profile.release]` section with `panic = \"abort\"`, and leave the dev profile alone."
folder: /home/learner/lab/crates/relay
setup: |
  @include shared/panic.sh
checks:
  - name: a release build aborts, and closes nothing
    run: |
      cd /home/learner/lab/crates/relay && cargo build -q --offline --release 2>&1 | tail -3
      ./target/release/relay 2>/dev/null; echo "exit $?"
    expect: exit 134
  - name: a dev build still unwinds, and closes the upstream
    run: |
      cd /home/learner/lab/crates/relay && cargo build -q --offline 2>&1 | tail -3
      ./target/debug/relay 2>/dev/null; echo "exit $?"
    expect: |
      closing upstream
      exit 101
solution: |
  cd /home/learner/lab/crates/relay
  printf '\n[profile.release]\npanic = "abort"\n' >> Cargo.toml
  cargo build --release
```
