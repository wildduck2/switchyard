---
id: ownership-rules
title: Ownership rules
summary: "Three rules decide when Rust frees a value. Watch them work with a type that prints when it is dropped: drops at the end of a scope and in reverse order, moves on assignment, on a function call and in a loop, `clone`, the `Copy` types that never move, `drop` to end a value early, and values moved on only one path."
minutes: 45
objectives:
  - State the three ownership rules, and trace when each value is dropped with a `Drop` impl that prints
  - Predict a move on assignment, on a function call and in a loop, and read E0382
  - Tell `Copy` types from types that move, and copy heap data on purpose with `clone`
  - End a value early with `drop`, and predict drops after conditional and partial moves
sources:
  - title: The Rust Programming Language, What Is Ownership?
    url: https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html
  - title: std::ops::Drop
    url: https://doc.rust-lang.org/std/ops/trait.Drop.html
  - title: std::marker::Copy
    url: https://doc.rust-lang.org/std/marker/trait.Copy.html
  - title: std::clone::Clone
    url: https://doc.rust-lang.org/std/clone/trait.Clone.html
  - title: std::mem::drop
    url: https://doc.rust-lang.org/std/mem/fn.drop.html
resources:
  - title: The Rust Reference, Destructors
    url: https://doc.rust-lang.org/reference/destructors.html
    kind: reference
    note: Drop scopes, the order in which variables, fields and temporaries are dropped, and what assignment drops.
  - title: The Rustonomicon, Drop Flags
    url: https://doc.rust-lang.org/nomicon/drop-flags.html
    kind: reference
    note: How a value moved on only some paths is still dropped exactly once.
  - title: Error code E0382
    url: https://doc.rust-lang.org/error_codes/E0382.html
    kind: reference
    note: Use of a moved value, with the ways to fix it.
---

## Three rules

The last lesson ended with heap memory that someone has to give back. Rust gives it back without a garbage collector and without a `free` call in your code. The Book: "Memory is managed through a system of ownership with a set of rules that the compiler checks. If any of the rules are violated, the program won’t compile." There are three:

- Each value in Rust has an owner.
- There can only be one owner at a time.
- When the owner goes out of scope, the value will be dropped.

An owner is usually a variable. A value inside a struct, a tuple or a `Vec` is owned by the value that holds it, which is owned in turn by something else, up to a variable.

**Dropped** means the value's destructor runs. The std docs for `Drop` say what that is: "When a value is no longer needed, Rust will run a “destructor” on that value," and the destructor has two parts, "a call to `Drop::drop` for that value, if this special `Drop` trait is implemented for its type", and "drop glue" which runs the destructors of all the value's fields. A `String`'s destructor gives its heap buffer back to the allocator. An `i32` has nothing to give back, and dropping it does nothing.

A `String` drops silently, so this lesson uses a type that prints when it is dropped. Work in the `ownership` package from the last lesson (run `cargo new ownership` in `~/lab` if you skipped it). Every program here starts with the same seven lines:

```rust
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}
```

- `struct Noisy(char);` makes a new type, `Noisy`, that holds one `char`. `Noisy('a')` makes a value of it, and `.0` reads the `char` back. This kind of struct is a *tuple struct*; [[structs-and-methods]] covers structs.
- `impl Drop for Noisy { … }` gives `Noisy` its own `drop` method, which Rust calls when a `Noisy` is dropped. `Drop` is a *trait*, and [[generics-and-traits]] covers traits; here it is the hook that shows each drop.

## When values are dropped

Make three `Noisy`s, one of them in an inner block:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy('a');
    {
        let b = Noisy('b');
        println!("inner block ends");
    }
    let c = Noisy('c');
    println!("main ends");
}
$ cargo run
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
warning: unused variable: `a`
  --> src/main.rs:10:9
   |
10 |     let a = Noisy('a');
   |         ^ help: if this is intentional, prefix it with an underscore: `_a`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `b`
  --> src/main.rs:12:13
   |
12 |         let b = Noisy('b');
   |             ^ help: if this is intentional, prefix it with an underscore: `_b`

warning: unused variable: `c`
  --> src/main.rs:15:9
   |
15 |     let c = Noisy('c');
   |         ^ help: if this is intentional, prefix it with an underscore: `_c`

warning: `ownership` (bin "ownership") generated 3 warnings (run `cargo fix --bin "ownership" -p ownership` to apply 3 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.51s
     Running `target/debug/ownership`
inner block ends
drop b
main ends
drop c
drop a
```

The three warnings say the variables are never read, which is true, since only their drops matter here. The help line names the fix: a name that starts with `_` tells rustc the variable is unused on purpose.

The output is the third rule at work:

- `b` is declared in the inner block, so the inner block is its scope. It is dropped at that block's `}`, right after `inner block ends`.
- `a` and `c` live until the end of `main`. They are dropped after `main ends`, and **`c` first**. The Reference: "When control flow leaves a drop scope all variables associated to that scope are dropped in reverse order of declaration." The last variable made is the first one dropped, like frames on a stack.

Rename the variables to `_a`, `_b` and `_c`, and the warnings go; the drops stay where they were:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let _a = Noisy('a');
    {
        let _b = Noisy('b');
        println!("inner block ends");
    }
    let _c = Noisy('c');
    println!("main ends");
}
$ cargo run -q
inner block ends
drop b
main ends
drop c
drop a
```

`_a` is an ordinary variable with an ordinary scope. A bare `_` is not a variable at all:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let _ = Noisy('a');
    let _b = Noisy('b');
    println!("main ends");
}
$ cargo run -q
drop a
main ends
drop b
```

`let _ = …` binds nothing, so the new `Noisy` has no owner past the statement and is dropped at its `;`, before `main ends`. The difference matters when a value does its job by staying alive, as the first practice task shows.

## A move

Rule two says one owner at a time. Here is what it costs, in the Book's own example: a `String` assigned to a second variable, and the first one used afterwards.

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("hello");
    let s2 = s1;

    println!("{s1}, world!");
}
$ cargo run
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: borrow of moved value: `s1`
 --> src/main.rs:5:16
  |
2 |     let s1 = String::from("hello");
  |         -- move occurs because `s1` has type `String`, which does not implement the `Copy` trait
3 |     let s2 = s1;
  |              -- value moved here
4 |
5 |     println!("{s1}, world!");
  |                ^^ value borrowed here after move
  |
help: consider cloning the value if the performance cost is acceptable
  |
3 |     let s2 = s1.clone();
  |                ++++++++

warning: unused variable: `s2`
 --> src/main.rs:3:9
  |
3 |     let s2 = s1;
  |         ^^ help: if this is intentional, prefix it with an underscore: `_s2`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0382`.
warning: `ownership` (bin "ownership") generated 1 warning
error: could not compile `ownership` (bin "ownership") due to 1 previous error; 1 warning emitted
```

[E0382](https://doc.rust-lang.org/error_codes/E0382.html) reads as a story in three labels:

- Line 2: "move occurs because `s1` has type `String`, which does not implement the `Copy` trait". Values of most types **move**; the `Copy` types further down are the exception.
- Line 3: "value moved here". `let s2 = s1;` copied `s1`'s pointer, length and capacity into `s2`, and the heap buffer now belongs to `s2`.
- Line 5: "value borrowed here after move". `println!` reads `s1` through a reference, a *borrow*, which is why the title says "borrow of moved value". `s1` holds nothing usable any more.

The help offers `s1.clone()`, which the clone section below explains. The `s2` warning is beside the point: `s2` is never read.

Why not let both variables use the buffer? Then both would own it, and both would free it. The Book: "When `s2` and `s1` go out of scope, they will both try to free the same memory. This is known as a *double free* error". So after `let s2 = s1;`, "Rust considers `s1` as no longer valid. Therefore, Rust doesn’t need to free anything when `s1` goes out of scope."

```diagram string-move
After `let s2 = s1;`: `s2` holds the pointer, length and capacity, and owns the buffer. `s1` is still a name in the code, but it cannot be read and is not dropped.
```

Copying the three fields and leaving the heap alone would be a *shallow copy* in other languages. "But because Rust also invalidates the first variable, instead of being called a shallow copy, it’s known as a *move*." It follows that "Rust will never automatically create “deep” copies of your data", so a plain assignment is always cheap.

`Noisy` shows the same thing at run time: move it, and it is dropped once.

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy('a');
    let b = a;
    println!("moved {} into b", b.0);
}
$ cargo run -q
moved a into b
drop a
```

Two variables, one value, one `drop a`: when `main` ends, `b` drops it, and `a`, moved, has nothing to drop.

## Assigning drops the old value

A new value assigned to a variable that already holds one replaces it, and the old one is dropped on the spot:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let mut x = Noisy('x');
    x = Noisy('y');
    println!("x is now {}", x.0);
}
$ cargo run
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
warning: value assigned to `x` is never read
  --> src/main.rs:10:17
   |
10 |     let mut x = Noisy('x');
   |                 ^^^^^^^^^^ this value is reassigned later and never used
11 |     x = Noisy('y');
   |     - `x` is overwritten here before the previous value is read
   |
   = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

warning: `ownership` (bin "ownership") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.30s
     Running `target/debug/ownership`
drop x
x is now y
drop y
```

`drop x` comes before `x is now y`: the assignment dropped `x`'s first value. The Book: "When you assign a completely new value to an existing variable, Rust will call `drop` and free the original value’s memory immediately." The warning, `unused_assignments`, points out that `Noisy('x')` was made and thrown away unread.

## Moves into and out of functions

"Passing a variable to a function will move or copy, just as assignment does." A parameter is a variable of the called function, so a value passed to it is owned by the function and dropped when the function ends:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let n = Noisy('n');
    consume(n);
    let k = 5;
    copy_it(k);
    println!("main still has k = {k}");
}

fn consume(n: Noisy) {
    println!("consume got {}", n.0);
}

fn copy_it(k: i32) {
    println!("copy_it got {k}");
}
$ cargo run -q
consume got n
drop n
copy_it got 5
main still has k = 5
```

`drop n` is printed when `consume` returns, not at the end of `main`: `consume`'s parameter owned it. `k` is an `i32`, which is `Copy`, so `copy_it` got a copy and `main` still has `k`.

Use a `String` after passing it, as in the Book's `takes_ownership`:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello");
    takes_ownership(s);
    println!("{s}");
}

fn takes_ownership(some_string: String) {
    println!("{some_string}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: borrow of moved value: `s`
 --> src/main.rs:4:16
  |
2 |     let s = String::from("hello");
  |         - move occurs because `s` has type `String`, which does not implement the `Copy` trait
3 |     takes_ownership(s);
  |                     - value moved here
4 |     println!("{s}");
  |                ^ value borrowed here after move
  |
note: consider changing this parameter type in function `takes_ownership` to borrow instead if owning the value isn't necessary
 --> src/main.rs:7:33
  |
7 | fn takes_ownership(some_string: String) {
  |    ---------------              ^^^^^^ this parameter takes ownership of the value
  |    |
  |    in this function
help: consider cloning the value if the performance cost is acceptable
  |
3 |     takes_ownership(s.clone());
  |                      ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The same E0382, with a new note: the parameter type `String` "takes ownership of the value", and the function could *borrow* instead. That is the next lesson. Without borrowing, the way to keep a value is to have the function give it back. A return value moves out to the caller:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let n = make('m');
    let n = pass_through(n);
    println!("main has {}", n.0);
}

fn make(name: char) -> Noisy {
    println!("make {name}");
    Noisy(name)
}

fn pass_through(n: Noisy) -> Noisy {
    println!("pass_through has {}", n.0);
    n
}
$ cargo run -q
make m
pass_through has m
main has m
drop m
```

One `Noisy`, three owners in turn: `make` creates it and returns it, `main`'s first `n` passes it to `pass_through`, which returns it to `main`'s second `n` (a shadowing `let`). It is dropped once, at the end of `main`. To hand back a result *and* the value, return a tuple, as the Book's `calculate_length` does:

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("hello");

    let (s2, len) = calculate_length(s1);

    println!("The length of '{s2}' is {len}.");
}

fn calculate_length(s: String) -> (String, usize) {
    let length = s.len();

    (s, length)
}
$ cargo run -q
The length of 'hello' is 5.
```

It works, and the Book calls it what it is: "taking ownership and then returning ownership with every function is a bit tedious." References remove the tedium in the next lesson.

## `clone`: a deep copy on purpose

When you do want two independent `String`s, ask for it. `clone` makes a new heap buffer and copies the bytes into it:

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("hello");
    let s2 = s1.clone();
    println!("s1 = {s1} at {:p}, s2 = {s2} at {:p}", s1.as_ptr(), s2.as_ptr());
}
$ cargo run -q
s1 = hello at 0xaaaad3485d50, s2 = hello at 0xaaaad3485d70
```

Two buffers, 32 bytes apart on the heap, each with its own owner; both variables stay usable, and each frees its own buffer. The cost is an allocation and a copy of every byte, which for a large `String` or `Vec` is real work. The Book: "When you see a call to `clone`, you know that some arbitrary code is being executed and that code may be expensive."

`clone` is a method of the `Clone` trait, and only types that implement it have one. `Noisy` does not:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy('a');
    let b = a.clone();
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0599]: no method named `clone` found for struct `Noisy` in the current scope
  --> src/main.rs:11:15
   |
 1 | struct Noisy(char);
   | ------------ method `clone` not found for this struct
...
11 |     let b = a.clone();
   |               ^^^^^ method not found in `Noisy`
   |
   = help: items from traits can only be used if the trait is implemented and in scope
   = note: the following trait defines an item `clone`, perhaps you need to implement it:
           candidate #1: `Clone`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0599](https://doc.rust-lang.org/error_codes/E0599.html) is "no method named … found", and the note names the trait that would provide one. `String`, `Vec` and most standard types implement `Clone`; your own types do when you derive it, as the next section does.

## `Copy` types do not move

Integers have been assigned and passed around since [[common-concepts]] with no moves at all:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let y = x;
    let pair = (1, 2.5);
    let other = pair;
    let digits = [1, 2, 3];
    let more = digits;
    println!("{x} {y} {pair:?} {other:?} {digits:?} {more:?}");
}
$ cargo run -q
5 5 (1, 2.5) (1, 2.5) [1, 2, 3] [1, 2, 3]
```

These types implement **`Copy`**. The Book: "If a type implements the `Copy` trait, variables that use it do not move, but rather are trivially copied, making them still valid after assignment to another variable." All the integer types, `bool`, the floating-point types and `char` are `Copy`, and so are tuples and arrays whose elements are all `Copy`. A copy is the same bit-for-bit duplicate a move makes; the std docs put the difference plainly: "the only difference is whether you are allowed to access `x` after the assignment."

One `String` in a tuple is enough to make the whole tuple move:

```console runnable
$ cat src/main.rs
fn main() {
    let entry = (1, String::from("one"));
    let copy = entry;
    println!("{entry:?} {copy:?}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: borrow of moved value: `entry`
 --> src/main.rs:4:16
  |
2 |     let entry = (1, String::from("one"));
  |         ----- move occurs because `entry` has type `(i32, String)`, which does not implement the `Copy` trait
3 |     let copy = entry;
  |                ----- value moved here
4 |     println!("{entry:?} {copy:?}");
  |                ^^^^^ value borrowed here after move
  |
help: consider cloning the value if the performance cost is acceptable
  |
3 |     let copy = entry.clone();
  |                     ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

Your own type can be `Copy` too. `#[derive(Clone, Copy)]` above a struct asks the compiler to write both implementations; `Clone` has to come with it, because every `Copy` type must also be `Clone`:

```console runnable
$ cat src/main.rs
#[derive(Clone, Copy)]
struct Meters(f64);

fn main() {
    let a = Meters(1.5);
    let b = a;
    println!("a = {}, b = {}", a.0, b.0);
}
$ cargo run -q
a = 1.5, b = 1.5
```

The derive is allowed only when every field is `Copy`. A field that owns heap memory is refused:

```console runnable
$ cat src/main.rs
#[derive(Clone, Copy)]
struct Label(String);

fn main() {
    let a = Label(String::from("exit"));
    let b = a;
    println!("{} {}", a.0, b.0);
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0204]: the trait `Copy` cannot be implemented for this type
 --> src/main.rs:2:8
  |
1 | #[derive(Clone, Copy)]
  |                 ---- in this derive macro expansion
2 | struct Label(String);
  |        ^^^^^ ------ this field does not implement `Copy`

For more information about this error, try `rustc --explain E0204`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0204](https://doc.rust-lang.org/error_codes/E0204.html) points at the field. A bitwise copy of `Label` would copy the `String`'s pointer, and the two copies would free one buffer twice: the double free again. A type with its own `Drop` is refused for the same reason, even when its fields are all `Copy`:

```console runnable
$ cat src/main.rs
#[derive(Clone, Copy)]
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy('a');
    let b = a;
    println!("{} {}", a.0, b.0);
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0184]: the trait `Copy` cannot be implemented for this type; the type has a destructor
 --> src/main.rs:2:8
  |
1 | #[derive(Clone, Copy)]
  |                 ---- in this derive macro expansion
2 | struct Noisy(char);
  |        ^^^^^ `Copy` not allowed on types with destructors
  |
note: destructor declared here
 --> src/main.rs:5:5
  |
5 |     fn drop(&mut self) {
  |     ^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0184`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The std docs give the rule behind [E0184](https://doc.rust-lang.org/error_codes/E0184.html): "any type implementing `Drop` can’t be `Copy`, because it’s managing some resource besides its own `size_of::<T>` bytes." Copy and drop are opposites: a `Copy` value can be duplicated freely because there is nothing to clean up.

## A move inside a loop

A value moved in a loop's body is gone by the second pass:

```console runnable
$ cat src/main.rs
fn main() {
    let greeting = String::from("hi");
    for _ in 0..3 {
        shout(greeting);
    }
}

fn shout(s: String) {
    println!("{}!", s.to_uppercase());
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: use of moved value: `greeting`
 --> src/main.rs:4:15
  |
2 |     let greeting = String::from("hi");
  |         -------- move occurs because `greeting` has type `String`, which does not implement the `Copy` trait
3 |     for _ in 0..3 {
  |     ------------- inside of this loop
4 |         shout(greeting);
  |               ^^^^^^^^ value moved here, in previous iteration of loop
  |
note: consider changing this parameter type in function `shout` to borrow instead if owning the value isn't necessary
 --> src/main.rs:8:13
  |
8 | fn shout(s: String) {
  |    -----    ^^^^^^ this parameter takes ownership of the value
  |    |
  |    in this function
help: consider cloning the value if the performance cost is acceptable
  |
4 |         shout(greeting.clone());
  |                       ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

This time the title says "use of moved value", since the second pass would move `greeting` again rather than read it, and the label says where it went: "value moved here, in previous iteration of loop". Cloning works, at the price of one copy per pass. Borrowing, again, is the better fix.

## Dropping a value early

A value lives until the end of its owner's scope even when the code is done with it. To end it sooner, pass it to `drop`:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy('a');
    let b = Noisy('b');
    drop(a);
    println!("a is gone, b is {}", b.0);
}
$ cargo run -q
drop a
a is gone, b is b
drop b
```

`drop` is in the prelude, and there is nothing special about it. The std docs: "This function is not magic; it is literally defined as `pub fn drop<T>(_x: T) {}`". It takes its argument by value, so the value moves into it, and its empty body ends, which drops the value. Everything this lesson said about moves explains it.

Calling the `drop` *method* from the `Drop` trait yourself is refused:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy('a');
    a.drop();
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0040]: explicit use of destructor method
  --> src/main.rs:11:7
   |
11 |     a.drop();
   |       ^^^^ explicit destructor calls not allowed
   |
help: consider using `drop` function
   |
11 -     a.drop();
11 +     drop(a);
   |

For more information about this error, try `rustc --explain E0040`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0040](https://doc.rust-lang.org/error_codes/E0040.html) exists because `Drop::drop` takes `&mut self`: it does not take the value, so after `a.drop()` the variable `a` would still be there, already cleaned up, and Rust would drop it a second time at the end of `main`. The `drop` *function* takes the value, so it cannot be used again:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy('a');
    drop(a);
    println!("{}", a.0);
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: borrow of moved value: `a`
  --> src/main.rs:12:20
   |
10 |     let a = Noisy('a');
   |         - move occurs because `a` has type `Noisy`, which does not implement the `Copy` trait
11 |     drop(a);
   |          - value moved here
12 |     println!("{}", a.0);
   |                    ^^^ value borrowed here after move
   |
note: if `Noisy` implemented `Clone`, you could clone the value
  --> src/main.rs:1:1
   |
 1 | struct Noisy(char);
   | ^^^^^^^^^^^^ consider implementing `Clone` for this type
...
11 |     drop(a);
   |          - you could clone this value

For more information about this error, try `rustc --explain E0382`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

A use-after-free, the bug that crashes programs in other languages, is a compile error here, and it is the same E0382 as every other use after a move.

## Moved on one path

A value can be moved in one branch of an `if` and kept in the other. Which branch runs is known only when the program runs, so here the choice comes from the command line: `std::env::args().nth(1)` is the program's first argument, and `give_away` is `true` when that argument is `yes`. Anything after `--` in `cargo run` is passed to the program:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let give_away = std::env::args().nth(1) == Some(String::from("yes"));
    let n = Noisy('n');
    if give_away {
        consume(n);
    }
    println!("main ends");
}

fn consume(n: Noisy) {
    println!("consume got {}", n.0);
}
$ cargo run -q -- yes
consume got n
drop n
main ends
$ cargo run -q -- no
main ends
drop n
```

Either way `n` is dropped exactly once: inside `consume` when it was moved there, at the end of `main` when it was not. For a case like this the compiler keeps a hidden flag beside `n`. The Rustonomicon: "As a variable becomes initialized and uninitialized, a drop flag for that variable is toggled. When a variable might need to be dropped, this flag is evaluated to determine if it should be dropped."

That flag is for dropping only. *Using* `n` after the `if` is refused, because on one path it is gone:

```console runnable
$ cat src/main.rs
struct Noisy(char);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let give_away = std::env::args().nth(1) == Some(String::from("yes"));
    let n = Noisy('n');
    if give_away {
        consume(n);
    }
    println!("main still has {}", n.0);
}

fn consume(n: Noisy) {
    println!("consume got {}", n.0);
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: borrow of moved value: `n`
  --> src/main.rs:15:35
   |
11 |     let n = Noisy('n');
   |         - move occurs because `n` has type `Noisy`, which does not implement the `Copy` trait
12 |     if give_away {
13 |         consume(n);
   |                 - value moved here
14 |     }
15 |     println!("main still has {}", n.0);
   |                                   ^^^ value borrowed here after move
   |
note: consider changing this parameter type in function `consume` to borrow instead if owning the value isn't necessary
  --> src/main.rs:18:15
   |
18 | fn consume(n: Noisy) {
   |    -------    ^^^^^ this parameter takes ownership of the value
   |    |
   |    in this function
note: if `Noisy` implemented `Clone`, you could clone the value
  --> src/main.rs:1:1
   |
 1 | struct Noisy(char);
   | ^^^^^^^^^^^^ consider implementing `Clone` for this type
...
13 |         consume(n);
   |                 - you could clone this value

For more information about this error, try `rustc --explain E0382`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The checker does not run the program to see which branch is taken. A value that *might* have moved counts as moved.

## Moving part of a value

A field can move out on its own. The rest of the value stays usable, but not the whole:

```console runnable
$ cat src/main.rs
fn main() {
    let pair = (String::from("left"), String::from("right"));
    let left = pair.0;
    println!("{left} {}", pair.1);
    println!("{pair:?}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: borrow of partially moved value: `pair`
 --> src/main.rs:5:16
  |
3 |     let left = pair.0;
  |                ------ value partially moved here
4 |     println!("{left} {}", pair.1);
  |                ^^^^ value borrowed here after partial move
  |
  = note: partial move occurs because `pair.0` has type `String`, which does not implement the `Copy` trait

For more information about this error, try `rustc --explain E0382`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

Line 4 compiles: `pair.1` was never moved. Line 5 asks for all of `pair`, and half of it now belongs to `left`. At the end of `main`, Rust drops `left` and `pair.1`, each once; the Reference: "If a variable has been partially initialized, only its initialized fields are dropped."

## Check yourself

```quiz
id: drop-order
question: "`main` is `let _x = Noisy('x'); let _y = Noisy('y'); { let _z = Noisy('z'); } println!(\"end\");` and nothing more. In which order does it print?"
options:
  - text: "drop z, end, drop y, drop x"
    correct: true
  - text: "end, drop x, drop y, drop z"
    why: "`_z`'s scope is the inner block, so it is dropped at that block's `}`, before `end`. And locals are dropped in reverse order of declaration, `_y` before `_x`."
  - text: "drop z, end, drop x, drop y"
    why: "Variables in one scope are dropped in reverse order of declaration: `_y` was made last, so it goes first."
explain: "Each value is dropped when its owner's scope ends, and the variables of one scope go last-made first."
```

```quiz
id: let-underscore
question: "`let _ = Noisy('a'); println!(\"hi\");` What is printed first?"
options:
  - text: "drop a"
    correct: true
  - text: "hi"
    why: "That would be true for `let _a = …`, an ordinary variable that lives to the end of the scope. `_` binds nothing, so the value is dropped at the end of its statement."
  - text: "Only `hi`: a value bound to `_` is never dropped"
    why: "Every value is dropped once. With no variable to own it, this one is dropped at once, at the `;`."
explain: "`_a` is a variable with a quiet name; `_` is not a variable at all."
```

```quiz
id: what-moves
question: "Which of these leaves `a` usable after `let b = a;`?"
options:
  - text: "`let a = (7, 'q', true);`"
    correct: true
  - text: "`let a = (7, String::from(\"q\"));`"
    why: "A tuple is `Copy` only if every element is. `String` is not, so the tuple moves."
  - text: "`let a = vec![7];`"
    why: "A `Vec` owns a heap buffer, so it moves, like a `String`."
  - text: "`let a = Noisy('q');`"
    why: "`Noisy` implements `Drop`, and a type with a destructor can never be `Copy`."
explain: "Integers, floats, `bool`, `char`, and tuples and arrays of them are `Copy`. Anything that owns heap memory or has a `Drop` impl moves."
```

```quiz
id: clone-cost
question: "`let t = s.clone();` where `s` is a `String` holding 1 MB of text. What does it do?"
options:
  - text: "Allocates a new 1 MB buffer, copies the text into it, and gives `t` its own pointer, length and capacity"
    correct: true
  - text: "Copies the pointer, length and capacity, so `s` and `t` share the buffer"
    why: "Two owners of one buffer would both free it, the double free ownership prevents. `clone` makes a second buffer."
  - text: "Moves `s` into `t`"
    why: "That is what `let t = s;` does. `clone` leaves `s` usable."
explain: "A move is always cheap; a clone of heap data costs an allocation and a copy, which is why Rust makes you write it."
```

```quiz
id: reassign
question: "`let mut x = Noisy('x'); x = Noisy('y'); println!(\"after\");` When is `drop x` printed?"
options:
  - text: "At the assignment, before `after`"
    correct: true
  - text: "At the end of `main`, after `drop y`"
    why: "Assignment drops the value the variable held. Nothing owns `Noisy('x')` after it, so it cannot wait for the end of the scope."
  - text: "Never; the first value is leaked"
    why: "Rust drops the old value when a new one is assigned. Leaking takes an explicit call such as `std::mem::forget`."
explain: "Assigning to a variable that holds a value drops the old value first."
```

```quiz
id: maybe-moved
question: "`let n = Noisy('n'); if flag { consume(n); }` and nothing else uses `n`. When `flag` is false, when is `n` dropped?"
options:
  - text: "At the end of the scope `n` was declared in"
    correct: true
  - text: "Never, since the compiler cannot know whether it moved"
    why: "The compiler keeps a drop flag for `n` and checks it at the end of the scope, so the value is dropped exactly once on either path."
  - text: "At the end of the `if`"
    why: "The `if` without `else` does nothing when `flag` is false; `n` is still owned by the outer scope."
explain: "A value moved on some paths is dropped where it went on those paths, and where its variable ends on the others. Reading it after the `if` is E0382."
```

```command
id: explain-e0382
question: Print rustc's full explanation of the use-after-move error, E0382.
accept: [rustc --explain E0382]
pattern: '^rustc --explain E0382$'
placeholder: rustc …
```

## Practice

```task
id: unlock-early
title: Unlock before reading
goal: |
  `~/lab/own/report` takes a lock, writes, reads and finishes, and the lock is released only when `main` ends. Release it right after the writing, so that the program prints `lock a`, `writing`, `unlock a`, `reading` and `done`, one per line. Keep `lock('a')` and the three `println!` lines, and leave no warnings.
hints:
  - "Run it first: `unlock a` is printed after `done`, when `guard` goes out of scope at the end of `main`."
  - "`let _ = lock('a');` drops the lock at once, before `writing`. The lock has to stay alive until the writing is done."
  - "`drop(guard);` between `writing` and `reading` ends it there, and it also reads `guard`, so the unused-variable warning goes."
folder: /home/learner/lab/own/report
setup: |
  @include shared/rules.sh
checks:
  - name: cargo run prints the lock released after writing
    run: sy-run /home/learner/lab/own/report
    expect: |-
      lock a
      writing
      unlock a
      reading
      done
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/own/report
    expect: no warnings
solution: |
  cd /home/learner/lab/own/report
  sed -i 's/    println!("reading");/    drop(guard);\n    println!("reading");/' src/main.rs
  cargo run
```

```task
id: keep-the-names
title: Keep the names
goal: |
  `~/lab/own/shout` passes `names` to `upper` and then prints it, and fails with E0382. Without changing `upper`, make it print `Ada, Grace -> ADA, GRACE`.
hints:
  - "`upper(names)` moves the `String` into `upper`'s parameter, so `names` is gone when `println!` reads it."
  - "The compiler's help line shows the fix this lesson covers: give `upper` a copy of its own."
folder: /home/learner/lab/own/shout
setup: |
  @include shared/rules.sh
checks:
  - name: cargo run prints Ada, Grace -> ADA, GRACE
    run: sy-run /home/learner/lab/own/shout
    expect: Ada, Grace -> ADA, GRACE
  - name: upper still takes a String
    run: "grep -c -F 'fn upper(s: String) -> String' /home/learner/lab/own/shout/src/main.rs"
    match: '^[1-9]'
solution: |
  cd /home/learner/lab/own/shout
  sed -i 's/upper(names)/upper(names.clone())/' src/main.rs
  cargo run
```

```task
id: copy-point
title: A point that copies
goal: |
  `~/lab/own/point` shifts a `Point` and prints where it started and where it ended, but `shift` takes the `Point` by value, so `start` has moved by the time it is printed. A pair of `i32`s is cheap to copy: make `Point` a `Copy` type, without changing `main` or `shift`, so that it prints `Point(1, 2) -> Point(4, 2)`.
hints:
  - "`#[derive(Debug)]` above the struct already writes one trait for it. Others can be listed in the same derive."
  - "`Copy` needs `Clone` beside it, and both fields, `i32`s, are `Copy`, so the derive is allowed."
folder: /home/learner/lab/own/point
setup: |
  @include shared/rules.sh
checks:
  - name: cargo run prints Point(1, 2) -> Point(4, 2)
    run: sy-run /home/learner/lab/own/point
    expect: Point(1, 2) -> Point(4, 2)
  - name: Point derives Copy
    run: grep -c -E '^#\[derive\(.*\bCopy\b' /home/learner/lab/own/point/src/main.rs
    match: '^[1-9]'
  - name: main still passes start by value
    run: grep -c -F 'let end = shift(start, 3);' /home/learner/lab/own/point/src/main.rs
    match: '^[1-9]'
solution: |
  cd /home/learner/lab/own/point
  sed -i 's/#\[derive(Debug)\]/#[derive(Debug, Clone, Copy)]/' src/main.rs
  cargo run
```
