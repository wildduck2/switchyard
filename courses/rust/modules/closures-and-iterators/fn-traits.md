---
id: fn-traits
title: "The Fn traits"
summary: "Every closure implements one, two or all three of the traits `FnOnce`, `FnMut` and `Fn`, decided by what its body does with what it captured. A function that takes a closure names one of them as a bound, and the choice is a trade: `FnOnce` accepts every closure but may call it only once, `Fn` can call it anywhere but accepts the fewest. This lesson reads the errors on both sides of that bound (E0596, E0525, E0507, E0382), passes plain functions and `fn` pointers where closures go, returns closures as `impl Fn`, and switches to `Box<dyn Fn>` when one type has to hold closures of different types."
minutes: 40
objectives:
  - "Say which of `Fn`, `FnMut` and `FnOnce` a closure implements from what its body does with its captures"
  - "Pick the bound for a closure parameter: the loosest the body can work with, `FnOnce` if it calls once, `FnMut` if it calls again, `Fn` if it must not change anything"
  - "Read E0596, E0594, E0525 and E0507 at a call and decide whether the closure or the bound should change"
  - "Pass functions and `fn` pointers where closures go, and know which closures coerce to `fn`"
  - "Return a closure as `impl Fn` with `move`, and use `Box<dyn Fn>` when closures of different types must share one type"
sources:
  - title: The Rust Programming Language, Moving Captured Values Out of Closures
    url: https://doc.rust-lang.org/book/ch13-01-closures.html#moving-captured-values-out-of-closures
  - title: The Rust Programming Language, Advanced Functions and Closures
    url: https://doc.rust-lang.org/book/ch20-04-advanced-functions-and-closures.html
  - title: The standard library, trait FnOnce
    url: https://doc.rust-lang.org/std/ops/trait.FnOnce.html
  - title: The standard library, trait FnMut
    url: https://doc.rust-lang.org/std/ops/trait.FnMut.html
  - title: The standard library, trait Fn
    url: https://doc.rust-lang.org/std/ops/trait.Fn.html
  - title: The Rust Reference, Closure types, Call traits and coercions
    url: https://doc.rust-lang.org/reference/types/closure.html#call-traits-and-coercions
  - title: Rust error codes, E0525
    url: https://doc.rust-lang.org/error_codes/E0525.html
resources:
  - title: Rust by Example, As input parameters
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/input_parameters.html
    kind: guide
    note: "One closure that reads, changes and drops what it captured, with a function to try each bound on."
  - title: Rust by Example, As output parameters
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/output_parameters.html
    kind: guide
    note: "Returning `impl Fn`, `impl FnMut` and `impl FnOnce`, each with `move`."
  - title: The Rust Reference, Function pointer types
    url: https://doc.rust-lang.org/reference/types/function-pointer.html
    kind: reference
    note: "The `fn` type, and the two things that coerce to it: functions and closures that capture nothing."
---

## Three traits

The last lesson showed what a closure captures. What its body then does with the captures decides which traits it implements. The Book:

- "`FnOnce` applies to closures that can be called once. All closures implement at least this trait because all closures can be called. A closure that moves captured values out of its body will only implement `FnOnce` and none of the other `Fn` traits because it can only be called once."
- "`FnMut` applies to closures that don't move captured values out of their body but might mutate the captured values. These closures can be called more than once."
- "`Fn` applies to closures that don't move captured values out of their body and don't mutate captured values, as well as closures that capture nothing from their environment."

The three are a chain: every `Fn` closure is also `FnMut`, and every `FnMut` closure is also `FnOnce`. A function that takes a closure is generic over its type, `F`, and bounds `F` by one of the three. `Option::unwrap_or_else`, as the Book prints it:

```rust
impl<T> Option<T> {
    pub fn unwrap_or_else<F>(self, f: F) -> T
    where
        F: FnOnce() -> T
    {
        match self {
            Some(x) => x,
            None => f(),
        }
    }
}
```

- `F: FnOnce() -> T`: a closure that takes no arguments and returns a `T`. The parentheses and arrow are the Fn traits' own syntax for the argument and return types.
- `FnOnce` because `unwrap_or_else` calls `f` at most once, and it's the loosest of the three. The Book: "Because all closures implement `FnOnce`, `unwrap_or_else` accepts all three kinds of closures and is as flexible as it can be."

Three functions, one for each bound, and a closure of each kind:

```console runnable
$ cargo new fntraits
    Creating binary (application) `fntraits` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn call_twice<F: Fn()>(f: F) {
    f();
    f();
}

fn call_twice_mut<F: FnMut()>(mut f: F) {
    f();
    f();
}

fn call_once<F: FnOnce() -> String>(f: F) -> String {
    f()
}

fn main() {
    let name = String::from("ferris");
    call_twice(|| println!("hello, {name}"));

    let mut greetings = Vec::new();
    call_twice_mut(|| greetings.push(format!("hello, {name}")));
    println!("{greetings:?}");

    let owned = call_once(move || name);
    println!("{owned}");
}
$ cargo run -q
hello, ferris
hello, ferris
["hello, ferris", "hello, ferris"]
ferris
```

- `call_twice` asks for `Fn()` and calls `f` twice. Its closure only reads `name`, so it's `Fn`.
- `call_twice_mut` asks for `FnMut()`. Its closure pushes onto `greetings`, so it's `FnMut` and not `Fn`. The parameter is `mut f`: calling an `FnMut` changes it.
- `call_once` asks for `FnOnce() -> String`. `move || name` returns the `String` it captured, which moves it out, so the closure is `FnOnce` only. `call_once` calls it once and hands the `String` back.

## A bound too strict

Give `call_twice_mut` the bound `Fn()` instead, and its caller no longer fits:

```console runnable
$ grep -n "fn call_twice_mut" src/main.rs
6:fn call_twice_mut<F: Fn()>(f: F) {
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0596]: cannot borrow `greetings` as mutable, as it is a captured variable in a `Fn` closure
  --> src/main.rs:20:23
   |
 6 | fn call_twice_mut<F: Fn()>(f: F) {
   |                               - change this to accept `FnMut` instead of `Fn`
...
19 |     let mut greetings = Vec::new();
   |         ------------- `greetings` declared here, outside the closure
20 |     call_twice_mut(|| greetings.push(format!("hello, {name}")));
   |     -------------- -- ^^^^^^^^^ cannot borrow as mutable
   |     |              |
   |     |              in this closure
   |     expects `Fn` instead of `FnMut`

For more information about this error, try `rustc --explain E0596`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- [E0596](https://doc.rust-lang.org/error_codes/E0596.html), "cannot borrow `greetings` as mutable, as it is a captured variable in a `Fn` closure". The closure was written in the call, so rustc made it the kind the bound asked for, `Fn`, and then found that its body can't be `Fn`.
- "expects `Fn` instead of `FnMut`" marks the call, and "change this to accept `FnMut` instead of `Fn`" marks `call_twice_mut`'s parameter. rustc suggests changing the bound, not the closure.
- A closure that assigns to a captured variable, like `next += 1`, gets [E0594](https://doc.rust-lang.org/error_codes/E0594.html) instead, "cannot assign to `next`, as it is a captured variable in a `Fn` closure", with the same two labels. The first task below has one.

Store the closure in a variable first, and the same mismatch reads differently:

```console runnable
$ sed -n 20,24p src/main.rs
    let push = || greetings.push(format!("hello, {name}"));
    call_twice_mut(push);
    println!("{greetings:?}");

    let owned = call_once(move || name);
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0525]: expected a closure that implements the `Fn` trait, but this closure only implements `FnMut`
  --> src/main.rs:20:16
   |
20 |     let push = || greetings.push(format!("hello, {name}"));
   |                ^^ --------- closure is `FnMut` because it mutates the variable `greetings` here
   |                |
   |                this closure implements `FnMut`, not `Fn`
21 |     call_twice_mut(push);
   |     -------------- ---- the requirement to implement `Fn` derives from here
   |     |
   |     required by a bound introduced by this call
   |
note: required by a bound in `call_twice_mut`
  --> src/main.rs:6:22
   |
 6 | fn call_twice_mut<F: Fn()>(f: F) {
   |                      ^^^^ required by this bound in `call_twice_mut`

For more information about this error, try `rustc --explain E0525`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- [E0525](https://doc.rust-lang.org/error_codes/E0525.html), "expected a closure that implements the `Fn` trait, but this closure only implements `FnMut`". The closure was made on line 20 with no bound in sight, so rustc gave it the kind its body needs, `FnMut`.
- "closure is `FnMut` because it mutates the variable `greetings` here" says what made it `FnMut`.
- "the requirement to implement `Fn` derives from here" and the note at line 6 point at the bound.

The Book's Listing 13-7 sorts rectangles by width with `sort_by_key`. It calls its closure again and again while it sorts, so it asks for `FnMut`:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let mut list = [
        Rectangle {
            width: 10,
            height: 1,
        },
        Rectangle {
            width: 3,
            height: 5,
        },
        Rectangle {
            width: 7,
            height: 12,
        },
    ];

    list.sort_by_key(|r| r.width);
    for r in &list {
        println!("{} x {}", r.width, r.height);
    }
}
$ cargo run -q
3 x 5
7 x 12
10 x 1
```

- `|r| r.width` takes a `&Rectangle` and returns the key to sort by. It captures nothing, so it's `Fn`, and `Fn` is also `FnMut`.

Listing 13-8 tries to count the calls by pushing a captured `String` into a vector:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let mut list = [
        Rectangle {
            width: 10,
            height: 1,
        },
        Rectangle {
            width: 3,
            height: 5,
        },
        Rectangle {
            width: 7,
            height: 12,
        },
    ];

    let mut sort_operations = vec![];
    let value = String::from("closure called");

    list.sort_by_key(|r| {
        sort_operations.push(value);
        r.width
    });
    for r in &list {
        println!("{} x {}", r.width, r.height);
    }
}
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0507]: cannot move out of `value`, a captured variable in an `FnMut` closure
   --> src/main.rs:26:30
    |
 23 |     let value = String::from("closure called");
    |         -----   ------------------------------ move occurs because `value` has type `String`, which does not implement the `Copy` trait
    |         |
    |         captured outer variable
 24 |
 25 |     list.sort_by_key(|r| {
    |                      --- captured by this `FnMut` closure
 26 |         sort_operations.push(value);
    |                              ^^^^^ `value` is moved here
    |
help: `Fn` and `FnMut` closures require captured values to be able to be consumed multiple times, but `FnOnce` closures may consume them only once
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/slice.rs:249:12
    |
249 |         F: FnMut(&T) -> K,
    |            ^^^^^^^^^^^^^^
help: consider cloning the value if the performance cost is acceptable
    |
 26 |         sort_operations.push(value.clone());
    |                                   ++++++++

For more information about this error, try `rustc --explain E0507`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- [E0507](https://doc.rust-lang.org/error_codes/E0507.html), "cannot move out of `value`, a captured variable in an `FnMut` closure". `push(value)` moves the `String` out of the closure. The first call could, but the second would find nothing to move.
- "captured by this `FnMut` closure": the bound comes from `sort_by_key`. The first help gives the rule, "`Fn` and `FnMut` closures require captured values to be able to be consumed multiple times, but `FnOnce` closures may consume them only once", and shows the bound in `sort_by_key`'s source, `F: FnMut(&T) -> K`. The sandbox installs the standard library's source with the toolchain, so the path points into it.
- The second help clones `value`, so each call moves a fresh copy.

Listing 13-9 counts with a variable instead, which the closure only changes:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let mut list = [
        Rectangle {
            width: 10,
            height: 1,
        },
        Rectangle {
            width: 3,
            height: 5,
        },
        Rectangle {
            width: 7,
            height: 12,
        },
    ];

    let mut num_sort_operations = 0;
    list.sort_by_key(|r| {
        num_sort_operations += 1;
        r.width
    });
    for r in &list {
        println!("{} x {}", r.width, r.height);
    }
    println!("sorted in {num_sort_operations} operations");
}
$ cargo run -q
3 x 5
7 x 12
10 x 1
sorted in 6 operations
```

- The closure captures `&mut num_sort_operations`, which makes it `FnMut`, as `sort_by_key` asks.
- "sorted in 6 operations": `sort_by_key` called the key closure 6 times to sort 3 rectangles. The count depends on the sorting algorithm, which the standard library may change.

## Calling what you're given

Inside the function, the bound decides how `f` may be called. `FnMut` calls change the closure, so the parameter needs `mut`:

```console runnable
$ cat src/main.rs
fn call_twice_mut<F: FnMut()>(f: F) {
    f();
    f();
}

fn main() {
    let mut count = 0;
    call_twice_mut(|| count += 1);
    println!("{count}");
}
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0596]: cannot borrow `f` as mutable, as it is not declared as mutable
 --> src/main.rs:1:31
  |
1 | fn call_twice_mut<F: FnMut()>(f: F) {
  |                               ^ not mutable
2 |     f();
  |     - cannot borrow as mutable
3 |     f();
  |     - cannot borrow as mutable
  |
help: consider changing this to be mutable
  |
1 | fn call_twice_mut<F: FnMut()>(mut f: F) {
  |                               +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- E0596 again, this time "cannot borrow `f` as mutable, as it is not declared as mutable", with each call marked. Lesson 1 met it on a `let` binding; a parameter is a binding too, and the help adds `mut` there.

`FnOnce` means once:

```console runnable
$ cat src/main.rs
fn call_once<F: FnOnce() -> String>(f: F) -> String {
    let first = f();
    let second = f();
    first + &second
}

fn main() {
    let name = String::from("ferris");
    println!("{}", call_once(move || name));
}
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0382]: use of moved value: `f`
 --> src/main.rs:3:18
  |
1 | fn call_once<F: FnOnce() -> String>(f: F) -> String {
  |                                     - move occurs because `f` has type `F`, which does not implement the `Copy` trait
2 |     let first = f();
  |                 --- `f` moved due to this call
3 |     let second = f();
  |                  ^ value used here after move
  |
note: `FnOnce` closures can only be called once
 --> src/main.rs:1:17
  |
1 | fn call_once<F: FnOnce() -> String>(f: F) -> String {
  |                 ^^^^^^^^^^^^^^^^^^ `F` is made to be an `FnOnce` closure here
2 |     let first = f();
  |                 --- this value implements `FnOnce`, which causes it to be moved when called

For more information about this error, try `rustc --explain E0382`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- E0382, "use of moved value: `f`". The first call, line 2, moved `f`.
- The note gives the rule: "`FnOnce` closures can only be called once", and points at the bound, "`F` is made to be an `FnOnce` closure here".
- `call_once` can't know that `move || name` gives up its `String`. For all it knows, any `FnOnce` might, so the second call is refused whatever closure is passed.

So the bound is a trade between the function and its callers. The trait docs give the rule: "Use `FnOnce` as a bound when you want to accept a parameter of function-like type and only need to call it once. If you need to call the parameter repeatedly, use `FnMut` as a bound; if you also need it to not mutate state, use `Fn`."

| Bound | The function may | Callers may pass |
|---|---|---|
| `FnOnce` | call it once | any closure |
| `FnMut` | call it many times, through `mut f` | closures that don't move captures out |
| `Fn` | call it many times, from shared references too | closures that only read their captures |

## Functions where closures go

A function's name can go anywhere a closure can. The Book's Listing 20-28 takes a **function pointer**, the type `fn(i32) -> i32`, with a lowercase `f`:

```console runnable
$ cat src/main.rs
fn add_one(x: i32) -> i32 {
    x + 1
}

fn do_twice(f: fn(i32) -> i32, arg: i32) -> i32 {
    f(arg) + f(arg)
}

fn main() {
    let answer = do_twice(add_one, 5);
    println!("The answer is: {answer}");
    println!("With a closure: {}", do_twice(|x| x * 10, 5));
}
$ cargo run -q
The answer is: 12
With a closure: 100
```

- `do_twice(add_one, 5)` passes the function `add_one` and calls it twice: 6 + 6 is 12.
- `do_twice(|x| x * 10, 5)` passes a closure. It captures nothing, so it coerces to a `fn` pointer: 50 + 50.

The Reference: "Function pointers can be created via a coercion from both function items and non-capturing, non-async closures." A closure that captures can't:

```console runnable
$ cat src/main.rs
fn do_twice(f: fn(i32) -> i32, arg: i32) -> i32 {
    f(arg) + f(arg)
}

fn main() {
    let factor = 10;
    println!("{}", do_twice(|x| x * factor, 5));
}
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0308]: mismatched types
 --> src/main.rs:7:29
  |
7 |     println!("{}", do_twice(|x| x * factor, 5));
  |                    -------- ^^^^^^^^^^^^^^ expected fn pointer, found closure
  |                    |
  |                    arguments to this function are incorrect
  |
  = note: expected fn pointer `fn(i32) -> i32`
                found closure `{closure@src/main.rs:7:29: 7:32}`
note: closures can only be coerced to `fn` types if they do not capture any variables
 --> src/main.rs:7:37
  |
7 |     println!("{}", do_twice(|x| x * factor, 5));
  |                                     ^^^^^^ `factor` captured here
note: function defined here
 --> src/main.rs:1:4
  |
1 | fn do_twice(f: fn(i32) -> i32, arg: i32) -> i32 {
  |    ^^^^^^^^ -----------------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- E0308, "expected fn pointer, found closure". The closure's type shows as `{closure@src/main.rs:7:29: 7:32}`: unnamed, and identified by where it was written.
- The note says why: "closures can only be coerced to `fn` types if they do not capture any variables", and points at `factor`. A `fn` pointer is only an address of code, with no room for captured values.

A generic bound takes everything:

```console runnable
$ cat src/main.rs
use std::mem::size_of_val;

fn add_one(x: i32) -> i32 {
    x + 1
}

fn apply<F: Fn(i32) -> i32>(f: F, arg: i32) -> i32 {
    f(arg)
}

fn main() {
    let factor = 10;
    println!("{}", apply(add_one, 5));
    println!("{}", apply(i32::abs, -5));
    println!("{}", apply(|x| x * factor, 5));

    let pointer: fn(i32) -> i32 = add_one;
    println!("{}", apply(pointer, 5));
    println!(
        "add_one: {} bytes, pointer: {} bytes",
        size_of_val(&add_one),
        size_of_val(&pointer)
    );
}
$ cargo run -q
6
5
50
6
add_one: 0 bytes, pointer: 8 bytes
```

- `apply` asks for `F: Fn(i32) -> i32`, and gets the function `add_one`, the method `i32::abs` called as a function, a closure that captures `factor`, and a `fn` pointer. The Book: "Function pointers implement all three of the closure traits (`Fn`, `FnMut`, and `FnOnce`), meaning you can always pass a function pointer as an argument for a function that expects a closure."
- `add_one` is 0 bytes. Each function has its own type, a **function item type**, that names the function, so its value needs no address. `pointer` is a `fn(i32) -> i32` and holds the address, 8 bytes.

The Book's advice: "It's best to write functions using a generic type and one of the closure traits so that your functions can accept either functions or closures." Take a `fn` pointer when the code on the other side has no closures, as with C code ([[ffi]]).

## Returning closures

A closure's type can't be written, so a function that returns one says only what it implements: `impl Fn(i32) -> i32`, as [[generics-and-traits]] did for other traits. The closure most worth returning uses an argument:

```console runnable
$ cat src/main.rs
fn make_adder(n: i32) -> impl Fn(i32) -> i32 {
    |x| x + n
}

fn main() {
    let add_five = make_adder(5);
    println!("{}", add_five(1));
}
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0373]: closure may outlive the current function, but it borrows `n`, which is owned by the current function
 --> src/main.rs:2:5
  |
2 |     |x| x + n
  |     ^^^     - `n` is borrowed here
  |     |
  |     may outlive borrowed value `n`
  |
note: closure is returned here
 --> src/main.rs:2:5
  |
2 |     |x| x + n
  |     ^^^^^^^^^
help: to force the closure to take ownership of `n` (and any other referenced variables), use the `move` keyword
  |
2 |     move |x| x + n
  |     ++++

For more information about this error, try `rustc --explain E0373`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- E0373, "closure may outlive the current function, but it borrows `n`, which is owned by the current function". [[lifetimes]] met it with `thread::spawn`; "closure is returned here" is the other way to outlive a function.
- `n` is a parameter of `make_adder`, gone when it returns, and the closure only borrowed it.
- The help adds `move`.

With `move`, the closure owns its copy of `n`:

```console runnable
$ grep -n "move" src/main.rs
2:    move |x| x + n
$ cargo run -q
6
```

- `make_adder(5)` returns a closure that adds 5, and `add_five(1)` is 6.

`impl Fn` stands for one type, picked by the function's body. Two functions that both return `impl Fn(i32) -> i32` return two types, Listing 20-33:

```console runnable
$ cat src/main.rs
fn main() {
    let handlers = vec![returns_closure(), returns_initialized_closure(123)];
    for handler in handlers {
        let output = handler(5);
        println!("{output}");
    }
}

fn returns_closure() -> impl Fn(i32) -> i32 {
    |x| x + 1
}

fn returns_initialized_closure(init: i32) -> impl Fn(i32) -> i32 {
    move |x| x + init
}
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0308]: mismatched types
  --> src/main.rs:2:44
   |
 2 |     let handlers = vec![returns_closure(), returns_initialized_closure(123)];
   |                                            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected opaque type, found a different opaque type
...
 9 | fn returns_closure() -> impl Fn(i32) -> i32 {
   |                         ------------------- the expected opaque type
...
13 | fn returns_initialized_closure(init: i32) -> impl Fn(i32) -> i32 {
   |                                              ------------------- the found opaque type
   |
   = note: expected opaque type `impl Fn(i32) -> i32`
              found opaque type `impl Fn(i32) -> i32`
   = note: distinct uses of `impl Trait` result in different opaque types

For more information about this error, try `rustc --explain E0308`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- E0308, "expected opaque type, found a different opaque type". The `vec!` needs all its elements to be one type, and each `impl Fn` is its own type, hidden from the caller: an **opaque type**.
- "distinct uses of `impl Trait` result in different opaque types": the note above it prints the same text, `impl Fn(i32) -> i32`, for both, though they're two types.

To put different closures in one `Vec`, give them one type. Listing 20-34 boxes each and returns `Box<dyn Fn(i32) -> i32>`:

```console runnable
$ cat src/main.rs
fn main() {
    let handlers = vec![returns_closure(), returns_initialized_closure(123)];
    for handler in handlers {
        let output = handler(5);
        println!("{output}");
    }
}

fn returns_closure() -> Box<dyn Fn(i32) -> i32> {
    Box::new(|x| x + 1)
}

fn returns_initialized_closure(init: i32) -> Box<dyn Fn(i32) -> i32> {
    Box::new(move |x| x + init)
}
$ cargo run -q
6
128
```

- `Box::new(|x| x + 1)` puts the closure on the heap. `Box<dyn Fn(i32) -> i32>` is a pointer to any closure with that call signature, a **trait object**, and both functions return that one type.
- The loop calls each one with 5: 6, then 5 + 123.
- `dyn` has costs, a heap allocation for each closure and a call through a pointer, which a generic `F` doesn't. [[trait-objects-and-advanced-traits]] looks at `dyn` in full.

The same happens inside one function, when an `if` picks between two closures:

```console runnable
$ cat src/main.rs
fn main() {
    let bonus = 1;
    let add = true;
    let op = if add {
        |a: i32, b: i32| a + b + bonus
    } else {
        |a: i32, b: i32| a - b - bonus
    };
    println!("{}", op(5, 3));
}
$ cargo build
   Compiling fntraits v0.1.0 (/home/learner/lab/fntraits)
error[E0308]: `if` and `else` have incompatible types
 --> src/main.rs:7:9
  |
4 |       let op = if add {
  |  ______________-
5 | |         |a: i32, b: i32| a + b + bonus
  | |         ------------------------------
  | |         |
  | |         the expected closure
  | |         expected because of this
6 | |     } else {
7 | |         |a: i32, b: i32| a - b - bonus
  | |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected closure, found a different closure
8 | |     };
  | |_____- `if` and `else` have incompatible types
  |
  = note: expected closure `{closure@src/main.rs:5:9: 5:25}`
             found closure `{closure@src/main.rs:7:9: 7:25}`
  = note: no two closures, even if identical, have the same type
  = help: consider boxing your closure and/or using it as a trait object

For more information about this error, try `rustc --explain E0308`.
error: could not compile `fntraits` (bin "fntraits") due to 1 previous error
```

- "`if` and `else` have incompatible types", and the note, "no two closures, even if identical, have the same type".
- The help suggests "boxing your closure and/or using it as a trait object": `Box<dyn Fn(i32, i32) -> i32>`, as above.

If the closures capture nothing, there's a third way out:

```console runnable
$ cat src/main.rs
fn main() {
    let add = true;
    let op = if add {
        |a: i32, b: i32| a + b
    } else {
        |a: i32, b: i32| a - b
    };
    println!("{}", op(5, 3));
}
$ cargo run -q
8
```

- Without `bonus`, both closures coerce to the same `fn(i32, i32) -> i32`, so the `if` has one type. 5 + 3 is 8.

## Storing closures

A struct field or a collection holds closures the same way: one closure type through a generic parameter, or many through `Box<dyn Fn>`. A list of named rules, each a closure:

```console runnable
$ cat src/main.rs
fn main() {
    let min = 3;
    let rules: Vec<(&str, Box<dyn Fn(&str) -> bool>)> = vec![
        ("not empty", Box::new(|s: &str| !s.is_empty())),
        ("long enough", Box::new(move |s: &str| s.len() >= min)),
        ("no spaces", Box::new(|s: &str| !s.contains(' '))),
    ];

    for input in ["ferris", "a b", ""] {
        let mut failed = Vec::new();
        for (name, rule) in &rules {
            if !rule(input) {
                failed.push(*name);
            }
        }
        println!("{input:?} fails {failed:?}");
    }
}
$ cargo run -q
"ferris" fails []
"a b" fails ["no spaces"]
"" fails ["not empty", "long enough"]
```

- `rules` is a `Vec` of pairs, a name and a `Box<dyn Fn(&str) -> bool>`. The three closures have three types, and the boxes give them one.
- `"long enough"` uses `min`, with `move`. Here the `move` could go: in a `let` inside a function, rustc works out how long the boxes may borrow for. In a function's signature, a struct's field or a type alias, a `Box<dyn Fn(&str) -> bool>` without a lifetime means `+ 'static`, as [[lifetimes]] showed for `Box<dyn Debug>`, and there the closure has to own what it captures.
- `rule(input)` calls a boxed closure as if it were a function: `Box<F>` implements `Fn` when `F` does.
- `"ferris"` passes every rule, `"a b"` has a space, and `""` is empty and shorter than 3.

Clippy has something to say about the type of `rules`:

```console runnable
$ cargo clippy
    Checking fntraits v0.1.0 (/home/learner/lab/fntraits)
warning: very complex type used. Consider factoring parts into `type` definitions
 --> src/main.rs:3:16
  |
3 |     let rules: Vec<(&str, Box<dyn Fn(&str) -> bool>)> = vec![
  |                ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#type_complexity
  = note: `#[warn(clippy::type_complexity)]` on by default

warning: `fntraits` (bin "fntraits") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- "very complex type used. Consider factoring parts into `type` definitions" is the lint `clippy::type_complexity`, "on by default" as a warning. A struct field of this type gets it too, and the checks in this course fail on Clippy's warnings.
- The fix is a type alias, a short name for the type, as [[modules-and-crates]] made one for `Result`:

```console runnable
$ grep -n "Rule" src/main.rs
1:type Rule = Box<dyn Fn(&str) -> bool>;
5:    let rules: Vec<(&str, Rule)> = vec![
$ cargo clippy
    Checking fntraits v0.1.0 (/home/learner/lab/fntraits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ cargo run -q
"ferris" fails []
"a b" fails ["no spaces"]
"" fails ["not empty", "long enough"]
```

- `type Rule = Box<dyn Fn(&str) -> bool>;` names the box, and `Vec<(&str, Rule)>` is short enough for Clippy. The program is the same, and prints the same.
- A type alias is one of the places where the box means `+ 'static`, so `"long enough"` needs its `move` now. Without it, the build stops with E0597, "`min` does not live long enough".

## Check yourself

```quiz
id: kind-from-body
question: "`let mut log = Vec::new(); let c = |line: &str| log.push(line.to_string());` Which traits does `c` implement?"
options:
  - text: "`FnMut` and `FnOnce`"
    correct: true
  - text: "`Fn`, `FnMut` and `FnOnce`"
    why: "`Fn` would mean it doesn't change its captures. `push` changes `log`."
  - text: "`FnOnce` only"
    why: "That's for a body that moves a captured value out. The `String` pushed is made inside the closure; `log` itself stays."
explain: "A body that mutates captures gives `FnMut`, and every `FnMut` is also `FnOnce`."
```

```quiz
id: loosest-bound
question: "`fn retry<F>(times: u32, f: F)` calls `f` up to `times` times and never needs two calls at once. Which bound accepts the most closures?"
options:
  - text: "`F: FnMut()`, with the parameter written `mut f`"
    correct: true
  - text: "`F: FnOnce()`"
    why: "`FnOnce` accepts more, but then `retry` can't call `f` a second time: E0382, \"`FnOnce` closures can only be called once\"."
  - text: "`F: Fn()`"
    why: "Callers whose closures count attempts or change anything would get E0596 or E0525."
explain: "Ask for the loosest trait the body can work with: `FnOnce` for one call, `FnMut` for several, `Fn` only when it must not change anything."
```

```quiz
id: e0525-vs-e0596
question: "The same mutating closure is passed to an `F: Fn()` parameter twice: once written in the call, once stored in a variable first. Why are the errors different?"
options:
  - text: "Written in the call, it takes the kind the bound asks for and its body fails (E0596); stored first, it takes the kind its body needs and the bound fails (E0525)"
    correct: true
  - text: "A stored closure captures by value, a closure in a call by reference"
    why: "How it captures is decided by the body, wherever the closure is written."
  - text: "E0525 is a warning, E0596 an error"
    why: "Both are errors. They report the same mismatch from different sides."
explain: "Either way, the fix is a looser bound or a body that doesn't change its captures."
```

```quiz
id: fnmut-move-out
question: "`list.sort_by_key(|r| { ops.push(value); r.width })` is E0507. What is the matter with the closure?"
options:
  - text: "It moves the captured `value` out, which only an `FnOnce` closure may do, and `sort_by_key` calls it many times"
    correct: true
  - text: "`ops` isn't declared `mut`"
    why: "That would be E0596 on `ops`. E0507 is \"cannot move out of `value`, a captured variable in an `FnMut` closure\"."
  - text: "`sort_by_key` needs a closure that captures nothing"
    why: "`|r| r.width` captures nothing, but any `FnMut` closure works, like Listing 13-9's counter."
explain: "Change the body so it doesn't give up a capture: count with a number, or push `value.clone()`."
```

```quiz
id: fn-pointer-coercion
question: "`fn do_twice(f: fn(i32) -> i32, x: i32) -> i32`. Which argument is refused?"
options:
  - text: "`|x| x * factor`, which captures `factor`"
    correct: true
  - text: "`|x| x * 10`"
    why: "It captures nothing, so it coerces to `fn(i32) -> i32`."
  - text: "`i32::abs`"
    why: "A function or method path with the right signature coerces to a `fn` pointer."
explain: "E0308: \"closures can only be coerced to `fn` types if they do not capture any variables\"."
```

```quiz
id: impl-fn-one-type
question: "`fn pick(add: bool, n: i32) -> impl Fn(i32) -> i32` returns `move |x| x + n` from one branch of an `if` and `move |x| x - n` from the other. What happens?"
options:
  - text: "E0308: the two closures are different types, and `impl Fn` stands for one type; return `Box<dyn Fn(i32) -> i32>` instead"
    correct: true
  - text: "It compiles: both closures implement `Fn(i32) -> i32`"
    why: "`impl Fn` hides one concrete type. Implementing the same trait doesn't make two closures one type."
  - text: "It compiles, because closures coerce to `fn` pointers"
    why: "Only closures that capture nothing do, and these capture `n`."
explain: "\"no two closures, even if identical, have the same type\": box them, or give the function a generic that the caller picks."
```

```command
id: explain-e0525
question: "Print rustc's explanation of E0525, the error for a closure that doesn't implement the Fn trait a bound asks for."
accept: [rustc --explain E0525]
pattern: '^rustc --explain E0525$'
placeholder: rustc …
```

## Practice

```task
id: loosen-the-bounds
title: Loosen the bounds
goal: |
  `~/lab/crates/calls` has three functions that take closures, each with an `Fn` bound, and their callers don't fit: E0596 in `squares`, E0594 in `first_at_least`, and E0507 in `name_or`, "cannot move out of `fallback`, a captured variable in an `Fn` closure". Change the bounds, not the callers, so:

  - `repeat(n, f)` calls `f` with each number from 0 up to, not including, `n`, and `squares(4)` is `[0, 1, 4, 9]`
  - `retry(tries, attempt)` calls `attempt` until it returns `Some`, at most `tries` times, and returns the value with the number of calls it took, or `None`
  - `first_at_least(numbers, min)` returns the first of `numbers` that is at least `min`, with its position counting from 1
  - `or_make(value, make)` calls `make` only when `value` is `None`, so at most once, and `name_or(name, fallback)` returns `fallback` without cloning it
hints:
  - "Each error's labels say which way to go: \"change this to accept `FnMut` instead of `Fn`\"."
  - "`repeat` and `retry` call their closure many times, and the closures change what they capture: `FnMut`, with the parameter declared `mut`."
  - "`or_make` calls `make` at most once, so it can ask for `FnOnce`, which takes `move || fallback`, a closure that gives its `String` away."
folder: /home/learner/lab/crates/calls
setup: |
  @include shared/fn-traits.sh
checks:
  - name: calls passes the tests
    run: |
      sy-test /home/learner/lab/crates/calls <<'RS'
      use calls::{first_at_least, name_or, or_make, repeat, retry, squares};

      #[test]
      fn repeat_counts_up() {
          let mut seen = Vec::new();
          repeat(4, |i| seen.push(i));
          assert_eq!(seen, [0, 1, 2, 3]);
          assert_eq!(squares(4), [0, 1, 4, 9]);
          assert!(squares(0).is_empty());
      }

      #[test]
      fn retry_stops_at_the_first_some() {
          let mut calls = 0;
          let found = retry(5, || {
              calls += 1;
              if calls == 3 { Some("ready") } else { None }
          });
          assert_eq!(found, Some(("ready", 3)));
          assert_eq!(calls, 3);

          let mut calls = 0;
          let none: Option<((), u32)> = retry(2, || {
              calls += 1;
              None
          });
          assert_eq!(none, None);
          assert_eq!(calls, 2);
      }

      #[test]
      fn first_number_big_enough() {
          assert_eq!(first_at_least(&[1, 5, 9], 4), Some((5, 2)));
          assert_eq!(first_at_least(&[1, 5, 9], 1), Some((1, 1)));
          assert_eq!(first_at_least(&[1, 5, 9], 10), None);
          assert_eq!(first_at_least(&[], 0), None);
      }

      #[test]
      fn or_make_calls_at_most_once() {
          let mut made = 0;
          let a = or_make(None, || {
              made += 1;
              7
          });
          let b = or_make(Some(1), || {
              made += 1;
              7
          });
          assert_eq!((a, b, made), (7, 1, 1));

          let words = vec!["a", "b"];
          assert_eq!(or_make(None, move || words), ["a", "b"]);
          assert_eq!(name_or(None, String::from("guest")), "guest");
          assert_eq!(name_or(Some(String::from("ferris")), String::from("guest")), "ferris");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/calls
    expect: ok
solution: |
  cd /home/learner/lab/crates/calls
  cat > src/lib.rs <<'RS'
  /// Calls `f` with each number from 0 up to, not including, `n`.
  pub fn repeat<F: FnMut(u32)>(n: u32, mut f: F) {
      for i in 0..n {
          f(i);
      }
  }

  /// The squares of the numbers from 0 up to, not including, `n`.
  pub fn squares(n: u32) -> Vec<u32> {
      let mut out = Vec::new();
      repeat(n, |i| out.push(i * i));
      out
  }

  /// Calls `attempt` until it returns `Some`, at most `tries` times. Returns the value with the
  /// number of calls it took, or `None` if every call returned `None`.
  pub fn retry<T, F: FnMut() -> Option<T>>(tries: u32, mut attempt: F) -> Option<(T, u32)> {
      for n in 1..=tries {
          if let Some(value) = attempt() {
              return Some((value, n));
          }
      }
      None
  }

  /// The first of `numbers` that is at least `min`, with its position, counting from 1.
  pub fn first_at_least(numbers: &[u32], min: u32) -> Option<(u32, u32)> {
      let mut next = 0;
      retry(numbers.len() as u32, || {
          let n = numbers[next];
          next += 1;
          if n >= min { Some(n) } else { None }
      })
  }

  /// `value`, or what `make` returns when `value` is `None`. Calls `make` at most once.
  pub fn or_make<T, F: FnOnce() -> T>(value: Option<T>, make: F) -> T {
      match value {
          Some(v) => v,
          None => make(),
      }
  }

  /// `name`, or `fallback` when `name` is `None`, without cloning `fallback`.
  pub fn name_or(name: Option<String>, fallback: String) -> String {
      or_make(name, move || fallback)
  }
  RS
  cargo build
```

```task
id: closures-out-of-functions
title: Closures out of functions
goal: |
  `~/lab/crates/ops` returns closures from two functions, and neither compiles. `compose` gets E0373 twice and E0310 twice. `steps` returns `Vec<impl Fn(i32) -> i32>` and gets E0308 twice, "expected closure, found a different closure". Make the crate compile, so:

  - `compose(first, second)` returns a function that applies `first`, then `second`: `compose(f, g)(x)` is `g(f(x))`
  - `steps(spec)` returns one step for each word of `spec` that is `+`, `-` or `*` followed by a number, in order, and skips other words: `"+3"` adds 3, `"*2"` multiplies by 2
  - `run(spec, x)` puts `x` through the steps of `spec`, in order: `run("+3 *2", 1)` is 8
hints:
  - "`compose`'s closure borrows `first` and `second`, its parameters, which are gone when it returns. E0373's help adds `move`."
  - "The E0310s suggest `+ 'static` bounds on `A` and `B`. You don't need them: they go away with the `move`."
  - "Each closure in `steps` is its own type, and `impl Fn` stands for one type. Box them, `Box::new(move |x| x + n)`, and give the vector its type where it's made: `let mut steps: Vec<Box<dyn Fn(i32) -> i32>> = Vec::new();`."
folder: /home/learner/lab/crates/ops
setup: |
  @include shared/fn-traits.sh
checks:
  - name: ops passes the tests
    run: |
      sy-test /home/learner/lab/crates/ops <<'RS'
      use ops::{compose, run, steps};

      #[test]
      fn first_then_second() {
          let add_then_double = compose(|x| x + 1, |x| x * 2);
          assert_eq!(add_then_double(3), 8);
          let double_then_add = compose(|x| x * 2, |x| x + 1);
          assert_eq!(double_then_add(3), 7);
      }

      #[test]
      fn compose_takes_what_it_is_given() {
          let offset = 10;
          let shift = compose(move |x| x + offset, i32::abs);
          assert_eq!(shift(-15), 5);
      }

      #[test]
      fn steps_in_order() {
          let all = steps("+3 *2 -1 ?? *");
          assert_eq!(all.len(), 3);
          assert_eq!(all[0](1), 4);
          assert_eq!(all[1](4), 8);
          assert_eq!(all[2](8), 7);
      }

      #[test]
      fn run_puts_x_through_the_steps() {
          assert_eq!(run("+3 *2", 1), 8);
          assert_eq!(run("*2 +3", 1), 5);
          assert_eq!(run("-4", 0), -4);
          assert_eq!(run("", 7), 7);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/ops
    expect: ok
solution: |
  cd /home/learner/lab/crates/ops
  cat > src/lib.rs <<'RS'
  /// A function that applies `first`, then `second`: `compose(f, g)(x)` is `g(f(x))`.
  pub fn compose<A, B>(first: A, second: B) -> impl Fn(i32) -> i32
  where
      A: Fn(i32) -> i32,
      B: Fn(i32) -> i32,
  {
      move |x| second(first(x))
  }

  /// One step for each word of `spec` that is `+`, `-` or `*` followed by a number: `"+3"` adds 3,
  /// `"*2"` multiplies by 2. Other words are skipped.
  pub fn steps(spec: &str) -> Vec<Box<dyn Fn(i32) -> i32>> {
      let mut steps: Vec<Box<dyn Fn(i32) -> i32>> = Vec::new();
      for word in spec.split_whitespace() {
          let mut chars = word.chars();
          let op = chars.next();
          let Ok(n) = chars.as_str().parse::<i32>() else {
              continue;
          };
          match op {
              Some('+') => steps.push(Box::new(move |x| x + n)),
              Some('-') => steps.push(Box::new(move |x| x - n)),
              Some('*') => steps.push(Box::new(move |x| x * n)),
              _ => {}
          }
      }
      steps
  }

  /// `x` put through the steps of `spec`, in order: `run("+3 *2", 1)` is 8.
  pub fn run(spec: &str, x: i32) -> i32 {
      let mut value = x;
      for step in steps(spec) {
          value = step(value);
      }
      value
  }
  RS
  cargo build
```

```task
id: boxed-rules
title: Rules of different types
goal: |
  `~/lab/crates/rules` has a `Validator` that holds named rules, each a closure. It's generic over the closure's type, `Validator<F: Fn(&str) -> bool>`, so all its rules have to be one closure, and `username_rules` gets E0308 twice, "expected closure, found a different closure". Make it hold closures of any type, so:

  - `Validator::new()` makes a validator with no rules, and `add(name, check)` adds a rule named `name`, where `check` returns `true` for text that passes it
  - `failures(text)` returns the names of the rules `text` fails, in the order they were added
  - `username_rules(max)` returns a validator with three rules: "not empty", "short enough" (at most `max` characters) and "no spaces"
hints:
  - "Store each check as a `Box<dyn Fn(&str) -> bool>`, and `Validator` no longer needs its type parameter."
  - "`add` can still take any closure, as `check: impl Fn(&str) -> bool + 'static`, and box it. The `'static` is the box's: a `Box<dyn Fn(&str) -> bool>` field means `Box<dyn Fn(&str) -> bool + 'static>`."
  - "Clippy calls `Vec<(String, Box<dyn Fn(&str) -> bool>)>` a very complex type: name the box with a type alias. Without the type parameter, Clippy also asks for a `Default` to go with `new`: `#[derive(Default)]` gives one."
folder: /home/learner/lab/crates/rules
setup: |
  @include shared/fn-traits.sh
checks:
  - name: rules passes the tests
    run: |
      sy-test /home/learner/lab/crates/rules <<'RS'
      use rules::{Validator, username_rules};

      #[test]
      fn rules_of_different_types() {
          let banned = vec!["root", "admin"];
          let mut v = Validator::new();
          v.add("lowercase", |s: &str| s == s.to_lowercase());
          v.add("not banned", move |s: &str| !banned.contains(&s));
          assert!(v.failures("ferris").is_empty());
          assert_eq!(v.failures("Root"), ["lowercase"]);
          assert_eq!(v.failures("admin"), ["not banned"]);
      }

      #[test]
      fn username_rules_in_order() {
          let rules = username_rules(6);
          assert!(rules.failures("ferris").is_empty());
          assert!(rules.failures("éclair").is_empty());
          assert_eq!(rules.failures(""), ["not empty"]);
          assert_eq!(rules.failures("rustacean crab"), ["short enough", "no spaces"]);
      }

      #[test]
      fn no_rules_no_failures() {
          let v = Validator::new();
          assert!(v.failures("anything").is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/rules
    expect: ok
solution: |
  cd /home/learner/lab/crates/rules
  cat > src/lib.rs <<'RS'
  /// A check on a piece of text: `true` if the text passes it.
  type Check = Box<dyn Fn(&str) -> bool>;

  /// Named checks on a piece of text.
  #[derive(Default)]
  pub struct Validator {
      rules: Vec<(String, Check)>,
  }

  impl Validator {
      /// A validator with no rules.
      pub fn new() -> Self {
          Self::default()
      }

      /// Adds a rule named `name`: `check` returns `true` for text that passes it.
      pub fn add(&mut self, name: &str, check: impl Fn(&str) -> bool + 'static) {
          self.rules.push((name.to_string(), Box::new(check)));
      }

      /// The names of the rules that `text` fails, in the order they were added.
      pub fn failures(&self, text: &str) -> Vec<String> {
          let mut failed = Vec::new();
          for (name, check) in &self.rules {
              if !check(text) {
                  failed.push(name.clone());
              }
          }
          failed
      }
  }

  /// The rules for a user name: "not empty", "short enough" (at most `max` characters) and
  /// "no spaces".
  pub fn username_rules(max: usize) -> Validator {
      let mut rules = Validator::new();
      rules.add("not empty", |s: &str| !s.is_empty());
      rules.add("short enough", move |s: &str| s.chars().count() <= max);
      rules.add("no spaces", |s: &str| !s.contains(' '));
      rules
  }
  RS
  cargo build
```
