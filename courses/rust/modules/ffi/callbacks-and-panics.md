---
id: callbacks-and-panics
title: "Callbacks and panics"
summary: "A C library that calls back takes a function pointer, and often a `void *` to pass along with it. This lesson hands C's `qsort` a Rust function, sees the compiler refuse a Rust-ABI function and a closure, runs a closure through C with a generic trampoline and a data pointer, and then makes the closure panic: the process aborts at the C boundary, `catch_unwind` stops the panic and `resume_unwind` carries it on once C has returned, `extern \"C-unwind\"` unwinds straight through C and skips C's cleanup, and `panic = \"abort\"` makes every panic final."
minutes: 50
objectives:
  - "Pass a Rust function to C as an `extern \"C\" fn` pointer, and use `Option` for one C may leave out"
  - "Pass a closure through C with a generic `extern \"C\"` trampoline and a `void *` data pointer"
  - "Explain why a panic that reaches an `extern \"C\"` function aborts the process"
  - "Stop a panic in a callback with `catch_unwind`, and carry it past C with `resume_unwind`"
  - "Choose between aborting, catching, and `extern \"C-unwind\"`, and know what each does to C's code"
sources:
  - title: "Rustonomicon, FFI: callbacks, and FFI and unwinding"
    url: https://doc.rust-lang.org/nomicon/ffi.html
  - title: "Primitive type fn"
    url: https://doc.rust-lang.org/std/primitive.fn.html
  - title: "std::panic::catch_unwind"
    url: https://doc.rust-lang.org/std/panic/fn.catch_unwind.html
  - title: "std::panic::resume_unwind"
    url: https://doc.rust-lang.org/std/panic/fn.resume_unwind.html
  - title: "std::panic::AssertUnwindSafe"
    url: https://doc.rust-lang.org/std/panic/struct.AssertUnwindSafe.html
  - title: "The Rust Reference, Functions: unwinding"
    url: https://doc.rust-lang.org/reference/items/functions.html
resources:
  - title: "qsort(3)"
    url: https://man7.org/linux/man-pages/man3/qsort.3.html
    kind: reference
    note: "C's sort, and its comparison function: what it gets, and what its return value means."
  - title: "GCC, Options for code generation conventions"
    url: https://gcc.gnu.org/onlinedocs/gcc/Code-Gen-Options.html
    kind: reference
    note: "`-fexceptions`, which C code a panic or a C++ exception unwinds through needs."
  - title: "RFC 2945, \"C-unwind\" ABI"
    url: https://rust-lang.github.io/rfcs/2945-c-unwind-abi.html
    kind: guide
    note: "Why Rust has both `\"C\"` and `\"C-unwind\"`, and what happens at each boundary."
---
## A Rust function for C to call

C's `qsort` sorts an array of anything: it takes a pointer to the first element, how many there are, the size of one, and a function that compares two of them. `~/lab/words` gives it a Rust function:

```console runnable
$ cargo new -q words
$ cat src/main.rs
use std::ffi::{c_int, c_void};

/// C's comparison function: negative, zero or positive, as a is before, the same as, or after b.
type Compare = unsafe extern "C" fn(a: *const c_void, b: *const c_void) -> c_int;

unsafe extern "C" {
    fn qsort(base: *mut c_void, len: usize, size: usize, compare: Compare);
}

/// Compares two i32s, for qsort.
///
/// # Safety
///
/// a and b point to i32s.
unsafe extern "C" fn ascending(a: *const c_void, b: *const c_void) -> c_int {
    // SAFETY: the caller promises two i32s
    let (a, b) = unsafe { (*a.cast::<i32>(), *b.cast::<i32>()) };
    a.cmp(&b) as c_int
}

/// Compares two i32s the other way round, for qsort.
///
/// # Safety
///
/// a and b point to i32s.
unsafe extern "C" fn descending(a: *const c_void, b: *const c_void) -> c_int {
    // SAFETY: the caller promises two i32s
    unsafe { ascending(b, a) }
}

/// Sorts values with C's qsort, in the order compare says.
fn sort(values: &mut [i32], compare: Compare) {
    // SAFETY: values has values.len() i32s, and compare compares two of them
    unsafe {
        qsort(
            values.as_mut_ptr().cast(),
            values.len(),
            size_of::<i32>(),
            compare,
        )
    };
}

fn main() {
    let mut values = [42, 7, 19, 3, 25];
    sort(&mut values, ascending);
    println!("{values:?}");
    sort(&mut values, descending);
    println!("{values:?}");
    println!("{} {}", size_of::<Compare>(), size_of::<Option<Compare>>());
}
$ cargo run -q
[3, 7, 19, 25, 42]
[42, 25, 19, 7, 3]
8 8
```

- `Compare` is a function pointer type: `unsafe extern "C" fn(…) -> c_int`, a function C can call, with C's calling convention. The std docs: "A pointer to a function with C ABI would have type extern "C" fn()."
- `qsort` comes from the C library, which Rust already links. Its last parameter is a `Compare`, `int (*compar)(const void *, const void *)` in C.
- `ascending` is an `unsafe extern "C" fn`, so a `Compare`. C passes pointers to two elements as `void *`, `*const c_void`, and `ascending` casts them to `i32` to read them, which is why it's unsafe to call. `a.cmp(&b)` is an `Ordering`, which is -1, 0 and 1 as an integer, what `qsort` wants: negative if `a` goes first.
- `descending` calls `ascending` with the two the other way round.
- `sort` is safe: it passes the slice's pointer, length and element size, so `qsort` stays inside the slice, and a function that compares `i32`s.
- `8 8`: a function pointer is 8 bytes, a code address, and so is an `Option` of one, with `None` as the null pointer. "Like references, function pointers are, among other things, assumed to not be null, so if you want to pass a function pointer over FFI and be able to accommodate null pointers, make your type Option<fn()> with your required signature." A C callback that may be `NULL` is an `Option<Compare>` in Rust.

## The ABI is part of the type

`descending` without its `extern "C"`, and a closure:

```console runnable
$ grep -n -E 'fn descending|sort\(&mut' src/main.rs
26:unsafe fn descending(a: *const c_void, b: *const c_void) -> c_int {
46:    sort(&mut values, ascending);
48:    sort(&mut values, descending);
49:    sort(&mut values, |a, b| unsafe { ascending(a, b) });
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:48:23
   |
48 |     sort(&mut values, descending);
   |     ----              ^^^^^^^^^^ expected "C" fn, found "Rust" fn
   |     |
   |     arguments to this function are incorrect
   |
   = note: expected fn pointer `unsafe extern "C" fn(_, _) -> _`
                 found fn item `unsafe fn(_, _) -> _ {descending}`
note: function defined here
  --> src/main.rs:32:4
   |
32 | fn sort(values: &mut [i32], compare: Compare) {
   |    ^^^^                     ----------------

error[E0308]: mismatched types
  --> src/main.rs:49:23
   |
49 |     sort(&mut values, |a, b| unsafe { ascending(a, b) });
   |     ----              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected "C" fn, found "Rust" fn
   |     |
   |     arguments to this function are incorrect
   |
   = note: expected fn pointer `unsafe extern "C" fn(*const c_void, *const c_void) -> i32`
                 found closure `{closure@src/main.rs:49:23: 49:29}`
   = note: closure has signature: `fn(*const c_void, *const c_void) -> i32`
note: function defined here
  --> src/main.rs:32:4
   |
32 | fn sort(values: &mut [i32], compare: Compare) {
   |    ^^^^                     ----------------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `words` (bin "words") due to 2 previous errors
```

- `expected "C" fn, found "Rust" fn`: a plain `fn` uses Rust's calling convention, which C doesn't know, so it isn't a `Compare`. `fn item` is the function's own type, `{descending}`, which turns into a function pointer of the same signature and ABI, and only that.
- The closure has the right parameter types, and captures nothing, but `closure has signature: fn(*const c_void, *const c_void) -> i32`, a Rust-ABI one. The std docs: "Plain function pointers are obtained by casting either plain functions, or closures that don’t capture an environment". There's no way to write a closure with the C ABI.
- `qsort`'s comparison gets no pointer of the caller's, so it can only use what it's given, and globals: a Rust callback for it is an `extern "C" fn` item.

## A closure through a void pointer

Most C libraries that call back take a `void *` as well, which they pass to every call untouched, for the caller's data. `csrc/walk.c`, which cc builds into the program, calls a function for each word of a text:

```console runnable
$ cat csrc/walk.c
#include <stdlib.h>
#include <string.h>

/* How many copies of a text walk_words has made and not freed yet. */
static int copies;

/* Calls each_word with each word of text, the words separated by spaces, and with data. Stops at
 * the first call that returns nonzero, and returns what it returned. Returns 0 after the last
 * word, or -1 if there's no memory for its copy of text. */
int walk_words(const char *text, int (*each_word)(const char *word, void *data), void *data)
{
    char *copy = strdup(text);
    if (copy == NULL) {
        return -1;
    }
    copies++;
    int result = 0;
    char *rest = NULL;
    for (char *word = strtok_r(copy, " ", &rest); word != NULL; word = strtok_r(NULL, " ", &rest)) {
        result = each_word(word, data);
        if (result != 0) {
            break;
        }
    }
    free(copy);
    copies--;
    return result;
}

/* How many copies of a text walk_words has made and not freed yet. */
int walk_copies(void)
{
    return copies;
}
$ cat build.rs
fn main() {
    println!("cargo::rerun-if-changed=csrc");
    cc::Build::new().file("csrc/walk.c").compile("walk");
}
$ cat src/main.rs
use std::ffi::{CStr, c_char, c_int, c_void};

/// What walk_words calls for each word.
type EachWord = unsafe extern "C" fn(word: *const c_char, data: *mut c_void) -> c_int;

unsafe extern "C" {
    fn walk_words(text: *const c_char, each_word: EachWord, data: *mut c_void) -> c_int;
}

/// Calls f with each word of text, through C's walk_words.
fn for_each_word<F: FnMut(&str)>(text: &CStr, mut f: F) {
    // SAFETY: text is a C string, and each_word::<F> gets a pointer to the F it expects
    unsafe { walk_words(text.as_ptr(), each_word::<F>, (&raw mut f).cast()) };
}

/// The C callback for for_each_word, one for each type of closure.
///
/// # Safety
///
/// word is a C string, and data points to an F.
unsafe extern "C" fn each_word<F: FnMut(&str)>(word: *const c_char, data: *mut c_void) -> c_int {
    // SAFETY: the caller promises data points to an F, which nothing else uses during the call
    let f = unsafe { &mut *data.cast::<F>() };
    // SAFETY: the caller promises a C string
    let word = unsafe { CStr::from_ptr(word) };
    f(&word.to_string_lossy());
    0
}

fn main() {
    let mut words = Vec::new();
    for_each_word(c"the quick brown fox", |word| {
        words.push(word.to_uppercase())
    });
    println!("{words:?}");
    let mut letters = 0;
    for_each_word(c"jumps over the lazy dog", |word| letters += word.len());
    println!("{letters} letters");
}
$ cargo run -q
["THE", "QUICK", "BROWN", "FOX"]
19 letters
```

- `walk_words` copies the text with `strdup`, because `strtok_r`, which splits it, writes a NUL after each word. It calls `each_word` with each word, a C string, and with `data`. A nonzero return stops the walk, and `walk_words` returns that number. It always frees its copy, and `copies` counts the ones it hasn't freed yet.
- `for_each_word` takes any closure, `F: FnMut(&str)`, and passes C a pointer to it as the `void *`: `&raw mut f` is a `*mut F`, and `.cast()` makes it a `*mut c_void`. `f` stays on `for_each_word`'s stack until `walk_words` returns, so the pointer is good for every call.
- `each_word::<F>` is the callback, a trampoline. It's generic, so the compiler makes one for each closure type, and each one knows its `F`: it casts `data` back to `&mut F`, turns the word into a `&str`, and calls the closure. The Rustonomicon does this with a struct: "This can be achieved by passing a raw pointer to the object down to the C library. The C library can then include the pointer to the Rust object in the notification."
- The first closure pushes the words onto a `Vec` it borrows, and the second adds up a count: 5 + 4 + 3 + 4 + 3 is `19 letters`. Neither is a `'static` or a global.
- The data pointer and the trampoline must agree: a `walk_words` call with `each_word::<F>` and a pointer to some other type is undefined behavior, which is why the `unsafe` block is in `for_each_word`, the one place that pairs them.

## A panic C can't unwind through

A panic unwinds: it goes back up the stack, dropping what each Rust frame owns, until something catches it. The closure panics at `fox`, and the next frame up is C:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    for_each_word(c"the quick brown fox jumps", |word| {
        if word == "fox" {
            panic!("no foxes");
        }
        println!("{word}");
    });
    println!("done");
}
$ cargo build -q && ./target/debug/words; echo "exit $?"
the
quick
brown

thread 'main' (37631) panicked at src/main.rs:33:13:
no foxes
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread 'main' (37631) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:225:5:
panic in a function that cannot unwind
stack backtrace:
      …
  19:     0xaaaab9b08fe0 - words[7853143b698e612a]::each_word::<words[7853143b698e612a]::main::{closure#0}>
                               at /home/learner/lab/words/src/main.rs:21:1
  20:     0xaaaab9b0941c - walk_words
                               at /home/learner/lab/words/csrc/walk.c:20:18
  21:     0xaaaab9b08ed0 - words[7853143b698e612a]::for_each_word::<words[7853143b698e612a]::main::{closure#0}>
                               at /home/learner/lab/words/src/main.rs:13:14
  22:     0xaaaab9b09310 - words[7853143b698e612a]::main
                               at /home/learner/lab/words/src/main.rs:31:5
      …
thread caused non-unwinding panic. aborting.
Aborted
exit 134
```

- `the`, `quick` and `brown` came through, and then the closure panicked: `thread 'main' (37631) panicked at src/main.rs:33:13`, with the message, `no foxes`. 37631 is the thread's ID.
- The panic got to the end of `each_word`, an `extern "C"` function, which can't unwind into its caller. So Rust panics again, `panic in a function that cannot unwind`, a panic that aborts the process, with a backtrace whatever `RUST_BACKTRACE` says. The catch_unwind docs: functions called from C "should be defined using extern "C", which ensures that if the Rust code panics, it is automatically caught and the process is aborted."
- The backtrace shows where it stopped: `each_word` at line 21, the start of the function, called from `walk_words` at line 20 of `walk.c`, the call to `each_word`, which `for_each_word` and `main` called.
- `Aborted` is the shell's, about a process killed by SIGABRT, and `exit 134` is 128 + 6, SIGABRT's number. `done` never printed.
- C has no way to deal with a panic: a C function in the middle doesn't expect its callee to leave without returning, and has no code to clean up if it does. Aborting is the safe thing to do, and Rust does it at every `extern "C"` boundary, without being asked.

## Catching a panic needs UnwindSafe

`std::panic::catch_unwind` runs a closure and returns `Err` if it panicked, so `each_word` could return 1 to C instead. The closure it runs can't capture just anything:

```console runnable
$ cargo build -q
error[E0277]: the type `&mut F` may not be safely transferred across an unwind boundary
   --> src/main.rs:26:36
    |
 26 |     match std::panic::catch_unwind(|| f(&word.to_string_lossy())) {
    |           ------------------------ --^^^^^^^^^^^^^^^^^^^^^^^^^^^
    |           |                        |
    |           |                        `&mut F` may not be safely transferred across an unwind boundary
    |           |                        within this `{closure@src/main.rs:26:36: 26:38}`
    |           required by a bound introduced by this call
    |
    = help: within `{closure@src/main.rs:26:36: 26:38}`, the trait `UnwindSafe` is not implemented for `&mut F`
note: required because it's used within this closure
   --> src/main.rs:26:36
    |
 26 |     match std::panic::catch_unwind(|| f(&word.to_string_lossy())) {
    |                                    ^^
note: required by a bound in `std::panic::catch_unwind`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/panic.rs:358:40
    |
358 | pub fn catch_unwind<F: FnOnce() -> R + UnwindSafe, R>(f: F) -> Result<R> {
    |                                        ^^^^^^^^^^ required by this bound in `catch_unwind`
help: use parentheses to call this type parameter
    |
 26 |     match std::panic::catch_unwind((|| f(&word.to_string_lossy()))(/* &str */)) {
    |                                    +                             +++++++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `words` (bin "words") due to 1 previous error
```

- `catch_unwind` takes `F: FnOnce() -> R + UnwindSafe`. The closure captures `f`, a `&mut F`, and a `&mut` isn't `UnwindSafe`. The std docs: "The general idea is that any mutable state which can be shared across catch_unwind is not unwind safe by default. This is because it is very easy to witness a broken invariant outside of catch_unwind as the data is simply accessed as usual."
- A closure that panics halfway through changing something can leave it half changed, and with a `&mut`, the code after `catch_unwind` could use it. Here nothing will: after a panic, the walk stops, and nothing calls the closure again.
- That's what `AssertUnwindSafe` says: "A simple wrapper around a type to assert that it is unwind safe." `UnwindSafe` isn't an `unsafe` trait. It's "a “speed bump” to alert users of catch_unwind that broken invariants may be witnessed", and the wrapper is how you say you've thought about it.
- The last `help` is a wrong guess: calling the closure there wouldn't help. The `help` on the trait is the one to read.

## Catching the panic, and carrying it past C

`each_word` catches the panic, keeps it, and stops the walk. Once C has returned, `for_each_word` panics again with the same payload, in Rust, where it can unwind:

```console runnable
$ cat src/main.rs
use std::any::Any;
use std::ffi::{CStr, c_char, c_int, c_void};
use std::panic::{self, AssertUnwindSafe};

/// What walk_words calls for each word.
type EachWord = unsafe extern "C" fn(word: *const c_char, data: *mut c_void) -> c_int;

unsafe extern "C" {
    fn walk_words(text: *const c_char, each_word: EachWord, data: *mut c_void) -> c_int;
    safe fn walk_copies() -> c_int;
}

/// A closure, and the panic it stopped with, if it did.
struct Walk<F> {
    f: F,
    panic: Option<Box<dyn Any + Send>>,
}

/// Calls f with each word of text, through C's walk_words. A panic in f stops the walk, and goes
/// on once C has returned.
fn for_each_word<F: FnMut(&str)>(text: &CStr, f: F) {
    let mut walk = Walk { f, panic: None };
    // SAFETY: text is a C string, and each_word::<F> gets a pointer to the Walk<F> it expects
    unsafe { walk_words(text.as_ptr(), each_word::<F>, (&raw mut walk).cast()) };
    if let Some(payload) = walk.panic {
        panic::resume_unwind(payload);
    }
}

/// The C callback for for_each_word. If f panics, it keeps the panic and returns 1, which stops
/// the walk.
///
/// # Safety
///
/// word is a C string, and data points to a Walk<F>.
unsafe extern "C" fn each_word<F: FnMut(&str)>(word: *const c_char, data: *mut c_void) -> c_int {
    // SAFETY: the caller promises data points to a Walk<F>, which nothing else uses during the
    // call
    let walk = unsafe { &mut *data.cast::<Walk<F>>() };
    // SAFETY: the caller promises a C string
    let word = unsafe { CStr::from_ptr(word) };
    match panic::catch_unwind(AssertUnwindSafe(|| (walk.f)(&word.to_string_lossy()))) {
        Ok(()) => 0,
        Err(payload) => {
            walk.panic = Some(payload);
            1
        }
    }
}

fn main() {
    let caught = panic::catch_unwind(|| {
        for_each_word(c"the quick brown fox jumps", |word| {
            if word == "fox" {
                panic!("no foxes");
            }
            println!("{word}");
        });
    });
    if let Err(payload) = caught {
        println!("caught: {:?}", payload.downcast_ref::<&str>());
    }
    println!("copies C didn't free: {}", walk_copies());
}
$ cargo build -q && ./target/debug/words; echo "exit $?"
the
quick
brown

thread 'main' (37687) panicked at src/main.rs:55:17:
no foxes
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
caught: Some("no foxes")
copies C didn't free: 0
exit 0
```

- `Walk<F>` is what `data` points to now: the closure and room for a panic. `Box<dyn Any + Send>` is a panic's payload, what `catch_unwind` returns in its `Err`: "The cause returned is the object with which panic was originally invoked."
- In `each_word`, `AssertUnwindSafe(|| (walk.f)(…))` wraps the closure. `(walk.f)(…)` calls the field `f`, and not a method named `f`. On `Err`, the payload goes into `walk.panic`, and 1 goes back to C.
- `walk_words` sees the 1, stops, frees its copy and returns. Then `for_each_word` calls `panic::resume_unwind(payload)`, which "Triggers a panic without invoking the panic hook. This is designed to be used in conjunction with catch_unwind to, for example, carry a panic across a layer of C code." That's why the message printed once, at the panic itself.
- `main` catches that panic too, to show it got there: its closure captures nothing, so it's `UnwindSafe`. `panic!("no foxes")` with no arguments to format makes a `&'static str` payload, so `downcast_ref::<&str>()` is `Some("no foxes")`. A message with arguments makes a `String`.
- `copies C didn't free: 0`: C ran to its end, and freed its copy. And `exit 0`: nothing aborted.
- The closure's caller sees an ordinary panic, as it would if `for_each_word` were Rust all the way down. For a library, that's often the right thing to do. Another one is to return an error.

## Unwinding through C

The other way is to let the panic through. `"C-unwind"` is the C ABI, with unwinding allowed. "If you expect Rust panics or foreign (e.g. C++) exceptions to cross an FFI boundary, that boundary must use the appropriate -unwind ABI string."

```console runnable
$ cat build.rs
fn main() {
    println!("cargo::rerun-if-changed=csrc");
    cc::Build::new()
        .file("csrc/walk.c")
        .flag("-fexceptions")
        .compile("walk");
}
$ cat src/main.rs
use std::ffi::{CStr, c_char, c_int, c_void};
use std::panic;

/// What walk_words calls for each word. It may unwind.
type EachWord = unsafe extern "C-unwind" fn(word: *const c_char, data: *mut c_void) -> c_int;

unsafe extern "C-unwind" {
    fn walk_words(text: *const c_char, each_word: EachWord, data: *mut c_void) -> c_int;
}

unsafe extern "C" {
    safe fn walk_copies() -> c_int;
}

/// Calls f with each word of text, through C's walk_words. A panic in f unwinds through C.
fn for_each_word<F: FnMut(&str)>(text: &CStr, mut f: F) {
    // SAFETY: text is a C string, and each_word::<F> gets a pointer to the F it expects
    unsafe { walk_words(text.as_ptr(), each_word::<F>, (&raw mut f).cast()) };
}

/// The C callback for for_each_word.
///
/// # Safety
///
/// word is a C string, and data points to an F.
unsafe extern "C-unwind" fn each_word<F: FnMut(&str)>(
    word: *const c_char,
    data: *mut c_void,
) -> c_int {
    // SAFETY: the caller promises data points to an F, which nothing else uses during the call
    let f = unsafe { &mut *data.cast::<F>() };
    // SAFETY: the caller promises a C string
    let word = unsafe { CStr::from_ptr(word) };
    f(&word.to_string_lossy());
    0
}

fn main() {
    let caught = panic::catch_unwind(|| {
        for_each_word(c"the quick brown fox jumps", |word| {
            if word == "fox" {
                panic!("no foxes");
            }
            println!("{word}");
        });
    });
    if let Err(payload) = caught {
        println!("caught: {:?}", payload.downcast_ref::<&str>());
    }
    println!("copies C didn't free: {}", walk_copies());
}
$ cargo build -q && ./target/debug/words; echo "exit $?"
the
quick
brown

thread 'main' (37768) panicked at src/main.rs:42:17:
no foxes
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
caught: Some("no foxes")
copies C didn't free: 1
exit 0
```

- `each_word` is an `extern "C-unwind" fn`, and so is the `EachWord` type and the declaration of `walk_words`: the panic leaves `each_word`, goes through `walk_words`, and on into Rust. `walk_copies` stays in a `"C"` block of its own: it can't unwind, and doesn't call anything that does.
- `-fexceptions` makes GCC compile C so that an unwind can pass through it: "If you do not specify this option, GCC enables it by default for languages like C++ that normally require exception handling, and disables it for languages like C that do not normally require it." The Reference says what happens without it: "Calling a Rust extern function that unwinds (with extern "C-unwind" or another ABI that permits unwinding) from code that does not support unwinding, such as code compiled with GCC or Clang using -fno-exceptions" is undefined behavior.
- `main` caught the panic, with the same payload. But `copies C didn't free: 1`: the unwind went through `walk_words` without running the rest of it, so the `free` and `copies--` never happened. Unwinding runs the destructors in each frame, "If the C++ frames have objects, their destructors will be called", and a C function has none.
- So `"C-unwind"` is for code that's ready to be unwound through: C++, with destructors, or C that holds nothing it would need to free or unlock at the time. For C like `walk_words`, catching the panic before it gets to C is the way.

## panic = "abort"

A Cargo profile can make every panic abort:

```console runnable
$ tail -n 2 Cargo.toml
[profile.dev]
panic = "abort"
$ cargo build -q && ./target/debug/words; echo "exit $?"
the
quick
brown

thread 'main' (37809) panicked at src/main.rs:42:17:
no foxes
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Aborted
exit 134
```

- `panic = "abort"` builds the program so that a panic stops the process where it happens, with no unwinding. `catch_unwind` has nothing to catch: "This function only catches unwinding panics, not those that abort the process."
- The `"C-unwind"` version aborted at the panic, with its message and `exit 134`, and without `caught`. The Rustonomicon: "Compiling with panic=abort will still cause panic! to immediately abort the process, regardless of which ABI is specified by the function that panics."
- It's the program that picks it, in its profile, for every crate it builds. A library can't count on `catch_unwind` working: with `panic = "abort"`, it aborts before any catching, which is still safe.
- The three ways, then: an `extern "C"` function aborts if a panic gets to it, the default and always safe; `catch_unwind` turns a panic into something C can handle, a return value, and `resume_unwind` can turn it back; `"C-unwind"` lets it through, only for code that's built and written for it.

## Check yourself

```quiz
id: rust-abi
question: "`sort(&mut values, descending)` fails with `expected \"C\" fn, found \"Rust\" fn`. `descending` has the right parameters. What's missing?"
options:
  - text: "`extern \"C\"` on `descending`: a plain `fn` has Rust's calling convention, and C would call it with C's"
    correct: true
  - text: "`#[unsafe(no_mangle)]` on `descending`"
    why: "C gets the function's address, not its name. The name only matters for C code that links to it."
  - text: "A cast: `descending as Compare`"
    why: "A cast can't change how a function takes its arguments. The function has to be compiled with the C ABI."
explain: "The ABI is part of a function pointer's type: `fn()` is `extern \"Rust\" fn()`, and a different type from `extern \"C\" fn()`."
```

```quiz
id: closure-callback
question: "Why can't a closure that captures a `Vec` be passed to C as the callback itself?"
options:
  - text: "A C function pointer is only an address of code, and the closure also has data, which C has nowhere to put"
    correct: true
  - text: "Closures can't be called from other threads"
    why: "Threads have nothing to do with it. Even a closure that captures nothing is a Rust-ABI function."
  - text: "C can't call generic functions"
    why: "`each_word::<F>` is generic, and C called it: each instance is an ordinary function with an address."
explain: "So the closure goes as the `void *` data, and a generic `extern \"C\"` trampoline, `each_word::<F>`, casts it back and calls it."
```

```quiz
id: null-callback
question: "A C function takes a callback that may be `NULL`. How do you write that parameter in Rust?"
options:
  - text: "`Option<unsafe extern \"C\" fn(…) -> c_int>`, the same size as the pointer, with `None` as `NULL`"
    correct: true
  - text: "`unsafe extern \"C\" fn(…) -> c_int`, checked with `is_null()`"
    why: "A function pointer has no `is_null`: Rust assumes it isn't null, so a `NULL` from C would be undefined behavior."
  - text: "`*const c_void`"
    why: "C would accept it, but Rust couldn't call it without a cast, and the signature says nothing about what the function takes."
explain: "The program printed `8 8`: `size_of::<Compare>()` and `size_of::<Option<Compare>>()`."
```

```quiz
id: abort
question: "A Rust callback, an `extern \"C\" fn` that C calls, panics. What happens?"
options:
  - text: "The panic can't leave the function, so Rust aborts the process with `panic in a function that cannot unwind`"
    correct: true
  - text: "The panic unwinds through C, back to the Rust code that called C"
    why: "That's `\"C-unwind\"`. An `extern \"C\"` function stops the unwinding, by aborting."
  - text: "C gets a return value of -1"
    why: "Rust can't know what return value C would understand. It needs code of yours, with `catch_unwind`, to return one."
explain: "It's safe, and the default: C code in the middle never finds itself unwound."
```

```quiz
id: unwind-safe
question: "`catch_unwind(|| f(&word))`, with `f: &mut F`, fails with ``the type `&mut F` may not be safely transferred across an unwind boundary``. When is `AssertUnwindSafe` fine?"
options:
  - text: "When nothing uses what the closure was changing after a panic, as here, where the walk stops and the panic goes on"
    correct: true
  - text: "Always: `UnwindSafe` is only a lint"
    why: "It's a reminder, but of a real problem: a panic halfway through a change can leave a value broken, and code after `catch_unwind` could use it."
  - text: "Never: it makes the code undefined behavior"
    why: "`UnwindSafe` isn't an `unsafe` trait, and asserting it isn't `unsafe`. The worst case is a broken invariant, not undefined behavior."
explain: "\"Types such as &mut T and &RefCell<T> are examples which are not unwind safe.\""
```

```quiz
id: resume-unwind
question: "`each_word` catches a panic, and `for_each_word` calls `resume_unwind(payload)` after C returns. Why did `no foxes` print only once?"
options:
  - text: "`resume_unwind` panics without calling the panic hook, which prints the message"
    correct: true
  - text: "`catch_unwind` stops the hook from printing"
    why: "The hook ran at the panic itself, before anything was caught: that's the one message."
  - text: "The second panic has an empty payload"
    why: "It's the same payload: `main` caught it and printed `Some(\"no foxes\")`."
explain: "\"This is designed to be used in conjunction with catch_unwind to, for example, carry a panic across a layer of C code.\""
```

```quiz
id: c-unwind-cleanup
question: "With `\"C-unwind\"`, the panic went through `walk_words` and was caught in `main`. Why was C's copy of the text never freed?"
options:
  - text: "Unwinding left `walk_words` without running the rest of it, and C has no destructors to run on the way"
    correct: true
  - text: "`catch_unwind` in `main` stopped the unwinding too early"
    why: "The panic had already gone through `walk_words` by then. The `free` was after the call to `each_word`, which never returned."
  - text: "Without `-fexceptions`, GCC drops the `free`"
    why: "The C was built with `-fexceptions`. It made unwinding through C possible, and runs no C code on the way."
explain: "`\"C-unwind\"` suits C++ with destructors, or C that holds nothing to clean up. For `walk_words`, catching the panic first was right."
```

```quiz
id: panic-abort
question: "A program is built with `panic = \"abort\"`, and a library it uses catches panics in its callbacks with `catch_unwind`. What happens when one panics?"
options:
  - text: "The process aborts at the panic: `catch_unwind` only catches panics that unwind"
    correct: true
  - text: "`catch_unwind` catches it, as with `panic = \"unwind\"`"
    why: "With `abort`, nothing unwinds, so there's nothing to catch. The program printed the message and `exit 134`."
  - text: "The build fails, because the library uses `catch_unwind`"
    why: "It builds. `catch_unwind` just never returns `Err`."
explain: "The program picks the strategy, for every crate in it. Either way, no panic gets into C."
```

```command
id: backtrace
question: "In `~/lab/words`, run the program quietly with Cargo, with a backtrace printed for a panic."
accept: [RUST_BACKTRACE=1 cargo run -q]
pattern: '^RUST_BACKTRACE=(1|full) cargo run( -q| --quiet)?$'
placeholder: RUST_BACKTRACE=… cargo …
```

## Practice

```task
id: csort
title: A closure for qsort_r
goal: |
  `~/lab/csort` is a library with one function to write:

      pub fn sort_by<F: FnMut(&i32, &i32) -> Ordering>(values: &mut [i32], compare: F)

  It sorts `values` in the order `compare` says, as the slice method of the same name does. But it sorts with C: glibc's `qsort_r`, which is `qsort` with a pointer of the caller's, passed to every call of the comparison function:

      void qsort_r(void *base, size_t nmemb, size_t size,
                   int (*compar)(const void *, const void *, void *), void *arg);

  `compare` can be any closure, one that captures and changes variables too. (The BSDs and macOS have a `qsort_r` with the parameters in another order: this is glibc's.)
hints:
  - "Declare `qsort_r` in an `unsafe extern \"C\"` block. The comparison function's type is `unsafe extern \"C\" fn(*const c_void, *const c_void, *mut c_void) -> c_int`."
  - "Write a generic `unsafe extern \"C\" fn` for it, one for each `F`, that casts the third pointer back to `&mut F` and the first two to `&i32`, and returns `compare(a, b) as c_int`."
  - "Pass `qsort_r` the closure's address as the last argument: `(&raw mut compare).cast()`."
folder: /home/learner/lab/csort
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/csort/Cargo.toml ]; then
    pkg /home/learner/lab/csort
    cat > /home/learner/lab/csort/src/lib.rs <<'RS'
  //! Sorting with glibc's qsort_r.

  use std::cmp::Ordering;

  /// Sorts values in the order compare says, with glibc's qsort_r.
  pub fn sort_by<F: FnMut(&i32, &i32) -> Ordering>(values: &mut [i32], compare: F) {
      todo!()
  }
  RS
  fi
checks:
  - name: sort_by sorts in the closure's order
    run: |
      sy-test /home/learner/lab/csort <<'RS'
      use csort::sort_by;

      #[test]
      fn both_ways() {
          let mut v = [5, -3, i32::MAX, 0, i32::MIN, 42, -3];
          sort_by(&mut v, |a, b| a.cmp(b));
          assert_eq!(v, [i32::MIN, -3, -3, 0, 5, 42, i32::MAX]);
          sort_by(&mut v, |a, b| b.cmp(a));
          assert_eq!(v, [i32::MAX, 42, 5, 0, -3, -3, i32::MIN]);
      }

      #[test]
      fn a_closure_with_state() {
          let mut v = [7, -2, 9, -8, 1];
          let mut calls = 0;
          sort_by(&mut v, |a, b| {
              calls += 1;
              a.abs().cmp(&b.abs()).then(a.cmp(b))
          });
          assert_eq!(v, [1, -2, 7, -8, 9]);
          assert!(calls > 0, "the closure was never called");
      }

      #[test]
      fn short_slices() {
          let mut none: [i32; 0] = [];
          sort_by(&mut none, |a, b| a.cmp(b));
          let mut one = [3];
          sort_by(&mut one, |a, b| a.cmp(b));
          assert_eq!(one, [3]);
      }
      RS
    expect: ok
    timeout: 180
  - name: sort_by sorts with glibc's qsort_r
    run: |
      sy-test /home/learner/lab/csort <<'RS'
      use csort::sort_by;

      #[test]
      fn calls_qsort_r() {
          let mut v = [2, 1];
          sort_by(&mut v, |a, b| a.cmp(b));
          // nm -D lists the symbols a program links from shared libraries, U for the ones it uses
          let program = std::env::current_exe().unwrap();
          let nm = std::process::Command::new("nm").arg("-D").arg(program).output().unwrap();
          let symbols = String::from_utf8_lossy(&nm.stdout);
          let linked = symbols.lines().any(|line| line.trim_start().starts_with("U qsort_r@"));
          assert!(linked, "sort_by doesn't call qsort_r");
      }
      RS
    expect: ok
    timeout: 180
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/csort
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/csort
  cat > src/lib.rs <<'RS'
  //! Sorting with glibc's qsort_r.

  use std::cmp::Ordering;
  use std::ffi::{c_int, c_void};

  /// qsort_r's comparison function, which gets qsort_r's last argument too.
  type Compare = unsafe extern "C" fn(*const c_void, *const c_void, *mut c_void) -> c_int;

  unsafe extern "C" {
      fn qsort_r(base: *mut c_void, len: usize, size: usize, compare: Compare, data: *mut c_void);
  }

  /// Sorts values in the order compare says, with glibc's qsort_r.
  pub fn sort_by<F: FnMut(&i32, &i32) -> Ordering>(values: &mut [i32], mut compare: F) {
      let (base, len) = (values.as_mut_ptr().cast(), values.len());
      let data = (&raw mut compare).cast();
      // SAFETY: values has len i32s, and compare_with::<F> gets data, a pointer to the F it expects
      unsafe { qsort_r(base, len, size_of::<i32>(), compare_with::<F>, data) };
  }

  /// The comparison function for sort_by, which calls the F at data.
  ///
  /// # Safety
  ///
  /// a and b point to i32s, and data to an F.
  unsafe extern "C" fn compare_with<F: FnMut(&i32, &i32) -> Ordering>(
      a: *const c_void,
      b: *const c_void,
      data: *mut c_void,
  ) -> c_int {
      // SAFETY: the caller promises an F, which nothing else uses during the call
      let compare = unsafe { &mut *data.cast::<F>() };
      // SAFETY: the caller promises two i32s
      let (a, b) = unsafe { (&*a.cast::<i32>(), &*b.cast::<i32>()) };
      compare(a, b) as c_int
  }
  RS
  cargo build
```

```task
id: pairs
title: A panic past C
goal: |
  `~/lab/pairs` is a Rust library for `csrc/pairs.c`, which its `build.rs` compiles with cc:

      int parse_pairs(const char *text,
                      int (*on_pair)(const char *key, const char *value, void *data),
                      void *data);
      int pairs_live(void);

  `parse_pairs` calls `on_pair` with the key and value of each `key=value` pair in `text`, the pairs separated by semicolons, and with `data`. It skips a pair with no `=`. It splits a copy of `text`, which it frees before it returns, and `pairs_live` says how many copies it hasn't freed yet. A nonzero return from `on_pair` stops it, and it returns that number.

  `src/lib.rs` declares `pairs_live`. Write `for_each_pair` there:

      pub fn for_each_pair<F: FnMut(&str, &str)>(text: &CStr, f: F)

  It calls `f` with each key and value, through `parse_pairs`. And a panic in `f` must neither abort the process nor go through C: it stops the parse, and once C has returned, and freed its copy, it goes on in `for_each_pair`'s caller, with the same payload, as if C weren't there.
hints:
  - "Pass C a pointer to a struct with the closure and an `Option<Box<dyn Any + Send>>` for a panic, and write a generic `unsafe extern \"C\"` callback that casts it back."
  - "In the callback, `std::panic::catch_unwind(AssertUnwindSafe(|| …))` runs the closure. On `Err`, keep the payload and return 1."
  - "After `parse_pairs` returns, `std::panic::resume_unwind(payload)` carries a kept panic on."
folder: /home/learner/lab/pairs
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/pairs/Cargo.toml ]; then
    pkg /home/learner/lab/pairs
    printf '\n[build-dependencies]\ncc = "1"\n' >> /home/learner/lab/pairs/Cargo.toml
    mkdir -p /home/learner/lab/pairs/csrc
    cat > /home/learner/lab/pairs/csrc/pairs.c <<'C'
  #include <stdlib.h>
  #include <string.h>

  /* How many copies of a text parse_pairs has made and not freed yet. */
  static int live;

  /* Calls on_pair with the key and value of each key=value pair in text, the pairs separated by
   * semicolons, and with data. Skips a pair with no =. Stops at the first call that returns
   * nonzero, and returns what it returned. Returns 0 after the last pair, or -1 if there's no
   * memory for its copy of text, which it splits in place. */
  int parse_pairs(const char *text, int (*on_pair)(const char *key, const char *value, void *data),
                  void *data)
  {
      char *copy = strdup(text);
      if (copy == NULL) {
          return -1;
      }
      live++;
      int result = 0;
      char *rest = NULL;
      for (char *pair = strtok_r(copy, ";", &rest); pair != NULL; pair = strtok_r(NULL, ";", &rest)) {
          char *eq = strchr(pair, '=');
          if (eq == NULL) {
              continue;
          }
          *eq = '\0';
          result = on_pair(pair, eq + 1, data);
          if (result != 0) {
              break;
          }
      }
      free(copy);
      live--;
      return result;
  }

  /* How many copies of a text parse_pairs has made and not freed yet. */
  int pairs_live(void)
  {
      return live;
  }
  C
    cat > /home/learner/lab/pairs/build.rs <<'RS'
  fn main() {
      println!("cargo::rerun-if-changed=csrc");
      cc::Build::new().file("csrc/pairs.c").compile("pairs");
  }
  RS
    cat > /home/learner/lab/pairs/src/lib.rs <<'RS'
  //! key=value pairs, split by the C in csrc/pairs.c.

  use std::ffi::{CStr, c_int};

  unsafe extern "C" {
      /// How many copies of a text parse_pairs has made and not freed yet.
      pub safe fn pairs_live() -> c_int;
  }

  /// Calls f with the key and value of each pair in text, through C's parse_pairs. A panic in f
  /// stops the parse, and goes on in the caller once C has returned.
  pub fn for_each_pair<F: FnMut(&str, &str)>(text: &CStr, f: F) {
      todo!()
  }
  RS
  fi
checks:
  - name: for_each_pair calls the closure with each pair
    run: |
      sy-test /home/learner/lab/pairs <<'RS'
      use pairs::for_each_pair;

      #[test]
      fn every_pair() {
          let mut seen = Vec::new();
          for_each_pair(c"name=Ada;junk;lang=Rust;year=1843", |key, value| {
              seen.push(format!("{key}:{value}"));
          });
          assert_eq!(seen, ["name:Ada", "lang:Rust", "year:1843"]);
      }
      RS
    expect: ok
    timeout: 180
  - name: A panic in the closure stops the parse, and reaches the caller after C has cleaned up
    run: |
      sy-test /home/learner/lab/pairs <<'RS'
      use pairs::{for_each_pair, pairs_live};
      use std::panic::{self, AssertUnwindSafe};

      #[test]
      fn a_panic_reaches_the_caller() {
          let mut seen = Vec::new();
          let caught = panic::catch_unwind(AssertUnwindSafe(|| {
              for_each_pair(c"a=1;b=2;c=3", |key, _| {
                  seen.push(key.to_string());
                  if key == "b" {
                      panic!("no b");
                  }
              });
          }));
          let payload = caught.expect_err("the panic didn't reach the caller");
          assert_eq!(payload.downcast_ref::<&str>(), Some(&"no b"));
          assert_eq!(seen, ["a", "b"], "the parse didn't stop at the panic");
          assert_eq!(pairs_live(), 0, "C never freed its copy of the text");
      }
      RS
    expect: ok
    timeout: 180
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/pairs
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/pairs
  cat > src/lib.rs <<'RS'
  //! key=value pairs, split by the C in csrc/pairs.c.

  use std::any::Any;
  use std::ffi::{CStr, c_char, c_int, c_void};
  use std::panic::{self, AssertUnwindSafe};

  /// What parse_pairs calls for each pair.
  type OnPair = unsafe extern "C" fn(*const c_char, *const c_char, *mut c_void) -> c_int;

  unsafe extern "C" {
      /// How many copies of a text parse_pairs has made and not freed yet.
      pub safe fn pairs_live() -> c_int;
      fn parse_pairs(text: *const c_char, on_pair: OnPair, data: *mut c_void) -> c_int;
  }

  /// A closure, and the panic it stopped with, if it did.
  struct Parse<F> {
      f: F,
      panic: Option<Box<dyn Any + Send>>,
  }

  /// Calls f with the key and value of each pair in text, through C's parse_pairs. A panic in f
  /// stops the parse, and goes on in the caller once C has returned.
  pub fn for_each_pair<F: FnMut(&str, &str)>(text: &CStr, f: F) {
      let mut parse = Parse { f, panic: None };
      // SAFETY: text is a C string, and on_pair::<F> gets a pointer to the Parse<F> it expects
      unsafe { parse_pairs(text.as_ptr(), on_pair::<F>, (&raw mut parse).cast()) };
      if let Some(payload) = parse.panic {
          panic::resume_unwind(payload);
      }
  }

  /// The callback for for_each_pair. If f panics, it keeps the panic and returns 1, which stops
  /// the parse.
  ///
  /// # Safety
  ///
  /// key and value are C strings, and data points to a Parse<F>.
  unsafe extern "C" fn on_pair<F: FnMut(&str, &str)>(
      key: *const c_char,
      value: *const c_char,
      data: *mut c_void,
  ) -> c_int {
      // SAFETY: the caller promises a Parse<F>, which nothing else uses during the call
      let parse = unsafe { &mut *data.cast::<Parse<F>>() };
      // SAFETY: the caller promises two C strings
      let (key, value) = unsafe { (CStr::from_ptr(key), CStr::from_ptr(value)) };
      let call = || (parse.f)(&key.to_string_lossy(), &value.to_string_lossy());
      match panic::catch_unwind(AssertUnwindSafe(call)) {
          Ok(()) => 0,
          Err(payload) => {
              parse.panic = Some(payload);
              1
          }
      }
  }
  RS
  cargo build
```
