---
id: question-mark
title: "Passing errors up with ?"
summary: "A function that can't deal with an error itself hands it to its caller. This lesson does that with `match` and `return`, then with the `?` operator, which returns the error at once and passes it through `From::from` on the way, so that a function can return one error type for every way it fails. It follows an error up a chain of `?`s to the code that handles it, returns `Result` from `main`, and uses `?` on an `Option` in a function that returns `Result`."
minutes: 40
objectives:
  - Return an error to the caller with `match` and `return Err(e)`, then with `?`
  - Say what `?` does with an `Ok` and with an `Err`, and where it can be used
  - Read E0277 when `?` can't convert an error, and give an error type the `From` impls that let it
  - Follow an error up a chain of `?`s to the `match` that handles it
  - Return `Result` from `main`, and read what the program prints and its exit status on an `Err`
  - Use `?` on an `Option` in a function that returns `Result`, with `ok_or`
sources:
  - title: The Rust Programming Language, Propagating Errors
    url: https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html#propagating-errors
  - title: The Rust Reference, The try propagation expression
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#the-try-propagation-expression
  - title: The standard library, From
    url: https://doc.rust-lang.org/std/convert/trait.From.html
  - title: The standard library, Termination
    url: https://doc.rust-lang.org/std/process/trait.Termination.html
resources:
  - title: The Rust Programming Language, Where the ? Operator Can Be Used
    url: https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html#where-the--operator-can-be-used
    kind: guide
    note: "The Book's account of `?` in functions that return `Result`, `Option`, and in `main`, with the `ok` and `ok_or` conversions between the two."
  - title: Rust By Example, Wrapping errors
    url: https://doc.rust-lang.org/rust-by-example/error/multiple_error_types/wrap_error.html
    kind: guide
    note: "An error enum with a variant for each error it wraps and a `From` impl for each, so that `?` converts them, as `CountError` does here, with `Display` and `source` added, which the next lesson covers."
  - title: Rust By Example, Other uses of ?
    url: https://doc.rust-lang.org/rust-by-example/error/multiple_error_types/reenter_question_mark.html
    kind: guide
    note: "`?` converting into a boxed error with `From`, the type lesson 5 of this module is about."
---

## Passing an error up

A function that reads a file can't know what its caller wants done when the file isn't there: stop, use a default, ask again. It can return the error, and let the caller decide. The Book: "When a function’s implementation calls something that might fail, instead of handling the error within the function itself, you can return the error to the calling code so that it can decide what to do. This is known as propagating the error".

A new package, `propagate`. `read_name` opens a file and reads the name in it, and returns the error from either step:

```console runnable
$ cargo new propagate
    Creating binary (application) `propagate` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ echo ada > name.txt
$ cat src/main.rs
use std::fs::File;
use std::io::{self, Read};

fn read_name(path: &str) -> Result<String, io::Error> {
    let mut file = match File::open(path) {
        Ok(file) => file,
        Err(e) => return Err(e),
    };
    let mut name = String::new();
    match file.read_to_string(&mut name) {
        Ok(_) => Ok(name),
        Err(e) => Err(e),
    }
}

fn main() {
    for path in ["name.txt", "missing.txt", "src"] {
        println!("{path}: {:?}", read_name(path));
    }
}
$ cargo run -q
name.txt: Ok("ada\n")
missing.txt: Err(Os { code: 2, kind: NotFound, message: "No such file or directory" })
src: Err(Os { code: 21, kind: IsADirectory, message: "Is a directory" })
```

- `read_name` returns `Result<String, io::Error>`: the name, or the error from opening or reading.
- `File::open` opens the file. Its `match` puts the file in `file`, or returns the error at once with `return Err(e)`.
- `read_to_string` reads the rest of the file into `name`. It is a method of the `Read` trait, which has to be in scope to call it: `use std::io::{self, Read}` brings in `io` itself and `Read`. Its `match` is the function's last expression, so its value is what `read_name` returns.
- `missing.txt` fails in `File::open`. `src` is a directory, which can be opened, so it fails one step later, in `read_to_string`.

## The ? operator

Most of `read_name` is two `match`es that pass an error up. A `?` after a `Result` does the same:

```console runnable
$ cat src/main.rs
use std::fs::File;
use std::io::{self, Read};

fn read_name(path: &str) -> Result<String, io::Error> {
    let mut file = File::open(path)?;
    let mut name = String::new();
    file.read_to_string(&mut name)?;
    Ok(name)
}

fn main() {
    for path in ["name.txt", "missing.txt", "src"] {
        println!("{path}: {:?}", read_name(path));
    }
}
$ cargo run -q
name.txt: Ok("ada\n")
missing.txt: Err(Os { code: 2, kind: NotFound, message: "No such file or directory" })
src: Err(Os { code: 21, kind: IsADirectory, message: "Is a directory" })
```

- `File::open(path)?` is the file when `File::open` returns `Ok`. When it returns `Err(e)`, the `?` returns the error from `read_name` at once, and nothing after it runs.
- `file.read_to_string(&mut name)?;` is the same. Its `Ok` holds the number of bytes read, which the `;` throws away.
- The same three results as before.

The Reference says what `?` does with each variant: "Result::Ok(val) evaluates to val." and "Result::Err(e) returns Result::Err(From::from(e))." The next section is about the `From::from`.

A `?` gives back a value, so a method can be called on it straight away:

```console runnable
$ cat src/main.rs
use std::fs::File;
use std::io::{self, Read};

fn read_name(path: &str) -> Result<String, io::Error> {
    let mut name = String::new();
    File::open(path)?.read_to_string(&mut name)?;
    Ok(name)
}

fn main() {
    for path in ["name.txt", "missing.txt", "src"] {
        println!("{path}: {:?}", read_name(path));
    }
}
$ cargo run -q
name.txt: Ok("ada\n")
missing.txt: Err(Os { code: 2, kind: NotFound, message: "No such file or directory" })
src: Err(Os { code: 21, kind: IsADirectory, message: "Is a directory" })
```

`File::open(path)?.read_to_string(&mut name)?` opens and reads in one line, with a `?` for each step. Reading a whole file into a `String` is common enough that the standard library has one function for it, `fs::read_to_string`, which the last lesson used. The Book: "Reading a file into a string is a fairly common operation, so the standard library provides the convenient fs::read_to_string function that opens the file, creates a new String, reads the contents of the file, puts the contents into that String, and returns it." `read_name` could be `fs::read_to_string(path)` and nothing else.

`?` returns from the function it is in, so it works only where the function's return type can hold what it returns: a `Result` for a `Result`. [[enums-and-patterns]] showed the E0277 for a `?` in a `main` that returns `()`. The error type has to fit as well.

## ? converts the error with From

`read_count` reads a file and parses the number in it. The two steps fail with different error types, `io::Error` and `ParseIntError`, and the function can return only one. `map_err` from the last lesson turns each into a `String`, and the `?` returns it:

```console runnable
$ echo 41 > count.txt && echo 4x > bad.txt
$ cat src/main.rs
use std::fs;

fn read_count(path: &str) -> Result<u32, String> {
    let text = fs::read_to_string(path).map_err(|e| format!("could not read {path}: {e}"))?;
    let count = text
        .trim()
        .parse::<u32>()
        .map_err(|e| format!("{path} does not hold a count: {e}"))?;
    Ok(count)
}

fn main() {
    for path in ["count.txt", "missing.txt", "bad.txt"] {
        println!("{path}: {:?}", read_count(path));
    }
}
$ cargo run -q
count.txt: Ok(41)
missing.txt: Err("could not read missing.txt: No such file or directory (os error 2)")
bad.txt: Err("bad.txt does not hold a count: invalid digit found in string")
```

Without the `map_err`s, and with `io::Error` as the function's error type:

```console runnable
$ cat src/main.rs
use std::fs;
use std::io;

fn read_count(path: &str) -> Result<u32, io::Error> {
    let text = fs::read_to_string(path)?;
    let count = text.trim().parse::<u32>()?;
    Ok(count)
}

fn main() {
    println!("{:?}", read_count("count.txt"));
}
$ cargo build -q
error[E0277]: `?` couldn't convert the error to `std::io::Error`
 --> src/main.rs:6:43
  |
4 | fn read_count(path: &str) -> Result<u32, io::Error> {
  |                              ---------------------- expected `std::io::Error` because of this
5 |     let text = fs::read_to_string(path)?;
6 |     let count = text.trim().parse::<u32>()?;
  |                             --------------^ the trait `From<ParseIntError>` is not implemented for `std::io::Error`
  |                             |
  |                             this can't be annotated with `?` because it has type `Result<_, ParseIntError>`
  |
  = note: the question mark operation (`?`) implicitly performs a conversion on the error value using the `From` trait
  = help: `std::io::Error` implements trait `From<T>`:
            From<ErrorKind>
            From<IntoInnerError<W>>
            From<NulError>
            From<TryReserveError>
            From<std::fs::TryLockError>

For more information about this error, try `rustc --explain E0277`.
error: could not compile `propagate` (bin "propagate") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html), "`?` couldn't convert the error to `std::io::Error`". `parse` fails with a `ParseIntError`, and `read_count` returns an `io::Error`.
- The note says why a conversion is involved: "the question mark operation (`?`) implicitly performs a conversion on the error value using the `From` trait". On an `Err(e)`, `?` returns `Err(From::from(e))`, which turns `e` into the function's error type. `io::Error` has no `From<ParseIntError>`, and the help lists the conversions it does have.
- The Book: "When the ? operator calls the from function, the error type received is converted into the error type defined in the return type of the current function."

`From` is the trait for conversions that can't fail, as `u32::from(age)` was in the last lesson. An error type of your own can implement it for each error it wraps. `CountError` is an enum with a variant for each way `read_count` can fail, and a `From` impl for each:

```console runnable
$ cat src/main.rs
use std::fs;
use std::io;
use std::num::ParseIntError;

#[derive(Debug)]
enum CountError {
    Read(io::Error),
    Parse(ParseIntError),
}

impl From<io::Error> for CountError {
    fn from(e: io::Error) -> Self {
        CountError::Read(e)
    }
}

impl From<ParseIntError> for CountError {
    fn from(e: ParseIntError) -> Self {
        CountError::Parse(e)
    }
}

fn read_count(path: &str) -> Result<u32, CountError> {
    let text = fs::read_to_string(path)?;
    let count = text.trim().parse::<u32>()?;
    Ok(count)
}

fn main() {
    for path in ["count.txt", "missing.txt", "bad.txt"] {
        match read_count(path) {
            Ok(count) => println!("{path}: {count}"),
            Err(CountError::Read(e)) => println!("{path}: could not read it: {e}"),
            Err(CountError::Parse(e)) => println!("{path}: not a count: {e}"),
        }
    }
}
$ cargo run -q
count.txt: 41
missing.txt: could not read it: No such file or directory (os error 2)
bad.txt: not a count: invalid digit found in string
```

- `CountError::Read` holds an `io::Error`, and `CountError::Parse` a `ParseIntError`.
- `impl From<io::Error> for CountError` says how to make a `CountError` from an `io::Error`: wrap it in `Read`. Its one function, `from`, takes the error and returns `Self`, the type the impl is for. The syntax is the one `Display` used in [[structs-and-methods]]; [[generics-and-traits]] covers traits in full.
- With both impls, `read_count` needs no `map_err`: each `?` calls the right `from`. The function still says, in its return type, every way it can fail.
- `main` matches on the variants and handles each with the error inside.

## Up a call chain

The function that gets the error doesn't have to handle it, and neither does its caller. The same `CountError`, its `From` impls and `read_count`, with `total`, which adds the counts in several files, and `report`, which prints the total or the error:

```console runnable
$ cat src/main.rs
…

fn total(paths: &[&str]) -> Result<u32, CountError> {
    let mut sum = 0;
    for path in paths {
        println!("reading {path}");
        sum += read_count(path)?;
    }
    Ok(sum)
}

fn report(paths: &[&str]) {
    match total(paths) {
        Ok(sum) => println!("total: {sum}"),
        Err(CountError::Read(e)) => println!("could not read it: {e}"),
        Err(CountError::Parse(e)) => println!("not a count: {e}"),
    }
}

fn main() {
    report(&["count.txt", "count.txt"]);
    report(&["count.txt", "missing.txt", "bad.txt"]);
}
$ cargo run -q
reading count.txt
reading count.txt
total: 82
reading count.txt
reading missing.txt
could not read it: No such file or directory (os error 2)
```

- The first call reads `count.txt` twice: 41 and 41 make 82.
- The second reads `count.txt`, then fails on `missing.txt`. `total` returns at once, and `bad.txt` is never read.

```diagram question-mark-chain
The error from reading missing.txt on its way back up: each ? passes it through From::from and returns it, until report's match handles it.
```

- In `read_count`, the `?` turns the `io::Error` into `CountError::Read(e)` with the `From` impl, and returns it.
- In `total`, `read_count(path)?` gets a `CountError`, which is already the type `total` returns. `From::from` still runs, and gives back the error as it is: the `From` docs say "From is reflexive, which means that From<T> for T is implemented".
- `report` handles it. Each function between the failure and the `match` only passed it up, with one `?` each.

## A main that returns Result

`main` can return a `Result` too, and then `?` works in it:

```console runnable
$ cat src/main.rs
use std::fs;
use std::io;

fn main() -> Result<(), io::Error> {
    let text = fs::read_to_string("missing.txt")?;
    println!("{text}");
    Ok(())
}
$ cargo run -q; echo "exit status $?"
Error: Os { code: 2, kind: NotFound, message: "No such file or directory" }
exit status 1
```

- `fn main() -> Result<(), io::Error>` ends with `Ok(())` when nothing went wrong. `()` is what a `main` with nothing to return returns.
- The `?` returned the `Err` from `main`. The program printed `Error: ` and the error's `Debug` form to standard error, and exited with status 1. `$?` is the shell's variable for the exit status of the last command.
- The Book: "When a main function returns a Result<(), E>, the executable will exit with a value of 0 if main returns Ok(()) and will exit with a nonzero value if main returns an Err value." `main` can return any type that implements the `Termination` trait, and the std docs list the impl for `Result`: `impl<T: Termination, E: Debug> Termination for Result<T, E>`. The error type has to implement `Debug`, since that's how it gets printed.

`Debug` is for programmers, so a `String` error prints in quotes:

```console runnable
$ cat src/main.rs
use std::env;

fn main() -> Result<(), String> {
    let name = env::args().nth(1).ok_or("usage: propagate NAME")?;
    println!("hello, {name}");
    Ok(())
}
$ cargo run -q; echo "exit status $?"
Error: "usage: propagate NAME"
exit status 1
$ cargo run -q -- ada; echo "exit status $?"
hello, ada
exit status 0
```

- `env::args().nth(1)` is the first argument after the program's name, an `Option<String>`. `ok_or("usage: propagate NAME")` turns a `None` into an `Err` holding that `&str`.
- `?` returns it from `main`, whose error type is `String`. `From::from` does the conversion, with the standard library's `From<&str> for String`.
- `Error: "usage: propagate NAME"` is quoted, as `{:?}` prints a string. With a name, `main` returns `Ok(())`, and the exit status is 0.

A `main` that returns `Result` is a short way to stop on the first error. For a message meant for the person running the program, handle the error in `main` and print it with `{}`, as `report` did.

## ? on Option, in a function that returns Result

[[enums-and-patterns]] used `?` on an `Option`, in a function that returns `Option`: a `None` returns `None` at once. The Book's example takes the last character of a text's first line:

```console runnable
$ cat src/main.rs
fn last_char_of_first_line(text: &str) -> Option<char> {
    text.lines().next()?.chars().last()
}

fn main() {
    for text in ["Hello, world\nHow are you?", "", "\nhi"] {
        println!("{text:?}: {:?}", last_char_of_first_line(text));
    }
}
$ cargo run -q
"Hello, world\nHow are you?": Some('d')
"": None
"\nhi": None
```

- `text.lines().next()?` is the first line, or returns `None` when there's no line at all: `""` has none.
- `chars().last()` is the line's last character, or `None` when the line is empty, as `"\nhi"`'s first line is.

The two don't mix. A `?` on an `Option` in a function that returns `Result`:

```console runnable
$ cat src/main.rs
fn first_word_len(text: &str) -> Result<usize, String> {
    let word = text.split_whitespace().next()?;
    Ok(word.len())
}

fn main() {
    println!("{:?}", first_word_len("hello world"));
}
$ cargo build -q
error[E0277]: the `?` operator can only be used on `Result`s, not `Option`s, in a function that returns `Result`
 --> src/main.rs:2:46
  |
1 | fn first_word_len(text: &str) -> Result<usize, String> {
  | ------------------------------------------------------ this function returns a `Result`
2 |     let word = text.split_whitespace().next()?;
  |                                              ^ use `.ok_or(...)?` to provide an error compatible with `Result<usize, String>`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `propagate` (bin "propagate") due to 1 previous error
```

E0277 again, worded for this case: "the `?` operator can only be used on `Result`s, not `Option`s, in a function that returns `Result`". A `None` has no error in it to return. The help says what to add, `ok_or`:

```console runnable
$ cat src/main.rs
fn first_word_len(text: &str) -> Result<usize, String> {
    let word = text
        .split_whitespace()
        .next()
        .ok_or("the text has no words")?;
    Ok(word.len())
}

fn main() {
    for text in ["hello world", "   "] {
        println!("{text:?}: {:?}", first_word_len(text));
    }
}
$ cargo run -q
"hello world": Ok(5)
"   ": Err("the text has no words")
```

`ok_or("the text has no words")` turns the `None` into an `Err`, and the `?` returns it, through `From::from` into a `String`. The Book: "The ? operator won’t automatically convert a Result to an Option or vice versa; in those cases, you can use methods like the ok method on Result or the ok_or method on Option to do the conversion explicitly."

## Check yourself

```quiz
id: question-mark-on-err
question: "In `fn read_name(path: &str) -> Result<String, io::Error>`, `File::open(path)?` meets an `Err(e)`. What happens?"
options:
  - text: "`read_name` returns `Err(From::from(e))` at once, and the rest of it doesn't run"
    correct: true
  - text: "The program panics"
    why: "Only `unwrap`, `expect` and the like panic. `?` passes the error to the caller."
  - text: "The `?` gives `e`, and `read_name` goes on"
    why: "A `?` gives a value only for an `Ok`. For an `Err` it returns from the function."
explain: "`?` on an `Ok(v)` is `v`; on an `Err(e)` it returns `Err(From::from(e))` from the function it's in."
```

```quiz
id: question-mark-on-ok
question: "In a function that returns `Result<u32, ParseIntError>`, what is `n` after `let n: u32 = \"41\".parse()?;`?"
options:
  - text: "`41`"
    correct: true
  - text: "`Ok(41)`"
    why: "`?` takes the value out of the `Ok`, which is why `n` can be a `u32`."
  - text: "Nothing: the function returns `Ok(41)`"
    why: "`?` returns only on an `Err`. On an `Ok` the function goes on with the value."
explain: "`?` gives the value inside an `Ok`, so the next line can use it as a `u32`."
```

```quiz
id: missing-from-impl
question: "A function returns `Result<u32, io::Error>`, and calls `text.parse::<u32>()?`. Why doesn't it compile?"
options:
  - text: "`?` converts the `ParseIntError` with `From::from`, and `io::Error` has no `From<ParseIntError>`"
    correct: true
  - text: "`?` works only on `Result`s whose error is an `io::Error`"
    why: "`?` works on any `Result` whose error converts into the function's error type."
  - text: "A function can use `?` only once"
    why: "A function can use as many `?`s as it likes; `read_name` used two."
explain: "E0277: \"`?` couldn't convert the error\". A `From` impl, or a `map_err` before the `?`, fixes it."
```

```quiz
id: reflexive-from
question: "`total` returns `Result<u32, CountError>` and calls `read_count(path)?`, which returns `Result<u32, CountError>` too. What does that `?` do with an `Err(e)`?"
options:
  - text: "Returns it from `total` as it is: `From<T> for T` gives back what it gets"
    correct: true
  - text: "Wraps it again, as `CountError::Read(e)`"
    why: "`From<io::Error> for CountError` applies to an `io::Error`. This error is already a `CountError`."
  - text: "Doesn't compile, since there is nothing to convert"
    why: "`From::from` always runs, and `From` is reflexive: every type converts into itself."
explain: "Along a chain of functions that return the same error type, each `?` passes the error up unchanged."
```

```quiz
id: main-returns-err
question: "`main` returns `Result<(), io::Error>`, and a `?` in it returns an `Err`. What happens?"
options:
  - text: "The program prints `Error: ` and the error's `Debug` form to standard error, and exits with status 1"
    correct: true
  - text: "The program panics, and exits with status 101"
    why: "Returning an `Err` isn't a panic: there's no panic message, and the status is 1."
  - text: "Nothing is printed, and the exit status is 0, since `main` returned"
    why: "A `main` that returns an `Err` reports it, and exits with a nonzero status."
explain: "`Result<T, E>` implements `Termination` when `E` implements `Debug`: `Ok` exits with 0, `Err` prints the error and exits with 1."
```

```quiz
id: main-string-error
question: "`fn main() -> Result<(), String>` returns `Err(String::from(\"no input\"))`. What does the program print?"
options:
  - text: "`Error: \"no input\"`"
    correct: true
  - text: "`Error: no input`"
    why: "The error is printed with `Debug`, which puts a string in quotes."
  - text: "`no input`"
    why: "The report starts with `Error: `."
explain: "For a message without the quotes, handle the error in `main` and print it with `{}`."
```

```quiz
id: option-in-result
question: "In a function that returns `Result<usize, String>`, `let word = text.split_whitespace().next()?;` doesn't compile. Which line fixes it?"
options:
  - text: "`let word = text.split_whitespace().next().ok_or(\"no words\")?;`"
    correct: true
  - text: "`let word = text.split_whitespace().next().unwrap()?;`"
    why: "`unwrap` gives a `&str`, which `?` can't be used on, and it panics on a `None`."
  - text: "No change is needed: `?` turns a `None` into an `Err` by itself"
    why: "A `None` has no error to return; that's what E0277 says. `ok_or` supplies one."
explain: "`ok_or` turns the `Option` into a `Result`, and its `&str` error converts into a `String` on the way through `?`."
```

```command
id: exit-status
question: A program whose `main` returned an `Err` just exited. Print the exit status the shell got from it.
accept: [echo $?]
pattern: '^echo "?\$\?"?$'
placeholder: echo …
```

## Practice

```task
id: total-the-numbers
title: Total the numbers
goal: |
  `~/lab/crates/tally` is a library whose `total(path)` adds up the whole numbers in a file, one to a line. Its docs say it returns a `TallyError` when the file can't be read or a line isn't a number, but it unwraps, so it panics instead. Make it keep its docs:

  - implement `From<io::Error>` and `From<ParseIntError>` for `TallyError`, each wrapping the error in its variant
  - replace each `unwrap()` in `total` with `?`
hints:
  - "`impl From<io::Error> for TallyError` has one function: `fn from(e: io::Error) -> Self { TallyError::Read(e) }`."
  - "The `ParseIntError` impl is the same, with `TallyError::Number(e)`."
  - "With both impls in place, `fs::read_to_string(path)?` and `line.trim().parse()?` convert their errors on the way out."
folder: /home/learner/lab/crates/tally
setup: |
  @include shared/question-mark.sh
checks:
  - name: total passes the tests
    run: |
      sy-test /home/learner/lab/crates/tally <<'RS'
      use std::fs;
      use std::io;
      use tally::{total, TallyError};

      fn temp_file(name: &str, text: &str) -> String {
          let path = std::env::temp_dir().join(format!("tally-{}-{name}", std::process::id()));
          fs::write(&path, text).unwrap();
          path.to_str().unwrap().to_string()
      }

      #[test]
      fn numbers_add_up() {
          let path = temp_file("good", "4\n-1\n\n  10 \n");
          assert_eq!(total(&path).unwrap(), 13);
          fs::remove_file(&path).unwrap();
      }

      #[test]
      fn an_empty_file_totals_0() {
          let path = temp_file("empty", "");
          assert_eq!(total(&path).unwrap(), 0);
          fs::remove_file(&path).unwrap();
      }

      #[test]
      fn a_missing_file_is_a_read_error() {
          match total("/var/tmp/no/such/numbers.txt") {
              Err(TallyError::Read(e)) => assert_eq!(e.kind(), io::ErrorKind::NotFound),
              other => panic!("expected Err(Read(_)) with kind NotFound, got {other:?}"),
          }
      }

      #[test]
      fn a_bad_line_is_a_number_error() {
          let path = temp_file("bad", "4\nfour\n6\n");
          match total(&path) {
              Err(TallyError::Number(e)) => assert_eq!(e.to_string(), "invalid digit found in string"),
              other => panic!("expected Err(Number(_)), got {other:?}"),
          }
          fs::remove_file(&path).unwrap();
      }

      #[test]
      fn the_errors_convert_with_from() {
          let read = TallyError::from(io::Error::from(io::ErrorKind::PermissionDenied));
          assert!(matches!(read, TallyError::Read(e) if e.kind() == io::ErrorKind::PermissionDenied));
          let number = TallyError::from("x".parse::<i64>().unwrap_err());
          assert!(matches!(number, TallyError::Number(_)));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/tally
    expect: ok
solution: |
  cd /home/learner/lab/crates/tally
  cat > src/lib.rs <<'RS'
  use std::fs;
  use std::io;
  use std::num::ParseIntError;

  /// Why a file of numbers couldn't be totalled.
  #[derive(Debug)]
  pub enum TallyError {
      /// The file couldn't be read.
      Read(io::Error),
      /// A line isn't a whole number.
      Number(ParseIntError),
  }

  impl From<io::Error> for TallyError {
      fn from(e: io::Error) -> Self {
          TallyError::Read(e)
      }
  }

  impl From<ParseIntError> for TallyError {
      fn from(e: ParseIntError) -> Self {
          TallyError::Number(e)
      }
  }

  /// The sum of the whole numbers in the file at `path`, one to a line. Spaces around a number and
  /// blank lines don't count.
  ///
  /// # Errors
  ///
  /// `TallyError::Read` when the file can't be read, and `TallyError::Number` when a line isn't a
  /// whole number.
  pub fn total(path: &str) -> Result<i64, TallyError> {
      let text = fs::read_to_string(path)?;
      let mut sum = 0;
      for line in text.lines() {
          if line.trim().is_empty() {
              continue;
          }
          let n: i64 = line.trim().parse()?;
          sum += n;
      }
      Ok(sum)
  }
  RS
  cargo build
```

```task
id: read-the-port
title: Read the port
goal: |
  `~/lab/crates/ports` is a library whose `port(line)` reads the port from a settings line such as `port = 8080`. It unwraps and panics on every line it can't read. Return the errors its docs describe instead, with `?`:

  - `"port 8080"`, no `=`: `Err("no = in \"port 8080\"")`, the line as `{:?}` prints it
  - `"host = example.com"`: `Err("expected port, found \"host\"")`, the trimmed key
  - `"port = http"`: `Err("\"http\" is not a port: invalid digit found in string")`, the trimmed value and the parse error
hints:
  - "`split_once('=')` returns an `Option`. `ok_or_else(|| format!(\"no = in {line:?}\"))?` turns its `None` into the error and returns it."
  - "Trim the key and the value once, `let (key, value) = (key.trim(), value.trim());`, so the messages quote them trimmed."
  - "A wrong key is an error of your own: `return Err(format!(\"expected port, found {key:?}\"));`. The parse is `value.parse().map_err(|e| format!(…))`, the function's last expression."
folder: /home/learner/lab/crates/ports
setup: |
  @include shared/question-mark.sh
checks:
  - name: port passes the tests
    run: |
      sy-test /home/learner/lab/crates/ports <<'RS'
      use ports::port;

      #[test]
      fn a_port_line() {
          assert_eq!(port("port = 8080"), Ok(8080));
          assert_eq!(port("port=22"), Ok(22));
          assert_eq!(port("  port  =  443 "), Ok(443));
      }

      #[test]
      fn a_line_without_equals() {
          assert_eq!(port("port 8080"), Err("no = in \"port 8080\"".to_string()));
          assert_eq!(port(""), Err("no = in \"\"".to_string()));
      }

      #[test]
      fn another_key() {
          assert_eq!(port("host = example.com"), Err("expected port, found \"host\"".to_string()));
          assert_eq!(port(" = 80"), Err("expected port, found \"\"".to_string()));
      }

      #[test]
      fn a_value_that_is_not_a_port() {
          assert_eq!(
              port("port = http"),
              Err("\"http\" is not a port: invalid digit found in string".to_string())
          );
          assert_eq!(
              port("port = 70000"),
              Err("\"70000\" is not a port: number too large to fit in target type".to_string())
          );
          assert_eq!(
              port("port ="),
              Err("\"\" is not a port: cannot parse integer from empty string".to_string())
          );
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/ports
    expect: ok
solution: |
  cd /home/learner/lab/crates/ports
  cat > src/lib.rs <<'RS'
  /// The port in a settings line such as `port = 8080`. The key and the value are trimmed of the
  /// spaces around them.
  ///
  /// # Errors
  ///
  /// - no `=` in the line: `no = in {line:?}`
  /// - a key other than `port`: `expected port, found {key:?}`
  /// - a value that isn't a port number: `{value:?} is not a port: {error}`
  pub fn port(line: &str) -> Result<u16, String> {
      let (key, value) = line
          .split_once('=')
          .ok_or_else(|| format!("no = in {line:?}"))?;
      let (key, value) = (key.trim(), value.trim());
      if key != "port" {
          return Err(format!("expected port, found {key:?}"));
      }
      value
          .parse()
          .map_err(|e| format!("{value:?} is not a port: {e}"))
  }
  RS
  cargo build
```

```task
id: stop-at-the-first-error
title: Stop at the first error
goal: |
  `~/lab/crates/linecount` prints the number of lines in each file named on its command line. A file it can't read makes it panic, with a backtrace note and exit status 101. Make `count_lines` return the error with `?`, and `main` return `io::Result<()>` and use `?`, so that the program stops at the first file it can't read and reports it:

  ```
  $ cargo run -q -- Cargo.toml missing.txt src/main.rs; echo "exit status $?"
  6 Cargo.toml
  Error: Os { code: 2, kind: NotFound, message: "No such file or directory" }
  exit status 1
  ```
hints:
  - "In `count_lines`, `fs::read_to_string(path)?` returns the error to `main`."
  - "`fn main() -> io::Result<()>` lets `main` use `?`: `let lines = count_lines(&path)?;`."
  - "`main` ends with `Ok(())` after the loop."
folder: /home/learner/lab/crates/linecount
setup: |
  @include shared/question-mark.sh
checks:
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/linecount
    expect: ok
  - name: every file is counted when all can be read
    run: |
      mkdir -p /var/tmp/sy-linecount && printf 'a\nb\nc\n' > /var/tmp/sy-linecount/three.txt && printf 'one\n' > /var/tmp/sy-linecount/one.txt
      sy-run /home/learner/lab/crates/linecount /var/tmp/sy-linecount/three.txt /var/tmp/sy-linecount/one.txt
    expect: |
      3 /var/tmp/sy-linecount/three.txt
      1 /var/tmp/sy-linecount/one.txt
  - name: the program stops at a missing file, reports it and exits with 1
    run: |
      cd /home/learner/lab/crates/linecount && cargo build -q --offline 2>&1 | tail -3
      ./target/debug/linecount /var/tmp/sy-linecount/three.txt /var/tmp/sy-linecount/missing.txt /var/tmp/sy-linecount/one.txt 2>&1; echo "exit $?"
    expect: |
      3 /var/tmp/sy-linecount/three.txt
      Error: Os { code: 2, kind: NotFound, message: "No such file or directory" }
      exit 1
solution: |
  cd /home/learner/lab/crates/linecount
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;
  use std::io;

  /// The number of lines in the file at `path`.
  fn count_lines(path: &str) -> io::Result<usize> {
      let text = fs::read_to_string(path)?;
      Ok(text.lines().count())
  }

  fn main() -> io::Result<()> {
      for path in env::args().skip(1) {
          let lines = count_lines(&path)?;
          println!("{lines} {path}");
      }
      Ok(())
  }
  RS
  cargo run -q -- Cargo.toml missing.txt src/main.rs; echo "exit status $?"
```
