---
id: lifetime-annotations
title: "Lifetime annotations"
summary: "Where lifetimes are written and declared, with the two mistakes rustc catches there (E0261 and the parameter order), and what `'a` means at a call: a region of the caller's code, through which every borrow tied to it stays alive, mutable ones included. Then the two errors no annotation can fix. E0515 is a reference to data the function made, and E0597 is a result used after the data it borrows is gone. Both are fixed by changing what the function returns or how it's called."
minutes: 40
objectives:
  - "Write `&'a T` and `&'a mut T`, declare lifetimes before type parameters, and read E0261"
  - "Read `'a` at a call as a region of the caller's code, and predict E0502 and E0499 from it with mutable references"
  - "Fix E0515 by returning an owned value, and explain why no lifetime, not even `'static`, can fix it"
  - "Fix E0597 at a call by using the result sooner or by returning owned data, and explain why splitting `'a` into `'a` and `'b` doesn't"
  - "Choose a function's return type from where its result comes from: part of an input, or new data"
sources:
  - title: The Rust Programming Language, Validating References with Lifetimes
    url: https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html
  - title: Rust error codes, E0261
    url: https://doc.rust-lang.org/error_codes/E0261.html
  - title: Rust error codes, E0515
    url: https://doc.rust-lang.org/error_codes/E0515.html
  - title: Rust error codes, E0597
    url: https://doc.rust-lang.org/error_codes/E0597.html
resources:
  - title: Rust by Example, Functions
    url: https://doc.rust-lang.org/rust-by-example/scope/lifetime/fn.html
    kind: guide
    note: "Functions with lifetimes in their signatures, including `&'a mut` and a reference that can't be returned."
  - title: Clippy, needless_lifetimes
    url: https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_lifetimes
    kind: reference
    note: "The lint that flags lifetimes the compiler would have filled in by itself, the subject of the next lesson."
---

## Where lifetimes are written

The Book lists the three ways a reference's type can be written:

```rust
&i32        // a reference
&'a i32     // a reference with an explicit lifetime
&'a mut i32 // a mutable reference with an explicit lifetime
```

"The names of lifetime parameters must start with an apostrophe (`'`) and are usually all lowercase and very short, like generic types." The lifetime goes after the `&`, and `mut`, if any, after the lifetime. A new package, `regions`, with one function of each kind:

```console runnable
$ cargo new regions
    Creating binary (application) `regions` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn first<'a>(items: &'a [i32]) -> &'a i32 {
    &items[0]
}

fn first_mut<'a>(items: &'a mut [i32]) -> &'a mut i32 {
    &mut items[0]
}

fn main() {
    let mut numbers = vec![3, 1, 4];
    println!("{}", first(&numbers));
    *first_mut(&mut numbers) = 30;
    println!("{numbers:?}");
}
$ cargo run -q
3
[30, 1, 4]
```

- `first` returns a shared reference into the slice it borrows, `&items[0]`, and `first_mut` a mutable one, `&mut items[0]`, both tied to their parameter by `'a`.
- `*first_mut(&mut numbers) = 30` writes through the returned `&mut i32`, so the vector's first number is now 30.

They compile and run. Clippy has something to say, though:

```console runnable
$ cargo clippy -q
warning: the following explicit lifetimes could be elided: 'a
 --> src/main.rs:1:10
  |
1 | fn first<'a>(items: &'a [i32]) -> &'a i32 {
  |          ^^          ^^            ^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_lifetimes
  = note: `#[warn(clippy::needless_lifetimes)]` on by default
help: elide the lifetimes
  |
1 - fn first<'a>(items: &'a [i32]) -> &'a i32 {
1 + fn first(items: &[i32]) -> &i32 {
  |

warning: the following explicit lifetimes could be elided: 'a
 --> src/main.rs:5:14
  |
5 | fn first_mut<'a>(items: &'a mut [i32]) -> &'a mut i32 {
  |              ^^          ^^                ^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_lifetimes
help: elide the lifetimes
  |
5 - fn first_mut<'a>(items: &'a mut [i32]) -> &'a mut i32 {
5 + fn first_mut(items: &mut [i32]) -> &mut i32 {
  |
```

- "the following explicit lifetimes could be elided: `'a`": the compiler would fill in the same lifetimes by itself. `^^` marks each `'a` it means: the declaration and both uses.
- `clippy::needless_lifetimes` is on by default, and its suggestion is the signature without any lifetime: `fn first(items: &[i32]) -> &i32`.

With one reference in, the output can only borrow from it, as the last lesson's `trimmed` showed, so writing `'a` adds nothing. The next lesson gives the rules for when the compiler fills them in; this one writes them out, to see what they say.

## Declaring them

A lifetime is declared in the angle brackets before it's used, like a type parameter. Use it without declaring it:

```console runnable
$ cat src/main.rs
fn first(items: &'a [i32]) -> &'a i32 {
    &items[0]
}

fn main() {
    let numbers = vec![3, 1, 4];
    println!("{}", first(&numbers));
}
$ cargo build
   Compiling regions v0.1.0 (/home/learner/lab/regions)
error[E0261]: use of undeclared lifetime name `'a`
 --> src/main.rs:1:18
  |
1 | fn first(items: &'a [i32]) -> &'a i32 {
  |                  ^^ undeclared lifetime
  |
help: consider introducing lifetime `'a` here
  |
1 | fn first<'a>(items: &'a [i32]) -> &'a i32 {
  |         ++++

error[E0261]: use of undeclared lifetime name `'a`
 --> src/main.rs:1:32
  |
1 | fn first(items: &'a [i32]) -> &'a i32 {
  |                                ^^ undeclared lifetime
  |
help: consider introducing lifetime `'a` here
  |
1 | fn first<'a>(items: &'a [i32]) -> &'a i32 {
  |         ++++

For more information about this error, try `rustc --explain E0261`.
error: could not compile `regions` (bin "regions") due to 2 previous errors
```

- [E0261](https://doc.rust-lang.org/error_codes/E0261.html), "use of undeclared lifetime name `'a`", once for each use: line 1, column 18, and line 1, column 32.
- "consider introducing lifetime `'a` here", with `++++` under the `<'a>` to add after `first`.

Lifetimes and type parameters share one list, and the lifetimes come first:

```console runnable
$ cat src/main.rs
fn nth<T, 'a>(items: &'a [T], n: usize) -> &'a T {
    &items[n]
}

fn main() {
    let words = ["fig", "kiwi", "plum"];
    println!("{}", nth(&words, 2));
}
$ cargo build
   Compiling regions v0.1.0 (/home/learner/lab/regions)
error: lifetime parameters must be declared prior to type and const parameters
 --> src/main.rs:1:11
  |
1 | fn nth<T, 'a>(items: &'a [T], n: usize) -> &'a T {
  |       ----^^- help: reorder the parameters: lifetimes, then consts and types: `<'a, T>`

error: could not compile `regions` (bin "regions") due to 1 previous error
```

- No error code this time, only the rule: "lifetime parameters must be declared prior to type and const parameters".
- The help gives the order, "lifetimes, then consts and types", and the fix: `<'a, T>`.

Names longer than `'a` are allowed, and useful when a function has several. `'text` here names the text `before` slices:

```console runnable
$ cat src/main.rs
fn before<'text>(text: &'text str, sep: &str) -> &'text str {
    match text.find(sep) {
        Some(i) => &text[..i],
        None => text,
    }
}

fn main() {
    let line = String::from("user=ferris");
    println!("{}", before(&line, "="));
}
$ cargo run -q
user
```

Any name that's an identifier after the apostrophe works. `'static` is taken: it's the lifetime of the whole program, as in the last lesson.

## A region of the caller's code

The last lesson read `'a` at a call as the part of the caller where the result is used, which every argument tied to `'a` must outlive. The same region also says how long each argument stays borrowed, and with mutable references that's the part that bites. `larger` returns a mutable reference to the larger of two numbers:

```console runnable
$ cat src/main.rs
fn larger<'a>(a: &'a mut i32, b: &'a mut i32) -> &'a mut i32 {
    if *a >= *b { a } else { b }
}

fn main() {
    let mut x = 3;
    let mut y = 7;
    let big = larger(&mut x, &mut y);
    *big += 10;
    println!("x = {x}, y = {y}");
}
$ cargo run -q
x = 3, y = 17
```

- `larger(&mut x, &mut y)` returns `b`, a reference to `y`, because 7 is larger than 3.
- `*big += 10` adds 10 through that reference, so `y` is 17 and `x` is still 3.
- `big` is last used on line 9, so `'a`, the region, ends there, and the `println!` can read `x` and `y` again.

Read `x` while `big` is still to be used:

```console runnable
$ cat src/main.rs
fn larger<'a>(a: &'a mut i32, b: &'a mut i32) -> &'a mut i32 {
    if *a >= *b { a } else { b }
}

fn main() {
    let mut x = 3;
    let mut y = 7;
    let big = larger(&mut x, &mut y);
    println!("x is {x}");
    *big += 10;
    println!("x = {x}, y = {y}");
}
$ cargo build
   Compiling regions v0.1.0 (/home/learner/lab/regions)
error[E0502]: cannot borrow `x` as immutable because it is also borrowed as mutable
  --> src/main.rs:9:21
   |
 8 |     let big = larger(&mut x, &mut y);
   |                      ------ mutable borrow occurs here
 9 |     println!("x is {x}");
   |                     ^ immutable borrow occurs here
10 |     *big += 10;
   |     ---------- mutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `regions` (bin "regions") due to 1 previous error
```

- [E0502](https://doc.rust-lang.org/error_codes/E0502.html), "cannot borrow `x` as immutable because it is also borrowed as mutable", from [[ownership]].
- "mutable borrow occurs here" is `&mut x` in the call on line 8. "mutable borrow later used here" is `*big += 10` on line 10.
- The signature ties `big` to both arguments, so `x` stays mutably borrowed from line 8 to `big`'s last use on line 10. That's `'a` at this call. The `println!` on line 9 is inside it.

At run time `big` points to `y`, and reading `x` would be harmless. As with Listing 10-23, the compiler goes by the signature: `big` may point to either, so both are borrowed for all of `'a`. Move the `println!` after `big`'s last use, as the first version had it, and `'a` ends before it.

## E0515: an annotation can't make data last

Some errors look like a missing annotation, and aren't. `full_name` builds a new `String` from its arguments and tries to return a reference to it:

```console runnable
$ cat src/main.rs
fn full_name<'a>(first: &'a str, last: &'a str) -> &'a str {
    let name = format!("{first} {last}");
    &name
}

fn main() {
    println!("{}", full_name("Grace", "Hopper"));
}
$ cargo build
   Compiling regions v0.1.0 (/home/learner/lab/regions)
error[E0515]: cannot return reference to local variable `name`
 --> src/main.rs:3:5
  |
3 |     &name
  |     ^^^^^ returns a reference to data owned by the current function

For more information about this error, try `rustc --explain E0515`.
error: could not compile `regions` (bin "regions") due to 1 previous error
```

- [E0515](https://doc.rust-lang.org/error_codes/E0515.html), "cannot return reference to local variable `name`". `name` is the `String` that `format!` made, and it's dropped when `full_name` returns.
- "returns a reference to data owned by the current function": the result would point into freed memory, the dangling reference [[ownership]] refused.

The signature claims that the result borrows from `first` or `last`, and the body breaks that: the text is new, made in the function. A different lifetime doesn't help, not even the longest one:

```console runnable
$ cat src/main.rs
fn full_name(first: &str, last: &str) -> &'static str {
    let name = format!("{first} {last}");
    &name
}

fn main() {
    println!("{}", full_name("Grace", "Hopper"));
}
$ cargo build
   Compiling regions v0.1.0 (/home/learner/lab/regions)
error[E0515]: cannot return reference to local variable `name`
 --> src/main.rs:3:5
  |
3 |     &name
  |     ^^^^^ returns a reference to data owned by the current function

For more information about this error, try `rustc --explain E0515`.
error: could not compile `regions` (bin "regions") due to 1 previous error
```

The same error, word for word. The Book: "There is no way we can specify lifetime parameters that would change the dangling reference, and Rust won't let us create a dangling reference. In this case, the best fix would be to return an owned data type rather than a reference so that the calling function is then responsible for cleaning up the value."

```console runnable
$ cat src/main.rs
fn full_name(first: &str, last: &str) -> String {
    format!("{first} {last}")
}

fn main() {
    let name;
    {
        let first = String::from("Grace");
        name = full_name(&first, "Hopper");
    }
    println!("{name}");
}
$ cargo run -q
Grace Hopper
```

- `-> String`, and `format!`'s result is returned whole: the caller owns the text, and no lifetime is needed, because nothing is borrowed.
- The caller drops `first` before printing `name`, and that's fine: `name` doesn't borrow from `first`.

## E0597: an annotation can't lengthen a borrow

Back to Listing 10-23, the caller that prints `result` after `string2` is gone. It may look like the fault is the one `'a`, shared by both parameters, and that a separate lifetime for `y` would free `string2`:

```console runnable
$ cat src/main.rs
fn longest<'a, 'b>(x: &'a str, y: &'b str) -> &'a str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let string1 = String::from("long string is long");
    let result;
    {
        let string2 = String::from("xyz");
        result = longest(string1.as_str(), string2.as_str());
    }
    println!("The longest string is {result}");
}
$ cargo build
   Compiling regions v0.1.0 (/home/learner/lab/regions)
error: lifetime may not live long enough
 --> src/main.rs:2:39
  |
1 | fn longest<'a, 'b>(x: &'a str, y: &'b str) -> &'a str {
  |            --  -- lifetime `'b` defined here
  |            |
  |            lifetime `'a` defined here
2 |     if x.len() > y.len() { x } else { y }
  |                                       ^ function was supposed to return data with lifetime `'a` but it is returning data with lifetime `'b`
  |
  = help: consider adding the following bound: `'b: 'a`

error: could not compile `regions` (bin "regions") due to 1 previous error
```

- "lifetime may not live long enough", an error without a code, from the borrow checker. The arrows name the two lifetimes: "lifetime `'a` defined here", "lifetime `'b` defined here".
- "function was supposed to return data with lifetime `'a` but it is returning data with lifetime `'b`": the `y` on line 2. The result must be valid for `'a`, and nothing says `'b` lasts that long.
- The help suggests a bound, `'b: 'a`, read "`'b` outlives `'a`". Lesson 6 covers bounds between lifetimes.

Take the suggestion:

```console runnable
$ cat src/main.rs
fn longest<'a, 'b: 'a>(x: &'a str, y: &'b str) -> &'a str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let string1 = String::from("long string is long");
    let result;
    {
        let string2 = String::from("xyz");
        result = longest(string1.as_str(), string2.as_str());
    }
    println!("The longest string is {result}");
}
$ cargo build
   Compiling regions v0.1.0 (/home/learner/lab/regions)
error[E0597]: `string2` does not live long enough
  --> src/main.rs:10:44
   |
 9 |         let string2 = String::from("xyz");
   |             ------- binding `string2` declared here
10 |         result = longest(string1.as_str(), string2.as_str());
   |                                            ^^^^^^^ borrowed value does not live long enough
11 |     }
   |     - `string2` dropped here while still borrowed
12 |     println!("The longest string is {result}");
   |                                      ------ borrow later used here

For more information about this error, try `rustc --explain E0597`.
error: could not compile `regions` (bin "regions") due to 1 previous error
```

The E0597 is back, word for word. `'b: 'a` says that `y` lives at least as long as the result: the same requirement as one shared `'a`, in more words. It has to be, because the body really can return `y`, and an honest signature must say so. However it's annotated, the caller can't use the result after `string2` is gone.

So the fix is to the code, not to the annotations. The caller can use the result while both strings are alive, as Listing 10-22 does. Or the function can return something that doesn't borrow at all:

```console runnable
$ cat src/main.rs
fn longest(x: &str, y: &str) -> String {
    if x.len() > y.len() {
        x.to_string()
    } else {
        y.to_string()
    }
}

fn main() {
    let string1 = String::from("long string is long");
    let result;
    {
        let string2 = String::from("xyz");
        result = longest(string1.as_str(), string2.as_str());
    }
    println!("The longest string is {result}");
}
$ cargo run -q
The longest string is long string is long
```

- `-> String`, and each branch copies its text with `to_string`. The caller owns the result, and `string2` can go whenever it likes.
- The price is a copy of the longer text and an allocation for it, on every call.

The Book sums it up: "Ultimately, lifetime syntax is about connecting the lifetimes of various parameters and return values of functions." An annotation connects what is really connected. It can't disconnect a result from an argument it may come from, and it can't connect a result to data that's gone.

## Choosing what to return

The return type follows from where the result comes from:

| The result is | Return | The caller must |
| --- | --- | --- |
| part of one input, like `before`'s slice | `&'a str`, with only that input tied to `'a` | keep that input alive while it uses the result |
| part of any of several inputs, like `longest`'s | `&'a str`, with each of them tied | keep all of them alive |
| new data, like `full_name`'s | `String`, `Vec<T>`: an owned value | nothing: it owns the result |
| needed after its inputs are gone | an owned value, at the cost of a copy | nothing |

A reference is free: no copy, no allocation. An owned value is independent: it lives as long as its owner wants. [[structs-and-methods]] made the same choice for struct fields.

## Check yourself

```quiz
id: mut-with-lifetime
question: "How is a mutable reference with the lifetime `'a` written?"
options:
  - text: "`&'a mut i32`"
    correct: true
  - text: "`&mut 'a i32`"
    why: "The lifetime comes straight after the `&`, before `mut`."
  - text: "`'a &mut i32`"
    why: "The lifetime is part of the reference type, after the `&`."
explain: "The Book's list: `&i32`, `&'a i32`, `&'a mut i32`."
```

```quiz
id: e0261-meaning
question: "`fn first(items: &'a [i32]) -> &'a i32` fails with E0261. What's missing?"
options:
  - text: "The declaration: `fn first<'a>(…)`"
    correct: true
  - text: "A lifetime on `items` that's different from the output's"
    why: "Using `'a` twice is fine. The error is \"use of undeclared lifetime name `'a`\": it was never declared."
  - text: "Nothing: E0261 is a warning"
    why: "It's an error, reported once for each use of `'a`."
explain: "Like a type parameter, a lifetime is declared in the angle brackets before it's used."
```

```quiz
id: param-order
question: "Which generic parameter list compiles?"
options:
  - text: "`<'a, T>`"
    correct: true
  - text: "`<T, 'a>`"
    why: "\"lifetime parameters must be declared prior to type and const parameters\"."
  - text: "`<T><'a>`"
    why: "One function has one list of generic parameters."
explain: "The order is lifetimes, then types and consts."
```

```quiz
id: needless-lifetimes
question: "Clippy warns about `fn first<'a>(items: &'a [i32]) -> &'a i32`. Why?"
options:
  - text: "The compiler would fill in the same lifetimes by itself, so writing them adds nothing"
    correct: true
  - text: "The function returns a dangling reference"
    why: "It returns a reference into `items`, which the caller owns. It compiles and runs."
  - text: "`'a` should be called `'items`"
    why: "Names are free. The lint, `needless_lifetimes`, is about writing lifetimes at all."
explain: "One reference in, one out: the output can only borrow from the input. The next lesson gives the rules."
```

```quiz
id: mut-region
question: "`let big = larger(&mut x, &mut y);` returns a reference to `y`. Why can't `x` be read until `big`'s last use?"
options:
  - text: "The signature ties `big` to both arguments, so `x` stays mutably borrowed through all of `'a`"
    correct: true
  - text: "`big` points to `x`"
    why: "It points to `y`, the larger. The compiler doesn't know that: it goes by the signature."
  - text: "`x` was moved into `larger`"
    why: "`&mut x` lends `x`; nothing is moved. The error is E0502, a borrow conflict."
explain: "`'a` runs from the call to `big`'s last use, and both `&mut x` and `&mut y` last that long."
```

```quiz
id: e0515-static
question: "`full_name` returns a reference to a `String` it made with `format!`. Why doesn't `-> &'static str` fix the E0515?"
options:
  - text: "The `String` is dropped when `full_name` returns, and no lifetime changes that"
    correct: true
  - text: "`'static` is only allowed on string literals"
    why: "`&'static str` is a fine return type. The body has nothing that lasts that long to return."
  - text: "It does fix it"
    why: "The error stays, word for word: \"cannot return reference to local variable `name`\"."
explain: "Return the `String` itself: the caller then owns the text."
```

```quiz
id: two-lifetimes-fix
question: "Listing 10-23 uses `longest`'s result after `string2` is gone. Why doesn't `fn longest<'a, 'b>(x: &'a str, y: &'b str) -> &'a str` fix it?"
options:
  - text: "The body can return `y`, so `y` must outlive the result either way: the version without a bound is refused, and with `'b: 'a` it's the same E0597"
    correct: true
  - text: "Two lifetimes in one function aren't allowed"
    why: "They are; lesson 6 uses several. The trouble is what the body returns."
  - text: "It does fix it"
    why: "Without a bound the function itself is refused: \"function was supposed to return data with lifetime `'a` but it is returning data with lifetime `'b`\"."
explain: "Fix the code instead: use the result while both strings are alive, or return a `String`."
```

```quiz
id: choose-return
question: "`describe(item: &Item)` builds a sentence about an item with `format!`. What should it return?"
options:
  - text: "`String`: the text is new, made in the function"
    correct: true
  - text: "`&str`, tied to `item`"
    why: "The sentence isn't part of `item`: it's made by `format!` and would be dropped on return, which is E0515."
  - text: "`&'static str`"
    why: "Only data that lasts the whole program fits `'static`, and the sentence is made at run time."
explain: "A borrowed result must be part of an input. New data is returned owned."
```

```command
id: explain-e0261
question: "Print rustc's full explanation of E0261, the use of an undeclared lifetime name."
accept: [rustc --explain E0261]
pattern: '^rustc --explain E0261$'
placeholder: rustc …
```

## Practice

```task
id: return-what-you-make
title: Return what you make
goal: |
  `~/lab/crates/names` formats people's names, and neither function compiles: each builds new text and returns a reference to it, which is E0515. Lifetimes can't fix that. Change what the functions return, so that the caller owns the text:

  - `initials(name)` returns the first letter of each word, each followed by a dot: `"G.B.H."` for `"Grace Brewster Hopper"`, and `""` for a blank name
  - `sort_key(name)` returns the last word first, then a comma and the rest: `"Hopper, Grace Brewster"`. A name of one word stays as it is, trimmed
  - the results can be kept after the name they were made from is dropped
hints:
  - "Return `String`, and drop the lifetimes: nothing is borrowed any more. `initials` returns `out` itself, not `&out`."
  - "In `sort_key`, both arms must give a `String`: `format!(…)` already is one, and `name.trim().to_string()` copies the one-word case."
folder: /home/learner/lab/crates/names
setup: |
  @include shared/lifetime-annotations.sh
checks:
  - name: names passes the tests
    run: |
      sy-test /home/learner/lab/crates/names <<'RS'
      use names::{initials, sort_key};

      #[test]
      fn initials_with_dots() {
          assert_eq!(initials("Grace Brewster Hopper"), "G.B.H.");
          assert_eq!(initials("  ada   lovelace "), "a.l.");
          assert_eq!(initials(""), "");
      }

      #[test]
      fn last_word_first() {
          assert_eq!(sort_key("Grace Brewster Hopper"), "Hopper, Grace Brewster");
          assert_eq!(sort_key(" Ada Lovelace "), "Lovelace, Ada");
          assert_eq!(sort_key(" Ferris "), "Ferris");
      }

      #[test]
      fn kept_after_the_name() {
          let (i, k);
          {
              let name = String::from("Alan Turing");
              i = initials(&name);
              k = sort_key(&name);
          }
          assert_eq!(i, "A.T.");
          assert_eq!(k, "Turing, Alan");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/names
    expect: ok
solution: |
  cd /home/learner/lab/crates/names
  cat > src/lib.rs <<'RS'
  /// The initials of a name, each followed by a dot: "Grace Brewster Hopper" gives "G.B.H.".
  pub fn initials(name: &str) -> String {
      let mut out = String::new();
      for word in name.split_whitespace() {
          if let Some(c) = word.chars().next() {
              out.push(c);
              out.push('.');
          }
      }
      out
  }

  /// The name as a list sorts it, last word first: "Hopper, Grace Brewster" for "Grace Brewster
  /// Hopper". A name of one word stays as it is, trimmed.
  pub fn sort_key(name: &str) -> String {
      match name.trim().rsplit_once(' ') {
          Some((first, last)) => format!("{last}, {}", first.trim()),
          None => name.trim().to_string(),
      }
  }
  RS
  cargo build
```

```task
id: end-the-borrow-first
title: End the borrow first
goal: |
  `~/lab/crates/queues` shares jobs between two queues. `shorter` is correct: it returns a mutable reference to the shorter queue, tied to both by `'q`. The two functions that call it don't compile: each reads a queue's length while the reference from `shorter` is still in use, when both queues are still mutably borrowed. That's E0502, and in `rebalance` also E0505, for handing on `a` and `b` while they're borrowed. Fix them without changing `shorter`:

  - `assign(a, b, job)` puts `job` at the end of the shorter queue (`a` when they're the same length), and returns the lengths of both queues after that
  - `rebalance(a, b)` moves the last job of the longer queue to the end of the other one, if the longer has at least two jobs more, and returns a copy of the job moved; otherwise it changes nothing and returns `None`
hints:
  - "In `assign`, finish with `shorter`'s result first: `shorter(a, b).push(job.to_string());` ends the borrow with the statement, and `(a.len(), b.len())` after it can read both queues."
  - "`rebalance` needs two references at once, one to each queue. Decide which is which by comparing the lengths first, then hand out both: `let (from, to) = if a.len() > b.len() { (a, b) } else { (b, a) };`"
folder: /home/learner/lab/crates/queues
setup: |
  @include shared/lifetime-annotations.sh
checks:
  - name: queues passes the tests
    run: |
      sy-test /home/learner/lab/crates/queues <<'RS'
      use queues::{assign, rebalance, shorter};

      #[test]
      fn the_shorter_queue() {
          let mut a = vec![String::from("build")];
          let mut b = Vec::new();
          shorter(&mut a, &mut b).push(String::from("test"));
          assert_eq!(b, ["test"]);
      }

      #[test]
      fn assign_to_the_shorter() {
          let mut a = vec![String::from("build"), String::from("test")];
          let mut b = vec![String::from("lint")];
          assert_eq!(assign(&mut a, &mut b, "deploy"), (2, 2));
          assert_eq!(b, ["lint", "deploy"]);
          assert_eq!(assign(&mut a, &mut b, "docs"), (3, 2));
          assert_eq!(a, ["build", "test", "docs"]);
      }

      #[test]
      fn rebalance_moves_one_job() {
          let mut a = vec![String::from("one"), String::from("two"), String::from("three")];
          let mut b = Vec::new();
          assert_eq!(rebalance(&mut a, &mut b), Some(String::from("three")));
          assert_eq!(a, ["one", "two"]);
          assert_eq!(b, ["three"]);
          assert_eq!(rebalance(&mut a, &mut b), None);
          assert_eq!((a.len(), b.len()), (2, 1));
      }

      #[test]
      fn rebalance_either_way() {
          let mut a = Vec::new();
          let mut b = vec![String::from("x"), String::from("y")];
          assert_eq!(rebalance(&mut a, &mut b), Some(String::from("y")));
          assert_eq!(a, ["y"]);
          assert_eq!(b, ["x"]);
      }
      RS
    expect: ok
  - name: shorter is unchanged
    run: |
      grep -c -F "pub fn shorter<'q>(a: &'q mut Vec<String>, b: &'q mut Vec<String>) -> &'q mut Vec<String> {" /home/learner/lab/crates/queues/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/queues
    expect: ok
solution: |
  cd /home/learner/lab/crates/queues
  cat > src/lib.rs <<'RS'
  /// The shorter of two queues, or `a` when they are the same length.
  pub fn shorter<'q>(a: &'q mut Vec<String>, b: &'q mut Vec<String>) -> &'q mut Vec<String> {
      if b.len() < a.len() { b } else { a }
  }

  /// Puts `job` at the end of the shorter queue, and returns the lengths of both queues after it.
  pub fn assign(a: &mut Vec<String>, b: &mut Vec<String>, job: &str) -> (usize, usize) {
      shorter(a, b).push(job.to_string());
      (a.len(), b.len())
  }

  /// If one queue has at least two jobs more than the other, moves its last job to the end of the
  /// other queue, and returns a copy of it.
  pub fn rebalance(a: &mut Vec<String>, b: &mut Vec<String>) -> Option<String> {
      let (from, to) = if a.len() > b.len() { (a, b) } else { (b, a) };
      if from.len() > to.len() + 1 {
          let job = from.pop()?;
          to.push(job.clone());
          Some(job)
      } else {
          None
      }
  }
  RS
  cargo build
```

```task
id: outlive-the-input
title: Outlive the input
goal: |
  `~/lab/crates/headlines` picks the headline and the tags out of a post. Both functions compile, and both return slices of the post. But the program that uses them reads each post into a `String`, keeps the headline and tags, and drops the post, and that's E0597: the results can't outlive the text they borrow. No annotation can change that. Change the functions instead:

  - `headline(text)` returns the first line that isn't blank, without the spaces around it, or an empty string if there is none
  - `tags(text)` returns the words that start with `#`, without the `#`, in order
  - both results can be kept after the text is dropped
hints:
  - "Return owned values: `String` and `Vec<String>`. `line.to_string()` and `tag.to_string()` copy the text out of the post."
  - "`\"\"` is a `&'static str`; the empty `String` is `String::new()`."
folder: /home/learner/lab/crates/headlines
setup: |
  @include shared/lifetime-annotations.sh
checks:
  - name: headlines passes the tests
    run: |
      sy-test /home/learner/lab/crates/headlines <<'RS'
      use headlines::{headline, tags};

      #[test]
      fn the_headline() {
          assert_eq!(headline("\n   \n  Rust 1.99 is out \nmore"), "Rust 1.99 is out");
          assert_eq!(headline(" \n "), "");
      }

      #[test]
      fn the_tags() {
          assert_eq!(tags("a new #release of #rust today"), ["release", "rust"]);
          assert!(tags("no tags here").is_empty());
      }

      #[test]
      fn kept_after_the_post() {
          let (title, found);
          {
              let post = String::from("Release notes\n#rust #release");
              title = headline(&post);
              found = tags(&post);
          }
          assert_eq!(title, "Release notes");
          assert_eq!(found, ["rust", "release"]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/headlines
    expect: ok
solution: |
  cd /home/learner/lab/crates/headlines
  cat > src/lib.rs <<'RS'
  /// The first line of `text` that isn't blank, without the spaces around it, or "" if there is
  /// none.
  pub fn headline(text: &str) -> String {
      for line in text.lines() {
          let line = line.trim();
          if !line.is_empty() {
              return line.to_string();
          }
      }
      String::new()
  }

  /// The words of `text` that start with `#`, without the `#`, in order.
  pub fn tags(text: &str) -> Vec<String> {
      let mut found = Vec::new();
      for word in text.split_whitespace() {
          if let Some(tag) = word.strip_prefix('#') {
              found.push(tag.to_string());
          }
      }
      found
  }
  RS
  cargo build
```
