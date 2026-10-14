---
id: lifetime-bounds
title: Lifetime bounds
summary: "A signature can hold several lifetimes. Naming only the one the result uses, as in `fn longest_word<'s>(words: &[&'s str]) -> &'s str`, leaves the caller free to drop the rest. Bounds relate lifetimes: `'b: 'a` says `'b` lasts at least as long as `'a`, and `T: 'a` says every reference in `T` does. E0309 asks for `T: 'a` when a value of type `T` is kept for `'a`. The compiler infers the bounds a type needs, so `struct Ref<'a, T>(&'a T)` needs none written. A trait takes a lifetime parameter when its implementors borrow from a method's input, and `thread::scope`'s `'env: 'scope` is what lets scoped threads borrow."
minutes: 40
objectives:
  - "Give a signature two lifetimes when its result borrows from only one of its references, and name only that one"
  - "Read and write `'b: 'a`, and tell when one shared lifetime says the same"
  - "Add the `T: 'a` that E0309 asks for when a value of a generic type is kept for `'a`, and leave out the bounds the compiler infers"
  - "Put a lifetime parameter on a trait whose implementors borrow from their input, and read `thread::scope`'s `'scope` and `'env`"
sources:
  - title: The Rust Reference, Lifetime bounds
    url: https://doc.rust-lang.org/reference/trait-bounds.html#lifetime-bounds
  - title: Rust by Example, Bounds
    url: https://doc.rust-lang.org/rust-by-example/scope/lifetime/lifetime_bounds.html
  - title: Rust by Example, Traits
    url: https://doc.rust-lang.org/rust-by-example/scope/lifetime/trait.html
  - title: std::thread::scope
    url: https://doc.rust-lang.org/std/thread/fn.scope.html
resources:
  - title: The Rust Reference, Implied bounds
    url: https://doc.rust-lang.org/reference/trait-bounds.html#implied-bounds
    kind: reference
    note: "The lifetime bounds the compiler infers from a function's parameters or a type's fields, and the trait bounds it never infers."
  - title: Error code E0309
    url: https://doc.rust-lang.org/error_codes/E0309.html
    kind: reference
    note: "A `T: 'a` the compiler can't infer, from an associated type in a struct's field, and the `where` clause that fixes it."
  - title: std::thread::Scope
    url: https://doc.rust-lang.org/std/thread/struct.Scope.html
    kind: reference
    note: "`Scope<'scope, 'env: 'scope>`, and `spawn`'s `F: 'scope`, where `thread::spawn` has `F: 'static`."
---

## Two lifetimes in one signature

Each signature so far had one lifetime, written or elided. A reference to a slice of `&str` holds two, and a function that returns one of the strings has to say which one it borrows from. In a new package, `outlives`:

```console runnable
$ cargo new outlives
    Creating binary (application) `outlives` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn longest_word(words: &[&str]) -> &str {
    let mut best = words[0];
    for &word in words {
        if word.len() > best.len() {
            best = word;
        }
    }
    best
}

fn main() {
    let words = vec!["a", "quick", "fox"];
    println!("{}", longest_word(&words));
}
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error[E0106]: missing lifetime specifier
 --> src/main.rs:1:36
  |
1 | fn longest_word(words: &[&str]) -> &str {
  |                        -------     ^ expected named lifetime parameter
  |
  = help: this function's return type contains a borrowed value, but the signature does not say which one of `words`'s 2 lifetimes it is borrowed from
help: consider introducing a named lifetime parameter
  |
1 | fn longest_word<'a>(words: &'a [&'a str]) -> &'a str {
  |                ++++         ++   ++           ++

For more information about this error, try `rustc --explain E0106`.
error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- E0106, with a reason this module hasn't shown yet: "the signature does not say which one of `words`'s 2 lifetimes it is borrowed from".
- `&[&str]` is a reference to a slice of references. The slice is borrowed for one lifetime, and the strings in it for another. Rule 1 gives each a parameter of its own, and rule 2 needs exactly one, so the output gets none.
- The help uses one `'a` for all three: `fn longest_word<'a>(words: &'a [&'a str]) -> &'a str`.

With the help taken, this `main` prints `quick`. Another caller collects the words into a vector of its own:

```console runnable
$ cat src/main.rs
fn longest_word<'a>(words: &'a [&'a str]) -> &'a str {
    let mut best = words[0];
    for &word in words {
        if word.len() > best.len() {
            best = word;
        }
    }
    best
}

fn pick(text: &str) -> &str {
    let words: Vec<&str> = text.split_whitespace().collect();
    longest_word(&words)
}

fn main() {
    println!("{}", pick("a quick brown fox"));
}
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error[E0515]: cannot return value referencing local variable `words`
  --> src/main.rs:13:5
   |
13 |     longest_word(&words)
   |     ^^^^^^^^^^^^^------^
   |     |            |
   |     |            `words` is borrowed here
   |     returns a value referencing data owned by the current function

For more information about this error, try `rustc --explain E0515`.
error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- `pick` splits `text` into a `Vec<&str>` and returns the longest word, a slice of `text`.
- E0515, "cannot return value referencing local variable `words`". With one `'a`, the result has the slice's lifetime too, and the slice is `words`, a vector that `pick` drops when it returns.

The result is one of the strings, copied out of the slice, so only the strings' lifetime belongs on it:

```console runnable
$ grep -n "fn longest_word" src/main.rs
1:fn longest_word<'s>(words: &[&'s str]) -> &'s str {
$ cargo run -q
quick
```

- `words: &[&'s str]` names the strings' lifetime, `'s`, and leaves the slice's elided. Rule 1 still gives the slice a lifetime of its own, and nothing ties it to the result.
- `-> &'s str`: the result is valid as long as the strings are, whatever happens to the slice. `pick`'s result borrows `text`, as its own signature says, and it prints `quick`.

That signature has two lifetime parameters, and one of them is written. Writing both:

```console runnable
$ grep -n "fn longest_word" src/main.rs
1:fn longest_word<'w, 's>(words: &'w [&'s str]) -> &'s str {
$ cargo clippy -q
warning: the following explicit lifetimes could be elided: 'w
 --> src/main.rs:1:17
  |
1 | fn longest_word<'w, 's>(words: &'w [&'s str]) -> &'s str {
  |                 ^^              ^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_lifetimes
  = note: `#[warn(clippy::needless_lifetimes)]` on by default
help: elide the lifetimes
  |
1 - fn longest_word<'w, 's>(words: &'w [&'s str]) -> &'s str {
1 + fn longest_word<'s>(words: &[&'s str]) -> &'s str {
  |
```

- Clippy's `needless_lifetimes`: "the following explicit lifetimes could be elided: 'w". `'w` appears once, on an input, so leaving it out gives the same signature.
- The help is the version before: `fn longest_word<'s>(words: &[&'s str]) -> &'s str`. Name a lifetime when the result or another reference shares it, and leave the others elided.

## One lifetime that outlives another

The lesson on annotations ended with a help that asked for `'b: 'a`. That's a **lifetime bound**, written like a trait bound, with a lifetime after the colon. The Reference: "The bound 'a: 'b is usually read as 'a outlives 'b. 'a: 'b means that 'a lasts at least as long as 'b, so a reference &'a () is valid whenever &'b () is valid."

Here it's the help again, for `remember`, which adds a word to the words seen so far:

```console runnable
$ cat src/main.rs
fn remember<'a, 'b>(seen: &mut Vec<&'a str>, word: &'b str) {
    seen.push(word);
}

fn main() {
    let text = String::from("the cat saw the dog");
    let mut seen = Vec::new();
    for word in text.split_whitespace() {
        if !seen.contains(&word) {
            remember(&mut seen, word);
        }
    }
    println!("{seen:?}");
}
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error: lifetime may not live long enough
 --> src/main.rs:2:5
  |
1 | fn remember<'a, 'b>(seen: &mut Vec<&'a str>, word: &'b str) {
  |             --  -- lifetime `'b` defined here
  |             |
  |             lifetime `'a` defined here
2 |     seen.push(word);
  |     ^^^^^^^^^^^^^^^ argument requires that `'b` must outlive `'a`
  |
  = help: consider adding the following bound: `'b: 'a`
  = note: requirement occurs because of a mutable reference to `Vec<&str>`
  = note: mutable references are invariant over their type parameter
  = help: see <https://doc.rust-lang.org/nomicon/subtyping.html> for more information about variance

error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- "argument requires that `'b` must outlive `'a`": `seen` holds `&'a str`s, and `push` puts `word`, a `&'b str`, into it. That works only if `'b` lasts at least as long as `'a`, and the signature doesn't say so.
- The help: "consider adding the following bound: `'b: 'a`".
- The notes say why the compiler can't shorten the vector's `'a` to fit `word` instead: `seen` is a mutable reference, and "mutable references are invariant over their type parameter". [[advanced-lifetimes]] covers variance. Here it means the vector's type stays as the caller made it.

```console runnable
$ grep -n "fn remember" src/main.rs
1:fn remember<'a, 'b: 'a>(seen: &mut Vec<&'a str>, word: &'b str) {
$ cargo run -q
["the", "cat", "saw", "dog"]
```

- `<'a, 'b: 'a>` declares the bound with `'b`, as `<T: Display>` declares a trait bound with `T`. A `where` clause works too: `where 'b: 'a`.
- `main` passes words of `text`, which lives as long as `seen`, so the bound holds, and the four different words print.

One shared lifetime accepts the same calls:

```console runnable
$ grep -n "fn remember" src/main.rs
1:fn remember<'a>(seen: &mut Vec<&'a str>, word: &'a str) {
$ cargo run -q
["the", "cat", "saw", "dog"]
```

- `word: &'a str` asks for a reference valid for `'a`. A `&str` that lives longer fits: it's shortened to `'a` at the call, as the lesson on `'static` passed a `&'static str` where `'a` was asked for.
- So in a function, `'b: 'a` often says what one lifetime says, in more words, as with `longest` in the lesson on annotations. The bound keeps `'b` apart for the rest of the signature to use. Types state such bounds too: `thread::scope`'s `Scope` has one, at the end of this lesson.

## A type that outlives a lifetime

The other lifetime bound is on a type. The Reference: "T: 'a means that all lifetime parameters of T outlive 'a." Rust by Example: "All references in T must outlive lifetime 'a." The lesson on `'static` used `T: 'static`. With a named lifetime, the type may hold references, as long as they outlive `'a`.

A `Report` keeps values to print later, boxed as trait objects:

```console runnable
$ cat src/main.rs
use std::fmt::Display;

struct Report<'a> {
    lines: Vec<Box<dyn Display + 'a>>,
}

impl<'a> Report<'a> {
    fn new() -> Self {
        Report { lines: Vec::new() }
    }

    fn add<T: Display>(&mut self, item: T) {
        self.lines.push(Box::new(item));
    }

    fn print(&self) {
        for line in &self.lines {
            println!("- {line}");
        }
    }
}

fn main() {
    let name = String::from("ferris");
    let mut report = Report::new();
    report.add(42);
    report.add("a literal");
    report.add(&name);
    report.print();
}
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error[E0309]: the parameter type `T` may not live long enough
  --> src/main.rs:13:25
   |
 7 | impl<'a> Report<'a> {
   |      -- the parameter type `T` must be valid for the lifetime `'a` as defined here...
...
13 |         self.lines.push(Box::new(item));
   |                         ^^^^^^^^^^^^^^ ...so that the type `T` will meet its required lifetime bounds
   |
help: consider adding an explicit lifetime bound
   |
12 |     fn add<T: Display + 'a>(&mut self, item: T) {
   |                       ++++

For more information about this error, try `rustc --explain E0309`.
error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- `lines` is a `Vec<Box<dyn Display + 'a>>`: boxed values of any type that implements `Display`, valid for the report's `'a`. `Box<dyn Display>` alone would mean `+ 'static` here, as in the lesson on `'static`. `+ 'a` lets the boxes hold borrowed data.
- `add` boxes any `T: Display` and pushes it. E0309, "the parameter type `T` may not live long enough": `T` "must be valid for the lifetime `'a`", and it could be a type with a shorter-lived reference in it.
- The help adds the bound: `T: Display + 'a`.

The E0309 page: "Outlives annotations (e.g., T: 'a) are used to guarantee that all the data in T is valid for at least the lifetime 'a."

```console runnable
$ grep -n "fn add" src/main.rs
12:    fn add<T: Display + 'a>(&mut self, item: T) {
$ cargo run -q
- 42
- a literal
- ferris
```

- `42`, `"a literal"` and `&name` all meet `T: 'a`. An `i32` and a `&'static str` hold no reference that can expire, and `&name` borrows `name`, which lives until the end of `main`, after the report's last use.
- `- {line}` prints each box with its value's `Display`.

`'static` would satisfy E0309 as well, and refuse the borrowed value:

```console runnable
$ grep -n "fn add" src/main.rs
12:    fn add<T: Display + 'static>(&mut self, item: T) {
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error[E0597]: `name` does not live long enough
  --> src/main.rs:28:16
   |
24 |     let name = String::from("ferris");
   |         ---- binding `name` declared here
...
28 |     report.add(&name);
   |     -----------^^^^^-
   |     |          |
   |     |          borrowed value does not live long enough
   |     argument requires that `name` is borrowed for `'static`
29 |     report.print();
30 | }
   | - `name` dropped here while still borrowed
   |
note: requirement that the value outlives `'static` introduced here
  --> src/main.rs:12:25
   |
12 |     fn add<T: Display + 'static>(&mut self, item: T) {
   |                         ^^^^^^^

For more information about this error, try `rustc --explain E0597`.
error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- `T: Display + 'static` meets `dyn Display + 'a` for any `'a`, so `add` compiles. `report.add(&name)` doesn't: "argument requires that `name` is borrowed for `'static`", the E0597 of the lesson on `'static`.
- The note points at the `'static` in `add`. With `'a`, a borrowed value only has to outlive the report.

With `'a` back, the bound still ties each borrowed value to the report:

```console runnable
$ sed -n "/fn main/,\$p" src/main.rs
fn main() {
    let mut report = Report::new();
    report.add(42);
    {
        let name = String::from("ferris");
        report.add(&name);
    }
    report.print();
}
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error[E0597]: `name` does not live long enough
  --> src/main.rs:28:20
   |
27 |         let name = String::from("ferris");
   |             ---- binding `name` declared here
28 |         report.add(&name);
   |                    ^^^^^ borrowed value does not live long enough
29 |     }
   |     - `name` dropped here while still borrowed
30 |     report.print();
   |     ------ borrow later used here

For more information about this error, try `rustc --explain E0597`.
error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- E0597, "`name` does not live long enough": `report.add(&name)` stores a borrow of `name` in `report`, `name` is dropped at the end of the inner block, and `report.print()` uses the report after that.
- It's the rule from the lesson on structs with references: a `Report<'a>` can't outlive what it borrows.

## Bounds the compiler infers

Rust by Example writes a `T: 'a` on a struct, `struct Ref<'a, T: 'a>(&'a T);`, with the comment "`T` is bounded such that any *references* in `T` must outlive `'a`". The compiler infers that bound. The Reference: "Lifetime bounds required for types to be well-formed are sometimes inferred." A `&'a T` is valid only if `T: 'a`, so a type with such a field gets the bound without it being written. A compiler lint that's off by default, `explicit_outlives_requirements`, finds bounds written anyway:

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

#[derive(Debug)]
struct Ref<'a, T: 'a>(&'a T);

fn print_ref<'a, T>(t: &'a T)
where
    T: Debug + 'a,
{
    println!("`print_ref`: t is {t:?}");
}

fn main() {
    let x = 7;
    let ref_x = Ref(&x);
    print_ref(&ref_x);
    print_ref(ref_x.0);
}
$ cargo clippy -q -- -W explicit-outlives-requirements
warning: outlives requirements can be inferred
 --> src/main.rs:4:17
  |
4 | struct Ref<'a, T: 'a>(&'a T);
  |                 ^^^^ help: remove this bound
  |
  = note: requested on the command line with `-W explicit-outlives-requirements`
```

- `-W explicit-outlives-requirements` turns the lint on for one run. It's the compiler's own lint, so there's no `clippy::` in its name.
- "outlives requirements can be inferred", with "help: remove this bound", on the struct's `T: 'a`.
- The lint checks type definitions, and says nothing about `print_ref`'s `T: Debug + 'a`. That one is implied too. The Reference: "Implied bounds are added for all parameters and outputs of functions." `t: &'a T` is valid only if `T: 'a`, so the body may assume it.

```console runnable
$ grep -n -A2 -E "struct Ref|^fn print_ref" src/main.rs
4:struct Ref<'a, T>(&'a T);
5-
6:fn print_ref<'a, T>(t: &'a T)
7-where
8-    T: Debug,
$ cargo clippy -q -- -W explicit-outlives-requirements
warning: the following explicit lifetimes could be elided: 'a
 --> src/main.rs:6:14
  |
6 | fn print_ref<'a, T>(t: &'a T)
  |              ^^         ^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_lifetimes
  = note: `#[warn(clippy::needless_lifetimes)]` on by default
help: elide the lifetimes
  |
6 - fn print_ref<'a, T>(t: &'a T)
6 + fn print_ref<T>(t: &T)
  |
```

- With both bounds gone, `'a` appears once in `print_ref`, on `t`, and Clippy's `needless_lifetimes` asks to elide it: `fn print_ref<T>(t: &T)`.

```console runnable
$ grep -n -A2 -E "struct Ref|^fn print_ref" src/main.rs
4:struct Ref<'a, T>(&'a T);
5-
6:fn print_ref<T: Debug>(t: &T) {
7-    println!("`print_ref`: t is {t:?}");
8-}
$ cargo clippy -q -- -W explicit-outlives-requirements
$ cargo run -q
`print_ref`: t is Ref(7)
`print_ref`: t is 7
```

- Both lints are quiet. `print_ref` prints a `Ref`, then the `&i32` in its field.

Only lifetime bounds are inferred. The Reference: "Only lifetime bounds are implied, trait bounds still have to be explicitly added." And only from types in the signature: `Report::add` takes `item: T`, a value, so nothing there implies `T: 'a`, and E0309 asked for it.

## A lifetime on a trait

Rust by Example: "Annotation of lifetimes in trait methods basically are similar to functions. Note that impl may have annotation of lifetimes too." A trait can also have a lifetime parameter of its own, for implementors that borrow from what a method is given. Here's a trait for values parsed from one line of text, and an `Entry` that borrows its key and value from the line:

```console runnable
$ cat src/main.rs
trait FromLine: Sized {
    fn from_line(line: &str) -> Option<Self>;
}

struct Entry<'a> {
    key: &'a str,
    value: &'a str,
}

impl<'a> FromLine for Entry<'a> {
    fn from_line(line: &str) -> Option<Self> {
        let (key, value) = line.split_once('=')?;
        Some(Entry {
            key: key.trim(),
            value: value.trim(),
        })
    }
}

fn main() {
    for line in "name = ferris\nage = 8".lines() {
        if let Some(entry) = Entry::from_line(line) {
            println!("{}: {}", entry.key, entry.value);
        }
    }
}
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error: lifetime may not live long enough
  --> src/main.rs:13:9
   |
10 |   impl<'a> FromLine for Entry<'a> {
   |        -- lifetime `'a` defined here
11 |       fn from_line(line: &str) -> Option<Self> {
   |                          - let's call the lifetime of this reference `'1`
12 |           let (key, value) = line.split_once('=')?;
13 | /         Some(Entry {
14 | |             key: key.trim(),
15 | |             value: value.trim(),
16 | |         })
   | |__________^ associated function was supposed to return data with lifetime `'a` but it is returning data with lifetime `'1`

error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- `from_line(line: &str) -> Option<Self>`: by rule 1, `line` has a lifetime of its own, `'1` here, unrelated to anything else. `Self` is `Entry<'a>`, and the `impl` header fixes `'a`.
- "associated function was supposed to return data with lifetime `'a` but it is returning data with lifetime `'1`": the key and value are slices of `line`, and nothing says `line` lives for `'a`.

Writing `'a` in the implementation's method doesn't help:

```console runnable
$ grep -n "fn from_line" src/main.rs
2:    fn from_line(line: &str) -> Option<Self>;
11:    fn from_line(line: &'a str) -> Option<Self> {
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error[E0308]: method not compatible with trait
  --> src/main.rs:11:5
   |
11 |     fn from_line(line: &'a str) -> Option<Self> {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ lifetime mismatch
   |
   = note: expected signature `fn(&_) -> Option<_>`
              found signature `fn(&'a _) -> Option<_>`
note: the anonymous lifetime defined here...
  --> src/main.rs:2:24
   |
 2 |     fn from_line(line: &str) -> Option<Self>;
   |                        ^^^^
note: ...does not necessarily outlive the lifetime `'a` as defined here
  --> src/main.rs:10:6
   |
10 | impl<'a> FromLine for Entry<'a> {
   |      ^^

For more information about this error, try `rustc --explain E0308`.
error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- E0308, "method not compatible with trait", a "lifetime mismatch". The trait says `from_line` takes a `&str` of any lifetime, and this one takes only a `&'a str`. An implementation has to accept every call the trait's signature allows.

The trait has to make room for the lifetime:

```console runnable
$ cat src/main.rs
trait FromLine<'a>: Sized {
    fn from_line(line: &'a str) -> Option<Self>;
}

struct Entry<'a> {
    key: &'a str,
    value: &'a str,
}

impl<'a> FromLine<'a> for Entry<'a> {
    fn from_line(line: &'a str) -> Option<Self> {
        let (key, value) = line.split_once('=')?;
        Some(Entry {
            key: key.trim(),
            value: value.trim(),
        })
    }
}

impl FromLine<'_> for u32 {
    fn from_line(line: &str) -> Option<Self> {
        line.trim().parse().ok()
    }
}

fn parse_all<'a, T: FromLine<'a>>(text: &'a str) -> Vec<T> {
    let mut items = Vec::new();
    for line in text.lines() {
        if let Some(item) = T::from_line(line) {
            items.push(item);
        }
    }
    items
}

fn main() {
    let text = String::from("name = ferris\nage = 8\nno equals sign");
    let entries: Vec<Entry<'_>> = parse_all(&text);
    for entry in &entries {
        println!("{}: {}", entry.key, entry.value);
    }
    let numbers: Vec<u32> = parse_all("1\n2\nthree\n4");
    println!("{numbers:?}");
}
$ cargo clippy -q
$ cargo run -q
name: ferris
age: 8
[1, 2, 4]
```

- `trait FromLine<'a>` declares a lifetime parameter, as a struct does, and `from_line(line: &'a str)` uses it. An implementation can now tie `Self` to the line.
- `impl<'a> FromLine<'a> for Entry<'a>`: an `Entry<'a>` is made from a `&'a str`. The header declares `'a` once, and uses it in the trait and in the type.
- `impl FromLine<'_> for u32`: a number doesn't borrow from the line, so this header doesn't name the lifetime, and uses `'_` as the lesson on structs with references did. Its `from_line(line: &str)` takes a line of any lifetime, which is more than the trait asks for, and that's allowed.
- `parse_all<'a, T: FromLine<'a>>(text: &'a str) -> Vec<T>`: `T: FromLine<'a>` is a trait bound with a lifetime in it. `text.lines()` gives `&'a str` lines, each one passed to `T::from_line`, so an `Entry` can keep borrowing from `text`. The lines that give `None` are skipped.
- The type of each result picks the implementation: `Vec<Entry<'_>>` borrows from `text`, and `Vec<u32>` owns its numbers.

## Reading thread::scope

The lesson on `'static` started scoped threads that borrow. Their signatures, from the standard library's docs:

```rust
pub fn scope<'env, F, T>(f: F) -> T
where
    F: for<'scope> FnOnce(&'scope Scope<'scope, 'env>) -> T,

pub struct Scope<'scope, 'env: 'scope> { /* private fields */ }

impl<'scope, 'env> Scope<'scope, 'env> {
    pub fn spawn<F, T>(&'scope self, f: F) -> ScopedJoinHandle<'scope, T>
    where
        F: FnOnce() -> T + Send + 'scope,
        T: Send + 'scope,
}
```

- `'scope` is "the lifetime of the scope itself. That is: the time during which new scoped threads may be spawned, and also the time during which they might still be running." It "ends after `f` returns and all scoped threads have been joined".
- `'env` is "the lifetime of whatever is borrowed by the scoped threads". `Scope<'scope, 'env: 'scope>` puts a bound between the two: what the threads borrow lasts at least as long as the scope.
- `s.spawn` asks for `F: 'scope`, where `thread::spawn` asks for `F: 'static`. A scoped thread's closure may borrow anything that lasts the whole scope.
- `for<'scope>` says that `f` must work with a `Scope` of any lifetime, since `scope` picks it, not its caller. [[advanced-lifetimes]] covers `for<'a>` bounds.

A variable declared inside `f` is dropped when `f` returns, before the scope ends:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let v = vec![1, 2, 3];
    thread::scope(|s| {
        let total: i32 = v.iter().sum();
        s.spawn(|| println!("total: {total}"));
        s.spawn(|| println!("first: {}", v[0]));
    });
    println!("v is still here: {v:?}");
}
$ cargo build
   Compiling outlives v0.1.0 (/home/learner/lab/outlives)
error[E0373]: closure may outlive the current function, but it borrows `total`, which is owned by the current function
 --> src/main.rs:7:17
  |
5 |     thread::scope(|s| {
  |                    - has type `&'1 Scope<'1, '_>`
6 |         let total: i32 = v.iter().sum();
7 |         s.spawn(|| println!("total: {total}"));
  |                 ^^                   ----- `total` is borrowed here
  |                 |
  |                 may outlive borrowed value `total`
  |
note: function requires argument type to outlive `'1`
 --> src/main.rs:7:9
  |
7 |         s.spawn(|| println!("total: {total}"));
  |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
help: to force the closure to take ownership of `total` (and any other referenced variables), use the `move` keyword
  |
7 |         s.spawn(move || println!("total: {total}"));
  |                 ++++

For more information about this error, try `rustc --explain E0373`.
error: could not compile `outlives` (bin "outlives") due to 1 previous error
```

- E0373, "closure may outlive the current function, but it borrows `total`, which is owned by the current function". The current function is the closure passed to `scope`, and `total` is its variable.
- `s` "has type `&'1 Scope<'1, '_>`": `'1` is `'scope`, and `'_` is `'env`. "function requires argument type to outlive `'1`" is `spawn`'s `F: 'scope`.
- The help is `move`, as for `thread::spawn`.

```console runnable
$ grep -n "s.spawn" src/main.rs
7:        s.spawn(move || println!("total: {total}"));
8:        s.spawn(|| println!("first: {}", v[0]));
$ cargo run -q | sort
first: 1
total: 6
v is still here: [1, 2, 3]
```

- The first thread owns a copy of `total`, an `i32`. The second still borrows `v`, which `main` owns and which outlives the scope: `v` is borrowed for `'env`.
- The two threads run at the same time, so their lines can come in either order, and `sort` puts them in a fixed one. `v is still here` prints after `scope` returns.

## Bounds at a glance

| Written | Read |
| --- | --- |
| `fn f<'s>(words: &[&'s str]) -> &'s str` | the result borrows the strings, not the slice |
| `'b: 'a` | `'b` lasts at least as long as `'a` |
| `T: 'a` | every reference in `T` outlives `'a`, and a type with none meets it |
| `trait FromLine<'a>` | an implementation may tie `Self` to the `'a` of a method's input |

## Check yourself

```quiz
id: two-lifetimes-pick
question: "With `fn longest_word<'a>(words: &'a [&'a str]) -> &'a str`, why can't `pick` return `longest_word(&words)` for its own `Vec<&str>` of words from `text`?"
options:
  - text: "The shared `'a` gives the result the borrow of `words` as well, and `pick` drops `words` when it returns"
    correct: true
  - text: "The words in the vector are copies, so they don't point into `text`"
    why: "They're slices of `text`. Only the signature ties them to the vector."
  - text: "A function can't return a `&str` it got from a vector"
    why: "It can, with `fn longest_word<'s>(words: &[&'s str]) -> &'s str`."
explain: "E0515, \"cannot return value referencing local variable `words`\"."
```

```quiz
id: name-the-strings
question: "Which signature lets a caller use the result after the slice is gone?"
options:
  - text: "`fn longest_word<'s>(words: &[&'s str]) -> &'s str`"
    correct: true
  - text: "`fn longest_word<'a>(words: &'a [&'a str]) -> &'a str`"
    why: "The result has the slice's lifetime too."
  - text: "`fn longest_word(words: &[&str]) -> &str`"
    why: "E0106: two input lifetimes, and the output doesn't say which one."
explain: "The slice's lifetime stays elided, and only the strings' is tied to the result. `fn longest_word<'w, 's>(words: &'w [&'s str]) -> &'s str` means the same, and Clippy asks to elide `'w`."
```

```quiz
id: outlives-reads
question: "What does the bound `'b: 'a` say?"
options:
  - text: "`'b` lasts at least as long as `'a`, so a `&'b str` can be used where a `&'a str` is asked for"
    correct: true
  - text: "`'b` ends before `'a`"
    why: "It's the other way around: read the colon as \"outlives\"."
  - text: "`'a` and `'b` are the same lifetime"
    why: "`'b` may last longer. It can't be shorter."
explain: "The Reference: \"'a: 'b means that 'a lasts at least as long as 'b\"."
```

```quiz
id: type-outlives
question: "Which types meet `T: 'a`, for a lifetime `'a` of a report that borrows `name`?"
options:
  - text: "`i32`, `&'static str`, and a `&String` that borrows `name`, if `name` outlives the report"
    correct: true
  - text: "Only references whose lifetime is exactly `'a`"
    why: "Longer-lived references meet it, and types with no references at all."
  - text: "Only types with no references, like `i32` and `String`"
    why: "Those meet it, and so does a reference that outlives `'a`."
explain: "The Reference: \"T: 'a means that all lifetime parameters of T outlive 'a\"."
```

```quiz
id: e0309-bound
question: "`add<T: Display>(&mut self, item: T)` pushes `Box::new(item)` into a `Vec<Box<dyn Display + 'a>>`, and gets E0309. Which bound lets it hold borrowed values?"
options:
  - text: "`T: Display + 'a`"
    correct: true
  - text: "`T: Display + 'static`"
    why: "It compiles, and refuses `&name`: \"argument requires that `name` is borrowed for `'static`\"."
  - text: "`&'a mut self`"
    why: "How long `self` is borrowed doesn't matter. The box keeps a `T`, so `T` needs the bound."
explain: "The help says it: \"consider adding an explicit lifetime bound\", `T: Display + 'a`."
```

```quiz
id: implied-outlives
question: "Why does `struct Ref<'a, T>(&'a T);` need no `T: 'a`?"
options:
  - text: "A `&'a T` is valid only if `T: 'a`, and the compiler infers the bounds a type needs to be well formed"
    correct: true
  - text: "`T` can't hold references in a struct"
    why: "It can: `Ref<&str>` is a fine type."
  - text: "Lifetime bounds are never written on structs"
    why: "They can be, and `explicit_outlives_requirements` flags the ones that can be inferred."
explain: "The Reference: \"Lifetime bounds required for types to be well-formed are sometimes inferred.\" Trait bounds never are."
```

```quiz
id: trait-lifetime-param
question: "Why can't `Entry<'a>` implement `trait FromLine { fn from_line(line: &str) -> Option<Self>; }` by borrowing from `line`?"
options:
  - text: "The trait's `line` can have any lifetime, unrelated to `'a`, so an `Entry<'a>` can't hold slices of it. `FromLine<'a>` with `line: &'a str` can tie them"
    correct: true
  - text: "A trait can't be implemented for a type with a lifetime parameter"
    why: "`impl<'a> FromLine for Entry<'a>` is a fine header. The method's body is what fails."
  - text: "Writing `line: &'a str` in the implementation fixes it"
    why: "E0308, \"method not compatible with trait\": the implementation must accept every `&str` the trait's signature allows."
explain: "Rust by Example: \"Annotation of lifetimes in trait methods basically are similar to functions.\""
```

```quiz
id: scope-local-borrow
question: "In `thread::scope(|s| { let total = 6; s.spawn(|| println!(\"{total}\")); });`, why is borrowing `total` E0373?"
options:
  - text: "`total` is dropped when the closure passed to `scope` returns, and a scoped thread may run until the scope ends, after that"
    correct: true
  - text: "Scoped threads can't borrow anything"
    why: "They can borrow what was declared before `scope`, which lasts for `'env`."
  - text: "An `i32` can't be shared between threads"
    why: "It can. The error is about how long `total` lives, and `move` fixes it."
explain: "`s.spawn` asks for `F: 'scope`, and `'scope` \"ends after `f` returns and all scoped threads have been joined\"."
```

```command
id: explain-e0309
question: "Show the full explanation of the error a generic type gets when it may not live as long as a bound asks."
accept: [rustc --explain E0309]
pattern: '^rustc --explain [Ee]0309$'
placeholder: rustc --explain …
```

## Practice

```task
id: next-word
title: A cursor through the text
goal: |
  `~/lab/crates/cursor` splits text into words with a cursor: `rest` is a `&str` that holds what's left of the text, and `next_word` splits a word off it and moves it forward. `words` doesn't compile, E0499 in its loop: `next_word`'s one `'a` ties the borrow of `rest` to the text it points into, so the first call's borrow never ends. Fix `next_word`'s signature; the bodies are right:

  - `next_word(&mut rest)` returns the first word of `rest`, skipping the whitespace before it, and moves `rest` past the word, or returns `None` once only whitespace is left
  - `words(text)` returns every word of `text`, in order
  - a word borrows the text, not the cursor, so it can be used after the cursor is gone
hints:
  - "The words are slices of the text, as `longest_word`'s result was one of the strings. Name only the text's lifetime: `rest: &mut &'s str`, and `Option<&'s str>` for the result."
  - "With `&'a mut &'a str`, the borrow of `rest` has to last as long as the text. Behind a `&mut`, the compiler can't shorten the text's lifetime to fit, so the loop can't borrow `rest` again."
  - "Clippy's `needless_lifetimes` flags a lifetime that's named on the `&mut` and used nowhere else. Leave that one elided."
folder: /home/learner/lab/crates/cursor
setup: |
  @include shared/lifetime-bounds.sh
checks:
  - name: cursor passes the tests
    run: |
      sy-test /home/learner/lab/crates/cursor <<'RS'
      use cursor::{next_word, words};

      #[test]
      fn one_word_at_a_time() {
          let mut rest = "  the quick\tfox ";
          assert_eq!(next_word(&mut rest), Some("the"));
          assert_eq!(rest, " quick\tfox ");
          assert_eq!(next_word(&mut rest), Some("quick"));
          assert_eq!(next_word(&mut rest), Some("fox"));
          assert_eq!(next_word(&mut rest), None);
          assert_eq!(rest, "");
      }

      #[test]
      fn all_the_words() {
          assert_eq!(words("one two  three"), ["one", "two", "three"]);
          assert!(words(" \n ").is_empty());
      }

      #[test]
      fn a_word_outlives_the_cursor() {
          let text = String::from("first second");
          let first;
          {
              let mut rest: &str = &text;
              first = next_word(&mut rest);
          }
          assert_eq!(first, Some("first"));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/cursor
    expect: ok
solution: |
  cd /home/learner/lab/crates/cursor
  cat > src/lib.rs <<'RS'
  /// Splits the first word off `rest`, and moves `rest` past it. Whitespace before the word is
  /// skipped. `None` once only whitespace is left, and `rest` is empty then.
  pub fn next_word<'s>(rest: &mut &'s str) -> Option<&'s str> {
      let text = rest.trim_start();
      if text.is_empty() {
          *rest = text;
          return None;
      }
      let end = text.find(char::is_whitespace).unwrap_or(text.len());
      let (word, tail) = text.split_at(end);
      *rest = tail;
      Some(word)
  }

  /// Every word of `text`, in order.
  pub fn words(text: &str) -> Vec<&str> {
      let mut rest = text;
      let mut found = Vec::new();
      while let Some(word) = next_word(&mut rest) {
          found.push(word);
      }
      found
  }
  RS
  cargo build
```

```task
id: report-borrowed
title: A report that borrows
goal: |
  `~/lab/crates/report` keeps values to print later, as `Box<dyn Display>`. Each value must be `'static`, so a report can't hold a borrowed `&String`: E0597, "argument requires that `name` is borrowed for `'static`". Give `Report` a lifetime, so it holds any `Display` value that outlives it:

  - `Report::new()` makes an empty report
  - `add(item)` keeps `item`: a number, a string literal, a `String`, or a reference to a value that outlives the report
  - `render()` returns each value on a line of its own, after `- `, in the order they were added, and an empty string for an empty report
hints:
  - "Three places name the lifetime: `pub struct Report<'a>`, the trait object, `Box<dyn Display + 'a>`, and the `impl` header, `impl<'a> Report<'a>`."
  - "`add` keeps a `T` for as long as the report lives: `T: Display + 'a`, as E0309's help asks."
  - "`#[derive(Default)]` works with the lifetime, so `new` can stay as it is."
folder: /home/learner/lab/crates/report
setup: |
  @include shared/lifetime-bounds.sh
checks:
  - name: report passes the tests
    run: |
      sy-test /home/learner/lab/crates/report <<'RS'
      use report::Report;

      #[test]
      fn owned_and_static_values() {
          let mut report = Report::new();
          report.add(42);
          report.add("a literal");
          report.add(String::from("owned"));
          assert_eq!(report.render(), "- 42\n- a literal\n- owned\n");
      }

      #[test]
      fn borrowed_values() {
          let name = String::from("ferris");
          let count = 3;
          let mut report = Report::new();
          report.add(&name);
          report.add(&count);
          assert_eq!(report.render(), "- ferris\n- 3\n");
      }

      #[test]
      fn a_report_of_borrowed_names() {
          fn describe(names: &[String]) -> String {
              let mut report = Report::new();
              for name in names {
                  report.add(name);
              }
              report.render()
          }
          let names = [String::from("a"), String::from("b")];
          assert_eq!(describe(&names), "- a\n- b\n");
      }

      #[test]
      fn an_empty_report() {
          assert_eq!(Report::new().render(), "");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/report
    expect: ok
solution: |
  cd /home/learner/lab/crates/report
  cat > src/lib.rs <<'RS'
  use std::fmt::Display;

  /// Values to print later, one per line.
  #[derive(Default)]
  pub struct Report<'a> {
      lines: Vec<Box<dyn Display + 'a>>,
  }

  impl<'a> Report<'a> {
      pub fn new() -> Self {
          Self::default()
      }

      /// Keeps `item`, to print when the report is rendered.
      pub fn add<T: Display + 'a>(&mut self, item: T) {
          self.lines.push(Box::new(item));
      }

      /// Each value on a line of its own, after `- `.
      pub fn render(&self) -> String {
          let mut out = String::new();
          for line in &self.lines {
              out += &format!("- {line}\n");
          }
          out
      }
  }
  RS
  cargo build
```

```task
id: parse-entries
title: Values that borrow their line
goal: |
  `~/lab/crates/entries` parses text one line at a time with a trait, `FromLine`. `Entry` borrows its key and value from the line, and doesn't compile: "lifetime may not live long enough", because `from_line` takes a line of any lifetime. Give the trait a lifetime parameter, update the implementations and `parse_all`, and add one more implementation:

  - `Entry::from_line(line)` returns the key and value of a `key = value` line, trimmed, borrowed from the line, or `None` without an `=`
  - `u32::from_line(line)` returns the number on the line, or `None`
  - `<&str>::from_line(line)` returns the line trimmed, or `None` when it's empty or starts with `#` once trimmed
  - `parse_all(text)` returns the values of the lines of `text` that hold one, in order, still borrowing from `text`
hints:
  - "`pub trait FromLine<'a>: Sized` and `fn from_line(line: &'a str) -> Option<Self>`. Then `impl<'a> FromLine<'a> for Entry<'a>`, and `impl FromLine<'_> for u32`, which borrows nothing."
  - "For the lines, `Self` is a `&'a str`: `impl<'a> FromLine<'a> for &'a str`. `line.trim()` is a slice of the line, so it has the line's lifetime."
  - "`parse_all` passes the lines of `text` to `from_line`, so `text` needs the trait's lifetime: `fn parse_all<'a, T: FromLine<'a>>(text: &'a str) -> Vec<T>`."
folder: /home/learner/lab/crates/entries
setup: |
  @include shared/lifetime-bounds.sh
checks:
  - name: entries passes the tests
    run: |
      sy-test /home/learner/lab/crates/entries <<'RS'
      use entries::{Entry, FromLine, parse_all};

      #[test]
      fn an_entry_borrows_from_its_line() {
          let line = String::from("  name =  ferris ");
          let entry = Entry::from_line(&line).unwrap();
          let (key, value): (&str, &str) = (entry.key, entry.value);
          assert_eq!((key, value), ("name", "ferris"));
          assert!(Entry::from_line("no equals sign").is_none());
      }

      #[test]
      fn numbers_one_per_line() {
          let numbers: Vec<u32> = parse_all("1\n 2 \nthree\n4");
          assert_eq!(numbers, [1, 2, 4]);
      }

      #[test]
      fn entries_borrow_from_the_text() {
          let text = String::from("name = ferris\n# a comment\nage = 8");
          let entries: Vec<Entry<'_>> = parse_all(&text);
          assert_eq!(entries.len(), 2);
          assert_eq!((entries[1].key, entries[1].value), ("age", "8"));
      }

      #[test]
      fn the_lines_that_hold_something() {
          let text = String::from("first\n\n  # skip me\n  second  \n");
          let lines: Vec<&str> = parse_all(&text);
          assert_eq!(lines, ["first", "second"]);
          assert_eq!(<&str>::from_line(" # note"), None);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/entries
    expect: ok
solution: |
  cd /home/learner/lab/crates/entries
  cat > src/lib.rs <<'RS'
  /// A value parsed from one line of text.
  pub trait FromLine<'a>: Sized {
      /// The value in `line`, or `None` when the line doesn't hold one.
      fn from_line(line: &'a str) -> Option<Self>;
  }

  /// A `key = value` line, with the whitespace around both trimmed.
  pub struct Entry<'a> {
      pub key: &'a str,
      pub value: &'a str,
  }

  impl<'a> FromLine<'a> for Entry<'a> {
      fn from_line(line: &'a str) -> Option<Self> {
          let (key, value) = line.split_once('=')?;
          Some(Entry {
              key: key.trim(),
              value: value.trim(),
          })
      }
  }

  impl FromLine<'_> for u32 {
      fn from_line(line: &str) -> Option<Self> {
          line.trim().parse().ok()
      }
  }

  impl<'a> FromLine<'a> for &'a str {
      fn from_line(line: &'a str) -> Option<Self> {
          let line = line.trim();
          if line.is_empty() || line.starts_with('#') {
              None
          } else {
              Some(line)
          }
      }
  }

  /// The values of the lines of `text` that hold one, in order.
  pub fn parse_all<'a, T: FromLine<'a>>(text: &'a str) -> Vec<T> {
      let mut items = Vec::new();
      for line in text.lines() {
          if let Some(item) = T::from_line(line) {
              items.push(item);
          }
      }
      items
  }
  RS
  cargo build
```
