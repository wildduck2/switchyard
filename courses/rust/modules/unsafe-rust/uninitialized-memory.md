---
id: uninitialized-memory
title: "Uninitialized memory"
summary: "Safe Rust never lets a program read a variable before it's written, and tracks at run time, with drop flags, which variables need dropping. Unsafe code that handles memory before it holds a value uses `MaybeUninit`. This lesson writes into it with `write`, never `=`, builds arrays and structs a piece at a time, and sees what `mem::zeroed` and a panic halfway through do."
minutes: 50
objectives:
  - "Explain how the compiler checks initialization, and how drop flags decide at run time whether to drop"
  - "Use `MaybeUninit<T>`: `uninit`, `write`, `as_mut_ptr`, `assume_init` and `assume_init_drop`"
  - "Initialize memory with `write` or `ptr::write`, and say why `=` on uninitialized memory is undefined behaviour"
  - "Initialize an array element by element and a struct field by field, with `&raw mut` for fields"
  - "Tell when zeroed memory is a valid value, and when it isn't"
sources:
  - title: "The Rustonomicon, Checked Uninitialized Memory"
    url: https://doc.rust-lang.org/nomicon/checked-uninit.html
  - title: "The Rustonomicon, Drop Flags"
    url: https://doc.rust-lang.org/nomicon/drop-flags.html
  - title: "The Rustonomicon, Unchecked Uninitialized Memory"
    url: https://doc.rust-lang.org/nomicon/unchecked-uninit.html
  - title: "std::mem::MaybeUninit"
    url: https://doc.rust-lang.org/std/mem/union.MaybeUninit.html
resources:
  - title: "\"What The Hardware Does\" is not What Your Program Does: Uninitialized Memory"
    url: https://www.ralfj.de/blog/2019/07/14/uninit.html
    kind: article
    note: "Why uninitialized memory isn't \"whatever bytes were there\", and why even an uninitialized integer is undefined behaviour."
---

## Checked initialization

The Rustonomicon: "Like C, all stack variables in Rust are uninitialized until a value is explicitly assigned to them. Unlike C, Rust statically prevents you from ever reading them until you do". `~/lab/uninit` is a binary for trying it. A variable may be declared first and assigned later, once on every path:

```console runnable
$ cargo new uninit
    Creating binary (application) `uninit` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let x: i32;
    if std::env::args().count() > 1 {
        x = 1;
    } else {
        x = 2;
    }
    println!("{x}");
}
$ cargo run -q
2
```

- `x` isn't `mut`: each path assigns it exactly once, so it's still assigned only once. The run has no arguments, so the `else` path set it to 2.

Leave one path out:

```console runnable
$ cat src/main.rs
fn main() {
    let x: i32;
    if std::env::args().count() > 1 {
        x = 1;
    }
    println!("{x}");
}
$ cargo build -q
error[E0381]: used binding `x` is possibly-uninitialized
 --> src/main.rs:6:16
  |
2 |     let x: i32;
  |         - binding declared here but left uninitialized
3 |     if std::env::args().count() > 1 {
  |        ---------------------------- if this `if` condition is `false`, `x` is not initialized
4 |         x = 1;
5 |     }
  |      - an `else` arm might be missing here, initializing `x`
6 |     println!("{x}");
  |                ^ `x` used here but it is possibly-uninitialized
  |
  = note: when checking initialization, the compiler describes possible control-flow paths without evaluating whether branch conditions can actually have the values shown

For more information about this error, try `rustc --explain E0381`.
error: could not compile `uninit` (bin "uninit") due to 1 previous error
```

- E0381: "used binding `x` is possibly-uninitialized", and the labels name the path: "if this `if` condition is `false`, `x` is not initialized".
- The note: "the compiler describes possible control-flow paths without evaluating whether branch conditions can actually have the values shown". The check looks at the shape of the code, not at values, so even `if true` without an `else` fails it.

A move uninitializes too: after `let z = y;` for a `Box`, `y` is "logically uninitialized", and reading it is the familiar E0382.

## Drop flags

Initialization can depend on the run, and the compiler has to know whether to drop a variable at the end of its scope. The Rustonomicon: "It turns out that Rust actually tracks whether a type should be dropped or not at runtime. As a variable becomes initialized and uninitialized, a drop flag for that variable is toggled."

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let x;
    if std::env::args().count() > 1 {
        x = Noisy("x");
        println!("x is {}", x.0);
    }
    let mut y = Noisy("y1");
    println!("y is {}", y.0);
    y = Noisy("y2");
    println!("y is {}", y.0);
    println!("end of main");
}
$ cargo run -q
y is y1
drop y1
y is y2
end of main
drop y2
$ cargo run -q -- set
x is x
y is y1
drop y1
y is y2
end of main
drop y2
drop x
```

- Without arguments, `x` is never set, and nothing is dropped for it.
- With `set`, `x` is set, and "drop x" comes last: locals are dropped in reverse order, and `x` was declared first. The same code drops `x` or doesn't, which needs a flag on the stack, set when `x` was assigned.
- `y = Noisy("y2")` drops the old value first: "drop y1" comes before "y is y2". Assigning to an initialized variable drops what it held. `y` is always initialized there, so that one needs no flag: "it is often the case that a value's initialization state can be statically known at every point in the program."

The Rustonomicon on the two kinds of assignment: "assigning through a dereference unconditionally drops, and assigning in a let unconditionally doesn't drop". The first is what goes wrong in unsafe code.

## MaybeUninit

Unsafe code sometimes needs memory before it has a value: a buffer filled in a loop, an array built element by element, a struct filled in field by field. `MaybeUninit<T>` is that memory. The docs: "You can think of MaybeUninit<T> as being a bit like Option<T> but without any of the run-time tracking and without any of the safety checks." It never drops what it holds, and it's the programmer's job to know when it holds a `T`.

The mistake the Rustonomicon warns about, `=` through a pointer to uninitialized memory:

```console runnable
$ cat src/main.rs
use std::mem::MaybeUninit;

fn main() {
    let mut slot = MaybeUninit::<String>::uninit();
    unsafe { *slot.as_mut_ptr() = String::from("hello") };
    let s = unsafe { slot.assume_init() };
    println!("{s}");
}
$ cargo run -q
free(): invalid pointer
Aborted
$ cargo +nightly miri run -q
error: Undefined Behavior: reading memory at alloc211[0x8..0x10], but memory is uninitialized at [0x8..0x10], and this operation requires initialized memory
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:635:9
    |
635 |         self.ptr.cast()
    |         ^^^^^^^^ Undefined Behavior occurred here
    |
    = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
    = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
    = note: stack backtrace:
            0: alloc::raw_vec::RawVecInner::non_null::<u8>
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:635:9: 635:17
            …
            7: main
                at src/main.rs:5:14: 5:32

Uninitialized memory occurred at alloc211[0x8..0x10], in this allocation:
alloc211 (stack variable, size: 24, align: 8) {
    0x00 │ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ __ │ ░░░░░░░░░░░░░░░░
    0x10 │ __ __ __ __ __ __ __ __                         │ ░░░░░░░░
}

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `MaybeUninit::<String>::uninit()` is room for a `String`, 24 bytes, not yet written.
- `*slot.as_mut_ptr() = String::from("hello")` assigns through a dereference, which "unconditionally drops": it drops the `String` that's supposed to be there first. There isn't one. The drop reads 24 bytes of whatever was on the stack as a pointer, a capacity and a length, and frees the pointer: "free(): invalid pointer", and glibc aborts.
- Miri: "reading memory at alloc211[0x8..0x10], but memory is uninitialized", and its dump of the 24-byte "stack variable" is all `__`. The backtrace ends at line 5, the assignment.

Write without dropping:

```console runnable
$ cat src/main.rs
use std::mem::MaybeUninit;

fn main() {
    let mut slot = MaybeUninit::<String>::uninit();
    slot.write(String::from("hello"));
    // SAFETY: write initialized the slot
    let s = unsafe { slot.assume_init() };
    println!("{s}");
}
$ cargo run -q
hello
$ cargo +nightly miri run -q
hello
```

- `MaybeUninit::write` moves the value in and drops nothing. `ptr::write`, from lesson 2, does the same through a raw pointer.
- `assume_init()` turns the `MaybeUninit<String>` into the `String`. It's `unsafe`: "Extract the initialized data -- this is only allowed *after* properly initializing `x`!" The `SAFETY` comment says why it is.

## Zeroed isn't initialized

`mem::zeroed()`, and `MaybeUninit::zeroed()`, give memory whose bytes are all 0. That's a valid value for some types and not others:

```console runnable
$ cat src/main.rs
use std::mem::{self, MaybeUninit};

fn main() {
    let counts: [u64; 4] = unsafe { MaybeUninit::zeroed().assume_init() };
    println!("{counts:?}");
    let r: &i32 = unsafe { mem::zeroed() };
    println!("{r}");
}
$ cargo run -q
warning: the type `&i32` does not permit zero-initialization
 --> src/main.rs:6:28
  |
6 |     let r: &i32 = unsafe { mem::zeroed() };
  |                            ^^^^^^^^^^^^^
  |                            |
  |                            this code causes undefined behavior when executed
  |                            help: use `MaybeUninit<T>` instead, and only call `assume_init` after initialization is done
  |
  = note: references must be non-null
  = note: `#[warn(invalid_value)]` on by default

[0, 0, 0, 0]

thread 'main' (35775) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:225:5:
attempted to zero-initialize type `&i32`, which is invalid
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
thread caused non-unwinding panic. aborting.
Aborted
```

- `[u64; 4]` of zeros is four 0s, a valid value, and prints `[0, 0, 0, 0]`.
- `&i32` of zeros is a null reference. The lint `invalid_value` warns: "the type `&i32` does not permit zero-initialization", and "references must be non-null". The docs: "zero-initializing a variable of reference type causes instantaneous undefined behavior, no matter whether that reference ever gets used to access memory".
- The run panics at `mem::zeroed`, "attempted to zero-initialize type `&i32`, which is invalid", and aborts. `mem::zeroed` checks for some types that zeros can never be, and panics rather than make one. The check is a courtesy, not a guarantee: the rule is the type's.

All-uninitialized bytes are worse than zeros: "uninitialized memory is special in that it does not have a fixed value (“fixed” meaning “it won’t change without being written to”). Reading the same uninitialized byte multiple times can give different results." Lesson 3's uninitialized `i32` was undefined for that reason.

## Arrays, element by element

Safe Rust initializes an array all at once, `[value; N]` or a list. `MaybeUninit` fills one in a loop:

```console runnable
$ cat src/main.rs
use std::mem::{self, MaybeUninit};

const SIZE: usize = 4;

fn main() {
    let mut names = [const { MaybeUninit::<String>::uninit() }; SIZE];
    for (i, name) in names.iter_mut().enumerate() {
        name.write(format!("name {i}"));
    }
    // SAFETY: the loop wrote every element, and [MaybeUninit<String>; 4] has the layout of
    // [String; 4]
    let names = unsafe { mem::transmute::<[MaybeUninit<String>; SIZE], [String; SIZE]>(names) };
    println!("{names:?}");
}
$ cargo run -q
["name 0", "name 1", "name 2", "name 3"]
$ cargo +nightly miri run -q
["name 0", "name 1", "name 2", "name 3"]
```

- `[const { MaybeUninit::<String>::uninit() }; SIZE]` is an array of four uninitialized slots. `[expr; N]` copies a value, and `MaybeUninit<String>` isn't `Copy`, so the `const { }` block makes one fresh slot per element.
- `name.write(...)` fills each slot. Assigning `*name = MaybeUninit::new(...)` would be fine too: the old value is a `MaybeUninit`, and dropping one does nothing.
- `mem::transmute` turns `[MaybeUninit<String>; 4]` into `[String; 4]`. The Rustonomicon: "This transmute is legal because in memory, MaybeUninit<T> looks the same as T." That holds for arrays, not for every container: "in general, Container<MaybeUninit<T>>> does not look the same as Container<T>!"
- Miri prints the same four names.

A panic halfway through:

```console runnable
$ cat src/main.rs
use std::mem::MaybeUninit;
use std::panic;

fn main() {
    let result = panic::catch_unwind(|| {
        let mut names = [const { MaybeUninit::<String>::uninit() }; 4];
        for (i, name) in names.iter_mut().enumerate() {
            assert!(i < 2, "no name for {i}");
            name.write(format!("name {i}"));
        }
    });
    println!("panicked: {}", result.is_err());
}
$ cargo run -q

thread 'main' (35874) panicked at src/main.rs:8:13:
no name for 2
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
panicked: true
$ cargo +nightly miri run -q

thread 'main' (1000) panicked at src/main.rs:8:13:
no name for 2
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: in Miri, you may have to set `MIRIFLAGS=-Zmiri-env-forward=RUST_BACKTRACE` for the environment variable to have an effect
panicked: true
error: memory leaked: alloc564 (Rust heap, size: 10, align: 1), allocated here:
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:485:41
    |
485 |             AllocInit::Uninitialized => alloc.allocate(layout),
    |                                         ^^^^^^^^^^^^^^^^^^^^^^
    |
    = note: stack backtrace:
            0: alloc::raw_vec::RawVecInner::try_allocate_in
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:485:41: 485:63
            …
            14: main
                at src/main.rs:5:18: 11:7

error: memory leaked: alloc317 (Rust heap, size: 10, align: 1), allocated here:
   --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:485:41
    |
485 |             AllocInit::Uninitialized => alloc.allocate(layout),
    |                                         ^^^^^^^^^^^^^^^^^^^^^^
    |
    = note: stack backtrace:
            0: alloc::raw_vec::RawVecInner::try_allocate_in
                at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:485:41: 485:63
            …
            14: main
                at src/main.rs:5:18: 11:7

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

note: set `MIRIFLAGS=-Zmiri-ignore-leaks` to disable this check

error: aborting due to 2 previous errors
```

- The loop writes two names, then the `assert!` panics on the third. The array of `MaybeUninit` is dropped while unwinding, and drops none of them.
- Miri reports two leaks, 10 bytes each, "name 0" and "name 1"'s buffers. A leak, not a double free or a drop of garbage: "Dropping a `MaybeUninit` does nothing, so if there is a panic during this loop, we have a memory leak, but there is no memory safety issue." To drop them, the code would count what it wrote, and call `assume_init_drop` on those, which is what a collection's `Drop` does.

## Structs, field by field

A struct's fields are reached through a pointer to the struct, without making a reference to uninitialized memory. The Rustonomicon: "It is illegal to construct a reference to uninitialized data". `&raw mut` makes a pointer to a field directly:

```console runnable
$ cat src/main.rs
use std::mem::MaybeUninit;

#[derive(Debug)]
struct Account {
    name: String,
    active: bool,
}

fn main() {
    let mut uninit = MaybeUninit::<Account>::uninit();
    let ptr = uninit.as_mut_ptr();
    // SAFETY: ptr is valid for writes, and &raw mut makes a pointer to each field without a
    // reference to uninitialized memory. write drops nothing
    unsafe {
        (&raw mut (*ptr).name).write(String::from("ada"));
        (&raw mut (*ptr).active).write(true);
    }
    // SAFETY: both fields are initialized
    let account = unsafe { uninit.assume_init() };
    println!("{account:?}");
}
$ cargo run -q
Account { name: "ada", active: true }
$ cargo +nightly miri run -q
Account { name: "ada", active: true }
```

- `uninit.as_mut_ptr()` is a `*mut Account`. `&raw mut (*ptr).name` is a `*mut String` to the `name` field, with no `&mut` made on the way. `&mut (*ptr).name` would be a reference to an uninitialized `String`.
- `write` fills each field. Once both are, `assume_init()` gives the `Account`.
- The padding between fields is never written, and needn't be: "padding bytes do not have to be initialized."

## Layout

`MaybeUninit<T>` has `T`'s size: "MaybeUninit<T> is guaranteed to have the same size, alignment, and ABI as T". It doesn't keep `T`'s niches:

```console runnable
$ cat src/main.rs
use std::mem::MaybeUninit;

fn main() {
    println!("{}", size_of::<MaybeUninit<u64>>());
    println!("{}", size_of::<Option<bool>>());
    println!("{}", size_of::<Option<MaybeUninit<bool>>>());
    println!("{}", size_of::<Option<Box<u8>>>());
    println!("{}", size_of::<Option<MaybeUninit<Box<u8>>>>());
}
$ cargo run -q
8
1
2
8
16
```

- `MaybeUninit<u64>` is 8 bytes, like `u64`.
- `Option<bool>` is 1 byte: `None` uses a byte value a `bool` never has. `Option<MaybeUninit<bool>>` is 2: an uninitialized `bool` may hold any byte, so there's no spare value.
- `Option<Box<u8>>` is 8, `None` being the null pointer a `Box` never is. `Option<MaybeUninit<Box<u8>>>` is 16. The docs: "because any bit value is valid for a MaybeUninit<T> the compiler can’t apply non-zero/niche-filling optimizations, potentially resulting in a larger size".

## Check yourself

```quiz
id: deferred
question: "`let x: i32; if a { x = 1; } else { x = 2; } println!(\"{x}\");` Does it compile without `mut`?"
options:
  - text: "Yes: every path assigns `x` exactly once before it's read"
    correct: true
  - text: "No: a variable assigned after its `let` has to be `mut`"
    why: "`mut` is for a second assignment. Here each path has one, and the run printed 2."
  - text: "Only if `a` is a constant the compiler can evaluate"
    why: "The check doesn't evaluate conditions: \"without evaluating whether branch conditions can actually have the values shown\"."
explain: "Leave the `else` out, and it's E0381, \"possibly-uninitialized\"."
```

```quiz
id: drop-flag
question: "`let x; if cond { x = Noisy(\"x\"); }` How does the program know whether to drop `x` at the end of the scope?"
options:
  - text: "A drop flag on the stack, set when `x` is assigned, checked at the end of the scope"
    correct: true
  - text: "It always drops `x`, and dropping an unassigned variable does nothing"
    why: "An unassigned `x` holds no value, and dropping garbage is undefined. Without `set`, nothing was dropped for `x`."
  - text: "The compiler decides at compile time"
    why: "It can't: `cond` is known only at run time. Where it can, it does without the flag."
explain: "\"As a variable becomes initialized and uninitialized, a drop flag for that variable is toggled.\""
```

```quiz
id: assign
question: "`*slot.as_mut_ptr() = String::from(\"hello\")` on an uninitialized `MaybeUninit<String>`. What happens?"
options:
  - text: "The assignment drops the `String` it expects to find there, which is garbage"
    correct: true
  - text: "Nothing wrong: `MaybeUninit` never drops"
    why: "The `MaybeUninit` doesn't, but `as_mut_ptr` gives a `*mut String`, and assigning through it drops a `String`. The run aborted: \"free(): invalid pointer\"."
  - text: "It fails to compile"
    why: "It compiles: the dereference is in an `unsafe` block. Miri reported \"memory is uninitialized\"."
explain: "\"assigning through a dereference unconditionally drops\". `slot.write(...)` or `ptr::write` drop nothing."
```

```quiz
id: assume-init
question: "When is `assume_init()` allowed?"
options:
  - text: "Once the `MaybeUninit<T>` holds a valid `T`"
    correct: true
  - text: "Any time, since it's only a type change"
    why: "Making a `T` from memory that isn't one is producing an invalid value, which lesson 3 showed is immediate undefined behaviour."
  - text: "Only if `T` has no `Drop`"
    why: "`Drop` doesn't matter. An uninitialized `i32` is just as undefined."
explain: "\"Extract the initialized data -- this is only allowed *after* properly initializing `x`!\""
```

```quiz
id: zeroed
question: "Which of these is a valid value made with `mem::zeroed()`?"
options:
  - text: "`[u64; 4]`"
    correct: true
  - text: "`&i32`"
    why: "A null reference: \"references must be non-null\". The run panicked: \"attempted to zero-initialize type `&i32`, which is invalid\"."
  - text: "`Box<u8>`"
    why: "A `Box` is never null either. `Option<Box<u8>>` uses the null pointer for `None`."
explain: "Zeros are valid for integers, floats, raw pointers and arrays and structs of them."
```

```quiz
id: panic
question: "An array of `MaybeUninit<String>` is half filled when a panic unwinds through it. What happens to the strings written so far?"
options:
  - text: "They leak: dropping a `MaybeUninit` drops nothing"
    correct: true
  - text: "They're dropped, along with the garbage in the other slots"
    why: "`MaybeUninit` has no drop glue for its contents. Miri reported \"memory leaked\" twice, no undefined behaviour."
  - text: "They're dropped, and the others aren't, thanks to drop flags"
    why: "Drop flags are for variables the compiler tracks. The slots of an array of `MaybeUninit` aren't, so code that wants them dropped has to count them."
explain: "A leak is safe. A drop of an uninitialized slot wouldn't be."
```

```quiz
id: field
question: "How do you get a pointer to a field of a `MaybeUninit<Account>`?"
options:
  - text: "`&raw mut (*ptr).name`, with `ptr = uninit.as_mut_ptr()`"
    correct: true
  - text: "`&mut (*ptr).name as *mut String`"
    why: "That makes a `&mut String` to uninitialized memory first. \"It is illegal to construct a reference to uninitialized data\"."
  - text: "`&mut uninit.assume_init_mut().name`"
    why: "`assume_init_mut` claims the whole `Account` is initialized, which it isn't yet."
explain: "`&raw mut` makes the raw pointer directly, with no reference in between."
```

```quiz
id: niche
question: "Why is `Option<MaybeUninit<bool>>` 2 bytes, when `Option<bool>` is 1?"
options:
  - text: "A `MaybeUninit<bool>` may hold any byte, so there's no byte value left over for `None`"
    correct: true
  - text: "`MaybeUninit<bool>` is 2 bytes"
    why: "\"MaybeUninit<T> is guaranteed to have the same size, alignment, and ABI as T\": 1 byte."
  - text: "`Option` always adds a byte for its tag"
    why: "`Option<bool>` is 1 byte and `Option<Box<u8>>` is 8: both store `None` in a value the type never has."
explain: "\"because any bit value is valid for a MaybeUninit<T> the compiler can’t apply non-zero/niche-filling optimizations\"."
```

```command
id: ignore-leaks-test
question: "Run the current package's tests under Miri with its leak check turned off."
accept: [MIRIFLAGS=-Zmiri-ignore-leaks cargo +nightly miri test]
pattern: '^MIRIFLAGS=("-Zmiri-ignore-leaks"|''-Zmiri-ignore-leaks''|-Zmiri-ignore-leaks) cargo \+nightly miri test( -q)?$'
placeholder: MIRIFLAGS=…
```

## Practice

```task
id: build-array
title: Build an array from a function
goal: |
  `~/lab/build-array` is a library with `build_array(f)`, which makes an array of `N` elements, the `i`th being `f(i)`, calling `f` for `0`, `1`, … in order. It starts from `mem::zeroed()` and assigns each element, which works for numbers. For a `String` it panics, and the crate's test, in `src/lib.rs`, fails.

  Rewrite it with an array of `MaybeUninit<T>`: write each element, then turn the array into a `[T; N]`. It has to work for any `T` and any `N`, `0` too, and the crate's test has to pass under Miri.
hints:
  - "`[const { MaybeUninit::<T>::uninit() }; N]` makes the array, and `slot.write(f(i))` fills a slot without dropping anything."
  - "`mem::transmute` can't see that `[MaybeUninit<T>; N]` and `[T; N]` have one size when `T` and `N` are generic. Read the array out through a cast pointer instead: `items.as_ptr().cast::<[T; N]>().read()`."
  - "If `f` panics halfway, the slots already written leak. That's safe, and the check accepts it."
folder: /home/learner/lab/build-array
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/build-array/Cargo.toml ]; then
    pkg /home/learner/lab/build-array
    cat > /home/learner/lab/build-array/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::mem;

  /// An array of `N` elements, the `i`th being `f(i)`, with `f` called for `0`, `1`, … in order.
  pub fn build_array<T, const N: usize>(mut f: impl FnMut(usize) -> T) -> [T; N] {
      // SAFETY: every element is assigned below, before the array is returned
      let mut items: [T; N] = unsafe { mem::zeroed() };
      for (i, item) in items.iter_mut().enumerate() {
          *item = f(i);
      }
      items
  }

  #[cfg(test)]
  mod tests {
      use super::build_array;

      #[test]
      fn names() {
          let names: [String; 3] = build_array(|i| format!("name {i}"));
          assert_eq!(names, ["name 0", "name 1", "name 2"]);
      }
  }
  RS
  fi
checks:
  - name: build_array works for any type and length
    run: |
      sy-test /home/learner/lab/build-array <<'RS'
      use build_array::build_array;

      #[test]
      fn numbers_and_boxes() {
          let squares: [u64; 5] = build_array(|i| (i * i) as u64);
          assert_eq!(squares, [0, 1, 4, 9, 16]);
          let boxes: [Box<usize>; 4] = build_array(Box::new);
          assert_eq!(boxes.map(|b| *b), [0, 1, 2, 3]);
          let empty: [String; 0] = build_array(|_| unreachable!());
          assert!(empty.is_empty());
      }

      #[test]
      fn calls_in_order() {
          let mut calls = Vec::new();
          let words: [String; 4] = build_array(|i| {
              calls.push(i);
              "ab".repeat(i)
          });
          assert_eq!(calls, [0, 1, 2, 3]);
          assert_eq!(words, ["", "ab", "abab", "ababab"]);
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/build-array && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: The array is built from MaybeUninit, not zeroed
    run: grep -q 'MaybeUninit' /home/learner/lab/build-array/src/lib.rs && grep -c -E 'zeroed|from_fn' /home/learner/lab/build-array/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/build-array
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/build-array
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::mem::MaybeUninit;

  /// An array of `N` elements, the `i`th being `f(i)`, with `f` called for `0`, `1`, … in order.
  pub fn build_array<T, const N: usize>(mut f: impl FnMut(usize) -> T) -> [T; N] {
      let mut items = [const { MaybeUninit::<T>::uninit() }; N];
      for (i, item) in items.iter_mut().enumerate() {
          item.write(f(i));
      }
      // SAFETY: the loop wrote every element, and [MaybeUninit<T>; N] has the layout of [T; N].
      // items is an array of MaybeUninit, so it drops nothing, and each element is owned once
      unsafe { items.as_ptr().cast::<[T; N]>().read() }
  }

  #[cfg(test)]
  mod tests {
      use super::build_array;

      #[test]
      fn names() {
          let names: [String; 3] = build_array(|i| format!("name {i}"));
          assert_eq!(names, ["name 0", "name 1", "name 2"]);
      }
  }
  RS
  cargo build
```

```task
id: slots
title: Drop what was written
goal: |
  `~/lab/slots` is a library with `Slots<T, N>`, up to `N` values kept inline in an array of `MaybeUninit<T>`, with `push`, `pop` and `as_slice`. `len` counts the slots that hold a value. The crate's test, in `src/lib.rs`, passes with `cargo test`, and `cargo +nightly miri test` reports a leak: `Slots` has no `Drop`, and the values in it are never dropped.

  Implement `Drop` for `Slots`, so that every value it holds is dropped exactly once: the first `len` slots, and none of the others. The crate's test has to pass under Miri, leak check on.
hints:
  - "`len` is the struct's own drop flag: it says which slots are initialized, the way the compiler's flags do for variables."
  - "`self.items[..self.len]` are the initialized slots, and `assume_init_drop()` drops the value in one."
  - "Slots past `len` are uninitialized, or hold a value that `pop` already read out. Dropping either is undefined."
folder: /home/learner/lab/slots
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/slots/Cargo.toml ]; then
    pkg /home/learner/lab/slots
    cat > /home/learner/lab/slots/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::mem::MaybeUninit;

  /// Up to `N` values, kept inline, without a heap allocation.
  pub struct Slots<T, const N: usize> {
      items: [MaybeUninit<T>; N],
      len: usize,
  }

  impl<T, const N: usize> Slots<T, N> {
      /// No values yet.
      pub fn new() -> Self {
          Slots {
              items: [const { MaybeUninit::uninit() }; N],
              len: 0,
          }
      }

      /// How many values there are.
      pub fn len(&self) -> usize {
          self.len
      }

      /// Whether there are none.
      pub fn is_empty(&self) -> bool {
          self.len == 0
      }

      /// Adds `value` at the end, or gives it back if all `N` slots are taken.
      pub fn push(&mut self, value: T) -> Result<(), T> {
          if self.len == N {
              return Err(value);
          }
          self.items[self.len].write(value);
          self.len += 1;
          Ok(())
      }

      /// Removes the last value.
      pub fn pop(&mut self) -> Option<T> {
          if self.len == 0 {
              return None;
          }
          self.len -= 1;
          // SAFETY: push wrote the slot at len, and len no longer counts it, so it's read out once
          Some(unsafe { self.items[self.len].assume_init_read() })
      }

      /// The values, in the order they were pushed.
      pub fn as_slice(&self) -> &[T] {
          // SAFETY: the first len slots are initialized, and MaybeUninit<T> has the layout of T
          unsafe { std::slice::from_raw_parts(self.items.as_ptr().cast::<T>(), self.len) }
      }
  }

  impl<T, const N: usize> Default for Slots<T, N> {
      fn default() -> Self {
          Self::new()
      }
  }

  #[cfg(test)]
  mod tests {
      use super::Slots;

      #[test]
      fn keeps_strings() {
          let mut slots = Slots::<String, 3>::new();
          slots.push(String::from("ada")).unwrap();
          slots.push(String::from("grace")).unwrap();
          slots.push(String::from("barbara")).unwrap();
          assert_eq!(slots.push(String::from("full")), Err(String::from("full")));
          assert_eq!(slots.pop().as_deref(), Some("barbara"));
          assert_eq!(slots.as_slice(), ["ada", "grace"]);
      }
  }
  RS
  fi
checks:
  - name: Every value is dropped exactly once
    run: |
      sy-test /home/learner/lab/slots <<'RS'
      use slots::Slots;
      use std::rc::Rc;

      #[test]
      fn drops_what_it_holds() {
          let token = Rc::new(());
          let mut slots = Slots::<Rc<()>, 4>::new();
          for _ in 0..3 {
              slots.push(Rc::clone(&token)).unwrap();
          }
          assert_eq!(Rc::strong_count(&token), 4);
          drop(slots.pop());
          assert_eq!(Rc::strong_count(&token), 3);
          drop(slots);
          assert_eq!(Rc::strong_count(&token), 1);
      }

      #[test]
      fn full_and_empty() {
          let token = Rc::new(());
          let mut slots = Slots::<Rc<()>, 2>::new();
          slots.push(Rc::clone(&token)).unwrap();
          slots.push(Rc::clone(&token)).unwrap();
          assert!(slots.push(Rc::clone(&token)).is_err());
          while slots.pop().is_some() {}
          slots.push(Rc::clone(&token)).unwrap();
          drop(slots);
          assert_eq!(Rc::strong_count(&token), 1);
          drop(Slots::<Rc<()>, 0>::new());
          drop(Slots::<String, 5>::new());
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's test passes under Miri, with no leak
    run: |
      cd /home/learner/lab/slots && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]|memory leaked'
    expect: "1"
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/slots
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/slots
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::mem::MaybeUninit;

  /// Up to `N` values, kept inline, without a heap allocation.
  pub struct Slots<T, const N: usize> {
      items: [MaybeUninit<T>; N],
      len: usize,
  }

  impl<T, const N: usize> Slots<T, N> {
      /// No values yet.
      pub fn new() -> Self {
          Slots {
              items: [const { MaybeUninit::uninit() }; N],
              len: 0,
          }
      }

      /// How many values there are.
      pub fn len(&self) -> usize {
          self.len
      }

      /// Whether there are none.
      pub fn is_empty(&self) -> bool {
          self.len == 0
      }

      /// Adds `value` at the end, or gives it back if all `N` slots are taken.
      pub fn push(&mut self, value: T) -> Result<(), T> {
          if self.len == N {
              return Err(value);
          }
          self.items[self.len].write(value);
          self.len += 1;
          Ok(())
      }

      /// Removes the last value.
      pub fn pop(&mut self) -> Option<T> {
          if self.len == 0 {
              return None;
          }
          self.len -= 1;
          // SAFETY: push wrote the slot at len, and len no longer counts it, so it's read out once
          Some(unsafe { self.items[self.len].assume_init_read() })
      }

      /// The values, in the order they were pushed.
      pub fn as_slice(&self) -> &[T] {
          // SAFETY: the first len slots are initialized, and MaybeUninit<T> has the layout of T
          unsafe { std::slice::from_raw_parts(self.items.as_ptr().cast::<T>(), self.len) }
      }
  }

  impl<T, const N: usize> Default for Slots<T, N> {
      fn default() -> Self {
          Self::new()
      }
  }

  impl<T, const N: usize> Drop for Slots<T, N> {
      fn drop(&mut self) {
          for item in &mut self.items[..self.len] {
              // SAFETY: the first len slots are initialized, and nothing uses them after this
              unsafe { item.assume_init_drop() };
          }
      }
  }

  #[cfg(test)]
  mod tests {
      use super::Slots;

      #[test]
      fn keeps_strings() {
          let mut slots = Slots::<String, 3>::new();
          slots.push(String::from("ada")).unwrap();
          slots.push(String::from("grace")).unwrap();
          slots.push(String::from("barbara")).unwrap();
          assert_eq!(slots.push(String::from("full")), Err(String::from("full")));
          assert_eq!(slots.pop().as_deref(), Some("barbara"));
          assert_eq!(slots.as_slice(), ["ada", "grace"]);
      }
  }
  RS
  cargo build
```
