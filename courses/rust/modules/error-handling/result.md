---
id: result
title: "Recoverable errors with Result"
summary: "A function that can fail in a way its caller should expect returns `Result<T, E>`: `Ok` with the value, or `Err` with an error that says what went wrong. This lesson reads files and parses numbers that may not be there, handles the errors with `match`, turns them into panics with `unwrap` and `expect`, swaps them for fallbacks, reshapes them with `map_err`, and sees the warning the compiler gives for a `Result` nobody looked at."
minutes: 40
objectives:
  - Read a `Result` from `parse` and `fs::read_to_string`, and print its error with `{}`, `{:?}` and `kind()`
  - Handle each outcome with `match`, down to the kind of I/O error
  - Turn an error into a panic with `unwrap` and `expect`, and word an `expect` message as what should have been true
  - Replace an error with a fallback with `unwrap_or`, `unwrap_or_default` and `unwrap_or_else`
  - Change the error with `map_err` and the value with `map`, and chain steps that can fail with `and_then`
  - Read the `unused_must_use` warning, and handle the `Result` it points at
sources:
  - title: The Rust Programming Language, Recoverable Errors with Result
    url: https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html
  - title: The standard library, std::result
    url: https://doc.rust-lang.org/std/result/index.html
  - title: The standard library, Result
    url: https://doc.rust-lang.org/std/result/enum.Result.html
  - title: The standard library, std::io::ErrorKind
    url: https://doc.rust-lang.org/std/io/enum.ErrorKind.html
  - title: The standard library, std::error
    url: https://doc.rust-lang.org/std/error/index.html
resources:
  - title: The standard library, std::result, Method overview
    url: https://doc.rust-lang.org/std/result/index.html#method-overview
    kind: reference
    note: "Every method of `Result`, sorted by what it does: querying the variant, adapters for references, extracting the value, transforming it, and the boolean operators `and` and `or`."
  - title: The standard library, std::io::Error
    url: https://doc.rust-lang.org/std/io/struct.Error.html
    kind: reference
    note: "The error every I/O function returns: `kind()`, the operating system's error number with `raw_os_error()`, and how to make one of your own."
  - title: Rust By Example, Result
    url: https://doc.rust-lang.org/rust-by-example/error/result.html
    kind: guide
    note: "Short runnable examples of `Result` from parsing, with `map`, `and_then` and type aliases, the next pages on `?` included."
---

## Result

A failure the program should expect, such as text that isn't a number or a file that isn't there, comes back as a value: a `Result`. The standard library defines it as an enum with two variants:

```rust
enum Result<T, E> {
    Ok(T),
    Err(E),
}
```

`Ok(T)` holds the value when it worked, and `Err(E)` holds an error that says what went wrong. `T` and `E` stand for any two types, which [[generics-and-traits]] covers; each function picks its own. The `std::result` docs: "Functions return Result whenever errors are expected and recoverable. In the std crate, Result is most prominently used for I/O."

A new package, `results`, in `~/lab`. `parse` returns a `Result`, as the guessing game in [[getting-started]] showed:

```console runnable
$ cargo new results
    Creating binary (application) `results` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::num::ParseIntError;

fn main() {
    let good: Result<i32, ParseIntError> = "42".parse::<i32>();
    let bad: Result<i32, ParseIntError> = "4x".parse::<i32>();
    println!("{good:?}");
    println!("{bad:?}");
}
$ cargo run -q
Ok(42)
Err(ParseIntError { kind: InvalidDigit })
```

- `"42".parse::<i32>()` is `Ok(42)`.
- `"4x".parse::<i32>()` is `Err(ParseIntError { kind: InvalidDigit })`. `ParseIntError` is the error type of every integer parse, and its `kind` says why: `x` is not a digit.
- The type is `Result<i32, ParseIntError>`: an `i32` when it works, a `ParseIntError` when it doesn't.

Like `Option`, `Result` and its variants come with the prelude, so `Ok` and `Err` need no `use`. And like an `Option`, a `Result` is not its value:

```console runnable
$ cat src/main.rs
fn main() {
    let count: i32 = "42".parse();
    println!("{}", count + 1);
}
$ cargo build
   Compiling results v0.1.0 (/home/learner/lab/results)
error[E0308]: mismatched types
 --> src/main.rs:2:22
  |
2 |     let count: i32 = "42".parse();
  |                ---   ^^^^^^^^^^^^ expected `i32`, found `Result<_, _>`
  |                |
  |                expected due to this
  |
  = note: expected type `i32`
             found enum `Result<_, _>`
help: consider using `Result::expect` to unwrap the `Result<_, _>` value, panicking if the value is a `Result::Err`
  |
2 |     let count: i32 = "42".parse().expect("REASON");
  |                                  +++++++++++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `results` (bin "results") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html), "expected `i32`, found `Result<_, _>`". The compiler won't hand over the `i32` until the code says what happens to an error. The help offers `expect`, which is one of the answers below, and the one that panics.

The other big source of `Result`s is I/O. `fs::read_to_string` reads a whole file into a `String`:

```console runnable
$ cat src/main.rs
use std::fs;

fn main() {
    let text = fs::read_to_string("hello.txt");
    println!("{text:?}");
}
$ cargo run -q
Err(Os { code: 2, kind: NotFound, message: "No such file or directory" })
$ echo hi > hello.txt
$ cargo run -q
Ok("hi\n")
```

- With no `hello.txt` it returns `Err(Os { code: 2, kind: NotFound, message: "No such file or directory" })`: the operating system's error number 2, its kind, and its message.
- With the file there, `Ok("hi\n")`, the text with the newline `echo` wrote.
- Its type is `io::Result<String>`. `std::io` names `Result<T, io::Error>` `io::Result<T>`, since every I/O function has the same error type, `io::Error`.

## Handling it with match

`match` handles both variants, as it did for `Option`, and binds the value or the error:

```console runnable
$ cat src/main.rs
use std::fs;

fn main() {
    for path in ["hello.txt", "missing.txt", "src"] {
        match fs::read_to_string(path) {
            Ok(text) => println!("{path}: {} bytes", text.len()),
            Err(e) => println!("{path}: {e}"),
        }
    }
}
$ cargo run -q
hello.txt: 3 bytes
missing.txt: No such file or directory (os error 2)
src: Is a directory (os error 21)
```

- `hello.txt` is read, and its 3 bytes counted.
- `missing.txt` isn't there, and `src` is a directory, not a file: two different errors, each printed with `{e}`.

An error prints in two ways, and has a kind to match on:

```console runnable
$ cat src/main.rs
use std::fs;

fn main() {
    if let Err(e) = fs::read_to_string("missing.txt") {
        println!("Display: {e}");
        println!("Debug:   {e:?}");
        println!("kind:    {:?}", e.kind());
    }
    if let Err(e) = "4x".parse::<i32>() {
        println!("Display: {e}");
        println!("Debug:   {e:?}");
        println!("kind:    {:?}", e.kind());
    }
}
$ cargo run -q
Display: No such file or directory (os error 2)
Debug:   Os { code: 2, kind: NotFound, message: "No such file or directory" }
kind:    NotFound
Display: invalid digit found in string
Debug:   ParseIntError { kind: InvalidDigit }
kind:    InvalidDigit
```

- `{e}` uses `Display`, a message for a person: `No such file or directory (os error 2)`.
- `{e:?}` uses `Debug`, the structure for a programmer, as `#[derive(Debug)]` prints a struct.
- `kind()` returns the error's kind: `io::ErrorKind::NotFound` for the file, and `IntErrorKind::InvalidDigit` for the parse. A kind is an enum, so code can `match` on it.

The Book's example, with `log.txt`: open the file, create it if it isn't there, and panic on any other error:

```console runnable
$ cat src/main.rs
use std::fs::File;
use std::io::ErrorKind;

fn main() {
    let file = match File::open("log.txt") {
        Ok(file) => file,
        Err(e) => match e.kind() {
            ErrorKind::NotFound => match File::create("log.txt") {
                Ok(created) => {
                    println!("created log.txt");
                    created
                }
                Err(e) => panic!("could not create log.txt: {e:?}"),
            },
            _ => panic!("could not open log.txt: {e:?}"),
        },
    };
    println!("{file:?}");
}
$ cargo run -q
created log.txt
File { fd: 3, path: "/home/learner/lab/results/log.txt", read: false, write: true }
$ cargo run -q
File { fd: 3, path: "/home/learner/lab/results/log.txt", read: true, write: false }
$ chmod a-r log.txt && cargo run -q

thread 'main' (1976) panicked at src/main.rs:15:18:
could not open log.txt: Os { code: 13, kind: PermissionDenied, message: "Permission denied" }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ rm log.txt
```

- The first run finds no `log.txt`: `File::open` fails with `NotFound`, so the inner `match` creates the file. `File::create` can fail too, and has its own `match`.
- The second run opens the file the first one made: `read: true, write: false`, where the created file was opened for writing.
- `chmod a-r` takes away permission to read the file. `File::open` fails with `PermissionDenied`, which the `_` arm doesn't handle, so it panics.

The `match` reads well for a couple of cases, and gets deep fast. The methods below are shorter for the common ones.

## unwrap and expect

`unwrap` returns the value in an `Ok`, and panics on an `Err`:

```console runnable
$ cat src/main.rs
fn main() {
    let count: i32 = "4x".parse().unwrap();
    println!("{count}");
}
$ cargo run -q

thread 'main' (1989) panicked at src/main.rs:2:35:
called `Result::unwrap()` on an `Err` value: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The message names the method, and adds the error with `Debug`. `expect` panics in the same way, with your message in front of the error:

```console runnable
$ cat src/main.rs
fn main() {
    let count: i32 = "4x".parse().expect("the count should be a whole number");
    println!("{count}");
}
$ cargo run -q

thread 'main' (2022) panicked at src/main.rs:2:35:
the count should be a whole number: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Use `expect` over `unwrap`, so that the panic says what the code assumed. The `std::error` docs recommend wording the message as what *should* have been true, "expect as precondition": "focus on the word “should” as in “env variable should be set by blah” or “the given binary should be available and executable by the current user”". The error after the colon then shows how the assumption broke.

Both turn an error into a panic, so they belong where an error is a bug: text the program wrote itself, a file that ships with it, a test. For input from a user or a network, which can be wrong without any bug, handle the `Err`. The last lesson of this module is about that choice.

## Fallbacks

The `unwrap_or` family from `Option` works on `Result` too, and replaces an error with a value:

```console runnable
$ cat src/main.rs
fn main() {
    for text in ["12", "4x"] {
        let a: i32 = text.parse().unwrap_or(0);
        let b: i32 = text.parse().unwrap_or_default();
        let c: i32 = text.parse().unwrap_or_else(|e| {
            println!("  {text:?}: {e}");
            -1
        });
        println!("{text}: {a} {b} {c}");
    }
}
$ cargo run -q
12: 12 12 12
  "4x": invalid digit found in string
4x: 0 0 -1
```

- `unwrap_or(0)` gives `0` for an error.
- `unwrap_or_default()` gives the type's default, `0` for an `i32`.
- `unwrap_or_else(|e| …)` calls the closure only for an error, and passes it the error. Here the closure prints it and gives `-1`. The `Option` version's closure takes nothing, since a `None` has nothing to pass.

All three throw the error away. That is right when a missing value has an obvious stand-in, and wrong when the caller needs to know that something failed.

## Changing the error with map_err

A function that fails returns a `Result` of its own. `parse_age` parses an age from text, and wants an error that a person can read, a `String`, instead of a bare `ParseIntError`. `map_err` changes the error and leaves an `Ok` alone:

```console runnable
$ cat src/main.rs
fn parse_age(text: &str) -> Result<u8, String> {
    text.trim()
        .parse::<u8>()
        .map_err(|e| format!("{text:?} is not an age: {e}"))
}

fn main() {
    for text in ["36", " 7 ", "abc", "300", ""] {
        println!("{:?}", parse_age(text));
    }
}
$ cargo run -q
Ok(36)
Ok(7)
Err("\"abc\" is not an age: invalid digit found in string")
Err("\"300\" is not an age: number too large to fit in target type")
Err("\"\" is not an age: cannot parse integer from empty string")
```

- `text.trim()` drops the spaces around `" 7 "`, and `parse::<u8>()` reads an age of 0 to 255.
- `map_err(|e| format!(…))` turns the `ParseIntError` into a `String` that says which text failed and why, with the parse error's `Display`. The result is `Result<u8, String>`, the function's return type.
- `"300"` is a number, but too big for a `u8`: `number too large to fit in target type`. `""` is `cannot parse integer from empty string`.

`map` is `map_err` the other way round: it changes the value in an `Ok` and leaves an `Err` alone. `and_then` chains a step that can fail itself, as it did for `Option`:

```console runnable
$ cat src/main.rs
fn parse_age(text: &str) -> Result<u8, String> {
    text.trim()
        .parse::<u8>()
        .map_err(|e| format!("{text:?} is not an age: {e}"))
}

fn check_adult(age: u8) -> Result<u8, String> {
    if age >= 18 {
        Ok(age)
    } else {
        Err(format!("{age} is under 18"))
    }
}

fn main() {
    for text in ["36", "7", "abc"] {
        let months = parse_age(text).map(|age| u32::from(age) * 12);
        let adult = parse_age(text).and_then(check_adult);
        println!("{text}: {months:?} {adult:?}");
        println!(
            "{text}: ok {:?}, is_ok {}",
            parse_age(text).ok(),
            parse_age(text).is_ok()
        );
    }
}
$ cargo run -q
36: Ok(432) Ok(36)
36: ok Some(36), is_ok true
7: Ok(84) Err("7 is under 18")
7: ok Some(7), is_ok true
abc: Err("\"abc\" is not an age: invalid digit found in string") Err("\"abc\" is not an age: invalid digit found in string")
abc: ok None, is_ok false
```

- `parse_age(text).map(|age| u32::from(age) * 12)` turns an age into months: `Ok(432)` for 36. `u32::from` widens the `u8` first, since 36 × 12 is past 255.
- `parse_age(text).and_then(check_adult)` runs `check_adult` on an `Ok`, and returns its `Result` as it is: `Ok(36)`, or `Err("7 is under 18")`. On `"abc"` the parse already failed, and `check_adult` never runs.
- `ok()` turns a `Result` into an `Option`, dropping the error: `Some(36)`, or `None` for `"abc"`. `is_ok()` and `is_err()` say which variant it is.

The error type has to stay the same along an `and_then` chain: `check_adult` returns `Result<u8, String>`, the same `String` error as `parse_age`. That is the main use of `map_err`: bringing errors of different types to one type, so that the steps can be chained. The next lesson shows the shorter way to write such chains, the `?` operator.

## Results must be used

A `Result` that nobody looks at is an error that nobody handles. `fs::write` writes a file, and returns `io::Result<()>`: nothing useful when it works, but an error when it doesn't:

```console runnable
$ cat src/main.rs
use std::fs;

fn main() {
    fs::write("note.txt", "remember the milk");
    println!("saved");
}
$ cargo build
   Compiling results v0.1.0 (/home/learner/lab/results)
warning: unused `Result` that must be used
 --> src/main.rs:4:5
  |
4 |     fs::write("note.txt", "remember the milk");
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: this `Result` may be an `Err` variant, which should be handled
  = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
  |
4 |     let _ = fs::write("note.txt", "remember the milk");
  |     +++++++

warning: `results` (bin "results") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
```

- The warning, "unused `Result` that must be used": the `Result` that `fs::write` returned was thrown away without a look.
- The first note is the reason: "this `Result` may be an `Err` variant, which should be handled". The std docs: "Result is annotated with the #[must_use] attribute, which will cause the compiler to issue a warning when a Result value is ignored."
- The second names the lint, `unused_must_use`, which is on by default.

The attribute is on the `Result` type itself, so a function of your own that returns one gets the same warning:

```console runnable
$ cat src/main.rs
fn check_adult(age: u8) -> Result<u8, String> {
    if age >= 18 {
        Ok(age)
    } else {
        Err(format!("{age} is under 18"))
    }
}

fn main() {
    check_adult(7);
    println!("checked");
}
$ cargo build -q
warning: unused `Result` that must be used
  --> src/main.rs:10:5
   |
10 |     check_adult(7);
   |     ^^^^^^^^^^^^^^
   |
   = note: this `Result` may be an `Err` variant, which should be handled
   = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
   |
10 |     let _ = check_adult(7);
   |     +++++++
```

The help offers `let _ = …`, which assigns the `Result` to nothing and silences the warning. That says "I know, and I don't care", and the failure goes unnoticed. The learner can't write to `/`:

```console runnable
$ cat src/main.rs
use std::fs;

fn main() {
    let _ = fs::write("/note.txt", "remember the milk");
    println!("saved");
}
$ cargo build -q && cargo run -q
saved
```

`saved`, and nothing was saved. Handle the `Err` instead:

```console runnable
$ cat src/main.rs
use std::fs;

fn main() {
    for path in ["note.txt", "/note.txt"] {
        match fs::write(path, "remember the milk") {
            Ok(()) => println!("saved {path}"),
            Err(e) => println!("could not save {path}: {e}"),
        }
    }
}
$ cargo run -q
saved note.txt
could not save /note.txt: Permission denied (os error 13)
$ cat note.txt; echo
remember the milk
```

`Ok(())` matches the success, whose value is `()`, and the error says why `/note.txt` failed: `Permission denied`. The exercises' lint check runs Clippy with `-D warnings`, which makes every warning an error, so an unhandled `Result` fails it.

## Check yourself

```quiz
id: result-variants
question: "`\"4x\".parse::<i32>()` returns which value?"
options:
  - text: "`Err(ParseIntError { kind: InvalidDigit })`"
    correct: true
  - text: "`None`"
    why: "`parse` returns a `Result`, not an `Option`: its `Err` says why the text isn't a number."
  - text: "It panics with `invalid digit found in string`"
    why: "`parse` never panics on bad text. It returns the error, and the caller decides; `unwrap` or `expect` would panic."
explain: "A `Result` is `Ok` with the value or `Err` with an error. `ParseIntError`'s `kind` is `InvalidDigit` because `x` is not a digit."
```

```quiz
id: display-or-debug
question: "`e` is the `io::Error` from reading a file that isn't there. What does `println!(\"{e}\")` print?"
options:
  - text: "`No such file or directory (os error 2)`"
    correct: true
  - text: "`Os { code: 2, kind: NotFound, message: \"No such file or directory\" }`"
    why: "That is `{e:?}`, the `Debug` form, which shows the structure."
  - text: "`NotFound`"
    why: "That is `e.kind()`, printed with `{:?}`."
explain: "`{}` uses `Display`, a message for a person. `{:?}` uses `Debug`, for a programmer. `kind()` gives an enum to `match` on."
```

```quiz
id: expect-message
question: "`let n: i32 = \"4x\".parse().expect(\"the count should be a whole number\");` panics. What is the panic's message?"
options:
  - text: "`the count should be a whole number: ParseIntError { kind: InvalidDigit }`"
    correct: true
  - text: "`the count should be a whole number`"
    why: "`expect` on a `Result` adds the error after a colon, with `Debug`. `expect` on an `Option` has no error to add."
  - text: "`ParseIntError { kind: InvalidDigit }`"
    why: "That is the error alone. `expect` puts your message in front of it, where `unwrap` puts a message of its own."
explain: "Word the message as what should have been true; the error after it shows how that broke."
```

```quiz
id: unwrap-or-else-error
question: "What does the closure passed to `Result::unwrap_or_else` receive?"
options:
  - text: "The error from the `Err`"
    correct: true
  - text: "Nothing"
    why: "That is `Option::unwrap_or_else`, since a `None` holds nothing. A `Result`'s `Err` holds an error, and the closure gets it."
  - text: "The value from the `Ok`"
    why: "On an `Ok` the closure isn't called at all: `unwrap_or_else` returns the value."
explain: "`text.parse().unwrap_or_else(|e| …)` can print or log `e` before it gives the fallback."
```

```quiz
id: map-err-purpose
question: "`text.parse::<u8>().map_err(|e| format!(\"bad age: {e}\"))`: what is its type?"
options:
  - text: "`Result<u8, String>`"
    correct: true
  - text: "`Result<String, ParseIntError>`"
    why: "`map_err` changes only the error. `map` would change the value."
  - text: "`String`"
    why: "`map_err` returns a `Result`: an `Ok` passes through, and only an `Err` is changed."
explain: "`map_err` turns `Result<T, E>` into `Result<T, F>` with a function from `E` to `F`, here from `ParseIntError` to `String`."
```

```quiz
id: and-then-chain
question: "`parse_age(\"abc\").and_then(check_adult)`: what happens?"
options:
  - text: "`parse_age` returns an `Err`, and `and_then` returns it without calling `check_adult`"
    correct: true
  - text: "`check_adult` is called with 0"
    why: "There is no age to pass: `and_then` calls its function only with the value of an `Ok`."
  - text: "It panics"
    why: "Nothing here unwraps. The `Err` is passed along as the result."
explain: "`and_then` runs the next step on an `Ok` and returns that step's `Result`; an `Err` skips every later step."
```

```quiz
id: must-use-fix
question: "`fs::write(\"note.txt\", text);` gets the `unused_must_use` warning. Which change handles the error, rather than hiding it?"
options:
  - text: "`if let Err(e) = fs::write(\"note.txt\", text) { eprintln!(\"could not save: {e}\"); }`"
    correct: true
  - text: "`let _ = fs::write(\"note.txt\", text);`"
    why: "That silences the warning and throws the error away: a failed write goes unnoticed."
  - text: "`#[allow(unused_must_use)]` on `main`"
    why: "That turns the lint off. The error is still ignored."
explain: "The warning comes from `#[must_use]` on `Result`. Look at the `Result`: match it, or `expect` it where an error would be a bug."
```

```command
id: explain-e0308
question: Print rustc's full explanation of E0308, mismatched types, the error for giving a `Result` where an `i32` is expected.
accept: [rustc --explain E0308]
pattern: '^rustc --explain E0308$'
placeholder: rustc …
```

## Practice

```task
id: settings-or-defaults
title: Settings or defaults
goal: |
  `~/lab/crates/settings` is a library whose `load(path)` returns the text of a settings file. A program without a settings file should run with the defaults, `DEFAULTS`, but `load` unwraps the read and panics. Make it keep its docs:

  - the file is there: its text
  - there's no file at `path`: `DEFAULTS`, as a `String`
  - anything else goes wrong: panic with `could not read {path}: {error}`, the error printed with `{}`
hints:
  - "`match fs::read_to_string(path)` gives you the `Ok(text)` and the `Err(e)` to handle."
  - "In the `Err` arm, `e.kind()` says why. `std::io::ErrorKind::NotFound` is a missing file."
  - "A guard picks the missing file out: `Err(e) if e.kind() == ErrorKind::NotFound => DEFAULTS.to_string(),` and then `Err(e) => panic!(…)` for every other error."
folder: /home/learner/lab/crates/settings
setup: |
  @include shared/result.sh
checks:
  - name: load passes the tests
    run: |
      sy-test /home/learner/lab/crates/settings <<'RS'
      use settings::{load, DEFAULTS};
      use std::fs;

      fn temp_file(name: &str, text: &str) -> String {
          let path = std::env::temp_dir().join(format!("settings-{}-{name}", std::process::id()));
          fs::write(&path, text).unwrap();
          path.to_str().unwrap().to_string()
      }

      #[test]
      fn a_file_gives_its_text() {
          let path = temp_file("port", "port = 9000\n");
          assert_eq!(load(&path), "port = 9000\n");
          fs::remove_file(&path).unwrap();
      }

      #[test]
      fn an_empty_file_is_still_a_file() {
          let path = temp_file("empty", "");
          assert_eq!(load(&path), "");
          fs::remove_file(&path).unwrap();
      }

      #[test]
      fn no_file_gives_the_defaults() {
          assert_eq!(load("/var/tmp/no/such/settings.toml"), DEFAULTS);
      }

      #[test]
      #[should_panic(expected = "could not read /: Is a directory (os error 21)")]
      fn a_directory_panics_with_the_path_and_the_error() {
          load("/");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/settings
    expect: ok
solution: |
  cd /home/learner/lab/crates/settings
  cat > src/lib.rs <<'RS'
  use std::fs;
  use std::io::ErrorKind;

  /// The settings to use when there is no settings file.
  pub const DEFAULTS: &str = "port = 8080\n";

  /// The text of the settings file at `path`, or `DEFAULTS` when there is no file there.
  ///
  /// # Panics
  ///
  /// When there is a file at `path` that can't be read, with the message
  /// `could not read {path}: {error}`.
  pub fn load(path: &str) -> String {
      match fs::read_to_string(path) {
          Ok(text) => text,
          Err(e) if e.kind() == ErrorKind::NotFound => DEFAULTS.to_string(),
          Err(e) => panic!("could not read {path}: {e}"),
      }
  }
  RS
  cargo build
```

```task
id: parse-a-rating
title: Parse a rating
goal: |
  `~/lab/crates/ratings` is a library whose `parse_rating` reads a rating of 1 to 5 stars from text. It unwraps the parse, so bad text panics, and it lets any number through. Return the errors its docs describe instead:

  - `" 4\n"` is `Ok(4)`: spaces and newlines around the number don't count
  - `"five"` is `Err("\"five\" is not a number: invalid digit found in string")`, the text in quotes as `{:?}` prints it, then the parse error
  - `"6"` is `Err("6 is not between 1 and 5")`
hints:
  - "Trim first, `let text = text.trim();`, so that the error quotes the trimmed text."
  - "`text.parse::<u8>().map_err(|e| format!(\"{text:?} is not a number: {e}\"))` gives a `Result<u8, String>`."
  - "Then check the range, with `and_then`, or with a `match` on the parse: `Ok(stars) if (1..=5).contains(&stars) => Ok(stars)`. Clippy prefers `contains` to `stars >= 1 && stars <= 5`."
folder: /home/learner/lab/crates/ratings
setup: |
  @include shared/result.sh
checks:
  - name: parse_rating passes the tests
    run: |
      sy-test /home/learner/lab/crates/ratings <<'RS'
      use ratings::parse_rating;

      #[test]
      fn ratings_from_1_to_5() {
          assert_eq!(parse_rating("1"), Ok(1));
          assert_eq!(parse_rating("4"), Ok(4));
          assert_eq!(parse_rating("5"), Ok(5));
      }

      #[test]
      fn spaces_around_the_number_dont_count() {
          assert_eq!(parse_rating(" 4\n"), Ok(4));
          assert_eq!(parse_rating("\t3 "), Ok(3));
      }

      #[test]
      fn numbers_outside_the_range() {
          assert_eq!(parse_rating("0"), Err("0 is not between 1 and 5".to_string()));
          assert_eq!(parse_rating("6"), Err("6 is not between 1 and 5".to_string()));
          assert_eq!(parse_rating(" 200 "), Err("200 is not between 1 and 5".to_string()));
      }

      #[test]
      fn text_that_is_not_a_number() {
          assert_eq!(
              parse_rating("five"),
              Err("\"five\" is not a number: invalid digit found in string".to_string())
          );
          assert_eq!(
              parse_rating(" -1 "),
              Err("\"-1\" is not a number: invalid digit found in string".to_string())
          );
          assert_eq!(
              parse_rating("300"),
              Err("\"300\" is not a number: number too large to fit in target type".to_string())
          );
          assert_eq!(
              parse_rating("  "),
              Err("\"\" is not a number: cannot parse integer from empty string".to_string())
          );
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/ratings
    expect: ok
solution: |
  cd /home/learner/lab/crates/ratings
  cat > src/lib.rs <<'RS'
  /// A rating of 1 to 5 stars, read from text such as `"4"`. Spaces and newlines around the number
  /// don't count.
  ///
  /// The errors:
  ///
  /// - text that isn't a number that fits a `u8`: `"{text:?} is not a number: {error}"`, with the
  ///   text as it was without the spaces around it
  /// - a number outside 1 to 5: `"{number} is not between 1 and 5"`
  pub fn parse_rating(text: &str) -> Result<u8, String> {
      let text = text.trim();
      match text.parse::<u8>() {
          Ok(stars) if (1..=5).contains(&stars) => Ok(stars),
          Ok(stars) => Err(format!("{stars} is not between 1 and 5")),
          Err(e) => Err(format!("{text:?} is not a number: {e}")),
      }
  }
  RS
  cargo build
```

```task
id: report-the-copy
title: Report the copy
goal: |
  `~/lab/crates/backup` copies the file named on its command line to the same name with `.bak` added. `fs::copy` returns the number of bytes it copied, or the error, and the program throws that away: the build warns, and the program says `backed up` even when nothing was copied. Use the `Result`, and print one of these, with the number or the error filled in:

  ```
  backed up notes.txt to notes.txt.bak: 18 bytes
  could not back up notes.txt: No such file or directory (os error 2)
  ```
hints:
  - "`cargo build` warns about the line that throws the `Result` away: it may be an `Err`, which should be handled."
  - "`match fs::copy(source, &copy)` has two arms: `Ok(bytes)` with the number of bytes, a `u64`, and `Err(e)` with the error."
  - "Print the error with `{e}`, its `Display`, for the message above. `eprintln!` prints it to standard error, where error messages usually go."
folder: /home/learner/lab/crates/backup
setup: |
  @include shared/result.sh
checks:
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/backup
    expect: ok
  - name: a file is copied, and the program says how many bytes
    run: |
      mkdir -p /var/tmp/sy-backup && printf 'remember the milk\n' > /var/tmp/sy-backup/notes.txt && rm -f /var/tmp/sy-backup/notes.txt.bak
      sy-run /home/learner/lab/crates/backup /var/tmp/sy-backup/notes.txt
      cat /var/tmp/sy-backup/notes.txt.bak 2>&1
    expect: |
      backed up /var/tmp/sy-backup/notes.txt to /var/tmp/sy-backup/notes.txt.bak: 18 bytes
      remember the milk
  - name: a missing file is reported, not backed up
    run: |
      cd /home/learner/lab/crates/backup && cargo build -q --offline 2>&1 | tail -3
      ./target/debug/backup /var/tmp/sy-backup/missing.txt 2>&1
    expect: "could not back up /var/tmp/sy-backup/missing.txt: No such file or directory (os error 2)"
solution: |
  cd /home/learner/lab/crates/backup
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;

  fn main() {
      let args: Vec<String> = env::args().collect();
      let source = &args[1];
      let copy = format!("{source}.bak");
      match fs::copy(source, &copy) {
          Ok(bytes) => println!("backed up {source} to {copy}: {bytes} bytes"),
          Err(e) => eprintln!("could not back up {source}: {e}"),
      }
  }
  RS
  cargo run -- Cargo.toml
```
