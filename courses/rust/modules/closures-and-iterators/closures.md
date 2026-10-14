---
id: closures
title: "Closures"
summary: "A closure is a function you write in place, `|x| x + 1`, that can use the variables around it. This lesson writes closures with and without type annotations, and works through the three ways a closure captures a variable: by shared reference, by mutable reference, or by taking the value. The compiler picks the least it needs, and `move` makes it take everything. Each choice has an error that comes with it, E0596, E0502, E0501, E0500 and E0382, and the lesson reads each one. It ends with what a closure is underneath: a struct of its captures, with a size you can print."
minutes: 40
objectives:
  - "Write a closure with and without parameter and return types, and read E0284 and E0308 when inference has too little or too much to go on"
  - "Tell from a closure's body whether it captures a variable by shared reference, by mutable reference or by value"
  - "Read E0596, E0502, E0501 and E0500, and fix them by declaring the closure `mut` or by ending its borrow before the variable is used again"
  - "Use `move`, and predict what it does to a `Copy` value and to a `Vec`"
  - "Explain why a closure that uses one field can leave the others free, and why calling a method can't"
sources:
  - title: The Rust Programming Language, Closures
    url: https://doc.rust-lang.org/book/ch13-01-closures.html
  - title: The Rust Reference, Closure expressions
    url: https://doc.rust-lang.org/reference/expressions/closure-expr.html
  - title: The Rust Reference, Closure types
    url: https://doc.rust-lang.org/reference/types/closure.html
  - title: Rust by Example, Capturing
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/capture.html
  - title: Rust error codes, E0434
    url: https://doc.rust-lang.org/error_codes/E0434.html
  - title: Rust error codes, E0501
    url: https://doc.rust-lang.org/error_codes/E0501.html
  - title: Rust error codes, E0500
    url: https://doc.rust-lang.org/error_codes/E0500.html
resources:
  - title: The standard library, keyword move
    url: https://doc.rust-lang.org/std/keyword.move.html
    kind: reference
    note: "Three short examples of `move`, including the note that a `move` closure can still be `Fn`."
  - title: Rust by Example, Closures
    url: https://doc.rust-lang.org/rust-by-example/fn/closures.html
    kind: guide
    note: "Closure syntax next to function syntax, with the type annotations taken off one at a time."
  - title: The Rust Reference, Closure types, Capture precision
    url: https://doc.rust-lang.org/reference/types/closure.html#capture-precision
    kind: reference
    note: "The exact rules for which part of a variable a closure captures: fields, dereferences, wildcard patterns and `Box`."
---

## A function that captures

A **closure** is an anonymous function you can store in a variable or pass to another function. [[enums-and-patterns]] passed one to `unwrap_or_else`, and [[error-handling]] and [[lifetimes]] passed them to `map_err` and `thread::spawn`. This module looks at them properly. The Book's first example is a T-shirt giveaway, Listing 13-1:

```console runnable
$ cargo new closures
    Creating binary (application) `closures` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
#[derive(Debug, PartialEq, Copy, Clone)]
enum ShirtColor {
    Red,
    Blue,
}

struct Inventory {
    shirts: Vec<ShirtColor>,
}

impl Inventory {
    fn giveaway(&self, user_preference: Option<ShirtColor>) -> ShirtColor {
        user_preference.unwrap_or_else(|| self.most_stocked())
    }

    fn most_stocked(&self) -> ShirtColor {
        let mut num_red = 0;
        let mut num_blue = 0;

        for color in &self.shirts {
            match color {
                ShirtColor::Red => num_red += 1,
                ShirtColor::Blue => num_blue += 1,
            }
        }
        if num_red > num_blue {
            ShirtColor::Red
        } else {
            ShirtColor::Blue
        }
    }
}

fn main() {
    let store = Inventory {
        shirts: vec![ShirtColor::Blue, ShirtColor::Red, ShirtColor::Blue],
    };

    let user_pref1 = Some(ShirtColor::Red);
    let giveaway1 = store.giveaway(user_pref1);
    println!("The user with preference {user_pref1:?} gets {giveaway1:?}");

    let user_pref2 = None;
    let giveaway2 = store.giveaway(user_pref2);
    println!("The user with preference {user_pref2:?} gets {giveaway2:?}");
}
$ cargo run -q
The user with preference Some(Red) gets Red
The user with preference None gets Blue
```

- `giveaway` takes the winner's preference, an `Option<ShirtColor>`. For a `Some`, `unwrap_or_else` returns the color inside. For a `None`, it calls the closure and returns what the closure returns.
- `|| self.most_stocked()` is the closure. `||` is its parameter list, empty here, and `self.most_stocked()` its body. Writing it doesn't run it: `unwrap_or_else` calls it later, and only if it needs a value.
- The first winner wanted red and gets red. The second has no preference and gets blue, the color with two shirts in stock.

The closure uses `self`, a variable of `giveaway`, though `unwrap_or_else` knows nothing about `Inventory`. The Book: "The closure captures an immutable reference to the `self` `Inventory` instance and passes it with the code we specify to the `unwrap_or_else` method. Functions, on the other hand, are not able to capture their environment in this way."

You can see that with a function defined inside `main`:

```console runnable
$ cat src/main.rs
fn main() {
    let factor = 3;

    fn triple(x: i32) -> i32 {
        x * factor
    }

    println!("{}", triple(5));
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0434]: can't capture dynamic environment in a fn item
 --> src/main.rs:5:13
  |
5 |         x * factor
  |             ^^^^^^
  |
  = help: use the `|| { ... }` closure form instead

warning: unused variable: `factor`
 --> src/main.rs:2:9
  |
2 |     let factor = 3;
  |         ^^^^^^ help: if this is intentional, prefix it with an underscore: `_factor`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0434`.
warning: `closures` (bin "closures") generated 1 warning
error: could not compile `closures` (bin "closures") due to 1 previous error; 1 warning emitted
```

- [E0434](https://doc.rust-lang.org/error_codes/E0434.html), "can't capture dynamic environment in a fn item". A `fn` inside another function is an ordinary function that happens to be declared there. It can't see `factor`, a local variable of `main`.
- The help says what to do: "use the `|| { ... }` closure form instead".
- The warning says `factor` is unused: the use inside `triple` doesn't count, because it isn't allowed.

The closure version:

```console runnable
$ cat src/main.rs
fn main() {
    let factor = 3;

    let triple = |x: i32| x * factor;

    println!("{}", triple(5));
}
$ cargo run -q
15
```

- `|x: i32| x * factor` takes one parameter, `x`, and uses `factor` from around it.
- `triple(5)` is called like a function and prints 15.

## Writing a closure

A closure's parameters go between the pipes, with optional types. A return type is optional too, but with one the body must be a block. The Book lines up a function and three closures that all add one:

```console runnable
$ cat src/main.rs
fn  add_one_v1   (x: u32) -> u32 { x + 1 }

fn main() {
    let add_one_v2 = |x: u32| -> u32 { x + 1 };
    let add_one_v3 = |x|             { x + 1 };
    let add_one_v4 = |x|               x + 1  ;

    println!("{} {} {} {}", add_one_v1(1), add_one_v2(1), add_one_v3(1), add_one_v4(1));
}
$ cargo run -q
2 2 2 2
$ cargo fmt
$ cat src/main.rs
fn add_one_v1(x: u32) -> u32 {
    x + 1
}

fn main() {
    let add_one_v2 = |x: u32| -> u32 { x + 1 };
    let add_one_v3 = |x| x + 1;
    let add_one_v4 = |x| x + 1;

    println!(
        "{} {} {} {}",
        add_one_v1(1),
        add_one_v2(1),
        add_one_v3(1),
        add_one_v4(1)
    );
}
```

- `add_one_v1` is a function. Its parameter and return types are required.
- `add_one_v2` is a closure with both types written out. With `-> u32`, the body has to be in braces.
- `add_one_v3` drops the types, and `add_one_v4` drops the braces too. All four print 2.
- The Book's extra spaces line up the four definitions. `cargo fmt` takes them out, puts the function's body on lines of its own, and turns `{ x + 1 }` into `x + 1`: braces around a single expression add nothing.

The Book on why closures can leave types out: "Type annotations are required on functions because the types are part of an explicit interface exposed to your users. ... Closures, on the other hand, aren't used in an exposed interface like this: They're stored in variables, and they're used without naming them and exposing them to users of our library."

Without types, rustc infers them from how the closure is used. A closure that is never called gives it nothing to go on:

```console runnable
$ cat src/main.rs
fn main() {
    let add_one = |x| x + 1;
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0284]: type annotations needed
 --> src/main.rs:2:20
  |
2 |     let add_one = |x| x + 1;
  |                    ^    - type must be known at this point
  |
  = note: cannot satisfy `<_ as Add<i32>>::Output == _`
  = note: the type must also implement `Add<i32>`
help: consider giving this closure parameter an explicit type
  |
2 |     let add_one = |x: /* Type */| x + 1;
  |                     ++++++++++++

For more information about this error, try `rustc --explain E0284`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- [E0284](https://doc.rust-lang.org/error_codes/E0284.html), "type annotations needed". `x + 1` works for any type that can add an integer, and nothing in the program says which one `x` is.
- "cannot satisfy `<_ as Add<i32>>::Output == _`": `_` is the unknown type of `x`. `1` is an `i32` because nothing says otherwise.
- The help: give the parameter a type, `|x: /* Type */|`. A call such as `add_one(5)` would fix it too.

Inference gives each parameter one type. Listing 13-3 calls the same closure with a `String` and then a number:

```console runnable
$ cat src/main.rs
fn main() {
    let example_closure = |x| x;

    let s = example_closure(String::from("hello"));
    let n = example_closure(5);
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0308]: mismatched types
 --> src/main.rs:5:29
  |
5 |     let n = example_closure(5);
  |             --------------- ^ expected `String`, found integer
  |             |
  |             arguments to this function are incorrect
  |
note: expected because the closure was earlier called with an argument of type `String`
 --> src/main.rs:4:29
  |
4 |     let s = example_closure(String::from("hello"));
  |             --------------- ^^^^^^^^^^^^^^^^^^^^^ expected because this argument is of type `String`
  |             |
  |             in this closure call
note: closure parameter defined here
 --> src/main.rs:2:28
  |
2 |     let example_closure = |x| x;
  |                            ^
help: try using a conversion method
  |
5 |     let n = example_closure(5.to_string());
  |                              ++++++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- E0308, "mismatched types", on line 5: "expected `String`, found integer".
- "expected because the closure was earlier called with an argument of type `String`": line 4 fixed the type of `x`. The Book: "Those types are then locked into the closure in `example_closure`, and we get a type error when we next try to use a different type with the same closure."
- A closure is not generic. For one that works on several types, write a generic function, as in [[generics-and-traits]].

## Three ways to capture

The Book: "Closures can capture values from their environment in three ways, which directly map to the three ways a function can take a parameter: borrowing immutably, borrowing mutably, and taking ownership. The closure will decide which of these to use based on what the body of the function does with the captured values."

A closure that only reads `list`, Listing 13-4:

```console runnable
$ cat src/main.rs
fn main() {
    let list = vec![1, 2, 3];
    println!("Before defining closure: {list:?}");

    let only_borrows = || println!("From closure: {list:?}");

    println!("Before calling closure: {list:?}");
    only_borrows();
    println!("After calling closure: {list:?}");
}
$ cargo run -q
Before defining closure: [1, 2, 3]
Before calling closure: [1, 2, 3]
From closure: [1, 2, 3]
After calling closure: [1, 2, 3]
```

- `println!` only needs to read `list`, so `only_borrows` captures a shared reference to it, `&list`.
- `main` prints `list` itself before the closure is defined, after it, and after the call. Any number of shared borrows can exist at once, as [[ownership]] showed, so each of those lines compiles.

A closure that changes `list`, Listing 13-5 with a second call added:

```console runnable
$ cat src/main.rs
fn main() {
    let mut list = vec![1, 2, 3];
    println!("Before defining closure: {list:?}");

    let mut borrows_mutably = || list.push(7);

    borrows_mutably();
    borrows_mutably();
    println!("After calling closure: {list:?}");
}
$ cargo run -q
Before defining closure: [1, 2, 3]
After calling closure: [1, 2, 3, 7, 7]
```

- `list.push(7)` needs `&mut list`, so `borrows_mutably` captures a mutable reference.
- Each call pushes a 7, and the last line prints `[1, 2, 3, 7, 7]`.
- The binding is `let mut borrows_mutably`. A closure that holds a `&mut` changes what it holds each time it's called, so calling it needs the closure itself to be mutable.

Drop that `mut`:

```console runnable
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0596]: cannot borrow `borrows_mutably` as mutable, as it is not declared as mutable
 --> src/main.rs:5:9
  |
5 |     let borrows_mutably = || list.push(7);
  |         ^^^^^^^^^^^^^^^      ---- calling `borrows_mutably` requires mutable binding due to mutable borrow of `list`
  |         |
  |         not mutable
6 |
7 |     borrows_mutably();
  |     --------------- cannot borrow as mutable
8 |     borrows_mutably();
  |     --------------- cannot borrow as mutable
  |
help: consider changing this to be mutable
  |
5 |     let mut borrows_mutably = || list.push(7);
  |         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- [E0596](https://doc.rust-lang.org/error_codes/E0596.html), "cannot borrow `borrows_mutably` as mutable, as it is not declared as mutable". The borrow it means is of the closure, not of `list`.
- "calling `borrows_mutably` requires mutable binding due to mutable borrow of `list`": the label under `list` gives the reason.
- Each call is marked "cannot borrow as mutable", and the help puts the `mut` back.

The mutable borrow starts when the closure is made and lasts until its last call. Print `list` between the two calls:

```console runnable
$ cat src/main.rs
fn main() {
    let mut list = vec![1, 2, 3];
    println!("Before defining closure: {list:?}");

    let mut borrows_mutably = || list.push(7);

    borrows_mutably();
    println!("Between the calls: {list:?}");
    borrows_mutably();
    println!("After calling closure: {list:?}");
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0502]: cannot borrow `list` as immutable because it is also borrowed as mutable
 --> src/main.rs:8:35
  |
5 |     let mut borrows_mutably = || list.push(7);
  |                               -- ---- first borrow occurs due to use of `list` in closure
  |                               |
  |                               mutable borrow occurs here
...
8 |     println!("Between the calls: {list:?}");
  |                                   ^^^^ immutable borrow occurs here
9 |     borrows_mutably();
  |     --------------- mutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- [E0502](https://doc.rust-lang.org/error_codes/E0502.html), "cannot borrow `list` as immutable because it is also borrowed as mutable".
- "mutable borrow occurs here" points at `||`, line 5: the borrow starts where the closure is made, not where it's called. "first borrow occurs due to use of `list` in closure" says which variable.
- The `println!` on line 8 needs `&list`, and "mutable borrow later used here" is the second call, on line 9: the closure still holds `&mut list` there.
- The Book: "Between the closure definition and the closure call, an immutable borrow to print isn't allowed, because no other borrows are allowed when there's a mutable borrow." After the last call, `list` is free again, which is why the final `println!` was fine.

## Through a `&mut` reference

When the closure reaches the data through a `&mut` reference, a parameter `list: &mut Vec<i32>` here, the same conflict has two codes of its own:

```console runnable
$ cat src/main.rs
fn fill(list: &mut Vec<i32>) {
    let mut borrows_mutably = || list.push(7);

    borrows_mutably();
    println!("Between the calls: {list:?}");
    borrows_mutably();
}

fn main() {
    let mut list = vec![1, 2, 3];
    fill(&mut list);
    println!("After fill: {list:?}");
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0501]: cannot borrow `list` as immutable because previous closure requires unique access
 --> src/main.rs:5:35
  |
2 |     let mut borrows_mutably = || list.push(7);
  |                               -- ---- first borrow occurs due to use of `*list` in closure
  |                               |
  |                               closure construction occurs here
...
5 |     println!("Between the calls: {list:?}");
  |                                   ^^^^ second borrow occurs here
6 |     borrows_mutably();
  |     --------------- first borrow later used here

For more information about this error, try `rustc --explain E0501`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- [E0501](https://doc.rust-lang.org/error_codes/E0501.html), "cannot borrow `list` as immutable because previous closure requires unique access". The closure came first, at "closure construction occurs here", and the `println!` came second.
- "first borrow occurs due to use of `*list` in closure": the closure captured `*list`, the `Vec` that `list` points to, not the reference itself.
- **Unique access** means that while the closure lives, it must be the only way to reach `*list`. The error code's own wording: "a mutable variable is used while it is still captured by a closure".

The other order, a borrow first and the closure second:

```console runnable
$ cat src/main.rs
fn fill(list: &mut Vec<i32>) {
    let first = &list[0];
    let mut borrows_mutably = || list.push(7);

    borrows_mutably();
    println!("First before: {first}");
}

fn main() {
    let mut list = vec![1, 2, 3];
    fill(&mut list);
    println!("After fill: {list:?}");
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0500]: closure requires unique access to `*list` but it is already borrowed
 --> src/main.rs:3:31
  |
2 |     let first = &list[0];
  |                  ---- borrow occurs here
3 |     let mut borrows_mutably = || list.push(7);
  |                               ^^ ---- second borrow occurs due to use of `*list` in closure
  |                               |
  |                               closure construction occurs here
...
6 |     println!("First before: {first}");
  |                              ----- first borrow later used here

For more information about this error, try `rustc --explain E0500`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- [E0500](https://doc.rust-lang.org/error_codes/E0500.html), "closure requires unique access to `*list` but it is already borrowed".
- `first` borrows into the list on line 2 and is used on line 6, so the closure made on line 3 can't have unique access in between.

Both have the fix E0502 had: finish with one borrow before the other starts. Make the closure after `first`'s last use, or call it before the `println!`.

## Taking ownership

A body that moves a captured value needs the value itself, so the closure takes it:

```console runnable
$ cat src/main.rs
fn main() {
    let name = String::from("ferris");

    let consume = || {
        let owned = name;
        println!("consumed {owned}");
    };

    println!("still have {name}");
    consume();
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0382]: borrow of moved value: `name`
 --> src/main.rs:9:27
  |
2 |     let name = String::from("ferris");
  |         ---- move occurs because `name` has type `String`, which does not implement the `Copy` trait
3 |
4 |     let consume = || {
  |                   -- value moved into closure here
5 |         let owned = name;
  |                     ---- variable moved due to use in closure
...
9 |     println!("still have {name}");
  |                           ^^^^ value borrowed here after move
  |
help: consider cloning the value if the performance cost is acceptable
  |
5 |         let owned = name.clone();
  |                         ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- E0382, "borrow of moved value: `name`".
- "value moved into closure here" points at `||` on line 4, and "variable moved due to use in closure" at `let owned = name;`. The move happens when the closure is made. `consume` hasn't been called by line 9, and `name` is gone already.
- The help clones `name` inside the closure, so the closure would only need to read it.

The Reference orders the capture modes: shared borrow, then unique borrow, mutable borrow and move. "Place expressions from the environment are captured from the first mode that is compatible with how the captured value is used inside the closure body." A read gets a shared borrow, a change a mutable one, and a move takes the value.

A closure that moves a captured value out can run only once. The value isn't there for a second call:

```console runnable
$ cat src/main.rs
fn main() {
    let name = String::from("ferris");

    let consume = || {
        let owned = name;
        println!("consumed {owned}");
    };

    consume();
    consume();
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0382]: use of moved value: `consume`
  --> src/main.rs:10:5
   |
 9 |     consume();
   |     --------- `consume` moved due to this call
10 |     consume();
   |     ^^^^^^^ value used here after move
   |
note: closure cannot be invoked more than once because it moves the variable `name` out of its environment
  --> src/main.rs:5:21
   |
 5 |         let owned = name;
   |                     ^^^^
note: this value implements `FnOnce`, which causes it to be moved when called
  --> src/main.rs:9:5
   |
 9 |     consume();
   |     ^^^^^^^

For more information about this error, try `rustc --explain E0382`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- "use of moved value: `consume`": the first call, line 9, "moved" the closure itself.
- The first note gives the reason: "closure cannot be invoked more than once because it moves the variable `name` out of its environment".
- The second note names the trait, `FnOnce`. Which traits a closure implements is the subject of the next lesson.

## move

`move` before the parameter list makes the closure take ownership of every variable it uses, whatever its body needs. Rust by Example's `haystack`:

```console runnable
$ cat src/main.rs
fn main() {
    let haystack = vec![1, 2, 3];

    let contains = move |needle| haystack.contains(needle);

    println!("{}", contains(&1));
    println!("{}", contains(&4));
    println!("{} elements", haystack.len());
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0382]: borrow of moved value: `haystack`
 --> src/main.rs:8:29
  |
2 |     let haystack = vec![1, 2, 3];
  |         -------- move occurs because `haystack` has type `Vec<i32>`, which does not implement the `Copy` trait
3 |
4 |     let contains = move |needle| haystack.contains(needle);
  |                    ------------- -------- variable moved due to use in closure
  |                    |
  |                    value moved into closure here
...
8 |     println!("{} elements", haystack.len());
  |                             ^^^^^^^^ value borrowed here after move
  |
help: consider cloning the value before moving it into the closure
  |
4 ~     let value = haystack.clone();
5 ~     let contains = move |needle| value.contains(needle);
  |

For more information about this error, try `rustc --explain E0382`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- The body only reads `haystack`, and without `move` the closure would borrow it. With `move`, `haystack` moves into the closure at line 4.
- E0382 at line 8: `main` can't use `haystack` after that, not even to read its length.
- The help clones the `Vec` first and moves the clone into the closure, under the name `value`.

For a `Copy` value, `move` copies. The closure gets its own copy, and changes to it stay inside the closure:

```console runnable
$ cat src/main.rs
fn main() {
    let mut count = 0;

    let mut inc = move || {
        count += 1;
        count
    };

    println!("{} {} {}", inc(), inc(), inc());
    println!("count is {count}");
}
$ cargo run -q
1 2 3
count is 0
$ cargo clippy -q
```

- `inc` returns 1, 2 and 3: its copy of `count` counts up from one call to the next.
- `count` in `main` is still 0. Nothing warns: rustc and Clippy are both silent, because the code is valid.

Take the `move` off, and the closure borrows `count` mutably instead:

```console runnable
$ grep -n "let mut inc" src/main.rs
4:    let mut inc = || {
$ cargo run -q
1 2 3
count is 3
```

- Same 1, 2 and 3, and now `count is 3`: the closure changed `main`'s `count` through its `&mut`.
- The `println!` of `count` comes after the last call to `inc`, so the borrow is over by then.

So when is `move` needed? When the closure must outlive the variables it uses. [[lifetimes]] showed the main case: a closure passed to `thread::spawn` might run after the function that made it has returned, and without `move` that's E0373. Returning a closure from a function is the other, in the next lesson. Where the closure stays in the function that made it, let it borrow.

## Fields, not whole variables

A closure captures only the parts of a variable it uses. Since the 2021 edition, a closure that uses `player.score` captures that field, and leaves `player.name` free:

```console runnable
$ cat src/main.rs
struct Player {
    name: String,
    score: u32,
}

fn main() {
    let mut player = Player {
        name: String::from("ferris"),
        score: 0,
    };

    let name = &player.name;
    let mut add = |points: u32| player.score += points;

    add(5);
    add(3);
    println!("{name}: {}", player.score);
}
$ cargo run -q
ferris: 8
```

- `name` borrows `player.name` for the whole of `main`.
- `add` changes `player.score`, so it captures `&mut player.score`, a borrow of one field. The two borrows don't overlap, and the program prints `ferris: 8`.

Call a method instead, and the closure needs all of `player`:

```console runnable
$ cat src/main.rs
struct Player {
    name: String,
    score: u32,
}

impl Player {
    fn add(&mut self, points: u32) {
        self.score += points;
    }
}

fn main() {
    let mut player = Player {
        name: String::from("ferris"),
        score: 0,
    };

    let name = &player.name;
    let mut add = |points: u32| player.add(points);

    add(5);
    add(3);
    println!("{name}: {}", player.score);
}
$ cargo build
   Compiling closures v0.1.0 (/home/learner/lab/closures)
error[E0502]: cannot borrow `player` as mutable because it is also borrowed as immutable
  --> src/main.rs:19:19
   |
18 |     let name = &player.name;
   |                ------------ immutable borrow occurs here
19 |     let mut add = |points: u32| player.add(points);
   |                   ^^^^^^^^^^^^^ ------ second borrow occurs due to use of `player` in closure
   |                   |
   |                   mutable borrow occurs here
...
23 |     println!("{name}: {}", player.score);
   |                ---- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `closures` (bin "closures") due to 1 previous error
```

- E0502 again, "cannot borrow `player` as mutable because it is also borrowed as immutable". This time it names `player`, not `player.score`.
- `player.add(points)` needs `&mut player`, all of it: rustc checks a call against the method's signature, `&mut self`, not its body. That borrow covers `player.name`, which `name` is still reading.
- The Reference's note on older editions: "In Edition 2018 and before, closures always capture a variable in its entirety". Then even the field version would have failed.

The same holds for `self` in a method: a closure that uses `self.removed` captures that field alone, and a closure that calls `self.note(...)` captures all of `*self`.

## What a closure is

The Reference: "A closure expression produces a closure value with a unique, anonymous type that cannot be written out. A closure type is approximately equivalent to a struct which contains the captured values." A borrow is stored as a reference, a moved value as the value. `std::mem::size_of_val` prints how big each struct is:

```console runnable
$ cat src/main.rs
use std::mem::size_of_val;

fn main() {
    let factor = 3;
    let list = vec![1, 2, 3];
    let owned = vec![4, 5, 6];
    let mut count = 0_u8;

    let nothing = |x: i32| x + 1;
    let one_ref = |x: i32| x * factor;
    let one_copy = move |x: i32| x * factor;
    let two_refs = || println!("{factor} {list:?}");
    let mut one_mut = || count += 1;
    let moved = move || owned.len();

    println!("captures nothing:      {} bytes", size_of_val(&nothing));
    println!("borrows factor:        {} bytes", size_of_val(&one_ref));
    println!("copies factor:         {} bytes", size_of_val(&one_copy));
    println!("borrows factor, list:  {} bytes", size_of_val(&two_refs));
    println!("borrows count mutably: {} bytes", size_of_val(&one_mut));
    println!("owns a Vec:            {} bytes", size_of_val(&moved));

    one_mut();
    println!("{} {} {}", nothing(1), one_ref(1), one_copy(1));
    two_refs();
    println!("{} {count}", moved());
}
$ cargo run -q
captures nothing:      0 bytes
borrows factor:        8 bytes
copies factor:         4 bytes
borrows factor, list:  16 bytes
borrows count mutably: 8 bytes
owns a Vec:            24 bytes
2 3 3
3 [1, 2, 3]
3 1
```

- `nothing` captures nothing: 0 bytes, an empty struct. Calling it is like calling a function.
- `one_ref` borrows `factor`: 8 bytes, one reference. `factor` is an `i32`, but a closure without `move` borrows even a `Copy` value.
- `one_copy` is the same closure with `move`: 4 bytes, the `i32` itself.
- `two_refs` borrows `factor` and `list`: 16 bytes, two references. `one_mut` holds one `&mut`, 8 bytes.
- `moved` owns a `Vec`: 24 bytes, the pointer, capacity and length that [[ownership]] drew for a `String`. The elements stay on the heap.
- The last lines call each closure once, so you can check that they work: `nothing(1)` is 2, the other two 3, then `two_refs` prints, and `moved()` is 3 with `count` at 1.

Each closure has a type of its own, even two with the same code. That's why a function that takes a closure is generic over its type, and that's where the next lesson starts.

## Check yourself

```quiz
id: closure-vs-inner-fn
question: "Inside `main`, `fn triple(x: i32) -> i32 { x * factor }` uses `factor`, a local variable of `main`. What happens?"
options:
  - text: "E0434: a `fn` item can't capture its environment, and a closure would be needed"
    correct: true
  - text: "It compiles: `triple` is declared inside `main`, so it can see `main`'s variables"
    why: "Where a `fn` is declared changes only who can call it. It still can't use the locals around it."
  - text: "It compiles if `factor` is declared before `triple`"
    why: "`factor` was declared first, and the error came anyway. Order doesn't matter to a `fn` item."
explain: "\"can't capture dynamic environment in a fn item\", with the help \"use the `|| { ... }` closure form instead\"."
```

```quiz
id: closure-locked-type
question: "`let id = |x| x;` is called first as `id(String::from(\"a\"))`, then as `id(5)`. What does the compiler do?"
options:
  - text: "E0308 on the second call: the first call fixed `x` as a `String`"
    correct: true
  - text: "It compiles: a closure without types is generic"
    why: "A closure is not generic. Inference gives each parameter one concrete type, from the first use that settles it."
  - text: "E0284: the closure has no types"
    why: "E0284 is for a closure nothing settles the type of. Here the first call settles it."
explain: "\"expected because the closure was earlier called with an argument of type `String`\"."
```

```quiz
id: capture-mode-pick
question: "`let mut c = || names.push(String::from(\"ferris\"));` where `names` is a `Vec<String>`. How does `c` capture `names`?"
options:
  - text: "By mutable reference, the least that `push` needs"
    correct: true
  - text: "By value, because a `String` is moved into the vector"
    why: "The `String` moved is the new one, made inside the closure. `names` itself is only changed, and `push` takes `&mut self`."
  - text: "By shared reference, since closures always borrow"
    why: "A shared reference can't change the `Vec`. The closure takes the first mode that works: shared, then unique, mutable, move."
explain: "Without `move`, the closure picks the first capture mode compatible with its body. `push` needs `&mut`."
```

```quiz
id: closure-needs-mut
question: "`let add = || total += 1;` compiles, but `add();` on the next line is E0596. Why?"
options:
  - text: "The closure holds `&mut total`, and calling it needs the closure to be declared `mut`"
    correct: true
  - text: "`total` isn't declared `mut`"
    why: "Then the error would name `total`. E0596 here names `add`: \"calling `add` requires mutable binding due to mutable borrow of `total`\"."
  - text: "Closures can't change variables around them"
    why: "They can: the closure captures a mutable reference. Only the binding is missing a `mut`."
explain: "`let mut add = || total += 1;` fixes it, as the help suggests."
```

```quiz
id: borrow-starts-at-closure
question: "`let mut push = || list.push(7);` then `push();`, then `println!(\"{list:?}\");`, then `push();`. Where does rustc say the conflicting mutable borrow starts?"
options:
  - text: "At the `||` where the closure is made, because the borrow lasts from there to the last call"
    correct: true
  - text: "At the second `push();`"
    why: "That's \"mutable borrow later used here\". The borrow itself began when the closure captured `&mut list`."
  - text: "At the first `push();`"
    why: "Calling doesn't start the borrow. The closure took `&mut list` when it was made."
explain: "E0502: \"mutable borrow occurs here\" points at the closure, and the `println!` sits between it and its last use."
```

```quiz
id: move-copies-copy
question: "`let mut n = 0; let mut inc = move || { n += 1; n };` `inc()` is called twice. What does `println!(\"{n}\")` print afterwards?"
options:
  - text: "0: `move` copied `n` into the closure, which counted up its own copy"
    correct: true
  - text: "2: the closure changed `n`"
    why: "That's the version without `move`, which captures `&mut n`. With `move`, the closure owns a copy of the `i32`."
  - text: "It doesn't compile: `n` was moved into the closure"
    why: "`i32` is `Copy`, so moving it copies it and `n` stays usable. A `Vec` would be E0382."
explain: "No warning appears for this: the code is valid. Drop `move` when the closure stays in the function and should change the variable."
```

```quiz
id: field-capture
question: "`let name = &player.name;` is still used later. Which closure compiles alongside it?"
options:
  - text: "`|p| player.score += p`, which captures only the field `player.score`"
    correct: true
  - text: "`|p| player.add(p)`, where `add` takes `&mut self`"
    why: "A method call borrows all of `player`, `name` included: E0502."
  - text: "Neither: a closure always captures whole variables"
    why: "That was edition 2018 and before. Since 2021 a closure captures the fields it uses."
explain: "A closure captures the paths it uses, like `player.score`. A method's signature asks for the whole value."
```

```command
id: explain-e0501
question: "Print rustc's explanation of E0501, the error for a variable used while a closure still has unique access to it."
accept: [rustc --explain E0501]
pattern: '^rustc --explain E0501$'
placeholder: rustc …
```

## Practice

```task
id: running-totals
title: Closures that count
goal: |
  `~/lab/crates/totals` has two functions that each keep a count in a closure, and neither compiles. `running_totals` is E0596, and `add_new` is E0501, "cannot borrow `*seen` as immutable because previous closure requires unique access". Make the crate compile, keeping a closure in each function:

  - `running_totals(points)` returns the total so far after each of `points`: `[3, 4, 5]` gives `[3, 7, 12]`
  - `add_new(seen, words)` adds to `seen` each of `words` that it doesn't hold yet, in order, and returns how many it added
  - a word that appears twice in `words` is added once
hints:
  - "Read E0596's help: a closure that changes what it captured must be declared `let mut`."
  - "In `add_new`, the closure holds unique access to `*seen` from where it's made to its last call, and `seen.contains` in the loop needs to read `seen` in between."
  - "Move the `contains` check into the closure, so the closure is the only code that touches `seen` until the loop is done."
folder: /home/learner/lab/crates/totals
setup: |
  @include shared/closures.sh
checks:
  - name: totals passes the tests
    run: |
      sy-test /home/learner/lab/crates/totals <<'RS'
      use totals::{add_new, running_totals};

      #[test]
      fn totals_so_far() {
          assert_eq!(running_totals(&[3, 4, 5]), [3, 7, 12]);
          assert_eq!(running_totals(&[0, 10]), [0, 10]);
          assert!(running_totals(&[]).is_empty());
      }

      #[test]
      fn only_the_new_words() {
          let mut seen = vec!["ferris"];
          assert_eq!(add_new(&mut seen, &["crab", "ferris", "crab", "rust"]), 2);
          assert_eq!(seen, ["ferris", "crab", "rust"]);
          assert_eq!(add_new(&mut seen, &["rust"]), 0);
          assert_eq!(seen.len(), 3);
      }

      #[test]
      fn words_borrowed_from_a_string() {
          let text = String::from("b a b c");
          let words = [&text[0..1], &text[2..3], &text[4..5], &text[6..7]];
          let mut seen = Vec::new();
          assert_eq!(add_new(&mut seen, &words), 3);
          assert_eq!(seen, ["b", "a", "c"]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/totals
    expect: ok
solution: |
  cd /home/learner/lab/crates/totals
  cat > src/lib.rs <<'RS'
  /// The running total after each of `points`: `[3, 4, 5]` gives `[3, 7, 12]`.
  pub fn running_totals(points: &[u32]) -> Vec<u32> {
      let mut total = 0;
      let mut totals = Vec::new();
      let mut add = |p: u32| {
          total += p;
          totals.push(total);
      };
      for &p in points {
          add(p);
      }
      totals
  }

  /// Adds to `seen` each of `words` that it doesn't hold yet, in order, and returns how many it
  /// added.
  pub fn add_new<'a>(seen: &mut Vec<&'a str>, words: &[&'a str]) -> usize {
      let mut added = 0;
      let mut add = |word| {
          if !seen.contains(&word) {
              seen.push(word);
              added += 1;
          }
      };
      for &word in words {
          add(word);
      }
      added
  }
  RS
  cargo build
```

```task
id: shelf-removals
title: Take the books off the shelf
goal: |
  `~/lab/crates/shelf` keeps the titles on a shelf, and the ones taken off it. `remove_starting_with` passes `retain` a closure that calls `self.note(book)`, and gets two errors, E0501 and E0500: the closure needs all of `*self` while `self.books.retain` is changing `self.books`. Make it compile, so:

  - `Shelf::new(books)` makes a shelf holding `books`, in order, with nothing in `removed`
  - `remove_starting_with(prefix)` takes off the books whose titles start with `prefix`, adds each to `removed` in the order they stood on the shelf, and returns how many it took off
  - the books left keep their order, and a second call adds to what's in `removed`
hints:
  - "`self.note(book)` borrows all of `self`, because `note` takes `&mut self`. A closure that uses only `self.removed` captures only that field."
  - "Push onto `self.removed` inside the closure: `self.removed.push(book.clone())`. `retain` passes each book as a `&String`."
  - "Delete `note` when nothing calls it any more: an unused private method is a warning, and Clippy fails on warnings."
folder: /home/learner/lab/crates/shelf
setup: |
  @include shared/closures.sh
checks:
  - name: shelf passes the tests
    run: |
      sy-test /home/learner/lab/crates/shelf <<'RS'
      use shelf::Shelf;

      #[test]
      fn a_new_shelf() {
          let shelf = Shelf::new(&["Dune", "Emma"]);
          assert_eq!(shelf.books, ["Dune", "Emma"]);
          assert!(shelf.removed.is_empty());
      }

      #[test]
      fn takes_off_the_matching_books() {
          let mut shelf = Shelf::new(&["The Hobbit", "Dune", "The Road", "Emma"]);
          assert_eq!(shelf.remove_starting_with("The "), 2);
          assert_eq!(shelf.books, ["Dune", "Emma"]);
          assert_eq!(shelf.removed, ["The Hobbit", "The Road"]);
      }

      #[test]
      fn removals_add_up() {
          let mut shelf = Shelf::new(&["Dune", "Emma", "Dracula"]);
          assert_eq!(shelf.remove_starting_with("Du"), 1);
          assert_eq!(shelf.remove_starting_with("Z"), 0);
          assert_eq!(shelf.remove_starting_with("D"), 1);
          assert_eq!(shelf.books, ["Emma"]);
          assert_eq!(shelf.removed, ["Dune", "Dracula"]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shelf
    expect: ok
solution: |
  cd /home/learner/lab/crates/shelf
  cat > src/lib.rs <<'RS'
  /// The books on a shelf, and the ones taken off it.
  pub struct Shelf {
      pub books: Vec<String>,
      pub removed: Vec<String>,
  }

  impl Shelf {
      /// A shelf holding `books`, in order, with nothing removed yet.
      pub fn new(books: &[&str]) -> Shelf {
          let mut shelf = Shelf {
              books: Vec::new(),
              removed: Vec::new(),
          };
          for book in books {
              shelf.books.push(book.to_string());
          }
          shelf
      }

      /// Takes off the books whose titles start with `prefix`, adds each to `removed`, in shelf
      /// order, and returns how many it took off.
      pub fn remove_starting_with(&mut self, prefix: &str) -> usize {
          let before = self.books.len();
          self.books.retain(|book| {
              let keep = !book.starts_with(prefix);
              if !keep {
                  self.removed.push(book.clone());
              }
              keep
          });
          before - self.books.len()
      }
  }
  RS
  cargo build
```

```task
id: number-the-words
title: Too much move
goal: |
  `~/lab/crates/labels` uses `move` on two closures that never leave their function. `keep_allowed` is E0382, "use of moved value: `allowed`". Fix it, and the tests then show `number` is wrong as well, though it compiles:

  - `number(words, start)` labels each of `words` with a number, counting up from `start`: `"1. ferris"`, and returns the labels with the next number, the first one not used
  - `keep_allowed(text, allowed)` returns the words of `text` that are in `allowed`, in order, and `allowed` itself, unchanged
hints:
  - "Neither closure has to outlive its function, so neither needs `move`. Without it, each captures what its body needs."
  - "In `number`, `move` copies `next`, a `u32`: the closure counts up its own copy, and the function returns the `next` it started with."
  - "Without `move`, `label` captures `&mut next`, and its borrow ends after the loop's last call, in time for `(labels, next)`."
folder: /home/learner/lab/crates/labels
setup: |
  @include shared/closures.sh
checks:
  - name: labels passes the tests
    run: |
      sy-test /home/learner/lab/crates/labels <<'RS'
      use labels::{keep_allowed, number};

      #[test]
      fn numbered_from_start() {
          let (labels, next) = number(&["ferris", "crab"], 1);
          assert_eq!(labels, ["1. ferris", "2. crab"]);
          assert_eq!(next, 3);
      }

      #[test]
      fn numbering_carries_on() {
          let (first, next) = number(&["a"], 7);
          let (second, last) = number(&["b", "c"], next);
          assert_eq!(first, ["7. a"]);
          assert_eq!(second, ["8. b", "9. c"]);
          assert_eq!(last, 10);
          assert_eq!(number(&[], 4), (Vec::new(), 4));
      }

      #[test]
      fn only_allowed_words() {
          let allowed = vec![String::from("cat"), String::from("dog")];
          let (kept, allowed) = keep_allowed("the cat saw a dog and a cat", allowed);
          assert_eq!(kept, ["cat", "dog", "cat"]);
          assert_eq!(allowed, ["cat", "dog"]);
          let (kept, _) = keep_allowed("no pets here", allowed);
          assert!(kept.is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/labels
    expect: ok
solution: |
  cd /home/learner/lab/crates/labels
  cat > src/lib.rs <<'RS'
  /// Labels each of `words` with a number, counting up from `start`: `"1. ferris"`. Returns the
  /// labels and the next number, the first one not used.
  pub fn number(words: &[&str], start: u32) -> (Vec<String>, u32) {
      let mut next = start;
      let mut label = |word: &str| {
          let text = format!("{next}. {word}");
          next += 1;
          text
      };
      let mut labels = Vec::new();
      for &word in words {
          labels.push(label(word));
      }
      (labels, next)
  }

  /// The words of `text` that are in `allowed`, in order, and `allowed` itself, unchanged, for the
  /// caller to use again.
  pub fn keep_allowed(text: &str, allowed: Vec<String>) -> (Vec<String>, Vec<String>) {
      let is_allowed = |word: &str| allowed.contains(&word.to_string());
      let mut kept = Vec::new();
      for word in text.split_whitespace() {
          if is_allowed(word) {
              kept.push(word.to_string());
          }
      }
      (kept, allowed)
  }
  RS
  cargo build
```
