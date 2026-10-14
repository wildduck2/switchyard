---
id: box-dyn-error
title: "Box<dyn Error>"
summary: "`Box<dyn Error>` is one type for any error: `?` boxes an `io::Error` or a `ParseIntError`, and `.into()` a message, with no error type of your own. This lesson uses it for the settings loader, sees what the box hides from a caller, gets the error back out with `downcast_ref`, `is` and `downcast`, makes the box `Send + Sync` so that an error can come back from a thread, and weighs when hiding the type is the right call."
minutes: 40
objectives:
  - Return `Box<dyn Error>` from a function, and use `?` and `.into()` to box any error or a message
  - Read what a `main` that returns `Box<dyn Error>` prints for an error
  - Get the error back out of the box with `downcast_ref`, `is` and `downcast`, and know what a downcast can't check
  - Use `Box<dyn Error + Send + Sync>` for errors that cross threads, and read the E0277 that asks for it
  - Choose between a boxed error and an error type of your own
sources:
  - title: The Rust Programming Language, Where the ? Operator Can Be Used
    url: https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html#where-the--operator-can-be-used
  - title: The standard library, std::error::Error
    url: https://doc.rust-lang.org/std/error/trait.Error.html
  - title: The standard library, Box
    url: https://doc.rust-lang.org/std/boxed/struct.Box.html
  - title: Rust API Guidelines, Error types are meaningful and well-behaved
    url: https://rust-lang.github.io/api-guidelines/interoperability.html#c-good-err
resources:
  - title: Rust By Example, Boxing errors
    url: https://doc.rust-lang.org/rust-by-example/error/multiple_error_types/boxing_errors.html
    kind: guide
    note: "A `Result` alias with a boxed error, and the conversions into the box with `.into()` and `From::from`, with RBE's one-line summary of what boxing costs."
  - title: The standard library, Error::downcast_ref
    url: https://doc.rust-lang.org/std/error/trait.Error.html#method.downcast_ref
    kind: reference
    note: "`is`, `downcast_ref` and `downcast_mut` on `dyn Error`, and the same three on `dyn Error + Send` and `dyn Error + Send + Sync`, which forward to them."
  - title: The Rust Programming Language, Using Trait Objects to Abstract over Shared Behavior
    url: https://doc.rust-lang.org/book/ch18-02-trait-objects.html
    kind: guide
    note: "The chapter the Book points to for `dyn`: a trait object, a value of some type that implements a trait, whose methods are looked up when the program runs."
---

## Any error, one type

`ConfigError`, in the last lesson, was an error type with a variant for each way `load_port` can fail. A caller that only reports the error, and never handles one case differently from another, can do with less. The Book: "For now, you can read Box<dyn Error> to mean “any kind of error.”" A new package, `boxed`, with three settings files:

```console runnable
$ cargo new boxed
    Creating binary (application) `boxed` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ printf "name = demo\nport = 8080\n" > good.conf; printf "name = demo\nport = eighty\n" > badport.conf; printf "name = demo\n" > noport.conf; head *.conf
==> badport.conf <==
name = demo
port = eighty

==> good.conf <==
name = demo
port = 8080

==> noport.conf <==
name = demo
```

`load_port` returns `Box<dyn Error>`, with no error type of its own:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fs;

fn load_port(path: &str) -> Result<u16, Box<dyn Error>> {
    let text = fs::read_to_string(path)?;
    for line in text.lines() {
        if let Some(value) = line.strip_prefix("port =") {
            let port: u16 = value.trim().parse()?;
            return Ok(port);
        }
    }
    Err("no port set".into())
}

fn main() {
    for path in ["good.conf", "missing.conf", "badport.conf", "noport.conf"] {
        match load_port(path) {
            Ok(port) => println!("{path}: port {port}"),
            Err(e) => println!("{path}: {e}"),
        }
    }
}
$ cargo run -q
good.conf: port 8080
missing.conf: No such file or directory (os error 2)
badport.conf: invalid digit found in string
noport.conf: no port set
```

- `fs::read_to_string(path)?` gets an `io::Error`, and `parse()?` a `ParseIntError`. `?` calls `From::from` on each, as in lesson 3, and the standard library has the impl that turns them into a `Box<dyn Error>`: `impl<'a, E> From<E> for Box<dyn Error + 'a> where E: Error + 'a`, which "Converts a type of Error into a box of dyn Error." It covers every type that implements `Error`, so a function can `?` errors of as many types as it likes.
- `let port: u16` names the type for `parse` to parse into.
- `Err("no port set".into())` makes an error from a message: there is an impl for `&str` too, which "Converts a str into a box of dyn Error.", and one for `String`. The message is the error's `Display`.
- `dyn Error` is a **trait object**: a value of some type that implements `Error`, a type known only when the program runs. Values of different types have different sizes, so the value lives on the heap, behind a `Box`, a pointer that owns it. [[smart-pointers]] covers `Box`, and [[trait-objects-and-advanced-traits]] covers `dyn`.
- `println!("{path}: {e}")` prints each error's own `Display`: the `io::Error`'s, the `ParseIntError`'s, and the message.

## A main that returns it

The Book's `main` returns `Result<(), Box<dyn Error>>`: "by specifying Box<dyn Error>, this signature will continue to be correct even if more code that returns other errors is added to the body of main." Here it reads the path from the command line:

```console runnable
$ cat src/main.rs
use std::env;
use std::error::Error;
use std::fs;

…

fn main() -> Result<(), Box<dyn Error>> {
    let path = env::args().nth(1).ok_or("usage: boxed FILE")?;
    let port = load_port(&path)?;
    println!("port {port}");
    Ok(())
}
$ cargo run -q -- good.conf
port 8080
$ cargo run -q -- noport.conf
Error: "no port set"
$ cargo run -q -- missing.conf
Error: Os { code: 2, kind: NotFound, message: "No such file or directory" }
$ cargo run -q
Error: "usage: boxed FILE"
```

- `ok_or("usage: boxed FILE")?` turns the missing argument into an `Err` with a message, which the `?` boxes.
- The error comes out with `Debug`, as in lessons 3 and 4: a message as a quoted string, and the `io::Error` as its structure.

## What the box hides

`load_port`'s callers see a `Box<dyn Error>`, and nothing about what is inside. A missing file could use the default port, if the caller could ask the error its kind:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fs;
use std::io;

…

fn main() {
    for path in ["good.conf", "missing.conf", "badport.conf", "noport.conf"] {
        match load_port(path) {
            Ok(port) => println!("{path}: port {port}"),
            Err(e) if e.kind() == io::ErrorKind::NotFound => println!("{path}: port 8080"),
            Err(e) => println!("{path}: {e}"),
        }
    }
}
$ cargo build -q
error[E0599]: no method named `kind` found for struct `Box<dyn std::error::Error>` in the current scope
  --> src/main.rs:20:25
   |
20 |             Err(e) if e.kind() == io::ErrorKind::NotFound => println!("{path}: port 8080"),
   |                         ^^^^ method not found in `Box<dyn std::error::Error>`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `boxed` (bin "boxed") due to 1 previous error
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html), "no method named `kind` found for struct `Box<dyn std::error::Error>`". `kind` is a method of `io::Error`. All the compiler knows about the value in the box is that it implements `Error`, so the methods it allows are `Error`'s, `Display`'s and `Debug`'s: `e.to_string()`, `e.source()`, `{e:?}`.
- Rust By Example: "The drawback is that the underlying error type is only known at runtime and not statically determined."

## Downcasting

To get the error back out of the box, a caller names the type it hopes is inside, and the program checks it when it runs. `dyn Error` has three methods for it. The std docs:

- `is::<T>()`: "Returns true if the inner type is the same as T."
- `downcast_ref::<T>()`: "Returns some reference to the inner value if it is of type T, or None if it isn’t."
- `downcast_mut::<T>()`, the same with a mutable reference.

`port_or_default` uses 8080 when the file isn't there:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fs;
use std::io;
use std::num::ParseIntError;

…

fn port_or_default(path: &str) -> Result<u16, Box<dyn Error>> {
    match load_port(path) {
        Err(e) => match e.downcast_ref::<io::Error>() {
            Some(io_error) if io_error.kind() == io::ErrorKind::NotFound => Ok(8080),
            _ => Err(e),
        },
        result => result,
    }
}

fn main() {
    for path in ["good.conf", "missing.conf", "badport.conf", "noport.conf"] {
        match port_or_default(path) {
            Ok(port) => println!("{path}: port {port}"),
            Err(e) if e.is::<ParseIntError>() => println!("{path}: the port is not a number"),
            Err(e) => println!("{path}: {e}"),
        }
    }
}
$ cargo run -q
good.conf: port 8080
missing.conf: port 8080
badport.conf: the port is not a number
noport.conf: no port set
```

- `e.downcast_ref::<io::Error>()` is `Some(&io::Error)` when the box holds an `io::Error`, and `None` for any other error. The guard checks its kind, so `missing.conf` gets port 8080.
- `_ => Err(e)` passes every other error on as it was: a folder that can't be read, a bad port, no port. The reference from `downcast_ref` isn't used past the guard, so `e` can move into the `Err`.
- In `main`, `e.is::<ParseIntError>()` asks the type without taking a reference, and gives `badport.conf` a message of its own.
- `::<io::Error>` is the turbofish, as in `parse::<u8>()`: it names the type to look for.
- The type is checked when the program runs, never when it compiles. If `load_port` started wrapping its `io::Error` in an error type of its own, `downcast_ref::<io::Error>()` would return `None`, and a missing file would be an error again, with no word from the compiler. A `match` on lesson 4's `ConfigError` would fail to compile instead.

`downcast::<T>()`, on the box itself, takes the error out by value. It "Attempts to downcast the box to a concrete type.", and returns a `Result<Box<T>, Box<dyn Error>>`: `Ok` with the error in a box of its own type, or `Err` with the box back, for another type:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fs;
use std::io;

…

fn main() {
    for path in ["missing.conf", "badport.conf"] {
        let e = load_port(path).unwrap_err();
        match e.downcast::<io::Error>() {
            Ok(io_error) => println!("{path}: an io::Error of kind {:?}", io_error.kind()),
            Err(e) => println!("{path}: not an io::Error: {e}"),
        }
    }
}
$ cargo run -q
missing.conf: an io::Error of kind NotFound
badport.conf: not an io::Error: invalid digit found in string
```

- `unwrap_err()` is `unwrap` for the error: it returns the error in an `Err`, and panics on an `Ok`.

A message can't come back out of the box:

```console runnable
$ cat src/main.rs
use std::error::Error;

fn main() {
    let e: Box<dyn Error> = "no port set".into();
    println!("{:?}", e.downcast_ref::<String>());
}
$ cargo build -q
error[E0277]: the trait bound `String: std::error::Error` is not satisfied
   --> src/main.rs:5:39
    |
  5 |     println!("{:?}", e.downcast_ref::<String>());
    |                        ------------   ^^^^^^ the trait `std::error::Error` is not implemented for `String`
    |                        |
    |                        required by a bound introduced by this call
    |
note: required by a bound in `<(dyn std::error::Error + 'static)>::downcast_ref`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/error.rs:294:28
    |
294 |     pub fn downcast_ref<T: Error + 'static>(&self) -> Option<&T> {
    |                            ^^^^^ required by this bound in `<dyn Error>::downcast_ref`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `boxed` (bin "boxed") due to 1 previous error
```

- `downcast_ref` takes only a type that implements `Error`, and `String` isn't an error type. The box holds a type that std keeps private, which wraps the string. A caller that has to tell one error from another needs a type for each, as in lesson 4.

## Send and Sync

`thread::spawn` runs a closure on a thread of its own, and `join` waits for it to finish and returns what the closure returned, in an `Ok`, or an `Err` if the thread panicked. [[concurrency]] covers threads. Here a thread loads the port:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fs;
use std::thread;

…

fn main() {
    let handle = thread::spawn(|| load_port("good.conf"));
    match handle.join().unwrap() {
        Ok(port) => println!("port {port}"),
        Err(e) => println!("error: {e}"),
    }
}
$ cargo build -q
error[E0277]: `dyn std::error::Error` cannot be sent between threads safely
   --> src/main.rs:17:18
    |
 17 |     let handle = thread::spawn(|| load_port("good.conf"));
    |                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `dyn std::error::Error` cannot be sent between threads safely
    |
    = help: the trait `Send` is not implemented for `dyn std::error::Error`
    = note: required for `std::ptr::Unique<dyn std::error::Error>` to implement `Send`
note: required because it appears within the type `Box<dyn std::error::Error>`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/boxed.rs:236:12
    |
236 | pub struct Box<
    |            ^^^
note: required because it appears within the type `Result<u16, Box<dyn std::error::Error>>`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/result.rs:558:10
    |
558 | pub enum Result<T, E> {
    |          ^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:129:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
129 |     T: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `boxed` (bin "boxed") due to 1 previous error
```

- E0277, "`dyn std::error::Error` cannot be sent between threads safely". What a thread returns is handed to another thread, so it must be `Send`: safe to move to another thread. `dyn Error` promises only that the value implements `Error`, so the compiler can't assume it is `Send`.
- The notes walk out from the `dyn Error` to the `Box` around it, to the `Result` around that, and to the bound on `spawn` it breaks: `T: Send + 'static`.

The help line names `Send`, but a box that is only `Send` breaks every conversion in `load_port`. The errors are long, so this build uses `--message-format short`, which prints each error on one line, without the notes:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fs;
use std::thread;

fn load_port(path: &str) -> Result<u16, Box<dyn Error + Send>> {
    let text = fs::read_to_string(path)?;
    for line in text.lines() {
        if let Some(value) = line.strip_prefix("port =") {
            let port: u16 = value.trim().parse()?;
            return Ok(port);
        }
    }
    Err("no port set".into())
}

…
$ cargo build -q --message-format short
src/main.rs:6:40: error[E0277]: `?` couldn't convert the error to `Box<dyn std::error::Error + Send>`: the trait `From<std::io::Error>` is not implemented for `Box<dyn std::error::Error + Send>`
src/main.rs:9:42: error[E0271]: type mismatch resolving `<u16 as FromStr>::Err == Box<dyn Error + Send>`: expected `Box<dyn Error + Send>`, found `ParseIntError`
src/main.rs:13:23: error[E0277]: the trait bound `Box<dyn std::error::Error + Send>: From<&str>` is not satisfied: the trait `From<&str>` is not implemented for `Box<dyn std::error::Error + Send>`
error: could not compile `boxed` (bin "boxed") due to 3 previous errors
```

- The `?` on the `io::Error`: "the trait `From<std::io::Error>` is not implemented for `Box<dyn std::error::Error + Send>`". std's conversions are for `Box<dyn Error>` and `Box<dyn Error + Send + Sync>`, not for a box that is only `Send`.
- The `parse()?` fails for the same reason, though its E0271 puts it another way, and so does the `.into()` on the message.

`Box<dyn Error + Send + Sync>` holds only errors that are also `Send`, and `Sync`, safe to share between threads by reference:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fs;
use std::thread;

fn load_port(path: &str) -> Result<u16, Box<dyn Error + Send + Sync>> {
    …
}

fn main() {
    let mut handles = Vec::new();
    for path in ["good.conf", "missing.conf", "badport.conf", "noport.conf"] {
        handles.push((path, thread::spawn(move || load_port(path))));
    }
    for (path, handle) in handles {
        match handle.join().unwrap() {
            Ok(port) => println!("{path}: port {port}"),
            Err(e) => println!("{path}: {e}"),
        }
    }
}
$ cargo run -q
good.conf: port 8080
missing.conf: No such file or directory (os error 2)
badport.conf: invalid digit found in string
noport.conf: no port set
```

- Only the return type changed. `io::Error`, `ParseIntError` and messages are `Send` and `Sync`, and std has the same conversions for this box, which "Converts a type of Error + Send + Sync into a box of dyn Error + Send + Sync.", so the `?`s and the `.into()` work as they did.
- `move` makes each closure take `path` with it to its thread. `handles` holds each path with its thread's handle, and the second loop joins them in order.
- The API guidelines: "error types should implement the Send and Sync traits. An error that is not Send cannot be returned by a thread run with thread::spawn. An error that is not Sync cannot be passed across threads using an Arc." For boxed errors: "Typically Error + Send + Sync + 'static will be the most useful for callers. The addition of 'static allows the trait object to be used with Error::downcast_ref." In a `Box`, a `dyn` type is `'static` unless it says otherwise, so `Box<dyn Error + Send + Sync>` is all four.

## When to hide the type

A boxed error and an error type of your own trade the same things in opposite directions.

- A box is quick: any error converts, `?` works on all of them, and a new kind of failure needs no new variant. It suits code whose callers only report the error: `main`, examples, tests, scripts, the top of an application.
- It hides the type. A caller can't `match` on it, and a downcast is a guess the compiler can't check. A library whose callers handle some errors and pass the rest on should give them an error type to `match` on, as lesson 4 did.
- Make the box `Send + Sync`, unless there's a reason not to: errors in a program with threads, or in async code ([[async-fundamentals]]), cross threads.

Lesson 6 has a crate for each side: `anyhow`, a boxed error for applications that is `Send + Sync` and carries context, and `thiserror`, which writes lesson 4's `Display`, `Error` and `From` impls for a library.

## Check yourself

```quiz
id: box-conversion
question: "`load_port` returns `Result<u16, Box<dyn Error>>`, and has `fs::read_to_string(path)?` in it. What makes that `?` compile?"
options:
  - text: "std's `From` impl that boxes a value of any type that implements `Error`"
    correct: true
  - text: "A `From<io::Error>` impl the program has to write"
    why: "std's impl covers every type that implements `Error`, `io::Error` included."
  - text: "Nothing: `?` passes a boxed error on without converting it"
    why: "The `io::Error` isn't boxed yet. `?` calls `From::from`, and the impl boxes it."
explain: "`impl<'a, E> From<E> for Box<dyn Error + 'a> where E: Error + 'a`: one impl for every error type."
```

```quiz
id: message-into-box
question: "What does `Err(\"no port set\".into())` return from a function whose return type is `Result<u16, Box<dyn Error>>`?"
options:
  - text: "An `Err` with a boxed error whose message is `no port set`"
    correct: true
  - text: "An `Err` with the `&str` in it"
    why: "The function's error type is `Box<dyn Error>`, so `into` converts the `&str` into one."
  - text: "Nothing: it doesn't compile, since a string isn't an error"
    why: "std has impls that turn a `&str` or a `String` into a `Box<dyn Error>`."
explain: "The string becomes the error's `Display`. Debug prints it quoted, as `main` showed."
```

```quiz
id: boxed-methods
question: "`e` is a `Box<dyn Error>` that holds an `io::Error`. Which of these compiles?"
options:
  - text: "`e.to_string()`"
    correct: true
  - text: "`e.kind()`"
    why: "`kind` is a method of `io::Error`. The compiler only knows the box holds some `Error`: E0599."
  - text: "`match *e { io::Error { .. } => … }`"
    why: "A pattern can't name a type the value might have; a downcast checks it when the program runs."
explain: "Through a `Box<dyn Error>`, only the methods of `Error`, `Display` and `Debug` are there to call."
```

```quiz
id: downcast-miss
question: "`e` is a `Box<dyn Error>` that holds a `ParseIntError`. What is `e.downcast_ref::<io::Error>()`?"
options:
  - text: "`None`"
    correct: true
  - text: "A panic, since the error isn't an `io::Error`"
    why: "`downcast_ref` returns an `Option`, so a caller can try another type."
  - text: "A compile error, since the types don't match"
    why: "The compiler doesn't know what the box holds; the check happens when the program runs."
explain: "`Some(&T)` when the box holds a `T`, and `None` for any other type."
```

```quiz
id: downcast-unchecked
question: "A caller uses 8080 when `load_port`'s error downcasts to an `io::Error` of kind `NotFound`. `load_port` changes to wrap its `io::Error` in an error type of its own. What happens to the caller?"
options:
  - text: "It still compiles, but a missing file is now an error: the downcast returns `None`"
    correct: true
  - text: "It fails to compile, pointing at the downcast"
    why: "A downcast is checked when the program runs. Any `T: Error` compiles."
  - text: "The downcast finds the `io::Error` inside the new error"
    why: "`downcast_ref` checks the type in the box, not the errors under it."
explain: "With a boxed error, a change in what a function returns shows up as a different branch taken when the program runs, not as an error from the compiler."
```

```quiz
id: send-for-threads
question: "Why does `thread::spawn(|| load_port(\"good.conf\"))` fail with E0277 when `load_port` returns `Result<u16, Box<dyn Error>>`?"
options:
  - text: "What a thread returns must be `Send`, and nothing says the error in the box is"
    correct: true
  - text: "A `Box` can't be moved to another thread"
    why: "A `Box<T>` is `Send` whenever `T` is. The trouble is the `dyn Error` inside it."
  - text: "The closure needs `move`"
    why: "It borrows nothing. The notes point at the bound `T: Send + 'static` on `spawn`'s return value."
explain: "`Box<dyn Error + Send + Sync>` holds only errors that can cross threads, and is `Send` itself."
```

```quiz
id: box-or-enum
question: "Which of these suits `Box<dyn Error>` best?"
options:
  - text: "The `main` of a command-line tool, which prints the error and exits"
    correct: true
  - text: "A library function whose callers retry on a timeout and give up on bad input"
    why: "Those callers have to tell the errors apart. An error type lets them `match`, and the compiler checks every case."
  - text: "A function whose callers use a default for one of its errors"
    why: "Possible with a downcast, but unchecked. An enum variant to `match` on is the safer choice."
explain: "Box an error when the callers only report it; give it a type when they handle it."
```

```command
id: short-messages
question: Build the package in the current folder, with rustc's short message format, which prints each error on one line.
accept: [cargo build --message-format short, cargo build --message-format=short]
pattern: '^cargo build --message-format[ =]short$'
placeholder: cargo build …
```

## Practice

```task
id: box-the-errors
title: Box the errors
goal: |
  `~/lab/crates/averages` is a library whose `average(path)` returns the average of the numbers in a file, one to a line. It unwraps every error, and divides by zero for a file with no numbers. Make it return `Result<f64, Box<dyn Error>>`:

  - the error of a file that can't be read, and of a line that isn't a number, as they are, with `?`
  - an error with the message `no numbers in {path}` for a file with no numbers, such as an empty one
hints:
  - "`use std::error::Error;`, then `pub fn average(path: &str) -> Result<f64, Box<dyn Error>>`, and `Ok(…)` around the value at the end."
  - "`?` in place of each `unwrap()` boxes the `io::Error` and the `ParseFloatError` as they are, which the tests downcast."
  - "Before dividing: `if count == 0 { return Err(format!(\"no numbers in {path}\").into()); }`."
folder: /home/learner/lab/crates/averages
setup: |
  @include shared/box-dyn-error.sh
checks:
  - name: average passes the tests
    run: |
      sy-test /home/learner/lab/crates/averages <<'RS'
      use averages::average;
      use std::io;
      use std::num::ParseFloatError;

      fn file(name: &str, text: &str) -> String {
          let path = std::env::temp_dir().join(format!("averages-{name}"));
          std::fs::write(&path, text).unwrap();
          path.to_str().unwrap().to_string()
      }

      #[test]
      fn the_average() {
          assert_eq!(average(&file("good.txt", "2\n4\n\n9\n")).unwrap(), 5.0);
      }

      #[test]
      fn a_missing_file_is_an_io_error() {
          let e = average("/nonexistent/numbers.txt").unwrap_err();
          let io_error = e.downcast_ref::<io::Error>().expect("a missing file should give the io::Error");
          assert_eq!(io_error.kind(), io::ErrorKind::NotFound);
      }

      #[test]
      fn a_bad_number_is_a_parse_error() {
          let e = average(&file("bad.txt", "2\nfour\n")).unwrap_err();
          assert!(e.is::<ParseFloatError>(), "a bad number should give the ParseFloatError, not: {e}");
      }

      #[test]
      fn no_numbers() {
          let path = file("blank.txt", "\n\n");
          assert_eq!(average(&path).unwrap_err().to_string(), format!("no numbers in {path}"));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/averages
    expect: ok
solution: |
  cd /home/learner/lab/crates/averages
  cat > src/lib.rs <<'RS'
  use std::error::Error;
  use std::fs;

  /// The average of the numbers in the file at `path`, one to a line. Blank lines don't count.
  ///
  /// # Errors
  ///
  /// The file can't be read, a line isn't a number, or the file has no numbers: `no numbers in
  /// {path}`.
  pub fn average(path: &str) -> Result<f64, Box<dyn Error>> {
      let text = fs::read_to_string(path)?;
      let mut sum = 0.0;
      let mut count = 0;
      for line in text.lines() {
          if line.trim().is_empty() {
              continue;
          }
          let n: f64 = line.trim().parse()?;
          sum += n;
          count += 1;
      }
      if count == 0 {
          return Err(format!("no numbers in {path}").into());
      }
      Ok(sum / f64::from(count))
  }
  RS
  cargo build
```

```task
id: fall-back-on-a-missing-file
title: Fall back on a missing file
goal: |
  `~/lab/crates/defaults` has `load_port(path)`, which returns the port in a settings file as a `Box<dyn Error>`, and `port_or_default(path)`, which should use port 8080 when there is no such file. It returns `load_port`'s result as it is. Make `port_or_default` return `Ok(8080)` when the error is an `io::Error` of kind `NotFound`, and every other error as it is, an `io::Error` of another kind included.
hints:
  - "`e.downcast_ref::<io::Error>()` is `Some(&io::Error)` when the box holds one, and `io_error.kind() == io::ErrorKind::NotFound` checks the kind. `use std::io;` first."
  - "A `match load_port(path)` with an arm for `Err(e)` and a catch-all `result => result` for the rest."
  - "Inside the `Err(e)` arm, `match e.downcast_ref::<io::Error>()` with a guard on the `Some` arm, and `_ => Err(e)`."
folder: /home/learner/lab/crates/defaults
setup: |
  @include shared/box-dyn-error.sh
checks:
  - name: port_or_default passes the tests
    run: |
      sy-test /home/learner/lab/crates/defaults <<'RS'
      use defaults::port_or_default;
      use std::io;
      use std::num::ParseIntError;

      fn file(name: &str, text: &str) -> String {
          let path = std::env::temp_dir().join(format!("defaults-{name}"));
          std::fs::write(&path, text).unwrap();
          path.to_str().unwrap().to_string()
      }

      #[test]
      fn a_port() {
          assert_eq!(port_or_default(&file("good.conf", "name = demo\nport = 9000\n")).unwrap(), 9000);
      }

      #[test]
      fn a_missing_file_gives_8080() {
          assert_eq!(port_or_default("/nonexistent/app.conf").unwrap(), 8080);
      }

      #[test]
      fn a_bad_port_is_still_an_error() {
          let e = port_or_default(&file("bad.conf", "port = eighty\n")).unwrap_err();
          assert!(e.is::<ParseIntError>(), "a bad port should give the ParseIntError, not: {e}");
      }

      #[test]
      fn no_port_is_still_an_error() {
          let e = port_or_default(&file("none.conf", "name = demo\n")).unwrap_err();
          assert_eq!(e.to_string(), "no port set");
      }

      #[test]
      fn a_folder_is_still_an_error() {
          let folder = std::env::temp_dir();
          let e = port_or_default(folder.to_str().unwrap()).unwrap_err();
          let io_error = e.downcast_ref::<io::Error>().expect("reading a folder should give an io::Error");
          assert_ne!(io_error.kind(), io::ErrorKind::NotFound);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/defaults
    expect: ok
solution: |
  cd /home/learner/lab/crates/defaults
  cat > src/lib.rs <<'RS'
  use std::error::Error;
  use std::fs;
  use std::io;

  /// The port in the settings file at `path`, from its line `port = N`.
  ///
  /// # Errors
  ///
  /// The file can't be read, the port isn't a number from 0 to 65535, or the file sets no port.
  pub fn load_port(path: &str) -> Result<u16, Box<dyn Error>> {
      let text = fs::read_to_string(path)?;
      for line in text.lines() {
          if let Some(value) = line.strip_prefix("port =") {
              let port: u16 = value.trim().parse()?;
              return Ok(port);
          }
      }
      Err("no port set".into())
  }

  /// The port in the settings file at `path`, or 8080 when there is no such file.
  ///
  /// # Errors
  ///
  /// Every error of `load_port` but a missing file.
  pub fn port_or_default(path: &str) -> Result<u16, Box<dyn Error>> {
      match load_port(path) {
          Err(e) => match e.downcast_ref::<io::Error>() {
              Some(io_error) if io_error.kind() == io::ErrorKind::NotFound => Ok(8080),
              _ => Err(e),
          },
          result => result,
      }
  }
  RS
  cargo build
```

```task
id: send-the-errors
title: Send the errors
goal: |
  `~/lab/crates/workers` is a library whose `count_all(paths)` counts the lines in each file on a thread of its own. It doesn't compile: each thread returns `count_lines`'s `Result`, and its `Box<dyn Error>` can't be sent between threads. Make both functions return `Box<dyn Error + Send + Sync>`, the boxed error the API guidelines recommend, so that the errors come back from the threads as they are.
hints:
  - "Build it first, and read the E0277: the help line names the trait that `dyn std::error::Error` doesn't implement."
  - "`Box<dyn Error + Send + Sync>` in both return types. The `?`s work as they are: std converts every error that is `Send` and `Sync` into this box too."
  - "Turning the errors into strings would compile, but a caller could no longer downcast them, and the tests do."
folder: /home/learner/lab/crates/workers
setup: |
  @include shared/box-dyn-error.sh
checks:
  - name: count_all passes the tests
    run: |
      sy-test /home/learner/lab/crates/workers <<'RS'
      use std::io;
      use workers::count_all;

      fn file(name: &str, text: &str) -> String {
          let path = std::env::temp_dir().join(format!("workers-{name}"));
          std::fs::write(&path, text).unwrap();
          path.to_str().unwrap().to_string()
      }

      fn send_and_sync<T: Send + Sync>(_: &T) {}

      #[test]
      fn counts_each_file() {
          let paths = [file("a.txt", "one\ntwo\n"), file("b.txt", "one\ntwo\nthree\n")];
          assert_eq!(count_all(&paths).unwrap(), vec![2, 3]);
      }

      #[test]
      fn a_missing_file_is_an_io_error() {
          let paths = [file("c.txt", "one\n"), "/nonexistent/d.txt".to_string()];
          let e = count_all(&paths).unwrap_err();
          let io_error = e.downcast_ref::<io::Error>().expect("a missing file should give the io::Error");
          assert_eq!(io_error.kind(), io::ErrorKind::NotFound);
      }

      #[test]
      fn the_error_is_send_and_sync() {
          let e = count_all(&["/nonexistent/e.txt".to_string()]).unwrap_err();
          send_and_sync(&e);
          let message = std::thread::spawn(move || e.to_string()).join().unwrap();
          assert_eq!(message, "No such file or directory (os error 2)");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/workers
    expect: ok
solution: |
  cd /home/learner/lab/crates/workers
  cat > src/lib.rs <<'RS'
  use std::error::Error;
  use std::fs;
  use std::thread;

  /// The number of lines in the file at `path`.
  fn count_lines(path: &str) -> Result<usize, Box<dyn Error + Send + Sync>> {
      let text = fs::read_to_string(path)?;
      Ok(text.lines().count())
  }

  /// The number of lines in each file, in the order of `paths`, each file counted on a thread of
  /// its own.
  ///
  /// # Errors
  ///
  /// The error of the first file, in the order of `paths`, that can't be read.
  pub fn count_all(paths: &[String]) -> Result<Vec<usize>, Box<dyn Error + Send + Sync>> {
      let mut handles = Vec::new();
      for path in paths {
          let path = path.clone();
          handles.push(thread::spawn(move || count_lines(&path)));
      }
      let mut counts = Vec::new();
      for handle in handles {
          counts.push(handle.join().expect("a counting thread panicked")?);
      }
      Ok(counts)
  }
  RS
  cargo build
```
