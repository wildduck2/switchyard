---
id: advanced-functions-and-closures
title: "Advanced functions and closures"
summary: "Every function has a type of its own, named after it and zero bytes in size, and a `fn` pointer is the one type many functions share. This lesson reads E0308 for two function items, prints the types of items, pointers, closures and constructors, and builds a table of `fn` pointers from functions, methods, closures and a generic function, down to the E0308 for a method whose signature doesn't fit. It calls a pointer stored in a field, which E0599 refuses without parentheses, and sees why comparing two pointers gets a warning. And it returns closures: not as `fn` when they capture, as `impl FnMut` when they change what they hold, and with `use<>` when they mustn't borrow what made them, as Rust 2024's capture rules otherwise assume."
minutes: 50
objectives:
  - "Tell a function item type from a `fn` pointer type, and say where an item coerces to a pointer"
  - "Build tables and fields of `fn` pointers from functions, methods and closures, and call a pointer stored in a field"
  - "Say why comparing `fn` pointers is unreliable"
  - "Return closures as `impl FnMut`, and control what an `impl Fn` return type captures with `use<..>`"
sources:
  - title: The Rust Programming Language, 20.4 Advanced Functions and Closures
    url: https://doc.rust-lang.org/book/ch20-04-advanced-functions-and-closures.html
  - title: The Rust Reference, Function item types
    url: https://doc.rust-lang.org/reference/types/function-item.html
  - title: The Rust Reference, Function pointer types
    url: https://doc.rust-lang.org/reference/types/function-pointer.html
  - title: The Rust Reference, Impl trait type, Capturing
    url: https://doc.rust-lang.org/reference/types/impl-trait.html#capturing
  - title: The standard library, fn
    url: https://doc.rust-lang.org/std/primitive.fn.html
  - title: The standard library, type_name_of_val
    url: https://doc.rust-lang.org/std/any/fn.type_name_of_val.html
  - title: The standard library, type_name
    url: https://doc.rust-lang.org/std/any/fn.type_name.html
  - title: The standard library, ptr::fn_addr_eq
    url: https://doc.rust-lang.org/std/ptr/fn.fn_addr_eq.html
  - title: Rust error codes, E0308
    url: https://doc.rust-lang.org/error_codes/E0308.html
  - title: Rust error codes, E0599
    url: https://doc.rust-lang.org/error_codes/E0599.html
  - title: Rust error codes, E0506
    url: https://doc.rust-lang.org/error_codes/E0506.html
  - title: Rust error codes, E0700
    url: https://doc.rust-lang.org/error_codes/E0700.html
resources:
  - title: The Rust Edition Guide, RPIT lifetime capture rules
    url: https://doc.rust-lang.org/edition-guide/rust-2024/rpit-lifetime-capture.html
    kind: guide
    note: "What Rust 2024 changed: \"all in-scope generic parameters, including lifetime parameters, are implicitly captured when the use<..> bound is not present.\" With the older tricks for capturing a lifetime, the `Captures` trait and `+ '_`, and how `use<..>` replaces them."
---

## Every function has its own type

[[closures-and-iterators]] passed functions where closures go, and measured `add_one` at 0 bytes and a `fn(i32) -> i32` pointer to it at 8. The two are different types. The Reference: "When referred to, a function item, or the constructor of a tuple-like struct or enum variant, yields a zero-sized value of its function item type." A new package:

```console runnable
$ cargo new fnitems
    Creating binary (application) `fnitems` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

Two functions with one signature, and a variable that holds one, then the other:

```console runnable
$ cat src/main.rs
fn add(a: i32, b: i32) -> i32 {
    a + b
}

fn sub(a: i32, b: i32) -> i32 {
    a - b
}

fn main() {
    let mut op = add;
    println!("{}", op(5, 3));
    op = sub;
    println!("{}", op(5, 3));
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:12:10
   |
10 |     let mut op = add;
   |                  --- expected due to this value
11 |     println!("{}", op(5, 3));
12 |     op = sub;
   |          ^^^ expected fn item, found a different fn item
   |
   = note: expected fn item `fn(_, _) -> _ {add}`
              found fn item `fn(_, _) -> _ {sub}`
   = note: different fn items have unique types, even if their signatures are the same
   = help: consider casting both fn items to fn pointers using `as fn(i32, i32) -> i32`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `fnitems` (bin "fnitems") due to 1 previous error
```

- `let mut op = add;` gives `op` the type of `add`, its function item type. The label at `add` says so: `expected due to this value`.
- `op = sub;` is E0308, `expected fn item, found a different fn item`.
- The first `note:` prints both types, `fn(_, _) -> _ {add}` and `fn(_, _) -> _ {sub}`: a signature, then the function's name in braces. The Reference: "There is no syntax that directly refers to a function item type, but the compiler will display the type as something like fn(u32) -> i32 {fn_name} in error messages." Here the note writes the parameter and return types as `_`, and the names in braces are what differ.
- The second: `different fn items have unique types, even if their signatures are the same`. The Reference: "the item types of different functions - different items, or the same item with different generics - are distinct, and mixing them will create a type error".
- The `help:` casts both to a function pointer type, `as fn(i32, i32) -> i32`.

An annotation does the same without casts:

```console runnable
$ sed -n '9,14p' src/main.rs
fn main() {
    let mut op: fn(i32, i32) -> i32 = add;
    println!("{}", op(5, 3));
    op = sub;
    println!("{}", op(5, 3));
}
$ cargo run -q
8
2
```

- `sed -n '9,14p'` shows the new `main`: `op` is declared a `fn(i32, i32) -> i32`, and `add` coerces to it.
- `op = sub;` coerces `sub` the same way, so both assignments fit: `8`, then `2`.
- The Reference: "A function pointer type, written using the fn keyword, refers to a function whose identity is not necessarily known at compile-time." A pointer holds the function's address, and `op` can hold either.

### Names and sizes

`std::any::type_name_of_val`, which [[common-concepts]] used on literals, prints a value's type. With `size_of_val`, on items, pointers, closures and a constructor:

```console runnable
$ cat src/main.rs
use std::any::type_name_of_val;
use std::mem::size_of_val;

fn add(a: i32, b: i32) -> i32 {
    a + b
}

fn sub(a: i32, b: i32) -> i32 {
    a - b
}

fn show<T>(label: &str, value: &T) {
    println!(
        "{label:<9} {:<50} {} bytes",
        type_name_of_val(value),
        size_of_val(value)
    );
}

fn main() {
    let n = 10;
    let item = add;
    let pointer: fn(i32, i32) -> i32 = add;
    let picked = if n > 5 { add } else { sub };
    let closure = |a: i32, b: i32| a * b;
    let capturing = move |a: i32| a + n;
    show("item", &item);
    show("pointer", &pointer);
    show("picked", &picked);
    show("closure", &closure);
    show("capturing", &capturing);
    show("&add", &&add);
    show("Some", &Some::<i32>);
    show("optional", &Some(pointer));
}
$ cargo run -q
item      fnitems::add                                       0 bytes
pointer   fn(i32, i32) -> i32                                8 bytes
picked    fn(i32, i32) -> i32                                8 bytes
closure   fnitems::main::{{closure}}                         0 bytes
capturing fnitems::main::{{closure}}                         4 bytes
&add      &fnitems::add                                      8 bytes
Some      core::option::Option<i32>::Some::{{constructor}}   0 bytes
optional  core::option::Option<fn(i32, i32) -> i32>          8 bytes
```

- `show` prints a label, the type's name and the size. `{label:<9}` and `{:<50}` pad them into columns.
- `item`: `fnitems::add`, 0 bytes. A function item's type is named after the function, the crate's `add`. The standard library: "The value is zero-sized because the type already identifies the function."
- `pointer`: `fn(i32, i32) -> i32`, 8 bytes, an address.
- `picked` wasn't annotated, and it's a pointer too. `if n > 5 { add } else { sub }` has two arms of two function item types with one signature. The Reference: the coercion to a pointer "is triggered not only when a function item is used when a function pointer is directly expected, but also when different function item types with the same signature meet in different arms of the same if or match". An assignment isn't one of those places, which is why `op = sub` failed.
- `closure`: `fnitems::main::{{closure}}`, 0 bytes. A closure that captures nothing has, like a function item, a type that's all identity. `capturing` has the same printed name, and 4 bytes: the `i32` it moved in, `n`. They're two types with one name. The standard library: "The returned string must not be considered to be a unique identifier of a type as multiple types may map to the same type name."
- `&add`: `&fnitems::add`, 8 bytes, a reference to the zero-sized item, not a function pointer. The standard library: "&bar is basically never what you want when bar is a function."
- `Some`: `core::option::Option<i32>::Some::{{constructor}}`, 0 bytes. A tuple variant's constructor is a function item too, and `::<i32>` picks the variant's type parameter. [[modules-and-crates]] passed `Some` to `map` as a function.
- `optional`: an `Option<fn(i32, i32) -> i32>` takes the 8 bytes of the pointer alone. The standard library: "Like references, function pointers are, among other things, assumed to not be null". So `None` can be the address 0, and needs no space of its own.

These names are for reading, not for a program to depend on. `type_name_of_val` is "intended for diagnostic use and the exact output is not guaranteed."

### A generic function, three times

`size_of` is generic over the type it measures, and it's in the prelude. Named with a type argument and without `()`, it's a function item, one for each type:

```console runnable
$ cat src/main.rs
fn main() {
    let sizes: [(&str, fn() -> usize); 3] = [
        ("u8", size_of::<u8>),
        ("u32", size_of::<u32>),
        ("String", size_of::<String>),
    ];
    for (name, size) in sizes {
        println!("{name}: {} bytes", size());
    }
}
$ cargo run -q
u8: 1 bytes
u32: 4 bytes
String: 24 bytes
```

- `size_of::<u8>`, `size_of::<u32>` and `size_of::<String>` are three function items of three types, "the same item with different generics". The annotation, `[(&str, fn() -> usize); 3]`, coerces each to the one pointer type, so they fit in one array.
- `size()` calls each: `1`, `4` and `24` bytes.

## Tables of functions

A pointer type gives a name to any function with its signature, so a table can hold many. Function pointers can be the value of a `const`. Four kinds of function in one:

```console runnable
$ cat src/main.rs
fn add(a: i64, b: i64) -> i64 {
    a + b
}

const OPS: [(&str, fn(i64, i64) -> i64); 4] = [
    ("add", add),
    ("sub", |a, b| a - b),
    ("max", i64::max),
    ("rem", i64::rem_euclid),
];

fn find(name: &str) -> Option<fn(i64, i64) -> i64> {
    OPS.iter().find(|(op, _)| *op == name).map(|(_, f)| *f)
}

fn main() {
    for (name, f) in OPS {
        println!("{name} -7 3 = {}", f(-7, 3));
    }
    println!("{:?}", find("max").map(|f| f(2, 9)));
    println!("{:?}", find("div").map(|f| f(2, 9)));
}
$ cargo run -q
add -7 3 = -4
sub -7 3 = -10
max -7 3 = 3
rem -7 3 = 2
Some(9)
None
```

- `OPS` is an array of pairs, a name and a `fn(i64, i64) -> i64`.
- `("add", add)` is a function of the crate. `("sub", |a, b| a - b)` is a closure that captures nothing, and its parameters get their types from the pointer type.
- `i64::max` is the `max` method of the `Ord` trait, implemented for `i64`, named as a function: its receiver becomes the first parameter, as in the disambiguation lesson's fully qualified calls. `i64::rem_euclid` is a method of `i64`'s own.
- `for (name, f) in OPS` takes each pair, and `f(-7, 3)` calls through the pointer: `-4`, `-10`, `3`, and `2`. `rem_euclid` gives the Euclidean remainder, which is never negative, where `-7 % 3` is `-1`.
- `find` looks a name up and copies the pointer out of the table, `*f`, into an `Option<fn(i64, i64) -> i64>`. `Some(9)` is `max` of 2 and 9, and there's no `div`: `None`.

A method has to have the signature exactly:

```console runnable
$ sed -n '5,10p' src/main.rs
const OPS: [(&str, fn(i64, i64) -> i64); 4] = [
    ("add", add),
    ("sub", |a, b| a - b),
    ("max", i64::max),
    ("pow", i64::pow),
];
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:9:13
  |
9 |     ("pow", i64::pow),
  |             ^^^^^^^^ expected fn pointer, found fn item
  |
  = note: expected fn pointer `fn(_, i64) -> _`
                found fn item `fn(_, u32) -> _ {core::num::<impl i64>::pow}`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `fnitems` (bin "fnitems") due to 1 previous error
```

- `sed -i` replaced the `rem` line with `("pow", i64::pow)`.
- E0308, `expected fn pointer, found fn item`. The `note:` shows the two signatures with the parts that match written `_`: `fn(_, i64) -> _` was expected, and `i64::pow` is `fn(_, u32) -> _`, since its exponent is a `u32`.
- The braces hold the function's name, `core::num::<impl i64>::pow`: the `pow` of an `impl i64` block in the `core::num` module. A closure that converts the exponent could stand in for it, and the practice does that.

## A function in a field

A struct can hold a function pointer in a field. A statistic, with its name and the function that computes it:

```console runnable
$ cat src/main.rs
struct Stat {
    name: &'static str,
    compute: fn(&[f64]) -> f64,
}

fn mean(data: &[f64]) -> f64 {
    data.iter().sum::<f64>() / data.len() as f64
}

const STATS: [Stat; 3] = [
    Stat {
        name: "sum",
        compute: |data| data.iter().sum(),
    },
    Stat {
        name: "mean",
        compute: mean,
    },
    Stat {
        name: "max",
        compute: |data| data.iter().copied().fold(f64::MIN, f64::max),
    },
];

fn main() {
    let data = [2.0, 7.5, 4.0];
    for stat in &STATS {
        println!("{}: {}", stat.name, stat.compute(&data));
    }
}
$ cargo build -q
error[E0599]: no method named `compute` found for reference `&Stat` in the current scope
  --> src/main.rs:28:44
   |
28 |         println!("{}: {}", stat.name, stat.compute(&data));
   |                                            ^^^^^^^ field, not a method
   |
help: to call the function pointer stored in `compute`, surround the field access with parentheses
   |
28 |         println!("{}: {}", stat.name, (stat.compute)(&data));
   |                                       +            +

For more information about this error, try `rustc --explain E0599`.
error: could not compile `fnitems` (bin "fnitems") due to 1 previous error
```

- `compute: fn(&[f64]) -> f64` is a field. `STATS` fills three: a closure that sums, the function `mean`, and a closure that folds with `f64::max`, a method passed as `fold`'s function: start from the smallest `f64`, and keep the larger of it and each value.
- `stat.compute(&data)` is E0599, "This error occurs when a method is used on a type which doesn’t implement it". `no method named `compute` found for reference `&Stat``, and the label says what `compute` is: `field, not a method`. Method-call syntax only looks for methods.
- The `help:` gives the fix: `to call the function pointer stored in `compute`, surround the field access with parentheses`. The `+` marks show where the two go.

With them:

```console runnable
$ grep -n "compute)" src/main.rs
28:        println!("{}: {}", stat.name, (stat.compute)(&data));
$ cargo run -q
sum: 13.5
mean: 4.5
max: 7.5
```

- `(stat.compute)(&data)` reads the field, then calls what it holds.
- `sum: 13.5`, `mean: 4.5`, 13.5 over 3 values, and `max: 7.5`.

## Comparing function pointers

`fn` pointers implement `PartialEq`, so `==` compiles. Whether it means anything:

```console runnable
$ cat src/main.rs
fn add(a: i32, b: i32) -> i32 {
    a + b
}

fn main() {
    let op: fn(i32, i32) -> i32 = add;
    println!("{}", op == add as fn(i32, i32) -> i32);
}
$ cargo run -q
warning: function pointer comparisons do not produce meaningful results since their addresses are not guaranteed to be unique
 --> src/main.rs:7:20
  |
7 |     println!("{}", op == add as fn(i32, i32) -> i32);
  |                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: the address of the same function can vary between different codegen units
  = note: furthermore, different functions could have the same address after being merged together
  = note: for more information visit <https://doc.rust-lang.org/nightly/core/ptr/fn.fn_addr_eq.html>
  = note: `#[warn(unpredictable_function_pointer_comparisons)]` on by default
help: refactor your code, or use `std::ptr::fn_addr_eq` to suppress the lint
  |
7 -     println!("{}", op == add as fn(i32, i32) -> i32);
7 +     println!("{}", std::ptr::fn_addr_eq(op, add as fn(i32, i32) -> i32));
  |

true
```

- `add as fn(i32, i32) -> i32` makes a pointer of `add`, to compare with `op`.
- The warning: `function pointer comparisons do not produce meaningful results since their addresses are not guaranteed to be unique`. The first two `note:`s give the reasons: `the address of the same function can vary between different codegen units`, the pieces a crate is compiled in, and `different functions could have the same address after being merged together`. The lint is `unpredictable_function_pointer_comparisons`, on by default.
- The program prints `true`, this time. The standard library: "comparing function pointers is unreliable: pointers to the same function can compare inequal (because functions are duplicated in multiple codegen units), and pointers to different functions can compare equal (since identical functions can be deduplicated within a codegen unit)."
- The `help:` offers `std::ptr::fn_addr_eq`, the same comparison, written so that the reader knows. Its documentation: "This is the same as f == g, but using this function makes clear that the potentially surprising semantics of function pointer comparison are involved."

To tell which function a table entry holds, compare what the table pairs it with, as `find` compared names.

## Returning closures

[[closures-and-iterators]] returned closures as `impl Fn` and as `Box<dyn Fn>`. The Book gives the reason not to return a `fn` pointer: "you’re not allowed to use the function pointer fn as a return type if the closure captures any values from its scope". A new package, and a function that tries:

```console runnable
$ cargo new returning
    Creating binary (application) `returning` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
fn adder(n: i32) -> fn(i32) -> i32 {
    move |x| x + n
}

fn main() {
    let add_five = adder(5);
    println!("{}", add_five(1));
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:2:5
  |
1 | fn adder(n: i32) -> fn(i32) -> i32 {
  |                     -------------- expected `fn(i32) -> i32` because of return type
2 |     move |x| x + n
  |     ^^^^^^^^^^^^^^ expected fn pointer, found closure
  |
  = note: expected fn pointer `fn(i32) -> i32`
                found closure `{closure@src/main.rs:2:5: 2:13}`
note: closures can only be coerced to `fn` types if they do not capture any variables
 --> src/main.rs:2:18
  |
2 |     move |x| x + n
  |                  ^ `n` captured here
help: change the return type to return a type-erased closure instead
  |
1 - fn adder(n: i32) -> fn(i32) -> i32 {
1 + fn adder(n: i32) -> impl Fn(i32) -> i32 {
  |

For more information about this error, try `rustc --explain E0308`.
error: could not compile `returning` (bin "returning") due to 1 previous error
```

- `adder` returns a closure that captures `n`, as a `fn(i32) -> i32`.
- E0308, `expected fn pointer, found closure`, and the label at the return type: `expected `fn(i32) -> i32` because of return type`. The closure's type is `{closure@src/main.rs:2:5: 2:13}`, named after where it's written.
- The `note:` points at `n`: `closures can only be coerced to `fn` types if they do not capture any variables`. A pointer is an address of code, with no room for `n`'s value.
- The `help:` is `impl Fn(i32) -> i32`, which it calls a `type-erased closure`: the caller knows the trait, not the type.

### A closure that changes what it holds

A returned closure owns what it captured with `move`, and can change it on each call. Then it's `FnMut`, not `Fn`:

```console runnable
$ cat src/main.rs
fn numbered() -> impl FnMut(&str) -> String {
    let mut count = 0;
    move |line| {
        count += 1;
        format!("{count}. {line}")
    }
}

fn main() {
    let mut number = numbered();
    for line in ["fn", "impl", "dyn"] {
        println!("{}", number(line));
    }
    let mut again = numbered();
    println!("{}", again("again"));
}
$ cargo run -q
1. fn
2. impl
3. dyn
1. again
```

- `numbered` returns `impl FnMut(&str) -> String`. `count` is a local variable of `numbered`, and the closure takes it with `move`, so it outlives the call.
- `count += 1` changes it, so the closure implements `FnMut` and `FnOnce`, not `Fn`, and the caller's variable must be `mut`: calling an `FnMut` borrows it mutably, as [[closures-and-iterators]] showed with E0596.
- `1. fn`, `2. impl`, `3. dyn`: the same `count`, one more each call. `numbered()` again makes another closure, with a `count` of its own: `1. again`.

### What `impl Fn` captures

A method that returns a closure, and a closure that holds only numbers:

```console runnable
$ cat src/main.rs
struct Limits {
    min: usize,
    max: usize,
}

impl Limits {
    fn checker(&self) -> impl Fn(&str) -> bool {
        let (min, max) = (self.min, self.max);
        move |word| (min..=max).contains(&word.chars().count())
    }
}

fn main() {
    let mut limits = Limits { min: 2, max: 4 };
    let short = limits.checker();
    limits.max = 10;
    let long = limits.checker();
    for word in ["a", "café", "ferris"] {
        println!("{word}: {} {}", short(word), long(word));
    }
}
$ cargo build -q
error[E0506]: cannot assign to `limits.max` because it is borrowed
  --> src/main.rs:16:5
   |
15 |     let short = limits.checker();
   |                 ------ `limits.max` is borrowed here
16 |     limits.max = 10;
   |     ^^^^^^^^^^^^^^^ `limits.max` is assigned to here but it was already borrowed
...
19 |         println!("{word}: {} {}", short(word), long(word));
   |                                   ----- borrow later used here
   |
note: this call may capture more lifetimes than intended, because Rust 2024 has adjusted the `impl Trait` lifetime capture rules
  --> src/main.rs:15:17
   |
15 |     let short = limits.checker();
   |                 ^^^^^^^^^^^^^^^^
help: use the precise capturing `use<...>` syntax to make the captures explicit
   |
 7 |     fn checker(&self) -> impl Fn(&str) -> bool + use<> {
   |                                                +++++++

For more information about this error, try `rustc --explain E0506`.
error: could not compile `returning` (bin "returning") due to 1 previous error
```

- `Limits::checker` copies `min` and `max` out of `self`, and the closure captures the copies with `move`, not `self`. It checks that a word's length in characters is in `min..=max`.
- `main` makes `short` with a maximum of 4, raises the maximum to 10, and makes `long`.
- E0506, "An attempt was made to assign to a borrowed value." `cannot assign to `limits.max` because it is borrowed`. The labels: `limits.max` is borrowed at `limits.checker()`, assigned at `limits.max = 10`, and the borrow is used later, at `short(word)`.
- The `note:` says why a closure that holds two `usize`s counts as a borrow: `this call may capture more lifetimes than intended, because Rust 2024 has adjusted the `impl Trait` lifetime capture rules`.
- The Reference: "Return-position impl Trait abstract types automatically capture all in-scope generic parameters, including generic type, const, and lifetime parameters (including higher-ranked ones)." The lifetime of `&self` is one of them. The returned type may use it, so the caller has to treat `short` as a borrow of `limits`, whatever the closure holds.
- The `help:` is the `use<...>` syntax, with nothing between the brackets.

With `use<>`:

```console runnable
$ grep -n 'use<>' src/main.rs
7:    fn checker(&self) -> impl Fn(&str) -> bool + use<> {
$ cargo run -q
a: false false
café: true true
ferris: false true
```

- `+ use<>` lists what the return type captures: nothing. The Reference: "If present, only the generic parameters listed in the use<..> bound will be captured."
- `short` doesn't borrow `limits` any more, so `main` compiles. `a: false false`: 1 character is too short for both. `café: true true`: 4 characters, though 5 bytes. `ferris: false true`: 6 is too long for `short`, which kept the maximum of 4.
- The Edition Guide: "In Rust 1.82, we added use<..> bounds that allow specifying explicitly which generic parameters to capture."

`use<>` is a claim rustc checks. A closure that does borrow `self`:

```console runnable
$ sed -n '14,16p' src/main.rs
    fn too_long(&self) -> impl Fn(&str) -> bool + use<> {
        move |word| word.chars().count() > self.max
    }
$ cargo build -q
error[E0700]: hidden type for `impl for<'a> Fn(&'a str) -> bool` captures lifetime that does not appear in bounds
  --> src/main.rs:15:9
   |
14 |     fn too_long(&self) -> impl Fn(&str) -> bool + use<> {
   |                 -----     ----------------------------- opaque type defined here
   |                 |
   |                 hidden type `{closure@src/main.rs:15:9: 15:20}` captures the anonymous lifetime defined here
15 |         move |word| word.chars().count() > self.max
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
help: add `'_` to the `use<...>` bound to explicitly capture it
   |
14 |     fn too_long(&self) -> impl Fn(&str) -> bool + use<'_> {
   |                                                       ++

For more information about this error, try `rustc --explain E0700`.
error: could not compile `returning` (bin "returning") due to 1 previous error
```

- `sed -n '14,16p'` shows `too_long`, added in a second `impl Limits` block: its closure reads `self.max`, so it holds `self`, a reference.
- E0700, "The `impl Trait` return type captures lifetime parameters that do not appear within the `impl Trait` itself." The message: `hidden type for `impl for<'a> Fn(&'a str) -> bool` captures lifetime that does not appear in bounds`. The hidden type is the closure, which `captures the anonymous lifetime` of `&self`.
- `impl for<'a> Fn(&'a str) -> bool` is `impl Fn(&str) -> bool` written out: the closure takes a `&str` of any lifetime `'a`, picked at each call. That lifetime belongs to each call, not to `too_long`, and `use<>` didn't need to list it.
- The `help:` adds `'_`, the lifetime of `&self`, to the list: `use<'_>`. With no `use<..>` at all, Rust 2024 captures it anyway, as `checker` did before `use<>`.

## Check yourself

```quiz
id: item-types
question: "`let mut op = add;` then `op = sub;`, where `add` and `sub` are both `fn(i32, i32) -> i32`. What happens?"
options:
  - text: "E0308: each function has its own function item type"
    correct: true
  - text: "It compiles: both have the same signature"
    why: "The signature is the same, the type isn't: `different fn items have unique types, even if their signatures are the same`."
  - text: "It compiles, and `op` becomes a `fn` pointer at the second assignment"
    why: "`op`'s type was fixed by its first value, `add`. An assignment isn't one of the places where an item coerces, unless the variable's type is already a pointer."
explain: "The help casts both with `as fn(i32, i32) -> i32`, and `let mut op: fn(i32, i32) -> i32 = add;` does the same."
```

```quiz
id: zero-sized
question: "Which of these is 0 bytes?"
options:
  - text: "`add`, a function item"
    correct: true
  - text: "`add as fn(i32, i32) -> i32`"
    why: "A function pointer holds an address: 8 bytes here."
  - text: "`&add`"
    why: "A reference to the zero-sized item is still a reference: 8 bytes, and not a function pointer."
explain: "\"The value is zero-sized because the type already identifies the function.\" A closure that captures nothing was 0 bytes too."
```

```quiz
id: if-coercion
question: "`let picked = if n > 5 { add } else { sub };`. What is `picked`'s type?"
options:
  - text: "`fn(i32, i32) -> i32`, a function pointer"
    correct: true
  - text: "The function item type of `add`"
    why: "The two arms have two item types. When items with one signature meet in the arms of an `if` or `match`, they coerce to the pointer type."
  - text: "None: it's E0308, `if` and `else` have incompatible types"
    why: "That was two closures that capture, in [[closures-and-iterators]]. Function items with one signature coerce, and `picked` printed `fn(i32, i32) -> i32`."
explain: "The Reference lists both places: where a pointer is expected, and where items \"meet in different arms of the same if or match\"."
```

```quiz
id: generic-items
question: "Do `size_of::<u8>` and `size_of::<u32>` have the same type?"
options:
  - text: "No: one generic function gives one item type for each type argument"
    correct: true
  - text: "Yes: they're the same function"
    why: "\"the same item with different generics\" gives distinct types. An array of them needed the annotation `fn() -> usize`."
  - text: "Yes: both are `fn() -> usize`"
    why: "That's the pointer type they coerce to. Each one's own type names the function and its type argument."
explain: "Coerced to `fn() -> usize`, the three fitted in one array, and printed 1, 4 and 24."
```

```quiz
id: pow-signature
question: "`const OPS: [(&str, fn(i64, i64) -> i64); 4]` with `(\"pow\", i64::pow)` in it. What does rustc say?"
options:
  - text: "E0308: `i64::pow` takes its exponent as a `u32`"
    correct: true
  - text: "Nothing: `u32` converts to `i64`"
    why: "A function item coerces only to a pointer with its exact signature. The note showed `fn(_, i64) -> _` against `fn(_, u32) -> _`."
  - text: "E0599: `pow` is a method, not a function"
    why: "A method named by its path is a function: `i64::max` and `i64::rem_euclid` fitted in the table."
explain: "A closure that converts the exponent can fit, since its parameters take their types from the pointer type."
```

```quiz
id: field-call
question: "`stat.compute` is a field of type `fn(&[f64]) -> f64`. How do you call it?"
options:
  - text: "`(stat.compute)(&data)`"
    correct: true
  - text: "`stat.compute(&data)`"
    why: "That's method-call syntax, and `Stat` has no method `compute`: E0599, `field, not a method`."
  - text: "`stat::compute(&data)`"
    why: "`::` is for paths, such as a module's items or a type's associated functions. `stat` is a variable, and `compute` a field of it."
explain: "The help said it: `to call the function pointer stored in `compute`, surround the field access with parentheses`."
```

```quiz
id: pointer-equality
question: "`op == add as fn(i32, i32) -> i32` printed `true`. What can you rely on?"
options:
  - text: "Nothing: the same function can have two addresses, and two functions one"
    correct: true
  - text: "That `op` points to `add`"
    why: "Two functions with identical code can be merged into one address, so `true` doesn't prove which function it is."
  - text: "That `false` would mean `op` isn't `add`"
    why: "A function can be duplicated across codegen units, so the same function can compare unequal."
explain: "The lint is `unpredictable_function_pointer_comparisons`. Compare something stored with the pointer, such as a name."
```

```quiz
id: return-fn-pointer
question: "Why can't `fn adder(n: i32) -> fn(i32) -> i32` return `move |x| x + n`?"
options:
  - text: "The closure captures `n`, and a `fn` pointer has no room for it"
    correct: true
  - text: "`fn` pointers can't be returned from functions"
    why: "They can: `find` returned an `Option<fn(i64, i64) -> i64>`. A closure that captures nothing would coerce."
  - text: "`move` closures can't be coerced to anything"
    why: "It's the capture, not `move`: `closures can only be coerced to `fn` types if they do not capture any variables`."
explain: "The help changed the return type to `impl Fn(i32) -> i32`."
```

```quiz
id: capture-rules
question: "`fn checker(&self) -> impl Fn(&str) -> bool` returns a closure that holds two copied `usize`s. Why is `limits.max = 10` refused while it's in use?"
options:
  - text: "In Rust 2024 the return type captures the lifetime of `&self`, so the result counts as a borrow"
    correct: true
  - text: "The closure borrows `self`"
    why: "It moved in two copies, `min` and `max`. The borrow comes from the signature, which captures every lifetime in scope."
  - text: "`impl Fn` always borrows its arguments"
    why: "With `+ use<>`, the same method's result borrowed nothing, and `main` compiled."
explain: "\"Return-position impl Trait abstract types automatically capture all in-scope generic parameters, including generic type, const, and lifetime parameters\"."
```

```quiz
id: use-bound
question: "`fn too_long(&self) -> impl Fn(&str) -> bool + use<>` returns `move |word| word.chars().count() > self.max`. What does rustc say?"
options:
  - text: "E0700: the closure captures the lifetime of `&self`, which `use<>` leaves out"
    correct: true
  - text: "Nothing: `use<>` makes the closure copy `self.max`"
    why: "`use<..>` only says what the type may capture. It doesn't change what the closure holds, here `self`."
  - text: "E0506, at the caller"
    why: "The function itself is refused. Its help adds `'_`: `use<'_>`."
explain: "Without any `use<..>`, Rust 2024 captures the lifetime, and the method compiles."
```

```quiz
id: option-fn
question: "Why is `Option<fn(i32, i32) -> i32>` the same size as `fn(i32, i32) -> i32`?"
options:
  - text: "A function pointer is never null, so `None` can be the address 0"
    correct: true
  - text: "`Option` stores `None` in a separate global"
    why: "Every `Option` value stands alone. The null address, which no function pointer has, means `None`."
  - text: "Every `Option` is the size of what it holds"
    why: "Not when the type has no spare value: `Option<u64>` needs more than a `u64`. Function pointers and references have one."
explain: "The standard library: function pointers are \"assumed to not be null\", and `Option<fn()>` is the way to allow a null one."
```

```command
id: explain-e0700
question: "Print rustc's long explanation of the error for a returned `impl Trait` whose hidden type captures a lifetime its bounds don't list."
accept: [rustc --explain E0700]
pattern: '^rustc --explain E0700( \| (head|less).*)?$'
placeholder: rustc …
```
## Practice

```task
id: calc-table
title: A table of operations
goal: |
  `~/lab/crates/calc` is a calculator whose operations are a table, `OPS`, of names and function pointers of the type `Op`, `fn(i64, i64) -> Option<i64>`. The table has only `add`. Complete it, and write the two functions, which are `todo!()`:

  - `OPS` holds `add`, `sub`, `mul`, `div` and `pow`, in that order. Each gives `None` rather than overflow or divide by zero, and `pow` gives `None` too for an exponent that isn't from 0 to `u32::MAX`
  - `find(name)`, the operation named `name`, as an `Op`, or `None`
  - `apply(name, a, b)`, the operation named `name` applied to `a` and `b`: `None` if there's no such operation, or if it gives `None`
hints:
  - "`i64::checked_add` is a method of `i64` with the signature `fn(i64, i64) -> Option<i64>`, so it coerces to `Op` as it is. So do `checked_sub`, `checked_mul` and `checked_div`, which gives `None` for a division by 0."
  - "`i64::checked_pow` takes its exponent as a `u32`, so it doesn't fit `Op`. A closure that captures nothing does: `|base, exp| base.checked_pow(u32::try_from(exp).ok()?)`. `u32::try_from` refuses a negative exponent, or one too large, where `exp as u32` would quietly wrap it."
  - "In `find`, `OPS.iter().find(|(op, _)| *op == name)` finds the pair, and `.map(|(_, op)| *op)` copies the pointer out."
  - "`find(name)?(a, b)` returns `None` when there's no operation, and calls it when there is."
folder: /home/learner/lab/crates/calc
setup: |
  @include shared/advanced-functions-and-closures.sh
checks:
  - name: calc passes the tests
    run: |
      sy-test /home/learner/lab/crates/calc <<'RS'
      use calc::{OPS, Op, apply, find};

      #[test]
      fn the_operations_in_order() {
          let names: Vec<&str> = OPS.iter().map(|(name, _)| *name).collect();
          assert_eq!(names, ["add", "sub", "mul", "div", "pow"]);
      }

      #[test]
      fn apply_by_name() {
          assert_eq!(apply("add", 7, 5), Some(12));
          assert_eq!(apply("sub", 7, 5), Some(2));
          assert_eq!(apply("mul", -7, 5), Some(-35));
          assert_eq!(apply("div", 7, 2), Some(3));
          assert_eq!(apply("pow", 2, 10), Some(1024));
          assert_eq!(apply("pow", 10, 18), Some(1_000_000_000_000_000_000));
      }

      #[test]
      fn none_rather_than_a_wrong_answer() {
          assert_eq!(apply("add", i64::MAX, 1), None);
          assert_eq!(apply("sub", i64::MIN, 1), None);
          assert_eq!(apply("div", 7, 0), None);
          assert_eq!(apply("pow", 10, 19), None);
          assert_eq!(apply("pow", 2, -1), None);
          assert_eq!(apply("pow", 1, 1 << 40), None);
      }

      #[test]
      fn no_such_operation() {
          assert_eq!(apply("mod", 7, 5), None);
          assert!(find("mod").is_none());
          assert!(find("").is_none());
      }

      #[test]
      fn find_gives_a_function_pointer() {
          let div: Op = find("div").unwrap();
          assert_eq!(div(9, 3), Some(3));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/calc
    expect: ok
solution: |
  cd /home/learner/lab/crates/calc
  cat > src/lib.rs <<'RS'
  //! A calculator whose operations are a table of function pointers.

  /// An operation: two numbers in, and the result, or `None` when there's no right answer.
  pub type Op = fn(i64, i64) -> Option<i64>;

  /// Every operation, by name. Each one gives `None` rather than overflow or divide by zero.
  pub const OPS: &[(&str, Op)] = &[
      ("add", i64::checked_add),
      ("sub", i64::checked_sub),
      ("mul", i64::checked_mul),
      ("div", i64::checked_div),
      ("pow", |base, exp| {
          base.checked_pow(u32::try_from(exp).ok()?)
      }),
  ];

  /// The operation named `name`, if there's one.
  pub fn find(name: &str) -> Option<Op> {
      OPS.iter().find(|(op, _)| *op == name).map(|(_, op)| *op)
  }

  /// The operation named `name` applied to `a` and `b`, or `None` if there's no such operation or
  /// no right answer.
  pub fn apply(name: &str, a: i64, b: i64) -> Option<i64> {
      find(name)?(a, b)
  }
  RS
  cargo build
```

```task
id: stats-field
title: Statistics in a table
goal: |
  `~/lab/crates/stats` has `Stat`, a statistic's name and the function that computes it, stored in the field `compute`, of the type `fn(&[f64]) -> Option<f64>`. `STATS`, the table of them, has only `count`. Complete it:

  - `Stat::of(&self, data)`, the statistic of `data`, computed by the function in `compute`
  - `STATS` holds `count`, `sum`, `mean` and `max`, in that order. `mean` and `max` are `None` for an empty list, and `max` works for negative numbers too
  - `report(stats, data)`, one line for each statistic in `stats`, in order, `name: value`, with `-` for a value that's `None`, each line ending in a newline
hints:
  - "`self.compute(data)` is E0599, `field, not a method`. `(self.compute)(data)` reads the field, then calls the pointer in it."
  - "A closure that captures nothing fits the field: `|data| Some(data.iter().sum())`. So does a function, `fn mean(data: &[f64]) -> Option<f64>`, which can return `None` for an empty list before it divides."
  - "`data.iter().copied().reduce(f64::max)` is `None` for an empty list, and the largest value otherwise. A `fold` that starts from `0.0` would give `0` for a list of negative numbers."
  - "In `report`, `match stat.of(data)` with `Some(value)` and `None` gives the two kinds of line. `format!(\"{}: {value}\\n\", stat.name)` writes `sum: 13.5` and a newline."
folder: /home/learner/lab/crates/stats
setup: |
  @include shared/advanced-functions-and-closures.sh
checks:
  - name: stats passes the tests
    run: |
      sy-test /home/learner/lab/crates/stats <<'RS'
      use stats::{STATS, Stat, report};

      fn stat(name: &str) -> &'static Stat {
          STATS.iter().find(|stat| stat.name == name).unwrap()
      }

      #[test]
      fn the_statistics_in_order() {
          let names: Vec<&str> = STATS.iter().map(|stat| stat.name).collect();
          assert_eq!(names, ["count", "sum", "mean", "max"]);
      }

      #[test]
      fn of_some_numbers() {
          let data = [2.0, 7.5, 4.0];
          assert_eq!(stat("count").of(&data), Some(3.0));
          assert_eq!(stat("sum").of(&data), Some(13.5));
          assert_eq!(stat("mean").of(&data), Some(4.5));
          assert_eq!(stat("max").of(&data), Some(7.5));
      }

      #[test]
      fn of_negative_numbers() {
          assert_eq!(stat("max").of(&[-3.0, -1.5]), Some(-1.5));
          assert_eq!(stat("mean").of(&[-3.0, -1.0]), Some(-2.0));
      }

      #[test]
      fn of_no_numbers() {
          assert_eq!(stat("count").of(&[]), Some(0.0));
          assert_eq!(stat("mean").of(&[]), None);
          assert_eq!(stat("max").of(&[]), None);
      }

      #[test]
      fn a_statistic_of_your_own() {
          let first = Stat { name: "first", compute: |data| data.first().copied() };
          assert_eq!(first.of(&[5.0, 1.0]), Some(5.0));
          assert_eq!(first.of(&[]), None);
      }

      #[test]
      fn the_report() {
          assert_eq!(report(STATS, &[2.0, 7.5, 4.0]), "count: 3\nsum: 13.5\nmean: 4.5\nmax: 7.5\n");
          assert_eq!(report(STATS, &[-1.0]), "count: 1\nsum: -1\nmean: -1\nmax: -1\n");
      }

      #[test]
      fn a_report_with_nothing_to_give() {
          let first = Stat { name: "first", compute: |data| data.first().copied() };
          assert_eq!(report(&[first], &[]), "first: -\n");
          assert_eq!(report(&[], &[1.0]), "");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/stats
    expect: ok
solution: |
  cd /home/learner/lab/crates/stats
  cat > src/lib.rs <<'RS'
  //! Statistics of a list of numbers, each one a function stored in a struct.

  /// A statistic: its name, and the function that computes it, which gives `None` when there's
  /// nothing to give.
  pub struct Stat {
      pub name: &'static str,
      pub compute: fn(&[f64]) -> Option<f64>,
  }

  impl Stat {
      /// The statistic of `data`.
      pub fn of(&self, data: &[f64]) -> Option<f64> {
          (self.compute)(data)
      }
  }

  fn mean(data: &[f64]) -> Option<f64> {
      if data.is_empty() {
          return None;
      }
      Some(data.iter().sum::<f64>() / data.len() as f64)
  }

  /// The statistics, in order.
  pub const STATS: &[Stat] = &[
      Stat {
          name: "count",
          compute: |data| Some(data.len() as f64),
      },
      Stat {
          name: "sum",
          compute: |data| Some(data.iter().sum()),
      },
      Stat {
          name: "mean",
          compute: mean,
      },
      Stat {
          name: "max",
          compute: |data| data.iter().copied().reduce(f64::max),
      },
  ];

  /// One line for each statistic in `stats`, `name: value`, with `-` for a value that's `None`.
  pub fn report(stats: &[Stat], data: &[f64]) -> String {
      let mut lines = String::new();
      for stat in stats {
          match stat.of(data) {
              Some(value) => lines.push_str(&format!("{}: {value}\n", stat.name)),
              None => lines.push_str(&format!("{}: -\n", stat.name)),
          }
      }
      lines
  }
  RS
  cargo build
```

```task
id: limits-capture
title: Closures that let go
goal: |
  `~/lab/crates/limits` returns two closures, and neither does what it should:

  - `Limits::checker(&self)` returns a check that a word's length, in characters, is from `min` to `max`, as the limits are when it's made. It copies the two numbers, yet the check counts as a borrow of the `Limits`: they can't change while it's in use, and it can't be returned from a function that made the `Limits`. Make it not borrow them
  - `counter(start, step)` returns a closure that gives `start + step` every time. Make each call give the next number: `start` first, then `step` more each time. Two counters count separately
hints:
  - "In Rust 2024, a returned `impl Fn` captures every generic parameter in scope, the lifetime of `&self` included, whatever the closure holds. `+ use<>` at the end of the return type captures none of them."
  - "`use<>` compiles only because the closure holds copies, `min` and `max`. A closure that read `self.max` would be E0700."
  - "`counter` needs a variable that the closure owns and changes: `let mut next = start;` before a `move` closure. The closure is then `FnMut`, which the return type already says."
  - "Return the number before adding `step` to it: keep it in a variable, add, and return the variable."
folder: /home/learner/lab/crates/limits
setup: |
  @include shared/advanced-functions-and-closures.sh
checks:
  - name: limits passes the tests
    run: |
      sy-test /home/learner/lab/crates/limits <<'RS'
      use limits::{Limits, counter};

      #[test]
      fn checks_characters_not_bytes() {
          let check = Limits { min: 2, max: 4 }.checker();
          assert!(check("café"));
          assert!(check("ab"));
          assert!(!check("a"));
          assert!(!check("ferris"));
      }

      #[test]
      fn a_check_keeps_the_limits_it_was_made_with() {
          let mut limits = Limits { min: 2, max: 4 };
          let short = limits.checker();
          limits.max = 10;
          let long = limits.checker();
          assert!(!short("ferris"));
          assert!(long("ferris"));
      }

      fn made_here() -> impl Fn(&str) -> bool {
          let limits = Limits { min: 1, max: 3 };
          limits.checker()
      }

      #[test]
      fn a_check_outlives_its_limits() {
          let check = made_here();
          assert!(check("abc"));
          assert!(!check(""));
      }

      #[test]
      fn counting_by_steps() {
          let mut next = counter(10, 5);
          assert_eq!([next(), next(), next()], [10, 15, 20]);
      }

      #[test]
      fn counters_count_separately() {
          let mut ones = counter(1, 1);
          let mut stuck = counter(100, 0);
          assert_eq!([ones(), ones(), stuck(), ones(), stuck()], [1, 2, 100, 3, 100]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/limits
    expect: ok
solution: |
  cd /home/learner/lab/crates/limits
  cat > src/lib.rs <<'RS'
  //! Closures returned from functions: a check of a word's length, and a counter.

  /// The shortest and longest a word may be, in characters.
  pub struct Limits {
      pub min: usize,
      pub max: usize,
  }

  impl Limits {
      /// A check that a word's length, in characters, is within the limits as they are now. The
      /// check doesn't borrow the `Limits`, which may change, or go, while it's in use.
      pub fn checker(&self) -> impl Fn(&str) -> bool + use<> {
          let (min, max) = (self.min, self.max);
          move |word| (min..=max).contains(&word.chars().count())
      }
  }

  /// A counter: each call returns the next number, `start` first, then `step` more each time.
  pub fn counter(start: u32, step: u32) -> impl FnMut() -> u32 {
      let mut next = start;
      move || {
          let current = next;
          next += step;
          current
      }
  }
  RS
  cargo build
```
