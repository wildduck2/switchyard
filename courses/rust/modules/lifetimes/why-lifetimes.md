---
id: why-lifetimes
title: "Why lifetimes"
summary: "A function that takes two references and returns one has to say which of them the result borrows from, and `longest(x: &str, y: &str) -> &str` doesn't, so rustc refuses it with E0106. This lesson reads that error, adds the lifetime parameter `'a` it asks for, and works out what the annotation promises: callers may use the result only while every input tied to `'a` is alive, and the body may return only what is tied to `'a`. The compiler holds both sides to it, and the annotation never makes anything live longer."
minutes: 35
objectives:
  - "Explain how a caller knows what a returned reference borrows from: the function's signature, not its body"
  - "Read E0106 on a function with two reference parameters, and add the lifetime parameter it asks for"
  - "Read `fn longest<'a>(x: &'a str, y: &'a str) -> &'a str` aloud, and say what it promises to callers and asks of the body"
  - "Predict which calls compile, Listing 10-22's and not Listing 10-23's (E0597), and why the region `'a` decides it"
  - "Read E0621, and tie to `'a` only the parameters the result can borrow from"
sources:
  - title: The Rust Programming Language, Validating References with Lifetimes
    url: https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html
  - title: Rust error codes, E0106
    url: https://doc.rust-lang.org/error_codes/E0106.html
  - title: Rust error codes, E0621
    url: https://doc.rust-lang.org/error_codes/E0621.html
  - title: Rust error codes, E0597
    url: https://doc.rust-lang.org/error_codes/E0597.html
resources:
  - title: Rust by Example, Explicit annotation
    url: https://doc.rust-lang.org/rust-by-example/scope/lifetime/explicit.html
    kind: guide
    note: "Short examples of lifetime parameters on functions, with the scopes drawn as comments beside the code."
  - title: The Rustonomicon, Lifetimes
    url: https://doc.rust-lang.org/nomicon/lifetimes.html
    kind: reference
    note: "How the compiler sees a function body: every borrow gets a region, and the regions are what `'a` names. Ahead of this module, but worth a first read."
---

## One reference in, one out

[[ownership]] refused every dangling reference, and allowed one kind of returned reference: one that points into something the caller lent, like `first_name(names: &Vec<String>) -> &String`. A new package, `longest`, with a function of that kind:

```console runnable
$ cargo new longest
    Creating binary (application) `longest` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn trimmed(text: &str) -> &str {
    text.trim()
}

fn main() {
    let input = String::from("  ferris  ");
    let name = trimmed(&input);
    println!("[{name}]");
}
$ cargo run -q
[ferris]
```

- `trimmed` takes a `&str` and returns a `&str`: `text.trim()`, the part of `text` without the spaces around it. No bytes are copied; the result points into `input`'s heap buffer.
- `[ferris]`: the brackets show the spaces are gone.

`name` borrows from `input`, and the compiler knows it. Drop `input` while `name` is still to be used:

```console runnable
$ cat src/main.rs
fn trimmed(text: &str) -> &str {
    text.trim()
}

fn main() {
    let input = String::from("  ferris  ");
    let name = trimmed(&input);
    drop(input);
    println!("[{name}]");
}
$ cargo build
   Compiling longest v0.1.0 (/home/learner/lab/longest)
error[E0505]: cannot move out of `input` because it is borrowed
 --> src/main.rs:8:10
  |
6 |     let input = String::from("  ferris  ");
  |         ----- binding `input` declared here
7 |     let name = trimmed(&input);
  |                        ------ borrow of `input` occurs here
8 |     drop(input);
  |          ^^^^^ move out of `input` occurs here
9 |     println!("[{name}]");
  |                 ---- borrow later used here
  |
help: consider cloning the value if the performance cost is acceptable
  |
7 |     let name = trimmed(&input.clone());
  |                              ++++++++

For more information about this error, try `rustc --explain E0505`.
error: could not compile `longest` (bin "longest") due to 1 previous error
```

- [E0505](https://doc.rust-lang.org/error_codes/E0505.html), "cannot move out of `input` because it is borrowed": `drop(input)` moves `input` into `drop`, which frees it, and `name` still borrows it.
- "borrow of `input` occurs here" points at `&input`, the argument of the call on line 7. The compiler connected that borrow to `name`, the call's result, and kept it alive until "borrow later used here", line 9.
- The help suggests `&input.clone()`: borrow a copy instead, so `input` itself is free to move.

How did `main` know that `name` borrows `input`? Not by reading `trimmed`'s body: rustc checks each function separately, and a caller sees only the signature. `trimmed(text: &str) -> &str` has one reference in and one out, so the result can only come from `text`. Lesson 3 gives the rule for that.

## Two references in

With two references in, the signature no longer says. The Book's `longest` returns the longer of two string slices:

```console runnable
$ cat src/main.rs
fn longest(x: &str, y: &str) -> &str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let string1 = String::from("abcd");
    let string2 = "xyz";

    let result = longest(string1.as_str(), string2);
    println!("The longest string is {result}");
}
$ cargo build
   Compiling longest v0.1.0 (/home/learner/lab/longest)
error[E0106]: missing lifetime specifier
 --> src/main.rs:1:33
  |
1 | fn longest(x: &str, y: &str) -> &str {
  |               ----     ----     ^ expected named lifetime parameter
  |
  = help: this function's return type contains a borrowed value, but the signature does not say whether it is borrowed from `x` or `y`
help: consider introducing a named lifetime parameter
  |
1 | fn longest<'a>(x: &'a str, y: &'a str) -> &'a str {
  |           ++++     ++          ++          ++

For more information about this error, try `rustc --explain E0106`.
error: could not compile `longest` (bin "longest") due to 1 previous error
```

- [E0106](https://doc.rust-lang.org/error_codes/E0106.html), "missing lifetime specifier". [[ownership]] met it on `dangle`, with no reference in at all; here there are two.
- The `----` marks under `&str` and `&str`, and the `^` under the return type's `&`: the error is in the signature, line 1. rustc hasn't looked at the body or at `main`.
- "expected named lifetime parameter": the return type must say which borrow it comes from, by name.
- The `help` line says why, in plain words: "this function's return type contains a borrowed value, but the signature does not say whether it is borrowed from `x` or `y`".
- The suggestion adds `<'a>` after the name and `'a` after each of the three `&`s. The `+` marks show where.

The body can't settle it either. The Book: "the `if` block in the body of this function returns a reference to `x` and the `else` block returns a reference to `y`!" Which one depends on the lengths, known only when the program runs. And the caller's side is unknown too: "We also don't know the concrete lifetimes of the references that will be passed in". `longest` can be called from anywhere, with references that live for any span.

The Book: "every reference in Rust has a lifetime, which is the scope for which that reference is valid. Most of the time, lifetimes are implicit and inferred, just like most of the time, types are inferred. We are only required to annotate types when multiple types are possible. In a similar way, we must annotate lifetimes when the lifetimes of references could be related in a few different ways."

## Naming the relationship

Take the suggestion:

```console runnable
$ cat src/main.rs
fn longest<'a>(x: &'a str, y: &'a str) -> &'a str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let string1 = String::from("abcd");
    let string2 = "xyz";

    let result = longest(string1.as_str(), string2);
    println!("The longest string is {result}");
}
$ cargo run -q
The longest string is abcd
```

- `<'a>` declares a **lifetime parameter**, the way `<T>` declares a type parameter. A lifetime's name starts with an apostrophe; `'a` is the usual first one.
- `x: &'a str` and `y: &'a str`: both parameters are borrowed for at least `'a`.
- `-> &'a str`: the result is valid for `'a` too.
- `main` didn't change: callers never write lifetimes. The compiler picks a concrete `'a` at each call, as it picks `T` at each call of a generic function.

The Book reads the signature aloud: "for some lifetime `'a`, the function takes two parameters, both of which are string slices that live at least as long as lifetime `'a`. The function signature also tells Rust that the string slice returned from the function will live at least as long as lifetime `'a`. In practice, it means that the lifetime of the reference returned by the `longest` function is the same as the smaller of the lifetimes of the values referred to by the function arguments."

That's the promise: whatever `longest` returns may be used for as long as both arguments are alive, and not a moment longer.

## The promise at the call

At a call, `'a` becomes a part of the caller's code: the lines where the result is used. Both arguments must stay borrowed through all of it. Listing 10-22 passes two `String`s, one of them made in an inner block:

```console runnable
$ cat src/main.rs
fn longest<'a>(x: &'a str, y: &'a str) -> &'a str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let string1 = String::from("long string is long");

    {
        let string2 = String::from("xyz");
        let result = longest(string1.as_str(), string2.as_str());
        println!("The longest string is {result}");
    }
}
$ cargo run -q
The longest string is long string is long
```

- `string2` lives from line 9 to the end of the inner block, line 12; `string1` to the end of `main`.
- `result` is made on line 10 and used last on line 11, so `'a` is lines 10 and 11. Both `String`s are alive throughout.

Listing 10-23 moves the `println!` out of the inner block:

```console runnable
$ cat src/main.rs
fn longest<'a>(x: &'a str, y: &'a str) -> &'a str {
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
   Compiling longest v0.1.0 (/home/learner/lab/longest)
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
error: could not compile `longest` (bin "longest") due to 1 previous error
```

- [E0597](https://doc.rust-lang.org/error_codes/E0597.html), "`string2` does not live long enough", the error from [[ownership]], reached here through the signature.
- "borrowed value does not live long enough" points at `string2` in the call, on line 10. The signature says `result` borrows from both arguments, so it borrows `string2`.
- "`string2` dropped here while still borrowed": the inner block's `}`, line 11.
- "borrow later used here": `result` in the `println!`, line 12. `'a` must reach line 12, and `string2` is gone by then.

At run time this would be safe: `string1` is longer, so `result` would point into `string1`, which is alive at the `println!`. The Book: "the compiler can't see that the reference is valid in this case. We've told Rust that the lifetime of the reference returned by the `longest` function is the same as the smaller of the lifetimes of the references passed in." The compiler goes by the promise, not by what happens to be returned on this run.

```diagram longest-regions
The region `'a` runs from the call to the last use of `result`, and must fit inside the life of both arguments. In Listing 10-22 it does; in Listing 10-23 the `println!` after the inner block stretches `'a` past the end of `string2`.
```

## The promise in the body

The body is held to the same promise. Tie only `x` to `'a`, and keep the body that returns either:

```console runnable
$ cat src/main.rs
fn longest<'a>(x: &'a str, y: &str) -> &'a str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let string1 = String::from("abcd");
    let string2 = "xyz";

    let result = longest(string1.as_str(), string2);
    println!("The longest string is {result}");
}
$ cargo build
   Compiling longest v0.1.0 (/home/learner/lab/longest)
error[E0621]: explicit lifetime required in the type of `y`
 --> src/main.rs:2:39
  |
2 |     if x.len() > y.len() { x } else { y }
  |                                       ^ lifetime `'a` required
  |
help: add explicit lifetime `'a` to the type of `y`
  |
1 | fn longest<'a>(x: &'a str, y: &'a str) -> &'a str {
  |                                ++

For more information about this error, try `rustc --explain E0621`.
error: could not compile `longest` (bin "longest") due to 1 previous error
```

- [E0621](https://doc.rust-lang.org/error_codes/E0621.html), "explicit lifetime required in the type of `y`". This time the error points into the body: line 2, the `y` in the `else` branch.
- "lifetime `'a` required": the signature promises a result valid for `'a`, and `y` has its own lifetime, unrelated to `'a`, which may be shorter.
- The help adds `'a` to `y`'s type, which brings back the signature that compiled.

The error index gives the other way out: "Alternatively, you could change the body to not return data from `y`". A signature that ties only one parameter to the result is a real promise too, when the body keeps it. `before` returns the part of `text` before the first `sep`:

```console runnable
$ cat src/main.rs
fn before<'a>(text: &'a str, sep: &str) -> &'a str {
    match text.find(sep) {
        Some(i) => &text[..i],
        None => text,
    }
}

fn main() {
    let line = String::from("user=ferris");
    let key;
    {
        let sep = String::from("=");
        key = before(&line, &sep);
    }
    println!("{key}");
}
$ cargo run -q
user
```

- `sep: &str` has no `'a`: the result never borrows from it, and the body only searches for it. `&text[..i]` and `text` are both borrowed from `text`.
- `sep` is dropped at the end of the inner block, before `key` is used, and the program compiles: `key` borrows only `line`.

Tie `sep` to `'a` as well, and that caller breaks:

```console runnable
$ cat src/main.rs
fn before<'a>(text: &'a str, sep: &'a str) -> &'a str {
    match text.find(sep) {
        Some(i) => &text[..i],
        None => text,
    }
}

fn main() {
    let line = String::from("user=ferris");
    let key;
    {
        let sep = String::from("=");
        key = before(&line, &sep);
    }
    println!("{key}");
}
$ cargo build
   Compiling longest v0.1.0 (/home/learner/lab/longest)
error[E0597]: `sep` does not live long enough
  --> src/main.rs:13:29
   |
12 |         let sep = String::from("=");
   |             --- binding `sep` declared here
13 |         key = before(&line, &sep);
   |                             ^^^^ borrowed value does not live long enough
14 |     }
   |     - `sep` dropped here while still borrowed
15 |     println!("{key}");
   |                --- borrow later used here

For more information about this error, try `rustc --explain E0597`.
error: could not compile `longest` (bin "longest") due to 1 previous error
```

- The same E0597 as Listing 10-23's, about `sep` this time: the signature now says `key` may borrow from `sep`, so `sep` must outlive `key`'s last use on line 15.

A lifetime parameter is a statement about where the result can come from. Tie every input the result may borrow from, and no other: each one tied is one more thing the caller must keep alive.

## An annotation changes no lifetime

The Book: "Lifetime annotations don't change how long any of the references live. Rather, they describe the relationships of the lifetimes of multiple references to each other without affecting the lifetimes." An annotation can only ask for more. `'static` is the longest lifetime there is, the whole run of the program. Ask for it in `longest`:

```console runnable
$ cat src/main.rs
fn longest(x: &'static str, y: &'static str) -> &'static str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let string1 = String::from("abcd");
    let string2 = "xyz";

    let result = longest(string1.as_str(), string2);
    println!("The longest string is {result}");
}
$ cargo build
   Compiling longest v0.1.0 (/home/learner/lab/longest)
error[E0597]: `string1` does not live long enough
  --> src/main.rs:9:26
   |
 6 |     let string1 = String::from("abcd");
   |         ------- binding `string1` declared here
...
 9 |     let result = longest(string1.as_str(), string2);
   |                  --------^^^^^^^-------------------
   |                  |       |
   |                  |       borrowed value does not live long enough
   |                  argument requires that `string1` is borrowed for `'static`
10 |     println!("The longest string is {result}");
11 | }
   | - `string1` dropped here while still borrowed

For more information about this error, try `rustc --explain E0597`.
error: could not compile `longest` (bin "longest") due to 1 previous error
```

- E0597 again, for `string1` this time: "argument requires that `string1` is borrowed for `'static`". `string1` is a `String` that `main` drops on line 11, so no borrow of it lasts for the whole program.
- `string1` lives exactly as long as it did; the annotation didn't extend it, only refused the call.

String literals are in the program file and do live for the whole run, so this `longest` accepts nothing else:

```console runnable
$ cat src/main.rs
fn longest(x: &'static str, y: &'static str) -> &'static str {
    if x.len() > y.len() { x } else { y }
}

fn main() {
    let result = longest("abcd", "xyz");
    println!("The longest string is {result}");
}
$ cargo run -q
The longest string is abcd
```

That's correct, and useless: a `longest` that can't compare two `String`s. `'a` is better because it asks for nothing more than the call needs. The Book: "the `longest` function doesn't need to know exactly how long `x` and `y` will live, only that some scope can be substituted for `'a` that will satisfy this signature."

## Check yourself

```quiz
id: how-main-knows
question: "`fn trimmed(text: &str) -> &str` compiles without any lifetime written. How does a caller know that the result borrows from the argument?"
options:
  - text: "From the signature: one reference in and one out, so the result can only borrow from `text`"
    correct: true
  - text: "The compiler reads `trimmed`'s body at every call"
    why: "rustc checks each function separately, and a caller sees only the signature. That's why `longest`'s two inputs are a problem."
  - text: "It doesn't: the result is a copy of the text"
    why: "`trim` returns a slice of the same buffer. E0505 shows `name` still borrows `input`."
explain: "Lesson 3 names the rule: with exactly one input lifetime, the output gets it."
```

```quiz
id: why-e0106
question: "Why does `fn longest(x: &str, y: &str) -> &str` fail with E0106?"
options:
  - text: "The signature doesn't say whether the result borrows from `x` or from `y`"
    correct: true
  - text: "The body might return a dangling reference"
    why: "The body only returns `x` or `y`, both valid. The error is about the signature, and rustc hasn't looked at the body yet."
  - text: "Functions can't return references"
    why: "`trimmed` does, and compiles. Returning a reference is fine once it's clear what it borrows."
explain: "\"this function's return type contains a borrowed value, but the signature does not say whether it is borrowed from `x` or `y`\"."
```

```quiz
id: what-a-promises
question: "What does `fn longest<'a>(x: &'a str, y: &'a str) -> &'a str` promise a caller?"
options:
  - text: "The result can be used for as long as both arguments stay alive"
    correct: true
  - text: "The result lives as long as the longer of the two arguments"
    why: "The other way round: the smaller of the two. `'a` must fit inside both."
  - text: "Both arguments will be kept alive for as long as the result is used"
    why: "An annotation keeps nothing alive. It only makes the compiler reject a caller that uses the result after either argument is gone."
explain: "The Book: \"the lifetime of the reference returned by the `longest` function is the same as the smaller of the lifetimes of the values referred to by the function arguments\"."
```

```quiz
id: listing-10-23
question: "In Listing 10-23, `string1` is longer, so `result` points into `string1`, which is still alive at the `println!`. Why is the program rejected?"
options:
  - text: "The compiler goes by the signature, which says `result` may borrow from `string2`, and `string2` is gone by then"
    correct: true
  - text: "The compiler can't compare the lengths of strings"
    why: "Lengths are known only at run time, and that's the point: the check is done at compile time from the signature, for every possible run."
  - text: "`string1` is dropped before the `println!`"
    why: "`string1` lives to the end of `main`. The error names `string2`."
explain: "E0597: \"`string2` dropped here while still borrowed\" at the inner `}`, \"borrow later used here\" at the `println!`."
```

```quiz
id: region-a
question: "At a call of `longest`, what part of the caller's code does `'a` become?"
options:
  - text: "The lines from the call to the last use of the result, which both arguments must outlive"
    correct: true
  - text: "The whole of `main`"
    why: "Then Listing 10-22 would fail too: `string2` lives only in the inner block. `'a` ends at `result`'s last use."
  - text: "The lines of `longest`'s body"
    why: "`'a` is chosen per call, in the caller, from how the result is used."
explain: "That's what the diagram shows: in Listing 10-23, the `println!` after the block stretches `'a` past `string2`'s end."
```

```quiz
id: e0621-fix
question: "`fn pick<'a>(x: &'a str, y: &str) -> &'a str` sometimes returns `y`, and fails with E0621. Which changes fix it?"
options:
  - text: "Write `y: &'a str`, or change the body so it never returns `y`"
    correct: true
  - text: "Write `-> &'static str`"
    why: "Then the body must return something that lives for the whole program, and neither `x` nor `y` does."
  - text: "Nothing: the caller must make `y` live longer"
    why: "E0621 is an error in `pick` itself, before any caller is checked: the body breaks the promise its signature makes."
explain: "The signature and the body must agree: tie to `'a` each parameter the result can come from."
```

```quiz
id: tie-only-what-returns
question: "`before(text, sep)` returns a slice of `text` and only searches for `sep`. Why write `fn before<'a>(text: &'a str, sep: &str) -> &'a str` rather than tie `sep` to `'a` too?"
options:
  - text: "Tying `sep` would make callers keep `sep` alive while they use the result, for no reason"
    correct: true
  - text: "Tying `sep` would be E0621"
    why: "Tying more compiles: the body is still within the promise. It's the callers that pay, as the second `before` shows."
  - text: "It makes no difference to callers"
    why: "With `sep` tied, the caller that drops `sep` before using `key` fails with E0597."
explain: "Each tied parameter is one more value the caller must keep alive."
```

```quiz
id: static-params
question: "`longest(x: &'static str, y: &'static str) -> &'static str` compiles. What happens when `main` calls it with `string1.as_str()`, where `string1` is a `String`?"
options:
  - text: "E0597: the argument requires that `string1` is borrowed for `'static`, and `string1` is dropped at the end of `main`"
    correct: true
  - text: "`string1` is kept alive for the whole program"
    why: "\"Lifetime annotations don't change how long any of the references live.\" The call is refused instead."
  - text: "It compiles, because `main` runs until the end of the program"
    why: "`string1` is dropped at `main`'s closing brace, before the program ends, and rustc counts that."
explain: "Only string literals and other data that lasts the whole run fit `'static`. `'a` asks for just what the call needs."
```

```command
id: explain-e0106
question: "Print rustc's full explanation of E0106, the missing lifetime specifier."
accept: [rustc --explain E0106]
pattern: '^rustc --explain E0106$'
placeholder: rustc …
```

## Practice

```task
id: name-the-lifetime
title: Name the lifetime
goal: |
  `~/lab/crates/pick` has two functions that each return one of two string slices, and neither compiles: each is E0106, "missing lifetime specifier". Make the crate compile, with each function's result valid for as long as both of its arguments are:

  - `longer(a, b)` returns the longer of `a` and `b`, or `a` when they have the same length
  - `first_filled(a, b)` returns `a`, unless it's empty: then `b`
  - both work on slices of `String`s, not only on string literals
hints:
  - "Run `cargo build` in `~/lab/crates/pick` and read the help: it shows the signature to write."
  - "Either argument can be the result, so both are tied to the result: `pub fn longer<'a>(a: &'a str, b: &'a str) -> &'a str`."
  - "`'static` compiles too, but then only literals can be passed: the tests call both functions with slices of `String`s."
folder: /home/learner/lab/crates/pick
setup: |
  @include shared/why-lifetimes.sh
checks:
  - name: pick passes the tests
    run: |
      sy-test /home/learner/lab/crates/pick <<'RS'
      use pick::{first_filled, longer};

      #[test]
      fn the_longer_word() {
          assert_eq!(longer("ferris", "crab"), "ferris");
          assert_eq!(longer("crab", "ferris"), "ferris");
          assert_eq!(longer("same", "size"), "same");
      }

      #[test]
      fn the_first_filled_word() {
          assert_eq!(first_filled("ferris", "crab"), "ferris");
          assert_eq!(first_filled("", "crab"), "crab");
          assert_eq!(first_filled("", ""), "");
      }

      #[test]
      fn slices_of_strings() {
          let a = String::from("borrowed");
          let b = String::from("text");
          let l = longer(&a, &b);
          let f = first_filled(&b, &a);
          assert_eq!((l, f), ("borrowed", "text"));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/pick
    expect: ok
solution: |
  cd /home/learner/lab/crates/pick
  cat > src/lib.rs <<'RS'
  /// The longer of two words, or `a` when they are the same length.
  pub fn longer<'a>(a: &'a str, b: &'a str) -> &'a str {
      if b.len() > a.len() { b } else { a }
  }

  /// `a`, unless it's empty: then `b`.
  pub fn first_filled<'a>(a: &'a str, b: &'a str) -> &'a str {
      if a.is_empty() { b } else { a }
  }
  RS
  cargo build
```

```task
id: keep-the-promise
title: Keep the promise
goal: |
  `~/lab/crates/nicknames` picks the text to show for a user and for a message. Each function's signature ties only one parameter to its result, and each body sometimes returns the other one, so both fail with E0621. Make the signatures match what the bodies do:

  - `display_name(nick, full)` returns `nick`, trimmed, unless it's blank: then `full`
  - `preview(subject, body)` returns the first line of `body` that isn't blank, trimmed, or `subject` when there is none
  - both work on slices of `String`s
hints:
  - "Read which parameter E0621 names, and where in the body it's returned."
  - "The result can come from either parameter, so both are tied: `pub fn display_name<'a>(nick: &'a str, full: &'a str) -> &'a str`."
  - "`&'static str` for the second parameter compiles, but the tests pass `String`s."
folder: /home/learner/lab/crates/nicknames
setup: |
  @include shared/why-lifetimes.sh
checks:
  - name: nicknames passes the tests
    run: |
      sy-test /home/learner/lab/crates/nicknames <<'RS'
      use nicknames::{display_name, preview};

      #[test]
      fn nickname_first() {
          assert_eq!(display_name("  ferris ", "Ferris the Crab"), "ferris");
          assert_eq!(display_name("   ", "Ferris the Crab"), "Ferris the Crab");
          assert_eq!(display_name("", "Corro"), "Corro");
      }

      #[test]
      fn first_line_or_subject() {
          assert_eq!(preview("Hello", "\n  \n first line \nsecond"), "first line");
          assert_eq!(preview("Hello", "  \n\n"), "Hello");
          assert_eq!(preview("Hello", ""), "Hello");
      }

      #[test]
      fn slices_of_strings() {
          let nick = String::from("   ");
          let full = String::from("Grace Hopper");
          let subject = String::from("Weekly report");
          let body = String::new();
          assert_eq!(display_name(&nick, &full), "Grace Hopper");
          assert_eq!(preview(&subject, &body), "Weekly report");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/nicknames
    expect: ok
solution: |
  cd /home/learner/lab/crates/nicknames
  cat > src/lib.rs <<'RS'
  /// The name to show for a user: their nickname, trimmed, unless it's blank: then their full name.
  pub fn display_name<'a>(nick: &'a str, full: &'a str) -> &'a str {
      let nick = nick.trim();
      if nick.is_empty() { full } else { nick }
  }

  /// The first line of a message that isn't blank, trimmed, or the subject when there is none.
  pub fn preview<'a>(subject: &'a str, body: &'a str) -> &'a str {
      for line in body.lines() {
          if !line.trim().is_empty() {
              return line.trim();
          }
      }
      subject
  }
  RS
  cargo build
```

```task
id: tie-only-the-source
title: Tie only the source
goal: |
  `~/lab/crates/settings` reads settings from `key = value` lines. Both functions take the text and a key, return a slice of the text, and fail with E0106. Add lifetimes so that the result is tied to the text only: the key is something to look for, and a caller may drop it, or pass a temporary, before using the value.

  - `value_of(line, key)` returns the value of a `key = value` line, trimmed, if the line sets `key`, and `None` for a line that sets another key or has no `=`
  - `lookup(text, key)` returns the value from the first line of `text` that sets `key`
  - a caller can drop the key before it uses the result
hints:
  - "The compiler's suggestion ties both parameters, and compiles. The tests then fail: they drop the key while still holding the value."
  - "Only the text is tied: `pub fn value_of<'a>(line: &'a str, key: &str) -> Option<&'a str>`. The same for `lookup`."
folder: /home/learner/lab/crates/settings
setup: |
  @include shared/why-lifetimes.sh
checks:
  - name: settings passes the tests
    run: |
      sy-test /home/learner/lab/crates/settings <<'RS'
      use settings::{lookup, value_of};

      #[test]
      fn one_line() {
          assert_eq!(value_of("port = 8080", "port"), Some("8080"));
          assert_eq!(value_of("host=example.org", "port"), None);
          assert_eq!(value_of("no setting here", "port"), None);
      }

      #[test]
      fn the_first_line_that_sets_it() {
          let text = "host = example.org\nport = 8080\nport = 9090";
          assert_eq!(lookup(text, "port"), Some("8080"));
          assert_eq!(lookup(text, "host"), Some("example.org"));
          assert_eq!(lookup(text, "user"), None);
      }

      #[test]
      fn the_key_is_dropped_first() {
          let text = String::from("user = ferris\nshell = fish");
          let value;
          {
              let key = String::from("shell");
              value = lookup(&text, &key);
          }
          assert_eq!(value, Some("fish"));
      }

      #[test]
      fn the_key_is_a_temporary() {
          let line = String::from("mode = fast");
          let value = value_of(&line, &String::from("mode"));
          assert_eq!(value, Some("fast"));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/settings
    expect: ok
solution: |
  cd /home/learner/lab/crates/settings
  cat > src/lib.rs <<'RS'
  /// The value in a `key = value` line, trimmed, if the line sets `key`; `None` for a line that
  /// sets another key, or has no `=`.
  pub fn value_of<'a>(line: &'a str, key: &str) -> Option<&'a str> {
      let (k, v) = line.split_once('=')?;
      if k.trim() == key {
          Some(v.trim())
      } else {
          None
      }
  }

  /// The value of the first line of `text` that sets `key`.
  pub fn lookup<'a>(text: &'a str, key: &str) -> Option<&'a str> {
      for line in text.lines() {
          if let Some(value) = value_of(line, key) {
              return Some(value);
          }
      }
      None
  }
  RS
  cargo build
```
