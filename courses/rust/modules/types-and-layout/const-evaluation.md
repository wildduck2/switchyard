---
id: const-evaluation
title: "Const evaluation"
summary: "Some code runs as the program is compiled: the values of constants and statics, array lengths, and inline `const` blocks. This lesson writes `const fn`s and uses them in those places, finds what a `const fn` can't do, a `for` loop or a call to a function that isn't `const` among it, and sees an overflow in a constant become an error. It compares `const`, a value copied wherever it's used, with `static`, one place in memory, uses `LazyLock` for what can't be computed at compile time, and checks a generic type's properties with a `const` assertion, which fails as the type is used."
minutes: 45
objectives:
  - "Name the const contexts, and write `const fn`s that can be called in them"
  - "Say what a `const fn` may and may not do, and read the errors for what it may not"
  - "Choose between a `const`, a `static` and a `LazyLock`"
  - "Fill an array with a value that isn't `Copy` with an inline `const` block"
  - "Check a property of a generic parameter at compile time with `const { assert!(...) }`"
sources:
  - title: "The Rust Reference, Constant evaluation"
    url: https://doc.rust-lang.org/reference/const_eval.html
  - title: "The Rust Reference, Constant items"
    url: https://doc.rust-lang.org/reference/items/constant-items.html
  - title: "The Rust Reference, Static items"
    url: https://doc.rust-lang.org/reference/items/static-items.html
  - title: "The Rust Reference, Block expressions: const blocks"
    url: https://doc.rust-lang.org/reference/expressions/block-expr.html#const-blocks
  - title: "std::sync::LazyLock"
    url: https://doc.rust-lang.org/std/sync/struct.LazyLock.html
resources:
  - title: "static_assertions"
    url: https://docs.rs/static_assertions/latest/static_assertions/
    kind: tool
    note: "Macros such as `const_assert!` and `assert_eq_size!` that check a condition as the crate compiles, written before inline `const` blocks could. Its `assert_impl_all!` checks that a type implements traits, which a `const` block can't."
---

## Code that runs as the program compiles

Every lesson so far has measured a size with `size_of::<T>()`, and some used it where only a number known at compile time will do: an array's length, a constant. The compiler works those out itself. The Reference: "Constant evaluation is the process of computing the result of expressions during compilation. Only a subset of all expressions can be evaluated at compile-time."

The places where it must are **const contexts**. "A const context is one of the following":

- "Array type length expressions" and "Array repeat length expressions": the `N` in `[u8; N]` and in `[0; N]`;
- the initializer of "constants", "statics" and "enum discriminants";
- "A const generic argument": the `4` in `Ring<4>`;
- "A const block", `const { ... }`, which this lesson comes to.

"Expressions in const contexts are always evaluated at compile time." Anywhere else, a constant expression "may be, but are not guaranteed to be": that's an optimization, and the program can't tell.

## const fn

A function can be called in a const context when it's a `const fn`: "A const function is a function that can be called from a const context. It is defined with the const qualifier". `~/lab/consts` is a binary for trying them:

```console runnable
$ cargo new consts
    Creating binary (application) `consts` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
const fn square(x: u32) -> u32 {
    x * x
}

const AREA: u32 = square(12);
static TABLE: [u32; 4] = [square(1), square(2), square(3), square(4)];

fn main() {
    let grid = [0u8; square(3) as usize];
    println!(
        "AREA = {AREA}, TABLE = {TABLE:?}, grid has {} bytes",
        grid.len()
    );

    let n: u32 = std::env::args().nth(1).unwrap().parse().unwrap();
    println!("square({n}) = {}", square(n));
}
$ cargo run -q -- 7
AREA = 144, TABLE = [1, 4, 9, 16], grid has 9 bytes
square(7) = 49
```

- `square` is a `const fn`, and it's called in three const contexts: `AREA`'s initializer, each element of `TABLE`'s, and the length of `grid`. All three were computed as the program compiled: the program holds 144, `[1, 4, 9, 16]` and an array of 9 bytes, and doesn't call `square` for any of them.
- `square(n)` is called with a number read from the command line, 7, which can't be known as the program compiles. That's an ordinary call at run time: "When a const function is called from outside a const context, it behaves the same as if it did not have the const qualifier."
- `const` on a function is a promise that it can run at compile time. It doesn't make every call run then.

A function without `const` can't be called in a const context:

```console runnable
$ cat src/main.rs
fn double(x: u32) -> u32 {
    x * 2
}

const TWICE: u32 = double(21);

fn main() {
    println!("{TWICE}");
}
$ cargo build -q
error[E0015]: cannot call non-const function `double` in constants
 --> src/main.rs:5:20
  |
5 | const TWICE: u32 = double(21);
  |                    ^^^^^^^^^^
  |
note: function `double` is not const
 --> src/main.rs:1:1
  |
1 | fn double(x: u32) -> u32 {
  | ^^^^^^^^^^^^^^^^^^^^^^^^
  = note: calls in constants are limited to constant functions, tuple structs and tuple variants

For more information about this error, try `rustc --explain E0015`.
error: could not compile `consts` (bin "consts") due to 1 previous error
```

- E0015: "cannot call non-const function `double` in constants". The note points at `double`, and says why: "function `double` is not const".
- "calls in constants are limited to constant functions, tuple structs and tuple variants": the constructor of a tuple struct, such as `Small(value)`, is a function, and a `const` one.

Adding `const` to `double` would fix it. That's possible because its body does only what a `const fn` may.

## What a const fn may do

The body of a `const fn` is interpreted by the compiler, and only part of the language is allowed in it. Arithmetic, `if`, `match`, `let`, `while` and `loop`, references, and calls to other `const fn`s are:

```console runnable
$ cat src/main.rs
const fn sum(values: &[u32]) -> u32 {
    let mut total = 0;
    let mut i = 0;
    while i < values.len() {
        total += values[i];
        i += 1;
    }
    total
}

const PRIMES: [u32; 5] = [2, 3, 5, 7, 11];
const TOTAL: u32 = sum(&PRIMES);

fn main() {
    println!("{TOTAL}");
}
$ cargo run -q
28
```

- `sum` loops over a slice with `while`, an index and `values[i]`, and `TOTAL` is computed from `PRIMES` as the program compiles: 2 + 3 + 5 + 7 + 11 is 28.
- `let mut` and `+=` are allowed: the variables are the function's own, and only live while it runs.

A `for` loop isn't:

```console runnable
$ cat src/main.rs
const fn sum(values: &[u32]) -> u32 {
    let mut total = 0;
    for v in values {
        total += *v;
    }
    total
}

fn main() {
    println!("{}", sum(&[1, 2, 3]));
}
$ cargo build -q
error[E0015]: cannot use `for` loop on `&[u32]` in constant functions
 --> src/main.rs:3:14
  |
3 |     for v in values {
  |              ^^^^^^
  |
  = note: calls in constant functions are limited to constant functions, tuple structs and tuple variants

error[E0015]: cannot use `for` loop on `std::slice::Iter<'_, u32>` in constant functions
 --> src/main.rs:3:14
  |
3 |     for v in values {
  |              ^^^^^^
  |
  = note: calls in constant functions are limited to constant functions, tuple structs and tuple variants

For more information about this error, try `rustc --explain E0015`.
error: could not compile `consts` (bin "consts") due to 2 previous errors
```

- E0015 twice: "cannot use `for` loop on `&[u32]` in constant functions". A `for` loop calls `IntoIterator::into_iter` on the slice, and then `Iterator::next` on the `std::slice::Iter` it gets, and neither is a `const fn`: trait methods can't be called in a const context.
- The rewrite is the `while` loop above. Iterator adapters, `map`, `filter` and `sum`, are out for the same reason.

The standard library marks its functions `const` where it can, and its documentation says so: `String::new` is a `const fn`, and `String::from` isn't, since it allocates:

```console runnable
$ cat src/main.rs
const EMPTY: String = String::new();
const GREETING: String = String::from("hello");

fn main() {
    println!("{EMPTY:?} {GREETING:?}");
}
$ cargo build -q
error[E0015]: cannot call non-const associated function `<String as From<&str>>::from` in constants
 --> src/main.rs:2:26
  |
2 | const GREETING: String = String::from("hello");
  |                          ^^^^^^^^^^^^^^^^^^^^^
  |
  = note: calls in constants are limited to constant functions, tuple structs and tuple variants

For more information about this error, try `rustc --explain E0015`.
error: could not compile `consts` (bin "consts") due to 1 previous error
```

- `EMPTY` compiles: `String::new()` doesn't allocate, and is a `const fn`. The error is only for `GREETING`.
- "cannot call non-const associated function `<String as From<&str>>::from` in constants": `String::from` is `From::from`, a trait method. A heap allocation made as the program compiles would have nowhere to live as it runs.

Floats work in a `const fn` too:

```console runnable
$ cat src/main.rs
const fn celsius(fahrenheit: f64) -> f64 {
    (fahrenheit - 32.0) * 5.0 / 9.0
}

const BOILING: f64 = celsius(212.0);

fn main() {
    println!("{BOILING}");
}
$ cargo run -q
100
```

- `celsius(212.0)` is 100, computed at compile time. "The interpretation happens in the environment of the compilation target and not the host": `usize` is the size of the target's, and a float is computed as the target would.

## Errors at compile time

Overflow, which panics in a debug build or wraps in a release one, is an error in a const context:

```console runnable
$ cat src/main.rs
const BIG: u8 = 200 + 100;

fn main() {
    println!("{BIG}");
}
$ cargo build -q
error[E0080]: attempt to compute `200_u8 + 100_u8`, which would overflow
 --> src/main.rs:1:17
  |
1 | const BIG: u8 = 200 + 100;
  |                 ^^^^^^^^^ evaluation of `BIG` failed here

note: erroneous constant encountered
 --> src/main.rs:4:16
  |
4 |     println!("{BIG}");
  |                ^^^

For more information about this error, try `rustc --explain E0080`.
error: could not compile `consts` (bin "consts") due to 1 previous error
```

- E0080: "attempt to compute `200_u8 + 100_u8`, which would overflow", and "evaluation of `BIG` failed here". 300 isn't a `u8`, and the constant must have a value.
- The Reference: "Behaviors such as out of bounds array indexing or overflow are compiler errors if the value must be evaluated at compile time (i.e. in const contexts). Otherwise, these behaviors are warnings, but will likely panic at run-time."
- "erroneous constant encountered" points at where `BIG` is used.

Outside a const context, the compiler still sees the overflow, since the numbers are literals:

```console runnable
$ cat src/main.rs
fn main() {
    let big: u8 = 200 + 100;
    println!("{big}");
}
$ cargo build -q
error: this arithmetic operation will overflow
 --> src/main.rs:2:19
  |
2 |     let big: u8 = 200 + 100;
  |                   ^^^^^^^^^ attempt to compute `200_u8 + 100_u8`, which would overflow
  |
  = note: `#[deny(arithmetic_overflow)]` on by default

error: could not compile `consts` (bin "consts") due to 1 previous error
```

- It's a lint, `arithmetic_overflow`, which is `deny` by default, so it stops the build too. Lesson 7 hid an `i8::MIN` from it with `black_box`.

A lint can be allowed, and then the overflow happens as the program runs:

```console runnable
$ cat src/main.rs
#[allow(arithmetic_overflow)]
fn main() {
    let big: u8 = 200 + 100;
    println!("{big}");
}
$ cargo run -q

thread 'main' (15504) panicked at src/main.rs:3:19:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `#[allow(arithmetic_overflow)]` turns the lint off for `main`. The program builds, and the debug build checks the addition: "attempt to add with overflow". A constant has no such way out: it's computed when the program compiles, or not at all.

## const and static

A `const` is a value. A `static` is a place in memory. The Reference: "Constants are essentially inlined wherever they are used, meaning that they are copied directly into the relevant context when used. This includes use of constants from external crates, and non-Copy types." And a static "represents an allocation in the program that is initialized with the initializer expression. All references and raw pointers to the static refer to the same allocation."

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicUsize, Ordering};

const LIST: Vec<i32> = Vec::new();
static COUNT: AtomicUsize = AtomicUsize::new(0);

fn main() {
    LIST.push(1);
    println!("LIST has {} items", LIST.len());

    let mut list = LIST;
    list.push(1);
    println!("list has {} items, LIST {}", list.len(), LIST.len());

    COUNT.fetch_add(1, Ordering::Relaxed);
    COUNT.fetch_add(1, Ordering::Relaxed);
    println!("COUNT = {}", COUNT.load(Ordering::Relaxed));

    let a: *const AtomicUsize = &COUNT;
    let b: *const AtomicUsize = &COUNT;
    println!("one COUNT: {}", a == b);
}
$ cargo run -q
warning: taking a mutable reference to a `const` item
   --> src/main.rs:7:5
    |
  7 |     LIST.push(1);
    |     ^^^^^^^^^^^^
    |
    = note: each usage of a `const` item creates a new temporary
    = note: the mutable reference will refer to this temporary, not the original `const` item
note: mutable reference created due to call to this method
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs:995:5
    |
995 |     pub fn push(&mut self, value: T) {
    |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
note: `const` item defined here
   --> src/main.rs:3:1
    |
  3 | const LIST: Vec<i32> = Vec::new();
    | ^^^^^^^^^^^^^^^^^^^^
    = note: `#[warn(const_item_mutation)]` on by default

LIST has 0 items
list has 1 items, LIST 0
COUNT = 2
one COUNT: true
```

- `LIST.push(1)` compiles, with a warning: "taking a mutable reference to a `const` item". Each use of `LIST` is a new `Vec`, so `push` adds to a temporary that's dropped at the end of the statement, "the mutable reference will refer to this temporary, not the original `const` item". `LIST.len()` is a new, empty `Vec` again: 0.
- `let mut list = LIST;` makes another copy, which `list` owns, and the push stays in it: 1 item, and `LIST` still 0.
- `COUNT` is a `static`, one `AtomicUsize` in memory, and both `fetch_add`s change it: 2. A static can't be changed through a plain `&`, so a mutable one is an atomic, a `Mutex`, or another type with interior mutability, as in module 17.
- `&COUNT` twice gives the same address. Two references to a `const` "are not necessarily guaranteed to refer to the same memory address".

A static's initializer is a const context too:

```console runnable
$ cat src/main.rs
static GREETING: String = String::from("hello");

fn main() {
    println!("{GREETING}");
}
$ cargo build -q
error[E0015]: cannot call non-const associated function `<String as From<&str>>::from` in statics
 --> src/main.rs:1:27
  |
1 | static GREETING: String = String::from("hello");
  |                           ^^^^^^^^^^^^^^^^^^^^^
  |
  = note: calls in statics are limited to constant functions, tuple structs and tuple variants
  = note: consider wrapping this expression in `std::sync::LazyLock::new(|| ...)`

For more information about this error, try `rustc --explain E0015`.
error: could not compile `consts` (bin "consts") due to 1 previous error
```

- The same E0015 as the `const`, "in statics" this time. The second note gives the fix for a value that can't be made at compile time: `std::sync::LazyLock`.

## LazyLock

`LazyLock` is "A value which is initialized on the first access":

```console runnable
$ cat src/main.rs
use std::sync::LazyLock;

static GREETING: LazyLock<String> = LazyLock::new(|| {
    println!("(initializing)");
    String::from("hello").repeat(2)
});

fn main() {
    println!("main starts");
    println!("{}", *GREETING);
    println!("{}", GREETING.len());
}
$ cargo run -q
main starts
(initializing)
hellohello
10
```

- `LazyLock::new` is a `const fn`, so the `static` compiles. It stores the closure, and doesn't run it.
- "main starts" is printed first. The closure runs at the first use of `GREETING`, `*GREETING`, which prints "(initializing)" and builds the `String`.
- The second use, `GREETING.len()`, finds the value there. `LazyLock` dereferences to the `String`, and the closure never runs again.
- Two threads that reach it at once don't both run the closure. "This type is a thread-safe LazyCell, and can be used in statics. Since initialization may be called from multiple threads, any dereferencing call will block the calling thread if another initialization routine is currently running." It's for a value like a compiled regular expression or a table read from a file.

The lesson's first task turns a `LazyLock` table into a `const` one, built by a `const fn`.

## Arrays of a value that isn't Copy

An array repeat expression, `[value; N]`, copies `value` into each element, so it needs `Copy`:

```console runnable
$ cat src/main.rs
fn main() {
    let buckets: [Vec<u32>; 3] = [Vec::new(); 3];
    println!("{buckets:?}");
}
$ cargo build -q
error[E0277]: the trait bound `Vec<u32>: Copy` is not satisfied
 --> src/main.rs:2:35
  |
2 |     let buckets: [Vec<u32>; 3] = [Vec::new(); 3];
  |                                   ^^^^^^^^^^ the trait `Copy` is not implemented for `Vec<u32>`
  |
  = note: the `Copy` trait is required because this value will be copied for each element of the array
help: create an inline `const` block
  |
2 |     let buckets: [Vec<u32>; 3] = [const { Vec::new() }; 3];
  |                                   +++++++            +

For more information about this error, try `rustc --explain E0277`.
error: could not compile `consts` (bin "consts") due to 1 previous error
```

- E0277: "the `Copy` trait is required because this value will be copied for each element of the array", and a `Vec` isn't `Copy`.
- The help writes the fix: "create an inline `const` block", `[const { Vec::new() }; 3]`.

A const block "is a variant of a block expression whose body evaluates at compile-time instead of at runtime". Its value is a constant, and a constant is copied wherever it's used, which a repeat expression can do with any type:

```console runnable
$ cat src/main.rs
const EMPTY: Vec<u32> = Vec::new();

fn main() {
    let mut buckets: [Vec<u32>; 3] = [const { Vec::new() }; 3];
    buckets[1].push(7);
    println!("{buckets:?}");

    let named: [Vec<u32>; 2] = [EMPTY; 2];
    println!("{named:?}");
}
$ cargo run -q
[[], [7], []]
[[], []]
```

- `[const { Vec::new() }; 3]` is three separate, empty `Vec`s, and pushing into `buckets[1]` changes only that one.
- A named `const`, `EMPTY`, works the same: `[EMPTY; 2]`.

## Checks at compile time

`assert!` is allowed in a const context, and when it fails, the build does. A `const _` checks something about the target, once:

```console runnable
$ cat src/main.rs
const _: () = assert!(size_of::<usize>() >= 4, "needs a 32-bit target or wider");

struct Small<T>(T);

impl<T> Small<T> {
    fn new(value: T) -> Small<T> {
        const { assert!(size_of::<T>() <= 8, "T is too big for Small") };
        Small(value)
    }
}

fn main() {
    let a = Small::new(1u64);
    let b = Small::new('x');
    println!("{} {}", a.0, b.0);
}
$ cargo run -q
1 x
```

- `const _: () = assert!(...)` is a constant with no name, and its value is `()`. It's evaluated as the crate compiles, and on a 16-bit target, the assertion would fail and stop the build.
- Inside `Small::new`, `const { assert!(size_of::<T>() <= 8, ...) }` checks a property of `T`. "Const blocks have the ability to reference generic parameters in scope, unlike free constant items": a `const` item couldn't name `T`.
- A `u64` is 8 bytes and a `char` 4, so both pass, and the program runs.

A type that fails it fails the build:

```console runnable
$ cat src/main.rs
fn check<T>() -> usize {
    const { assert!(size_of::<T>() <= 8, "T is too big") };
    size_of::<T>()
}

fn main() {
    println!("{}", check::<u64>());
    println!("{}", check::<[u8; 16]>());
}
$ cargo build -q
error[E0080]: evaluation panicked: T is too big
 --> src/main.rs:2:13
  |
2 |     const { assert!(size_of::<T>() <= 8, "T is too big") };
  |             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ evaluation of `check::<[u8; 16]>::{constant#0}` failed here

note: erroneous constant encountered
 --> src/main.rs:2:5
  |
2 |     const { assert!(size_of::<T>() <= 8, "T is too big") };
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

note: the above error was encountered while instantiating `fn check::<[u8; 16]>`
 --> src/main.rs:8:20
  |
8 |     println!("{}", check::<[u8; 16]>());
  |                    ^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0080`.
error: could not compile `consts` (bin "consts") due to 1 previous error
```

- E0080: "evaluation panicked: T is too big", in "`check::<[u8; 16]>::{constant#0}`", the const block for that one `T`. `check::<u64>` was fine.
- "the above error was encountered while instantiating `fn check::<[u8; 16]>`": the block is evaluated for each type `check` is used with, when the compiler makes that copy of `check`.

The same check without `const` compiles, and panics as the program runs, after the `u64` call has already printed 8:

```console runnable
$ cat src/main.rs
fn check<T>() -> usize {
    assert!(size_of::<T>() <= 8, "T is too big");
    size_of::<T>()
}

fn main() {
    println!("{}", check::<u64>());
    println!("{}", check::<[u8; 16]>());
}
$ cargo run -q
8

thread 'main' (15713) panicked at src/main.rs:2:5:
T is too big
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `assert!` at run time is checked each time `check` is called, and fails on the call that breaks it. The const block is checked once per type, as the program compiles, and costs nothing as it runs.

A const block that's never used isn't checked at all:

```console runnable
$ cat src/main.rs
fn check<T>() -> usize {
    const { assert!(size_of::<T>() <= 8, "T is too big") };
    size_of::<T>()
}

fn never_called() -> usize {
    check::<[u8; 16]>()
}

fn main() {
    println!("{}", check::<u64>());
}
$ cargo run -q
warning: function `never_called` is never used
 --> src/main.rs:6:4
  |
6 | fn never_called() -> usize {
  |    ^^^^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

8
```

- `never_called` uses `check::<[u8; 16]>`, but nothing calls `never_called`, as the warning says, so that copy of `check` is never made, and its block is never evaluated. The program builds and prints 8.
- The Reference: "If the const block expression is executed at runtime, then the constant is guaranteed to be evaluated, even if its return value is ignored", and "If the const block expression is not executed at runtime, it may or may not be evaluated". A check that must happen belongs on a path the program uses.

The lesson's second task uses this for a ring buffer whose size must be a power of two.

## Check yourself

```quiz
id: context
question: "Which of these is a const context?"
options:
  - text: "The `N` in `let grid = [0u8; N];`"
    correct: true
  - text: "The body of `main`"
    why: "Constant expressions there \"may be, but are not guaranteed to be\" evaluated at compile time. Only const contexts must be."
  - text: "Any call to a `const fn`"
    why: "A call from outside a const context \"behaves the same as if it did not have the const qualifier\": `square(n)` ran at run time."
explain: "Array lengths, the initializers of constants, statics and enum discriminants, const generic arguments, and const blocks."
```

```quiz
id: not-const
question: "`const TWICE: u32 = double(21);` gives E0015. What fixes it?"
options:
  - text: "Declaring `double` as a `const fn`"
    correct: true
  - text: "Making `TWICE` a `static`"
    why: "A static's initializer is a const context too: the error is the same, \"in statics\"."
  - text: "Writing `double(21) as u32`"
    why: "The type is already `u32`. The call is the problem: `double` isn't `const`."
explain: "\"calls in constants are limited to constant functions, tuple structs and tuple variants\"."
```

```quiz
id: for-loop
question: "Why can't a `const fn` use `for v in values`?"
options:
  - text: "A `for` loop calls `into_iter` and `next`, trait methods that aren't `const`"
    correct: true
  - text: "Loops aren't allowed at compile time"
    why: "`while` is: `sum` added the primes with one."
  - text: "Slices can't be passed to a `const fn`"
    why: "`sum(&PRIMES)` took a `&[u32]` and compiled."
explain: "The `while` loop with an index is the rewrite."
```

```quiz
id: overflow
question: "What does `const BIG: u8 = 200 + 100;` do?"
options:
  - text: "Fails to compile: E0080, the evaluation of `BIG` overflowed"
    correct: true
  - text: "Wraps to 44"
    why: "That's `wrapping_add`, or a release build at run time. A constant must have a value, and 300 isn't a `u8`."
  - text: "Panics when `BIG` is used"
    why: "Overflow in a const context is a compiler error, not a panic."
explain: "\"overflow are compiler errors if the value must be evaluated at compile time\"."
```

```quiz
id: const-copy
question: "With `const LIST: Vec<i32> = Vec::new();`, what does `LIST.push(1); LIST.len()` give?"
options:
  - text: "0: each use of `LIST` is a new `Vec`, and the push went into a temporary"
    correct: true
  - text: "1"
    why: "That would need `LIST` to be one place in memory, which is a `static`. The compiler warned: \"taking a mutable reference to a `const` item\"."
  - text: "A compile error: a `const` can't be mutated"
    why: "It compiles, with the `const_item_mutation` warning. The temporary is mutable; the constant isn't touched."
explain: "\"Constants are essentially inlined wherever they are used\"."
```

```quiz
id: static-place
question: "Why does `COUNT` have to be an `AtomicUsize`, and not a `usize`, to count calls in a `static`?"
options:
  - text: "A `static` is shared, and only reached through `&`; changing it needs interior mutability"
    correct: true
  - text: "A `static` can't hold a `usize`"
    why: "It can: `static LIMIT: usize = 10;` is fine. It just can't be changed through a `&`."
  - text: "Atomics are the only types allowed in statics"
    why: "`TABLE` was a `static` array of `u32`. Interior mutability is only needed to change one."
explain: "`&COUNT` twice gave the same address: one place, which every thread may see."
```

```quiz
id: lazy
question: "When does a `static GREETING: LazyLock<String>` run its closure?"
options:
  - text: "At the first access, once"
    correct: true
  - text: "As the program compiles"
    why: "`LazyLock::new` is a `const fn`, but it only stores the closure. \"main starts\" printed before \"(initializing)\"."
  - text: "At every access"
    why: "\"(initializing)\" printed once, and the second use found the `String` there."
explain: "\"A value which is initialized on the first access.\""
```

```quiz
id: repeat
question: "Which makes an array of three empty `Vec<u32>`s?"
options:
  - text: "`[const { Vec::new() }; 3]`"
    correct: true
  - text: "`[Vec::new(); 3]`"
    why: "E0277: a repeat expression copies its value, and `Vec` isn't `Copy`."
  - text: "`[Vec::new().clone(); 3]`"
    why: "It's still one value, a `Vec`, repeated: the same E0277."
explain: "A constant is copied wherever it's used, so the repeat makes a new `Vec` for each element."
```

```quiz
id: const-assert
question: "`fn check<T>()` has `const { assert!(size_of::<T>() <= 8) }`. When does `check::<[u8; 16]>` fail?"
options:
  - text: "At compile time, when a call to it is compiled"
    correct: true
  - text: "At run time, when it's called"
    why: "That's a plain `assert!`. The const block is evaluated as the compiler makes the copy of `check` for that `T`."
  - text: "Never: const blocks can't use generic parameters"
    why: "\"Const blocks have the ability to reference generic parameters in scope, unlike free constant items.\""
explain: "When nothing used the call, `never_called`'s copy was never made, and nothing failed."
```

```command
id: explain
question: "Read the compiler's explanation of the error a non-const call in a constant gives, E0015."
accept: [rustc --explain E0015]
pattern: '^rustc --explain[ =]E0015$'
placeholder: rustc …
```

## Practice

```task
id: crc-table
title: A table built by the compiler
goal: |
  `~/lab/crc-table` is a library that computes CRC-8 checksums, with the polynomial 0x07, a byte at a time from a table of 256 entries. `TABLE` is a `LazyLock`, filled the first time it's used, and `crc8` is a plain function, so neither can be used in a constant: `const CHECK: u8 = crc8(b"123456789");` doesn't compile.

  Make `TABLE` a constant, `const TABLE: [u8; 256]`, computed by a `const fn`, and make `crc8` a `const fn`, so that it does. The CRC of `b"123456789"` is `0xf4`.
hints:
  - "A `for` loop calls `Iterator::next`, which isn't a `const fn`. Write the loops with `while` and an index."
  - "`const fn table() -> [u8; 256]` can fill a `let mut table = [0u8; 256]` and return it, and `pub const TABLE: [u8; 256] = table();` runs it as the crate is compiled."
  - "In `crc8`, `while i < data.len()` walks the slice: indexing a slice is allowed in a `const fn`, and so is `as usize`."
folder: /home/learner/lab/crc-table
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/crc-table/Cargo.toml ]; then
    pkg /home/learner/lab/crc-table
    cat > /home/learner/lab/crc-table/src/lib.rs <<'RS'
  use std::sync::LazyLock;

  /// `TABLE[i]` is the CRC-8 of the byte `i` alone, with the polynomial 0x07.
  pub static TABLE: LazyLock<[u8; 256]> = LazyLock::new(|| {
      let mut table = [0u8; 256];
      for (i, entry) in table.iter_mut().enumerate() {
          let mut crc = i as u8;
          for _ in 0..8 {
              crc = if crc & 0x80 != 0 {
                  (crc << 1) ^ 0x07
              } else {
                  crc << 1
              };
          }
          *entry = crc;
      }
      table
  });

  /// The CRC-8 of `data`, a byte at a time with `TABLE`.
  pub fn crc8(data: &[u8]) -> u8 {
      let mut crc = 0;
      for &byte in data {
          crc = TABLE[(crc ^ byte) as usize];
      }
      crc
  }
  RS
  fi
checks:
  - name: crc8 and TABLE work in constants
    run: |
      sy-test /home/learner/lab/crc-table <<'RS'
      use crc_table::{TABLE, crc8};

      const CHECK: u8 = crc8(b"123456789");
      const ONE: u8 = TABLE[1];
      const EMPTY: u8 = crc8(b"");

      #[test]
      fn constants() {
          assert_eq!(CHECK, 0xf4);
          assert_eq!(ONE, 0x07);
          assert_eq!(EMPTY, 0);
      }
      RS
    expect: ok
    timeout: 120
  - name: The table and the CRCs are right
    run: |
      sy-test /home/learner/lab/crc-table <<'RS'
      use crc_table::{TABLE, crc8};

      fn bitwise(data: &[u8]) -> u8 {
          let mut crc = 0u8;
          for &byte in data {
              crc ^= byte;
              for _ in 0..8 {
                  crc = if crc & 0x80 != 0 {
                      (crc << 1) ^ 0x07
                  } else {
                      crc << 1
                  };
              }
          }
          crc
      }

      #[test]
      fn table() {
          for byte in 0..=255u8 {
              assert_eq!(TABLE[usize::from(byte)], bitwise(&[byte]), "entry {byte}");
          }
      }

      #[test]
      fn at_run_time() {
          let data: Vec<u8> = (0..=255).chain(0..100).collect();
          assert_eq!(crc8(&data), bitwise(&data));
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crc-table
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crc-table
  cat > src/lib.rs <<'RS'
  /// `TABLE[i]` is the CRC-8 of the byte `i` alone, with the polynomial 0x07.
  pub const TABLE: [u8; 256] = table();

  const fn table() -> [u8; 256] {
      let mut table = [0u8; 256];
      let mut i = 0;
      while i < 256 {
          let mut crc = i as u8;
          let mut bit = 0;
          while bit < 8 {
              crc = if crc & 0x80 != 0 {
                  (crc << 1) ^ 0x07
              } else {
                  crc << 1
              };
              bit += 1;
          }
          table[i] = crc;
          i += 1;
      }
      table
  }

  /// The CRC-8 of `data`, a byte at a time with `TABLE`.
  pub const fn crc8(data: &[u8]) -> u8 {
      let mut crc = 0;
      let mut i = 0;
      while i < data.len() {
          crc = TABLE[(crc ^ data[i]) as usize];
          i += 1;
      }
      crc
  }
  RS
  cargo build
```

```task
id: ring
title: A size checked at compile time
goal: |
  `~/lab/ring` is a library with `Ring<N>`, which keeps the last `N` values pushed into it. `N` is to be a power of two, so that a position wraps around with a mask, `& (N - 1)`, instead of a division. `new` checks that with `assert!`, so a `Ring<6>` compiles and panics when it's made. `push` and `to_vec` are `todo!()`s.

  Make a `Ring` whose `N` isn't a power of two an error at compile time, and write `push`, which drops the oldest value when the ring is full, and `to_vec`, which gives the values, oldest first.
hints:
  - "An inline `const { assert!(...) }` in `new` is evaluated when `new` is instantiated with a particular `N`: as the program that uses `Ring::<6>::new()` is compiled."
  - "Keep where the next value goes, `next`, and how many values there are, `len`. `push` writes at `next`, moves it on with `(self.next + 1) & (N - 1)`, and adds 1 to `len` until it's `N`."
  - "The oldest value is `len` places before `next`: `self.next.wrapping_sub(self.len) & (N - 1)`. Wrapping is right here because `N` divides 2<sup>64</sup>."
folder: /home/learner/lab/ring
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ring/Cargo.toml ]; then
    pkg /home/learner/lab/ring
    cat > /home/learner/lab/ring/src/lib.rs <<'RS'
  /// The last `N` values pushed. `N` is a power of two, so that a position wraps with a mask.
  pub struct Ring<const N: usize> {
      values: [u32; N],
      next: usize,
      len: usize,
  }

  impl<const N: usize> Ring<N> {
      /// An empty ring. `N` must be a power of two.
      pub fn new() -> Ring<N> {
          assert!(N.is_power_of_two(), "N must be a power of two");
          Ring {
              values: [0; N],
              next: 0,
              len: 0,
          }
      }

      /// Adds `value`, dropping the oldest value when the ring is full.
      pub fn push(&mut self, value: u32) {
          todo!("push {value} into {} of {N}", self.len)
      }

      /// The values, oldest first.
      pub fn to_vec(&self) -> Vec<u32> {
          todo!("{} values of {:?}", self.len, self.values)
      }
  }

  impl<const N: usize> Default for Ring<N> {
      fn default() -> Ring<N> {
          Ring::new()
      }
  }
  RS
  fi
checks:
  - name: push and to_vec keep the last N values
    run: |
      sy-test /home/learner/lab/ring <<'RS'
      use ring::Ring;

      #[test]
      fn four() {
          let mut ring = Ring::<4>::new();
          assert!(ring.to_vec().is_empty());
          ring.push(1);
          ring.push(2);
          assert_eq!(ring.to_vec(), [1, 2]);
          for value in 3..=6 {
              ring.push(value);
          }
          assert_eq!(ring.to_vec(), [3, 4, 5, 6]);
          ring.push(7);
          assert_eq!(ring.to_vec(), [4, 5, 6, 7]);
      }

      #[test]
      fn one() {
          let mut ring = Ring::<1>::default();
          ring.push(10);
          ring.push(11);
          assert_eq!(ring.to_vec(), [11]);
      }

      #[test]
      fn many() {
          let mut ring = Ring::<8>::new();
          for value in 0..1000 {
              ring.push(value);
              let len = (value + 1).min(8);
              let expected: Vec<u32> = (value + 1 - len..=value).collect();
              assert_eq!(ring.to_vec(), expected);
          }
      }
      RS
    expect: ok
    timeout: 120
  - name: A Ring<6> is a compile-time error
    run: |
      rm -rf /var/cache/sy-grade/ring-six && mkdir -p /var/cache/sy-grade/ring-six/src/bin
      cp /home/learner/lab/ring/Cargo.toml /var/cache/sy-grade/ring-six/
      cp -r /home/learner/lab/ring/src/. /var/cache/sy-grade/ring-six/src/
      printf 'fn main() {\n    let ring = ring::Ring::<6>::new();\n    println!("{:?}", ring.to_vec());\n}\n' > /var/cache/sy-grade/ring-six/src/bin/six.rs
      sy-build /var/cache/sy-grade/ring-six
    expect: E0080
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/ring
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/ring
  cat > src/lib.rs <<'RS'
  /// The last `N` values pushed. `N` is a power of two, so that a position wraps with a mask.
  pub struct Ring<const N: usize> {
      values: [u32; N],
      next: usize,
      len: usize,
  }

  impl<const N: usize> Ring<N> {
      /// An empty ring. `N` must be a power of two: any other `N` doesn't compile.
      pub fn new() -> Ring<N> {
          const { assert!(N.is_power_of_two(), "N must be a power of two") };
          Ring {
              values: [0; N],
              next: 0,
              len: 0,
          }
      }

      /// Adds `value`, dropping the oldest value when the ring is full.
      pub fn push(&mut self, value: u32) {
          self.values[self.next] = value;
          self.next = (self.next + 1) & (N - 1);
          self.len = (self.len + 1).min(N);
      }

      /// The values, oldest first.
      pub fn to_vec(&self) -> Vec<u32> {
          let start = self.next.wrapping_sub(self.len) & (N - 1);
          (0..self.len)
              .map(|i| self.values[(start + i) & (N - 1)])
              .collect()
      }
  }

  impl<const N: usize> Default for Ring<N> {
      fn default() -> Ring<N> {
          Ring::new()
      }
  }
  RS
  cargo build
```
