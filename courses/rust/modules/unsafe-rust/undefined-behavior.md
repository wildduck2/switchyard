---
id: undefined-behavior
title: "Undefined behavior"
summary: "Undefined behaviour isn't a crash: it's a program the compiler may assume never runs. This lesson goes through the Reference's list, with an invalid `bool`, `char` and enum, an uninitialized integer, writes to immutable bytes and a data race, and watches debug builds, release builds and Miri on each. It shows what isn't undefined, overflow and leaks among them, and what Miri can't see."
minutes: 50
objectives:
  - "Name the behaviours the Reference calls undefined, and say why the list isn't final"
  - "Explain why a program with undefined behaviour has no meaning, whatever it prints"
  - "Recognise invalid values of `bool`, `char`, enums and integers, and when one is produced"
  - "Run a program under Miri, read its report, and use `cfg(miri)`, `-Zmiri-ignore-leaks` and `-Zmiri-disable-isolation`"
  - "Tell undefined behaviour from what Rust calls safe: overflow, leaks, deadlocks and race conditions"
sources:
  - title: "The Rust Reference, Behavior considered undefined"
    url: https://doc.rust-lang.org/reference/behavior-considered-undefined.html
  - title: "The Rustonomicon, What Unsafe Rust Can Do"
    url: https://doc.rust-lang.org/nomicon/what-unsafe-does.html
  - title: "Miri"
    url: https://github.com/rust-lang/miri
resources:
  - title: "\"What The Hardware Does\" is not What Your Program Does: Uninitialized Memory"
    url: https://www.ralfj.de/blog/2019/07/14/uninit.html
    kind: article
    note: "By one of Miri's authors: why reasoning about undefined behaviour from what the machine would do goes wrong, with uninitialized memory as the example."
---

## What undefined means

The Reference: "Rust code is incorrect if it exhibits any of the behaviors in the following list. This includes code within unsafe blocks and unsafe functions. unsafe only means that avoiding undefined behavior is on the programmer; it does not change anything about the fact that Rust programs must never cause undefined behavior."

Undefined doesn't mean the program crashes, or that it does what the machine would do. The compiler optimizes on the assumption that undefined behaviour never happens, so a program that has some has no meaning at all: it may crash, print nonsense, or work, today. The Rustonomicon: "Invoking Undefined Behavior gives the compiler full rights to do arbitrarily bad things to your program." Lesson 1's release build was one: the optimizer saw an out-of-bounds read, and compiled that path to a trap.

The Reference's list:

- "Data races."
- "Accessing (loading from or storing to) a place that is dangling or based on a misaligned pointer."
- "Performing an offsetting place projection that violates the requirements of in-bounds pointer arithmetic."
- "Breaking the pointer aliasing rules." The next lesson is about them.
- "Mutating immutable bytes."
- "Invoking undefined behavior via compiler intrinsics."
- "Executing code compiled with platform features that the current platform does not support (see target_feature), except if the platform explicitly documents this to be safe."
- "Calling a function with the wrong call ABI, or unwinding past a stack frame that does not allow unwinding". The FFI module comes to this.
- "Producing an invalid value."
- "Incorrect use of inline assembly." Lesson 8 of this module.
- "Violating assumptions of the Rust runtime."

It warns: "The following list is not exhaustive; it may grow or shrink. There is no formal model of Rust’s semantics for what is and is not allowed in unsafe code, so there may be more behavior considered unsafe." `~/lab/ub` is a binary for trying the list, with Miri, which runs a program and checks each operation against it.

## Invalid values

Every type has values the compiler assumes it never holds. The Reference: "The Rust compiler assumes that all values produced during program execution are “valid”, and producing an invalid value is hence immediate UB." And: "A bool value must be false (0) or true (1)."

```console runnable
$ cargo new ub
    Creating binary (application) `ub` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::hint::black_box;

fn describe(b: bool) -> &'static str {
    if b {
        "true"
    } else if !b {
        "false"
    } else {
        "neither"
    }
}

fn main() {
    let byte = black_box(2u8);
    let b: bool = unsafe { std::mem::transmute(byte) };
    println!("{}", describe(b));
    println!("{}", b as u8);
}
$ cargo run -q
false
0
$ cargo run -q --release
false
2
$ cargo +nightly miri run -q
error: Undefined Behavior: constructing invalid value of type bool: encountered 0x02, but expected a boolean
  --> src/main.rs:15:28
   |
15 |     let b: bool = unsafe { std::mem::transmute(byte) };
   |                            ^^^^^^^^^^^^^^^^^^^^^^^^^ Undefined Behavior occurred here
   |
   = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
   = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `std::mem::transmute` reinterprets a value's bytes as another type. Here, the byte `2` as a `bool`. `black_box` hides the `2` from the optimizer, so the program can't be folded away at compile time.
- `describe` checks `b`, then `!b`, then gives up. It never says "neither": the compiler may assume a `bool` is one or the other, so the third branch is code that can't run.
- `b as u8` is `0` in the debug build, and `2` in the release build. Same program, two answers, and neither is right, since there's no right answer.
- Miri stops at the `transmute`, not at a use: "constructing invalid value of type bool: encountered 0x02, but expected a boolean". Making the value is the undefined behaviour. The Reference: "“Producing” a value happens any time a value is assigned to or read from a place, passed to a function/primitive operation or returned from a function/primitive operation."

A `char` is a Unicode scalar value: "A char value must not be a surrogate (i.e., must not be in the range 0xD800..=0xDFFF) and must be equal to or less than char::MAX."

```console runnable
$ cat src/main.rs
fn main() {
    let code = std::hint::black_box(0xD800);
    let c = unsafe { char::from_u32_unchecked(code) };
    println!("{}", c as u32);
}
$ cargo run -q

thread 'main' (17112) panicked at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/char/methods.rs:243:18:
unsafe precondition(s) violated: invalid value for `char`

This indicates a bug in the program. This Undefined Behavior check is optional, and cannot be relied on for safety.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
```

- `char::from_u32_unchecked` is the `unsafe` version of `char::from_u32`, which returns `None` for 0xD800. Its debug precondition check: "unsafe precondition(s) violated: invalid value for `char`".

An enum's tag must be one of its variants': "An enum must have a valid discriminant, and all fields of the variant indicated by that discriminant must be valid at their respective type."

```console runnable
$ cat src/main.rs
#[derive(Debug)]
#[allow(dead_code)]
#[repr(u8)]
enum Level {
    Low = 1,
    High = 2,
}

fn main() {
    let byte = std::hint::black_box(5u8);
    let level: Level = unsafe { std::mem::transmute(byte) };
    println!("{level:?}");
}
$ cargo run -q

thread 'main' (17142) panicked at src/main.rs:11:33:
trying to construct an enum from an invalid value 0x5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
$ cargo +nightly miri run -q
error: Undefined Behavior: constructing invalid value of type Level: at .<enum-tag>, encountered 0x05, but expected a valid enum tag
  --> src/main.rs:11:33
   |
11 |     let level: Level = unsafe { std::mem::transmute(byte) };
   |                                 ^^^^^^^^^^^^^^^^^^^^^^^^^ Undefined Behavior occurred here
   |
   = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
   = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `Level` is `#[repr(u8)]`, with tags 1 and 2. 5 is neither.
- The debug build checks a `transmute` into an enum: "trying to construct an enum from an invalid value 0x5".
- Miri: "constructing invalid value of type Level: at .<enum-tag>, encountered 0x05, but expected a valid enum tag".

Integers have no invalid bit patterns, but they must be initialized: "An integer (i*/u*), floating point value (f*), or raw pointer must be initialized, i.e., must not be obtained from uninitialized memory."

```console runnable
$ cat src/main.rs
use std::mem::MaybeUninit;

fn main() {
    let x: i32 = unsafe { MaybeUninit::uninit().assume_init() };
    println!("{x}");
}
$ cargo run -q
warning: the type `i32` does not permit being left uninitialized
 --> src/main.rs:4:27
  |
4 |     let x: i32 = unsafe { MaybeUninit::uninit().assume_init() };
  |                           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |                           |
  |                           this code causes undefined behavior when executed
  |                           help: use `MaybeUninit<T>` instead, and only call `assume_init` after initialization is done
  |
  = note: integers must be initialized
  = note: `#[warn(invalid_value)]` on by default

-1194293004
$ cargo +nightly miri run -q
warning: the type `i32` does not permit being left uninitialized
 --> src/main.rs:4:27
  |
4 |     let x: i32 = unsafe { MaybeUninit::uninit().assume_init() };
  |                           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |                           |
  |                           this code causes undefined behavior when executed
  |                           help: use `MaybeUninit<T>` instead, and only call `assume_init` after initialization is done
  |
  = note: integers must be initialized
  = note: `#[warn(invalid_value)]` on by default

error: Undefined Behavior: constructing invalid value of type i32: encountered uninitialized memory, but expected an integer
 --> src/main.rs:4:27
  |
4 |     let x: i32 = unsafe { MaybeUninit::uninit().assume_init() };
  |                           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Undefined Behavior occurred here
  |
  = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
  = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error; 1 warning emitted
```

- `MaybeUninit::uninit().assume_init()` claims memory that was never written holds an `i32`. The lint `invalid_value` sees it: "the type `i32` does not permit being left uninitialized", "integers must be initialized".
- The run prints `-834631436`, whatever was on the stack. It isn't a random number either: the compiler may assume any value it likes for uninitialized memory, a different one at each use.
- Miri: "constructing invalid value of type i32: encountered uninitialized memory, but expected an integer". Lesson 6 uses `MaybeUninit` the right way.

## Immutable bytes

"Mutating immutable bytes" is undefined. The Reference: "The bytes owned by an immutable binding or immutable static are immutable, unless those bytes are part of an UnsafeCell<U>." And: "Moreover, the bytes pointed to by a shared reference, including transitively through other references (both shared and mutable) and Boxes, are immutable". Casting a `&i32` to `*mut i32` and writing:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let p = &x as *const i32 as *mut i32;
    unsafe { *p = 6 };
    println!("{x}");
}
$ cargo run -q
error: assigning to `&T` is undefined behavior, consider using an `UnsafeCell`
 --> src/main.rs:4:14
  |
3 |     let p = &x as *const i32 as *mut i32;
  |             ---------------------------- casting happened here
4 |     unsafe { *p = 6 };
  |              ^^^^^^
  |
  = note: for more information, visit <https://doc.rust-lang.org/book/ch15-05-interior-mutability.html>
  = note: `#[deny(invalid_reference_casting)]` on by default

error: could not compile `ub` (bin "ub") due to 1 previous error
```

- It doesn't compile. The lint `invalid_reference_casting` is an error by default: "assigning to `&T` is undefined behavior, consider using an `UnsafeCell`". The note points to interior mutability, which is `UnsafeCell` underneath.

A raw pointer made with `&raw const` gets past the lint, and is just as undefined:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let p = (&raw const x).cast_mut();
    unsafe { *p = 6 };
    println!("{x}");
}
$ cargo run -q
6
$ cargo run -q --release
6
$ cargo +nightly miri run -q
error: Undefined Behavior: attempting a write access using <493> at alloc206[0x0], but that tag only grants SharedReadOnly permission for this location
 --> src/main.rs:4:14
  |
4 |     unsafe { *p = 6 };
  |              ^^^^^^ this error occurs as part of an access at alloc206[0x0..0x4]
  |
  = help: this indicates a potential bug in the program: it performed an invalid operation, but the Stacked Borrows rules it violated are still experimental
  = help: see https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/stacked-borrows.md for further information
help: <493> was created by a SharedReadOnly retag at offsets [0x0..0x4]
 --> src/main.rs:3:13
  |
3 |     let p = (&raw const x).cast_mut();
  |             ^^^^^^^^^^^^^^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- Both builds print 6. This time the compiler wrote, and read the new value back. That's luck: it may as well keep `x` in a register, or print the 5 it knows `x` holds.
- Miri: "attempting a write access using <493> at alloc206[0x0], but that tag only grants SharedReadOnly permission for this location". `<493>` is the tag Miri gave the pointer when `&raw const x` made it, and that tag only allows reads. Its help says the rules are those of Stacked Borrows, "still experimental". The next lesson explains tags and stacks.

A string literal is in the program's read-only data, which the kernel maps without write permission:

```console runnable
$ cat src/main.rs
fn main() {
    let s = "hello";
    let p = s.as_ptr() as *mut u8;
    unsafe { *p = b'j' };
    println!("{s}");
}
$ cargo run -q
Segmentation fault
```

- `s.as_ptr() as *mut u8` compiles: no reference is cast. The write hits a read-only page, and the kernel stops the process: `Segmentation fault`.

## Data races

A data race is two threads accessing one place at the same time, at least one of them writing, without synchronization. The `std::ptr` docs: "it is undefined behavior to perform two concurrent accesses to the same location from different threads unless both accesses only read from memory." Four threads add 1 to a `static mut` a hundred thousand times each:

```console runnable
$ cat src/main.rs
use std::thread;

static mut COUNT: u64 = 0;

fn main() {
    let rounds = if cfg!(miri) { 10 } else { 100_000 };
    let handles: Vec<_> = (0..4)
        .map(|_| {
            thread::spawn(move || {
                for _ in 0..rounds {
                    unsafe { *(&raw mut COUNT) += 1 };
                }
            })
        })
        .collect();
    for handle in handles {
        handle.join().unwrap();
    }
    println!("{} of {}", unsafe { *(&raw const COUNT) }, 4 * rounds);
}
$ cargo run -q
143510 of 400000
$ cargo run -q
121076 of 400000
$ cargo +nightly miri run -q
error: Undefined Behavior: Data race detected between (1) non-atomic write on thread `unnamed-1` and (2) non-atomic read on thread `unnamed-2` at alloc1
  --> src/main.rs:11:30
   |
11 |                     unsafe { *(&raw mut COUNT) += 1 };
   |                              ^^^^^^^^^^^^^^^^^^^^^^ (2) just happened here
   |
help: and (1) occurred earlier here
  --> src/main.rs:11:30
   |
11 |                     unsafe { *(&raw mut COUNT) += 1 };
   |                              ^^^^^^^^^^^^^^^^^^^^^^
   = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
   = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
   = note: this is on thread `unnamed-2`
note: the current function got called indirectly due to this code
  --> src/main.rs:9:13
   |
 9 | /             thread::spawn(move || {
10 | |                 for _ in 0..rounds {
11 | |                     unsafe { *(&raw mut COUNT) += 1 };
12 | |                 }
13 | |             })
   | |______________^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- Two runs, two counts, both far short of 400000: `*(&raw mut COUNT) += 1` reads, adds and writes, and the threads' reads and writes interleave, so additions are lost.
- That's what this build did. Since it's undefined, the compiler is also free to keep `COUNT` in a register for the whole loop, and add 100000 once.
- `if cfg!(miri) { 10 } else { 100_000 }` keeps the Miri run short. Miri's README: "When compiling code via `cargo miri`, the `cfg(miri)` config flag is set for code that will be interpreted under Miri."
- Miri: "Data race detected between (1) non-atomic write on thread `unnamed-1` and (2) non-atomic read on thread `unnamed-2`", at the same line twice, with the `thread::spawn` that started the second thread.

Lesson 7 makes the counter an `AtomicU64`.

## What isn't undefined

A program can be wrong without undefined behaviour. The Rustonomicon: "Rust is otherwise quite permissive with respect to other dubious operations. Rust considers it “safe” to:" deadlock, "Have a race condition", "Leak memory", "Overflow integers (with the built-in operators such as + etc.)", "Abort the program" and "Delete the production database". A race condition, a result that depends on the order threads run in, is a bug in logic. A data race is undefined behaviour.

Overflow is defined, two ways:

```console runnable
$ cat src/main.rs
fn main() {
    let x = std::hint::black_box(255u8);
    println!("{}", x + 1);
}
$ cargo run -q

thread 'main' (17432) panicked at src/main.rs:3:20:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q --release
0
```

- A debug build checks, and panics: "attempt to add with overflow".
- A release build wraps: 255 + 1 is 0. Neither build may do anything else.

A leak is safe, and `mem::forget` is a safe function. Miri reports leaks anyway:

```console runnable
$ cat src/main.rs
fn main() {
    let big = Box::new([7u8; 1024]);
    std::mem::forget(big);
    println!("forgot 1024 bytes");
}
$ cargo run -q
forgot 1024 bytes
$ cargo +nightly miri run -q
forgot 1024 bytes
error: memory leaked: alloc293 (Rust heap, size: 1024, align: 1), allocated here:
 --> src/main.rs:2:15
  |
2 |     let big = Box::new([7u8; 1024]);
  |               ^^^^^^^^^^^^^^^^^^^^^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

note: set `MIRIFLAGS=-Zmiri-ignore-leaks` to disable this check

error: aborting due to 1 previous error

$ MIRIFLAGS=-Zmiri-ignore-leaks cargo +nightly miri run -q
forgot 1024 bytes
```

- The normal run forgets the box, and exits.
- Miri: "memory leaked: alloc293 (Rust heap, size: 1024, align: 1)", with where it was allocated. Its README: "when there is memory still allocated at the end of the execution, and that memory is not reachable from a global `static`, Miri will raise an error."
- It's an error because a leak in unsafe code is often a bug, a missed `drop`. When it's on purpose, `MIRIFLAGS=-Zmiri-ignore-leaks` turns the check off, as the note says.

## What Miri can't see

Miri checks the program as it runs, so it checks one run. The Rustonomicon's `index` from lesson 1, called with indices that miss the bug:

```console runnable
$ cat src/main.rs
fn index(idx: usize, arr: &[u8]) -> Option<u8> {
    if idx <= arr.len() {
        unsafe { Some(*arr.get_unchecked(idx)) }
    } else {
        None
    }
}

fn main() {
    let arr = [1, 2, 3];
    println!("{:?}", index(2, &arr));
    println!("{:?}", index(7, &arr));
}
$ cargo run -q
Some(3)
None
$ cargo +nightly miri run -q
Some(3)
None
```

- `index(2)` is in bounds, and `index(7)` fails the check. Neither reaches index 3, so Miri finds nothing, and `index` is as unsound as it was.
- The README: "When Miri finds UB, your code is definitely unsound, but when Miri does not find UB, then you may just have to test more inputs or more possible non-deterministic choices." Tests under Miri, `cargo +nightly miri test`, should include the edges: empty, one element, the last index, one past it.

Miri also runs the program apart from the machine:

```console runnable
$ cat src/main.rs
fn main() {
    let name = std::fs::read_to_string("/etc/hostname").unwrap_or_default();
    println!("{} bytes", name.len());
}
$ cargo run -q
6 bytes
$ cargo +nightly miri run -q
error: unsupported operation: `open` not available when isolation is enabled
    --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/fs/unix.rs:1220:36
     |
1220 |         let fd = cvt_r(|| unsafe { open64(path.as_ptr(), flags, opts.mode as c_int) })?;
     |                                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported operation occurred here
     |
     = help: set `MIRIFLAGS=-Zmiri-disable-isolation` to disable isolation;
     = help: or set `MIRIFLAGS=-Zmiri-isolation-error=warn` to make Miri return an error code from isolated operations (if supported for that operation) and continue with a warning
     = note: stack backtrace:
             0: std::sys::fs::unix::File::open_c::{closure#0}
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/fs/unix.rs:1220:36: 1220:84
             1: std::sys::pal::unix::cvt_r::<i32, {closure@std::sys::fs::unix::File::open_c::{closure#0}}>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/pal/unix/mod.rs:250:19: 250:22
             2: std::sys::fs::unix::File::open_c
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/fs/unix.rs:1220:18: 1220:87
             3: std::sys::fs::unix::File::open::{closure#0}
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/fs/unix.rs:1208:42: 1208:66
             4: std::sys::helpers::small_c_string::run_with_cstr_stack::<std::sys::fs::unix::File>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/helpers/small_c_string.rs:48:18: 48:22
             5: std::sys::helpers::small_c_string::run_with_cstr::<std::sys::fs::unix::File>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/helpers/small_c_string.rs:28:18: 28:47
             6: std::sys::helpers::small_c_string::run_path_with_cstr::<std::sys::fs::unix::File>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/helpers/small_c_string.rs:18:5: 18:58
             7: std::sys::fs::unix::File::open
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys/fs/unix.rs:1208:9: 1208:67
             8: std::fs::OpenOptions::_open
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/fs.rs:2221:9: 2221:42
             9: std::fs::OpenOptions::open::<&std::path::Path>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/fs.rs:2217:9: 2217:34
             10: std::fs::File::open::<&std::path::Path>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/fs.rs:585:9: 585:58
             11: std::fs::read_to_string::inner
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/fs.rs:398:24: 398:40
             12: std::fs::read_to_string::<&str>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/fs.rs:405:5: 405:25
             13: main
                 at src/main.rs:2:16: 2:56

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error

$ MIRIFLAGS=-Zmiri-disable-isolation cargo +nightly miri run -q
6 bytes
```

- "unsupported operation: `open` not available when isolation is enabled". The README: "By default, Miri ensures a fully deterministic execution by isolating the program from the host system." Files, clocks and randomness are faked or refused, so a run can be repeated exactly.
- `MIRIFLAGS=-Zmiri-disable-isolation` lets the program reach the system, and it reads the node's host name, 6 bytes.
- Most of the system stays out of reach whatever the flags: "Miri runs the program as a platform-independent interpreter, so the program has no access to most platform-specific APIs or FFI." And it checks its own model of the rules: "Miri uses its own approximation of what is and is not Undefined Behavior in Rust."

## Check yourself

```quiz
id: meaning
question: "A program with undefined behaviour printed the right answer in every test. What does that tell you?"
options:
  - text: "Nothing about the next build: the compiler may assume the undefined behaviour never happens, and optimize on that"
    correct: true
  - text: "That the undefined behaviour is harmless on this machine"
    why: "The `bool` program printed `0` in one build and `2` in the other. A new compiler version, a new flag or a change elsewhere can do the same."
  - text: "That the program is sound, since Miri would have stopped it otherwise"
    why: "The tests didn't run under Miri, and Miri only checks the runs it's given."
explain: "\"Invoking Undefined Behavior gives the compiler full rights to do arbitrarily bad things to your program.\""
```

```quiz
id: produced
question: "`let b: bool = unsafe { transmute(2u8) };` and `b` is never used. Is that undefined behaviour?"
options:
  - text: "Yes: producing an invalid value is undefined, whether or not it's used"
    correct: true
  - text: "No: only reading `b` would be"
    why: "Miri stopped at the `transmute`: \"constructing invalid value of type bool\". Returning the value from `transmute` produces it."
  - text: "No: any byte is a valid `bool` as long as it isn't branched on"
    why: "\"A bool value must be false (0) or true (1).\""
explain: "\"producing an invalid value is hence immediate UB\"."
```

```quiz
id: integers
question: "Which of these is an invalid value?"
options:
  - text: "An `i32` read from memory that was never initialized"
    correct: true
  - text: "An `i32` whose bits are all ones"
    why: "That's -1. Every bit pattern is a valid integer, but it has to be one that was written."
  - text: "A `u8` with the value 255"
    why: "Every `u8` from 0 to 255 is valid."
explain: "\"An integer (i*/u*), floating point value (f*), or raw pointer must be initialized, i.e., must not be obtained from uninitialized memory.\""
```

```quiz
id: immutable
question: "`let x = 5; let p = (&raw const x).cast_mut(); unsafe { *p = 6 };` Both builds printed 6. Is the program correct?"
options:
  - text: "No: it mutates the bytes of an immutable binding, which is undefined, whatever it printed"
    correct: true
  - text: "Yes: `&raw const` doesn't make a reference, so nothing is borrowed"
    why: "\"The bytes owned by an immutable binding or immutable static are immutable\", however they're reached. Miri: \"that tag only grants SharedReadOnly permission\"."
  - text: "Yes, since it compiled: the lint `invalid_reference_casting` would have caught it"
    why: "The lint caught the cast from `&x`. A raw pointer made directly gets past it."
explain: "A binding that's written to is declared `let mut`, or holds its value in an `UnsafeCell`."
```

```quiz
id: race
question: "Four threads add 1 to a `static mut COUNT` through `&raw mut COUNT`. Which is it?"
options:
  - text: "A data race, which is undefined behaviour"
    correct: true
  - text: "A race condition, which is a logic bug but defined"
    why: "Unsynchronized accesses to one place from two threads, one of them a write, are a data race. Miri: \"Data race detected\"."
  - text: "Fine, since `+= 1` on a `u64` is a single instruction"
    why: "It's a read, an add and a write, and the runs lost more than half the additions. The compiler may also merge or move non-atomic accesses."
explain: "Atomics, or a `Mutex`, make the accesses synchronized. Lesson 7 does it with an `AtomicU64`."
```

```quiz
id: safe
question: "Which of these is undefined behaviour in Rust?"
options:
  - text: "Reading a `char` made with `char::from_u32_unchecked(0xD800)`"
    correct: true
  - text: "`255u8 + 1` in a release build"
    why: "Overflow is defined: a debug build panics, and a release build wraps to 0."
  - text: "`mem::forget` of a `Box`, which never frees it"
    why: "Leaking is safe. Miri reports it, as a likely bug, and `-Zmiri-ignore-leaks` turns that off."
explain: "0xD800 is a surrogate, never a valid `char`: \"must not be in the range 0xD800..=0xDFFF\"."
```

```quiz
id: miri-clean
question: "`cargo +nightly miri test` passes. What do you know?"
options:
  - text: "That the runs the tests made had no undefined behaviour Miri recognises, and no more"
    correct: true
  - text: "That the crate is sound"
    why: "\"when Miri does not find UB, then you may just have to test more inputs\". `index` was unsound, and Miri passed it with 2 and 7."
  - text: "That the crate has no `unsafe` code that matters"
    why: "Miri ran `index` without complaint, and its `unsafe` block reads out of bounds for one input."
explain: "\"Miri uses its own approximation of what is and is not Undefined Behavior in Rust.\" Testing the edges is still the programmer's job."
```

```quiz
id: isolation
question: "A test that reads a file fails under Miri with \"`open` not available when isolation is enabled\". What do you do?"
options:
  - text: "Run it with `MIRIFLAGS=-Zmiri-disable-isolation`, or skip it under Miri with `#[cfg_attr(miri, ignore)]`"
    correct: true
  - text: "Nothing: Miri found undefined behaviour in the file reading"
    why: "It's an \"unsupported operation\", not undefined behaviour: Miri refuses to touch the system unless told to."
  - text: "Run it with `-Zmiri-ignore-leaks`"
    why: "That turns off the leak check, not isolation."
explain: "Miri's README suggests `#[cfg_attr(miri, ignore)]` for tests that \"do things Miri does not support\"."
```

```command
id: ignore-leaks
question: "Run the binary under Miri with its leak check turned off."
accept: [MIRIFLAGS=-Zmiri-ignore-leaks cargo +nightly miri run]
pattern: '^MIRIFLAGS=("-Zmiri-ignore-leaks"|''-Zmiri-ignore-leaks''|-Zmiri-ignore-leaks) cargo \+nightly miri run( -q)?$'
placeholder: MIRIFLAGS=…
```

## Practice

```task
id: levels
title: Decode a byte without transmute
goal: |
  `~/lab/levels` is a library with a `Level` enum, `Debug = 1`, `Info = 2`, `Warn = 3` and `Error = 4`, and `decode(byte)`, which turns a byte from a log file's header into a `Level`. It uses `transmute`, so a byte that isn't 1 to 4 makes an invalid enum.

  Make `decode` return `Option<Level>`: `Some` for the four tags, and `None` for any other byte, with no `unsafe` and no `transmute`.
hints:
  - "A `match` on the byte, with one arm per tag and `_ => None`, is all it takes."
  - "`Level::Warn as u8` is 3, so the tests can check both directions."
  - "With the original `decode`, a debug build stops on \"trying to construct an enum from an invalid value\", and the tests can't finish."
folder: /home/learner/lab/levels
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/levels/Cargo.toml ]; then
    pkg /home/learner/lab/levels
    cat > /home/learner/lab/levels/src/lib.rs <<'RS'
  /// How serious a log entry is, as the header byte stores it.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  #[repr(u8)]
  pub enum Level {
      Debug = 1,
      Info = 2,
      Warn = 3,
      Error = 4,
  }

  /// The level a header byte stands for.
  pub fn decode(byte: u8) -> Level {
      unsafe { std::mem::transmute(byte) }
  }
  RS
  fi
checks:
  - name: decode returns the four levels, and None for other bytes
    run: |
      sy-test /home/learner/lab/levels <<'RS'
      use levels::{decode, Level};

      #[test]
      fn tags() {
          assert_eq!(decode(1), Some(Level::Debug));
          assert_eq!(decode(2), Some(Level::Info));
          assert_eq!(decode(3), Some(Level::Warn));
          assert_eq!(decode(4), Some(Level::Error));
          for level in [Level::Debug, Level::Info, Level::Warn, Level::Error] {
              assert_eq!(decode(level as u8), Some(level));
          }
      }

      #[test]
      fn other_bytes() {
          for byte in [0, 5, 9, 128, 255] {
              assert_eq!(decode(byte), None, "byte {byte}");
          }
      }
      RS
    expect: ok
    timeout: 120
  - name: No transmute or unsafe is left
    run: grep -c -E 'transmute|unsafe' /home/learner/lab/levels/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/levels
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/levels
  cat > src/lib.rs <<'RS'
  /// How serious a log entry is, as the header byte stores it.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  #[repr(u8)]
  pub enum Level {
      Debug = 1,
      Info = 2,
      Warn = 3,
      Error = 4,
  }

  /// The level a header byte stands for, or `None` if it stands for none.
  pub fn decode(byte: u8) -> Option<Level> {
      match byte {
          1 => Some(Level::Debug),
          2 => Some(Level::Info),
          3 => Some(Level::Warn),
          4 => Some(Level::Error),
          _ => None,
      }
  }
  RS
  cargo build
```

```task
id: tally
title: A data race Miri finds
goal: |
  `~/lab/tally` is a library with `total(items, threads)`, which adds up `items` on `threads` scoped threads, each taking a share. The threads add into a `static mut TOTAL`, through a raw pointer, at the same time: a data race. The crate's own test, in `src/lib.rs`, passes with `cargo test`, and `cargo +nightly miri test` stops on it.

  Remove the data race and the `static mut`: let each thread add up its own share, and add up what the threads return. Keep the crate's test, and make it pass under Miri.
hints:
  - "`thread::scope` lets the threads borrow `items`, and `s.spawn(...)` returns a handle whose `join()` gives the closure's return value."
  - "Collect the handles into a `Vec` first, then join them: joining each one as it's spawned runs the threads one after another."
  - "`items.chunks(n)` with `n = items.len().div_ceil(threads).max(1)` gives at most `threads` shares, and no empty ones."
folder: /home/learner/lab/tally
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tally/Cargo.toml ]; then
    pkg /home/learner/lab/tally
    cat > /home/learner/lab/tally/src/lib.rs <<'RS'
  use std::thread;

  static mut TOTAL: u64 = 0;

  /// The sum of `items`, added up on `threads` threads, each taking a share of them.
  pub fn total(items: &[u64], threads: usize) -> u64 {
      let share = items.len().div_ceil(threads.max(1)).max(1);
      unsafe { *(&raw mut TOTAL) = 0 };
      thread::scope(|s| {
          for chunk in items.chunks(share) {
              s.spawn(move || {
                  for item in chunk {
                      unsafe { *(&raw mut TOTAL) += item };
                  }
              });
          }
      });
      unsafe { *(&raw const TOTAL) }
  }

  #[cfg(test)]
  mod tests {
      use super::total;

      #[test]
      fn adds_up() {
          let items: Vec<u64> = (1..=40).collect();
          assert_eq!(total(&items, 4), 820);
      }
  }
  RS
  fi
checks:
  - name: total adds up any input on any number of threads
    run: |
      sy-test /home/learner/lab/tally <<'RS'
      use tally::total;

      #[test]
      fn sums() {
          let items: Vec<u64> = (1..=10_000).collect();
          for threads in [1, 2, 3, 4, 7, 16] {
              assert_eq!(total(&items, threads), 50_005_000, "{threads} threads");
          }
      }

      #[test]
      fn short_inputs() {
          assert_eq!(total(&[], 4), 0);
          assert_eq!(total(&[9], 4), 9);
          assert_eq!(total(&[1, 2, 3], 8), 6);
          assert_eq!(total(&[5, 5], 0), 10);
      }
      RS
    expect: ok
    timeout: 120
  - name: No static mut is left
    run: grep -c 'static mut' /home/learner/lab/tally/src/lib.rs
    expect: "0"
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/tally && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/tally
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/tally
  cat > src/lib.rs <<'RS'
  use std::thread;

  /// The sum of `items`, added up on `threads` threads, each taking a share of them.
  pub fn total(items: &[u64], threads: usize) -> u64 {
      let share = items.len().div_ceil(threads.max(1)).max(1);
      thread::scope(|s| {
          let handles: Vec<_> = items
              .chunks(share)
              .map(|chunk| s.spawn(move || chunk.iter().sum::<u64>()))
              .collect();
          handles
              .into_iter()
              .map(|handle| handle.join().unwrap())
              .sum()
      })
  }

  #[cfg(test)]
  mod tests {
      use super::total;

      #[test]
      fn adds_up() {
          let items: Vec<u64> = (1..=40).collect();
          assert_eq!(total(&items, 4), 820);
      }
  }
  RS
  cargo build
```
