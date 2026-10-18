---
id: minigrep-with-iterators
title: "minigrep with iterators"
summary: "The Book's chapter 13 rewrites minigrep with iterators. `Config::build` takes `env::args()` itself, an iterator, and moves the arguments out of it with `next`, so the two `clone` calls go. `search` becomes `lines`, `filter` and `collect`, with no mutable vector. Then the Book's further step: `search` returns the iterator itself, and minigrep prints each line as soon as it finds it. On the way: E0308 and E0608 for an iterator used as a slice, E0596 for a parameter without `mut`, E0373 for a closure that borrows a parameter, and the two `impl Iterator` types an `if` can't choose between."
minutes: 45
objectives:
  - "Pass `env::args()` to a function that takes `impl Iterator<Item = String>`, and take values from it with `next`"
  - "Move values out of an iterator instead of cloning them out of a slice"
  - "Rewrite a loop that pushes into a vector as `filter` and `collect`"
  - "Return `impl Iterator` from a function, with a `move` closure, and update its callers and tests"
  - "Know when an iterator adapter's closure runs, with `collect` and without it"
sources:
  - title: The Rust Programming Language, Improving Our I/O Project
    url: https://doc.rust-lang.org/book/ch13-03-improving-our-io-project.html
  - title: std, env::Args
    url: https://doc.rust-lang.org/std/env/struct.Args.html
  - title: std, Iterator::filter
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.filter
resources:
  - title: "The Rust Programming Language, Comparing Performance: Loops vs. Iterators"
    url: https://doc.rust-lang.org/book/ch13-04-performance.html
    kind: guide
    note: "The section after this one: the loop and the iterator versions compile to code that's as fast."
  - title: The Rust Reference, Impl trait type
    url: https://doc.rust-lang.org/reference/types/impl-trait.html
    kind: reference
    note: "`impl Trait` in argument and return position, and which lifetimes a returned `impl Trait` captures."
---

## Iterators in minigrep

The Book: "With this new knowledge about iterators, we can improve the I/O project in Chapter 12 by using iterators to make places in the code clearer and more concise." Two places: `Config::build`, which indexes into a slice and clones, and `search`, which pushes into a mutable vector.

## The clones in Config::build

Listing 13-17 is `Config::build` as Listing 12-23 left it:

```console runnable
$ sed -n '/^impl Config/,/^}/p' src/main.rs
impl Config {
    fn build(args: &[String]) -> Result<Config, &'static str> {
        if args.len() < 3 {
            return Err("not enough arguments");
        }

        let query = args[1].clone();
        let file_path = args[2].clone();

        let ignore_case = env::var("IGNORE_CASE").is_ok();

        Ok(Config {
            query,
            file_path,
            ignore_case,
        })
    }
}
```

- `args[1].clone()` and `args[2].clone()` copy the two `String`s. The Book: "We needed clone here because we have a slice with String elements in the parameter args, but the build function doesn't own args."
- `main` made the slice: `env::args().collect()` into a `Vec<String>`, then `&args`.

"Once Config::build takes ownership of the iterator and stops using indexing operations that borrow, we can move the String values from the iterator into Config rather than calling clone and making a new allocation."

## Passing env::args

Listing 13-18 passes `env::args()` to `Config::build`, without collecting it. "The env::args function returns an iterator!" `build` isn't changed yet:

```console runnable
$ sed -n '/^fn main/,/^    });/p' src/main.rs
fn main() {
    let config = Config::build(env::args()).unwrap_or_else(|err| {
        eprintln!("Problem parsing arguments: {err}");
        process::exit(1);
    });
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:9:32
   |
 9 |     let config = Config::build(env::args()).unwrap_or_else(|err| {
   |                  ------------- ^^^^^^^^^^^ expected `&[String]`, found `Args`
   |                  |
   |                  arguments to this function are incorrect
   |
   = note: expected reference `&[String]`
                 found struct `Args`
note: associated function defined here
  --> src/main.rs:27:8
   |
27 |     fn build(args: &[String]) -> Result<Config, &'static str> {
   |        ^^^^^ ---------------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `minigrep` (bin "minigrep") due to 1 previous error
```

- `let args: Vec<String> = ...collect();` is gone, and `Config::build(env::args())` passes the iterator itself.
- `error[E0308]: mismatched types`, `expected &[String], found Args`. `Args` is `std::env::Args`, the iterator's type. The `note` shows the parameter that expected a slice.

## A parameter for any iterator

Listing 13-19 changes the parameter to `mut args: impl Iterator<Item = String>`. The Book: "args can be any type that implements the Iterator trait and returns String items." The body is still Listing 12-23's:

```console runnable
$ cargo build -q
error[E0599]: no method named `len` found for type parameter `impl Iterator<Item = String>` in the current scope
    --> src/main.rs:28:17
     |
  27 |     fn build(mut args: impl Iterator<Item = String>) -> Result<Config, &'static str> {
     |                        ---------------------------- method `len` not found for this type parameter
  28 |         if args.len() < 3 {
     |                 ^^^
     |
     = help: items from traits can only be used if the type parameter is bounded by the trait
help: there is a method `le` with a similar name, but with different arguments
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:3973:5
     |
3973 | /     fn le<I>(self, other: I) -> bool
3974 | |     where
3975 | |         I: IntoIterator,
3976 | |         Self::Item: PartialOrd<I::Item>,
3977 | |         Self: Sized,
     | |____________________^
help: the following trait defines an item `len`, perhaps you need to restrict type parameter `impl Iterator<Item = String>` with it:
     |
  27 |     fn build(mut args: impl Iterator<Item = String> + ExactSizeIterator) -> Result<Config, &'static str> {
     |                                                     +++++++++++++++++++

error[E0608]: cannot index into a value of type `impl Iterator<Item = String>`
  --> src/main.rs:32:25
   |
32 |         let query = args[1].clone();
   |                         ^^^

error[E0608]: cannot index into a value of type `impl Iterator<Item = String>`
  --> src/main.rs:33:29
   |
33 |         let file_path = args[2].clone();
   |                             ^^^

Some errors have detailed explanations: E0599, E0608.
For more information about an error, try `rustc --explain E0599`.
error: could not compile `minigrep` (bin "minigrep") due to 3 previous errors
```

- `error[E0599]: no method named len`: the `Iterator` trait has no `len`. The compiler finds a method named `le`, a comparison, in the standard library's source, and suggests `+ ExactSizeIterator`, a trait with `len`. `Args` implements it, but that would fix only this line.
- `error[E0608]: cannot index into a value of type impl Iterator<Item = String>`, twice: an iterator has no `[1]`. It gives its values one at a time, with `next`.

## next instead of indexes

Listing 13-20 rewrites the body with `next`:

```console runnable
$ sed -n '/^impl Config/,/^}/p' src/main.rs
impl Config {
    fn build(mut args: impl Iterator<Item = String>) -> Result<Config, &'static str> {
        args.next();

        let query = match args.next() {
            Some(arg) => arg,
            None => return Err("Didn't get a query string"),
        };

        let file_path = match args.next() {
            Some(arg) => arg,
            None => return Err("Didn't get a file path"),
        };

        let ignore_case = env::var("IGNORE_CASE").is_ok();

        Ok(Config {
            query,
            file_path,
            ignore_case,
        })
    }
}
$ cargo build -q
$ cargo run -q; echo "exit $?"
Problem parsing arguments: Didn't get a query string
exit 1
$ cargo run -q -- to; echo "exit $?"
Problem parsing arguments: Didn't get a file path
exit 1
$ cargo run -q -- to poem.txt
Are you nobody, too?
How dreary to be somebody!
```

- The first `args.next();` takes the program's name and drops it. "Remember that the first value in the return value of env::args is the name of the program."
- `match args.next()`: `Some(arg) => arg` moves the `String` out of the iterator into `query`. No `clone`: nothing else owns it.
- `None => return Err("Didn't get a query string")` returns from `build` in the middle of the `let`. The file path has its own message, so the error now says which argument is missing.
- `cargo build -q` prints nothing: no errors, no warnings.
- No arguments: `Didn't get a query string`. Only `to`: `Didn't get a file path`. Both on stderr, from lesson 5's `eprintln!`, with `exit 1`.

## Why mut

Without `mut` on the parameter:

```console runnable
$ cargo build -q
error[E0596]: cannot borrow `args` as mutable, as it is not declared as mutable
  --> src/main.rs:27:14
   |
27 |     fn build(args: impl Iterator<Item = String>) -> Result<Config, &'static str> {
   |              ^^^^ not mutable
28 |         args.next();
   |         ---- cannot borrow as mutable
29 |
30 |         let query = match args.next() {
   |                           ---- cannot borrow as mutable
...
35 |         let file_path = match args.next() {
   |                               ---- cannot borrow as mutable
   |
help: consider changing this to be mutable
   |
27 |     fn build(mut args: impl Iterator<Item = String>) -> Result<Config, &'static str> {
   |              +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `minigrep` (bin "minigrep") due to 1 previous error
```

- `error[E0596]: cannot borrow args as mutable, as it is not declared as mutable`, at each of the three `args.next()`. `next` takes `&mut self`: each call changes where the iterator is.
- The `help` adds `mut`. The Book: "Because we're taking ownership of args and we'll be mutating args by iterating over it, we can add the mut keyword into the specification of the args parameter to make it mutable."
- `mut` belongs to the parameter, a variable of `build`. The caller passes the iterator by value, and doesn't need `mut`.

## filter and collect

Listing 13-22 writes `search` with iterator adapters: "Doing so also lets us avoid having a mutable intermediate results vector." The Book leaves `search_case_insensitive` to you; here it's done the same way:

```console runnable
$ sed -n '1,/^#\[cfg(test)\]/p' src/lib.rs | sed '$d'
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    contents
        .lines()
        .filter(|line| line.contains(query))
        .collect()
}

pub fn search_case_insensitive<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    let query = query.to_lowercase();
    contents
        .lines()
        .filter(|line| line.to_lowercase().contains(&query))
        .collect()
}

$ cargo test -q 2>&1 | grep "test result"
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ cargo run -q -- body poem.txt
I'm nobody! Who are you?
Are you nobody, too?
How dreary to be somebody!
```

- `contents.lines()` is an iterator over the lines. `.filter(|line| line.contains(query))` keeps the lines for which the closure returns `true`. `.collect()` puts them in a vector.
- `filter` gives its closure a reference to each item, so `line` is a `&&str`. `line.contains(query)` works anyway: a method call follows the references.
- `collect` can make many collections. The return type, `Vec<&'a str>`, says which one.
- No `let mut results`, no `push`, no `for`. The tests pass and minigrep prints the same three lines for `body`.

## When the closure runs

An `eprintln!` in `filter`'s closure shows when each line is checked:

```console runnable
$ sed -n '/^pub fn search</,/^}/p' src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    contents
        .lines()
        .filter(|line| {
            eprintln!("checking: {line}");
            line.contains(query)
        })
        .collect()
}
$ cargo run -q -- frog poem.txt
checking: I'm nobody! Who are you?
checking: Are you nobody, too?
checking: Then there's a pair of us - don't tell!
checking: They'd banish us, you know.
checking: 
checking: How dreary to be somebody!
checking: How public, like a frog
checking: To tell your name the livelong day
checking: To an admiring bog!
How public, like a frog
```

- All nine lines are checked first, the empty line between the stanzas too. Then `How public, like a frog` is printed: `collect` runs the whole filter before `search` returns, and `run` prints the vector after.
- The `checking` lines are on stderr. `2> /dev/null` would hide them.

## Returning the iterator

The Book: "For a further improvement, return an iterator from the search function by removing the call to collect and changing the return type to impl Iterator<Item = &'a str> so that the function becomes an iterator adapter." Without anything else:

```console runnable
$ sed -n '/^pub fn search</,/^}/p' src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> impl Iterator<Item = &'a str> {
    contents.lines().filter(|line| line.contains(query))
}
$ cargo build -q
error[E0373]: closure may outlive the current function, but it borrows `query`, which is owned by the current function
 --> src/lib.rs:2:29
  |
1 | pub fn search<'a>(query: &str, contents: &'a str) -> impl Iterator<Item = &'a str> {
  |                          - let's call the lifetime of this reference `'1`
2 |     contents.lines().filter(|line| line.contains(query))
  |                             ^^^^^^               ----- `query` is borrowed here
  |                             |
  |                             may outlive borrowed value `query`
  |
note: function requires argument type to outlive `'1`
 --> src/lib.rs:2:5
  |
2 |     contents.lines().filter(|line| line.contains(query))
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
help: to force the closure to take ownership of `query` (and any other referenced variables), use the `move` keyword
  |
2 |     contents.lines().filter(move |line| line.contains(query))
  |                             ++++

For more information about this error, try `rustc --explain E0373`.
error: could not compile `minigrep` (lib) due to 1 previous error
```

- `error[E0373]: closure may outlive the current function, but it borrows query, which is owned by the current function`. The closure borrows the parameter `query`, a variable that ends when `search` returns. The iterator it's in is returned, and outlives it.
- The `help` suggests `move`: the closure takes `query` itself, a `&str`, copied into it. The string it points to lives with the caller.

With `move`, `search` compiles, and the tests don't. "Note that you'll also need to update the tests!"

```console runnable
$ sed -n '/^pub fn search</,/^}/p' src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> impl Iterator<Item = &'a str> {
    contents.lines().filter(move |line| line.contains(query))
}
$ cargo test -q 2>&1 | head -n 30
error[E0277]: can't compare `Vec<&str>` with `impl Iterator<Item = &str>`
  --> src/lib.rs:26:9
   |
26 |         assert_eq!(vec!["safe, fast, productive."], search(query, contents));
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ no implementation for `Vec<&str> == impl Iterator<Item = &str>`
   |
   = help: the trait `PartialEq<impl Iterator<Item = &str>>` is not implemented for `Vec<&str>`
   = help: the following other types implement trait `PartialEq<Rhs>`:
             `Vec<T, A1>` implements `PartialEq<Vec<U, A2>>`
             `Vec<T, A>` implements `PartialEq<&[U; N]>`
             `Vec<T, A>` implements `PartialEq<&[U]>`
             `Vec<T, A>` implements `PartialEq<&mut [U]>`
             `Vec<T, A>` implements `PartialEq<[U; N]>`
             `Vec<T, A>` implements `PartialEq<[U]>`
             `Vec<u8>` implements `PartialEq<ByteStr>`
             `Vec<u8>` implements `PartialEq<ByteString>`

error[E0277]: `impl Iterator<Item = &str>` doesn't implement `Debug`
  --> src/lib.rs:26:9
   |
26 |         assert_eq!(vec!["safe, fast, productive."], search(query, contents));
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ the trait `Debug` is not implemented for `impl Iterator<Item = &str>`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `minigrep` (lib test) due to 2 previous errors
```

- `error[E0277]: can't compare Vec<&str> with impl Iterator<Item = &str>`: `assert_eq!` compares with `==`, and a vector can't be compared with an iterator.
- `impl Iterator<Item = &str> doesn't implement Debug`: `assert_eq!` also needs to print both sides when they differ.
- In the tests, `search(query, contents).collect::<Vec<_>>()` makes a vector to compare. `::<Vec<_>>` says which collection, since nothing else in the line does.

## Two opaque types

`search_case_insensitive` returns an iterator too, with a `move` closure that takes the lowercased `String`. The tests collect. `run` is as it was:

```console runnable
$ sed -n '1,/^#\[cfg(test)\]/p' src/lib.rs | sed '$d'
pub fn search<'a>(query: &str, contents: &'a str) -> impl Iterator<Item = &'a str> {
    contents.lines().filter(move |line| line.contains(query))
}

pub fn search_case_insensitive<'a>(
    query: &str,
    contents: &'a str,
) -> impl Iterator<Item = &'a str> {
    let query = query.to_lowercase();
    contents
        .lines()
        .filter(move |line| line.to_lowercase().contains(&query))
}

$ sed -n '/fn case_sensitive/,/^    }/p' src/lib.rs
    fn case_sensitive() {
        let query = "duct";
        let contents = "\
Rust:
safe, fast, productive.
Pick three.
Duct tape.";

        assert_eq!(
            vec!["safe, fast, productive."],
            search(query, contents).collect::<Vec<_>>()
        );
    }
$ cargo build -q
error[E0308]: `if` and `else` have incompatible types
  --> src/main.rs:56:9
   |
53 |       let results = if config.ignore_case {
   |  ___________________-
54 | |         search_case_insensitive(&config.query, &contents)
   | |         ------------------------------------------------- expected because of this
55 | |     } else {
56 | |         search(&config.query, &contents)
   | |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected `search_case_insensitive::{opaque#0}`, found `search::{opaque#0}`
57 | |     };
   | |_____- `if` and `else` have incompatible types
   |
  ::: src/lib.rs:1:54
   |
 1 |   pub fn search<'a>(query: &str, contents: &'a str) -> impl Iterator<Item = &'a str> {
   |                                                        ----------------------------- the found opaque type
...
 8 |   ) -> impl Iterator<Item = &'a str> {
   |        ----------------------------- the expected opaque type
   |
   = note: expected opaque type `impl Iterator<Item = &str>`
              found opaque type `impl Iterator<Item = &str>`
   = note: distinct uses of `impl Trait` result in different opaque types

For more information about this error, try `rustc --explain E0308`.
error: could not compile `minigrep` (bin "minigrep") due to 1 previous error
```

- Both functions return `impl Iterator<Item = &str>`, and they're still two types. `distinct uses of impl Trait result in different opaque types`: each is the `Filter` type of its own closure, which callers don't get to name. The compiler calls them `search::{opaque#0}` and `search_case_insensitive::{opaque#0}`.
- An `if` must give one type from both branches: `if and else have incompatible types`.
- The iterator holds `query`, so it borrows the query as well as `contents`. The signature allows that: in the 2024 edition, a returned `impl Trait` may use every lifetime of the function's parameters.

## A function for both

Each branch can use its iterator where its type is known. A generic function prints any iterator of `&str`:

```console runnable
$ sed -n '/^fn run/,$p' src/main.rs
fn run(config: Config) -> Result<(), Box<dyn Error>> {
    let contents = fs::read_to_string(config.file_path)?;

    if config.ignore_case {
        print_lines(search_case_insensitive(&config.query, &contents));
    } else {
        print_lines(search(&config.query, &contents));
    }

    Ok(())
}

fn print_lines<'a>(lines: impl Iterator<Item = &'a str>) {
    for line in lines {
        println!("{line}");
    }
}
$ cargo test -q 2>&1 | grep "test result"
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ cargo run -q -- to poem.txt
Are you nobody, too?
How dreary to be somebody!
```

- `print_lines` takes `impl Iterator<Item = &'a str>`, like `Config::build`'s parameter. The compiler makes one copy of it for each type it's called with.
- `run` calls it in each branch. A `for` loop in each branch would work too, with the `println!` written twice.
- The tests pass, and minigrep prints the same lines.

## Lines as they're found

The same `eprintln!` in `search`'s closure, with the iterator returned:

```console runnable
$ cargo run -q -- frog poem.txt
checking: I'm nobody! Who are you?
checking: Are you nobody, too?
checking: Then there's a pair of us - don't tell!
checking: They'd banish us, you know.
checking: 
checking: How dreary to be somebody!
checking: How public, like a frog
How public, like a frog
checking: To tell your name the livelong day
checking: To an admiring bog!
```

- `How public, like a frog` is printed right after it's checked, before the last two lines are. "the results will be printed as each matching line is found because the for loop in the run function is able to take advantage of the laziness of the iterator."
- `filter` doesn't check a line until something asks for the next one. Here that's `print_lines`'s `for` loop.

The Book on which style to choose: "Most Rust programmers prefer to use the iterator style. It's a bit tougher to get the hang of at first, but once you get a feel for the various iterator adapters and what they do, iterators can be easier to understand." The next section of the Book shows that the two compile to code that's as fast.

## Check yourself

```quiz
id: args-type
question: "What does `env::args()` return?"
options:
  - text: "An iterator, of type `std::env::Args`, whose items are `String`s"
    correct: true
  - text: "A `Vec<String>`"
    why: "That's what `.collect()` made from it, in Listing 12-23's `main`."
  - text: "A `&[String]`"
    why: "Passed to the old `build`, it failed with `expected &[String], found Args`."
explain: "\"The env::args function returns an iterator!\""
```

```quiz
id: why-clone
question: "Why did Listing 12-23's `Config::build` call `clone`?"
options:
  - text: "It borrowed a slice, `&[String]`, so it couldn't move the `String`s out of it"
    correct: true
  - text: "`Config` can't own `String`s"
    why: "It owns them now, moved out of the iterator."
  - text: "`env::args()` can be read only once"
    why: "`main` had collected it into a vector, which `build` borrowed."
explain: "\"the build function doesn't own args\"."
```

```quiz
id: first-next
question: "What is the first `args.next();` in Listing 13-20 for?"
options:
  - text: "It takes the program's name, the first value of `env::args`, and drops it"
    correct: true
  - text: "It checks that there are arguments"
    why: "Its result isn't looked at."
  - text: "It gets the query"
    why: "The query is the second value: the second `next`."
explain: "Without it, the query would be the program's path."
```

```quiz
id: mut-args
question: "Why is the parameter `mut args`?"
options:
  - text: "`next` takes `&mut self`, and `build` calls it on `args`"
    correct: true
  - text: "The caller's iterator must be mutable"
    why: "The caller gives the iterator away. `mut` is on `build`'s own variable."
  - text: "`impl Trait` parameters must be `mut`"
    why: "Without the `next` calls, it wouldn't need to be. The error was E0596 at each `next`."
explain: "\"we'll be mutating args by iterating over it\"."
```

```quiz
id: sig-errors
question: "With the new signature and the old body, what does the compiler say about `args[1]`?"
options:
  - text: "`error[E0608]: cannot index into a value of type impl Iterator<Item = String>`"
    correct: true
  - text: "It compiles: `Args` has `len`"
    why: "`len` was E0599 for the type parameter, and indexing is a separate error."
  - text: "`error[E0507]: cannot move out of index`"
    why: "There's no index to move out of: iterators aren't indexed."
explain: "An iterator gives its values one at a time, with `next`."
```

```quiz
id: collect-type
question: "In Listing 13-22, how does `collect` know to make a `Vec<&'a str>`?"
options:
  - text: "From `search`'s return type: `collect()` is its last expression"
    correct: true
  - text: "`collect` always makes a `Vec`"
    why: "It makes any type that implements `FromIterator`: a `String`, a `HashSet`, ..."
  - text: "From the type of `contents`"
    why: "`contents` gives the items' type, `&str`. The collection comes from the return type."
explain: "In the tests, nothing gives the type, so they write `collect::<Vec<_>>()`."
```

```quiz
id: eager-order
question: "With Listing 13-22's `collect`, and an `eprintln!` in `filter`'s closure, when is the matching line printed?"
options:
  - text: "After every line has been checked"
    correct: true
  - text: "Right after its own check"
    why: "That's when `search` returns the iterator itself. `collect` runs the filter to the end first."
  - text: "Before any line is checked"
    why: "`run` prints what `search` returned, after it returned."
explain: "Nine `checking` lines, then `How public, like a frog`."
```

```quiz
id: needs-move
question: "`search` returns `contents.lines().filter(|line| line.contains(query))`. Why E0373?"
options:
  - text: "The closure borrows the parameter `query`, which ends when `search` returns, and the iterator outlives it"
    correct: true
  - text: "`contents` doesn't live long enough"
    why: "The return type ties the lines to `contents`'s `'a`. The error names `query`."
  - text: "`filter` can't be returned"
    why: "It can, as `impl Iterator`. With `move`, it compiled."
explain: "`move` puts the `&str` itself in the closure."
```

```quiz
id: opaque-types
question: "Both functions return `impl Iterator<Item = &'a str>`. Why can't one `if`/`else` return either?"
options:
  - text: "Each `impl Iterator` is its own type, and an `if` needs one type"
    correct: true
  - text: "The items' lifetimes differ"
    why: "Both are `&str`s from `contents`. The error says `distinct uses of impl Trait result in different opaque types`."
  - text: "`impl Trait` can't be used in `if`"
    why: "Either branch alone is fine: `print_lines` takes either."
explain: "Each is the `Filter` type of its own closure."
```

```quiz
id: tests-collect
question: "After `search` returns an iterator, how does Listing 12-20's test compare its result with a vector?"
options:
  - text: "`search(query, contents).collect::<Vec<_>>()`"
    correct: true
  - text: "As it was: `assert_eq!` compares iterators with vectors"
    why: "It failed with E0277: no `PartialEq` between them, and no `Debug` for the iterator."
  - text: "`search(query, contents).len()`"
    why: "That compares a count, and `Iterator` has no `len`."
explain: "\"Note that you'll also need to update the tests!\""
```

```command
id: run-query-only
question: "Run minigrep with `cargo run`, giving it only the query `to`."
accept: ["cargo run -- to"]
pattern: '^cargo run( -q)? -- to$'
placeholder: cargo run …
```

```command
id: hide-stderr
question: "Run minigrep with `cargo run` to search `poem.txt` for `frog`, with its standard error thrown away."
accept: ["cargo run -- frog poem.txt 2> /dev/null"]
pattern: '^cargo run( -q)? -- frog poem\.txt 2> ?/dev/null$'
placeholder: cargo run …
```

## Practice

Chapter 13's changes to `~/lab/minigrep`, then the Book's further step.

```task
id: build-from-iterator
title: Config::build from an iterator
goal: |
  As Listings 13-18 to 13-20 do: `main` passes `env::args()` to `Config::build` without collecting it, and `Config::build` takes `mut args: impl Iterator<Item = String>`. It skips the program's name, then takes the query and the file path with `next`, moving them into the `Config`, with no `clone`. A missing query returns `Err("Didn't get a query string")`, a missing file path `Err("Didn't get a file path")`.
hints:
  - "`Config::build(env::args())` in `main`."
  - "`args.next();` first, for the program's name."
  - "`let query = match args.next() { Some(arg) => arg, None => return Err(...) };`"
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 10
checks:
  - name: Missing arguments give the two messages
    run: |
      @include shared/mg.sh
      mg 2>&1; mg to 2>&1
    expect: |
      Problem parsing arguments: Didn't get a query string
      Problem parsing arguments: Didn't get a file path
  - name: minigrep still searches
    run: |
      @include shared/mg.sh
      unset IGNORE_CASE; mg to poem.txt
    expect: |
      Are you nobody, too?
      How dreary to be somebody!
  - name: "`Config::build` takes any iterator of `String`s"
    run: |
      @include shared/mg.sh
      mgunit <<'RS'
      #[test]
      fn zz_grade_build_from_iterator() {
          let config = Config::build(["minigrep", "to", "poem.txt"].into_iter().map(String::from)).unwrap();
          assert_eq!(config.query, "to");
          assert_eq!(config.file_path, "poem.txt");
          assert_eq!(Config::build(std::iter::once(String::from("minigrep"))).err(), Some("Didn't get a query string"));
          assert_eq!(Config::build(["minigrep", "to"].into_iter().map(String::from)).err(), Some("Didn't get a file path"));
      }
      RS
    expect: ok
  - name: "No `clone`, `collect` or `Vec<String>` in `main.rs`"
    run: |
      cd /home/learner/lab/minigrep && { grep -n -E '\.clone\(|\.collect|Vec<String>' src/main.rs || echo none; }
    expect: none
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/main.rs <<'RS'
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::process;

  use minigrep::{search, search_case_insensitive};

  fn main() {
      let config = Config::build(env::args()).unwrap_or_else(|err| {
          eprintln!("Problem parsing arguments: {err}");
          process::exit(1);
      });

      if let Err(e) = run(config) {
          eprintln!("Application error: {e}");
          process::exit(1);
      }
  }

  pub struct Config {
      pub query: String,
      pub file_path: String,
      pub ignore_case: bool,
  }

  impl Config {
      fn build(mut args: impl Iterator<Item = String>) -> Result<Config, &'static str> {
          args.next();

          let query = match args.next() {
              Some(arg) => arg,
              None => return Err("Didn't get a query string"),
          };

          let file_path = match args.next() {
              Some(arg) => arg,
              None => return Err("Didn't get a file path"),
          };

          let ignore_case = env::var("IGNORE_CASE").is_ok();

          Ok(Config {
              query,
              file_path,
              ignore_case,
          })
      }
  }

  fn run(config: Config) -> Result<(), Box<dyn Error>> {
      let contents = fs::read_to_string(config.file_path)?;

      let results = if config.ignore_case {
          search_case_insensitive(&config.query, &contents)
      } else {
          search(&config.query, &contents)
      };

      for line in results {
          println!("{line}");
      }

      Ok(())
  }
  RS
  cargo run -- to poem.txt
```

```task
id: search-with-adapters
title: search with filter and collect
goal: |
  In `~/lab/minigrep/src/lib.rs`, rewrite `search` and `search_case_insensitive` with iterator adapters, as Listing 13-22 does for `search`: `lines`, `filter` and `collect`, with no `for` loop, no `push` and no `let mut`. Their signatures and what they return stay as they are.
hints:
  - "`contents.lines().filter(|line| line.contains(query)).collect()`"
  - "In `search_case_insensitive`, lowercase the query once, before the chain, and compare with `&query` in the closure."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 11
checks:
  - name: The tests pass
    run: |
      cd /home/learner/lab/minigrep && { cargo test -q >/dev/null 2>&1 && echo ok || cargo test -q 2>&1 | grep -E '^error|panicked|left:|right:' | head -n 8; }
    expect: ok
  - name: Both functions find every line, in order, as it is
    run: |
      cd /home/learner/lab/minigrep 2>/dev/null && sy-test <<'RS'
      use minigrep::{search, search_case_insensitive};

      #[test]
      fn signatures() {
          let f: for<'a> fn(&str, &'a str) -> Vec<&'a str> = search;
          let g: for<'a> fn(&str, &'a str) -> Vec<&'a str> = search_case_insensitive;
          let _ = (f, g);
      }

      #[test]
      fn search_matches_case() {
          assert_eq!(search("frog", "a frog\nA FROG\nfrogs\n  frog  "), vec!["a frog", "frogs", "  frog  "]);
          assert!(search("toad", "a frog").is_empty());
      }

      #[test]
      fn case_insensitive_any_case() {
          assert_eq!(search_case_insensitive("FrOg", "a frog\ntoad\nA FROG"), vec!["a frog", "A FROG"]);
      }
      RS
    expect: ok
  - name: "No `for`, `push` or `let mut` in the two functions"
    run: |
      cd /home/learner/lab/minigrep && { sed '/^#\[cfg(test)\]/,$d' src/lib.rs | grep -n -E '\bfor\b|push|let mut' || echo none; }
    expect: none
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/lib.rs <<'RS'
  pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
      contents
          .lines()
          .filter(|line| line.contains(query))
          .collect()
  }

  pub fn search_case_insensitive<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
      let query = query.to_lowercase();
      contents
          .lines()
          .filter(|line| line.to_lowercase().contains(&query))
          .collect()
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn case_sensitive() {
          let query = "duct";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.
  Duct tape.";

          assert_eq!(vec!["safe, fast, productive."], search(query, contents));
      }

      #[test]
      fn case_insensitive() {
          let query = "rUsT";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.
  Trust me.";

          assert_eq!(
              vec!["Rust:", "Trust me."],
              search_case_insensitive(query, contents)
          );
      }
  }
  RS
  cargo test
```

```task
id: search-returns-iterator
title: Return the iterator
goal: |
  As the Book suggests: make `search` and `search_case_insensitive` return `impl Iterator<Item = &'a str>` instead of a vector, so nothing collects the lines and minigrep prints each one as soon as it's found. Update the tests, which compare with vectors, and `run`, whose `if` can't return both types.
hints:
  - "`contents.lines().filter(move |line| line.contains(query))`: `move`, or the closure borrows the parameter."
  - "In the tests, `search(query, contents).collect::<Vec<_>>()`."
  - "`run` can call a function that takes `impl Iterator<Item = &'a str>` in each branch."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 12
checks:
  - name: The tests pass
    run: |
      cd /home/learner/lab/minigrep && { cargo test -q >/dev/null 2>&1 && echo ok || cargo test -q 2>&1 | grep -E '^error|panicked|left:|right:' | head -n 8; }
    expect: ok
  - name: Both functions return iterators that give the lines one at a time
    run: |
      cd /home/learner/lab/minigrep 2>/dev/null && sy-test <<'RS'
      use minigrep::{search, search_case_insensitive};

      #[test]
      fn search_next() {
          let mut found = search("frog", "a frog\ntoad\nfrogs");
          assert_eq!(found.next(), Some("a frog"));
          assert_eq!(found.next(), Some("frogs"));
          assert_eq!(found.next(), None);
      }

      #[test]
      fn case_insensitive_next() {
          let mut found = search_case_insensitive("FROG", "toad\nA Frog\nfrogs");
          assert_eq!(found.next(), Some("A Frog"));
          assert_eq!(found.next(), Some("frogs"));
          assert_eq!(found.next(), None);
      }
      RS
    expect: ok
  - name: Nothing collects the lines
    run: |
      cd /home/learner/lab/minigrep && { { sed '/^#\[cfg(test)\]/,$d' src/lib.rs; cat src/main.rs; } | grep -n -E '\.collect|Vec<' || echo none; }
    expect: none
  - name: minigrep prints the same lines, with and without IGNORE_CASE
    run: |
      @include shared/mg.sh
      unset IGNORE_CASE; mg to poem.txt; export IGNORE_CASE=1; mg to poem.txt
    expect: |
      Are you nobody, too?
      How dreary to be somebody!
      Are you nobody, too?
      How dreary to be somebody!
      To tell your name the livelong day
      To an admiring bog!
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/lib.rs <<'RS'
  pub fn search<'a>(query: &str, contents: &'a str) -> impl Iterator<Item = &'a str> {
      contents.lines().filter(move |line| line.contains(query))
  }

  pub fn search_case_insensitive<'a>(
      query: &str,
      contents: &'a str,
  ) -> impl Iterator<Item = &'a str> {
      let query = query.to_lowercase();
      contents
          .lines()
          .filter(move |line| line.to_lowercase().contains(&query))
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn case_sensitive() {
          let query = "duct";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.
  Duct tape.";

          assert_eq!(
              vec!["safe, fast, productive."],
              search(query, contents).collect::<Vec<_>>()
          );
      }

      #[test]
      fn case_insensitive() {
          let query = "rUsT";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.
  Trust me.";

          assert_eq!(
              vec!["Rust:", "Trust me."],
              search_case_insensitive(query, contents).collect::<Vec<_>>()
          );
      }
  }
  RS
  cat > src/main.rs <<'RS'
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::process;

  use minigrep::{search, search_case_insensitive};

  fn main() {
      let config = Config::build(env::args()).unwrap_or_else(|err| {
          eprintln!("Problem parsing arguments: {err}");
          process::exit(1);
      });

      if let Err(e) = run(config) {
          eprintln!("Application error: {e}");
          process::exit(1);
      }
  }

  pub struct Config {
      pub query: String,
      pub file_path: String,
      pub ignore_case: bool,
  }

  impl Config {
      fn build(mut args: impl Iterator<Item = String>) -> Result<Config, &'static str> {
          args.next();

          let query = match args.next() {
              Some(arg) => arg,
              None => return Err("Didn't get a query string"),
          };

          let file_path = match args.next() {
              Some(arg) => arg,
              None => return Err("Didn't get a file path"),
          };

          let ignore_case = env::var("IGNORE_CASE").is_ok();

          Ok(Config {
              query,
              file_path,
              ignore_case,
          })
      }
  }

  fn run(config: Config) -> Result<(), Box<dyn Error>> {
      let contents = fs::read_to_string(config.file_path)?;

      if config.ignore_case {
          print_lines(search_case_insensitive(&config.query, &contents));
      } else {
          print_lines(search(&config.query, &contents));
      }

      Ok(())
  }

  fn print_lines<'a>(lines: impl Iterator<Item = &'a str>) {
      for line in lines {
          println!("{line}");
      }
  }
  RS
  cargo test
  cargo run -- to poem.txt
```
