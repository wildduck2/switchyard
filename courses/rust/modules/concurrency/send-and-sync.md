---
id: send-and-sync
title: "Send and Sync"
summary: "Two marker traits are how the compiler knows what may cross threads. `Send` means a value can move to another thread, and `Sync` means a reference to it can be shared with other threads. `thread::spawn` requires `Send`, which is where E0277 came from in the last lesson. This lesson reads that error for an `Rc` and for a `RefCell`, and asks the compiler about eighteen std types to build a table of which are which. It sees the traits worked out for your own structs, a `MutexGuard` that can't leave its thread, and a raw pointer made `Send` with `unsafe impl`."
minutes: 35
objectives:
  - "Define `Send` and `Sync`, and explain why `T` is `Sync` exactly when `&T` is `Send`"
  - "Read E0277 for an `Rc` sent to a thread and a `RefCell` shared between threads, and find the type that causes it"
  - "Say whether common std types are `Send` and `Sync`, and work it out for wrappers such as `Arc<T>`, `Mutex<T>` and `&T`"
  - "Explain how a struct gets `Send` and `Sync` from its fields"
  - "Explain why a `MutexGuard` isn't `Send`"
  - "Implement `Send` with `unsafe impl` for a type the compiler can't check, with a `SAFETY` comment"
sources:
  - title: "The Rust Programming Language, Extensible Concurrency with Send and Sync"
    url: https://doc.rust-lang.org/book/ch16-04-extensible-concurrency-sync-and-send.html
  - title: "The Rustonomicon, Send and Sync"
    url: https://doc.rust-lang.org/nomicon/send-and-sync.html
  - title: "The Rust standard library, Trait std::marker::Send"
    url: https://doc.rust-lang.org/std/marker/trait.Send.html
resources:
  - title: "The Rust standard library, Trait std::marker::Sync"
    url: https://doc.rust-lang.org/std/marker/trait.Sync.html
    kind: reference
    note: "What `Sync` promises, why `Cell` and `RefCell` aren't, and the full list of std types that implement it, with their conditions."
  - title: "Rust error codes, E0277"
    url: https://doc.rust-lang.org/error_codes/E0277.html
    kind: reference
    note: "The trait-bound error in general: a type used where a trait it doesn't implement is required, with `Send` as one case."
  - title: "The Rust Reference, Special types and traits: auto traits"
    url: https://doc.rust-lang.org/reference/special-types-and-traits.html#auto-traits
    kind: reference
    note: "The rules that make `Send` and `Sync` automatic for a struct, enum or closure, and how a negative impl turns them off."
---

## Send, and an Rc that isn't

"The Send marker trait indicates that ownership of values of the type implementing Send can be transferred between threads." `thread::spawn` requires it, `F: FnOnce() -> T + Send + 'static`, and a closure is `Send` when everything it captures is. Here a thread gets an `Rc`:

```console runnable
$ cat src/main.rs
use std::rc::Rc;
use std::thread;

fn main() {
    let names = Rc::new(vec![String::from("ada"), String::from("grace")]);

    let copy = Rc::clone(&names);
    let handle = thread::spawn(move || {
        println!("the thread sees {copy:?}");
    });

    handle.join().unwrap();
    println!("main sees {names:?}");
}
$ cargo build -q
error[E0277]: `Rc<Vec<String>>` cannot be sent between threads safely
   --> src/main.rs:8:32
    |
  8 |       let handle = thread::spawn(move || {
    |                    ------------- ^------
    |                    |             |
    |  __________________|_____________within this `{closure@src/main.rs:8:32: 8:39}`
    | |                  |
    | |                  required by a bound introduced by this call
  9 | |         println!("the thread sees {copy:?}");
 10 | |     });
    | |_____^ `Rc<Vec<String>>` cannot be sent between threads safely
    |
    = help: within `{closure@src/main.rs:8:32: 8:39}`, the trait `Send` is not implemented for `Rc<Vec<String>>`
note: required because it's used within this closure
   --> src/main.rs:8:32
    |
  8 |     let handle = thread::spawn(move || {
    |                                ^^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
128 |     F: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `marker` (bin "marker") due to 1 previous error
```

- `error[E0277]: `Rc<Vec<String>>` cannot be sent between threads safely`. The error points at the `spawn`, and the label under the closure says it's `within this ...` closure: the closure isn't `Send`, because of what's inside it.
- `the trait `Send` is not implemented for `Rc<Vec<String>>``, and `required because it's used within this closure`: the compiler walks from the closure to the field that broke it.
- `note: required by a bound in `spawn``: the `F: Send` in `spawn`'s signature is the requirement that failed.
- The Book: `Rc<T>` "cannot implement Send because if you cloned an Rc<T> value and tried to transfer ownership of the clone to another thread, both threads might update the reference count at the same time."

`Arc` is the type that can:

```console runnable
$ sed -i 's/Rc/Arc/g; s/^use std::rc::Arc;$/use std::sync::Arc;/' src/main.rs && sed -n '1,8p' src/main.rs
use std::sync::Arc;
use std::thread;

fn main() {
    let names = Arc::new(vec![String::from("ada"), String::from("grace")]);

    let copy = Arc::clone(&names);
    let handle = thread::spawn(move || {
$ cargo run -q
the thread sees ["ada", "grace"]
main sees ["ada", "grace"]
```

- The `sed` changed every `Rc` to `Arc`, and fixed the `use` line to `std::sync::Arc`. The program ran, and both threads printed the names.
- An `Arc`'s count is changed atomically, so two threads can clone and drop their `Arc`s at the same time.

## Sync, and a RefCell that isn't

"The Sync marker trait indicates that it is safe for the type implementing Sync to be referenced from multiple threads. In other words, any type T implements Sync if &T (an immutable reference to T) implements Send". Sharing a value through an `Arc` is sharing references to it, so an `Arc<T>` can cross threads only when `T` is `Sync`. A `RefCell` isn't:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::sync::Arc;
use std::thread;

fn main() {
    let hits = Arc::new(RefCell::new(0));

    let h = Arc::clone(&hits);
    let handle = thread::spawn(move || {
        *h.borrow_mut() += 1;
    });

    handle.join().unwrap();
    println!("hits: {}", hits.borrow());
}
$ cargo build -q
error[E0277]: `RefCell<i32>` cannot be shared between threads safely
   --> src/main.rs:9:32
    |
  9 |       let handle = thread::spawn(move || {
    |  __________________-------------_^
    | |                  |
    | |                  required by a bound introduced by this call
 10 | |         *h.borrow_mut() += 1;
 11 | |     });
    | |_____^ `RefCell<i32>` cannot be shared between threads safely
    |
    = help: the trait `Sync` is not implemented for `RefCell<i32>`
    = note: if you want to do aliasing and mutation between multiple threads, use `std::sync::RwLock` instead
    = note: required for `Arc<RefCell<i32>>` to implement `Send`
note: required because it's used within this closure
   --> src/main.rs:9:32
    |
  9 |     let handle = thread::spawn(move || {
    |                                ^^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
128 |     F: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `marker` (bin "marker") due to 1 previous error
```

- `error[E0277]: `RefCell<i32>` cannot be shared between threads safely`. Not "sent" this time but "shared": the trait missing is `Sync`, `the trait `Sync` is not implemented for `RefCell<i32>``.
- The notes walk outwards: `Arc<RefCell<i32>>` would be `Send` only if `RefCell<i32>` were `Sync` (`required for `Arc<RefCell<i32>>` to implement `Send``), and the closure holds that `Arc`.
- The compiler suggests `std::sync::RwLock` instead: the thread-safe version of the same idea, one writer or many readers, with a lock instead of a counter.
- "The implementation of borrow checking that RefCell<T> does at runtime is not thread-safe." Its borrow count is a plain integer, like `Rc`'s count. Two threads calling `borrow_mut` at once could both see it free.

## Which types are which

`Send` and `Sync` have no methods, so asking about a type means asking the compiler. `check.sh` writes a function that requires a trait, `fn needs<T: Send>() {}`, and a call to it with each type, and compiles it. It compiles exactly when the type has the trait:

```console runnable
$ cat check.sh
# check.sh TYPE...: whether each TYPE is Send and whether it's Sync, by compiling a call to a
# function that requires each
out=$(mktemp -d)
for t in "$@"; do
  for tr in Send Sync; do
    printf 'use std::{cell::*, rc::Rc, sync::*};\n#[allow(dead_code)]\nfn needs<T: %s>() {}\n#[allow(dead_code)]\nfn check() { needs::<%s>(); }\n' "$tr" "$t" > check.rs
    if rustc --edition 2024 --crate-type lib --emit metadata --out-dir "$out" check.rs 2>/dev/null; then eval "$tr=yes"; else eval "$tr=no"; fi
  done
  printf '%-22s Send: %-3s  Sync: %s\n' "$t" "$Send" "$Sync"
done
rm -r "$out"
$ sh check.sh i32 String 'Vec<u8>' '&str' 'Box<i32>' 'Rc<i32>' 'Arc<i32>' 'Cell<i32>' 'RefCell<i32>' 'Mutex<i32>' 'RwLock<i32>' 'Arc<Mutex<i32>>' 'Arc<RefCell<i32>>' 'Mutex<Cell<i32>>' "MutexGuard<'static, i32>" '*const i32' '&Cell<i32>' '&Mutex<i32>'
i32                    Send: yes  Sync: yes
String                 Send: yes  Sync: yes
Vec<u8>                Send: yes  Sync: yes
&str                   Send: yes  Sync: yes
Box<i32>               Send: yes  Sync: yes
Rc<i32>                Send: no   Sync: no
Arc<i32>               Send: yes  Sync: yes
Cell<i32>              Send: yes  Sync: no
RefCell<i32>           Send: yes  Sync: no
Mutex<i32>             Send: yes  Sync: yes
RwLock<i32>            Send: yes  Sync: yes
Arc<Mutex<i32>>        Send: yes  Sync: yes
Arc<RefCell<i32>>      Send: no   Sync: no
Mutex<Cell<i32>>       Send: yes  Sync: yes
MutexGuard<'static, i32> Send: no   Sync: yes
*const i32             Send: no   Sync: no
&Cell<i32>             Send: no   Sync: no
&Mutex<i32>            Send: yes  Sync: yes
```

- `--crate-type lib --emit metadata --out-dir "$out"`: compile the file as a library, only as far as checking it, and put the small `.rmeta` file that writes in a temporary directory, which the script deletes at the end. What the script uses is the exit status. `-o /dev/null` would fail for every type: rustc first makes a temporary directory beside its output, and the learner can't make one in `/dev`.
- Most types are both: `i32`, `String`, `Vec<u8>`, `&str`, `Box<i32>`. The Nomicon: "Almost all primitives are Send and Sync, and as a consequence pretty much all types you’ll ever interact with are Send and Sync."
- `Rc<i32>` is neither: "Rc isn’t Send or Sync (because the refcount is shared and unsynchronized)."
- `Cell<i32>` and `RefCell<i32>` are `Send`, not `Sync`. Moving one to another thread is fine: one thread owns it then. Sharing one is not, because both threads could change it through `&`.
- `Mutex<i32>` and `RwLock<i32>` are both. `Mutex<Cell<i32>>` is both too: a `Mutex<T>` is `Sync` when `T` is only `Send`, because the lock lets one thread at a time reach the `Cell`. That's what a mutex is for.
- `Arc<i32>` and `Arc<Mutex<i32>>` are both. `Arc<RefCell<i32>>` is neither: an `Arc<T>` is `Send` and `Sync` only when `T` is both, because every thread with a clone reaches the same `T`.
- `MutexGuard<'static, i32>` is `Sync` and not `Send`. The next section is about why.
- `*const i32` is neither: "raw pointers are neither Send nor Sync (because they have no safety guards)."
- `&Cell<i32>` is neither, and `&Mutex<i32>` both: a `&T` is `Send` exactly when `T` is `Sync`. That's the definition of `Sync`, read the other way round.

## Your own types

"Any type composed entirely of Send types is automatically marked as Send as well", and the same goes for `Sync`. They're auto traits: nobody writes `impl Send for Point`. A struct with an `Rc` field loses both:

```console runnable
$ cat src/main.rs
use std::rc::Rc;
use std::thread;

#[derive(Debug)]
struct Point {
    x: i32,
    y: i32,
}

#[derive(Debug)]
struct Shared {
    point: Rc<Point>,
}

fn main() {
    let p = Point { x: 1, y: 2 };
    thread::spawn(move || println!("{p:?}")).join().unwrap();

    let s = Shared { point: Rc::new(Point { x: 3, y: 4 }) };
    thread::spawn(move || println!("{s:?}")).join().unwrap();
}
$ cargo build -q
error[E0277]: `Rc<Point>` cannot be sent between threads safely
   --> src/main.rs:20:19
    |
 20 |     thread::spawn(move || println!("{s:?}")).join().unwrap();
    |     ------------- -------^^^^^^^^^^^^^^^^^^
    |     |             |
    |     |             `Rc<Point>` cannot be sent between threads safely
    |     |             within this `{closure@src/main.rs:20:19: 20:26}`
    |     required by a bound introduced by this call
    |
    = help: within `{closure@src/main.rs:20:19: 20:26}`, the trait `Send` is not implemented for `Rc<Point>`
note: required because it appears within the type `Shared`
   --> src/main.rs:11:8
    |
 11 | struct Shared {
    |        ^^^^^^
note: required because it's used within this closure
   --> src/main.rs:20:19
    |
 20 |     thread::spawn(move || println!("{s:?}")).join().unwrap();
    |                   ^^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
128 |     F: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `marker` (bin "marker") due to 1 previous error
```

- `Point` has two `i32`s, so it's `Send`: the one error is about the second `spawn`, line 20, and nothing about the first, which moves a `Point`.
- `Shared` has an `Rc<Point>`, so it isn't. `error[E0277]: `Rc<Point>` cannot be sent between threads safely`, then `required because it appears within the type `Shared``: the compiler names the field's type, then the struct that contains it.
- Enums, tuples and closures work the same way: each is `Send` when every value in it is.

## A guard stays on its thread

A `MutexGuard` is `Sync` but not `Send`. This program locks a mutex on `main`, and moves the guard into a thread:

```console runnable
$ cat src/main.rs
use std::sync::Mutex;
use std::thread;

static TOTAL: Mutex<i32> = Mutex::new(0);

fn main() {
    let guard = TOTAL.lock().unwrap();
    thread::spawn(move || {
        println!("the thread has the guard: {}", *guard);
    })
    .join()
    .unwrap();
}
$ cargo build -q
error[E0277]: `std::sync::MutexGuard<'_, i32>` cannot be sent between threads safely
   --> src/main.rs:8:19
    |
  8 |       thread::spawn(move || {
    |       ------------- ^------
    |       |             |
    |  _____|_____________within this `{closure@src/main.rs:8:19: 8:26}`
    | |     |
    | |     required by a bound introduced by this call
  9 | |         println!("the thread has the guard: {}", *guard);
 10 | |     })
    | |_____^ `std::sync::MutexGuard<'_, i32>` cannot be sent between threads safely
    |
    = help: within `{closure@src/main.rs:8:19: 8:26}`, the trait `Send` is not implemented for `std::sync::MutexGuard<'_, i32>`
note: required because it's used within this closure
   --> src/main.rs:8:19
    |
  8 |     thread::spawn(move || {
    |                   ^^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
128 |     F: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `marker` (bin "marker") due to 1 previous error
```

- `error[E0277]: `std::sync::MutexGuard<'_, i32>` cannot be sent between threads safely`. The `'_` is the guard's lifetime, here `'static`, since `TOTAL` is a `static`.
- The standard library's source says why, above its `impl !Send for MutexGuard`: "A MutexGuard is not Send to maximize platform portability. On platforms that use POSIX threads (commonly referred to as pthreads) there is a requirement to release mutex locks on the same thread they were acquired." Dropping a guard releases the lock, so a guard has to be dropped on the thread that made it.
- Sharing a `&MutexGuard` doesn't move the unlock, so a guard can be `Sync`. The source again: "`T` must be `Sync` for a MutexGuard<T> to be `Sync` because it is possible to get a `&T` from `&MutexGuard` (via `Deref`)."

To give another thread the data, give it the `Mutex` (by `&`, or in an `Arc`), and let it lock it there.

## unsafe impl Send

A raw pointer isn't `Send`, so a struct with one isn't either, even when the program uses it safely. `Slot` holds a pointer to a `static` array that nothing writes to:

```console runnable
$ cat src/main.rs
use std::thread;

// a pointer to bytes that live as long as the program
struct Slot {
    ptr: *const u8,
}

impl Slot {
    fn first(&self) -> u8 {
        unsafe { *self.ptr }
    }
}

fn main() {
    static BYTES: [u8; 3] = [1, 2, 3];
    let slot = Slot { ptr: BYTES.as_ptr() };
    thread::spawn(move || println!("first byte: {}", slot.first()))
        .join()
        .unwrap();
}
$ cargo build -q
error[E0277]: `*const u8` cannot be sent between threads safely
   --> src/main.rs:17:19
    |
 17 |     thread::spawn(move || println!("first byte: {}", slot.first()))
    |     ------------- -------^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
    |     |             |
    |     |             `*const u8` cannot be sent between threads safely
    |     |             within this `{closure@src/main.rs:17:19: 17:26}`
    |     required by a bound introduced by this call
    |
    = help: within `{closure@src/main.rs:17:19: 17:26}`, the trait `Send` is not implemented for `*const u8`
note: required because it appears within the type `Slot`
   --> src/main.rs:4:8
    |
  4 | struct Slot {
    |        ^^^^
note: required because it's used within this closure
   --> src/main.rs:17:19
    |
 17 |     thread::spawn(move || println!("first byte: {}", slot.first()))
    |                   ^^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
128 |     F: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `marker` (bin "marker") due to 1 previous error
$ sed -i 's|^fn main() {$|// SAFETY: ptr points into a static that no one writes to, so reading it from another\n// thread is fine\nunsafe impl Send for Slot {}\n\nfn main() {|' src/main.rs && sed -n '3,18p' src/main.rs
// a pointer to bytes that live as long as the program
struct Slot {
    ptr: *const u8,
}

impl Slot {
    fn first(&self) -> u8 {
        unsafe { *self.ptr }
    }
}

// SAFETY: ptr points into a static that no one writes to, so reading it from another
// thread is fine
unsafe impl Send for Slot {}

fn main() {
$ cargo run -q
first byte: 1
```

- `error[E0277]: `*const u8` cannot be sent between threads safely`, then `required because it appears within the type `Slot``. The compiler can't know what the pointer points to, so it says no. The Nomicon: raw pointers are thread-unsafe "as more of a lint".
- The `sed` added `unsafe impl Send for Slot {}`, with a `// SAFETY:` comment that says why it's true. The program ran: `first byte: 1`.
- `Send` is an `unsafe trait`. "they are unsafe to implement, and other unsafe code can assume that they are correctly implemented." The compiler takes the `impl` on trust, and if the comment is wrong, so is the program: a data race, which safe Rust never has.

"Most uses of raw pointers should be encapsulated behind a sufficient abstraction that Send and Sync can be derived." `Vec`, `Box` and `Arc` hold raw pointers inside, and each has its own `unsafe impl`, with conditions on `T`, written once in the standard library. The unsafe Rust module comes back to these.

## Check yourself

```quiz
id: send-vs-sync
question: "Which says what `Send` and `Sync` each promise?"
options:
  - text: "`Send`: a value can move to another thread. `Sync`: a `&` to it can be used from several threads"
    correct: true
  - text: "`Send`: a value can go into a channel. `Sync`: a value is inside a `Mutex`"
    why: "Channels need `Send` because they move values between threads, but `Send` is about threads, not channels. `Sync` is about the type itself: `i32` is `Sync` with no mutex."
  - text: "`Send`: a value can be copied. `Sync`: a value can be cloned"
    why: "Those are `Copy` and `Clone`. `String` is `Send` and `Sync`, and not `Copy`."
explain: "The two are tied: \"any type T implements Sync if &T (an immutable reference to T) implements Send\"."
```

```quiz
id: refcell-error
question: "A thread gets an `Arc<RefCell<i32>>`. Which trait does the error say is missing, and on what?"
options:
  - text: "`Sync`, on `RefCell<i32>`: the `Arc` shares the cell between threads"
    correct: true
  - text: "`Send`, on `RefCell<i32>`"
    why: "`RefCell<i32>` is `Send`: the table showed it. The error said it `cannot be shared between threads safely`."
  - text: "`Send`, on `Arc`, since `Arc` never crosses threads"
    why: "`Arc` was made to cross threads. `Arc<T>` is `Send` when `T` is `Send + Sync`, and here `T` isn't `Sync`."
explain: "The notes walked outwards from the `RefCell` to the `Arc`, then the closure. `RwLock` or `Mutex` in place of the `RefCell` fixes it."
```

```quiz
id: mutex-cell
question: "Is `Mutex<Cell<i32>>` `Sync`?"
options:
  - text: "Yes: a `Mutex<T>` is `Sync` when `T` is `Send`, and `Cell<i32>` is"
    correct: true
  - text: "No: `Cell<i32>` isn't `Sync`, so nothing containing it is"
    why: "The lock is the exception: only the thread holding it reaches the `Cell`, so the `Cell` is never shared."
  - text: "Only when the mutex is inside an `Arc`"
    why: "The `Arc` doesn't change what the mutex is. `Mutex<Cell<i32>>` is `Sync` alone, which is why `Arc` of it is `Send`."
explain: "That's how a mutex turns a type that's only `Send` into one that can be shared."
```

```quiz
id: arc-condition
question: "When is `Arc<T>` `Send`?"
options:
  - text: "When `T` is both `Send` and `Sync`"
    correct: true
  - text: "Always: the count is atomic"
    why: "The count is safe, but the `T` is reachable from every thread with a clone. `Arc<RefCell<i32>>` was neither `Send` nor `Sync`."
  - text: "When `T` is `Send`"
    why: "Clones on two threads give both a `&T` at once, which needs `T: Sync`, and the last one to drop it drops the `T` on its thread, which needs `T: Send`."
explain: "`Arc` makes ownership thread-safe, not the value. `Arc<Mutex<T>>` gets both from the `Mutex`."
```

```quiz
id: struct-auto
question: "`struct Job { id: u32, name: String, log: Rc<Vec<String>> }`. Is `Job` `Send`?"
options:
  - text: "No: a struct is `Send` only when every field is, and `Rc` isn't"
    correct: true
  - text: "Yes: `Send` is only about the struct's own impl, and it has none"
    why: "`Send` is an auto trait: the compiler works it out from the fields, and the `Rc` field rules it out."
  - text: "Yes, if `Job` derives `Clone`"
    why: "`Clone` has nothing to do with it. The `Rc` field still isn't `Send`."
explain: "The error for `Shared` said so: `required because it appears within the type `Shared``. Changing the `Rc` to `Arc` makes `Job` `Send`."
```

```quiz
id: guard-not-send
question: "Why isn't a `MutexGuard` `Send`?"
options:
  - text: "Dropping it unlocks the mutex, and on POSIX threads a lock has to be released on the thread that took it"
    correct: true
  - text: "Its data might not be `Send`"
    why: "It isn't `Send` even for `i32`. The reason is the unlock, not the data."
  - text: "It is `Send`, if the mutex is in an `Arc`"
    why: "The error said `MutexGuard<'_, i32>` cannot be sent, whatever owns the mutex."
explain: "On pthreads a lock is released by the thread that took it. Another thread that needs the data locks the mutex itself."
```

```quiz
id: unsafe-impl
question: "A struct holds a `*const u8`, and you write `unsafe impl Send for Slot {}`. What does the compiler check?"
options:
  - text: "Nothing about threads: `unsafe` means you promise it's safe to send, and the compiler trusts you"
    correct: true
  - text: "That the pointer points to something that's `Send`"
    why: "It can't know what a raw pointer points to. That's why the struct wasn't `Send` to begin with."
  - text: "That the struct is never shared between threads"
    why: "That's `Sync`, and `unsafe impl Send` says nothing about it. Nor is it checked."
explain: "A wrong `unsafe impl Send` makes data races possible in code that looks safe. The `SAFETY` comment is where the reason for the promise goes."
```

```quiz
id: ref-send
question: "`&T` is `Send` exactly when..."
options:
  - text: "`T` is `Sync`"
    correct: true
  - text: "`T` is `Send`"
    why: "`Cell<i32>` is `Send`, and `&Cell<i32>` isn't: two threads with the same `&Cell` could both change it."
  - text: "`T` is `Copy`"
    why: "`&Mutex<i32>` is `Send`, and `Mutex` isn't `Copy`."
explain: "That's the definition of `Sync`: a type is `Sync` when references to it can go to other threads."
```

```command
id: explain-e0277
question: "Print rustc's explanation of E0277, the error for a type that doesn't implement a trait a bound requires, such as `Send`."
accept: ["rustc --explain E0277"]
pattern: '^rustc --explain E0277$'
placeholder: rustc …
```

```command
id: check-only
question: "Check `check.rs` as a library, compiling it only as far as metadata, and put what that writes in the directory `out`."
accept: ["rustc --crate-type lib --emit metadata --out-dir out check.rs"]
pattern: '^rustc( --edition 20(18|21|24))? --crate-type lib --emit[ =]metadata --out-dir[ =]out check\.rs$'
placeholder: rustc …
```

## Practice

```task
id: marker-answers
title: Send or Sync?
goal: |
  `~/lab/markers/answers.txt` lists thirteen types. For each, say whether it's `Send` and whether it's `Sync`: replace each `?` with `yes` or `no`. The first line, `i32`, is done for you.

  The check asks the compiler about each type, and tells you which answers are wrong. Work each one out from the rules first: you can ask the compiler yourself afterwards.
hints:
  - "A `&T` is `Send` when `T` is `Sync`. An `Arc<T>` is `Send` and `Sync` only when `T` is both. A `Mutex<T>` is `Send` and `Sync` when `T` is `Send`."
  - "`fn needs<T: Sync>() {}` and `needs::<Cell<i32>>();` in a scratch program asks the compiler about one type."
folder: /home/learner/lab/markers
setup: |
  mkdir -p /home/learner/lab/markers
  if [ ! -e /home/learner/lab/markers/answers.txt ]; then
    cat > /home/learner/lab/markers/answers.txt <<'TXT'
  # Is each type Send? Is it Sync? Replace each ? with yes or no.
  # The first line is done for you.
  i32: send=yes sync=yes
  Rc<i32>: send=? sync=?
  Arc<i32>: send=? sync=?
  Cell<i32>: send=? sync=?
  RefCell<i32>: send=? sync=?
  Mutex<i32>: send=? sync=?
  MutexGuard<'static, i32>: send=? sync=?
  Arc<Cell<i32>>: send=? sync=?
  Mutex<Rc<i32>>: send=? sync=?
  &'static Cell<i32>: send=? sync=?
  Sender<i32>: send=? sync=?
  Receiver<i32>: send=? sync=?
  *const i32: send=? sync=?
  TXT
  fi
checks:
  - name: Every type has two answers
    run: |
      f=/home/learner/lab/markers/answers.txt
      [ -f $f ] || { echo "there's no answers.txt"; exit 0; }
      echo "answered: $(grep -c -E '^[^#].*: send=(yes|no) sync=(yes|no) *$' $f) of 13"
    expect: "answered: 13 of 13"
    timeout: 30
  - name: The compiler agrees with every answer
    run: |
      # each type, from this list rather than the learner's file, goes into a program that needs
      # it to be Send, then Sync: the program compiles exactly when the type is
      python3 - <<'PY'
      import os, re, subprocess
      d = "/var/cache/sy-grade/markers"
      os.makedirs(d, exist_ok=True)
      types = ["i32", "Rc<i32>", "Arc<i32>", "Cell<i32>", "RefCell<i32>", "Mutex<i32>",
               "MutexGuard<'static, i32>", "Arc<Cell<i32>>", "Mutex<Rc<i32>>", "&'static Cell<i32>",
               "Sender<i32>", "Receiver<i32>", "*const i32"]
      answers = {}
      try:
          for line in open("/home/learner/lab/markers/answers.txt"):
              m = re.match(r"^([^#].*): send=(\S+) sync=(\S+)\s*$", line)
              if m:
                  answers[m[1].strip()] = (m[2], m[3])
      except OSError:
          pass
      right, wrong = 0, []
      for ty in types:
          for i, marker in enumerate(["Send", "Sync"]):
              with open(f"{d}/probe.rs", "w") as f:
                  f.write("use std::cell::*;\nuse std::rc::Rc;\nuse std::sync::mpsc::*;\nuse std::sync::*;\n"
                          f"fn needs<T: {marker}>() {{}}\nfn main() {{\n    needs::<{ty}>();\n}}\n")
              ok = subprocess.run(["rustc", "--edition", "2021", "--emit=metadata", "-o", f"{d}/probe.rmeta",
                                   f"{d}/probe.rs"], capture_output=True).returncode == 0
              if answers.get(ty, ("?", "?"))[i] == ("yes" if ok else "no"):
                  right += 1
              else:
                  wrong.append(f"{ty} {marker}")
      for w in wrong:
          print("wrong:", w)
      print(f"right: {right} of {2 * len(types)}")
      PY
    expect: "right: 26 of 26"
    timeout: 180
solution: |
  cat > /home/learner/lab/markers/answers.txt <<'TXT'
  # Is each type Send? Is it Sync? Replace each ? with yes or no.
  # The first line is done for you.
  i32: send=yes sync=yes
  Rc<i32>: send=no sync=no
  Arc<i32>: send=yes sync=yes
  Cell<i32>: send=yes sync=no
  RefCell<i32>: send=yes sync=no
  Mutex<i32>: send=yes sync=yes
  MutexGuard<'static, i32>: send=no sync=yes
  Arc<Cell<i32>>: send=no sync=no
  Mutex<Rc<i32>>: send=no sync=no
  &'static Cell<i32>: send=no sync=no
  Sender<i32>: send=yes sync=yes
  Receiver<i32>: send=yes sync=no
  *const i32: send=no sync=no
  TXT
  cat /home/learner/lab/markers/answers.txt
```

```task
id: shared-tags
title: Tags a thread can take
goal: |
  `~/lab/tagged` has a library with a `Job` type, in `src/lib.rs`: each job has a name, and tags it shares with other jobs, through `Rc<str>`. `main` sends the jobs down a channel to a worker thread, and doesn't compile: `Job` isn't `Send`.

  Change the program so that it compiles, and the worker thread runs the jobs. The tags stay shared: each job holds a counted handle to the same tag string, not a copy. `cargo run` prints:

  ```
  owners of urgent: 3
  ran backup ["urgent"]
  ran deploy ["urgent"]
  ran report []
  owners of urgent: 1
  ```

  Don't change `run`.
hints:
  - "A struct is `Send` when every one of its fields is. Which field isn't, and what's the thread-safe kind of `Rc`?"
folder: /home/learner/lab/tagged
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tagged/Cargo.toml ]; then
    pkg /home/learner/lab/tagged
    cat > /home/learner/lab/tagged/src/lib.rs <<'RS'
  use std::rc::Rc;

  /// A job, with tags it shares with other jobs.
  pub struct Job {
      pub name: String,
      pub tags: Vec<Rc<str>>,
  }

  impl Job {
      pub fn new(name: &str, tags: &[&Rc<str>]) -> Job {
          Job {
              name: name.to_string(),
              tags: tags.iter().map(|&tag| Rc::clone(tag)).collect(),
          }
      }

      /// Runs the job. Says on stderr which thread ran it.
      pub fn run(&self) {
          eprintln!("ran on {:?}", std::thread::current().id());
          let tags: Vec<&str> = self.tags.iter().map(|tag| &**tag).collect();
          println!("ran {} {tags:?}", self.name);
      }
  }
  RS
    cat > /home/learner/lab/tagged/src/main.rs <<'RS'
  use std::rc::Rc;
  use std::sync::mpsc;
  use std::thread;
  use tagged::Job;

  fn main() {
      let urgent: Rc<str> = Rc::from("urgent");
      let jobs = vec![
          Job::new("backup", &[&urgent]),
          Job::new("deploy", &[&urgent]),
          Job::new("report", &[]),
      ];
      println!("owners of urgent: {}", Rc::strong_count(&urgent));

      let (tx, rx) = mpsc::channel::<Job>();
      let worker = thread::spawn(move || {
          for job in rx {
              job.run();
          }
      });
      for job in jobs {
          tx.send(job).unwrap();
      }
      drop(tx);
      worker.join().unwrap();
      println!("owners of urgent: {}", Rc::strong_count(&urgent));
  }
  RS
  fi
checks:
  - name: cargo run runs the jobs, and counts the owners
    run: |
      cd /home/learner/lab/tagged || exit 1
      cargo run -q 2>/var/cache/sy-grade/tagged.err || grep -m 1 -E '^error' /var/cache/sy-grade/tagged.err
    expect: |
      owners of urgent: 3
      ran backup ["urgent"]
      ran deploy ["urgent"]
      ran report []
      owners of urgent: 1
    timeout: 120
  - name: One thread runs the jobs, and it isn't main
    run: |
      cd /home/learner/lab/tagged || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ids=$(./target/debug/tagged 2>&1 >/dev/null | grep '^ran on')
      echo "jobs run: $(printf '%s\n' "$ids" | grep -c .)"
      echo "threads: $(printf '%s\n' "$ids" | sort -u | grep -c .)"
      if printf '%s\n' "$ids" | grep -q 'ThreadId(1)$'; then echo "main ran jobs"; else echo "main didn't run jobs"; fi
    expect: |
      jobs run: 3
      threads: 1
      main didn't run jobs
    timeout: 120
  - name: Job is Send and Sync
    run: |
      # a test of the learner's library that compiles only when Job is both
      d=/var/cache/sy-grade/tagged
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/tagged/src /home/learner/lab/tagged/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/markers.rs <<'RS'
      fn both<T: Send + Sync>() {}

      #[test]
      fn job() {
          both::<tagged::Job>();
      }
      RS
      if cargo test -q --test markers >/dev/null 2>&1; then echo "Job: Send and Sync"; else echo "Job: not both"; fi
    expect: "Job: Send and Sync"
    timeout: 120
solution: |
  cd /home/learner/lab/tagged
  sed -i 's/use std::rc::Rc;/use std::sync::Arc;/; s/Rc</Arc</g; s/Rc::/Arc::/g' src/lib.rs src/main.rs
  cargo run 2>/dev/null
```

```task
id: guard-in-thread
title: A guard stays home
goal: |
  In `~/lab/inbox`, three scoped threads each write a message into one `Mutex<Vec<String>>`. It doesn't compile: the loop locks the mutex, and moves the guard into the thread. `src/note.rs` has `note`, which writes a message, and says on stderr which thread it runs on. Don't change it.

  Change `src/main.rs` so that it compiles, and each thread locks the mutex itself, and writes its own message with `note`. `cargo run` prints:

  ```
  ["hello from 1", "hello from 2", "hello from 3"]
  ```
hints:
  - "A `MutexGuard` isn't `Send`: it has to be unlocked on the thread that locked it. A `&Mutex` is `Send`, since `Mutex` is `Sync`."
  - "`let inbox = &inbox;` before the `move` closure gives the thread the reference, not the mutex."
folder: /home/learner/lab/inbox
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/inbox/Cargo.toml ]; then
    pkg /home/learner/lab/inbox
    cat > /home/learner/lab/inbox/src/note.rs <<'RS'
  /// The message thread `id` writes. Says on stderr which thread wrote it.
  pub fn note(id: u32) -> String {
      eprintln!("written on {:?}", std::thread::current().id());
      format!("hello from {id}")
  }
  RS
    cat > /home/learner/lab/inbox/src/main.rs <<'RS'
  mod note;

  use std::sync::Mutex;
  use std::thread;

  fn main() {
      let inbox = Mutex::new(Vec::new());

      thread::scope(|s| {
          for id in 1..=3 {
              let mut messages = inbox.lock().unwrap();
              s.spawn(move || {
                  messages.push(note::note(id));
              });
          }
      });

      let mut messages = inbox.into_inner().unwrap();
      messages.sort();
      println!("{messages:?}");
  }
  RS
  fi
checks:
  - name: cargo run prints the three messages
    run: |
      cd /home/learner/lab/inbox || exit 1
      cargo run -q 2>/var/cache/sy-grade/inbox.err || grep -m 1 -E '^error' /var/cache/sy-grade/inbox.err
    expect: '["hello from 1", "hello from 2", "hello from 3"]'
    timeout: 120
  - name: Three threads write, and main doesn't
    run: |
      cd /home/learner/lab/inbox || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ids=$(./target/debug/inbox 2>&1 >/dev/null | grep '^written on')
      echo "notes: $(printf '%s\n' "$ids" | grep -c .)"
      echo "threads: $(printf '%s\n' "$ids" | sort -u | grep -c .)"
      if printf '%s\n' "$ids" | grep -q 'ThreadId(1)$'; then echo "main wrote"; else echo "main didn't write"; fi
    expect: |
      notes: 3
      threads: 3
      main didn't write
    timeout: 120
  - name: note.rs is as it was
    run: |
      grep -c -F 'eprintln!("written on {:?}", std::thread::current().id());' /home/learner/lab/inbox/src/note.rs
    expect: "1"
    timeout: 30
solution: |
  cd /home/learner/lab/inbox
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("""            let mut messages = inbox.lock().unwrap();
              s.spawn(move || {
                  messages.push(note::note(id));
              });""", """            let inbox = &inbox;
              s.spawn(move || {
                  inbox.lock().unwrap().push(note::note(id));
              });""")
  open(p, "w").write(t)
  PY
  cargo run
```
