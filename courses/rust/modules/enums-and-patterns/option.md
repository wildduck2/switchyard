---
id: option
title: Option
summary: "Rust has no null. A value that may be missing has the type `Option<T>`, which is `Some(value)` or `None`, and the compiler will not let it pass for a `T`. Read E0282 and E0277 where that shows, find `Option` in the standard library's own functions, then get values out with `unwrap`, `expect`, `unwrap_or` and `unwrap_or_else`, change them with `map`, `and_then` and `filter`, turn them into a `Result` with `ok_or`, borrow them with `as_ref`, move them out of a struct with `take`, and pass `None` up with `?`."
minutes: 40
objectives:
  - Say why `Option<T>` replaces null, and read E0282 and E0277 when an `Option` is used as if it were its value
  - Get the value out with `unwrap`, `expect`, `unwrap_or`, `unwrap_or_default` and `unwrap_or_else`, and say which of them can panic
  - Change the value inside with `map`, `and_then` and `filter`, and turn an `Option` into a `Result` with `ok_or`
  - Borrow the value with `as_ref`, move it out of a struct field with `take`, and return `None` early with `?`
sources:
  - title: The Rust Programming Language, 6.1 Defining an Enum, The Option Enum
    url: https://doc.rust-lang.org/book/ch06-01-defining-an-enum.html#the-option-enum-and-its-advantages-over-null-values
  - title: Module std::option
    url: https://doc.rust-lang.org/std/option/index.html
  - title: Enum std::option::Option
    url: https://doc.rust-lang.org/std/option/enum.Option.html
resources:
  - title: Module std::option, Representation
    url: https://doc.rust-lang.org/std/option/index.html#representation
    kind: reference
    note: "The types for which Rust guarantees that `Option<T>` is no bigger than `T`."
  - title: Rust by Example, Option
    url: https://doc.rust-lang.org/rust-by-example/std/option.html
    kind: reference
    note: "A short example of a function that returns `Option` and a caller that handles both variants."
---

## No null

Many languages let any reference be **null**, a value that means "nothing here", and every use of a reference may then fail when it turns out to be null. The Book quotes Tony Hoare, the inventor of null, who in 2009 called it "my billion-dollar mistake".

Rust has no null. It has an enum in the standard library instead:

```rust
enum Option<T> {
    None,
    Some(T),
}
```

`<T>` is a **generic type parameter**, a stand-in for any type, so `Option<i32>`, `Option<char>` and `Option<String>` are all types. Generics get their own module, [[generics-and-traits]]; here it is enough that `Some(T)` holds one value of the type in the brackets. The standard library's docs sum it up: "every `Option` is either `Some` and contains a value, or `None`, and does not."

`Option` is in the **prelude**, the set of names every Rust file can use without a `use`, and so are its variants: `Some(5)` and `None` need no `Option::` in front. The examples run in the `enums` package from the last lesson, in `~/lab/enums`.

```console runnable
$ cat src/main.rs
fn main() {
    let some_number = Some(5);
    let some_char = Some('e');
    let absent_number: Option<i32> = None;
    println!("{some_number:?} {some_char:?} {absent_number:?}");
    println!("{} {}", some_number.is_some(), absent_number.is_none());
}
$ cargo run -q
Some(5) Some('e') None
true true
```

- `Some(5)` is an `Option<i32>` and `Some('e')` an `Option<char>`: the compiler reads the type of `T` from the value inside.
- `None` carries no value to read the type from, so `absent_number: Option<i32>` says which `Option` it is.
- `is_some()` and `is_none()` answer whether a value is there. They are seldom the best tool: the methods below test and use the value in one step.

A `None` with nothing to say its type does not build:

```console runnable
$ cat src/main.rs
fn main() {
    let absent = None;
    println!("{absent:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0282]: type annotations needed for `Option<_>`
 --> src/main.rs:2:9
  |
2 |     let absent = None;
  |         ^^^^^^   ---- type must be known at this point
  |
help: consider giving `absent` an explicit type, where the type for type parameter `T` is specified
  |
2 |     let absent: Option<T> = None;
  |               +++++++++++

For more information about this error, try `rustc --explain E0282`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0282](https://doc.rust-lang.org/error_codes/E0282.html), "type annotations needed for `Option<_>`". The `_` is the unknown `T`. The help shows where a type goes, `let absent: Option<T> = None;`, with `T` to be replaced by a real type such as `i32`.

## An Option is not its value

The point of `Option` is that `Option<i8>` and `i8` are different types, so code cannot use one where it needs the other. The Book's example adds them:

```console runnable
$ cat src/main.rs
fn main() {
    let x: i8 = 5;
    let y: Option<i8> = Some(5);
    let sum = x + y;
    println!("{sum}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0277]: cannot add `Option<i8>` to `i8`
   --> src/main.rs:4:17
    |
  4 |     let sum = x + y;
    |                 ^ no implementation for `i8 + Option<i8>`
    |
    = help: the trait `Add<Option<i8>>` is not implemented for `i8`
help: the following other types implement trait `Add<Rhs>`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/arith.rs:98:9
    |
 98 |         const impl Add for $t {
    |         ^^^^^^^^^^^^^^^^^^^^^ `i8` implements `Add`
...
113 | add_impl! { usize u8 u16 u32 u64 u128 isize i8 i16 i32 i64 i128 f16 f32 f64 f128 }
    | ---------------------------------------------------------------------------------- in this macro invocation
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/internal_macros.rs:22:9
    |
 22 |         const impl $imp<$u> for &$t {
    |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^ `&i8` implements `Add<i8>`
...
 33 |         const impl $imp<&$u> for $t {
    |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^ `i8` implements `Add<&i8>`
...
 44 |         const impl $imp<&$u> for &$t {
    |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `&i8` implements `Add`
    = note: this error originates in the macro `add_impl` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0277`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0277](https://doc.rust-lang.org/error_codes/E0277.html), "cannot add `Option<i8>` to `i8`". The rest of the message lists the additions `i8` does support, `i8 + i8`, `&i8 + i8` and the others, by pointing into the standard library's source. None of them takes an `Option`. To add, the code must first get the `i8` out of `y` and say what happens when there is none. That is the rule in the Book's words: "you have to convert an `Option<T>` to a `T` before you can perform `T` operations with it." A value whose type is not an `Option` is always there, so it never needs a check.

## Where Options come from

Standard library functions return `Option` wherever an answer may not exist:

```console runnable
$ cat src/main.rs
fn main() {
    let scores = vec![72, 95, 88];
    let empty: Vec<i32> = Vec::new();
    println!("first    {:?} {:?}", scores.first(), empty.first());
    println!("get      {:?} {:?}", scores.get(1), scores.get(10));
    println!(
        "max      {:?} {:?}",
        scores.iter().max(),
        empty.iter().max()
    );
    println!("find     {:?} {:?}", "hello".find('l'), "hello".find('z'));
    println!(
        "checked  {:?} {:?}",
        10i32.checked_div(2),
        10i32.checked_div(0)
    );
    println!(
        "u8       {:?} {:?}",
        200u8.checked_add(50),
        200u8.checked_add(60)
    );
}
$ cargo run -q
first    Some(72) None
get      Some(95) None
max      Some(95) None
find     Some(2) None
checked  Some(5) None
u8       Some(250) None
```

| Call | Returns `None` when |
| --- | --- |
| `scores.first()` | the vector is empty |
| `scores.get(i)` | `i` is past the end; `scores[i]` would panic instead |
| `scores.iter().max()` | there is nothing to compare |
| `"hello".find('l')` | the character is not in the string; `Some(2)` is the byte index of the first `l` |
| `10i32.checked_div(0)` | the divisor is zero |
| `200u8.checked_add(60)` | the sum does not fit, 260 is above `u8`'s 255 |

`first`, `get` and `max` return a reference into the vector, such as `Some(&72)`, and `{:?}` prints the value it points to. A function of your own returns `Option` the same way, with `Some` for an answer and `None` for none:

```console runnable
$ cat src/main.rs
fn divide(a: i32, b: i32) -> Option<i32> {
    if b == 0 { None } else { Some(a / b) }
}

fn main() {
    println!("{:?}", divide(10, 3));
    println!("{:?}", divide(10, 0));
}
$ cargo run -q
Some(3)
None
```

`divide(10, 3)` is `Some(3)`, since integer division drops the remainder. `divide(10, 0)` is `None` where a plain `/` would panic. A caller now sees in the signature, `-> Option<i32>`, that it must deal with a missing answer.

## Getting the value out

`unwrap` returns the value inside a `Some`, and panics on a `None`:

```console runnable
$ cat src/main.rs
fn divide(a: i32, b: i32) -> Option<i32> {
    if b == 0 { None } else { Some(a / b) }
}

fn main() {
    let a = divide(10, 3).unwrap();
    println!("a = {a}");
    let b = divide(10, 0).unwrap();
    println!("b = {b}");
}
$ cargo run -q
a = 3

thread 'main' (1222) panicked at src/main.rs:8:27:
called `Option::unwrap()` on a `None` value
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`a` is 3. The second call panics at `src/main.rs:8:27`, line 8 at the column where `unwrap` starts, with "called `Option::unwrap()` on a `None` value", and `b` is never printed. The number after `'main'` is the thread's id and differs between runs. `expect` panics the same way with a message of your own:

```console runnable
$ cat src/main.rs
fn divide(a: i32, b: i32) -> Option<i32> {
    if b == 0 { None } else { Some(a / b) }
}

fn main() {
    let b = divide(10, 0).expect("the divisor is never zero here");
    println!("b = {b}");
}
$ cargo run -q

thread 'main' (1250) panicked at src/main.rs:6:27:
the divisor is never zero here
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Write the `expect` message as the reason the value should be there, so that a panic reads as the broken assumption. Both are for values that cannot be missing unless there is a bug. For values that can be missing, give a fallback instead:

```console runnable
$ cat src/main.rs
fn divide(a: i32, b: i32) -> Option<i32> {
    if b == 0 { None } else { Some(a / b) }
}

fn fallback() -> i32 {
    println!("  (fallback ran)");
    -1
}

fn main() {
    println!("unwrap_or          {}", divide(10, 0).unwrap_or(0));
    println!("unwrap_or_default  {}", divide(10, 0).unwrap_or_default());
    println!("unwrap_or Some     {}", divide(10, 2).unwrap_or(fallback()));
    println!(
        "unwrap_or_else     {}",
        divide(10, 2).unwrap_or_else(fallback)
    );
    println!(
        "unwrap_or_else     {}",
        divide(10, 0).unwrap_or_else(fallback)
    );
    println!(
        "closure            {}",
        divide(10, 0).unwrap_or_else(|| 10 * 2)
    );
}
$ cargo run -q
unwrap_or          0
unwrap_or_default  0
  (fallback ran)
unwrap_or Some     5
unwrap_or_else     5
  (fallback ran)
unwrap_or_else     -1
closure            20
```

- `unwrap_or(0)` returns the value, or `0` for a `None`.
- `unwrap_or_default()` returns the value, or the type's `Default`: 0 for numbers, `""` for `String`, `false` for `bool`. The `Default` trait came with the derives in [[structs-and-methods]].
- `unwrap_or(fallback())` runs `fallback()` **before** the call, because an argument is evaluated before the function it is passed to. The output shows "(fallback ran)" even though `divide(10, 2)` was `Some(5)` and the fallback was thrown away.
- `unwrap_or_else(fallback)` takes the function itself, without the `()`, and calls it only for a `None`: on `Some(5)` it did not run, on `None` it did and gave -1.
- `unwrap_or_else(|| 10 * 2)` passes a **closure**, a small unnamed function written in place: `||` is its empty parameter list and `10 * 2` its body. Closures get a module of their own, [[closures-and-iterators]]; for now, read `|n| n.len()` as "given `n`, compute `n.len()`".

Use `unwrap_or` with a plain value, and `unwrap_or_else` when the fallback costs something to compute.

## Changing the value inside

`map` applies a function to the value in a `Some` and wraps the result in a `Some` again. A `None` stays `None`, and the function never runs:

```console runnable
$ cat src/main.rs
fn main() {
    let name: Option<&str> = Some("ada");
    let missing: Option<&str> = None;
    println!("{:?} {:?}", name.map(|n| n.len()), missing.map(|n| n.len()));
    println!("{:?}", name.map(|n| n.to_uppercase()));
    println!("{:?}", name.map(str::len));
    println!("{:?}", Some(4).filter(|n| n % 2 == 0));
    println!("{:?}", Some(3).filter(|n| n % 2 == 0));
    println!("{}", missing.map_or(0, |n| n.len()));
}
$ cargo run -q
Some(3) None
Some("ADA")
Some(3)
Some(4)
None
0
```

- `name.map(|n| n.len())` turns `Some("ada")` into `Some(3)`, an `Option<usize>`: the type inside may change. `missing.map(…)` is `None`.
- `name.map(|n| n.to_uppercase())` gives `Some("ADA")`, an `Option<String>`.
- `name.map(str::len)` passes the method `str::len` as the function, the same as the closure `|n| n.len()`.
- `filter` keeps the value only when the closure says `true`: `Some(4)` is even and stays, `Some(3)` becomes `None`. The closure gets a reference, `n` is a `&i32`, and `n % 2` works on it directly.
- `map_or(0, |n| n.len())` maps and unwraps in one step, with `0` for a `None`.

`map` is the wrong tool when the function itself returns an `Option`:

```console runnable
$ cat src/main.rs
fn digit(c: char) -> Option<u32> {
    c.to_digit(10)
}

fn main() {
    let first: Option<char> = "7up".chars().next();
    let value: Option<u32> = first.map(digit);
    println!("{value:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0308]: mismatched types
 --> src/main.rs:7:30
  |
7 |     let value: Option<u32> = first.map(digit);
  |                -----------   ^^^^^^^^^^^^^^^^ expected `Option<u32>`, found `Option<Option<u32>>`
  |                |
  |                expected due to this
  |
  = note: expected enum `Option<u32>`
             found enum `Option<Option<u32>>`
help: consider using `Option::expect` to unwrap the `Option<Option<u32>>` value, panicking if the value is an `Option::None`
  |
7 |     let value: Option<u32> = first.map(digit).expect("REASON");
  |                                              +++++++++++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html), "expected `Option<u32>`, found `Option<Option<u32>>`". `char::to_digit(10)` returns `Option<u32>`, since not every character is a digit, and `map` wraps that in another `Some`. Ignore the help: `expect` would panic on any text that does not start with a character. `and_then` is the method for a function that returns an `Option`, and it does not nest:

```console runnable
$ cat src/main.rs
fn digit(c: char) -> Option<u32> {
    c.to_digit(10)
}

fn main() {
    for text in ["7up", "up7", ""] {
        let first: Option<char> = text.chars().next();
        println!(
            "{text:>5}: map {:?}, and_then {:?}",
            first.map(digit),
            first.and_then(digit)
        );
    }
}
$ cargo run -q
  7up: map Some(Some(7)), and_then Some(7)
  up7: map Some(None), and_then None
     : map None, and_then None
```

- `"7up"` starts with `7`: `map` gives `Some(Some(7))`, `and_then` gives `Some(7)`.
- `"up7"` starts with `u`, not a digit: `map` gives `Some(None)`, a value that is there and holds nothing, while `and_then` gives `None`.
- `""` has no first character, so `first` is `None` and both give `None` without calling `digit`.
- `{text:>5}` right-aligns each text in five columns, which is why the empty one shows as spaces.

`and_then` chains steps that can each fail: the result is `None` as soon as one step gives `None`.

## From Option to Result

A `None` says nothing about **why** the value is missing. `Result<T, E>`, an enum with `Ok(T)` for success and `Err(E)` for an error, carries the why, and [[error-handling]] covers it in full. `ok_or` makes one from an `Option`:

```console runnable
$ cat src/main.rs
fn find_user(id: u32) -> Option<&'static str> {
    if id == 1 { Some("ada") } else { None }
}

fn main() {
    let found: Result<&str, &str> = find_user(1).ok_or("no such user");
    let lost: Result<&str, &str> = find_user(9).ok_or("no such user");
    println!("{found:?}");
    println!("{lost:?}");
    let message = find_user(9).ok_or_else(|| format!("no user with id {}", 9));
    println!("{message:?}");
}
$ cargo run -q
Ok("ada")
Err("no such user")
Err("no user with id 9")
```

`find_user(1)` is `Some("ada")`, so `ok_or` gives `Ok("ada")`. `find_user(9)` is `None`, so it gives `Err("no such user")`, the value passed to `ok_or`. Like `unwrap_or`, `ok_or` evaluates its argument every time; `ok_or_else` takes a closure and builds the error only for a `None`, which is what to use when the message is built with `format!`.

## Borrowing the value

`map` takes its `Option` by value, `self`, so on an `Option<String>` it moves the `String` and the variable is gone afterwards:

```console runnable
$ cat src/main.rs
fn main() {
    let name: Option<String> = Some(String::from("Ada Lovelace"));
    let length = name.map(|n| n.len());
    println!("{length:?}");
    println!("{name:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0382]: borrow of moved value: `name`
    --> src/main.rs:5:16
     |
   2 |     let name: Option<String> = Some(String::from("Ada Lovelace"));
     |         ---- move occurs because `name` has type `Option<String>`, which does not implement the `Copy` trait
   3 |     let length = name.map(|n| n.len());
     |                       ---------------- `name` moved due to this method call
   4 |     println!("{length:?}");
   5 |     println!("{name:?}");
     |                ^^^^ value borrowed here after move
     |
note: `std::option::Option::<T>::map` takes ownership of the receiver `self`, which moves `name`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/option.rs:1158:28
     |
1158 |     pub const fn map<U, F>(self, f: F) -> Option<U>
     |                            ^^^^
help: consider calling `.as_ref()` to borrow the value's contents
     |
   3 |     let length = name.as_ref().map(|n| n.len());
     |                      +++++++++
help: consider calling `.as_mut()` to mutably borrow the value's contents
     |
   3 |     let length = name.as_mut().map(|n| n.len());
     |                      +++++++++
help: you can `clone` the value and consume it, but this might not be your desired behavior
     |
   3 |     let length = name.clone().map(|n| n.len());
     |                      ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0382](https://doc.rust-lang.org/error_codes/E0382.html), "borrow of moved value: `name`", and the note names the cause: "`Option::<T>::map` takes ownership of the receiver `self`, which moves `name`". The first help is the fix. `as_ref` turns a `&Option<String>` into an `Option<&String>`, an `Option` that borrows the value inside instead of owning it:

```console runnable
$ cat src/main.rs
fn main() {
    let name: Option<String> = Some(String::from("Ada Lovelace"));
    let length: Option<usize> = name.as_ref().map(|n| n.len());
    println!("{length:?}");
    println!("{name:?}");
    let view: Option<&str> = name.as_deref();
    println!("{view:?}");
}
$ cargo run -q
Some(12)
Some("Ada Lovelace")
Some("Ada Lovelace")
```

- `name.as_ref().map(|n| n.len())` maps over `Some(&String)`: `n` is a `&String`, `len` only reads it, and `name` is untouched. The result is `Some(12)`, the 12 bytes of `Ada Lovelace`.
- `name` still prints afterwards.
- `as_deref()` goes one step further and gives an `Option<&str>`, the form most functions that take an optional string want.

The other help, `.as_mut()`, gives an `Option<&mut String>` for changing the value in place, and `.clone()` copies the whole `String` so the copy can be moved.

## Moving out of a struct field

A method that has `&mut self` may change a field but may not move it away, since the struct must still be whole afterwards:

```console runnable
$ cat src/main.rs
struct Slot {
    item: Option<String>,
}

impl Slot {
    fn remove(&mut self) -> Option<String> {
        self.item
    }
}

fn main() {
    let mut slot = Slot {
        item: Some(String::from("key")),
    };
    println!("{:?}", slot.remove());
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0507]: cannot move out of `self.item` which is behind a mutable reference
 --> src/main.rs:7:9
  |
7 |         self.item
  |         ^^^^^^^^^ move occurs because `self.item` has type `Option<String>`, which does not implement the `Copy` trait
  |
help: consider cloning the value if the performance cost is acceptable
  |
7 |         self.item.clone()
  |                  ++++++++

For more information about this error, try `rustc --explain E0507`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0507](https://doc.rust-lang.org/error_codes/E0507.html), "cannot move out of `self.item` which is behind a mutable reference". Moving the `Option<String>` out would leave `slot.item` with nothing in it, which no type allows. `take` moves the value out and puts `None` in its place, so the field is always valid:

```console runnable
$ cat src/main.rs
struct Slot {
    item: Option<String>,
}

impl Slot {
    fn remove(&mut self) -> Option<String> {
        self.item.take()
    }

    fn put(&mut self, item: &str) -> Option<String> {
        self.item.replace(String::from(item))
    }
}

fn main() {
    let mut slot = Slot {
        item: Some(String::from("key")),
    };
    println!("remove  {:?}", slot.remove());
    println!("remove  {:?}", slot.remove());
    println!("put     {:?}", slot.put("coin"));
    println!("put     {:?}", slot.put("map"));
    println!("now     {:?}", slot.item);
}
$ cargo run -q
remove  Some("key")
remove  None
put     None
put     Some("coin")
now     Some("map")
```

- The first `remove` returns `Some("key")` and leaves `None` in the slot, so the second returns `None`.
- `replace` puts a new value in and returns the old one: `None` the first time, `Some("coin")` the next.
- `slot.item` is `Some("map")` at the end, the last value put in.

This is the std docs' "struct fields that can be loaned or 'taken'": a field that is an `Option` can give up its value and stay valid.

## Returning None early with ?

A function that returns `Option` can put `?` after an `Option` value: on `Some(v)` the expression is `v` and the function goes on, and on `None` the function returns `None` at once. The std docs' example adds the last two numbers of a stack:

```console runnable
$ cat src/main.rs
fn add_last_two(stack: &mut Vec<i32>) -> Option<i32> {
    let a = stack.pop()?;
    let b = stack.pop()?;
    Some(a + b)
}

fn main() {
    let mut full = vec![1, 2, 3];
    let mut short = vec![1];
    println!("{:?} leaves {full:?}", add_last_two(&mut full));
    println!("{:?} leaves {short:?}", add_last_two(&mut short));
}
$ cargo run -q
Some(5) leaves [1]
None leaves []
```

- `stack.pop()` removes and returns the last element, `Some(3)`, or `None` on an empty vector.
- On `full`, `a` is 3 and `b` is 2, the function returns `Some(5)`, and `[1]` is left.
- On `short`, `a` is 1. The second `pop()` is `None`, so `?` returns `None` from `add_last_two`, and `Some(a + b)` never runs. The vector is empty: the first `pop` happened before the early return and is not undone.

`?` works only in a function whose return type can carry the `None`:

```console runnable
$ cat src/main.rs
fn main() {
    let mut stack = vec![1, 2, 3];
    let top = stack.pop()?;
    println!("{top}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0277]: the `?` operator can only be used in a function that returns `Result` or `Option` (or another type that implements `FromResidual`)
 --> src/main.rs:3:26
  |
1 | fn main() {
  | --------- this function should return `Result` or `Option` to accept `?`
2 |     let mut stack = vec![1, 2, 3];
3 |     let top = stack.pop()?;
  |                          ^ cannot use the `?` operator in a function that returns `()`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

E0277 again, worded for `?`: "the `?` operator can only be used in a function that returns `Result` or `Option`". `main` returns `()`, which has no way to say "nothing here". [[error-handling]] shows a `main` that returns `Result`, and `?` on `Result` values, which works the same way.

## What an Option costs

An `Option<T>` needs a tag for `Some` or `None` next to the `T`, as the enums of the last lesson did. For some types the compiler needs no extra room:

```console runnable
$ cat src/main.rs
use std::mem::size_of;

fn main() {
    println!(
        "i32  {:2}   Option<i32>       {:2}",
        size_of::<i32>(),
        size_of::<Option<i32>>()
    );
    println!(
        "u8   {:2}   Option<u8>        {:2}",
        size_of::<u8>(),
        size_of::<Option<u8>>()
    );
    println!(
        "&i32 {:2}   Option<&i32>      {:2}",
        size_of::<&i32>(),
        size_of::<Option<&i32>>()
    );
    println!(
        "Box  {:2}   Option<Box<i32>>  {:2}",
        size_of::<Box<i32>>(),
        size_of::<Option<Box<i32>>>()
    );
    println!(
        "bool {:2}   Option<bool>      {:2}",
        size_of::<bool>(),
        size_of::<Option<bool>>()
    );
}
$ cargo run -q
i32   4   Option<i32>        8
u8    1   Option<u8>         2
&i32  8   Option<&i32>       8
Box   8   Option<Box<i32>>   8
bool  1   Option<bool>       1
```

- `Option<i32>` is 8 bytes: every bit pattern of an `i32` is a valid number, so the tag needs room of its own, padded to the 4-byte alignment.
- `Option<u8>` is 2 bytes for the same reason.
- `Option<&i32>` and `Option<Box<i32>>` are 8 bytes, the same as the pointer. A reference or a `Box` is never null, so `None` is stored as the all-zero pointer. The std docs guarantee this for references, `Box` and a few other types: "`Option<T>` has the same size, alignment, and function call ABI as `T`". They call it the "null pointer optimization".
- `Option<bool>` is 1 byte: a `bool` uses only 0 and 1, and `None` takes one of the 254 patterns a `bool` never holds.

So an optional reference is as cheap as a nullable pointer in C, and the compiler still makes every use check for `None`.

## Check yourself

```quiz
id: option-not-value
question: "`let y: Option<i8> = Some(5);` Why does `5 + y` not compile?"
options:
  - text: "`Option<i8>` and `i8` are different types, and `i8` has no addition with an `Option`"
    correct: true
  - text: "`y` might be `None` at run time, and the compiler has proved it is"
    why: "The compiler does not track that `y` holds `Some`. The type alone, `Option<i8>`, rules out the addition."
  - text: "`Some(5)` needs a type annotation"
    why: "`y` has one, `Option<i8>`. The error is E0277, about adding, not E0282."
explain: "Get the value out first, with `unwrap_or`, `?` or a `match`, and say what happens when there is none."
```

```quiz
id: eager-fallback
question: "`opt.unwrap_or(load_default())`: when does `load_default()` run?"
options:
  - text: "Every time, before `unwrap_or` is called, even when `opt` is `Some`"
    correct: true
  - text: "Only when `opt` is `None`"
    why: "That is `unwrap_or_else(load_default)`, which takes the function and calls it only for a `None`."
  - text: "Never; `unwrap_or` only takes plain values"
    why: "It takes any value of type `T`, including one returned by a call. The call simply happens first."
explain: "Arguments are evaluated before the call. Pass a function or closure to `unwrap_or_else` to put the work off."
```

```quiz
id: map-or-and-then
question: "`parse_port(s: &str) -> Option<u16>` returns `None` for text that is not a port. `arg` is an `Option<&str>`. Which gives an `Option<u16>`?"
options:
  - text: "`arg.and_then(parse_port)`"
    correct: true
  - text: "`arg.map(parse_port)`"
    why: "`map` wraps the function's `Option<u16>` in another `Some`, an `Option<Option<u16>>`, E0308 where an `Option<u16>` is expected."
  - text: "`arg.filter(parse_port)`"
    why: "`filter` wants a function returning `bool`, and keeps or drops the `&str` itself."
explain: "Use `map` when the function returns a plain value, and `and_then` when it returns an `Option`."
```

```quiz
id: take-field
question: "In a method with `&mut self`, how do you move the `String` out of `self.name: Option<String>`?"
options:
  - text: "`self.name.take()`, which returns the value and leaves `None` in the field"
    correct: true
  - text: "`self.name`, since `&mut self` allows changes"
    why: "E0507: a `&mut` borrow may change the field but not leave it empty. `take` puts a `None` in its place."
  - text: "`self.name.as_ref()`"
    why: "That borrows the `String`, as an `Option<&String>`. It does not move it out."
explain: "`take` swaps in `None`; `replace(new)` swaps in a new value. Either way the field stays valid."
```

```quiz
id: question-none
question: "`fn f(v: &mut Vec<i32>) -> Option<i32> { let a = v.pop()?; let b = v.pop()?; Some(a * b) }`. What does `f` do with `vec![4]`?"
options:
  - text: "Returns `None` and leaves the vector empty"
    correct: true
  - text: "Returns `None` and leaves `[4]`"
    why: "The first `pop` took the 4 out before the second `pop` returned `None`. `?` returns early; it does not undo."
  - text: "Panics, because the second `pop` is `None`"
    why: "`?` turns a `None` into an early `return None`; only `unwrap` and `expect` panic."
explain: "`?` gives the value inside a `Some`, or returns `None` from the function at once."
```

```quiz
id: an-optional-reference-is-free
question: "`Option<i32>` is 8 bytes and `Option<&i32>` is 8 bytes. What is the difference between those two eights?"
options:
  - text: "The first is a 4-byte number plus a tag, padded — the second is just the pointer, because a reference is never null, so the all-zero pointer can stand for `None`"
    correct: true
  - text: "Nothing: both are a value and a tag, and the pointer happens to be 4 bytes here"
    correct: false
  - text: "The reference one is larger in a debug build and the same in release"
    correct: false
  - text: "The first stores its tag beside the value and the second stores its tag in a separate allocation"
    correct: false
explain: "That is why an optional reference costs no more than a nullable pointer in C, with the difference that every use has to answer the `None` case before it can touch the value."
```

```command
id: explain-e0507
question: Ask the compiler to explain E0507, the error for moving a value out from behind a reference.
accept: [rustc --explain E0507]
pattern: '^rustc --explain E0507$'
placeholder: rustc …
```

## Practice

```task
id: no-more-minus-one
title: No more minus one
goal: |
  `~/lab/variants/position` has a `position` function that returns the index of a word, or `-1` when the word is missing, and `main` prints `1` and `-1`. Make `position` return an `Option<usize>` instead, `Some` with the index or `None`, so that the program prints `Some(1)` and `None`, and no `-1` is left in the file.
hints:
  - "Change the return type to `Option<usize>`. `i` from `enumerate` is already a `usize`, so the `as i32` goes."
  - "Wrap the found index, `return Some(i);`, and end the function with `None` instead of `-1`."
  - "`main` prints with `{:?}`, which shows `Some(1)` and `None` without any change there."
folder: /home/learner/lab/variants/position
setup: |
  @include shared/option.sh
checks:
  - name: cargo run prints Some(1) and None
    run: sy-run /home/learner/lab/variants/position
    expect: |
      Some(1)
      None
  - name: no -1 is left
    run: grep -c -- '-1' /home/learner/lab/variants/position/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/position
    expect: ok
solution: |
  cd /home/learner/lab/variants/position
  cat > src/main.rs <<'RS'
  fn position(words: &[&str], target: &str) -> Option<usize> {
      for (i, word) in words.iter().enumerate() {
          if *word == target {
              return Some(i);
          }
      }
      None
  }

  fn main() {
      let words = ["red", "green", "blue"];
      println!("{:?}", position(&words, "green"));
      println!("{:?}", position(&words, "pink"));
  }
  RS
  cargo build
```

```task
id: profile-defaults
title: Defaults for a profile
goal: |
  `~/lab/variants/profile` has a `Profile` whose `name` and `port` may be missing. It does not build (E0507), and once it does, it panics on the profile with no port. Fix `display_name` by borrowing the name instead of moving it, without cloning it, and give `port` a fallback of 8080 instead of `unwrap()`, so that the program prints `ADA on 9000` and `ANONYMOUS on 8080`.
hints:
  - "`display_name` has `&self`, and `map` takes `self.name` by value. E0507's help names the method that turns `&Option<String>` into `Option<&String>`."
  - "`self.name.as_ref().map(|n| n.to_uppercase())` reads the name through a reference; `to_uppercase` builds a new `String`."
  - "`unwrap_or(8080)` gives the port, or 8080 for a `None`."
folder: /home/learner/lab/variants/profile
setup: |
  @include shared/option.sh
checks:
  - name: cargo run prints both profiles
    run: sy-run /home/learner/lab/variants/profile
    expect: |
      ADA on 9000
      ANONYMOUS on 8080
  - name: no unwrap() is left
    run: grep -c 'unwrap()' /home/learner/lab/variants/profile/src/main.rs
    expect: "0"
  - name: the name is borrowed, not cloned
    run: grep -c 'clone' /home/learner/lab/variants/profile/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/profile
    expect: ok
solution: |
  cd /home/learner/lab/variants/profile
  cat > src/main.rs <<'RS'
  struct Profile {
      name: Option<String>,
      port: Option<u16>,
  }

  impl Profile {
      fn display_name(&self) -> String {
          self.name
              .as_ref()
              .map(|n| n.to_uppercase())
              .unwrap_or(String::from("ANONYMOUS"))
      }

      fn port(&self) -> u16 {
          self.port.unwrap_or(8080)
      }
  }

  fn main() {
      let full = Profile {
          name: Some(String::from("ada")),
          port: Some(9000),
      };
      let blank = Profile {
          name: None,
          port: None,
      };
      for p in [&full, &blank] {
          println!("{} on {}", p.display_name(), p.port());
      }
  }
  RS
  cargo build
```

```task
id: initials-with-question-mark
title: Initials with ?
goal: |
  `~/lab/variants/initials` builds a person's initials, the first letters of their first and last words, and already returns an `Option<String>`. Its four `unwrap()` calls panic on the empty name. Replace each `unwrap()` with `?`, so that `initials` returns `None` for a name with no words, and the program prints all five lines.
hints:
  - "`split_whitespace().next()` is `None` when the text has no words, which is the case for `\"\"` and `\"   \"`."
  - "`?` on an `Option` inside a function that returns `Option` gives the value, or returns `None` at once."
  - "Only the four `.unwrap()` calls change; each becomes `?`."
folder: /home/learner/lab/variants/initials
setup: |
  @include shared/option.sh
checks:
  - name: cargo run prints all five names
    run: sy-run /home/learner/lab/variants/initials
    expect: |
      "Ada Lovelace" -> Some("AL")
      "Grace Brewster Hopper" -> Some("GH")
      "Cher" -> Some("CC")
      "" -> None
      "   " -> None
  - name: no unwrap is left
    run: grep -c 'unwrap' /home/learner/lab/variants/initials/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/initials
    expect: ok
solution: |
  cd /home/learner/lab/variants/initials
  sed -i 's/\.unwrap()/?/' src/main.rs
  cargo build
```
