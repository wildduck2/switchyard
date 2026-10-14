---
id: once-lazy-and-cow
title: "OnceCell, LazyLock and Cow"
summary: "Some values are made once and only read after that: a result worked out the first time it's asked for, a table built when the program first needs it, a name read at start-up. `OnceCell` is a cell that can be set once, and then hands out plain `&T`s, which a `RefCell` can't. `LazyCell` keeps the closure that makes its value and runs it on first use. `OnceLock` and `LazyLock` are the versions threads can share, so a `static` can be one. The standard library's source shows how each knows whether it's been set, and what happens when the closure that sets it panics. Then `Cow`, which holds either a borrowed value or an owned one, so a function can return what it was given when nothing had to change, and make a copy only when something did."
minutes: 55
objectives:
  - "Set a `OnceCell` once and read it through `&self`, and say why a `RefCell` can't hand out the same reference"
  - "Put the closure that makes a value in a `LazyCell`, and read its states and its poisoning in the standard library's source"
  - "Build a `static` that takes code to make with `LazyLock`, and read what Valgrind reports for it at exit"
  - "Set a `static` from a value known only at run time with `OnceLock`, and say why a panic doesn't poison it"
  - "Return a `Cow` that borrows when nothing changes and owns when something does, and make it owned with `to_mut` and `into_owned`"
sources:
  - title: The standard library, module std::cell
    url: https://doc.rust-lang.org/std/cell/index.html
  - title: The standard library, OnceCell
    url: https://doc.rust-lang.org/std/cell/struct.OnceCell.html
  - title: The standard library, LazyCell
    url: https://doc.rust-lang.org/std/cell/struct.LazyCell.html
  - title: The standard library, OnceLock
    url: https://doc.rust-lang.org/std/sync/struct.OnceLock.html
  - title: The standard library, LazyLock
    url: https://doc.rust-lang.org/std/sync/struct.LazyLock.html
  - title: The standard library, Once
    url: https://doc.rust-lang.org/std/sync/struct.Once.html
  - title: The standard library, Cow
    url: https://doc.rust-lang.org/std/borrow/enum.Cow.html
  - title: The standard library, ToOwned
    url: https://doc.rust-lang.org/std/borrow/trait.ToOwned.html
  - title: The standard library, String::from_utf8_lossy
    url: https://doc.rust-lang.org/std/string/struct.String.html#method.from_utf8_lossy
  - title: The Rust Reference, Static items
    url: https://doc.rust-lang.org/reference/items/static-items.html
  - title: Rust error codes, E0015
    url: https://doc.rust-lang.org/error_codes/E0015.html
  - title: Rust error codes, E0515
    url: https://doc.rust-lang.org/error_codes/E0515.html
  - title: Valgrind User Manual, Memcheck
    url: https://valgrind.org/docs/manual/mc-manual.html
resources:
  - title: Announcing Rust 1.80.0, LazyCell and LazyLock
    url: https://blog.rust-lang.org/2024/07/25/Rust-1.80.0/#lazycell-and-lazylock
    kind: article
    note: "The release that made both stable: \"This completes the stabilization of functionality adopted into the standard library from the popular lazy_static and once_cell crates.\" Older code still uses those crates' `lazy_static!` and `Lazy` for the same job."
  - title: The Rust Performance Book, Heap Allocations, Cow
    url: https://nnethercote.github.io/perf-book/heap-allocations.html#cow
    kind: guide
    note: "`Cow` as a way to allocate less: a list of error messages, some of them string literals and some made with `format!`, without a copy of each literal. \"Cow can be fiddly to get working, but it is often worth the effort.\""
---

## `OnceCell<T>`: a cell set once

The cells of the `RefCell` lesson can change as often as a program likes. Some values need setting only once: a result worked out the first time it's asked for, and only read after that. `OnceCell<T>`, in `std::cell`, is for those: "A cell which can nominally be written to only once." In a package named `once`:

```console runnable
$ cargo new once
    Creating binary (application) `once` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::cell::OnceCell;

fn main() {
    let mut cell: OnceCell<String> = OnceCell::new();
    println!("{:?} {cell:?}", cell.get());

    println!("{:?}", cell.set("first".to_string()));
    println!("{:?}", cell.set("second".to_string()));
    println!("{:?} {cell:?}", cell.get());

    let value: &String = cell.get_or_init(|| {
        println!("never runs");
        "third".to_string()
    });
    println!("{value}");

    cell.get_mut().unwrap().push_str(" and only");
    println!("{:?}", cell.take());
    println!("{:?}", cell.get());
}
$ cargo run -q
None OnceCell(<uninit>)
Ok(())
Err("second")
Some("first") OnceCell("first")
first
Some("first and only")
None
```

- `OnceCell::new()` makes an empty cell. `get` returns an `Option<&T>`, `None` while the cell is empty, and `{cell:?}` prints `OnceCell(<uninit>)`.
- `set` puts a value in: "This method returns Ok(()) if the cell was uninitialized and Err(value) if it was already initialized." The second `set` gets its `String` back, `Err("second")`, and the cell keeps `first`.
- `get_or_init` returns the value, and calls its closure only when the cell is empty: "Gets the contents of the cell, initializing it to f() if the cell was uninitialized." The cell is set, so `never runs` isn't printed. `value` is a `&String`: a plain reference, with no guard like a `Ref` around it.
- `get_mut` gives a `&mut String`, and `take` empties the cell and returns what it held: "Takes the value out of this OnceCell, moving it back to an uninitialized state." `get` is `None` again. Both take `&mut self`, which is why `cell` is `let mut`.

The docs: "This allows obtaining a shared &T reference to its inner value without copying or replacing it (unlike Cell), and without runtime borrow checks (unlike RefCell). However, only immutable references can be obtained unless one has a mutable reference to the cell itself." Through a `&OnceCell`, the value can be set once and then only read, so a `&T` to it stays good as long as the cell does.

## A value worked out on first use

A struct can keep a `OnceCell` for a value it works out the first time a method that takes `&self` asks for it:

```console runnable
$ cat src/main.rs
use std::cell::OnceCell;

struct Report {
    text: String,
    words: OnceCell<usize>,
    shout: OnceCell<String>,
}

impl Report {
    fn new(text: &str) -> Report {
        Report {
            text: text.to_string(),
            words: OnceCell::new(),
            shout: OnceCell::new(),
        }
    }

    fn words(&self) -> usize {
        *self.words.get_or_init(|| {
            println!("counting the words");
            self.text.split_whitespace().count()
        })
    }

    fn shout(&self) -> &str {
        self.shout.get_or_init(|| {
            println!("making the upper-case copy");
            self.text.to_uppercase()
        })
    }
}

fn main() {
    let report = Report::new("the quick brown fox");
    println!("{} words", report.words());
    println!("{} words", report.words());

    let first = report.shout();
    let second = report.shout();
    println!("{first} / {second}");
    println!("same string: {}", std::ptr::eq(first, second));
}
$ cargo run -q
counting the words
4 words
4 words
making the upper-case copy
THE QUICK BROWN FOX / THE QUICK BROWN FOX
same string: true
```

- `words` counts the words on the first call, `counting the words`, and the second call reads the 4 the cell kept.
- `shout` returns a `&str` into the `String` in the cell: `get_or_init` returns a `&String`, which becomes a `&str` by deref coercion, from the `Deref` lesson. By the elision rules of [[lifetimes]], it borrows from `self`.
- Both calls return the same `String`, made once, so `std::ptr::eq(first, second)`, which compares the two pointers, is `true`. `first` and `second` are two `&str`s into `report` at the same time, as shared references can be.

The same cache with a `RefCell<Option<String>>`, from the `RefCell` lesson:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;

struct Report {
    text: String,
    shout: RefCell<Option<String>>,
}

impl Report {
    fn shout(&self) -> &str {
        let mut shout = self.shout.borrow_mut();
        if shout.is_none() {
            *shout = Some(self.text.to_uppercase());
        }
        shout.as_deref().unwrap()
    }
}

fn main() {
    let report = Report {
        text: "the quick brown fox".to_string(),
        shout: RefCell::new(None),
    };
    println!("{}", report.shout());
}
$ cargo build -q
error[E0515]: cannot return value referencing local variable `shout`
  --> src/main.rs:14:9
   |
14 |         shout.as_deref().unwrap()
   |         -----^^^^^^^^^^^^^^^^^^^^
   |         |
   |         returns a value referencing data owned by the current function
   |         `shout` is borrowed here

For more information about this error, try `rustc --explain E0515`.
error: could not compile `once` (bin "once") due to 1 previous error
```

- E0515, "cannot return value referencing local variable `shout`". The error's page: "A reference to a local variable was returned." `shout` is the `RefMut` that `borrow_mut` returned, and `as_deref()` borrows the `String` through it. The `RefMut` is dropped when the method returns, and the borrow ends with it, so nothing borrowed through it can be returned.
- A `RefCell` lends only through its guards, because a later `borrow_mut` could change or replace the value. A `OnceCell` never changes a value it holds through `&self`, so it needs no guard, and its `&T` can live as long as the cell.

## Setting the cell from inside its own closure

`get_or_init` has one rule: "It is an error to reentrantly initialize the cell from f. Doing so results in a panic." A closure that calls `get_or_init` on its own cell:

```console runnable
$ cat src/main.rs
use std::cell::OnceCell;

fn main() {
    let cell: OnceCell<u32> = OnceCell::new();
    let n = cell.get_or_init(|| {
        let inner = cell.get_or_init(|| 1);
        inner + 1
    });
    println!("{n}");
}
$ cargo run -q

thread 'main' (372131) panicked at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cell/once.rs:325:66:
reentrant init
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The inner `get_or_init` finds the cell empty, since the outer closure hasn't returned yet, and sets it to 1. Then the outer closure returns 2, for a cell that is set now: `reentrant init`.
- The panic is at line 325 of `once.rs`, in the toolchain's copy of the standard library's source.

`OnceCell` is in `core/src/cell/once.rs`, beside `Cell` and `RefCell`:

```console runnable
$ ONCE=$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/cell/once.rs
$ grep -n -A 3 "^pub struct OnceCell" "$ONCE"
35:pub struct OnceCell<T> {
36-    // Invariant: written to at most once.
37-    inner: UnsafeCell<Option<T>>,
38-}
$ grep -n -A 8 "pub fn get_or_init<F>" "$ONCE"
188:    pub fn get_or_init<F>(&self, f: F) -> &T
189-    where
190-        F: FnOnce() -> T,
191-    {
192-        match self.get_or_try_init(|| Ok::<T, !>(f())) {
193-            Ok(val) => val,
194-        }
195-    }
196-
$ grep -n -A 12 "pub fn get_or_try_init<F, E>" "$ONCE"
263:    pub fn get_or_try_init<F, E>(&self, f: F) -> Result<&T, E>
264-    where
265-        F: FnOnce() -> Result<T, E>,
266-    {
267-        if let Some(val) = self.get() {
268-            return Ok(val);
269-        }
270-        self.try_init(f)
271-    }
272-
273-    /// Gets the mutable reference of the contents of the cell, initializing
274-    /// it to `f()` if the cell was uninitialized. If the cell was uninitialized
275-    /// and `f()` failed, an error is returned.
$ grep -n -A 10 "fn try_init<F, E>" "$ONCE"
316:    fn try_init<F, E>(&self, f: F) -> Result<&T, E>
317-    where
318-        F: FnOnce() -> Result<T, E>,
319-    {
320-        let val = f()?;
321-        // Note that *some* forms of reentrant initialization might lead to
322-        // UB (see `reentrant_init` test). I believe that just removing this
323-        // `panic`, while keeping `try_insert` would be sound, but it seems
324-        // better to panic, rather than to silently use an old value.
325-        if let Ok(val) = self.try_insert(val) { Ok(val) } else { panic!("reentrant init") }
326-    }
```

- `inner: UnsafeCell<Option<T>>`: the value, or `None`, in an `UnsafeCell`, the type under every cell in the `RefCell` lesson. The comment states the rule the rest keeps: "Invariant: written to at most once."
- `get_or_init` calls `get_or_try_init` with a closure that can't fail: `Ok::<T, !>(f())` names `Result`'s two types, and the error type is `!`, the never type, which has no values. So the `match` needs no `Err` arm.
- `get_or_try_init` returns the value if `get` finds one, and calls `try_init` if not.
- `try_init` runs `f` first, `let val = f()?;`, and then puts the value in with `try_insert`, which fails if the cell was set in the meantime, by `f` itself. Then it panics, and the comment says why: "it seems better to panic, rather than to silently use an old value."

## `LazyCell<T, F>`: the closure kept in the cell

The `std::cell` docs: "A common pattern with OnceCell is, for a given OnceCell, to use the same function on every call to OnceCell::get_or_init with that cell. This is what is offered by LazyCell, which pairs cells of T with functions of F, and always calls F before it yields &T." `LazyCell::new` takes the closure, and the first use runs it: "A value which is initialized on the first access." The docs' example, with prints added, in a package named `lazy`:

```console runnable
$ cargo new lazy
    Creating binary (application) `lazy` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::cell::LazyCell;

fn main() {
    let lazy: LazyCell<i32> = LazyCell::new(|| {
        println!("initializing");
        92
    });
    println!("ready");
    println!("{:?} {lazy:?}", LazyCell::get(&lazy));
    println!("{}", *lazy);
    println!("{}", *lazy);
    println!("{:?} {lazy:?}", LazyCell::get(&lazy));
}
$ cargo run -q
ready
None LazyCell(<uninit>)
initializing
92
92
Some(92) LazyCell(92)
```

- `LazyCell::new` keeps the closure and runs nothing, so `ready` prints first.
- `LazyCell::get(&lazy)` is `None`, and `{lazy:?}` prints `LazyCell(<uninit>)`.
- `*lazy` runs the closure, `initializing`, and gives 92: "This happens implicitly by simply attempting to dereference the LazyCell to get its contents". The second `*lazy` reads the 92 the cell kept, and `get` now finds it.
- `get` is an associated function, called as `LazyCell::get(&lazy)`, for the reason the `Rc` lesson gave for `Rc::ptr_eq`: a `LazyCell` dereferences to its value, so a method named `get` would hide the value's own `get`. As it is, `lazy.get(…)` reaches the value's. It came in Rust 1.94.

A `LazyCell<i32>` names one type, and the struct has two: `LazyCell<T, F = fn() -> T>`. A closure that captures a variable doesn't fit that default:

```console runnable
$ cat src/main.rs
use std::cell::LazyCell;

fn main() {
    let name = String::from("ferris");
    let lazy: LazyCell<String> = LazyCell::new(|| name.to_uppercase());
    println!("{}", *lazy);
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:5:48
   |
 5 |     let lazy: LazyCell<String> = LazyCell::new(|| name.to_uppercase());
   |                                  ------------- ^^^^^^^^^^^^^^^^^^^^^^ expected fn pointer, found closure
   |                                  |
   |                                  arguments to this function are incorrect
   |
   = note: expected fn pointer `fn() -> String`
                 found closure `{closure@src/main.rs:5:48: 5:50}`
note: closures can only be coerced to `fn` types if they do not capture any variables
  --> src/main.rs:5:51
   |
 5 |     let lazy: LazyCell<String> = LazyCell::new(|| name.to_uppercase());
   |                                                   ^^^^ `name` captured here
note: associated function defined here
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cell/lazy.rs:75:18
   |
75 |     pub const fn new(f: F) -> LazyCell<T, F> {
   |                  ^^^

For more information about this error, try `rustc --explain E0308`.
error: could not compile `lazy` (bin "lazy") due to 1 previous error
```

- E0308: `LazyCell<String>` is `LazyCell<String, fn() -> String>`, and `F` is a function pointer, from [[closures-and-iterators]].
- The closure reads `name`, so it can't be one: "closures can only be coerced to `fn` types if they do not capture any variables", with "`name` captured here".
- "associated function defined here" points at `new` in `lazy.rs`, line 75.

Without the annotation, `F` is the closure's own type:

```console runnable
$ cat src/main.rs
use std::cell::LazyCell;

fn main() {
    let name = String::from("ferris");
    let lazy = LazyCell::new(|| name.to_uppercase());
    println!("{}", *lazy);
}
$ cargo run -q
FERRIS
```

`let lazy = LazyCell::new(|| name.to_uppercase());` is a `LazyCell<String, {closure}>`, a type no one can write, so it's left to inference. The default `fn() -> T` is for a `LazyCell` whose type has to be written out, as in a field or a `static`, with a function's name or a closure that captures nothing.

## Inside `LazyCell`

`core/src/cell/lazy.rs`:

```console runnable
$ LAZY=$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/cell/lazy.rs
$ grep -n -A 4 "^enum State" "$LAZY"
6:enum State<T, F> {
7-    Uninit(F),
8-    Init(T),
9-    Poisoned,
10-}
$ grep -n -A 2 "^pub struct LazyCell" "$LAZY"
54:pub struct LazyCell<T, F = fn() -> T> {
55-    state: UnsafeCell<State<T, F>>,
56-}
$ grep -n -A 12 "pub fn force(this: &LazyCell" "$LAZY"
138:    pub fn force(this: &LazyCell<T, F>) -> &T {
139-        // SAFETY:
140-        // This invalidates any mutable references to the data. The resulting
141-        // reference lives either until the end of the borrow of `this` (in the
142-        // initialized case) or is invalidated in `really_init` (in the
143-        // uninitialized case; `really_init` will create and return a fresh reference).
144-        let state = unsafe { &*this.state.get() };
145-        match state {
146-            State::Init(data) => data,
147-            // SAFETY: The state is uninitialized.
148-            State::Uninit(_) => unsafe { LazyCell::really_init(this) },
149-            State::Poisoned => panic_poisoned(),
150-        }
$ grep -n -A 27 "unsafe fn really_init(this" "$LAZY"
229:    unsafe fn really_init(this: &LazyCell<T, F>) -> &T {
230-        // SAFETY:
231-        // This function is only called when the state is uninitialized,
232-        // so no references to `state` can exist except for the reference
233-        // in `force`, which is invalidated here and not accessed again.
234-        let state = unsafe { &mut *this.state.get() };
235-        // Temporarily mark the state as poisoned. This prevents reentrant
236-        // accesses and correctly poisons the cell if the closure panicked.
237-        let State::Uninit(f) = mem::replace(state, State::Poisoned) else { unreachable!() };
238-
239-        let data = f();
240-
241-        // SAFETY:
242-        // If the closure accessed the cell through something like a reentrant
243-        // mutex, but caught the panic resulting from the state being poisoned,
244-        // the mutable borrow for `state` will be invalidated, so we need to
245-        // go through the `UnsafeCell` pointer here. The state can only be
246-        // poisoned at this point, so using `write` to skip the destructor
247-        // of `State` should help the optimizer.
248-        unsafe { this.state.get().write(State::Init(data)) };
249-
250-        // SAFETY:
251-        // The previous references were invalidated by the `write` call above,
252-        // so do a new shared borrow of the state instead.
253-        let state = unsafe { &*this.state.get() };
254-        let State::Init(data) = state else { unreachable!() };
255-        data
256-    }
$ grep -n -A 2 "fn panic_poisoned" "$LAZY"
382:const fn panic_poisoned() -> ! {
383-    panic!("LazyCell instance has previously been poisoned")
384-}
```

- `enum State<T, F>`: `Uninit(F)`, the closure not run yet; `Init(T)`, the value; or `Poisoned`. The closure and the value are never there at the same time, and the enum holds one of them. The struct keeps the `State` in an `UnsafeCell`, so that `force` can change it through a `&LazyCell`.
- `force`, which `*lazy` calls through `Deref`, matches on the state: `Init` returns the value, `Uninit` calls `really_init`, and `Poisoned` calls `panic_poisoned`.
- `really_init` first puts `Poisoned` in the state with `mem::replace`, which returns the old state, and takes the closure out of it with `let … else`. Then it calls `f()`. If `f` panics, the panic leaves `really_init` there, and the state stays `Poisoned`: "This prevents reentrant accesses and correctly poisons the cell if the closure panicked."
- If `f` returns, `really_init` writes `State::Init(data)` and returns a reference to the value inside it.
- `panic_poisoned` panics with "LazyCell instance has previously been poisoned". The docs: "This will cause all future accesses of the cell (via force() or a dereference) to panic."

## A `static` that needs code: `LazyLock`

A `static`, from [[lifetimes]], is one value for the whole run of a program, made when the program is compiled. The Reference: "The static initializer is a constant expression evaluated at compile time." A table made with `HashMap::from` isn't one, in a package named `colors`:

```console runnable
$ cargo new colors
    Creating binary (application) `colors` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::collections::HashMap;

static COLORS: HashMap<&str, &str> = HashMap::from([
    ("red", "#ff0000"),
    ("green", "#00ff00"),
    ("blue", "#0000ff"),
]);

fn main() {
    println!("{:?}", COLORS.get("green"));
}
$ cargo build -q
error[E0015]: cannot call non-const associated function `<HashMap<&str, &str> as From<[(&str, &str); 3]>>::from` in statics
 --> src/main.rs:3:38
  |
3 |   static COLORS: HashMap<&str, &str> = HashMap::from([
  |  ______________________________________^
4 | |     ("red", "#ff0000"),
5 | |     ("green", "#00ff00"),
6 | |     ("blue", "#0000ff"),
7 | | ]);
  | |__^
  |
  = note: calls in statics are limited to constant functions, tuple structs and tuple variants
  = note: consider wrapping this expression in `std::sync::LazyLock::new(|| ...)`

For more information about this error, try `rustc --explain E0015`.
error: could not compile `colors` (bin "colors") due to 1 previous error
```

- E0015: "cannot call non-const associated function", then the function's full name, `HashMap`'s `from` from the `From` trait, then "in statics". The error's page: "All functions used in a const context (constant or static expression) must be marked const."
- "calls in statics are limited to constant functions, tuple structs and tuple variants", and the second note names the fix: "consider wrapping this expression in `std::sync::LazyLock::new(|| ...)`".

A `LazyCell` would run that code on first use, but a `static` can't be one:

```console runnable
$ cat src/main.rs
use std::cell::LazyCell;
use std::collections::HashMap;

static COLORS: LazyCell<HashMap<&str, &str>> = LazyCell::new(|| {
    HashMap::from([
        ("red", "#ff0000"),
        ("green", "#00ff00"),
        ("blue", "#0000ff"),
    ])
});

fn main() {
    println!("{:?}", COLORS.get("green"));
}
$ cargo build -q
error[E0277]: `UnsafeCell<State<HashMap<&str, &str>, fn() -> HashMap<&str, &str>>>` cannot be shared between threads safely
  --> src/main.rs:4:16
   |
 4 | static COLORS: LazyCell<HashMap<&str, &str>> = LazyCell::new(|| {
   |                ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `UnsafeCell<State<HashMap<&str, &str>, fn() -> HashMap<&str, &str>>>` cannot be shared between threads safely
   |
   = help: within `LazyCell<HashMap<&'static str, &'static str>>`, the trait `Sync` is not implemented for `UnsafeCell<State<HashMap<&str, &str>, fn() -> HashMap<&str, &str>>>`
note: required because it appears within the type `LazyCell<HashMap<&'static str, &'static str>>`
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cell/lazy.rs:54:12
   |
54 | pub struct LazyCell<T, F = fn() -> T> {
   |            ^^^^^^^^
   = note: shared static variables must have a type that implements `Sync`
   = note: the full name for the type has been written to '/home/learner/lab/colors/target/debug/deps/colors-b066cbf8b0b9aae5.long-type-4554064589912443281.txt'
   = note: consider using `--verbose` to print the full type name to the console

For more information about this error, try `rustc --explain E0277`.
error: could not compile `colors` (bin "colors") due to 1 previous error
```

- E0277: "`UnsafeCell<State<HashMap<&str, &str>, fn() -> HashMap<&str, &str>>>` cannot be shared between threads safely": the `UnsafeCell` around the `State` from the source above. `UnsafeCell` isn't `Sync`, as the `RefCell` lesson showed for `Cell`.
- "shared static variables must have a type that implements `Sync`": every thread can reach a `static`. The Reference: "The type must have the Sync trait bound to allow thread-safe access."
- The help writes the type as `LazyCell<HashMap<&'static str, &'static str>>`: in a `static`'s type, a `&str` is a `&'static str`.
- The full type is long, so rustc wrote it to a file in `target`, and says where.

The `std::cell` docs: "Cell<T>, RefCell<T>, and OnceCell<T> allow doing this in a single-threaded way—they do not implement Sync." Neither does `LazyCell`: two threads could find it `Uninit` at once, and both run the closure.

`LazyLock`, in `std::sync`, is the version for threads: "This type is a thread-safe LazyCell, and can be used in statics." The table as a `LazyLock`, read from a thread and then from `main`:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::sync::LazyLock;
use std::thread;

static COLORS: LazyLock<HashMap<&str, &str>> = LazyLock::new(|| {
    println!("building the table");
    HashMap::from([
        ("red", "#ff0000"),
        ("green", "#00ff00"),
        ("blue", "#0000ff"),
    ])
});

fn main() {
    println!("main starts, built: {}", LazyLock::get(&COLORS).is_some());
    let handle = thread::spawn(|| COLORS.get("red").copied());
    println!("from a thread: {:?}", handle.join().unwrap());
    println!("from main: {:?}", COLORS.get("green"));
    println!(
        "{} colors, built: {}",
        COLORS.len(),
        LazyLock::get(&COLORS).is_some()
    );
}
$ cargo run -q
main starts, built: false
building the table
from a thread: Some("#ff0000")
from main: Some("#00ff00")
3 colors, built: true
```

- `LazyLock::new` is a `const fn`, so a `static` can call it. It only keeps the closure.
- `main starts, built: false`: `LazyLock::get(&COLORS)`, an associated function like `LazyCell::get`, is `None` until something reads the table. Nothing ran before `main`.
- The spawned thread reads `COLORS.get("red")`: `COLORS` dereferences to the `HashMap`, and this `get` is the map's. That first read runs the closure, `building the table`, on the spawned thread. `copied()` turns the `Option<&&str>` into an `Option<&str>`, which the thread returns through `join`.
- `main` reads the table after that, and the closure doesn't run again: `building the table` is printed once.
- `3 colors, built: true`.

The docs: "Since initialization may be called from multiple threads, any dereferencing call will block the calling thread if another initialization routine is currently running." A thread that reads the table while another is running the closure waits for it, and both get the same table.

## What Valgrind says about a `static`

The `LazyLock` docs' first example keeps a `String` in a `static`, with a comment about its memory: "static items do not call [`Drop`] on program termination, so this won't be deallocated. this is fine, as the OS can deallocate the terminated program faster than we can free memory but tools like valgrind might report \"memory leaks\" as it isn't obvious this is intentional." `colors` under Valgrind, as in the reference-cycles lesson:

```console runnable
$ valgrind target/debug/colors
==373057== Memcheck, a memory error detector
==373057== Copyright (C) 2002-2024, and GNU GPL'd, by Julian Seward et al.
==373057== Using Valgrind-3.26.0 and LibVEX; rerun with -h for copyright info
==373057== Command: target/debug/colors
==373057== 
main starts, built: false
building the table
from a thread: Some("#ff0000")
from main: Some("#00ff00")
3 colors, built: true
==373057== 
==373057== HEAP SUMMARY:
==373057==     in use at exit: 688 bytes in 3 blocks
==373057==   total heap usage: 21 allocs, 18 frees, 4,528 bytes allocated
==373057== 
==373057== LEAK SUMMARY:
==373057==    definitely lost: 0 bytes in 0 blocks
==373057==    indirectly lost: 0 bytes in 0 blocks
==373057==      possibly lost: 140 bytes in 1 blocks
==373057==    still reachable: 548 bytes in 2 blocks
==373057==         suppressed: 0 bytes in 0 blocks
==373057== Rerun with --leak-check=full to see details of leaked memory
==373057== 
==373057== For lists of detected and suppressed errors, rerun with: -s
==373057== ERROR SUMMARY: 0 errors from 0 contexts (suppressed: 0 from 0)
$ valgrind --leak-check=full --num-callers=40 target/debug/colors 2>&1 | grep -E 'possibly lost in|new_uninitialized|>>::from \(|: colors::|Deref>::deref'
==373276== 140 bytes in 1 blocks are possibly lost in loss record 2 of 3
==373276==    by 0x4014093: <hashbrown::raw::RawTableInner>::new_uninitialized::<alloc::alloc::Global> (src/raw.rs:1576)
==373276==    by 0x40122AB: <std::collections::hash::map::HashMap<&str, &str> as core::convert::From<[(&str, &str); 3]>>::from (map.rs:1552)
==373276==    by 0x400EA67: colors::COLORS::{closure#0} (main.rs:7)
==373276==    by 0x401071F: <std::sync::lazy_lock::LazyLock<std::collections::hash::map::HashMap<&str, &str>> as core::ops::deref::Deref>::deref (lazy_lock.rs:357)
==373276==    by 0x400E95F: colors::main::{closure#0} (main.rs:16)
$ RAW=$(rustc --print sysroot)/lib/rustlib/src/rust/library/vendor/hashbrown-0.17.1/src/raw.rs
$ grep -n -A 7 "^struct RawTableInner" "$RAW"
566:struct RawTableInner {
567-    // Mask to get an index from a hash value. The value is one less than the
568-    // number of buckets in the table.
569-    bucket_mask: usize,
570-
571-    // [Padding], T_n, ..., T1, T0, C0, C1, ...
572-    //                              ^ points here
573-    ctrl: NonNull<u8>,
```

- `in use at exit: 688 bytes in 3 blocks`, after 21 allocations and 18 frees.
- `still reachable: 548 bytes in 2 blocks`: the same 548 bytes in 2 blocks that `cycle`, in the reference-cycles lesson, left at exit. That program had no table, so these aren't it.
- `possibly lost: 140 bytes in 1 blocks`: the table. Nothing frees it. The Reference: "Static items do not call drop at the end of the program."
- The second run, `--leak-check=full`, gives each lost block a record, and the default kinds, `--show-leak-kinds=<set> [default: definite,possible]`, include possibly lost. `grep -E` keeps the record's line and five of the calls under it, innermost first: `hashbrown`'s `new_uninitialized`, which allocates the table; `HashMap::from`; the closure in `COLORS`, at `main.rs:7`; `LazyLock`'s `deref`; and the spawned thread's closure, at `main.rs:16`. `--num-callers=40` makes the trace long enough to reach it.
- So the table was made on the spawned thread, by its first read. That thread ended long before the program did, and the table stayed: it belongs to the `static`, not to the thread.

Valgrind looks for pointers to each block, and an "interior-pointer" is "a pointer to the middle of the block". Possibly lost "means that a chain of one or more pointers to the block has been found, but at least one of the pointers is an interior-pointer." `HashMap` in the standard library is built on the `hashbrown` crate, whose source comes with the toolchain's, in `library/vendor`, and its table keeps such a pointer:

- `RawTableInner` is the part of the table that doesn't depend on the key and value types. One allocation holds the slots for the pairs, `T_n, ..., T1, T0`, and after them the control bytes, `C0, C1, ...`, the table's record of which slots are in use.
- `ctrl` "points here", at `C0`: after the slots, inside the block. It is the table's only pointer, so Valgrind can't rule out "a random value in memory that happens to point into a block".

A `static`'s value shows up in Valgrind's report as still reachable when what keeps it points to its start, and as possibly lost when it points inside. Either way it's made once and doesn't grow.

## A `LazyLock` whose closure panics

A `LazyLock` is poisoned as a `LazyCell` is: "If the initialization closure passed to LazyLock::new panics, the lock will be poisoned. Once the lock is poisoned, any threads that attempt to access this lock (via a dereference or via an explicit call to force()) will panic." A port number made from text that isn't one, read by two threads, one after the other:

```console runnable
$ cat src/main.rs
use std::sync::LazyLock;
use std::thread;

static PORT: LazyLock<u16> = LazyLock::new(|| {
    println!("reading the port");
    "80a".parse().expect("the port is a number")
});

fn main() {
    let first = thread::spawn(|| *PORT).join();
    println!("first thread: {first:?}");
    let second = thread::spawn(|| *PORT).join();
    println!("second thread: {second:?}");
}
$ cargo run -q
reading the port

thread '<unnamed>' (373641) panicked at src/main.rs:6:19:
the port is a number: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
first thread: Err(Any { .. })

thread '<unnamed>' (373642) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/sync/lazy_lock.rs:415:5:
LazyLock instance has previously been poisoned
second thread: Err(Any { .. })
$ rustc -vV | grep commit-hash
commit-hash: b940084d7eb6a299eb4bfeb8e34901bc051e7ac4
```

- The first thread runs the closure, `reading the port`. `"80a".parse()` fails, and `expect` panics at line 6, column 19: the `expect`. `join` returns the panic as an `Err`, as in [[error-handling]], holding the panic's payload, which prints as `Any { .. }`, and `main` goes on.
- The second thread doesn't run the closure: it panics with "LazyLock instance has previously been poisoned". The docs: "poisoning in LazyLock is unrecoverable. All future accesses of the lock from other threads will panic, whereas a type in std::sync::poison like std::sync::poison::Mutex allows recovery via PoisonError::into_inner()." `Mutex` is in [[concurrency]].
- The second panic's location isn't in the toolchain's folder, as `once.rs` was: it starts with `/rustc/b940084d…`. `try_init` in `once.rs` is generic, so it's compiled into each program that uses it, and the path is the toolchain's copy. `panic_poisoned`, in the source below, is not: it was compiled once, when the standard library was built, and the path of that build was written into it then. `rustc -vV` prints the commit it was built from, the same `b940084d…`.

## `OnceLock<T>`: a `static` set at run time

A `LazyLock`'s closure takes no arguments, so it can use only what it can reach by itself. The `OnceLock` docs: "Where OnceLock shines is when LazyLock is too simple to support a given case, as LazyLock doesn’t allow additional inputs to its function after you call LazyLock::new(|| ...)." `OnceLock` is the `OnceCell` for threads: "This type is a thread-safe OnceCell, and can be used in statics." A name from the command line, set once in `main` and read anywhere, in a package named `greeter`:

```console runnable
$ cargo new greeter
    Creating binary (application) `greeter` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::env;
use std::sync::OnceLock;
use std::thread;

static NAME: OnceLock<String> = OnceLock::new();

fn greet() -> String {
    match NAME.get() {
        Some(name) => format!("Hello, {name}!"),
        None => "Hello, whoever you are!".to_string(),
    }
}

fn main() {
    println!("{}", greet());
    let name = env::args().nth(1).unwrap_or_else(|| "world".to_string());
    NAME.set(name).unwrap();
    println!("{}", greet());
    println!("{} (from a thread)", thread::spawn(greet).join().unwrap());
    println!("{:?}", NAME.set("again".to_string()));
}
$ cargo run -q -- Ana
Hello, whoever you are!
Hello, Ana!
Hello, Ana! (from a thread)
Err("again")
$ cargo run -q
Hello, whoever you are!
Hello, world!
Hello, world! (from a thread)
Err("again")
```

- `OnceLock::new()` is a `const fn` too, so `static NAME: OnceLock<String>` starts empty.
- `greet` reads it with `get`: `Hello, whoever you are!` while it's empty.
- `env::args()` gives the program's arguments, its own path first, so `nth(1)` is the first one after it: `Ana`. `NAME.set(name)` puts it in, and `unwrap` would panic on the `Err` that `set` returns only when the lock was set already.
- `thread::spawn(greet)` runs `greet` on another thread: a function's name works where a closure is asked for. It reads the same `NAME`.
- The second `set` returns `Err("again")`, the value it was given: "Returns Ok(()) if the cell was uninitialized and Err(value) if the cell was already initialized."
- With no argument, `unwrap_or_else` makes `world`.

The port again, now in a `OnceLock`: `port` takes the text to read and passes it to `get_or_init`'s closure, which a `LazyLock`'s closure couldn't be given. The first text isn't a number:

```console runnable
$ cat src/main.rs
use std::sync::OnceLock;
use std::thread;

static PORT: OnceLock<u16> = OnceLock::new();

fn port(text: &str) -> u16 {
    *PORT.get_or_init(|| {
        println!("reading the port from {text:?}");
        text.parse().expect("the port is a number")
    })
}

fn main() {
    let first = thread::spawn(|| port("80a")).join();
    println!("first thread: {first:?}");
    let second = thread::spawn(|| port("8080")).join();
    println!("second thread: {second:?}");
    println!("third call: {}", port("9090"));
}
$ cargo run -q
reading the port from "80a"

thread '<unnamed>' (374180) panicked at src/main.rs:9:22:
the port is a number: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
first thread: Err(Any { .. })
reading the port from "8080"
second thread: Ok(8080)
third call: 8080
```

- The first thread's closure panics, at line 9, column 22, and `join` returns the `Err`.
- The second thread's `get_or_init` runs its own closure, with `"8080"`, and sets the lock: `second thread: Ok(8080)`. The docs: "Unlike Mutex, OnceLock is never poisoned on panic." The panic left the lock empty, as it had been.
- `port("9090")` finds it set: there's no `reading the port` line, and the port is still 8080. "Many threads may call get_or_init concurrently with different initializing functions, but it is guaranteed that only one function will be executed if the function doesn’t panic."

## Inside `OnceLock` and `LazyLock`

Both are in `std/src/sync`, and both are built on `Once`: "A low-level synchronization primitive for one-time global execution."

```console runnable
$ SYNC=$(rustc --print sysroot)/lib/rustlib/src/rust/library/std/src/sync
$ grep -n -A 5 "^pub struct OnceLock" "$SYNC/once_lock.rs"
109:pub struct OnceLock<T> {
110-    // FIXME(nonpoison_once): switch to nonpoison version once it is available
111-    once: Once,
112-    // Whether or not the value is initialized is tracked by `once.is_completed()`.
113-    value: UnsafeCell<MaybeUninit<T>>,
114-    /// `PhantomData` to make sure dropck understands we're dropping T in our Drop impl.
$ grep -n -A 24 "fn initialize<F, E>" "$SYNC/once_lock.rs"
562:    fn initialize<F, E>(&self, f: F) -> Result<(), E>
563-    where
564-        F: FnOnce() -> Result<T, E>,
565-    {
566-        let mut res: Result<(), E> = Ok(());
567-        let slot = &self.value;
568-
569-        // Ignore poisoning from other threads
570-        // If another thread panics, then we'll be able to run our closure
571-        self.once.call_once_force(|p| {
572-            match f() {
573-                Ok(value) => {
574-                    unsafe { (&mut *slot.get()).write(value) };
575-                }
576-                Err(e) => {
577-                    res = Err(e);
578-
579-                    // Treat the underlying `Once` as poisoned since we
580-                    // failed to initialize our value.
581-                    p.poison();
582-                }
583-            }
584-        });
585-        res
586-    }
$ grep -n -A 4 "^pub struct LazyLock" "$SYNC/lazy_lock.rs"
81:pub struct LazyLock<T, F = fn() -> T> {
82-    // FIXME(nonpoison_once): if possible, switch to nonpoison version once it is available
83-    once: Once,
84-    data: UnsafeCell<Data<T, F>>,
85-}
$ grep -n -A 3 "^union Data" "$SYNC/lazy_lock.rs"
14:union Data<T, F> {
15-    value: ManuallyDrop<T>,
16-    f: ManuallyDrop<F>,
17-}
$ grep -n -A 13 "pub fn force(this: &LazyLock" "$SYNC/lazy_lock.rs"
241:    pub fn force(this: &LazyLock<T, F>) -> &T {
242-        this.once.call_once_force(|state| {
243-            if state.is_poisoned() {
244-                panic_poisoned();
245-            }
246-
247-            // SAFETY: `call_once` only runs this closure once, ever.
248-            let data = unsafe { &mut *this.data.get() };
249-            let f = unsafe { ManuallyDrop::take(&mut data.f) };
250-            let value = f();
251-            data.value = ManuallyDrop::new(value);
252-        });
253-
254-        // SAFETY:
$ grep -n -B 2 -A 2 "fn panic_poisoned" "$SYNC/lazy_lock.rs"
412-#[cold]
413-#[inline(never)]
414:fn panic_poisoned() -> ! {
415-    panic!("LazyLock instance has previously been poisoned")
416-}
```

- `OnceLock` is a `Once` and the value, in an `UnsafeCell<MaybeUninit<T>>`: room for a `T` that may hold nothing yet. Whether it does "is tracked by `once.is_completed()`".
- `initialize`, under `get_or_init` and `set`, runs the closure inside `self.once.call_once_force`. `Once` runs that closure on one thread, and a thread that calls it while it's running waits. `call_once_force` "Performs the same function as call_once() except ignores poisoning", and the comment above it says why `OnceLock` uses it: "If another thread panics, then we'll be able to run our closure". That's what the second thread in `retry` did.
- The `Err` arm is for a closure that returns a `Result` and fails. It poisons the `Once` itself, `p.poison()`, so the `Once` isn't completed and the next caller runs its closure. `get_or_init` wraps its closure in `Ok`, as `OnceCell`'s does, and `set` goes through `get_or_init`, so for them that arm never runs.
- `LazyLock` is a `Once` and a `Data`, a `union`: one place that holds either the closure `f` or the `value`, each in a `ManuallyDrop`, which never drops what it holds unless told to. A `union` keeps no record of which one it holds. Here the `Once` does: `f` until it completes, `value` after.
- `force` runs through `call_once_force` too, but checks the poison first: `if state.is_poisoned() { panic_poisoned(); }`. Otherwise it takes `f` out, calls it and keeps the value. If `f` panics, the `Once` stays poisoned, and every later `force` panics.
- `panic_poisoned` is `#[cold]`, which tells the compiler it's rarely called, and `#[inline(never)]`, which keeps its code out of the functions that call it. It's compiled once, in the standard library, which is why its panic named the path of that build.

## `Cow`: borrowed until it has to be owned

`String::from_utf8_lossy`, from [[collections]], returns a `Cow<str>`. Its docs say why: "If our byte slice is invalid UTF-8, then we need to insert the replacement characters, which will change the size of the string, and hence, require a String. But if it’s already valid UTF-8, we don’t need a new allocation. This return type allows us to handle both cases." `Cow` is an enum with two variants, `Borrowed` and `Owned`, in `std::borrow`. In a package named `cow`:

```console runnable
$ cargo new cow
    Creating binary (application) `cow` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::borrow::Cow;

fn kind(text: &Cow<'_, str>) -> &'static str {
    match text {
        Cow::Borrowed(_) => "borrowed",
        Cow::Owned(_) => "owned",
    }
}

fn main() {
    let good = b"caf\xc3\xa9";
    let bad = b"caf\xe9";
    let a = String::from_utf8_lossy(good);
    let b = String::from_utf8_lossy(bad);
    println!("{a}: {}, {} bytes", kind(&a), a.len());
    println!("{b}: {}, {} bytes", kind(&b), b.len());
}
$ cargo run -q
café: borrowed, 5 bytes
caf�: owned, 6 bytes
```

- `b"caf\xc3\xa9"` is a byte string: a `&[u8; 5]`, in which each `\x` escape is one byte. `c3 a9` is `é` in UTF-8. `b"caf\xe9"` has `e9` alone, which is `é` in Latin-1 and isn't UTF-8.
- The valid bytes give `Cow::Borrowed`: a `&str` over the same 5 bytes, nothing copied.
- The invalid ones give `Cow::Owned`, a new `String` with U+FFFD REPLACEMENT CHARACTER, `�`, for the bad byte. `�` is 3 bytes in UTF-8, so the `String` is 6.
- `kind` matches on the variant. Everything else, `{a}` and `len`, works on either: "Cow implements Deref, which means that you can call non-mutating methods directly on the data it encloses."

A function can return a `Cow` too, and make a new value only when it has to:

```console runnable
$ cat src/main.rs
use std::borrow::Cow;

fn lowercase(tag: &str) -> Cow<'_, str> {
    if tag.chars().any(char::is_uppercase) {
        Cow::Owned(tag.to_lowercase())
    } else {
        Cow::Borrowed(tag)
    }
}

fn main() {
    for tag in ["rust", "Rust", "RUST"] {
        let lower = lowercase(tag);
        let kind = match lower {
            Cow::Borrowed(_) => "borrowed",
            Cow::Owned(_) => "owned",
        };
        println!(
            "{tag} -> {lower} ({kind}, same address: {})",
            lower.as_ptr() == tag.as_ptr()
        );
    }
}
$ cargo run -q
rust -> rust (borrowed, same address: true)
Rust -> rust (owned, same address: false)
RUST -> rust (owned, same address: false)
```

- `lowercase` looks for an upper-case letter first. With none, the text is lower case already, and `Cow::Borrowed(tag)` returns the reference it was given.
- Otherwise `to_lowercase` makes a new `String`, returned as `Cow::Owned`.
- `Cow<'_, str>`: by the elision rules of [[lifetimes]], the `'_` is the lifetime of `tag`, the one input. An `Owned` borrows nothing, but both variants are the one type, so the type carries the lifetime.
- `lower.as_ptr() == tag.as_ptr()` compares addresses: `rust` came back as the same bytes, and the other two as copies.

```diagram cow-layout
`lowercase("rust")` and `lowercase("Rust")`: a `Borrowed` points at the bytes it was given, and an `Owned` has a buffer of its own.
```

## `to_mut`: clone on write

The `Cow` docs: "If mutation is desired, to_mut will obtain a mutable reference to an owned value, cloning if necessary." The docs' example, `abs_all`, with `kind` added and a print after each call:

```console runnable
$ cat src/main.rs
use std::borrow::Cow;

fn abs_all(input: &mut Cow<'_, [i32]>) {
    for i in 0..input.len() {
        let v = input[i];
        if v < 0 {
            // Clones into a vector if not already owned.
            input.to_mut()[i] = -v;
        }
    }
}

fn kind(input: &Cow<'_, [i32]>) -> &'static str {
    match input {
        Cow::Borrowed(_) => "borrowed",
        Cow::Owned(_) => "owned",
    }
}

fn main() {
    let slice = [0, 1, 2];
    let mut input = Cow::from(&slice[..]);
    abs_all(&mut input);
    println!("{input:?} {}", kind(&input));

    let slice = [-1, 0, 1];
    let mut input = Cow::from(&slice[..]);
    abs_all(&mut input);
    println!("{input:?} {}", kind(&input));

    let mut input = Cow::from(vec![-1, 0, 1]);
    abs_all(&mut input);
    println!("{input:?} {}", kind(&input));
}
$ cargo run -q
[0, 1, 2] borrowed
[1, 0, 1] owned
[1, 0, 1] owned
```

- `Cow::from(&slice[..])` makes a `Cow::Borrowed` of an `[i32]` slice, whose owned form is a `Vec<i32>`.
- `input[i]` reads through `Deref`, from either variant.
- `[0, 1, 2]` has no negative number, so `to_mut` is never called, and the `Cow` is still `borrowed`: no `Vec` was made.
- `[-1, 0, 1]`: at the `-1`, `to_mut` clones the slice into a `Vec`, makes the `Cow` an `Owned` of it, and returns a `&mut Vec<i32>`, through which the assignment changes the copy. `slice` is left as it was. A later `to_mut` would find the `Cow` owned, and clone nothing.
- `Cow::from(vec![-1, 0, 1])` starts `Owned`, and `to_mut` changes that `Vec` where it is.

That's the name: clone on write. The `Rc` lesson's `Rc::make_mut` does the same for an `Rc`, and the `Cow` docs point to it: "If you need reference-counting pointers, note that Rc::make_mut and Arc::make_mut can provide clone-on-write functionality as well."

## `Cow<'static, str>`

A `Cow` doesn't have to borrow from an argument. The Rust Performance Book's case: "Imagine a vector of error messages, some of which are static string literals and some of which are constructed with format!." With `Cow<'static, str>`, a literal is borrowed for the whole program, and only the text `format!` makes is allocated:

```console runnable
$ cat src/main.rs
use std::borrow::Cow;
use std::mem::size_of;

fn count(n: usize) -> Cow<'static, str> {
    match n {
        0 => "no items".into(),
        1 => "one item".into(),
        n => format!("{n} items").into(),
    }
}

fn main() {
    for n in [0, 1, 7] {
        println!("{}", count(n));
    }
    let owned: String = count(1).into_owned();
    println!("{owned}");
    println!(
        "&str {}, String {}, Cow<str> {}",
        size_of::<&str>(),
        size_of::<String>(),
        size_of::<Cow<'static, str>>()
    );
}
$ cargo run -q
no items
one item
7 items
one item
&str 16, String 24, Cow<str> 24
```

- `"no items".into()` makes a `Cow::Borrowed`, and `format!("{n} items").into()` a `Cow::Owned`: `Cow<str>` implements `From<&str>` and `From<String>`, so `into` works for both. `'static` says the borrowed text lasts the whole program, as a literal does.
- `into_owned` turns a `Cow` into its owned form, a `String`: "Extracts the owned data. Clones the data if it is not already owned." `one item` was borrowed, so it was copied into a new `String`.
- A `&str` is 16 bytes, a pointer and a length, and a `String` 24, with a capacity as well. A `Cow<str>` is 24, though it also has to say which variant it is.

The variant fits in what a `String` has already, the way `Option<bool>` in [[enums-and-patterns]] used a pattern a `bool` never holds. A `String` is a `Vec<u8>`, and a `Vec` keeps its pointer and capacity in a `RawVecInner`:

```console runnable
$ RV=$(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs
$ grep -n "^type Cap" "$RV"
39:type Cap = core::num::niche_types::UsizeNoHighBit;
$ grep -n -A 9 "^struct RawVecInner" "$RV"
85:struct RawVecInner<A: Allocator = Global> {
86-    ptr: Unique<u8>,
87-    /// Never used for ZSTs; it's `capacity()`'s responsibility to return usize::MAX in that case.
88-    ///
89-    /// # Safety
90-    ///
91-    /// `cap` must be in the `0..=isize::MAX` range.
92-    cap: Cap,
93-    alloc: A,
94-}
$ NICHE=$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/num/niche_types.rs
$ grep -n "HALF_USIZE" "$NICHE"
113:const HALF_USIZE: usize = usize::MAX >> 1;
128:    pub struct UsizeNoHighBit(usize is 0..=HALF_USIZE);
```

- `cap: Cap`, with its rule: "`cap` must be in the `0..=isize::MAX` range."
- `Cap` is `UsizeNoHighBit`: a `usize` from 0 to `HALF_USIZE`, `usize::MAX >> 1`, which is `isize::MAX`. The compiler knows a capacity never has its top bit set, and a `Cow::Borrowed` uses that: it keeps the `&str`'s pointer and length, and a capacity no `String` can have, which marks it as `Borrowed`.

## Inside `Cow`

`alloc/src/borrow.rs`, then `impl ToOwned for str`, in `alloc/src/str.rs`:

```console runnable
$ BORROW=$(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/borrow.rs
$ grep -n -A 12 "^pub enum Cow" "$BORROW"
169:pub enum Cow<'a, B: ?Sized + 'a>
170-where
171-    B: ToOwned,
172-{
173-    /// Borrowed data.
174-    #[stable(feature = "rust1", since = "1.0.0")]
175-    Borrowed(#[stable(feature = "rust1", since = "1.0.0")] &'a B),
176-
177-    /// Owned data.
178-    #[stable(feature = "rust1", since = "1.0.0")]
179-    Owned(#[stable(feature = "rust1", since = "1.0.0")] <B as ToOwned>::Owned),
180-}
181-
$ grep -n -A 11 "pub fn to_mut" "$BORROW"
283:    pub fn to_mut(&mut self) -> &mut <B as ToOwned>::Owned {
284-        match *self {
285-            Borrowed(borrowed) => {
286-                *self = Owned(borrowed.to_owned());
287-                match *self {
288-                    Borrowed(..) => unreachable!(),
289-                    Owned(ref mut owned) => owned,
290-                }
291-            }
292-            Owned(ref mut owned) => owned,
293-        }
294-    }
$ STR=$(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/str.rs
$ grep -n -A 6 "^impl ToOwned for str" "$STR"
246:impl ToOwned for str {
247-    type Owned = String;
248-
249-    #[inline]
250-    fn to_owned(&self) -> String {
251-        unsafe { String::from_utf8_unchecked(self.as_bytes().to_owned()) }
252-    }
```

- `pub enum Cow<'a, B: ?Sized + 'a>`: `B` is the borrowed type, such as `str` or `[i32]`, which have no size of their own: `?Sized` allows them, as in [[generics-and-traits]]. `Borrowed(&'a B)` holds a reference to one, and `B: 'a` says `B` itself borrows nothing shorter than `'a`.
- `Owned(<B as ToOwned>::Owned)`: the owned type isn't a second parameter, it's what `B`'s `ToOwned` says it is. `ToOwned` is "A generalization of Clone to borrowed data": "But Clone works only for going from &T to T. The ToOwned trait generalizes Clone to construct owned data from any borrow of a given type."
- `to_mut`: for a `Borrowed`, it makes the owned copy with `borrowed.to_owned()`, stores it in `*self`, and matches again to return a `&mut` to it. The `Borrowed(..) => unreachable!()` arm can't run, since `*self` was just made an `Owned`. For an `Owned`, it returns a `&mut` to it straight away.
- `impl ToOwned for str` sets `type Owned = String`, which makes `Cow<str>`'s owned form a `String`. Its `to_owned` copies the bytes into a new `Vec<u8>` and makes a `String` of them without checking them again, since a `str` is UTF-8 already. The `unsafe` block is how code promises the compiler what it can't check, the subject of [[unsafe-rust]].

## Which one

| Type | Value set by | Shared between threads | For |
| --- | --- | --- | --- |
| `OnceCell<T>` | `set` or `get_or_init`, whichever comes first | no | a value worked out on first use, kept in a struct |
| `LazyCell<T, F>` | its own closure, on first use | no | the same, when the value always comes from one closure |
| `OnceLock<T>` | `set` or `get_or_init`, whichever thread comes first | yes | a `static` set from something known only at run time |
| `LazyLock<T, F>` | its own closure, on first use by any thread | yes | a `static` that takes code to build |

`Cow` is for a value that's usually borrowed and sometimes owned: a function that changes its input only now and then, or a list that mixes literals with text made at run time.

That's the module. `Box`, `Rc`, the cells and `Cow` each hold a value of one type, known when the program is compiled. [[trait-objects-and-advanced-traits]] puts values of different types behind one pointer, a `Box<dyn Trait>` like the `Box<dyn Debug>` of the `Box` lesson, and looks at how each call finds the right method.

## Check yourself

```quiz
id: oncecell-set-twice
question: "A `OnceCell<String>` was set with `cell.set(\"first\".to_string())`. What does `cell.set(\"second\".to_string())` return?"
options:
  - text: "`Err(\"second\")`, and the cell still holds `first`"
    correct: true
  - text: "`Ok(())`, and the cell holds `second` now"
    why: "A `OnceCell` is written at most once: \"Invariant: written to at most once.\" Only `take`, with a `&mut`, empties it."
  - text: "It panics"
    why: "`set` returns a `Result`. What panics is a reentrant `get_or_init`: setting the cell from inside its own closure."
explain: "\"This method returns Ok(()) if the cell was uninitialized and Err(value) if it was already initialized.\" The value comes back in the `Err`."
```

```quiz
id: oncecell-plain-reference
question: "Why can `fn shout(&self) -> &str` return a reference into a `OnceCell<String>`, but not into a `RefCell<Option<String>>`?"
options:
  - text: "A set `OnceCell` never changes its value through `&self`, so it needs no guard; a `RefCell` lends only through a `RefMut` or `Ref`, which is dropped when the method returns"
    correct: true
  - text: "`OnceCell` copies the `String` out, and returns a reference to the copy"
    why: "Nothing is copied: `std::ptr::eq(first, second)` was `true`, two references to the one `String` in the cell."
  - text: "`RefCell<Option<String>>` can't hold a `String`"
    why: "It holds it fine. The error is E0515: the reference was borrowed through `shout`, a local `RefMut`."
explain: "The docs: \"This allows obtaining a shared &T reference to its inner value without copying or replacing it (unlike Cell), and without runtime borrow checks (unlike RefCell).\""
```

```quiz
id: lazycell-fn-pointer-default
question: "`let lazy: LazyCell<String> = LazyCell::new(|| name.to_uppercase());` fails with E0308. Why?"
options:
  - text: "`LazyCell<String>` is `LazyCell<String, fn() -> String>`, and a closure that captures `name` can't be a function pointer"
    correct: true
  - text: "A `LazyCell`'s closure can't read variables"
    why: "It can: without the annotation, `LazyCell::new(|| name.to_uppercase())` compiled and printed `FERRIS`, with the closure's own type for `F`."
  - text: "`to_uppercase` returns a `&str`, not a `String`"
    why: "It returns a `String`. The note names the problem: \"closures can only be coerced to `fn` types if they do not capture any variables\"."
explain: "The struct is `LazyCell<T, F = fn() -> T>`. Writing one type leaves `F` at its default."
```

```quiz
id: static-needs-sync
question: "Why can't a `static` be a `LazyCell`?"
options:
  - text: "A `static` can be reached from every thread, so its type must be `Sync`, and a `LazyCell` isn't"
    correct: true
  - text: "`LazyCell::new` isn't a `const fn`"
    why: "It is, and so is `LazyLock::new`. The error was E0277, about `Sync`, not E0015."
  - text: "A `static` can't hold a closure"
    why: "A `LazyLock` in a `static` holds one until its first use. What the `static` needs is a type threads can share."
explain: "\"shared static variables must have a type that implements `Sync`\". `LazyLock` is \"a thread-safe LazyCell, and can be used in statics.\""
```

```quiz
id: lazylock-after-panic
question: "A `LazyLock`'s closure panicked on one thread. What happens when another thread reads it?"
options:
  - text: "It panics with \"LazyLock instance has previously been poisoned\""
    correct: true
  - text: "It runs the closure again"
    why: "That's `OnceLock`'s `get_or_init`. `LazyLock`'s `force` checks `state.is_poisoned()` first, and calls `panic_poisoned`."
  - text: "It gets the type's default value"
    why: "There's no value to get: the closure never returned one, and `LazyLock` has no other way to make it."
explain: "The docs: \"poisoning in LazyLock is unrecoverable. All future accesses of the lock from other threads will panic\"."
```

```quiz
id: oncelock-after-panic
question: "In `retry`, the closure given to `PORT.get_or_init` panicked on the first thread. What did the second thread's `get_or_init` do?"
options:
  - text: "Ran its own closure, and set the lock to 8080"
    correct: true
  - text: "Panicked, since the lock was poisoned"
    why: "\"Unlike Mutex, OnceLock is never poisoned on panic.\" Its `initialize` calls `call_once_force`, which ignores the poison."
  - text: "Returned the value the first closure was making"
    why: "The first closure never made one: `expect` panicked before it returned. The lock was empty."
explain: "The comment in `once_lock.rs`: \"If another thread panics, then we'll be able to run our closure\"."
```

```quiz
id: valgrind-possibly-lost-table
question: "Valgrind reports the `COLORS` table as possibly lost, not still reachable. Why?"
options:
  - text: "The only pointer to its block is the table's `ctrl`, which points inside the block, not at its start"
    correct: true
  - text: "The thread that made the table has ended, so no one owns it"
    why: "The `static` owns it. Valgrind classes blocks by the pointers it finds, and the one it found points into the middle."
  - text: "The table was dropped twice"
    why: "It was never dropped: \"Static items do not call drop at the end of the program.\" And Memcheck reported 0 errors."
explain: "Possibly lost \"means that a chain of one or more pointers to the block has been found, but at least one of the pointers is an interior-pointer.\""
```

```quiz
id: cow-to-mut-clones-once
question: "`input` is `Cow::from(&slice[..])` with `slice` being `[-1, 0, 1]`. What does `abs_all(&mut input)` leave?"
options:
  - text: "An `Owned` `Vec` of `[1, 0, 1]`, and `slice` unchanged"
    correct: true
  - text: "A `Borrowed` slice, with `slice` changed to `[1, 0, 1]`"
    why: "A `Borrowed` is a shared reference, and nothing changes through it. `to_mut` made a copy to change."
  - text: "An `Owned` `Vec` of `[-1, 0, 1]`"
    why: "`to_mut` returned a `&mut` to the copy, and `input.to_mut()[i] = -v` changed it."
explain: "\"to_mut will obtain a mutable reference to an owned value, cloning if necessary.\" The `[0, 1, 2]` slice never called it, and stayed `borrowed`."
```

```quiz
id: cow-size
question: "Why is a `Cow<str>` 24 bytes, the same as a `String`, and not more?"
options:
  - text: "A `String`'s capacity is never above `isize::MAX`, so a `Borrowed` is marked with a capacity no `String` has"
    correct: true
  - text: "A `Cow` stores only a pointer to the `String` or `&str`"
    why: "It holds them in place: a `&str`'s pointer and length, or a `String`'s pointer, capacity and length."
  - text: "A `Cow<str>` is always `Owned` on the stack"
    why: "`cow-lossy` printed `borrowed` for valid bytes: the variant is real, and has to be stored somewhere."
explain: "`RawVecInner`: \"`cap` must be in the `0..=isize::MAX` range\", and its type, `UsizeNoHighBit`, tells the compiler so."
```

```command
id: greeter-run-ana
question: "`greeter` sets its `OnceLock` from the program's first argument. Run it with Cargo so that it greets Ana, without Cargo's own status lines."
accept: [cargo run -q -- Ana]
pattern: '^cargo ((run (-q|--quiet))|((-q|--quiet) run)) -- Ana$'
placeholder: cargo run …
```

## Practice

```task
id: word-report-cache
title: Count the words once
goal: |
  `~/lab/crates/report` counts the words of a text. `count` and `distinct` work, but each call counts the whole text again, and `builds()` says how many times that has happened. Make the counts once, the first time they are asked for, and keep them in the `OnceCell` the struct already has. Then write `top`:

  - `count(word)` returns how many times `word` appears, in any case: the counts are kept in lower case
  - `distinct()` returns how many different words the text has
  - `top()` returns the word that appears most and its count, borrowed from the report, or `None` for a text with no words. On a tie, the word that comes first in alphabetical order wins
  - after any number of calls, `builds()` is 1
hints:
  - "A private method, `fn counts(&self) -> &HashMap<String, usize>`, that returns `self.counts.get_or_init(|| self.count_words())`, gives every method the same map, made once."
  - "`top` returns a `&str` that lives as long as `&self`. The map in the cell lives as long as the report, so `word.as_str()` on one of its keys is such a `&str`. A map made inside `top` would be dropped when `top` returns, as the `RefCell` version of `shout` showed."
  - "`iter().max_by(|a, b| a.1.cmp(b.1).then(b.0.cmp(a.0)))`: the larger count wins, and on equal counts the comparison of the words is turned around, so the word that sorts first counts as the larger."
folder: /home/learner/lab/crates/report
setup: |
  @include shared/once-lazy-and-cow.sh
checks:
  - name: report passes the tests
    run: |
      sy-test /home/learner/lab/crates/report <<'RS'
      use report::Report;

      #[test]
      fn counts_words_in_any_case() {
          let r = Report::new("The cat saw the other CAT");
          assert_eq!(r.count("the"), 2);
          assert_eq!(r.count("Cat"), 2);
          assert_eq!(r.count("saw"), 1);
          assert_eq!(r.count("dog"), 0);
          assert_eq!(r.distinct(), 4);
      }

      #[test]
      fn counts_only_once() {
          let r = Report::new("a b a");
          assert_eq!(r.builds(), 0, "nothing is counted before it is asked for");
          assert_eq!(r.count("a"), 2);
          assert_eq!(r.distinct(), 2);
          assert_eq!(r.top(), Some(("a", 2)));
          assert_eq!(r.count("b"), 1);
          assert_eq!(r.builds(), 1, "the counts were made more than once");
      }

      #[test]
      fn top_breaks_ties_alphabetically() {
          assert_eq!(Report::new("b a b a c").top(), Some(("a", 2)));
          assert_eq!(Report::new("pear fig apple").top(), Some(("apple", 1)));
          assert_eq!(Report::new("x Y y").top(), Some(("y", 2)));
      }

      #[test]
      fn a_text_with_no_words() {
          let r = Report::new("   ");
          assert_eq!(r.top(), None);
          assert_eq!(r.distinct(), 0);
          assert_eq!(r.count("a"), 0);
      }

      #[test]
      fn top_borrows_from_the_report() {
          let r = Report::new("x y x");
          let (first, _) = r.top().unwrap();
          let (second, _) = r.top().unwrap();
          assert!(std::ptr::eq(first, second), "both calls should return the word kept in the report");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/report
    expect: ok
solution: |
  cd /home/learner/lab/crates/report
  cat > src/lib.rs <<'RS'
  //! How often each word appears in a text.

  use std::cell::{Cell, OnceCell};
  use std::collections::HashMap;

  /// A text, and the count of each word in it.
  pub struct Report {
      text: String,
      counts: OnceCell<HashMap<String, usize>>,
      builds: Cell<u32>,
  }

  impl Report {
      /// A report on `text`. Nothing is counted yet.
      pub fn new(text: &str) -> Report {
          Report {
              text: text.to_string(),
              counts: OnceCell::new(),
              builds: Cell::new(0),
          }
      }

      /// How many times the counts have been made.
      pub fn builds(&self) -> u32 {
          self.builds.get()
      }

      /// Counts each word of the text, in lower case.
      fn count_words(&self) -> HashMap<String, usize> {
          self.builds.set(self.builds.get() + 1);
          let mut counts = HashMap::new();
          for word in self.text.split_whitespace() {
              *counts.entry(word.to_lowercase()).or_insert(0) += 1;
          }
          counts
      }

      /// The counts, made the first time they are asked for and kept in the cell.
      fn counts(&self) -> &HashMap<String, usize> {
          self.counts.get_or_init(|| self.count_words())
      }

      /// How many times `word` appears, in any case.
      pub fn count(&self, word: &str) -> usize {
          self.counts()
              .get(&word.to_lowercase())
              .copied()
              .unwrap_or(0)
      }

      /// How many different words the text has.
      pub fn distinct(&self) -> usize {
          self.counts().len()
      }

      /// The word that appears most, and its count, or `None` for a text with no words. On a tie,
      /// the word that comes first in alphabetical order.
      pub fn top(&self) -> Option<(&str, usize)> {
          self.counts()
              .iter()
              .max_by(|a, b| a.1.cmp(b.1).then(b.0.cmp(a.0)))
              .map(|(word, &n)| (word.as_str(), n))
      }
  }
  RS
  cargo build
```

```task
id: units-table-once
title: A table built once for every thread
goal: |
  `~/lab/crates/units` converts lengths: `convert(12.0, "in", "ft")` is 1 foot. It builds its table of units on every call, and `builds()` counts the builds. Put the table in a `static` `LazyLock`, so that it is built once, by whichever thread needs it first, and every call after that, in any thread, reads the same table:

  - `convert(value, from, to)` returns `value` converted, or `None` when either unit isn't in the table
  - `units()` returns the units' names in alphabetical order
  - however many threads call them, `builds()` is 1
hints:
  - "`static TABLE: LazyLock<HashMap<&'static str, f64>> = LazyLock::new(build);`: `build` takes nothing and returns the map, so it is the `fn() -> T` a `LazyLock` holds when its second type isn't written."
  - "`TABLE.get(from)` is the map's own `get`: `TABLE` dereferences to the `HashMap`."
  - "In `units`, `TABLE.keys().copied().collect()` copies the `&'static str` keys out of the table, which stays where it is."
folder: /home/learner/lab/crates/units
setup: |
  @include shared/once-lazy-and-cow.sh
checks:
  - name: units passes the tests
    run: |
      sy-test /home/learner/lab/crates/units <<'RS'
      use std::thread;
      use units::{builds, convert, units};

      fn close(a: f64, b: f64) -> bool {
          (a - b).abs() < 1e-9 * b.abs().max(1.0)
      }

      #[test]
      fn converts_between_units() {
          assert!(close(convert(1.0, "km", "m").unwrap(), 1000.0));
          assert!(close(convert(12.0, "in", "ft").unwrap(), 1.0));
          assert!(close(convert(1.0, "mi", "km").unwrap(), 1.609344));
          assert!(close(convert(3.0, "ft", "yd").unwrap(), 1.0));
          assert!(close(convert(250.0, "mm", "cm").unwrap(), 25.0));
      }

      #[test]
      fn unknown_units_are_none() {
          assert_eq!(convert(1.0, "m", "furlong"), None);
          assert_eq!(convert(1.0, "league", "m"), None);
      }

      #[test]
      fn lists_the_units_in_order() {
          assert_eq!(units(), ["cm", "ft", "in", "km", "m", "mi", "mm", "yd"]);
      }

      #[test]
      fn builds_the_table_once() {
          let handles: Vec<_> = (0..4)
              .map(|i| thread::spawn(move || convert(i as f64, "m", "cm").unwrap()))
              .collect();
          for (i, handle) in handles.into_iter().enumerate() {
              assert!(close(handle.join().unwrap(), i as f64 * 100.0));
          }
          units();
          convert(1.0, "km", "mi");
          assert_eq!(builds(), 1, "the table was built more than once");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/units
    expect: ok
solution: |
  cd /home/learner/lab/crates/units
  cat > src/lib.rs <<'RS'
  //! Lengths converted from one unit to another.

  use std::collections::HashMap;
  use std::sync::LazyLock;
  use std::sync::atomic::{AtomicUsize, Ordering};

  /// Each unit, and how many metres one of it is.
  const LENGTHS: [(&str, f64); 8] = [
      ("mm", 0.001),
      ("cm", 0.01),
      ("m", 1.0),
      ("km", 1000.0),
      ("in", 0.0254),
      ("ft", 0.3048),
      ("yd", 0.9144),
      ("mi", 1609.344),
  ];

  /// How many times the table has been built, a counter every thread can add to.
  static BUILDS: AtomicUsize = AtomicUsize::new(0);

  /// The table, built by `build` the first time any thread reads it.
  static TABLE: LazyLock<HashMap<&'static str, f64>> = LazyLock::new(build);

  /// How many times the table has been built, by all threads together.
  pub fn builds() -> usize {
      BUILDS.load(Ordering::SeqCst)
  }

  /// The table from each unit's name to its length in metres.
  fn build() -> HashMap<&'static str, f64> {
      BUILDS.fetch_add(1, Ordering::SeqCst);
      LENGTHS.into_iter().collect()
  }

  /// `value` in the unit `from`, converted to the unit `to`, or `None` when either unit is unknown.
  pub fn convert(value: f64, from: &str, to: &str) -> Option<f64> {
      Some(value * TABLE.get(from)? / TABLE.get(to)?)
  }

  /// The names of the units, in alphabetical order.
  pub fn units() -> Vec<&'static str> {
      let mut names: Vec<&'static str> = TABLE.keys().copied().collect();
      names.sort();
      names
  }
  RS
  cargo build
```

```task
id: escape-without-copies
title: Escape without copying
goal: |
  `~/lab/crates/escape` gets text ready for an HTML page, and each of its three functions returns a new `String`, even for text it didn't change. Make each one return a `Cow<'_, str>` that borrows the text it was given when nothing has to change, and owns a new `String` only when something does:

  - `escape(text)` replaces `&`, `<` and `>` with `&amp;`, `&lt;` and `&gt;`, and borrows `text` when it has none of them
  - `squeeze(text)` takes off the spaces at either end, and makes each run of spaces inside one space. When there is no run of spaces inside, it borrows the part of `text` between the spaces at the ends
  - `clean(text)` squeezes, then escapes, and borrows when neither changed anything
hints:
  - "`text.contains(['&', '<', '>'])` says whether there's anything to escape. If not, `return Cow::Borrowed(text);`."
  - "`text.trim_matches(' ')` is a slice of `text`, so it can be borrowed: `Cow::Borrowed(trimmed)` when `trimmed.contains(\"  \")` is false."
  - "In `clean`, `match squeeze(text)`. A `Cow::Borrowed(s)` borrows from `text`, so `escape(s)` can be returned as it is. A `Cow::Owned(s)` is a `String` that `clean` owns, and `escape(&s)` borrows from it, so the result has to own its text before `s` is dropped: `Cow::Owned(escape(&s).into_owned())`."
folder: /home/learner/lab/crates/escape
setup: |
  @include shared/once-lazy-and-cow.sh
checks:
  - name: escape passes the tests
    run: |
      sy-test /home/learner/lab/crates/escape <<'RS'
      use escape::{clean, escape, squeeze};
      use std::borrow::Cow;

      fn borrowed(text: &Cow<'_, str>) -> bool {
          matches!(text, Cow::Borrowed(_))
      }

      #[test]
      fn escapes_the_three_characters() {
          assert_eq!(escape("a < b && c > d"), "a &lt; b &amp;&amp; c &gt; d");
          assert_eq!(escape("&lt;"), "&amp;lt;");
          assert!(!borrowed(&escape("<p>")));
      }

      #[test]
      fn escape_borrows_when_there_is_nothing_to_escape() {
          let text = String::from("plain text");
          let out = escape(&text);
          assert!(borrowed(&out), "nothing changed, so nothing should be copied");
          assert_eq!(out.as_ptr(), text.as_ptr());
      }

      #[test]
      fn squeezes_runs_of_spaces() {
          assert_eq!(squeeze("  one   two  three "), "one two three");
          assert!(!borrowed(&squeeze("one  two")));
          assert_eq!(squeeze("   "), "");
      }

      #[test]
      fn squeeze_borrows_when_only_the_ends_change() {
          let text = String::from("  one two  ");
          let out = squeeze(&text);
          assert!(borrowed(&out), "taking spaces off the ends needs no copy");
          assert_eq!(out, "one two");
          assert_eq!(out.as_ptr(), text[2..].as_ptr());
          let tidy = "one two";
          assert_eq!(squeeze(tidy).as_ptr(), tidy.as_ptr());
      }

      #[test]
      fn clean_squeezes_then_escapes() {
          assert_eq!(clean("  a  <  b  "), "a &lt; b");
          assert!(!borrowed(&clean("a  b")));
          assert_eq!(clean(" fish & chips"), "fish &amp; chips");
          let plain = String::from(" ok ");
          let out = clean(&plain);
          assert!(borrowed(&out), "nothing to squeeze or escape, so nothing should be copied");
          assert_eq!(out.as_ptr(), plain[1..].as_ptr());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/escape
    expect: ok
solution: |
  cd /home/learner/lab/crates/escape
  cat > src/lib.rs <<'RS'
  //! Text made safe to put in an HTML page.

  use std::borrow::Cow;

  /// `text` with `&`, `<` and `>` replaced by `&amp;`, `&lt;` and `&gt;`.
  pub fn escape(text: &str) -> Cow<'_, str> {
      if !text.contains(['&', '<', '>']) {
          return Cow::Borrowed(text);
      }
      Cow::Owned(
          text.replace('&', "&amp;")
              .replace('<', "&lt;")
              .replace('>', "&gt;"),
      )
  }

  /// `text` without the spaces at either end, and with each run of spaces inside it made one space.
  pub fn squeeze(text: &str) -> Cow<'_, str> {
      let trimmed = text.trim_matches(' ');
      if !trimmed.contains("  ") {
          return Cow::Borrowed(trimmed);
      }
      let mut out = String::new();
      for word in trimmed.split(' ').filter(|w| !w.is_empty()) {
          if !out.is_empty() {
              out.push(' ');
          }
          out.push_str(word);
      }
      Cow::Owned(out)
  }

  /// `text` squeezed, then escaped.
  pub fn clean(text: &str) -> Cow<'_, str> {
      match squeeze(text) {
          Cow::Borrowed(squeezed) => escape(squeezed),
          Cow::Owned(squeezed) => Cow::Owned(escape(&squeezed).into_owned()),
      }
  }
  RS
  cargo build
```
