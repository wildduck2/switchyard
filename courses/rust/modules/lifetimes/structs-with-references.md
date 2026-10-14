---
id: structs-with-references
title: "Structs with references"
summary: "A struct can hold a reference once it names the reference's lifetime, as in `struct ImportantExcerpt<'a> { part: &'a str }`, and then no instance outlives what it borrows. Its `impl` block declares the lifetime too, `impl<'a>`, or writes `'_` when no method names it; E0261 and E0726 point at the header when it does neither. A method that returns `&'a str` instead of `&str` hands out data that outlives the borrow of the struct, which is how a struct walks through text the way `str::Split` does. A struct can't borrow from its own field, so it keeps an index or owns a copy instead."
minutes: 40
objectives:
  - "Declare a struct that holds a reference, and read E0106 when a field's lifetime is missing"
  - "Write the `impl` block of such a struct, `impl<'a> S<'a>` or `impl S<'_>`, and fix E0261 and E0726 in its header"
  - "Give a constructor the struct's lifetime, fixing E0621"
  - "Return `&'a str` rather than `&str` from a method, so results outlive the borrow of the struct, after reading the E0515 and E0499 that `&str` causes"
  - "Replace a reference into the struct's own field with an index or an owned copy, after E0505 and E0515"
sources:
  - title: The Rust Programming Language, Lifetimes in Struct Definitions
    url: https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html#in-struct-definitions
  - title: The Rust Programming Language, Lifetimes in Method Definitions
    url: https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html#in-method-definitions
  - title: std::str::Split
    url: https://doc.rust-lang.org/std/str/struct.Split.html
resources:
  - title: Rust by Example, Structs
    url: https://doc.rust-lang.org/rust-by-example/scope/lifetime/struct.html
    kind: guide
    note: "A tuple struct, a struct with two references and an enum, each holding a reference with its lifetime."
  - title: Rust by Example, Methods
    url: https://doc.rust-lang.org/rust-by-example/scope/lifetime/methods.html
    kind: guide
    note: "Methods with their lifetimes written out, the way rule 1 fills them in."
  - title: Error code E0726
    url: https://doc.rust-lang.org/error_codes/E0726.html
    kind: reference
    note: "The \"implicit elided lifetime\" error, explained for an `async fn` parameter; an `impl` header gets the same error and the same fix, `'_`."
---

## A struct that holds a reference

The structs so far that kept text owned it, as a `String`. [[structs-and-methods]] showed the other choice, a `Word<'a>` that borrows its text, and the E0597 it gets when it outlives that text. This lesson writes such structs, their `impl` blocks and their methods. First, a struct with a `&str` field and no lifetime, in a new package, `excerpts`:

```console runnable
$ cargo new excerpts
    Creating binary (application) `excerpts` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct ImportantExcerpt {
    part: &str,
}

fn main() {
    let novel = String::from("Call me Ishmael. Some years ago...");
    let first_sentence = novel.split('.').next().unwrap();
    let i = ImportantExcerpt {
        part: first_sentence,
    };
    println!("{}", i.part);
}
$ cargo build
   Compiling excerpts v0.1.0 (/home/learner/lab/excerpts)
error[E0106]: missing lifetime specifier
 --> src/main.rs:2:11
  |
2 |     part: &str,
  |           ^ expected named lifetime parameter
  |
help: consider introducing a named lifetime parameter
  |
1 ~ struct ImportantExcerpt<'a> {
2 ~     part: &'a str,
  |

For more information about this error, try `rustc --explain E0106`.
error: could not compile `excerpts` (bin "excerpts") due to 1 previous error
```

- E0106, "missing lifetime specifier", the error this module's first lesson showed for a function's return type, here for a field: `part: &str` doesn't say how long the `str` it points to has to live.
- No rule fills it in. Elision is for function signatures, and a field has nothing to take a lifetime from. The Book: "We can define structs to hold references, but in that case, we would need to add a lifetime annotation on every reference in the struct's definition."
- The help writes the fix: declare a lifetime parameter on the struct, `ImportantExcerpt<'a>`, and use it in the field, `&'a str`.

The Book's Listing 10-24, with the help applied:

```console runnable
$ cat src/main.rs
struct ImportantExcerpt<'a> {
    part: &'a str,
}

fn main() {
    let novel = String::from("Call me Ishmael. Some years ago...");
    let first_sentence = novel.split('.').next().unwrap();
    let i = ImportantExcerpt {
        part: first_sentence,
    };
    println!("{}", i.part);
}
$ cargo run -q
Call me Ishmael
```

- `struct ImportantExcerpt<'a>` declares the lifetime parameter after the struct's name, in angle brackets, like a type parameter, and `part: &'a str` uses it. The Book: "This annotation means an instance of `ImportantExcerpt` can't outlive the reference it holds in its `part` field."
- `novel.split('.')` cuts `novel` at each `.`, and `.next()` takes the first piece, `Some("Call me Ishmael")`. `unwrap` takes it out of the `Some`; `split` always has at least one piece, so it can't panic here.
- `i` borrows from `novel`, which lives to the end of `main`, as long as `i` does. It compiles, and prints `Call me Ishmael`.

`ImportantExcerpt<'a>` is generic over a lifetime now, and every use of the type has one, written or elided. Enums take lifetime parameters the same way, as in `enum Token<'a> { Word(&'a str), Number(i64) }`. And a struct that holds an `ImportantExcerpt<'a>` has to declare `'a` too: the lifetime spreads to everything that holds the borrow.

## The impl block

The Book: "Lifetime names for struct fields always need to be declared after the `impl` keyword and then used after the struct's name because those lifetimes are part of the struct's type." Without the declaration:

```console runnable
$ cat src/main.rs
struct ImportantExcerpt<'a> {
    part: &'a str,
}

impl ImportantExcerpt<'a> {
    fn level(&self) -> i32 {
        3
    }
}

fn main() {
    let novel = String::from("Call me Ishmael. Some years ago...");
    let first_sentence = novel.split('.').next().unwrap();
    let i = ImportantExcerpt {
        part: first_sentence,
    };
    println!("{} {}", i.part, i.level());
}
$ cargo build
   Compiling excerpts v0.1.0 (/home/learner/lab/excerpts)
error[E0261]: use of undeclared lifetime name `'a`
 --> src/main.rs:5:23
  |
5 | impl ImportantExcerpt<'a> {
  |                       ^^ undeclared lifetime
  |
help: consider introducing lifetime `'a` here
  |
5 | impl<'a> ImportantExcerpt<'a> {
  |     ++++

For more information about this error, try `rustc --explain E0261`.
error: could not compile `excerpts` (bin "excerpts") due to 1 previous error
```

- E0261, "use of undeclared lifetime name `'a`": as in the lesson on annotations, a lifetime is declared before it's used, and `impl ImportantExcerpt<'a>` uses `'a` without declaring it.
- The help declares it after `impl`: `impl<'a> ImportantExcerpt<'a>`. Read it as "for any lifetime `'a`, the methods of `ImportantExcerpt<'a>`", like `impl<T> Point<T>` in [[generics-and-traits]].

Without any lifetime at all:

```console runnable
$ grep -n "^impl" src/main.rs
5:impl ImportantExcerpt {
$ cargo build
   Compiling excerpts v0.1.0 (/home/learner/lab/excerpts)
error[E0726]: implicit elided lifetime not allowed here
 --> src/main.rs:5:6
  |
5 | impl ImportantExcerpt {
  |      ^^^^^^^^^^^^^^^^ expected lifetime parameter
  |
help: indicate the anonymous lifetime
  |
5 | impl ImportantExcerpt<'_> {
  |                      ++++

For more information about this error, try `rustc --explain E0726`.
error: could not compile `excerpts` (bin "excerpts") due to 1 previous error
```

- E0726, "implicit elided lifetime not allowed here", "expected lifetime parameter": `ImportantExcerpt` with no `<...>` hides its lifetime. In a function's parameters a hidden lifetime compiles, as the last lesson showed, with at most a lint; in an `impl` header it's an error.
- The help: "indicate the anonymous lifetime", `impl ImportantExcerpt<'_>`, with the placeholder lifetime from the last lesson.

The Book's two methods, in an `impl<'a>` block:

```console runnable
$ cat src/main.rs
struct ImportantExcerpt<'a> {
    part: &'a str,
}

impl<'a> ImportantExcerpt<'a> {
    fn level(&self) -> i32 {
        3
    }

    fn announce_and_return_part(&self, announcement: &str) -> &str {
        println!("Attention please: {announcement}");
        self.part
    }
}

fn main() {
    let novel = String::from("Call me Ishmael. Some years ago...");
    let first_sentence = novel.split('.').next().unwrap();
    let i = ImportantExcerpt {
        part: first_sentence,
    };
    println!("level {}", i.level());
    let part = i.announce_and_return_part("an excerpt");
    println!("{part}");
}
$ cargo run -q
level 3
Attention please: an excerpt
Call me Ishmael
$ cargo clippy -q
```

- `level` takes `&self` and returns an `i32`, no reference. The Book: "The lifetime parameter declaration after `impl` and its use after the type name are required, but because of the first elision rule, we're not required to annotate the lifetime of the reference to `self`."
- `announce_and_return_part` takes `&self` and `announcement: &str`, and returns a `&str`. The Book: "There are two input lifetimes, so Rust applies the first lifetime elision rule and gives both `&self` and `announcement` their own lifetimes. Then, because one of the parameters is `&self`, the return type gets the lifetime of `&self`, and all lifetimes have been accounted for." That's rule 3.
- It returns `self.part`, a `&'a str`, where the signature promises a `&str` that lives as long as the borrow of `self`. A borrow of the struct can't last longer than `'a`, since the struct itself can't, so a `&'a str` lives long enough, and Rust shortens it to fit.
- `cargo clippy -q` prints nothing: `'a` is declared, then used once, in the header, and Clippy accepts that.

No method names `'a`, so the header can use the placeholder instead:

```console runnable
$ grep -n "^impl" src/main.rs
5:impl ImportantExcerpt<'_> {
$ cargo clippy -q && cargo run -q
level 3
Attention please: an excerpt
Call me Ishmael
```

- `impl ImportantExcerpt<'_>` reads "the methods of `ImportantExcerpt`, whatever its lifetime". The two headers mean the same here. `impl<'a>` is needed once a method names `'a`, as the next ones do.

## A constructor takes the struct's lifetime

A `new` that finds the first sentence itself:

```console runnable
$ cat src/main.rs
struct ImportantExcerpt<'a> {
    part: &'a str,
}

impl<'a> ImportantExcerpt<'a> {
    fn new(text: &str) -> Self {
        let part = match text.split_once('.') {
            Some((first, _)) => first,
            None => text,
        };
        ImportantExcerpt { part }
    }
}

fn main() {
    let novel = String::from("Call me Ishmael. Some years ago...");
    let i = ImportantExcerpt::new(&novel);
    println!("{}", i.part);
}
$ cargo build
   Compiling excerpts v0.1.0 (/home/learner/lab/excerpts)
error[E0621]: explicit lifetime required in the type of `text`
  --> src/main.rs:11:9
   |
11 |         ImportantExcerpt { part }
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^ lifetime `'a` required
   |
help: add explicit lifetime `'a` to the type of `text`
   |
 6 |     fn new(text: &'a str) -> Self {
   |                   ++

For more information about this error, try `rustc --explain E0621`.
error: could not compile `excerpts` (bin "excerpts") due to 1 previous error
```

- `text.split_once('.')` is `Some((before, after))`, cut at the first `.`, and `None` when there's no `.`. So `part` is the text before the first `.`, or all of it.
- E0621, "explicit lifetime required in the type of `text`". Inside `impl<'a> ImportantExcerpt<'a>`, `Self` is `ImportantExcerpt<'a>`, so the result has to hold a `&'a str`. `text: &str` has a lifetime of its own, elided, and nothing says it lasts for `'a`.
- No elision rule can help: the output, `Self`, has no elided lifetime to fill in. Its lifetime is `'a`, named by the `impl`.
- "lifetime `'a` required", and the help adds it to the type of `text`, `&'a str`. Its `++` marks the two characters to insert.

```console runnable
$ grep -n "fn new" src/main.rs
6:    fn new(text: &'a str) -> Self {
$ cargo clippy -q && cargo run -q
Call me Ishmael
```

- `fn new(text: &'a str) -> Self` says the excerpt borrows from `text`. Clippy is quiet, and the program prints `Call me Ishmael`.

## Return `&'a str`, not `&str`

The Book: "In method signatures inside the `impl` block, references might be tied to the lifetime of references in the struct's fields, or they might be independent." A getter, `part`, written the way rule 3 fills it in, and a function that uses it:

```console runnable
$ cat src/main.rs
struct ImportantExcerpt<'a> {
    part: &'a str,
}

impl<'a> ImportantExcerpt<'a> {
    fn new(text: &'a str) -> Self {
        let part = match text.split_once('.') {
            Some((first, _)) => first,
            None => text,
        };
        ImportantExcerpt { part }
    }

    fn part(&self) -> &str {
        self.part
    }
}

fn first_sentence(text: &str) -> &str {
    let excerpt = ImportantExcerpt::new(text);
    excerpt.part()
}

fn main() {
    let novel = String::from("Call me Ishmael. Some years ago...");
    println!("{}", first_sentence(&novel));
}
$ cargo build
   Compiling excerpts v0.1.0 (/home/learner/lab/excerpts)
error[E0515]: cannot return value referencing local variable `excerpt`
  --> src/main.rs:21:5
   |
21 |     excerpt.part()
   |     -------^^^^^^^
   |     |
   |     returns a value referencing data owned by the current function
   |     `excerpt` is borrowed here

For more information about this error, try `rustc --explain E0515`.
error: could not compile `excerpts` (bin "excerpts") due to 1 previous error
```

- `first_sentence` builds an `ImportantExcerpt` from its argument and returns the excerpt's part. Rule 2 gives its result `text`'s lifetime.
- E0515, "cannot return value referencing local variable `excerpt`". `part(&self) -> &str` gets, by rule 3, the lifetime of the borrow of `self`, here of `excerpt`, a local variable dropped at the end of `first_sentence`. "returns a value referencing data owned by the current function": as far as the signature says, the result points into `excerpt`.
- It doesn't: `self.part` points into `novel`, which outlives the call. The signature promises less than the body could.

`part` can say where its result really points, with the struct's lifetime:

```console runnable
$ grep -n "fn part" src/main.rs
14:    fn part(&self) -> &'a str {
$ cargo clippy -q && cargo run -q
Call me Ishmael
```

- `fn part(&self) -> &'a str`: the result borrows what the excerpt borrows, for `'a`, and not the excerpt. It can outlive `excerpt`, so `first_sentence` can return it, and the program prints `Call me Ishmael`.
- That's what the `impl<'a>` header is for: `part` names `'a`. Under `impl ImportantExcerpt<'_>` there would be no name to write.

Write `&'a str` when the result is a piece of the borrowed data, which a caller may want after the struct is gone. It's a promise, too: once `part` returns `&'a str`, it can never return something the struct owns. Write `&str`, rule 3's choice, when the result points into data the struct owns: [[structs-and-methods]]'s getters returned `&str` from `String` fields, and had to.

## A struct that walks through text

Rule 3 costs more with `&mut self`. `Fields` cuts a line at a separator, one field per call, the way a reader of comma-separated values would:

```console runnable
$ cat src/main.rs
struct Fields<'a> {
    rest: Option<&'a str>,
    sep: char,
}

impl<'a> Fields<'a> {
    fn new(line: &'a str, sep: char) -> Self {
        Fields {
            rest: Some(line),
            sep,
        }
    }

    fn next_field(&mut self) -> Option<&str> {
        let rest = self.rest?;
        match rest.split_once(self.sep) {
            Some((field, after)) => {
                self.rest = Some(after);
                Some(field)
            }
            None => {
                self.rest = None;
                Some(rest)
            }
        }
    }
}

fn main() {
    let line = String::from("ada,1815,london");
    let mut fields = Fields::new(&line, ',');
    let name = fields.next_field();
    let year = fields.next_field();
    println!("{name:?} {year:?}");
}
$ cargo build
   Compiling excerpts v0.1.0 (/home/learner/lab/excerpts)
error[E0499]: cannot borrow `fields` as mutable more than once at a time
  --> src/main.rs:33:16
   |
32 |     let name = fields.next_field();
   |                ------ first mutable borrow occurs here
33 |     let year = fields.next_field();
   |                ^^^^^^ second mutable borrow occurs here
34 |     println!("{name:?} {year:?}");
   |                ---- first borrow later used here

For more information about this error, try `rustc --explain E0499`.
error: could not compile `excerpts` (bin "excerpts") due to 1 previous error
```

- `rest` is the part of the line not yet read: `Some(line)` at the start, `None` once the last field is out. `let rest = self.rest?;` returns `None` early when it's `None`, as `?` does on an `Option` in a function that returns one.
- `split_once(self.sep)` cuts at the next separator: the field before it is returned, and `rest` moves past it. With no separator left, the rest is the last field.
- E0499, "cannot borrow `fields` as mutable more than once at a time", from [[ownership]]. By rule 3, the `Option<&str>` from `next_field(&mut self)` lives as long as the mutable borrow of `fields`. While `name` is alive, `fields` stays mutably borrowed, and the second call, which borrows it mutably again, is refused. "first borrow later used here" points at `name` in the `println!`.

The fields point into `line`, not into `fields`, and `'a` says so:

```console runnable
$ grep -n "fn next_field" src/main.rs
14:    fn next_field(&mut self) -> Option<&'a str> {
$ cargo clippy -q && cargo run -q
Some("ada") Some("1815")
```

- `Option<&'a str>`: each field borrows `line`, for `'a`. The mutable borrow of `fields` ends when `next_field` returns, so the second call is fine, and both fields print: `Some("ada") Some("1815")`.

The standard library's string splitters are structs like this. `line.split(',')` returns a `Split<'a, P>`: its docs show `pub struct Split<'a, P>` and, in its `Iterator` implementation, `type Item = &'a str`. Each piece borrows the string, not the `Split`:

```console runnable
$ cat src/main.rs
fn main() {
    let line = String::from("ada,1815,london");
    let name;
    {
        let mut parts = line.split(',');
        name = parts.next();
    }
    println!("{name:?}");
}
$ cargo run -q
Some("ada")
```

- `parts`, the `Split`, is dropped at the end of the inner block, and `name`, its first piece, is printed after that: `Some("ada")`. The piece borrows `line`, which is still alive.

[[closures-and-iterators]] turns a struct like `Fields` into an `Iterator`, with the same `&'a str` items.

## A struct can't borrow from itself

A struct that owns a line and keeps its first word at hand, pointing into the same line:

```console runnable
$ cat src/main.rs
struct Parsed<'a> {
    text: String,
    first: &'a str,
}

fn parse<'a>(text: String) -> Parsed<'a> {
    let first = text.split_whitespace().next().unwrap_or("");
    Parsed { text, first }
}

fn main() {
    let parsed = parse(String::from("hello world"));
    println!("{} | {}", parsed.first, parsed.text);
}
$ cargo build
   Compiling excerpts v0.1.0 (/home/learner/lab/excerpts)
error[E0515]: cannot return value referencing function parameter `text`
 --> src/main.rs:8:5
  |
7 |     let first = text.split_whitespace().next().unwrap_or("");
  |                 ---- `text` is borrowed here
8 |     Parsed { text, first }
  |     ^^^^^^^^^^^^^^^^^^^^^^ returns a value referencing data owned by the current function

error[E0505]: cannot move out of `text` because it is borrowed
 --> src/main.rs:8:14
  |
6 | fn parse<'a>(text: String) -> Parsed<'a> {
  |          --  ---- binding `text` declared here
  |          |
  |          lifetime `'a` defined here
7 |     let first = text.split_whitespace().next().unwrap_or("");
  |                 ---- borrow of `text` occurs here
8 |     Parsed { text, first }
  |     ---------^^^^---------
  |     |        |
  |     |        move out of `text` occurs here
  |     returning this value requires that `text` is borrowed for `'a`

Some errors have detailed explanations: E0505, E0515.
For more information about an error, try `rustc --explain E0505`.
error: could not compile `excerpts` (bin "excerpts") due to 2 previous errors
```

- E0515, "cannot return value referencing function parameter `text`": `first` borrows `text`, which belongs to `parse`.
- E0505, "cannot move out of `text` because it is borrowed": putting `text` into the struct moves it, and `first` still borrows it there. "returning this value requires that `text` is borrowed for `'a`": `Parsed<'a>` says `first` is valid for `'a`, a lifetime the caller picks, so the borrow of `text` would have to outlast the move.
- No lifetime means "as long as this struct's own `text` field". `'a` is a parameter of `Parsed`, chosen by whoever uses it, so a struct can't hold a reference into itself.

Keep where the word is instead of a reference to it, and slice when asked:

```console runnable
$ cat src/main.rs
struct Parsed {
    text: String,
    first_end: usize,
}

impl Parsed {
    fn new(text: String) -> Self {
        let first_end = text.find(' ').unwrap_or(text.len());
        Parsed { text, first_end }
    }

    fn first(&self) -> &str {
        &self.text[..self.first_end]
    }
}

fn main() {
    let mut all = Vec::new();
    for line in ["hello world", "one", "good morning all"] {
        all.push(Parsed::new(line.to_string()));
    }
    for parsed in &all {
        println!("{} | {}", parsed.first(), parsed.text);
    }
}
$ cargo clippy -q && cargo run -q
hello | hello world
one | one
good | good morning all
```

- `first_end` is the byte where the first word ends: `text.find(' ')` is the index of the first space, or `None` when there's none, and then the whole text is the first word, `text.len()`.
- `first(&self) -> &str` slices the text when it's called, `&self.text[..self.first_end]`. Its `&str` borrows `self`, by rule 3, and that's right: the text is the struct's own.
- `Parsed` has no lifetime and owns everything. The loop builds each one from a temporary `String` and stores it in a `Vec`, and they print `hello | hello world`, `one | one` and `good | good morning all`.
- The other fix is to own a copy, `first: String`: simpler to read, at the cost of an allocation for each `Parsed`.

## Own or borrow

A struct that borrows is a view: cheap to make, since nothing is copied, and tied to its source. Every function that returns it and every struct that holds it carries its lifetime. A struct that owns its data can be moved, stored and returned freely, at the cost of the copy. `ImportantExcerpt`, `Fields` and `Split` are views that live briefly, inside one function or one loop, and borrow well. Records kept in a list, settings loaded at startup and data that goes to another thread own theirs. When in doubt, own. [[smart-pointers]] adds `Cow`, which borrows when it can and owns when it has to.

## Check yourself

```quiz
id: struct-lifetime-means
question: "What does `struct ImportantExcerpt<'a> { part: &'a str }` promise?"
options:
  - text: "An `ImportantExcerpt` can't outlive the string data its `part` borrows"
    correct: true
  - text: "The string data lives exactly as long as the `ImportantExcerpt`"
    why: "It must live at least as long. `novel` outlived `i` in Listing 10-24."
  - text: "The string is copied into the struct and kept for `'a`"
    why: "Nothing is copied: `part` is a reference, and `'a` names how long it stays valid."
explain: "The Book: \"an instance of `ImportantExcerpt` can't outlive the reference it holds in its `part` field\"."
```

```quiz
id: impl-headers
question: "Which `impl` header compiles for `struct Excerpt<'a> { part: &'a str }`, when no method writes `'a`?"
options:
  - text: "`impl Excerpt<'_>`"
    correct: true
  - text: "`impl Excerpt<'a>`"
    why: "E0261: `'a` is used but never declared. That needs `impl<'a> Excerpt<'a>`."
  - text: "`impl Excerpt`"
    why: "E0726: an `impl` header can't hide the lifetime. Write `'_` or declare one."
explain: "`impl<'a> Excerpt<'a>` compiles too, and is the one to write once a method names `'a`."
```

```quiz
id: constructor-lifetime
question: "Inside `impl<'a> Excerpt<'a>`, why does `fn new(text: &str) -> Self` fail with E0621 when `new` keeps a piece of `text`?"
options:
  - text: "`Self` is `Excerpt<'a>`, and `text` has a lifetime of its own that isn't known to last for `'a`"
    correct: true
  - text: "A constructor can't take a reference"
    why: "`fn new(text: &'a str) -> Self` takes one, and compiles."
  - text: "Rule 2 gives `Self` the lifetime of `text`, which is too short"
    why: "Rule 2 fills elided output lifetimes only. `Self` has none: its lifetime is `'a`, named by the `impl`."
explain: "The help adds `'a` to `text`: `fn new(text: &'a str) -> Self`."
```

```quiz
id: getter-returns
question: "In `impl<'a> Excerpt<'a>`, which `part` lets a function return `excerpt.part()` when `excerpt` is its local variable?"
options:
  - text: "`fn part(&self) -> &'a str`"
    correct: true
  - text: "`fn part(&self) -> &str`"
    why: "Rule 3 ties the result to the borrow of `excerpt`, which is dropped when the function returns: E0515."
  - text: "`fn part<'b>(&'b self) -> &'b str`"
    why: "That's what rule 3 makes of `&str`, written out: the same E0515."
explain: "`&'a str` says the result borrows what the excerpt borrows, not the excerpt."
```

```quiz
id: mut-self-results
question: "`fn next_field(&mut self) -> Option<&str>` compiles. What happens when a caller calls it twice and keeps both results?"
options:
  - text: "E0499: the first result keeps `fields` mutably borrowed, so the second call can't borrow it again"
    correct: true
  - text: "E0597: the line is dropped too early"
    why: "The line is alive. It's the borrow of `fields` that lasts too long."
  - text: "It works, because rule 3 makes the results borrow the line"
    why: "Rule 3 gives them the lifetime of `&mut self`, the borrow of `fields`."
explain: "`Option<&'a str>` makes each field borrow the line, and the mutable borrow of `fields` ends when each call returns."
```

```quiz
id: split-item
question: "`Split<'a, P>` has `type Item = &'a str`. What does that say about the pieces?"
options:
  - text: "They borrow the string being split, so they can outlive the `Split`"
    correct: true
  - text: "They borrow the `Split`, so it has to stay alive while they're used"
    why: "`'a` is the string's lifetime: `name` was printed after `parts` was dropped."
  - text: "They're copies, valid for `'a`"
    why: "They're `&str`, slices of the string. Nothing is copied."
explain: "The same `&'a str` that let `Fields` hand out two fields at once."
```

```quiz
id: self-borrow
question: "Why can't `struct Parsed<'a> { text: String, first: &'a str }` have `first` point into its own `text`?"
options:
  - text: "Building it moves `text` while `first` borrows it, E0505, and no lifetime means \"as long as this struct's own field\""
    correct: true
  - text: "A struct can hold only one reference"
    why: "It can hold any number, each with a lifetime."
  - text: "A `String` can't be borrowed"
    why: "It can: `first` borrows `text` until `text` is moved into the struct."
explain: "Keep an index into `text` and slice it when asked, or own a copy of the word."
```

```command
id: explain-e0726
question: "Show the full explanation of the error an `impl` header gets when it hides a struct's lifetime."
accept: [rustc --explain E0726]
pattern: '^rustc --explain [Ee]0726$'
placeholder: rustc --explain …
```

## Practice

```task
id: quote-impl
title: The impl blocks of a borrowing struct
goal: |
  `~/lab/crates/quotes` has a `Quote` that borrows its text and author from a line such as `Borrow it, don't take it. - Ferris`, and neither of its `impl` blocks compiles. Fix the headers and the signatures; the bodies are right:

  - `Quote::parse(line)` splits `line` at its last ` - `: the text before it, the author after it, or `None` when there's none
  - `text()` and `author()` return the two parts, and a caller can use them after the `Quote` is dropped, while the line is alive
  - `cite()` returns the quote as `"text" (author)`
hints:
  - "E0261 and E0726 point at the two headers. The first block's methods will name the lifetime, so it declares one: `impl<'a> Quote<'a>`. The second can use the placeholder: `impl Quote<'_>`."
  - "E0621 then asks for `'a` on `line`: `pub fn parse(line: &'a str) -> Option<Self>`."
  - "Rule 3 ties `text()`'s result to the borrow of the `Quote`. To borrow the line instead, return `&'a str`, and the same for `author()`."
folder: /home/learner/lab/crates/quotes
setup: |
  @include shared/structs-with-references.sh
checks:
  - name: quotes passes the tests
    run: |
      sy-test /home/learner/lab/crates/quotes <<'RS'
      use quotes::Quote;

      #[test]
      fn parse_a_quote() {
          let quote = Quote::parse("Borrow it, don't take it. - Ferris").unwrap();
          assert_eq!(quote.text(), "Borrow it, don't take it.");
          assert_eq!(quote.author(), "Ferris");
          assert!(Quote::parse("no author here").is_none());
      }

      #[test]
      fn the_last_dash_starts_the_author() {
          let quote = Quote::parse("Read the error - all of it. - Corro").unwrap();
          assert_eq!(quote.text(), "Read the error - all of it.");
          assert_eq!(quote.author(), "Corro");
      }

      #[test]
      fn cite_a_quote() {
          let quote = Quote::parse("Small steps. - Ferris").unwrap();
          assert_eq!(quote.cite(), "\"Small steps.\" (Ferris)");
      }

      #[test]
      fn the_parts_outlive_the_quote() {
          let line = String::from("Own it or borrow it. - Corro");
          let (text, author);
          {
              let quote = Quote::parse(&line).unwrap();
              text = quote.text();
              author = quote.author();
          }
          assert_eq!(text, "Own it or borrow it.");
          assert_eq!(author, "Corro");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/quotes
    expect: ok
solution: |
  cd /home/learner/lab/crates/quotes
  cat > src/lib.rs <<'RS'
  /// A quote and its author, borrowed from a line such as `Borrow it, don't take it. - Ferris`.
  pub struct Quote<'a> {
      text: &'a str,
      author: &'a str,
  }

  impl<'a> Quote<'a> {
      /// Splits `line` at its last ` - `: the text before it, the author after it.
      pub fn parse(line: &'a str) -> Option<Self> {
          let (text, author) = line.rsplit_once(" - ")?;
          Some(Quote { text, author })
      }

      pub fn text(&self) -> &'a str {
          self.text
      }

      pub fn author(&self) -> &'a str {
          self.author
      }
  }

  impl Quote<'_> {
      /// The quote as `"text" (author)`.
      pub fn cite(&self) -> String {
          format!("\"{}\" ({})", self.text, self.author)
      }
  }
  RS
  cargo build
```

```task
id: header-reader
title: Headers that outlive the reader
goal: |
  `~/lab/crates/headers` reads the `Name: value` lines at the top of a message, such as `From: ferris@example.com`, one per call to `next_header`. It compiles, but a caller can't keep one header while it reads the next, and the last header is lost when no newline ends it. Fix `next_header`:

  - `next_header()` returns the next header as `(name, value)`, split at the first `: `, or `None` at the first line that isn't a header, such as the blank line before the body
  - the last line is read as a header even with no `\n` after it
  - a caller can keep every header in a `Vec`, and use them after the `Headers` is dropped, while the message is alive
hints:
  - "By rule 3, the `(&str, &str)` from `next_header(&mut self)` keeps the `Headers` mutably borrowed. The names and values are pieces of the message, which `Headers<'a>` borrows for `'a`: return `Option<(&'a str, &'a str)>`."
  - "`split_once` returns `None` on a last line that no newline ends, and `?` gives up there. Take the whole rest as the line instead: `.unwrap_or((self.rest, \"\"))`."
folder: /home/learner/lab/crates/headers
setup: |
  @include shared/structs-with-references.sh
checks:
  - name: headers passes the tests
    run: |
      sy-test /home/learner/lab/crates/headers <<'RS'
      use headers::Headers;

      #[test]
      fn read_each_header() {
          let mut headers = Headers::new("From: ferris@example.com\nSubject: lifetimes\n\nSee you.\n");
          assert_eq!(headers.next_header(), Some(("From", "ferris@example.com")));
          assert_eq!(headers.next_header(), Some(("Subject", "lifetimes")));
          assert_eq!(headers.next_header(), None);
      }

      #[test]
      fn the_last_line_needs_no_newline() {
          let mut headers = Headers::new("Host: example.com\nAccept: text/plain");
          assert_eq!(headers.next_header(), Some(("Host", "example.com")));
          assert_eq!(headers.next_header(), Some(("Accept", "text/plain")));
          assert_eq!(headers.next_header(), None);
      }

      #[test]
      fn headers_outlive_the_reader() {
          let message = String::from("From: corro@example.com\nTo: ferris@example.com\n\nHi!\n");
          let mut all = Vec::new();
          {
              let mut headers = Headers::new(&message);
              while let Some(header) = headers.next_header() {
                  all.push(header);
              }
          }
          assert_eq!(all, [("From", "corro@example.com"), ("To", "ferris@example.com")]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/headers
    expect: ok
solution: |
  cd /home/learner/lab/crates/headers
  cat > src/lib.rs <<'RS'
  /// Reads the `Name: value` lines at the top of a message, one at a time.
  pub struct Headers<'a> {
      rest: &'a str,
  }

  impl<'a> Headers<'a> {
      pub fn new(message: &'a str) -> Self {
          Headers { rest: message }
      }

      /// The next header as (name, value), or None at the first line that isn't one.
      pub fn next_header(&mut self) -> Option<(&'a str, &'a str)> {
          let (line, after) = self.rest.split_once('\n').unwrap_or((self.rest, ""));
          let (name, value) = line.split_once(": ")?;
          self.rest = after;
          Some((name, value))
      }
  }
  RS
  cargo build
```

```task
id: own-the-line
title: A record that owns its line
goal: |
  `~/lab/crates/records` keeps `name,score` lines, such as `ferris,42`. A `Record` owns its line, and its `name` field points into that same line, which no struct can do: E0505 and E0515. Make `Record` own its data, with no reference into itself:

  - `Record::parse(line)` takes the line as a `String`, and returns `None` when there's no comma, or when what follows the comma isn't a whole number; spaces around the number are fine
  - `name()` is the text before the first comma, `score()` the number after it, and `line()` the whole line
  - records made in a loop from temporary strings can be kept in a `Vec`
hints:
  - "No lifetime means \"this struct's own field\". Keep where the name ends instead, `comma: usize`, from `line.find(',')`, and slice in `name()`: `&self.line[..self.comma]`."
  - "Or own a copy of the name, `name: String`, made with `to_string()` before `line` is moved into the struct."
folder: /home/learner/lab/crates/records
setup: |
  @include shared/structs-with-references.sh
checks:
  - name: records passes the tests
    run: |
      sy-test /home/learner/lab/crates/records <<'RS'
      use records::Record;

      #[test]
      fn read_a_record() {
          let record = Record::parse(String::from("ferris,42")).unwrap();
          assert_eq!(record.name(), "ferris");
          assert_eq!(record.score(), 42);
          assert_eq!(record.line(), "ferris,42");
      }

      #[test]
      fn spaces_around_the_score() {
          let record = Record::parse(String::from("corro, 7 ")).unwrap();
          assert_eq!(record.name(), "corro");
          assert_eq!(record.score(), 7);
      }

      #[test]
      fn bad_lines() {
          assert!(Record::parse(String::from("no comma")).is_none());
          assert!(Record::parse(String::from("ada,lots")).is_none());
      }

      #[test]
      fn records_from_a_loop() {
          let mut all = Vec::new();
          for (i, name) in ["ada", "grace", "ferris"].into_iter().enumerate() {
              all.push(Record::parse(format!("{name},{}", i * 10)).unwrap());
          }
          assert_eq!(all.len(), 3);
          assert_eq!(all[1].line(), "grace,10");
          assert_eq!(all[2].name(), "ferris");
          assert_eq!(all[2].score(), 20);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/records
    expect: ok
solution: |
  cd /home/learner/lab/crates/records
  cat > src/lib.rs <<'RS'
  /// One `name,score` line, owned.
  pub struct Record {
      line: String,
      comma: usize,
      score: u32,
  }

  impl Record {
      /// Reads `name,score`, or returns None when there is no comma or the score isn't a number.
      pub fn parse(line: String) -> Option<Record> {
          let comma = line.find(',')?;
          let score = line[comma + 1..].trim().parse().ok()?;
          Some(Record { line, comma, score })
      }

      pub fn name(&self) -> &str {
          &self.line[..self.comma]
      }

      pub fn score(&self) -> u32 {
          self.score
      }

      pub fn line(&self) -> &str {
          &self.line
      }
  }
  RS
  cargo build
```
