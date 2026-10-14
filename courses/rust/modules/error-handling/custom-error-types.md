---
id: custom-error-types
title: "Custom error types"
summary: "An error type of your own tells callers every way a function can fail, and tells people what went wrong. This lesson builds one for a settings loader: an enum with a variant for each failure and the context its message needs, a `Display` impl with a message for each, and an `Error` impl whose `source` returns the error underneath. A report function walks the chain of sources, and a second error type wraps the first with a `From` impl, one layer up."
minutes: 40
objectives:
  - Give an error enum a variant for each way a function can fail, with the context its message needs
  - Implement `Display` for it, with messages in the style the std docs describe
  - Implement `Error`, and return the wrapped error from `source`
  - Walk an error's chain of sources, and keep each error's message out of the one above it
  - Wrap one layer's error in the next one's with a `From` impl and `?`, and handle one variant on the way
sources:
  - title: The standard library, std::error::Error
    url: https://doc.rust-lang.org/std/error/trait.Error.html
  - title: Rust API Guidelines, Error types are meaningful and well-behaved
    url: https://rust-lang.github.io/api-guidelines/interoperability.html#c-good-err
  - title: The Rust Reference, Trait objects
    url: https://doc.rust-lang.org/reference/types/trait-object.html
resources:
  - title: The standard library, Error::source
    url: https://doc.rust-lang.org/std/error/trait.Error.html#method.source
    kind: reference
    note: "The method this lesson implements, with the std docs' own example of an error that returns the error under it."
  - title: Rust By Example, Defining an error type
    url: https://doc.rust-lang.org/rust-by-example/error/multiple_error_types/define_error_type.html
    kind: guide
    note: "RBE's list of what makes a good error type: it represents different errors with one type, presents nice messages, is easy to compare, can hold information about the error, and composes well with other errors. Its example, `DoubleError`, has a `Display` impl and hides the errors under it."
  - title: The standard library, std::fmt::Display
    url: https://doc.rust-lang.org/std/fmt/trait.Display.html
    kind: reference
    note: "The trait for `{}`, \"for user-facing output, and so cannot be derived\". Implementing it gives a type `to_string()` as well, which the practice tests call on each error."
---

## An error type of your own

`CountError`, in the last lesson, wrapped two errors so that `?` could pass them up. A caller could `match` on it and print the error inside, but `CountError` had no message of its own, and wasn't an error type to the standard library. This lesson builds a complete error type, for `load_port`, a function that reads the port from a settings file. It can fail three ways: the file can't be read, the port isn't a number, or the file sets no port. An enum has a variant for each, with what a message about it needs:

```rust
#[derive(Debug)]
enum ConfigError {
    Read { path: String, source: io::Error },
    BadPort { path: String, line: usize, source: ParseIntError },
    NoPort { path: String },
}
```

The error a variant wraps is in a field called `source`, which is the name the std docs and the crates in lesson 6 use for it. The standard library's trait for error types is `std::error::Error`. A new package, `config`, implements it for `ConfigError`, with an empty impl:

```console runnable
$ cargo new config
    Creating binary (application) `config` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::error::Error;
use std::io;
use std::num::ParseIntError;

#[derive(Debug)]
enum ConfigError {
    Read {
        path: String,
        source: io::Error,
    },
    BadPort {
        path: String,
        line: usize,
        source: ParseIntError,
    },
    NoPort {
        path: String,
    },
}

impl Error for ConfigError {}

fn main() {
    let e = ConfigError::NoPort {
        path: String::from("noport.conf"),
    };
    println!("{e:?}");
}
$ cargo build -q
error[E0277]: `ConfigError` doesn't implement `std::fmt::Display`
  --> src/main.rs:21:16
   |
21 | impl Error for ConfigError {}
   |                ^^^^^^^^^^^ unsatisfied trait bound
   |
help: the trait `std::fmt::Display` is not implemented for `ConfigError`
  --> src/main.rs:6:1
   |
 6 | enum ConfigError {
   | ^^^^^^^^^^^^^^^^
note: required by a bound in `std::error::Error`
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/error.rs:59:26
   |
59 | pub trait Error: Debug + Display {
   |                          ^^^^^^^ required by this bound in `Error`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `config` (bin "config") due to 1 previous error
```

- E0277, "`ConfigError` doesn't implement `std::fmt::Display`". The note shows why: the trait is declared `pub trait Error: Debug + Display`, so a type has to implement `Debug` and `Display` before it can implement `Error`. They are `Error`'s supertraits, which [[generics-and-traits]] covers.
- The std docs: "Errors must describe themselves through the Display and Debug traits." `#[derive(Debug)]` gives `Debug`, for programmers. `Display`, the message for a person, has to be written.

An empty `Display` impl isn't enough either:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fmt;
use std::io;
use std::num::ParseIntError;

#[derive(Debug)]
enum ConfigError {
    Read {
        path: String,
        source: io::Error,
    },
    BadPort {
        path: String,
        line: usize,
        source: ParseIntError,
    },
    NoPort {
        path: String,
    },
}

impl fmt::Display for ConfigError {}

impl Error for ConfigError {}

fn main() {
    let e = ConfigError::NoPort {
        path: String::from("noport.conf"),
    };
    println!("{e}");
}
$ cargo build -q
error[E0046]: not all trait items implemented, missing: `fmt`
  --> src/main.rs:22:1
   |
22 | impl fmt::Display for ConfigError {}
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ missing `fmt` in implementation
   |
   = help: implement the missing item: `fn fmt(&self, _: &mut Formatter<'_>) -> Result<(), std::fmt::Error> { todo!() }`

For more information about this error, try `rustc --explain E0046`.
error: could not compile `config` (bin "config") due to 1 previous error
```

[E0046](https://doc.rust-lang.org/error_codes/E0046.html), "not all trait items implemented, missing: `fmt`". `Display` has one method, `fmt`, with no default, and the help spells out its signature.

## Display: a message for each variant

The settings files the examples read:

```console runnable
$ printf "name = demo\nport = 8080\n" > good.conf; printf "name = demo\nport = eighty\n" > badport.conf; printf "name = demo\n" > noport.conf; printf "port = 80\n" > low.conf; head *.conf
==> badport.conf <==
name = demo
port = eighty

==> good.conf <==
name = demo
port = 8080

==> low.conf <==
port = 80

==> noport.conf <==
name = demo
```

`ConfigError` with a `Display` impl and an `Error` impl, and `load_port`, which returns it:

```console runnable
$ cat src/main.rs
use std::error::Error;
use std::fmt;
use std::fs;
use std::io;
use std::num::ParseIntError;

#[derive(Debug)]
enum ConfigError {
    Read {
        path: String,
        source: io::Error,
    },
    BadPort {
        path: String,
        line: usize,
        source: ParseIntError,
    },
    NoPort {
        path: String,
    },
}

impl fmt::Display for ConfigError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            ConfigError::Read { path, .. } => write!(f, "could not read {path}"),
            ConfigError::BadPort { path, line, .. } => write!(f, "{path}, line {line}: bad port"),
            ConfigError::NoPort { path } => write!(f, "{path} sets no port"),
        }
    }
}

impl Error for ConfigError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            ConfigError::Read { source, .. } => Some(source),
            ConfigError::BadPort { source, .. } => Some(source),
            ConfigError::NoPort { .. } => None,
        }
    }
}

fn load_port(path: &str) -> Result<u16, ConfigError> {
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

fn main() {
    for path in ["good.conf", "missing.conf", "badport.conf", "noport.conf"] {
        match load_port(path) {
            Ok(port) => println!("{path}: port {port}"),
            Err(e) => println!("error: {e}"),
        }
    }
}
$ cargo run -q
good.conf: port 8080
error: could not read missing.conf
error: badport.conf, line 2: bad port
error: noport.conf sets no port
```

- `fmt` matches on `self` and writes one message per variant with `write!`, as the `Display` impls in [[structs-and-methods]] did. `..` skips the fields a message doesn't use.
- The messages follow the std docs: "Error messages are typically concise lowercase sentences without trailing punctuation". The API guidelines say the same: "The error message given by the Display representation of an error type should be lowercase without trailing punctuation, and typically concise." Whoever prints the message adds what goes around it, as `main` adds `error: `.
- `load_port` builds each variant with `map_err`, whose closure gets the error and adds what only `load_port` knows: the path, and the line the port is on. A `From` impl couldn't add them, since `from` gets the `io::Error` and nothing else.
- `strip_prefix("port =")` is `Some` with the rest of the line when the line starts with `port =`.
- Each message stops at what went wrong at its own level: `could not read missing.conf` doesn't say why. The why is the wrapped error, which `source` returns.

## source: the error underneath

Every method of `Error` has a default, so `impl Error for ConfigError {}` would compile. The one worth writing is `source`, which returns the error this one wraps, if it wraps one. The std docs: "Error::source() is generally used when errors cross “abstraction boundaries”. If one module must report an error that is caused by an error from a lower-level module, it can allow accessing that error via Error::source()."

- `fn source(&self) -> Option<&(dyn Error + 'static)>` returns `Some` with a reference to the wrapped error, or `None`.
- `dyn Error` stands for a value of any type that implements `Error`, so `Read` can return its `io::Error` and `BadPort` its `ParseIntError` from the same method. `Some(source)` turns the `&io::Error` into a `&dyn Error` on the way. The next lesson and [[trait-objects-and-advanced-traits]] go further into `dyn`. The `'static` says the error holds no borrowed references; [[lifetimes]] explains it.
- `NoPort` wraps nothing, so its `source` is `None`.

A `report` function prints an error, then each source under it:

```console runnable
$ cat src/main.rs
…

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

- `report` takes a `&dyn Error`, so it works for any error type, not just `ConfigError`.
- `e.source()` is the error one level down. `while let Some(cause) = source` runs while there is one, printing it, and `cause.source()` steps one level further. An `io::Error` from the operating system has no source, so the loop ends after it.
- `noport.conf` gets one line: `NoPort` has no source.

## Each message once

Each message in the chain should say what the others don't. Here `Read`'s `Display` adds the `io::Error`'s message as well:

```console runnable
$ cat src/main.rs
…

impl fmt::Display for ConfigError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            ConfigError::Read { path, source } => write!(f, "could not read {path}: {source}"),
            ConfigError::BadPort { path, line, .. } => write!(f, "{path}, line {line}: bad port"),
            ConfigError::NoPort { path } => write!(f, "{path} sets no port"),
        }
    }
}

…

fn main() {
    if let Err(e) = load_port("missing.conf") {
        report(&e);
    }
}
$ cargo run -q
error: could not read missing.conf: No such file or directory (os error 2)
  caused by: No such file or directory (os error 2)
```

The report prints it twice. The std docs: "In error types that wrap an underlying error, the underlying error should be either returned by the outer error’s Error::source(), or rendered by the outer error’s Display implementation, but not both." Return it from `source`, and leave it to the code that prints the error to decide how much of the chain to show.

## What Debug shows

A `main` that returns `Result` prints its error with `Debug`, which shows the structure, not the messages:

```console runnable
$ cat src/main.rs
…

fn main() -> Result<(), ConfigError> {
    let port = load_port("missing.conf")?;
    println!("port {port}");
    Ok(())
}
$ cargo run -q
Error: Read { path: "missing.conf", source: Os { code: 2, kind: NotFound, message: "No such file or directory" } }
```

`Read { path: "missing.conf", source: Os { … } }` is the derived `Debug` of the variant, with the `io::Error`'s inside it. A programmer can read it; anyone else would rather have the messages. Lesson 6's `anyhow` prints the chain of messages from `main`.

## Errors in layers

A program built in layers gets an error type per layer. `start` loads the port and refuses the ports below 1024, which only the system may use. Its error type, `StartError`, wraps a `ConfigError` or reports a reserved port:

```console runnable
$ cat src/main.rs
…

#[derive(Debug)]
enum StartError {
    Config(ConfigError),
    Reserved(u16),
}

impl fmt::Display for StartError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            StartError::Config(_) => write!(f, "could not load the settings"),
            StartError::Reserved(port) => write!(f, "port {port} is reserved for the system"),
        }
    }
}

impl Error for StartError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            StartError::Config(e) => Some(e),
            StartError::Reserved(_) => None,
        }
    }
}

impl From<ConfigError> for StartError {
    fn from(e: ConfigError) -> Self {
        StartError::Config(e)
    }
}

fn start(path: &str) -> Result<u16, StartError> {
    let port = match load_port(path) {
        Err(ConfigError::NoPort { .. }) => 8080,
        result => result?,
    };
    if port < 1024 {
        return Err(StartError::Reserved(port));
    }
    Ok(port)
}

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

- `StartError::Config` wraps the `ConfigError`. Its message, `could not load the settings`, says what failed at this layer. Its `source` is the `ConfigError`, whose `source` is the `io::Error` or the `ParseIntError`, so `report` walks three levels.
- `impl From<ConfigError> for StartError` wraps it, so a `?` in `start` converts a `ConfigError` as lesson 3's did. `start` adds no context, so `From` is enough here.
- The `match` in `start` handles one variant before the `?`: `Err(ConfigError::NoPort { .. })` uses port 8080, and the catch-all `result => result?` passes everything else on, an `Ok` as its port and an `Err` up to the caller. A caller can pick out `NoPort` because the error is an enum with named variants. With a `String` error, it would have to compare messages.
- `low.conf` sets port 80. `start` refuses it with `Reserved`, an error of its own, with no source.

## Check yourself

```quiz
id: error-supertraits
question: "`ConfigError` derives `Debug`, and has nothing else. Why doesn't `impl Error for ConfigError {}` compile?"
options:
  - text: "`Error` requires `Display` as well as `Debug`, and `ConfigError` has no `Display`"
    correct: true
  - text: "An `Error` impl has to have a `source` method"
    why: "Every method of `Error` has a default; with `Debug` and `Display` in place, the empty impl compiles."
  - text: "Only structs can implement `Error`"
    why: "Any type can. `ConfigError` is an enum, and implements it once it has `Display`."
explain: "`pub trait Error: Debug + Display`: `Debug` and `Display` are supertraits, and E0277 names the missing one."
```

```quiz
id: error-message-style
question: "Which `Display` message follows the std docs' advice for an error?"
options:
  - text: "`could not read settings.conf`"
    correct: true
  - text: "`Error: Could not read settings.conf!`"
    why: "Messages are concise lowercase sentences without trailing punctuation, and whoever prints one adds the `Error:`."
  - text: "`ConfigError::Read { path: \"settings.conf\" }`"
    why: "That's what `Debug` is for. `Display` is the message for a person."
explain: "A message that can be printed after `error: ` or `caused by: ` reads well in any report."
```

```quiz
id: source-not-display
question: "An error wraps an `io::Error` and returns it from `source`. Should its `Display` add the `io::Error`'s message too?"
options:
  - text: "No: a report that walks the chain would print that message twice"
    correct: true
  - text: "Yes: `Display` has to say everything, and `source` is only for debugging"
    why: "The std docs: the underlying error should be returned by `source` or rendered by `Display`, \"but not both\"."
  - text: "Yes, or the `io::Error` is lost"
    why: "`source` keeps it reachable: whoever prints the error can walk down to it."
explain: "Each message says what its own level adds; the chain of `source`s carries the rest."
```

```quiz
id: source-of-a-leaf
question: "What should `source` return for `NoPort`, a variant that wraps no other error?"
options:
  - text: "`None`"
    correct: true
  - text: "`Some(self)`, the error itself"
    why: "A report that walks the chain would then find the same error forever."
  - text: "`Some` with an empty message"
    why: "`source` returns an `Option<&(dyn Error + 'static)>`; with nothing underneath, that's `None`."
explain: "`None` ends the chain. It is also the default, if `source` isn't written at all."
```

```quiz
id: from-between-layers
question: "`start` returns `Result<u16, StartError>`, and calls `load_port(path)?`, which returns `Result<u16, ConfigError>`. Which impl lets that `?` compile?"
options:
  - text: "`impl From<ConfigError> for StartError`"
    correct: true
  - text: "`impl Error for StartError`"
    why: "That makes `StartError` an error type. The conversion `?` calls is `From::from`."
  - text: "`#[derive(Debug)]` on `StartError`"
    why: "`Debug` lets it be printed with `{:?}`; it has nothing to do with the conversion."
explain: "`?` returns `Err(From::from(e))`, so it needs a `From` impl from the error it gets to the error the function returns."
```

```quiz
id: handle-one-variant
question: "`start` has `Err(ConfigError::NoPort { .. }) => 8080,` and then `result => result?,`. What does it do with a file that sets no port?"
options:
  - text: "Uses port 8080; every other error goes up to the caller"
    correct: true
  - text: "Returns `Err(StartError::Config(NoPort))`"
    why: "The first arm matches `NoPort` before the `?` can see it."
  - text: "Doesn't compile, since the arms don't name each variant"
    why: "`result` is a catch-all pattern: it matches every value the first arm didn't."
explain: "Matching on an enum error lets a caller handle the cases it can, and pass the rest on."
```

```quiz
id: main-prints-debug
question: "`main` returns `Result<(), ConfigError>`, and gets `Err(ConfigError::Read { .. })` for `missing.conf`. What does the program print?"
options:
  - text: "`Error: ` and the derived `Debug`: `Read { path: \"missing.conf\", source: Os { … } }`"
    correct: true
  - text: "`Error: could not read missing.conf`"
    why: "A `main` that returns an `Err` prints it with `Debug`, not `Display`."
  - text: "The messages of the whole chain, one per line"
    why: "Walking the chain is what `report` does. `main`'s report prints the `Debug` form once."
explain: "For messages, handle the error in `main` and print the chain yourself, or let lesson 6's `anyhow` do it."
```

```command
id: explain-e0046
question: Print rustc's full explanation of E0046, the error for an impl that leaves out a method the trait requires, such as `Display` without `fmt`.
accept: [rustc --explain E0046]
pattern: '^rustc --explain E0046$'
placeholder: rustc …
```

## Practice

```task
id: describe-the-error
title: Describe the error
goal: |
  `~/lab/crates/orders` is a library whose `parse_order` returns an `OrderError` when an order can't be read. `OrderError` derives `Debug`, and has no other impls. Make it an error type:

  - `Display`: `the order has no lines` for `Empty`, `line {line}: no item called {item:?}` for `UnknownItem`, and `line {line}: bad quantity` for `Quantity`
  - `Error`, whose `source` returns the `ParseIntError` in `Quantity`, and `None` for the other variants
hints:
  - "`impl fmt::Display for OrderError` has one method, `fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result`, with a `match self` and a `write!(f, …)` per variant. `use std::fmt;` first."
  - "In a pattern, `OrderError::UnknownItem { line, item }` binds both fields, and `OrderError::Quantity { line, .. }` skips `source`."
  - "`impl Error for OrderError` needs `use std::error::Error;`. Its `source` is `fn source(&self) -> Option<&(dyn Error + 'static)>`, returning `Some(source)` for `Quantity { source, .. }`."
folder: /home/learner/lab/crates/orders
setup: |
  @include shared/custom-error-types.sh
checks:
  - name: OrderError passes the tests
    run: |
      sy-test /home/learner/lab/crates/orders <<'RS'
      use orders::{parse_order, OrderError};
      use std::error::Error;

      #[test]
      fn a_good_order() {
          let lines = parse_order("2 apple\n1 milk").unwrap();
          assert_eq!(lines, vec![(2, "apple".to_string()), (1, "milk".to_string())]);
      }

      #[test]
      fn the_messages() {
          assert_eq!(parse_order("").unwrap_err().to_string(), "the order has no lines");
          assert_eq!(
              parse_order("2 apple\n1 cheese").unwrap_err().to_string(),
              "line 2: no item called \"cheese\""
          );
          assert_eq!(parse_order("two apple").unwrap_err().to_string(), "line 1: bad quantity");
      }

      #[test]
      fn a_bad_quantity_has_the_parse_error_as_its_source() {
          let e = parse_order("1 milk\nx bread").unwrap_err();
          let source = e.source().expect("a bad quantity should have a source");
          assert_eq!(source.to_string(), "invalid digit found in string");
      }

      #[test]
      fn the_other_errors_have_no_source() {
          assert!(parse_order("").unwrap_err().source().is_none());
          assert!(parse_order("1 cheese").unwrap_err().source().is_none());
      }

      #[test]
      fn it_is_an_error() {
          let e: Box<dyn Error> = Box::new(OrderError::Empty);
          assert_eq!(e.to_string(), "the order has no lines");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/orders
    expect: ok
solution: |
  cd /home/learner/lab/crates/orders
  cat > src/lib.rs <<'RS'
  use std::error::Error;
  use std::fmt;
  use std::num::ParseIntError;

  /// Why an order couldn't be read.
  #[derive(Debug)]
  pub enum OrderError {
      /// The order has no lines.
      Empty,
      /// A line names an item the shop doesn't sell.
      UnknownItem { line: usize, item: String },
      /// A line's quantity isn't a whole number.
      Quantity { line: usize, source: ParseIntError },
  }

  impl fmt::Display for OrderError {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          match self {
              OrderError::Empty => write!(f, "the order has no lines"),
              OrderError::UnknownItem { line, item } => {
                  write!(f, "line {line}: no item called {item:?}")
              }
              OrderError::Quantity { line, .. } => write!(f, "line {line}: bad quantity"),
          }
      }
  }

  impl Error for OrderError {
      fn source(&self) -> Option<&(dyn Error + 'static)> {
          match self {
              OrderError::Quantity { source, .. } => Some(source),
              OrderError::Empty | OrderError::UnknownItem { .. } => None,
          }
      }
  }

  /// The items the shop sells.
  pub const ITEMS: [&str; 3] = ["apple", "bread", "milk"];

  /// The lines of an order such as `"2 apple\n1 milk"`: a quantity, a space and an item, one to a
  /// line.
  ///
  /// # Errors
  ///
  /// `OrderError::Empty` for an order with no lines, `OrderError::Quantity` for a quantity that isn't
  /// a whole number, and `OrderError::UnknownItem` for an item that isn't in `ITEMS`. Lines count
  /// from 1.
  pub fn parse_order(text: &str) -> Result<Vec<(u32, String)>, OrderError> {
      let mut lines = Vec::new();
      for (i, line) in text.lines().enumerate() {
          let (quantity, item) = line.trim().split_once(' ').unwrap_or((line.trim(), ""));
          let quantity = quantity.parse().map_err(|source| OrderError::Quantity {
              line: i + 1,
              source,
          })?;
          if !ITEMS.contains(&item) {
              return Err(OrderError::UnknownItem {
                  line: i + 1,
                  item: item.to_string(),
              });
          }
          lines.push((quantity, item.to_string()));
      }
      if lines.is_empty() {
          return Err(OrderError::Empty);
      }
      Ok(lines)
  }
  RS
  cargo build
```

```task
id: wrap-the-config-error
title: Wrap the config error
goal: |
  `~/lab/crates/launcher` has two error types. `ConfigError`, for loading the settings, is complete. `StartError`, one layer up, derives `Debug` and nothing else, and `start` unwraps and panics instead of returning it. Finish the layer:

  - `Display` for `StartError`: `could not load the settings` for `Config`, and `port {port} is reserved for the system` for `Reserved`
  - `Error` for `StartError`, whose `source` is the `ConfigError` in `Config`, and `None` for `Reserved`
  - `From<ConfigError>` for `StartError`, so that `start` can use `?` on `load_port`
  - `start` returns `Err(StartError::Reserved(port))` for a port below 1024, instead of panicking
hints:
  - "`ConfigError`'s own `Display` and `Error` impls, at the top of the file, have the shape `StartError`'s need."
  - "`impl From<ConfigError> for StartError { fn from(e: ConfigError) -> Self { StartError::Config(e) } }`."
  - "With the `From` impl, `let port = load_port(text)?;` replaces the `unwrap()`, and `return Err(StartError::Reserved(port));` the `panic!`."
folder: /home/learner/lab/crates/launcher
setup: |
  @include shared/custom-error-types.sh
checks:
  - name: start and StartError pass the tests
    run: |
      sy-test /home/learner/lab/crates/launcher <<'RS'
      use launcher::{start, ConfigError, StartError};
      use std::error::Error;

      #[test]
      fn a_good_port() {
          assert_eq!(start("name = demo\nport = 8080").unwrap(), 8080);
      }

      #[test]
      fn a_reserved_port() {
          let e = start("port = 80").unwrap_err();
          assert!(matches!(e, StartError::Reserved(80)));
          assert_eq!(e.to_string(), "port 80 is reserved for the system");
          assert!(e.source().is_none());
      }

      #[test]
      fn a_bad_port_is_wrapped() {
          let e = start("port = eighty").unwrap_err();
          assert!(matches!(e, StartError::Config(ConfigError::BadPort(_))));
          assert_eq!(e.to_string(), "could not load the settings");
          let source = e.source().expect("the config error should be the source");
          assert_eq!(source.to_string(), "bad port");
          let root = source.source().expect("a bad port should have the parse error as its source");
          assert_eq!(root.to_string(), "invalid digit found in string");
      }

      #[test]
      fn no_port_is_wrapped_too() {
          let e = start("name = demo").unwrap_err();
          assert_eq!(e.source().map(|s| s.to_string()), Some("no port set".to_string()));
      }

      #[test]
      fn from_wraps_a_config_error() {
          assert!(matches!(
              StartError::from(ConfigError::NoPort),
              StartError::Config(ConfigError::NoPort)
          ));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/launcher
    expect: ok
solution: |
  cd /home/learner/lab/crates/launcher
  cat > src/lib.rs <<'RS'
  use std::error::Error;
  use std::fmt;
  use std::num::ParseIntError;

  /// Why the settings couldn't be loaded.
  #[derive(Debug)]
  pub enum ConfigError {
      /// The port isn't a number from 0 to 65535.
      BadPort(ParseIntError),
      /// The settings set no port.
      NoPort,
  }

  impl fmt::Display for ConfigError {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          match self {
              ConfigError::BadPort(_) => write!(f, "bad port"),
              ConfigError::NoPort => write!(f, "no port set"),
          }
      }
  }

  impl Error for ConfigError {
      fn source(&self) -> Option<&(dyn Error + 'static)> {
          match self {
              ConfigError::BadPort(e) => Some(e),
              ConfigError::NoPort => None,
          }
      }
  }

  /// The port in settings text such as `"name = demo\nport = 8080"`.
  pub fn load_port(text: &str) -> Result<u16, ConfigError> {
      for line in text.lines() {
          if let Some(value) = line.strip_prefix("port =") {
              return value.trim().parse().map_err(ConfigError::BadPort);
          }
      }
      Err(ConfigError::NoPort)
  }

  /// Why the server couldn't start.
  #[derive(Debug)]
  pub enum StartError {
      /// The settings couldn't be loaded.
      Config(ConfigError),
      /// The port is below 1024, which only the system may use.
      Reserved(u16),
  }

  impl fmt::Display for StartError {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          match self {
              StartError::Config(_) => write!(f, "could not load the settings"),
              StartError::Reserved(port) => write!(f, "port {port} is reserved for the system"),
          }
      }
  }

  impl Error for StartError {
      fn source(&self) -> Option<&(dyn Error + 'static)> {
          match self {
              StartError::Config(e) => Some(e),
              StartError::Reserved(_) => None,
          }
      }
  }

  impl From<ConfigError> for StartError {
      fn from(e: ConfigError) -> Self {
          StartError::Config(e)
      }
  }

  /// The port to listen on, from settings text.
  ///
  /// # Errors
  ///
  /// `StartError::Config` when the settings can't be loaded, and `StartError::Reserved` for a port
  /// below 1024.
  pub fn start(text: &str) -> Result<u16, StartError> {
      let port = load_port(text)?;
      if port < 1024 {
          return Err(StartError::Reserved(port));
      }
      Ok(port)
  }
  RS
  cargo build
```

```task
id: list-the-causes
title: List the causes
goal: |
  `~/lab/crates/causes` is a library whose `describe(error)` should report an error and every error under it, one to a line. It prints only the error itself. Walk the chain of sources, so that an error with two levels under it gives:

  ```
  error: could not finish the export
  caused by: could not save the file
  caused by: disk full
  ```

  The lines are joined with `\n`, with none after the last.
hints:
  - "`error.source()` is the error one level down, an `Option<&dyn Error>`."
  - "`let mut source = error.source();` and `while let Some(cause) = source { …; source = cause.source(); }` visits each one in turn."
  - "Push each line onto the `String` with `report.push_str(&format!(\"\\ncaused by: {cause}\"));`, or collect the lines in a `Vec` and `join(\"\\n\")` them."
folder: /home/learner/lab/crates/causes
setup: |
  @include shared/custom-error-types.sh
checks:
  - name: describe passes the tests
    run: |
      sy-test /home/learner/lab/crates/causes <<'RS'
      use causes::describe;
      use std::error::Error;
      use std::fmt;

      #[derive(Debug)]
      struct DiskFull;

      impl fmt::Display for DiskFull {
          fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
              write!(f, "disk full")
          }
      }

      impl Error for DiskFull {}

      #[derive(Debug)]
      struct SaveError(DiskFull);

      impl fmt::Display for SaveError {
          fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
              write!(f, "could not save the file")
          }
      }

      impl Error for SaveError {
          fn source(&self) -> Option<&(dyn Error + 'static)> {
              Some(&self.0)
          }
      }

      #[derive(Debug)]
      struct ExportError(SaveError);

      impl fmt::Display for ExportError {
          fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
              write!(f, "could not finish the export")
          }
      }

      impl Error for ExportError {
          fn source(&self) -> Option<&(dyn Error + 'static)> {
              Some(&self.0)
          }
      }

      #[test]
      fn an_error_with_no_source() {
          assert_eq!(describe(&DiskFull), "error: disk full");
      }

      #[test]
      fn one_level_down() {
          assert_eq!(describe(&SaveError(DiskFull)), "error: could not save the file\ncaused by: disk full");
      }

      #[test]
      fn two_levels_down() {
          assert_eq!(
              describe(&ExportError(SaveError(DiskFull))),
              "error: could not finish the export\ncaused by: could not save the file\ncaused by: disk full"
          );
      }

      #[test]
      fn a_standard_library_error() {
          let e = "x".parse::<u8>().unwrap_err();
          assert_eq!(describe(&e), "error: invalid digit found in string");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/causes
    expect: ok
solution: |
  cd /home/learner/lab/crates/causes
  cat > src/lib.rs <<'RS'
  use std::error::Error;

  /// A report of `error` and the errors under it, one to a line: `error: ` and the error's message,
  /// then `caused by: ` and the message of its source, of that error's source, and so on to the
  /// bottom.
  pub fn describe(error: &dyn Error) -> String {
      let mut report = format!("error: {error}");
      let mut source = error.source();
      while let Some(cause) = source {
          report.push_str(&format!("\ncaused by: {cause}"));
          source = cause.source();
      }
      report
  }
  RS
  cargo build
```
