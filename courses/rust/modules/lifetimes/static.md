---
id: static
title: "'static"
summary: "`'static` is the lifetime of the whole run of a program. A `&'static str` points at text that never goes away, a string literal or a `static` item, and fits wherever a shorter lifetime is asked for. `T: 'static` is another promise: the type holds no reference that can expire, so owned values such as a `String` meet it, for as long as they're kept. `thread::spawn` puts that bound on its closure, which explains E0373, the E0597 that says \"argument requires that `v` is borrowed for `'static`\", and E0521. `move` and owned data fix them, or `thread::scope`, whose threads can borrow."
minutes: 40
objectives:
  - "Return `&'static str` for string literals and `static` items, and tell when E0106's `'static` suggestion is right"
  - "Use `static` and `const` items, whose references are `'static` without being written, and pass a `&'static str` where a shorter lifetime is asked for"
  - "Tell `&'static T` from `T: 'static`, and fix E0597 and E0310 where a `'static` bound applies"
  - "Fix E0373, E0597 and E0521 from `thread::spawn` with `move`, owned data or `thread::scope`"
sources:
  - title: The Rust Programming Language, The Static Lifetime
    url: https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html#the-static-lifetime
  - title: Rust by Example, Static
    url: https://doc.rust-lang.org/rust-by-example/scope/lifetime/static_lifetime.html
  - title: std::thread::spawn
    url: https://doc.rust-lang.org/std/thread/fn.spawn.html
  - title: std::thread::scope
    url: https://doc.rust-lang.org/std/thread/fn.scope.html
resources:
  - title: The Rust Programming Language, Using move Closures with Threads
    url: https://doc.rust-lang.org/book/ch16-01-threads.html#using-move-closures-with-threads
    kind: guide
    note: "Listings 16-3 to 16-5: E0373, the `move` that fixes it, and the case `move` can't fix, where `main` drops the vector under the thread."
  - title: The Rust Reference, Static items
    url: https://doc.rust-lang.org/reference/items/static-items.html
    kind: reference
    note: "One allocation for the whole program, never dropped, and of a type that must be `Sync`."
  - title: Error code E0521
    url: https://doc.rust-lang.org/error_codes/E0521.html
    kind: reference
    note: "Borrowed data escaping through a closure, shown with a closure stored in a `'static` place."
---

## A reference that's always valid

[[ownership]] returned a `&'static str` from `default_name`, because "All string literals have the `'static` lifetime." Here is a function like it, written without the lifetime, in a new package, `statics`:

```console runnable
$ cargo new statics
    Creating binary (application) `statics` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn level_name(level: u8) -> &str {
    match level {
        0 => "debug",
        1 => "info",
        2 => "warning",
        _ => "error",
    }
}

fn main() {
    println!("{}", level_name(2));
}
$ cargo build
   Compiling statics v0.1.0 (/home/learner/lab/statics)
error[E0106]: missing lifetime specifier
 --> src/main.rs:1:29
  |
1 | fn level_name(level: u8) -> &str {
  |                             ^ expected named lifetime parameter
  |
  = help: this function's return type contains a borrowed value, but there is no value for it to be borrowed from
help: consider using the `'static` lifetime, but this is uncommon unless you're returning a borrowed value from a `const` or a `static`
  |
1 | fn level_name(level: u8) -> &'static str {
  |                              +++++++
help: instead, you are more likely to want to change the argument to be borrowed...
  |
1 | fn level_name(level: &u8) -> &str {
  |                      +
help: ...or alternatively, you might want to return an owned value
  |
1 - fn level_name(level: u8) -> &str {
1 + fn level_name(level: u8) -> String {
  |

For more information about this error, try `rustc --explain E0106`.
error: could not compile `statics` (bin "statics") due to 1 previous error
```

- E0106 again, with a reason: "this function's return type contains a borrowed value, but there is no value for it to be borrowed from". `level: u8` holds no reference, so rule 2 has no input lifetime to give the output.
- The first suggestion is `'static`, "but this is uncommon unless you're returning a borrowed value from a `const` or a `static`".
- The other two: borrow the argument, `level: &u8`, so rule 2 has a lifetime to use, or return an owned `String`.

The first one is right here: every result is a string literal. The Book: "The text of this string is stored directly in the program's binary, which is always available. Therefore, the lifetime of all string literals is `'static`."

```console runnable
$ cat src/main.rs
fn level_name(level: u8) -> &'static str {
    match level {
        0 => "debug",
        1 => "info",
        2 => "warning",
        _ => "error",
    }
}

fn main() {
    let name;
    {
        let input = String::from("2");
        name = level_name(input.parse().unwrap());
    }
    println!("{name}");
}
$ cargo run -q
warning
```

- `-> &'static str`: the result is valid for the rest of the run, whatever the caller does. `input` is dropped at the end of the inner block, and `name` is used after that. It compiles, since `name` doesn't borrow `input`, and prints `warning`.
- `input.parse().unwrap()` turns `"2"` into the `u8` that `level_name` takes. The type comes from the parameter.

Rust by Example: "As a reference lifetime `'static` indicates that the data pointed to by the reference lives for the remaining lifetime of the running program."

E0106 suggests `'static` whenever there's no input lifetime, and it's rarely the fix. The Book: "Most of the time, an error message suggesting the `'static` lifetime results from attempting to create a dangling reference or a mismatch of the available lifetimes. In such cases, the solution is to fix those problems, not to specify the `'static` lifetime." The lesson on annotations showed one: `'static` on a function that returns a new `String` as a `&str` still ends in E0515.

## static and const items

The other data that lives for the whole run is a `static` item. The Reference: "Static items have the static lifetime, which outlives all other lifetimes in a Rust program. Static items do not call drop at the end of the program."

```console runnable
$ cat src/main.rs
static LEVELS: [&str; 4] = ["debug", "info", "warning", "error"];
const UNKNOWN: &str = "unknown";

fn level_name(level: usize) -> &'static str {
    if level < LEVELS.len() {
        LEVELS[level]
    } else {
        UNKNOWN
    }
}

fn main() {
    let all: &'static [&str; 4] = &LEVELS;
    println!("{all:?}");
    println!("{} {}", level_name(2), level_name(9));
}
$ cargo run -q
["debug", "info", "warning", "error"]
warning unknown
```

- `static LEVELS: [&str; 4]` is one array for the whole program, and `&LEVELS` is a `&'static [&str; 4]`, the type `all` declares.
- `[&str; 4]` has no lifetime written. The Reference: "Both constant and static declarations of reference types have implicit `'static` lifetimes unless an explicit lifetime is specified." So `LEVELS[level]` is a `&'static str`, and so is `UNKNOWN`.
- `const UNKNOWN: &str` is a constant. The Reference: "A static item is similar to a constant, except that it represents an allocation in the program that is initialized with the initializer expression. All references and raw pointers to the static refer to the same allocation." A constant is copied into each place that uses it, so it has no single address.
- `level_name(2)` is `warning`, and 9 is past the end of `LEVELS`, so `level_name(9)` is `UNKNOWN`.

A `static mut` can be changed, and every access to one needs an `unsafe` block, the subject of [[unsafe-rust]].

A `&'static str` also fits where a shorter lifetime is asked for. Rust by Example: "It can still be coerced to a shorter lifetime."

```console runnable
$ cat src/main.rs
fn longest<'a>(x: &'a str, y: &'a str) -> &'a str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let typed = String::from("hi");
    let result = longest(&typed, "a default greeting");
    println!("{result}");
}
$ cargo run -q
a default greeting
```

- `longest`, from this module's first lesson, takes two `&'a str` with one `'a`. `&typed` is valid as long as `typed`, the literal for the whole run. `'a` becomes the shorter of the two, and the literal is used as a `&'a str` for that long.
- It prints `a default greeting`, the longer string.

## T: 'static

`'static` also appears as a bound on a type, `T: 'static`. Rust by Example: "As a trait bound, it means the type does not contain any non-static references. Eg. the receiver can hold on to the type for as long as they want and it will never become invalid until they drop it." Its example, with two more calls:

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

fn print_it(input: impl Debug + 'static) {
    println!("'static value passed in is: {input:?}");
}

fn main() {
    let i = 5;
    print_it(i);
    print_it(String::from("owned"));
    print_it("a literal");
    print_it(&i);
}
$ cargo build
   Compiling statics v0.1.0 (/home/learner/lab/statics)
error[E0597]: `i` does not live long enough
  --> src/main.rs:12:14
   |
 8 |     let i = 5;
   |         - binding `i` declared here
...
12 |     print_it(&i);
   |     ---------^^-
   |     |        |
   |     |        borrowed value does not live long enough
   |     argument requires that `i` is borrowed for `'static`
13 | }
   | - `i` dropped here while still borrowed
   |
note: requirement that the value outlives `'static` introduced here
  --> src/main.rs:3:33
   |
 3 | fn print_it(input: impl Debug + 'static) {
   |                                 ^^^^^^^

For more information about this error, try `rustc --explain E0597`.
error: could not compile `statics` (bin "statics") due to 1 previous error
```

- `print_it` takes any `impl Debug + 'static`: a type that implements `Debug` and meets the `'static` bound.
- `i`, a `String` and a literal pass: an `i32` and a `String` hold no references, and a `&'static str` holds only a `'static` one.
- `&i` doesn't. It's a `&i32` that borrows `i`, a local variable. E0597, "`i` does not live long enough", because "argument requires that `i` is borrowed for `'static`": to meet the bound, the borrow would have to last for the rest of the run, and `i` is "dropped here while still borrowed" at the end of `main`.
- The note points at the bound: "requirement that the value outlives `'static` introduced here".

Without the last call:

```console runnable
$ tail -6 src/main.rs
fn main() {
    let i = 5;
    print_it(i);
    print_it(String::from("owned"));
    print_it("a literal");
}
$ cargo run -q
'static value passed in is: 5
'static value passed in is: "owned"
'static value passed in is: "a literal"
```

- Three lines, one for each call.
- The `String` met `'static` and was dropped at the end of `print_it`, like any value a function takes. `T: 'static` doesn't make a value live forever. Rust by Example: "any owned data always passes a `'static` lifetime bound, but a reference to that owned data generally does not".

| | `&'static T` | `T: 'static` |
| --- | --- | --- |
| Is | a reference | a bound on a type |
| Means | the data lives for the rest of the run | the type holds no reference that can expire |
| Met by | string literals, references to `static` items | owned types such as `i32`, `String` and `Vec<i32>`, and `&'static T` |
| Not met by | a reference to a local variable | a type that holds such a reference |

A `'static` bound appears wherever a value may be kept for an unknown time. A trait object in a `Box`, in a signature, is one:

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

fn boxed<T: Debug>(value: T) -> Box<dyn Debug> {
    Box::new(value)
}

fn main() {
    let items = vec![boxed(1), boxed("two"), boxed(vec![3])];
    println!("{items:?}");
}
$ cargo build
   Compiling statics v0.1.0 (/home/learner/lab/statics)
error[E0310]: the parameter type `T` may not live long enough
 --> src/main.rs:4:5
  |
3 | fn boxed<T: Debug>(value: T) -> Box<dyn Debug> {
  |                                     --------- this `dyn Trait` has an implicit `'static` lifetime bound
4 |     Box::new(value)
  |     ^^^^^^^^^^^^^^^
  |     |
  |     the parameter type `T` must be valid for the static lifetime...
  |     ...so that the type `T` will meet its required lifetime bounds
  |
help: consider adding an explicit lifetime bound
  |
3 | fn boxed<T: Debug + 'static>(value: T) -> Box<dyn Debug> {
  |                   +++++++++

For more information about this error, try `rustc --explain E0310`.
error: could not compile `statics` (bin "statics") due to 1 previous error
```

- `boxed` turns any `Debug` value into a `Box<dyn Debug>`. "this `dyn Trait` has an implicit `'static` lifetime bound": in a signature, `Box<dyn Debug>` means `Box<dyn Debug + 'static>`, since whoever gets the box may keep it as long as they like.
- E0310, "the parameter type `T` may not live long enough", "the parameter type `T` must be valid for the static lifetime": `T` could be a type with a short-lived reference in it, such as a `&i32` to a local.
- The help adds the bound: `T: Debug + 'static`.

```console runnable
$ grep -n "fn boxed" src/main.rs
3:fn boxed<T: Debug + 'static>(value: T) -> Box<dyn Debug> {
$ cargo run -q
[1, "two", [3]]
```

- `1`, `"two"` and `vec![3]` all meet `'static`: an `i32`, a `&'static str` and a `Vec<i32>`. `{items:?}` prints the vector of boxes, each with its value's `Debug`: `[1, "two", [3]]`.

[[trait-objects-and-advanced-traits]] covers `dyn` and its lifetime bound.

## Threads need 'static

`thread::spawn` runs a closure on a thread of its own, as [[error-handling]] showed. A closure, `|| { ... }`, is a function without a name that can use the variables around it; [[closures-and-iterators]] covers closures, and [[concurrency]] threads. `spawn`'s signature, from its docs:

```rust
pub fn spawn<F, T>(f: F) -> JoinHandle<T>
where
    F: FnOnce() -> T + Send + 'static,
    T: Send + 'static,
```

The docs: "The `'static` constraint means that the closure and its return value must have a lifetime of the whole program execution. The reason for this is that threads can outlive the lifetime they have been created in." The Book's Listing 16-3, a thread that prints a vector:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let v = vec![1, 2, 3];

    let handle = thread::spawn(|| {
        println!("Here's a vector: {v:?}");
    });

    handle.join().unwrap();
}
$ cargo build
   Compiling statics v0.1.0 (/home/learner/lab/statics)
error[E0373]: closure may outlive the current function, but it borrows `v`, which is owned by the current function
 --> src/main.rs:6:32
  |
6 |     let handle = thread::spawn(|| {
  |                                ^^ may outlive borrowed value `v`
7 |         println!("Here's a vector: {v:?}");
  |                                     - `v` is borrowed here
  |
note: function requires argument type to outlive `'static`
 --> src/main.rs:6:18
  |
6 |       let handle = thread::spawn(|| {
  |  __________________^
7 | |         println!("Here's a vector: {v:?}");
8 | |     });
  | |______^
help: to force the closure to take ownership of `v` (and any other referenced variables), use the `move` keyword
  |
6 |     let handle = thread::spawn(move || {
  |                                ++++

For more information about this error, try `rustc --explain E0373`.
error: could not compile `statics` (bin "statics") due to 1 previous error
```

- E0373, "closure may outlive the current function, but it borrows `v`, which is owned by the current function". The closure only prints `v`, so it borrows it, and nothing says how long the thread will run.
- "function requires argument type to outlive `'static`": the bound `F: 'static`, which a closure that borrows a local variable can't meet.
- The help: "to force the closure to take ownership of `v` (and any other referenced variables), use the `move` keyword".

```console runnable
$ grep -n "spawn" src/main.rs
6:    let handle = thread::spawn(move || {
$ cargo run -q
Here's a vector: [1, 2, 3]
```

- `move ||` moves `v` into the closure, which owns it now, and meets `'static` the way the `String` met `print_it`'s bound. The Book: "By adding the `move` keyword before the closure, we force the closure to take ownership of the values it's using rather than allowing Rust to infer that it should borrow the values."
- `main` can't use `v` after the `spawn`: it's the thread's.

`move` moves the variables the closure uses. When one of them is a reference, the reference is moved, and it still borrows:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let v = vec![1, 2, 3];
    let first = &v[0];

    let handle = thread::spawn(move || {
        println!("first: {first}");
    });

    handle.join().unwrap();
}
$ cargo build
   Compiling statics v0.1.0 (/home/learner/lab/statics)
error[E0597]: `v` does not live long enough
   --> src/main.rs:5:18
    |
  4 |       let v = vec![1, 2, 3];
    |           - binding `v` declared here
  5 |       let first = &v[0];
    |                    ^ borrowed value does not live long enough
  6 |
  7 |       let handle = thread::spawn(move || {
    |  __________________-
  8 | |         println!("first: {first}");
  9 | |     });
    | |______- argument requires that `v` is borrowed for `'static`
...
 12 |   }
    |   - `v` dropped here while still borrowed
    |
note: requirement that the value outlives `'static` introduced here
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:15
    |
128 |     F: Send + 'static,
    |               ^^^^^^^

For more information about this error, try `rustc --explain E0597`.
error: could not compile `statics` (bin "statics") due to 1 previous error
```

- `first` is `&v[0]`, a reference into `v`. `move` moves `first` into the closure, which then holds a borrow of `v`.
- E0597, "`v` does not live long enough", because "argument requires that `v` is borrowed for `'static`". The note points at `F: Send + 'static` in the standard library's own source.
- `handle.join()` waits for the thread before `v` is dropped at the end of `main`, but `spawn`'s signature can't know that. A `JoinHandle` can be dropped without a `join`, and the thread then runs on, detached, so the closure may not borrow anything that could go away.

There are two fixes. Give the thread owned data, such as `let first = v[0];`, a copy of the `i32`. Or let the thread borrow only where it's sure to end in time, and `thread::scope` is that place. Its docs: "Unlike non-scoped threads, scoped threads can borrow non-`'static` data, as the scope guarantees all threads will be joined at the end of the scope."

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let v = vec![1, 2, 3];
    let first = &v[0];

    thread::scope(|s| {
        s.spawn(|| {
            println!("first: {first}");
        });
    });

    println!("v is still here: {v:?}");
}
$ cargo run -q
first: 1
v is still here: [1, 2, 3]
```

- `thread::scope(|s| { ... })` calls the closure with `s`, a `Scope`, and `s.spawn` starts a thread in that scope. Its closure borrows `first`, and through it `v`, with no `move`.
- Every thread spawned in the scope is joined before `scope` returns. So `v` is alive for as long as any scoped thread runs, and `main` still has `v` after the scope: `first: 1`, then `v is still here: [1, 2, 3]`.
- The next lesson reads the two lifetimes in `scope`'s signature.

A function can't hand a reference it was given to `thread::spawn` at all:

```console runnable
$ cat src/main.rs
use std::thread;

fn sum_on_thread(numbers: &[i32]) -> i32 {
    let handle = thread::spawn(move || {
        let mut total = 0;
        for n in numbers {
            total += n;
        }
        total
    });
    handle.join().unwrap()
}

fn main() {
    let numbers = vec![1, 2, 3, 4];
    println!("{}", sum_on_thread(&numbers));
}
$ cargo build
   Compiling statics v0.1.0 (/home/learner/lab/statics)
error[E0521]: borrowed data escapes outside of function
  --> src/main.rs:4:18
   |
 3 |   fn sum_on_thread(numbers: &[i32]) -> i32 {
   |                    -------  - let's call the lifetime of this reference `'1`
   |                    |
   |                    `numbers` is a reference that is only valid in the function body
 4 |       let handle = thread::spawn(move || {
   |  __________________^
 5 | |         let mut total = 0;
 6 | |         for n in numbers {
 7 | |             total += n;
 8 | |         }
 9 | |         total
10 | |     });
   | |      ^
   | |      |
   | |______`numbers` escapes the function body here
   |        argument requires that `'1` must outlive `'static`

For more information about this error, try `rustc --explain E0521`.
error: could not compile `statics` (bin "statics") due to 1 previous error
```

- E0521, "borrowed data escapes outside of function". `numbers` is "a reference that is only valid in the function body": its lifetime, `'1`, is chosen by the caller, and `sum_on_thread` can't make it longer.
- "argument requires that `'1` must outlive `'static`": the closure moves `numbers`, a `&'1 [i32]`, in, so it's `'static` only if `'1` is.

The thread can get a copy it owns:

```console runnable
$ sed -n 3,13p src/main.rs
fn sum_on_thread(numbers: &[i32]) -> i32 {
    let numbers = numbers.to_vec();
    let handle = thread::spawn(move || {
        let mut total = 0;
        for n in numbers {
            total += n;
        }
        total
    });
    handle.join().unwrap()
}
$ cargo clippy -q && cargo run -q
10
```

- `numbers.to_vec()` copies the slice into a new `Vec<i32>`, which shadows `numbers`. The closure moves the `Vec` in and owns it, which is `'static`, and the program prints `10`.
- The copy costs an allocation. `thread::scope` avoids it, and the practice below uses it.

## Check yourself

```quiz
id: literal-is-static
question: "Why is `fn level_name(level: u8) -> &'static str` right when every result is a string literal?"
options:
  - text: "A literal's text is in the program's binary, so it's valid for the whole run"
    correct: true
  - text: "`level` is a `u8`, and a `u8` is `'static`"
    why: "`level` holds no reference, so the output gets nothing from it. `'static` is right because of what's returned."
  - text: "`'static` is the default lifetime of a return value"
    why: "There's no default: with no input lifetime, an elided output lifetime is E0106."
explain: "E0106's first suggestion fits here: \"uncommon unless you're returning a borrowed value from a `const` or a `static`\", or a literal."
```

```quiz
id: static-suggestion
question: "E0106 suggests `'static` for `fn label(n: u32) -> &str { &format!(\"#{n}\") }`. What happens if you take it?"
options:
  - text: "E0515: the `String` from `format!` is dropped when the function returns, so return the `String` instead"
    correct: true
  - text: "It compiles: `'static` makes the `String` live for the whole run"
    why: "A lifetime describes how long data lives. Writing one doesn't change it."
  - text: "It compiles, and the reference dangles"
    why: "Safe Rust never compiles a dangling reference. The borrow checker refuses it."
explain: "The Book: \"the solution is to fix those problems, not to specify the `'static` lifetime\"."
```

```quiz
id: implicit-static
question: "What is the full type of `LEVELS` in `static LEVELS: [&str; 4] = [\"debug\", \"info\", \"warning\", \"error\"];`?"
options:
  - text: "`[&'static str; 4]`"
    correct: true
  - text: "`[&str; 4]`, with an elided lifetime that each use fills in"
    why: "Elision is for function signatures. In a `static` or a `const`, a reference's lifetime is `'static` unless one is written."
  - text: "There is none: a `static` can't hold references"
    why: "It can, as long as they're `'static`."
explain: "The Reference: \"Both constant and static declarations of reference types have implicit `'static` lifetimes unless an explicit lifetime is specified.\""
```

```quiz
id: static-bound-meets
question: "Which values meet a `T: 'static` bound?"
options:
  - text: "A `String`, a `Vec<i32>` and a `&'static str`"
    correct: true
  - text: "Only a `&'static str`, since it's the only one that lives for the whole run"
    why: "Owned values meet it too: they hold no reference that can expire."
  - text: "A `&i32` to a local variable, as long as it's used before the variable is dropped"
    why: "The bound asks for a borrow that could last the whole run: E0597, \"argument requires that `i` is borrowed for `'static`\"."
explain: "Rust by Example: \"any owned data always passes a `'static` lifetime bound, but a reference to that owned data generally does not\"."
```

```quiz
id: static-bound-drop
question: "`print_it(String::from(\"owned\"))` meets `impl Debug + 'static`. When is that `String` dropped?"
options:
  - text: "At the end of `print_it`, like any value a function takes"
    correct: true
  - text: "When the program ends, since it's `'static`"
    why: "That would be a `&'static` reference's data. `T: 'static` only says the type holds no short-lived reference."
  - text: "At the end of `main`"
    why: "`main` gave the `String` away. `print_it` owns it, and drops it."
explain: "A `'static` bound says how long a value may be kept, not how long it is kept."
```

```quiz
id: box-dyn-static
question: "Why does `fn boxed<T: Debug>(value: T) -> Box<dyn Debug> { Box::new(value) }` fail with E0310?"
options:
  - text: "`Box<dyn Debug>` in a signature means `Box<dyn Debug + 'static>`, and `T` might hold a short-lived reference"
    correct: true
  - text: "A `Box` can't hold a value of a generic type"
    why: "It can: `Box::new(value)` compiles once `T: 'static` is added."
  - text: "`Debug` requires `'static`"
    why: "It doesn't. The `'static` comes from the trait object's implicit bound."
explain: "The help adds the bound: `T: Debug + 'static`."
```

```quiz
id: move-moves-the-reference
question: "`let first = &v[0];`, then `thread::spawn(move || println!(\"{first}\"))`, joined before `v` is dropped. Why E0597?"
options:
  - text: "`move` moves `first`, which still borrows `v`, and `spawn` needs a `'static` closure: it can't know the thread is joined in time"
    correct: true
  - text: "`move` moves `v` into the closure, and `v` is used after that"
    why: "The closure uses `first`, not `v`, so `move` moves `first`."
  - text: "`v` is dropped before the thread runs"
    why: "`join` waits for the thread first. The error comes from `spawn`'s signature, not from the order of events."
explain: "Copy what the thread needs, `let first = v[0];`, or borrow inside `thread::scope`."
```

```quiz
id: scope-borrows
question: "Why can a thread started with `s.spawn` inside `thread::scope` borrow a local variable?"
options:
  - text: "`scope` joins every thread it started before it returns, so whatever they borrow outlives them"
    correct: true
  - text: "`s.spawn` copies everything its closure uses"
    why: "Nothing is copied: the closure borrows."
  - text: "Scoped threads run one at a time, on the thread that called `scope`"
    why: "They're real threads, and they run at the same time as the rest."
explain: "The docs: \"scoped threads can borrow non-`'static` data, as the scope guarantees all threads will be joined at the end of the scope\"."
```

```command
id: explain-e0521
question: "Show the full explanation of the error a function gets when a reference it was given escapes into a thread."
accept: [rustc --explain E0521]
pattern: '^rustc --explain [Ee]0521$'
placeholder: rustc --explain …
```

## Practice

```task
id: static-reasons
title: Phrases that outlive their line
goal: |
  `~/lab/crates/reasons` looks up HTTP reason phrases, such as `Not Found` for 404, in a `static` table. `reason` doesn't compile, E0106, and the phrase that `reason_in` finds can't be used once its line is dropped. Fix both signatures; the bodies are right:

  - `reason(code)` returns the phrase for `code` from `REASONS`, or `Unknown`
  - `reason_in(line)` returns the phrase for the number at the start of `line`, as in `404 /missing`, or `None` when the line doesn't start with a number
  - both results are `&'static str`: a caller can keep them as long as it likes, after the line is dropped included
hints:
  - "Every phrase is a string literal, in the `static` or in the code, so E0106's first suggestion is the right one here: `-> &'static str`."
  - "By rule 2, `reason_in`'s `Option<&str>` borrows `line`. Its phrases come from `reason`, not from `line`: `Option<&'static str>`."
folder: /home/learner/lab/crates/reasons
setup: |
  @include shared/static.sh
checks:
  - name: reasons passes the tests
    run: |
      sy-test /home/learner/lab/crates/reasons <<'RS'
      use reasons::{reason, reason_in};

      #[test]
      fn known_and_unknown_codes() {
          assert_eq!(reason(200), "OK");
          assert_eq!(reason(404), "Not Found");
          assert_eq!(reason(418), "Unknown");
      }

      #[test]
      fn the_reason_in_a_line() {
          assert_eq!(reason_in("301 /old-page"), Some("Moved Permanently"));
          assert_eq!(reason_in("500"), Some("Internal Server Error"));
          assert_eq!(reason_in("oops 404"), None);
          assert_eq!(reason_in(""), None);
      }

      #[test]
      fn the_reason_outlives_the_line() {
          let found;
          {
              let line = String::from("404 /missing");
              found = reason_in(&line);
          }
          assert_eq!(found, Some("Not Found"));
      }

      #[test]
      fn a_reason_is_static() {
          let kept: &'static str = reason(500);
          assert_eq!(kept, "Internal Server Error");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/reasons
    expect: ok
solution: |
  cd /home/learner/lab/crates/reasons
  cat > src/lib.rs <<'RS'
  /// HTTP status codes and their reason phrases.
  static REASONS: [(u16, &str); 4] = [
      (200, "OK"),
      (301, "Moved Permanently"),
      (404, "Not Found"),
      (500, "Internal Server Error"),
  ];

  /// The reason phrase for `code`, or `Unknown`.
  pub fn reason(code: u16) -> &'static str {
      for (known, text) in REASONS {
          if known == code {
              return text;
          }
      }
      "Unknown"
  }

  /// The reason for the status code at the start of `line`, such as `404 /missing`, or None
  /// when the line doesn't start with a number.
  pub fn reason_in(line: &str) -> Option<&'static str> {
      let code = line.split_whitespace().next()?.parse().ok()?;
      Some(reason(code))
  }
  RS
  cargo build
```

```task
id: debug-in-background
title: Values for a thread
goal: |
  `~/lab/crates/background` formats values with `{:?}` on threads of their own. The closure given to `thread::spawn` moves `value` in, but `T` may be a type that holds a short-lived reference: E0310. Fix the bounds:

  - `debug_in_background(value)` formats `value` with `{:?}` on a new thread, and returns the thread's `JoinHandle<String>`
  - `debug_all(values)` formats each value on a thread of its own, and returns the strings in the order of the values
  - both take owned values, such as a `Vec<i32>` or a `String`, and string literals
hints:
  - "`thread::spawn` needs a closure that's `Send + 'static`, and this closure holds a `T`. The help adds the bound: `T: Debug + Send + 'static`."
  - "`debug_all` passes its `T` to `debug_in_background`, so it needs the same bound. E0310 says so once the first function compiles."
folder: /home/learner/lab/crates/background
setup: |
  @include shared/static.sh
checks:
  - name: background passes the tests
    run: |
      sy-test /home/learner/lab/crates/background <<'RS'
      use background::{debug_all, debug_in_background};

      #[test]
      fn one_value() {
          let handle = debug_in_background(vec![1, 2, 3]);
          assert_eq!(handle.join().unwrap(), "[1, 2, 3]");
      }

      #[test]
      fn strings_and_literals() {
          let owned = debug_in_background(String::from("owned"));
          assert_eq!(owned.join().unwrap(), "\"owned\"");
          assert_eq!(debug_in_background("literal").join().unwrap(), "\"literal\"");
      }

      #[test]
      fn values_made_in_a_loop() {
          let mut values = Vec::new();
          for n in 1..=3 {
              values.push(format!("item {n}"));
          }
          assert_eq!(debug_all(values), ["\"item 1\"", "\"item 2\"", "\"item 3\""]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/background
    expect: ok
solution: |
  cd /home/learner/lab/crates/background
  cat > src/lib.rs <<'RS'
  use std::fmt::Debug;
  use std::thread::{self, JoinHandle};

  /// Formats `value` with `{:?}` on a thread of its own.
  pub fn debug_in_background<T: Debug + Send + 'static>(value: T) -> JoinHandle<String> {
      thread::spawn(move || format!("{value:?}"))
  }

  /// Formats each value on a thread of its own, and returns the strings in order.
  pub fn debug_all<T: Debug + Send + 'static>(values: Vec<T>) -> Vec<String> {
      let mut handles = Vec::new();
      for value in values {
          handles.push(debug_in_background(value));
      }
      let mut strings = Vec::new();
      for handle in handles {
          strings.push(handle.join().unwrap());
      }
      strings
  }
  RS
  cargo build
```

```task
id: scoped-threads
title: Threads that borrow
goal: |
  `~/lab/crates/halves` splits work in two and runs each half on a thread. Both functions hand borrowed data to `thread::spawn`: E0521 for `numbers` and `text`, which the callers lent, and E0597 for `lines`, a local `Vec`. Both wait for their threads before they return, so let the threads borrow:

  - `parallel_sum(numbers)` sums each half of `numbers` on a thread of its own and returns the total; an empty slice sums to 0
  - `longest_line(text)` finds the longest line in each half of the lines, on a thread of its own, and returns the longer of the two, the first on a tie, or `""` when there are no lines
  - `longest_line`'s result is a line of `text`, not a copy
hints:
  - "`thread::scope(|s| { ... })` joins every thread spawned with `s.spawn` before it returns, so those threads can borrow `left`, `right`, `top` and `bottom`, with no `move`."
  - "`scope` returns what its closure returns: end the closure with `a.join().unwrap() + b.join().unwrap()`."
  - "Copying won't do for `longest_line`: `top.to_vec()` is a `Vec<&str>` that still borrows `text`, and under `thread::spawn` a thread's result, a `&str` from `text`, has to be `'static` too."
folder: /home/learner/lab/crates/halves
setup: |
  @include shared/static.sh
checks:
  - name: halves passes the tests
    run: |
      sy-test /home/learner/lab/crates/halves <<'RS'
      use halves::{longest_line, parallel_sum};

      #[test]
      fn sums() {
          assert_eq!(parallel_sum(&[1, 2, 3, 4, 5, 6, 7, 8, 9, 10]), 55);
          assert_eq!(parallel_sum(&[42]), 42);
          assert_eq!(parallel_sum(&[]), 0);
      }

      #[test]
      fn the_sum_of_part_of_a_vec() {
          let numbers: Vec<i64> = (1..=100).collect();
          assert_eq!(parallel_sum(&numbers[..50]), 1275);
      }

      #[test]
      fn the_longest_line() {
          let text = String::from("short\nthe longest line\nmid length\nalso sixteen chr");
          assert_eq!(longest_line(&text), "the longest line");
          assert_eq!(longest_line("one"), "one");
          assert_eq!(longest_line(""), "");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/halves
    expect: ok
solution: |
  cd /home/learner/lab/crates/halves
  cat > src/lib.rs <<'RS'
  use std::thread;

  /// Sums each half of `numbers` on a thread of its own, and adds the two sums.
  pub fn parallel_sum(numbers: &[i64]) -> i64 {
      let (left, right) = numbers.split_at(numbers.len() / 2);
      thread::scope(|s| {
          let a = s.spawn(|| sum(left));
          let b = s.spawn(|| sum(right));
          a.join().unwrap() + b.join().unwrap()
      })
  }

  /// The longest line of `text`, the first on a tie, found by two threads, one for each half
  /// of the lines.
  pub fn longest_line(text: &str) -> &str {
      let lines: Vec<&str> = text.lines().collect();
      let (top, bottom) = lines.split_at(lines.len() / 2);
      thread::scope(|s| {
          let a = s.spawn(|| longest(top));
          let b = s.spawn(|| longest(bottom));
          let (a, b) = (a.join().unwrap(), b.join().unwrap());
          if b.len() > a.len() { b } else { a }
      })
  }

  fn sum(numbers: &[i64]) -> i64 {
      let mut total = 0;
      for n in numbers {
          total += n;
      }
      total
  }

  fn longest<'a>(lines: &[&'a str]) -> &'a str {
      let mut best = "";
      for &line in lines {
          if line.len() > best.len() {
              best = line;
          }
      }
      best
  }
  RS
  cargo build
```
