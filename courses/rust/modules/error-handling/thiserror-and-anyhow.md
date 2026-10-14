---
id: thiserror-and-anyhow
title: "thiserror and anyhow"
summary: "Two crates do most of the work of lessons 4 and 5. thiserror derives an error type's `Display`, `Error` and `From` impls from attributes, for a library's errors. anyhow is one boxed error type for an application, which carries context: a message for each step that failed, printed as a chain. This lesson moves the settings loader to thiserror and gives its `main` anyhow, prints an `anyhow::Error` three ways and with a backtrace, returns early with `bail!` and `ensure!`, gets the library's error back out from under the context, and walks the chain of causes."
minutes: 40
objectives:
  - Derive `Display` and `Error` for an error enum with thiserror's `#[error]` messages and `source` fields
  - Generate a `From` impl with `#[from]`, and know what a variant with it can hold
  - Return `anyhow::Result` from application code, and add context to its errors with `context` and `with_context`
  - Print an `anyhow::Error` with `{}`, `{:#}` and `{:?}`, and return early with `bail!` and `ensure!`
  - Get a library's error back out of an `anyhow::Error` with `downcast_ref`, and walk its causes with `chain`
  - Choose thiserror for a library's errors and anyhow for an application's
sources:
  - title: thiserror, the crate documentation
    url: https://docs.rs/thiserror/2.0.21/thiserror/
  - title: thiserror, Comparison to anyhow
    url: https://github.com/dtolnay/thiserror#comparison-to-anyhow
  - title: anyhow, the crate documentation
    url: https://docs.rs/anyhow/1.0.104/anyhow/
  - title: anyhow, Error
    url: https://docs.rs/anyhow/1.0.104/anyhow/struct.Error.html
  - title: anyhow, Context
    url: https://docs.rs/anyhow/1.0.104/anyhow/trait.Context.html
  - title: anyhow, bail
    url: https://docs.rs/anyhow/1.0.104/anyhow/macro.bail.html
  - title: anyhow, ensure
    url: https://docs.rs/anyhow/1.0.104/anyhow/macro.ensure.html
resources:
  - title: anyhow, Chain
    url: https://docs.rs/anyhow/1.0.104/anyhow/struct.Chain.html
    kind: reference
    note: "The iterator that `chain()` returns, with an example that walks the causes for the first `io::Error` and returns its kind."
  - title: anyhow's README
    url: https://github.com/dtolnay/anyhow
    kind: guide
    note: "The crate on one page: `?` and context, downcasting, backtraces, `anyhow!` and `bail!` for one-off messages, and using it without std."
  - title: The standard library, std::backtrace, Environment Variables
    url: https://doc.rust-lang.org/std/backtrace/index.html#environment-variables
    kind: reference
    note: "How `RUST_LIB_BACKTRACE` and `RUST_BACKTRACE` decide whether a backtrace is captured, and why capturing is off unless one of them asks: it can be expensive."
---

## Two crates

Lesson 4 wrote `ConfigError`'s `Display`, `Error` and `From` impls by hand, and lesson 5 boxed every error into one type instead. Two crates on crates.io do each with less code, one for each side:

- **thiserror** writes lesson 4's impls from attributes on the error type. It is for a library, whose callers `match` on its errors.
- **anyhow** is a boxed error like lesson 5's, made for applications: it is `Send` and `Sync`, prints its chain of causes, and carries context, a message for each step that failed.

A new package, `server`, gets four settings files and thiserror. `cargo add`, from [[getting-started]], adds the newest version to `Cargo.toml`:

```console runnable
$ cargo new server
    Creating binary (application) `server` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ printf "name = demo\nport = 8080\n" > good.conf; printf "name = demo\nport = eighty\n" > badport.conf; printf "name = demo\n" > noport.conf; printf "port = 80\n" > low.conf; ls *.conf
badport.conf
good.conf
low.conf
noport.conf
$ cargo add thiserror
    Updating crates.io index
      Adding thiserror v2.0.21 to dependencies
             Features:
             + std
    Updating crates.io index
     Locking 6 packages to highest Rust 1.99.0 compatible versions
```

- `Adding thiserror v2.0.21`: the version `cargo add` found, written to `Cargo.toml` as `thiserror = "2.0.21"`. `+ std` is its one feature, on.
- `Locking 6 packages`: thiserror, `thiserror-impl`, which holds the derive, and the four crates the derive is built with, written to `Cargo.lock`. A derive like this one is a procedural macro, code that runs in the compiler and writes code, which [[procedural-macros]] covers.

## thiserror: derive the impls

`ConfigError` and `load_port` are lesson 4's, with the impls replaced by attributes. `lib.rs` has them, and `main.rs` calls them:

```console runnable
$ cat src/lib.rs
use std::fs;
use std::io;
use std::num::ParseIntError;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum ConfigError {
    #[error("could not read {path}")]
    Read { path: String, source: io::Error },
    #[error("{path}, line {line}: bad port")]
    BadPort {
        path: String,
        line: usize,
        source: ParseIntError,
    },
    #[error("{path} sets no port")]
    NoPort { path: String },
}

pub fn load_port(path: &str) -> Result<u16, ConfigError> {
    let text = fs::read_to_string(path).map_err(|source| ConfigError::Read {
        path: path.to_string(),
        source,
    })?;
    for (i, line) in text.lines().enumerate() {
        if let Some(value) = line.strip_prefix("port =") {
            return value.trim().parse().map_err(|source| ConfigError::BadPort {
                path: path.to_string(),
                line: i + 1,
                source,
            });
        }
    }
    Err(ConfigError::NoPort {
        path: path.to_string(),
    })
}
$ cat src/main.rs
use server::load_port;
use std::error::Error;

fn report(e: &dyn Error) {
    println!("error: {e}");
    let mut source = e.source();
    while let Some(cause) = source {
        println!("  caused by: {cause}");
        source = cause.source();
    }
}

fn main() {
    for path in ["good.conf", "missing.conf", "badport.conf", "noport.conf"] {
        match load_port(path) {
            Ok(port) => println!("{path}: port {port}"),
            Err(e) => report(&e),
        }
    }
}
$ cargo run -q
good.conf: port 8080
error: could not read missing.conf
  caused by: No such file or directory (os error 2)
error: badport.conf, line 2: bad port
  caused by: invalid digit found in string
error: noport.conf sets no port
```

- `use thiserror::Error;` brings in the derive, which has the trait's name. `#[derive(Debug, Error)]` derives `Debug` as before, and `Error` with thiserror.
- `#[error("…")]` on each variant is its `Display` message. The docs: "A Display impl is generated for your error if you provide #[error("...")] messages on the struct or each variant of your enum". A field's name in braces is the field, `#[error("{var}")] ⟶ write!("{}", self.var)`, and `{0}` is the first field of a tuple variant. `{var:?}` and `{0:?}` print it with `Debug`.
- `source` comes from the field's name: "The Error trait’s source() method is implemented to return whichever field has a #[source] attribute or is named source, if any." `Read` and `BadPort` return their `io::Error` and `ParseIntError`, and `NoPort` returns `None`.
- `report` and the loop in `main` are lesson 4's, and so is the output: each message, and its sources under it.
- What the derive writes is ordinary code: "Thiserror deliberately does not appear in your public API. You get the same thing as if you had written an implementation of std::error::Error by hand, and switching from handwritten impls to thiserror or vice versa is not a breaking change." A caller of `load_port` can't tell the difference, and doesn't need thiserror to use the error.

## #[from]

`StartError` wraps a `ConfigError`, as in lesson 4, and `#[from]` replaces the `From` impl:

```console runnable
$ cat src/lib.rs
use std::fs;
use std::io;
use std::num::ParseIntError;
use thiserror::Error;

…

#[derive(Debug, Error)]
pub enum StartError {
    #[error("could not load the settings")]
    Config(#[from] ConfigError),
    #[error("port {0} is reserved for the system")]
    Reserved(u16),
}

pub fn start(path: &str) -> Result<u16, StartError> {
    let port = match load_port(path) {
        Err(ConfigError::NoPort { .. }) => 8080,
        result => result?,
    };
    if port < 1024 {
        return Err(StartError::Reserved(port));
    }
    Ok(port)
}
$ cat src/main.rs
use server::start;
use std::error::Error;

…

fn main() {
    for path in [
        "good.conf",
        "missing.conf",
        "badport.conf",
        "noport.conf",
        "low.conf",
    ] {
        match start(path) {
            Ok(port) => println!("{path}: listening on {port}"),
            Err(e) => report(&e),
        }
    }
}
$ cargo run -q
good.conf: listening on 8080
error: could not load the settings
  caused by: could not read missing.conf
  caused by: No such file or directory (os error 2)
error: could not load the settings
  caused by: badport.conf, line 2: bad port
  caused by: invalid digit found in string
noport.conf: listening on 8080
error: port 80 is reserved for the system
```

- `…` stands for `ConfigError` and `load_port` in `lib.rs`, and `report` in `main.rs`, as above.
- "A From impl is generated for each variant that contains a #[from] attribute." So the `result?` in `start` turns a `ConfigError` into a `StartError::Config`.
- "The #[from] attribute always implies that the same field is #[source], so you don’t ever need to specify both attributes." `Config`'s source is the `ConfigError`, and `report` walks three levels, as in lesson 4.
- `#[error("port {0} is reserved for the system")]` puts `Reserved`'s `u16` in the message.
- A variant with `#[from]` holds the error and nothing else. The docs: it "must not contain any other fields beyond the source error". `From` gets only the error, so it would have nothing to fill another field with. `ConfigError::Read`, which holds the path too, keeps its `map_err` in `load_port`.

`#[error(transparent)]` is the third attribute to know: "Errors may use error(transparent) to forward the source and Display methods straight through to an underlying error without adding an additional message. This would be appropriate for enums that need an “anything else” variant." The docs' example is `#[error(transparent)] Other(#[from] anyhow::Error)`, a variant for every error the enum has no variant of its own for.

## anyhow: one error type for an application

`main` is the application, so it gets anyhow:

```console runnable
$ cargo add anyhow
    Updating crates.io index
      Adding anyhow v1.0.104 to dependencies
             Features:
             + std
             - backtrace
    Updating crates.io index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding anyhow v1.0.104
```

- `- backtrace` is a feature that is off; anyhow uses std's backtraces without it. `Locking 1 package`: anyhow needs no other crate.

`main` returns `anyhow::Result<()>`, and `start`'s errors get context:

```console runnable
$ cat src/main.rs
use anyhow::{Context, Result};
use server::start;
use std::env;

fn main() -> Result<()> {
    let path = env::args().nth(1).context("usage: server FILE")?;
    let port = start(&path).with_context(|| format!("could not start the server from {path}"))?;
    println!("listening on {port}");
    Ok(())
}
$ cargo run -q -- good.conf
listening on 8080
$ cargo run -q -- missing.conf
Error: could not start the server from missing.conf

Caused by:
    0: could not load the settings
    1: could not read missing.conf
    2: No such file or directory (os error 2)
$ cargo run -q -- low.conf
Error: could not start the server from low.conf

Caused by:
    port 80 is reserved for the system
$ cargo run -q
Error: usage: server FILE
```

- "Use Result<T, anyhow::Error>, or equivalently anyhow::Result<T>, as the return type of any fallible function." With `use anyhow::Result`, `Result<()>` in this file is anyhow's.
- `?` converts any error type into an `anyhow::Error`, as it did into lesson 5's box. The docs: "Error works a lot like Box<dyn std::error::Error>, but with these differences: Error requires that the error is Send, Sync, and 'static." The two others: "Error guarantees that a backtrace is available, even if the underlying error type does not provide one.", and it is one pointer wide, where a `Box<dyn Error>` is two.
- `.with_context(|| format!("could not start the server from {path}"))` puts a message above `start`'s error: "Wrap the error value with additional context that is evaluated lazily only once an error does occur." The closure runs only for an `Err`, so a server that starts never builds the string. [[closures-and-iterators]] covers closures.
- `.context("usage: server FILE")` takes the message as it is, "Wrap the error value with additional context.", which suits a fixed string. It works on an `Option` too: `env::args().nth(1)` is `None` with no argument, and `context` makes that an error with the message, as `ok_or` did in lesson 5.
- `main` prints the error with `Debug`, as in lessons 3 to 5. anyhow's `Debug` is the message, then `Caused by:` and each cause, numbered when there are more than one: `StartError`'s message, `ConfigError`'s and the `io::Error`'s. It is lesson 4's `report`, built in: "this is the representation you get by default if you return an error from fn main instead of printing it explicitly yourself."
- `low.conf`'s `Reserved` has no source, so its one cause has no number.
- The docs on why context matters: "Attach context to help the person troubleshooting the error understand where things went wrong. A low-level error like “No such file or directory” can be annoying to debug without more context about what higher level step the application was in the middle of."

## A backtrace

anyhow captures a backtrace when it makes an error, if an environment variable asks for one:

```console runnable
$ RUST_LIB_BACKTRACE=1 cargo run -q -- missing.conf
Error: could not start the server from missing.conf

Caused by:
    0: could not load the settings
    1: could not read missing.conf
    2: No such file or directory (os error 2)

Stack backtrace:
   0: <server::StartError as anyhow::context::ext::StdError>::ext_context::<alloc::string::String>
             at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/anyhow-1.0.104/src/backtrace.rs:10:14
   1: <core::result::Result<u16, server::StartError> as anyhow::Context<u16, server::StartError>>::with_context::<alloc::string::String, server::main::{closure#0}>
             at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/anyhow-1.0.104/src/context.rs:65:37
   2: server::main
             at ./src/main.rs:7:29
   …
```

- "In order for the backtrace to be meaningful, one of the two environment variables RUST_LIB_BACKTRACE=1 or RUST_BACKTRACE=1 must be defined and RUST_LIB_BACKTRACE must not be 0." `RUST_BACKTRACE=1` turns backtraces on for panics too, as in lesson 1, and `RUST_LIB_BACKTRACE=1` only for errors.
- `Stack backtrace:` follows the causes, innermost call first. Frame 0 is anyhow capturing it, in `ext_context`, which `with_context`, frame 1, calls. Frame 2 is `server::main` at `./src/main.rs:7:29`: line 7, column 29, the `.with_context`. `…` stands for 17 more frames, the standard library starting the program.
- `StartError` has no backtrace of its own, and anyhow gave it one.

## Three ways to print

```console runnable
$ cat src/main.rs
use anyhow::{Context, Result};
use server::start;

fn run(path: &str) -> Result<u16> {
    let port = start(path).with_context(|| format!("could not start the server from {path}"))?;
    Ok(port)
}

fn main() {
    let e = run("missing.conf").unwrap_err();
    println!("{e}");
    println!("---");
    println!("{e:#}");
    println!("---");
    println!("{e:?}");
}
$ cargo run -q
could not start the server from missing.conf
---
could not start the server from missing.conf: could not load the settings: could not read missing.conf: No such file or directory (os error 2)
---
could not start the server from missing.conf

Caused by:
    0: could not load the settings
    1: could not read missing.conf
    2: No such file or directory (os error 2)
```

- `{e}` is the `Display`: "When you print an error object using “{}” or to_string(), only the outermost underlying error or context is printed, not any of the lower level causes."
- `{e:#}` is the alternate `Display`: "To print causes as well using anyhow’s default formatting of causes, use the alternate selector “{:#}”." The chain on one line, joined with `: `, for a log line or a message in a window.
- `{e:?}` is the `Debug`, which `main` prints: "The Debug format “{:?}” includes your backtrace if one was captured."
- `run` returns anyhow's `Result<u16>`, and `unwrap_err` is lesson 5's.

## bail! and ensure!

anyhow's macros make an error from a message, with no type of its own:

```console runnable
$ cat src/main.rs
use anyhow::{Context, Result, bail, ensure};

fn parse_workers(text: &str) -> Result<u32> {
    let workers: u32 = text
        .parse()
        .with_context(|| format!("{text:?} is not a number"))?;
    ensure!(workers > 0, "there must be at least one worker");
    if workers > 64 {
        bail!("{workers} workers is over the limit of 64");
    }
    Ok(workers)
}

fn main() {
    for text in ["8", "eight", "0", "100"] {
        match parse_workers(text) {
            Ok(workers) => println!("{text}: {workers} workers"),
            Err(e) => println!("{text}: {e:#}"),
        }
    }
}
$ cargo run -q
8: 8 workers
eight: "eight" is not a number: invalid digit found in string
0: there must be at least one worker
100: 100 workers is over the limit of 64
```

- `ensure!(workers > 0, "there must be at least one worker")`: "Return early with an error if a condition is not satisfied." The docs: "Analogously to assert!, ensure! takes a condition and exits the function if the condition fails. Unlike assert!, ensure! returns an Error rather than panicking."
- `bail!("{workers} workers is over the limit of 64")`: "Return early with an error." It "is equivalent to return Err(anyhow!($args...))". The message is a format string, with variables in braces as in `format!`.
- `anyhow!`, which both use, makes the error without returning it: "Construct an ad-hoc error from a string or existing non-anyhow error value."
- `parse()` gets context too, so `eight`'s line names the text, then gives the `ParseIntError`'s message.
- The macros return anyhow's error, so: "The surrounding function’s or closure’s return value is required to be Result<_, anyhow::Error>."

## Downcasting through the context

An application can still handle one of a library's errors itself, from under the context:

```console runnable
$ cat src/main.rs
use anyhow::{Context, Result};
use server::{StartError, start};

fn run(path: &str) -> Result<u16> {
    let port = start(path).with_context(|| format!("could not start the server from {path}"))?;
    Ok(port)
}

fn main() {
    for path in ["good.conf", "missing.conf", "low.conf"] {
        match run(path) {
            Ok(port) => println!("{path}: listening on {port}"),
            Err(e) => match e.downcast_ref::<StartError>() {
                Some(StartError::Reserved(port)) => {
                    println!("{path}: port {port} is reserved, so pick one from 1024 up")
                }
                _ => println!("{path}: {e:#}"),
            },
        }
    }
}
$ cargo run -q
good.conf: listening on 8080
missing.conf: could not start the server from missing.conf: could not load the settings: could not read missing.conf: No such file or directory (os error 2)
low.conf: port 80 is reserved, so pick one from 1024 up
```

- `e.downcast_ref::<StartError>()` is `Some(&StartError)` though the error has a context on top: "After attaching context of type C onto an error of type E, the resulting anyhow::Error may be downcast to C or to E." `low.conf` gets advice, and `missing.conf` gets the chain.
- The pattern `Some(StartError::Reserved(port))` matches through the reference, so `port` is a `&u16`.
- Context doesn't break a downcast: "In Anyhow, any downcast that worked before adding context will continue to work after you add a context, so you should freely add human-readable context to errors wherever it would be helpful."

## The chain of causes

`ConfigError` is a level further down, inside `StartError::Config`:

```console runnable
$ cat src/main.rs
use anyhow::{Context, Result};
use server::{ConfigError, StartError, start};

fn run(path: &str) -> Result<u16> {
    let port = start(path).with_context(|| format!("could not start the server from {path}"))?;
    Ok(port)
}

fn main() {
    let e = run("missing.conf").unwrap_err();
    println!("e.is::<StartError>(): {}", e.is::<StartError>());
    println!("e.is::<ConfigError>(): {}", e.is::<ConfigError>());
    for cause in e.chain() {
        println!("{:<5} {cause}", cause.is::<ConfigError>());
    }
    println!("root cause: {}", e.root_cause());
}
$ cargo run -q
e.is::<StartError>(): true
e.is::<ConfigError>(): false
false could not start the server from missing.conf
false could not load the settings
true  could not read missing.conf
false No such file or directory (os error 2)
root cause: No such file or directory (os error 2)
```

- `e.is::<StartError>()` is `true`, and `e.is::<ConfigError>()` is `false`. `is` "Returns true if E is the type held by this error object.", and with a context, it "returns true if E matches the type of the context C or the type of the error on which the context has been attached." A downcast reaches those two, not the errors under them.
- `e.chain()` is "An iterator of the chain of source errors contained by this Error.": the error first, here the context, then each `source` in turn. Each one is a `&dyn Error`, so `cause.is::<ConfigError>()` is lesson 5's `is`, and it is `true` for the third.
- `e.root_cause()` is "The lowest level cause of this error — this error’s cause’s cause’s cause etc.", the last one `chain` gives: the `io::Error`.
- `{:<5}` pads each `bool` to five characters, so the messages line up.

## Which one where

- The thiserror docs, on the two: "Use thiserror if you care about designing your own dedicated error type(s) so that the caller receives exactly the information that you choose in the event of failure. This most often applies to library-like code. Use Anyhow if you don't care what error type your functions return, you just want it to be easy. This is common in application-like code."
- A library returns its thiserror enums, so that callers can `match` on them and the compiler checks every case, as with lesson 4's.
- An application returns `anyhow::Result` from `main` and from the code that passes errors up, and adds context at each step. When it handles an error itself, `downcast_ref` gets the library's type back.
- `server` does both: `lib.rs` with thiserror, `main.rs` with anyhow. A library that returned `anyhow::Error` would hide its errors' types from its callers, as lesson 5's box did.

## Check yourself

```quiz
id: thiserror-generates
question: "An enum has `#[derive(Debug, Error)]` from thiserror, and an `#[error(\"…\")]` on each variant. Which impls does thiserror write for it?"
options:
  - text: "`Display`, with each variant's message, and `Error`"
    correct: true
  - text: "Only `Error`: `Display` still has to be written by hand"
    why: "The `#[error]` messages are the `Display` impl. Without them, thiserror leaves `Display` to you."
  - text: "`Display`, `Error`, and a `From` impl for each field"
    why: "Only a field marked `#[from]` gets a `From` impl."
explain: "The derive writes the same impls as lesson 4's, and a caller can't tell them from hand-written ones."
```

```quiz
id: from-attribute
question: "`StartError` has the variant `#[error(\"could not load the settings\")] Config(#[from] ConfigError)`. What does `#[from]` give it?"
options:
  - text: "A `From<ConfigError>` impl, so that `?` converts, and the `ConfigError` as the variant's source"
    correct: true
  - text: "The `From` impl only: `source` needs `#[source]` as well"
    why: "The docs: `#[from]` always implies that the same field is `#[source]`."
  - text: "The `ConfigError`'s message as the variant's message"
    why: "The message is the variant's `#[error]`. The `ConfigError`'s stays one level down in the chain."
explain: "A variant with `#[from]` holds the source error and nothing else."
```

```quiz
id: source-field
question: "A thiserror variant is `#[error(\"could not read {path}\")] Read { path: String, source: io::Error }`, with no attributes on its fields. What does its `source()` return?"
options:
  - text: "The `io::Error`, because the field is named `source`"
    correct: true
  - text: "`None`, since no field has `#[source]`"
    why: "A field named `source` counts: thiserror returns \"whichever field has a #[source] attribute or is named source\"."
  - text: "The path, the first field"
    why: "A `String` isn't an error. The source is the field named `source`."
explain: "Name the wrapped error `source`, or mark it `#[source]` or `#[from]`."
```

```quiz
id: with-context-lazy
question: "Why `.with_context(|| format!(\"could not read {path}\"))` and not `.context(format!(\"could not read {path}\"))`?"
options:
  - text: "The closure runs only for an error, so a success never builds the string"
    correct: true
  - text: "`context` can't take a `String`"
    why: "It takes any message that is `Display + Send + Sync + 'static`, a `String` included."
  - text: "`context` drops the error under the message, and `with_context` keeps it"
    why: "Both keep it: the chain is the context, then the error."
explain: "`with_context`'s message is \"evaluated lazily only once an error does occur\". Use `context` for a fixed string."
```

```quiz
id: anyhow-formats
question: "`e` is an `anyhow::Error`: the context `could not start the server` on a `StartError`, whose source is a `ConfigError`. Which prints `could not start the server: could not load the settings: …` on one line?"
options:
  - text: "`println!(\"{e:#}\")`"
    correct: true
  - text: "`println!(\"{e}\")`"
    why: "`{}` prints only the outermost message: `could not start the server`."
  - text: "`println!(\"{e:?}\")`"
    why: "`Debug` puts the causes on lines of their own, under `Caused by:`. It is what `main` prints."
explain: "`{:#}` joins the chain with `: `."
```

```quiz
id: downcast-through-context
question: "`e` is `start(path).context(\"could not start\")`'s error, which holds `StartError::Config(ConfigError::NoPort)`. What are `e.downcast_ref::<StartError>()` and `e.downcast_ref::<ConfigError>()`?"
options:
  - text: "`Some(…)` and `None`"
    correct: true
  - text: "`None` and `None`: the context hides the error"
    why: "anyhow's downcast reaches the context and the error it was attached to."
  - text: "`Some(…)` and `Some(…)`"
    why: "A downcast doesn't look at the sources. `chain()` walks them, and `ConfigError` is one of them."
explain: "Match on `Some(StartError::Config(ConfigError::NoPort))`, or find it in `e.chain()`."
```

```quiz
id: which-crate
question: "A library parses settings files, and its callers retry some of its errors and report others. A command-line tool uses it, and prints any error and exits. Which crate goes where?"
options:
  - text: "thiserror in the library, anyhow in the tool"
    correct: true
  - text: "anyhow in both"
    why: "The library's callers couldn't `match` on its errors to pick the ones to retry."
  - text: "thiserror in both"
    why: "It works, but the tool would need an enum with a variant for every error it passes on. anyhow takes them all, with context."
explain: "A library designs its error types for its callers; an application only needs to report its errors well."
```

```command
id: add-anyhow
question: Add the anyhow crate to the package in the current folder.
accept: [cargo add anyhow]
pattern: '^cargo add anyhow$'
placeholder: cargo add …
```

## Practice

```task
id: derive-the-errors
title: Derive the errors
goal: |
  `~/lab/crates/uploads` is a library whose `check_upload(path, limit)` returns the bytes of a file that may be uploaded, and an `UploadError` for one that may not. `UploadError` has hand-written `Display` and `Error` impls, as lesson 4 wrote them, and no `From` impl. thiserror is in its `Cargo.toml`. Replace the impls with thiserror's derive:

  - the same three messages, and the `io::Error` as `Read`'s source
  - a `From<io::Error>` impl, so that `?` turns an `io::Error` into an `UploadError::Read`
  - no hand-written `Display`, `Error` or `From` impl left
hints:
  - "`use thiserror::Error;` in place of `use std::error::Error;`, which would clash with it, then `#[derive(Debug, Error)]` on the enum. Delete both impls, and `use std::fmt;`."
  - "An `#[error(\"…\")]` on each variant with its message: `{0:?}` prints the first field with `Debug`, quotes and all, and `{size}` the field `size`."
  - "`#[from]` on `Read`'s field writes the `From` impl and makes the field the source. Then `fs::read(path)?` needs no `map_err`."
folder: /home/learner/lab/crates/uploads
setup: |
  @include shared/thiserror-and-anyhow.sh
checks:
  - name: check_upload passes the tests
    run: |
      sy-test /home/learner/lab/crates/uploads <<'RS'
      use std::error::Error;
      use std::io;
      use uploads::{UploadError, check_upload};

      fn file(name: &str, size: usize) -> String {
          let path = std::env::temp_dir().join(format!("uploads-{name}"));
          std::fs::write(&path, vec![0u8; size]).unwrap();
          path.to_str().unwrap().to_string()
      }

      #[test]
      fn an_allowed_file() {
          assert_eq!(check_upload(&file("photo.png", 100), 1000).unwrap().len(), 100);
      }

      #[test]
      fn the_messages() {
          let e = check_upload(&file("tool.exe", 10), 1000).unwrap_err();
          assert_eq!(e.to_string(), "uploads of type \"exe\" are not allowed");
          let e = check_upload(&file("big.pdf", 2000), 1000).unwrap_err();
          assert_eq!(e.to_string(), "the file is 2000 bytes, over the limit of 1000");
          let e = check_upload("/nonexistent/photo.jpg", 1000).unwrap_err();
          assert_eq!(e.to_string(), "could not read the file");
      }

      #[test]
      fn a_read_error_has_its_source() {
          let e = check_upload("/nonexistent/photo.jpg", 1000).unwrap_err();
          let source = e.source().expect("a read error should have the io::Error as its source");
          assert_eq!(source.to_string(), "No such file or directory (os error 2)");
          assert!(UploadError::Kind("exe".to_string()).source().is_none());
      }

      #[test]
      fn question_mark_converts_an_io_error() {
          fn read(path: &str) -> Result<Vec<u8>, UploadError> {
              Ok(std::fs::read(path)?)
          }
          assert!(matches!(read("/nonexistent/photo.jpg"), Err(UploadError::Read(_))));
          let e = UploadError::from(io::Error::other("disk on fire"));
          assert_eq!(e.source().unwrap().to_string(), "disk on fire");
      }
      RS
    expect: ok
  - name: No hand-written Display, Error or From impl is left
    run: grep -E -c 'impl .*(Display for|Error for|From<)' /home/learner/lab/crates/uploads/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/uploads
    expect: ok
solution: |
  cd /home/learner/lab/crates/uploads
  cat > src/lib.rs <<'RS'
  use std::fs;
  use std::io;
  use std::path::Path;
  use thiserror::Error;

  /// The types of file that may be uploaded, by extension.
  pub const ALLOWED: [&str; 3] = ["png", "jpg", "pdf"];

  /// Why a file can't be uploaded.
  #[derive(Debug, Error)]
  pub enum UploadError {
      /// The file can't be read.
      #[error("could not read the file")]
      Read(#[from] io::Error),
      /// The file's extension isn't in `ALLOWED`.
      #[error("uploads of type {0:?} are not allowed")]
      Kind(String),
      /// The file is larger than the limit.
      #[error("the file is {size} bytes, over the limit of {limit}")]
      TooLarge { size: usize, limit: usize },
  }

  /// The bytes of the file at `path`, if it may be uploaded: its extension is in `ALLOWED`, and it
  /// is at most `limit` bytes.
  ///
  /// # Errors
  ///
  /// The file's type isn't allowed, it can't be read, or it is over the limit.
  pub fn check_upload(path: &str, limit: usize) -> Result<Vec<u8>, UploadError> {
      let kind = Path::new(path)
          .extension()
          .and_then(|e| e.to_str())
          .unwrap_or("");
      if !ALLOWED.contains(&kind) {
          return Err(UploadError::Kind(kind.to_string()));
      }
      let bytes = fs::read(path)?;
      if bytes.len() > limit {
          return Err(UploadError::TooLarge {
              size: bytes.len(),
              limit,
          });
      }
      Ok(bytes)
  }
  RS
  cargo build
```

```task
id: add-context
title: Add context
goal: |
  `~/lab/crates/importer` is a library whose `total_age(path)` adds up the ages in a file of people, one to a line as `name,age`. It returns `anyhow::Result<u32>`, but its errors don't say where they come from, it panics on a line with no comma, and it returns 0 for a file with no people. Use anyhow so that `format!("{e:#}")` gives, with lines counted from 1 and blank lines counted too:

  - `could not read {path}: …` for a file that can't be read, the `io::Error`'s message after the colon
  - `line {n}: no comma` for a line with no comma
  - `line {n}: bad age: …` for an age that isn't a number, the `ParseIntError`'s message after the colon
  - `{path} has no people` for a file with no people in it, such as an empty one

  The `io::Error` and the `ParseIntError` must stay in the error, for a caller to downcast.
hints:
  - "`use anyhow::{Context, Result, ensure};`. `.with_context(|| format!(\"could not read {path}\"))?` puts the message above the error that a bare `?` passed up."
  - "`for (i, line) in text.lines().enumerate()` numbers the lines from 0, so the line is `i + 1`. `context` and `with_context` work on an `Option` too: `line.split_once(',').with_context(|| …)?`."
  - "Count the people as you go, and `ensure!(people > 0, \"{path} has no people\")` at the end. A total of 0 isn't the same thing: a newborn is 0."
folder: /home/learner/lab/crates/importer
setup: |
  @include shared/thiserror-and-anyhow.sh
checks:
  - name: total_age passes the tests
    run: |
      sy-test /home/learner/lab/crates/importer <<'RS'
      use importer::total_age;
      use std::io;
      use std::num::ParseIntError;

      fn file(name: &str, text: &str) -> String {
          let path = std::env::temp_dir().join(format!("importer-{name}"));
          std::fs::write(&path, text).unwrap();
          path.to_str().unwrap().to_string()
      }

      #[test]
      fn the_total() {
          assert_eq!(total_age(&file("good.csv", "ana,31\n\nbo,40\n")).unwrap(), 71);
          assert_eq!(total_age(&file("newborn.csv", "cy,0\n")).unwrap(), 0);
      }

      #[test]
      fn a_missing_file() {
          let e = total_age("/nonexistent/people.csv").unwrap_err();
          assert_eq!(
              format!("{e:#}"),
              "could not read /nonexistent/people.csv: No such file or directory (os error 2)"
          );
          assert!(e.downcast_ref::<io::Error>().is_some(), "the io::Error should be there to downcast");
      }

      #[test]
      fn a_line_with_no_comma() {
          let e = total_age(&file("nocomma.csv", "ana,31\nbo 40\n")).unwrap_err();
          assert_eq!(format!("{e:#}"), "line 2: no comma");
      }

      #[test]
      fn a_bad_age() {
          let e = total_age(&file("badage.csv", "ana,31\n\nbo,forty\n")).unwrap_err();
          assert_eq!(format!("{e:#}"), "line 3: bad age: invalid digit found in string");
          assert!(e.downcast_ref::<ParseIntError>().is_some(), "the ParseIntError should be there to downcast");
      }

      #[test]
      fn no_people() {
          let path = file("empty.csv", "\n");
          assert_eq!(format!("{:#}", total_age(&path).unwrap_err()), format!("{path} has no people"));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/importer
    expect: ok
solution: |
  cd /home/learner/lab/crates/importer
  cat > src/lib.rs <<'RS'
  use anyhow::{Context, Result, ensure};
  use std::fs;

  /// The total of the ages in the file at `path`, one person to a line as `name,age`. Blank lines
  /// don't count.
  ///
  /// # Errors
  ///
  /// The file can't be read, a line has no comma or an age that isn't a number, or the file has no
  /// people.
  pub fn total_age(path: &str) -> Result<u32> {
      let text = fs::read_to_string(path).with_context(|| format!("could not read {path}"))?;
      let mut total = 0;
      let mut people = 0;
      for (i, line) in text.lines().enumerate() {
          if line.trim().is_empty() {
              continue;
          }
          let (_, age) = line
              .split_once(',')
              .with_context(|| format!("line {}: no comma", i + 1))?;
          let age: u32 = age
              .trim()
              .parse()
              .with_context(|| format!("line {}: bad age", i + 1))?;
          total += age;
          people += 1;
      }
      ensure!(people > 0, "{path} has no people");
      Ok(total)
  }
  RS
  cargo build
```

```task
id: advise-the-user
title: Advise the user
goal: |
  `~/lab/crates/launchpad` has two error types made with thiserror, `ConfigError` and `StartError`, which wraps it, and `run(text)`, which calls `start` and puts the context `could not start the server` above its error with anyhow. `advice(e)` should tell the user what to do about an error from `run`, but it returns the chain for every error. Make it return:

  - `port {port} is reserved: pick one from 1024 up` for `StartError::Reserved`
  - `no port set: add a line such as port = 8080` for `ConfigError::NoPort`, which `StartError::Config` wraps
  - the chain, `format!("{e:#}")`, for every other error
hints:
  - "`e.downcast_ref::<StartError>()` finds the `StartError` under the context, as a `Some(&StartError)`, and a `match` on it can name the variants."
  - "`ConfigError` is a level further down, inside `StartError::Config`, so `e.downcast_ref::<ConfigError>()` is `None`. The pattern `Some(StartError::Config(ConfigError::NoPort))` reaches it."
  - "`_ => format!(\"{e:#}\")` for the rest."
folder: /home/learner/lab/crates/launchpad
setup: |
  @include shared/thiserror-and-anyhow.sh
checks:
  - name: advice passes the tests
    run: |
      sy-test /home/learner/lab/crates/launchpad <<'RS'
      use launchpad::{advice, run};

      #[test]
      fn a_good_port() {
          assert_eq!(run("port = 8080\n").unwrap(), 8080);
      }

      #[test]
      fn a_reserved_port() {
          let e = run("port = 80\n").unwrap_err();
          assert_eq!(advice(&e), "port 80 is reserved: pick one from 1024 up");
      }

      #[test]
      fn no_port() {
          let e = run("name = demo\n").unwrap_err();
          assert_eq!(advice(&e), "no port set: add a line such as port = 8080");
      }

      #[test]
      fn other_errors_get_the_chain() {
          let e = run("port = eighty\n").unwrap_err();
          assert_eq!(
              advice(&e),
              "could not start the server: could not load the settings: bad port: invalid digit found in string"
          );
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/launchpad
    expect: ok
solution: |
  cd /home/learner/lab/crates/launchpad
  cat > src/lib.rs <<'RS'
  use anyhow::Context;
  use std::num::ParseIntError;
  use thiserror::Error;

  /// What can be wrong with the settings.
  #[derive(Debug, Error)]
  pub enum ConfigError {
      /// The port isn't a number from 0 to 65535.
      #[error("bad port")]
      BadPort(#[from] ParseIntError),
      /// The settings have no line `port = N`.
      #[error("no port set")]
      NoPort,
  }

  /// Why the server can't start.
  #[derive(Debug, Error)]
  pub enum StartError {
      /// The settings are wrong.
      #[error("could not load the settings")]
      Config(#[from] ConfigError),
      /// The port is below 1024, which only the system may use.
      #[error("port {0} is reserved for the system")]
      Reserved(u16),
  }

  /// The port in the settings `text`, from its line `port = N`.
  fn load_port(text: &str) -> Result<u16, ConfigError> {
      for line in text.lines() {
          if let Some(value) = line.strip_prefix("port =") {
              return Ok(value.trim().parse()?);
          }
      }
      Err(ConfigError::NoPort)
  }

  /// The port the server listens on, with the settings `text`.
  ///
  /// # Errors
  ///
  /// The settings are wrong, or their port is reserved.
  pub fn start(text: &str) -> Result<u16, StartError> {
      let port = load_port(text)?;
      if port < 1024 {
          return Err(StartError::Reserved(port));
      }
      Ok(port)
  }

  /// `start`, for the application: its error, under the context `could not start the server`.
  ///
  /// # Errors
  ///
  /// Every error of `start`.
  pub fn run(text: &str) -> anyhow::Result<u16> {
      start(text).context("could not start the server")
  }

  /// What to tell the user about `e`, an error from `run`.
  pub fn advice(e: &anyhow::Error) -> String {
      match e.downcast_ref::<StartError>() {
          Some(StartError::Reserved(port)) => {
              format!("port {port} is reserved: pick one from 1024 up")
          }
          Some(StartError::Config(ConfigError::NoPort)) => {
              "no port set: add a line such as port = 8080".to_string()
          }
          _ => format!("{e:#}"),
      }
  }
  RS
  cargo build
```
