---
id: panic-or-result
title: "To panic! or not to panic!"
summary: "Lessons 1 to 6 showed how to panic and how to return an error. This lesson is about which one to choose: `Result` by default, `unwrap` and `expect` in examples, prototypes and tests and where the code knows more than the compiler, a panic for a caller that breaks a function's contract, documented in a `# Panics` section and pointed at the caller with `#[track_caller]`, and a type with a private field that carries a rule, so that the rule is checked once."
minutes: 40
objectives:
  - Return `Result` by default from a function that can fail, and leave the choice to panic to its caller
  - Use `unwrap` and `expect` in examples, prototypes and tests, and `expect` with the reason where the code knows more than the compiler
  - Panic when a caller breaks a function's contract, document it in a `# Panics` section, and offer a checked version that returns `Option` or `Result`
  - Return `Result` for failures that a correct program meets, such as text a user typed
  - Put a rule in a type with a private field, so that the functions that take the type need no checks
sources:
  - title: The Rust Programming Language, To panic! or Not to panic!
    url: https://doc.rust-lang.org/book/ch09-03-to-panic-or-not-to-panic.html
  - title: The Rust Programming Language, Using Result<T, E> in Tests
    url: https://doc.rust-lang.org/book/ch11-01-writing-tests.html#using-resultt-e-in-tests
  - title: The standard library, Vec::remove
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#method.remove
  - title: Clippy, missing_panics_doc
    url: https://rust-lang.github.io/rust-clippy/master/index.html#missing_panics_doc
  - title: Rust API Guidelines, Function docs include error, panic, and safety considerations
    url: https://rust-lang.github.io/api-guidelines/documentation.html#c-failure
  - title: The Rust Reference, The track_caller attribute
    url: https://doc.rust-lang.org/reference/attributes/codegen.html#the-track_caller-attribute
  - title: The standard library, NonZero
    url: https://doc.rust-lang.org/std/num/struct.NonZero.html
resources:
  - title: The Rust Programming Language, Encoding States and Behavior as Types
    url: https://doc.rust-lang.org/book/ch18-03-oo-design-patterns.html#encoding-states-and-behavior-as-types
    kind: book
    note: "The Book's longer example of a rule in the types: a blog post whose draft, review and published states are three types, so that publishing a draft that wasn't reviewed doesn't compile."
  - title: Clippy, unwrap_used
    url: https://rust-lang.github.io/rust-clippy/master/index.html#unwrap_used
    kind: tool
    note: "A lint, off by default, that flags every `unwrap` on an `Option` or a `Result`, for a program that has decided to handle or `expect` every one."
---

## Result by default

Lessons 1 to 6 showed the two ways a function can fail: it can panic, or it can return an `Err`. The Book's chapter on choosing between them starts from what each one leaves the caller: "When code panics, there’s no way to recover. You could call panic! for any error situation, whether there’s a possible way to recover or not, but then you’re making the decision that a situation is unrecoverable on behalf of the calling code. When you choose to return a Result value, you give the calling code options."

A package, `choices`, reads ages two ways: `age` returns a `Result`, and `age_or_panic` panics:

```console runnable
$ cargo new choices
    Creating binary (application) `choices` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::num::ParseIntError;

fn age(text: &str) -> Result<u8, ParseIntError> {
    text.trim().parse()
}

fn age_or_panic(text: &str) -> u8 {
    text.trim().parse().expect("the age should be a number")
}

fn main() {
    for text in ["31", "forty", "7"] {
        match age(text) {
            Ok(age) => println!("{text}: {age}"),
            Err(e) => println!("{text}: skipped, {e}"),
        }
    }
    for text in ["31", "forty", "7"] {
        println!("{text}: {}", age_or_panic(text));
    }
}
$ cargo run -q
31: 31
forty: skipped, invalid digit found in string
7: 7
31: 31

thread 'main' (2617) panicked at src/main.rs:8:25:
the age should be a number: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The first loop calls `age`, and `main` decides what a bad age means: it skips `forty` and goes on to `7`.
- The second loop calls `age_or_panic`, which has already decided. The program stops at `forty`, and `7` is never read. The panic is at `src/main.rs:8:25`, the `expect` in `age_or_panic`, not in `main`.
- A caller of `age` can still panic: `age(text).expect("…")` is one call away. The Book: the calling code "could decide that an Err value in this case is unrecoverable, so it can call panic! and turn your recoverable error into an unrecoverable one. Therefore, returning Result is a good default choice when you’re defining a function that might fail."

The rest of this lesson is about where a panic is the better choice, and about a type that makes a check unnecessary.

## Examples, prototypes and tests

"In situations such as examples, prototype code, and tests, it’s more appropriate to write code that panics instead of returning a Result."

- In an example, error handling would hide the point: "a call to a method like unwrap that could panic is meant as a placeholder for the way you’d want your application to handle errors, which can differ based on what the rest of your code is doing."
- In a prototype, the decision can wait: `unwrap` and `expect` "leave clear markers in your code for when you’re ready to make your program more robust." A search for `unwrap(` finds them all.
- In a test, a panic is how the test fails: "If a method call fails in a test, you’d want the whole test to fail, even if that method isn’t the functionality under test. Because panic! is how a test is marked as a failure, calling unwrap or expect is exactly what should happen."

A test can return a `Result` instead, and use `?`. A library, `ages`, has an `age` function and two tests of it, one written each way, and both given an age that isn't a number:

```console runnable
$ cargo new --lib ages
    Creating library `ages` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
use std::num::ParseIntError;

/// The age in `text`, a whole number of years.
pub fn age(text: &str) -> Result<u8, ParseIntError> {
    text.trim().parse()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn with_unwrap() {
        assert_eq!(age(" forty ").unwrap(), 40);
    }

    #[test]
    fn with_question_mark() -> Result<(), ParseIntError> {
        assert_eq!(age(" forty ")?, 40);
        Ok(())
    }
}
$ cargo test -q

running 2 tests
tests::with_question_mark --- FAILED
tests::with_unwrap --- FAILED

failures:

---- tests::with_question_mark stdout ----
Error: ParseIntError { kind: InvalidDigit }

---- tests::with_unwrap stdout ----

thread 'tests::with_unwrap' (2771) panicked at src/lib.rs:14:35:
called `Result::unwrap()` on an `Err` value: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::with_question_mark
    tests::with_unwrap

test result: FAILED. 0 passed; 2 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `with_question_mark` returns `Result<(), ParseIntError>`. The Book: "Writing tests so that they return a Result<T, E> enables you to use the question mark operator in the body of tests, which can be a convenient way to write tests that should fail if any operation within them returns an Err variant." Its output is the error with `Debug` after `Error:`, as for a `main` that returns one in lesson 3, and nothing says which line failed.
- `with_unwrap` panics, and the panic names the line: `src/lib.rs:14:35`, the `unwrap` in the test. In a test with several calls that can fail, that line is where to look first.
- "You can’t use the #[should_panic] annotation on tests that use Result<T, E>. To assert that an operation returns an Err variant, don’t use the question mark operator on the Result<T, E> value. Instead, use assert!(value.is_err())."
- `` error: test failed, to rerun pass `--lib` ``: the failing tests are the library's own, which `cargo test --lib` runs without the others. [[testing]] covers tests.

## When you know more than the compiler

"It would also be appropriate to call expect when you have some other logic that ensures that the Result will have an Ok value, but the logic isn’t something the compiler understands." The Book's example parses an address written into the program:

```console runnable
$ cat src/main.rs
use std::net::IpAddr;

fn main() {
    let home: IpAddr = "127.0.0.1"
        .parse()
        .expect("Hardcoded IP address should be valid");
    println!("home is {home}");
}
$ cargo run -q
home is 127.0.0.1
```

- `"127.0.0.1".parse()` returns a `Result`, as every `parse` does: "having a hardcoded, valid string doesn’t change the return type of the parse method: We still get a Result value, and the compiler will still make us handle the Result as if the Err variant is a possibility because the compiler isn’t smart enough to see that this string is always a valid IP address."
- Anyone reading the code can see that the string is valid, so the `Err` can't happen while the string stays as it is. "If you can ensure by manually inspecting the code that you’ll never have an Err variant, it’s perfectly acceptable to call expect and document the reason you think you’ll never have an Err variant in the argument text."
- The message is the reason, worded as what should be true, as lesson 2 recommended. It also marks the line to change if the address ever comes from somewhere else: "Mentioning the assumption that this IP address is hardcoded will prompt us to change expect to better error-handling code if, in the future, we need to get the IP address from some other source instead."

If the reasoning is wrong, the panic says so the first time the program runs. A typo, `l` for `1`:

```console runnable
$ cat src/main.rs
use std::net::IpAddr;

fn main() {
    let home: IpAddr = "127.0.0.l"
        .parse()
        .expect("Hardcoded IP address should be valid");
    println!("home is {home}");
}
$ cargo run -q

thread 'main' (2809) panicked at src/main.rs:6:10:
Hardcoded IP address should be valid: AddrParseError(Ip)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The panic is at `src/main.rs:6:10`, the `expect`. The message is the assumption that broke, then the error with `Debug`: `AddrParseError(Ip)`, text that isn't an IP address.
- No input causes this panic, and none avoids it: every run panics until the string is fixed. It is a bug in the program, which is what a panic is for.

## Contracts

A panic is also right when a caller breaks a function's rules. The Book: "It’s advisable to have your code panic when it’s possible that your code could end up in a bad state. In this context, a bad state is when some assumption, guarantee, contract, or invariant has been broken, such as when invalid values, contradictory values, or missing values are passed to your code, plus one or more of the following:"

- "The bad state is something that is unexpected, as opposed to something that will likely happen occasionally, like a user entering data in the wrong format."
- "Your code after this point needs to rely on not being in this bad state, rather than checking for the problem at every step."
- "There’s not a good way to encode this information in the types you use."

"Functions often have contracts: Their behavior is only guaranteed if the inputs meet particular requirements. Panicking when the contract is violated makes sense because a contract violation always indicates a caller-side bug, and it’s not a kind of error you want the calling code to have to explicitly handle." The standard library has both kinds of function:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![10, 20, 30];
    println!("v.get(5): {:?}", v.get(5));
    println!("7u8.checked_add(250): {:?}", 7u8.checked_add(250));
    println!("u8::try_from(300): {:?}", u8::try_from(300));
    v.remove(5);
}
$ cargo run -q
v.get(5): None
7u8.checked_add(250): None
u8::try_from(300): Err(TryFromIntError(PosOverflow))

thread 'main' (2840) panicked at src/main.rs:6:7:
removal index (is 5) should be < len (is 3)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `v.get(5)`, `checked_add` and `u8::try_from` are for a caller that doesn't know whether its value is good: each returns `None` or an `Err`, and the caller decides. [[collections]] showed `get` beside indexing, which panics.
- `v.remove(5)` panics. Its contract is in its docs: "Panics if index is out of bounds." The caller has the vector's length, so an index past it is the caller's bug, and the message gives both numbers.
- The panic is at `src/main.rs:6:7`, the call to `remove` in `main`, not a line in the standard library. An attribute does that, below.

## A contract of your own

A library, `ratio`, has a fraction type whose denominator must not be zero. `new` checks it with `assert!`, which panics with the message when its condition is false. Clippy has a lint for a public function that can panic without saying so in its docs. The lint is in the `pedantic` group, which is off by default, and `-W` turns it on, as a warning, for one run:

```console runnable
$ cargo new --lib ratio
    Creating library `ratio` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
/// A fraction, `numerator / denominator`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Ratio {
    numerator: i64,
    denominator: i64,
}

impl Ratio {
    /// The fraction `numerator / denominator`.
    pub fn new(numerator: i64, denominator: i64) -> Ratio {
        assert!(denominator != 0, "a ratio's denominator must not be zero");
        Ratio {
            numerator,
            denominator,
        }
    }
}
$ cargo clippy -q -- -W clippy::missing_panics_doc
warning: docs for function which may panic missing `# Panics` section
  --> src/lib.rs:10:5
   |
10 |     pub fn new(numerator: i64, denominator: i64) -> Ratio {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
note: first possible panic found here
  --> src/lib.rs:11:9
   |
11 |         assert!(denominator != 0, "a ratio's denominator must not be zero");
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_panics_doc
   = note: requested on the command line with `-W clippy::missing-panics-doc`
```

- `` docs for function which may panic missing `# Panics` section ``. The lint's docs: "Checks the doc comments of publicly visible functions that may panic and warns if there is no # Panics section." Its reason: "Documenting the scenarios in which panicking occurs can help callers who do not want to panic to avoid those situations."
- `note: first possible panic found here` points at the `assert!`. A `panic!`, an `unwrap` or an `expect` counts as well.
- `` = note: requested on the command line with `-W clippy::missing-panics-doc` ``: the lint is on because the command asked for it. The note spells it with `-`, and either spelling works.

The fix is a `# Panics` section: a heading in the doc comment, and a line that says when. The Rust API Guidelines ask for the same: "Panic conditions should be documented in a "Panics" section." The same guideline asks for the `# Errors` sections that the solutions in lessons 3 to 6 have: "Error conditions should be documented in an "Errors" section." A second constructor, `checked_new`, is for a caller that doesn't know whether its denominator is zero, as `get` is beside indexing:

```console runnable
$ cat src/lib.rs
/// A fraction, `numerator / denominator`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Ratio {
    numerator: i64,
    denominator: i64,
}

impl Ratio {
    /// The fraction `numerator / denominator`.
    ///
    /// # Panics
    ///
    /// Panics if `denominator` is zero. `Ratio::checked_new` returns `None` instead.
    pub fn new(numerator: i64, denominator: i64) -> Ratio {
        assert!(denominator != 0, "a ratio's denominator must not be zero");
        Ratio {
            numerator,
            denominator,
        }
    }

    /// The fraction `numerator / denominator`, or `None` if `denominator` is zero.
    pub fn checked_new(numerator: i64, denominator: i64) -> Option<Ratio> {
        if denominator == 0 {
            return None;
        }
        Some(Ratio {
            numerator,
            denominator,
        })
    }
}
$ cargo clippy -q -- -W clippy::missing_panics_doc
$ cat src/main.rs
use ratio::Ratio;

fn main() {
    println!("{:?}", Ratio::checked_new(3, 4));
    println!("{:?}", Ratio::checked_new(1, 0));
    println!("{:?}", Ratio::new(1, 0));
}
$ cargo run -q
Some(Ratio { numerator: 3, denominator: 4 })
None

thread 'main' (2933) panicked at src/lib.rs:15:9:
a ratio's denominator must not be zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- Clippy prints nothing: the panic is documented.
- `checked_new(1, 0)` is `None`, and `new(1, 0)` panics with the `assert!`'s message.
- The panic is at `src/lib.rs:15:9`, the `assert!` in `new`. The mistake is in `main`, which passed the 0, but the location is in the library.

`Vec::remove` pointed at its caller because it is marked `#[track_caller]`. The Reference: "Applying the attribute to a function f allows code within f to get a hint of the Location of the “topmost” tracked call that led to f’s invocation." A panic reports that location, so a function that panics for its caller's mistakes can name the caller's line:

```console runnable
$ cat src/lib.rs
/// A fraction, `numerator / denominator`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Ratio {
    numerator: i64,
    denominator: i64,
}

impl Ratio {
    /// The fraction `numerator / denominator`.
    ///
    /// # Panics
    ///
    /// Panics if `denominator` is zero. `Ratio::checked_new` returns `None` instead.
    #[track_caller]
    pub fn new(numerator: i64, denominator: i64) -> Ratio {
        assert!(denominator != 0, "a ratio's denominator must not be zero");
        Ratio {
            numerator,
            denominator,
        }
    }

    …
}
$ cargo run -q
Some(Ratio { numerator: 3, denominator: 4 })
None

thread 'main' (4190) panicked at src/main.rs:6:22:
a ratio's denominator must not be zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `…` stands for `checked_new`, as above.
- The panic is now at `src/main.rs:6:22`, the call `Ratio::new(1, 0)` in `main`, where the 0 came from.

## Expected failures

Each panic so far marks a bug: an example's shortcut, a typo in the program's own text, a caller that broke a contract. A failure that happens to a correct program is different: "However, when failure is expected, it’s more appropriate to return a Result than to make a panic! call. Examples include a parser being given malformed data or an HTTP request returning a status that indicates you have hit a rate limit. In these cases, returning a Result indicates that failure is an expected possibility that the calling code must decide how to handle."

- A user typing `forty` for an age is expected, and so are a missing file, a full disk and a network that is down. None of them is a bug in the program, and the program should report each one and carry on or stop cleanly.
- Even a caller's bad values are better returned as an error, where the library can: "If someone calls your code and passes in values that don’t make sense, it’s best to return an error if you can so that the user of the library can decide what they want to do in that case. However, in cases where continuing could be insecure or harmful, the best choice might be to call panic! and alert the person using your library to the bug in their code so that they can fix it during development."
- Safety is the strongest case for a panic: "When your code performs an operation that could put a user at risk if it’s called using invalid values, your code should verify the values are valid first and panic if the values aren’t valid." The Book's example is an index: "This is the main reason the standard library will call panic! if you attempt an out-of-bounds memory access: Trying to access memory that doesn’t belong to the current data structure is a common security problem."

## A type that carries the rule

A rule checked in every function that needs it is repeated, and each check is one more panic or error to document. The Book: "Fortunately, you can use Rust’s type system (and thus the type checking done by the compiler) to do many of the checks for you. If your function has a particular type as a parameter, you can proceed with your code’s logic knowing that the compiler has already ensured that you have a valid value." A `u32` can't be negative, and a value that isn't an `Option` can't be missing.

The Book's example is a guess from 1 to 100, `Guess`. `Guess::new` checks the range, and the field is private, so `new` is the only way to make one. Here it is in a module, `guessing`, in `main.rs`, with a `main` that tries to make a `Guess` without `new`:

```console runnable
$ cargo new guessing
    Creating binary (application) `guessing` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
mod guessing {
    pub struct Guess {
        value: i32,
    }

    impl Guess {
        pub fn new(value: i32) -> Guess {
            if value < 1 || value > 100 {
                panic!("Guess value must be between 1 and 100, got {value}.");
            }

            Guess { value }
        }

        pub fn value(&self) -> i32 {
            self.value
        }
    }
}

use guessing::Guess;

fn main() {
    let guess = Guess::new(42);
    let cheat = Guess { value: 200 };
    println!("you guessed {} and {}", guess.value(), cheat.value());
}
$ cargo build -q
error[E0451]: field `value` of struct `Guess` is private
  --> src/main.rs:25:25
   |
25 |     let cheat = Guess { value: 200 };
   |                         ^^^^^ private field

For more information about this error, try `rustc --explain E0451`.
error: could not compile `guessing` (bin "guessing") due to 1 previous error
```

- [E0451](https://doc.rust-lang.org/error_codes/E0451.html), "field `value` of struct `Guess` is private": `main` is outside the module, so it can't name the field, and so it can't build a `Guess` with braces. [[modules-and-crates]] covered privacy.
- The Book, whose module is named `guessing_game`: "It’s important that the value field be private so that code using the Guess struct is not allowed to set value directly: Code outside the guessing_game module must use the Guess::new function to create an instance of Guess, thereby ensuring that there’s no way for a Guess to have a value that hasn’t been checked by the conditions in the Guess::new function."
- `value()` reads the field, so a caller loses nothing by its being private but the power to set it.

A function that takes a `Guess` needs no check of its own:

```console runnable
$ cat src/main.rs
mod guessing {
    …
}

use guessing::Guess;

fn report(guess: Guess) {
    println!("you guessed {}", guess.value());
}

fn main() {
    report(Guess::new(42));
    report(Guess::new(200));
}
$ cargo run -q
you guessed 42

thread 'main' (3012) panicked at src/main.rs:9:17:
Guess value must be between 1 and 100, got 200.
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `…` stands for the `guessing` module, as above.
- `report` takes a `Guess`, so the value is from 1 to 100: "A function that has a parameter or returns only numbers between 1 and 100 could then declare in its signature that it takes or returns a Guess rather than an i32 and wouldn’t need to do any additional checks in its body."
- `Guess::new(200)` breaks `new`'s contract, and panics at `src/main.rs:9:17`, the `panic!` in `new`. The Book: the panic "will alert the programmer who is writing the calling code that they have a bug they need to fix", and "The conditions in which Guess::new might panic should be discussed in its public-facing API documentation".

A number that a player types is different: a guess out of range is expected, not a bug. `Guess::parse` turns text into a `Guess`, and returns a `GuessError`, derived with thiserror, for text that isn't one:

```console runnable
$ cargo add thiserror
    Updating crates.io index
      Adding thiserror v2.0.21 to dependencies
             Features:
             + std
    Updating crates.io index
     Locking 6 packages to highest Rust 1.99.0 compatible versions
      Adding proc-macro2 v1.0.107
      Adding quote v1.0.47
      Adding syn v3.0.9
      Adding thiserror v2.0.21
      Adding thiserror-impl v2.0.21
      Adding unicode-ident v1.0.27
$ cat src/main.rs
mod guessing {
    use thiserror::Error;

    #[derive(Debug, Error)]
    pub enum GuessError {
        #[error("{0:?} is not a number")]
        NotANumber(String),
        #[error("{0} is not between 1 and 100")]
        OutOfRange(i32),
    }

    pub struct Guess {
        value: i32,
    }

    impl Guess {
        pub fn new(value: i32) -> Guess {
            if value < 1 || value > 100 {
                panic!("Guess value must be between 1 and 100, got {value}.");
            }

            Guess { value }
        }

        pub fn parse(text: &str) -> Result<Guess, GuessError> {
            let text = text.trim();
            let value: i32 = text
                .parse()
                .map_err(|_| GuessError::NotANumber(text.to_string()))?;
            if !(1..=100).contains(&value) {
                return Err(GuessError::OutOfRange(value));
            }
            Ok(Guess { value })
        }

        pub fn value(&self) -> i32 {
            self.value
        }
    }
}

use guessing::Guess;
use std::cmp::Ordering;

fn main() {
    let secret = Guess::new(57);
    for text in ["42", "forty-two", "200", "57"] {
        match Guess::parse(text) {
            Ok(guess) => match guess.value().cmp(&secret.value()) {
                Ordering::Less => println!("{text}: too small"),
                Ordering::Greater => println!("{text}: too big"),
                Ordering::Equal => println!("{text}: you win"),
            },
            Err(e) => println!("{text}: try again, {e}"),
        }
    }
}
$ cargo run -q
42: too small
forty-two: try again, "forty-two" is not a number
200: try again, 200 is not between 1 and 100
57: you win
```

- `cargo add thiserror` is lesson 6's. The `Adding` lines are the crates written to `Cargo.lock`, which this package already had from the builds above.
- `parse` checks what `new` checks, with `!(1..=100).contains(&value)` for the range, and returns an `Err` where `new` panics: `NotANumber` with the text, or `OutOfRange` with the number.
- `main` makes the secret with `new`: 57 is in the program, so a panic there would be a bug in it. The player's guesses go through `parse`, and each `Err` is a message and another try.
- `guess.value().cmp(&secret.value())` compares two `Guess`es with no check: both are known to be from 1 to 100. `cmp` returns an `Ordering`, `Less`, `Greater` or `Equal`.

The standard library has types like this. `NonZero<u32>` is "A value that is known not to equal zero.", and its `new` "Creates a non-zero if the given value is not zero.": it returns an `Option`, `None` for 0.

## Choosing

| The failure | What to use |
|---|---|
| One that a correct program meets: input from a user, a file, the network | `Result`, the default |
| One in an example, a prototype or a test | `unwrap` or `expect` |
| One that can't happen, for a reason the compiler can't see | `expect`, with the reason |
| A caller that broke the contract | a panic, a `# Panics` section, a checked version that returns `Option` or `Result`, and `#[track_caller]` |
| A rule that a type can hold | a type with a private field, checked where it is made |

Clippy can find the shortcuts a program has outgrown: `unwrap_used`, in the `restriction` group, flags every `unwrap`. Its docs say why it is off by default: "It is better to handle the None or Err case, or at least call .expect(_) with a more helpful message. Still, for a lot of quick-and-dirty code, unwrap is a good choice, which is why this lint is Allow by default."

## Check yourself

```quiz
id: default-result
question: "A library function reads a date from text. Which return type gives its callers the most choice?"
options:
  - text: "`Result<Date, DateError>`, so that each caller decides what bad text means"
    correct: true
  - text: "`Date`, with a panic and a clear message for bad text"
    why: "That decides for every caller that bad text is a bug. A caller reading what a user typed would have to check the text before calling."
  - text: "`Date`, with a default date for bad text"
    why: "No caller could tell a bad date from the default."
explain: "A caller that wants a panic can still `expect` the `Result`. The other way round isn't possible: a panic can't be turned back into an `Err`."
```

```quiz
id: tests-unwrap
question: "One failing test calls `age(\" forty \").unwrap()`. Another returns `Result<(), ParseIntError>` and calls `age(\" forty \")?`. What does the first test's output have that the second's doesn't?"
options:
  - text: "The file, line and column of the call that failed"
    correct: true
  - text: "The error, printed with `Debug`"
    why: "Both print it: `ParseIntError { kind: InvalidDigit }`, after the panic message or after `Error:`."
  - text: "The test's name"
    why: "`cargo test` prints every failing test's name, whichever way it failed."
explain: "A panic reports where it happened. An `Err` returned from a test is printed like one returned from `main`, without a location."
```

```quiz
id: expect-reason
question: "`let home: IpAddr = \"127.0.0.1\".parse().expect(\"Hardcoded IP address should be valid\");` Why is `expect` acceptable here?"
options:
  - text: "The string is in the program, so an `Err` can only come from a mistake in the code, and the message says why the code expects none"
    correct: true
  - text: "The compiler checks the string, so `parse` returns the address and not a `Result`"
    why: "`parse` returns a `Result` whatever the string is. The compiler doesn't look inside it."
  - text: "`expect` doesn't panic on an `Err` from `parse`"
    why: "It panics on any `Err`. A typo in the string panics on every run."
explain: "The Book: \"it’s perfectly acceptable to call expect and document the reason you think you’ll never have an Err variant in the argument text.\""
```

```quiz
id: contract-violation
question: "The docs of `Vec::remove(index)` say \"Panics if index is out of bounds.\" What does that make a call with an index past the end?"
options:
  - text: "A bug in the calling code, which it must fix"
    correct: true
  - text: "An error that the caller should handle with `match`"
    why: "`remove` returns the element, not a `Result`: there is no `Err` to match on. The panic says the caller broke the contract."
  - text: "A read of memory outside the vector"
    why: "`remove` checks the index on every call and panics before reading anything. That check is what keeps it safe."
explain: "A caller has the length, so it can keep its indexes in bounds. A contract that a caller can always keep is one whose violation is a bug."
```

```quiz
id: user-input
question: "A game reads a number from 1 to 100 that the player types. Which is right for that text?"
options:
  - text: "`Guess::parse`, which returns an `Err` that says what was wrong"
    correct: true
  - text: "`Guess::new(text.trim().parse().expect(\"the guess should be a number\"))`"
    why: "A typo isn't a bug in the program, and the panic would end the game on the first one."
  - text: "`Guess::new(text.trim().parse().unwrap_or(1))`"
    why: "The game would treat any typo as a guess of 1, and the player would never know."
explain: "Input from a user is expected to be wrong sometimes, so it gets a `Result`. `Guess::new`'s panic is for values the program chose itself."
```

```quiz
id: private-field
question: "Why is `Guess`'s `value` field private?"
options:
  - text: "So that code outside the module can only make a `Guess` with `Guess::new`, which checks the range"
    correct: true
  - text: "So that code outside the module can't read the value"
    why: "The public `value()` method reads it. Only setting it is limited to the module."
  - text: "So that `Guess` can derive `Copy`"
    why: "Privacy has nothing to do with `Copy`. A field's type decides whether a struct can be `Copy`."
explain: "With a public field, `Guess { value: 200 }` would compile, and a function taking a `Guess` couldn't trust its value."
```

```quiz
id: panics-doc
question: "`cargo clippy -- -W clippy::missing_panics_doc` warns about `Ratio::new`, which panics on a zero denominator. What fixes the warning?"
options:
  - text: "A `# Panics` section in the doc comment of `new`, which says when it panics"
    correct: true
  - text: "Replacing the `assert!` with `if denominator == 0 { panic!(…) }`"
    why: "Clippy finds a `panic!` as well: any panic in a public function needs the section."
  - text: "Adding a `checked_new` that returns an `Option`"
    why: "A checked version helps callers, but `new` still panics, and its docs still have to say when."
explain: "The API Guidelines: \"Panic conditions should be documented in a \"Panics\" section.\""
```

```command
id: clippy-panics-doc
question: Run Clippy on the package in the current folder, with the lint missing_panics_doc turned on as a warning.
accept: [cargo clippy -- -W clippy::missing_panics_doc]
pattern: '^cargo clippy( -q)? -- -W clippy::missing[_-]panics[_-]doc$'
placeholder: cargo clippy …
```

## Practice

```task
id: panic-and-say-so
title: Panic, and say so
goal: |
  `~/lab/crates/clock` is a library whose `Time::new(hour, minute)` makes a time of day on a 24-hour clock, which displays as `09:05`. It takes any two `u8`s, so `Time::new(25, 70)` displays as `25:70`. A time like that can only come from a bug in the calling code. Make `new` panic for it, and say so:

  - `Time::new` panics with `hour must be below 24, got {hour}` for an hour of 24 or more, and with `minute must be below 60, got {minute}` for a minute of 60 or more
  - its doc comment has a `# Panics` section, so that `cargo clippy -- -W clippy::missing_panics_doc` finds nothing to warn about
  - `Time::checked_new(hour, minute)` returns `Some` with the `Time`, or `None` where `new` would panic, for a caller whose numbers might be out of range
hints:
  - "`assert!(hour < 24, \"hour must be below 24, got {hour}\")` panics with the message when the condition is false, and the message can name the arguments."
  - "`# Panics` is a heading in the doc comment: `/// # Panics`, an empty `///`, then a line that says when it panics."
  - "`checked_new` checks both numbers itself, and returns `None` before anything can panic."
folder: /home/learner/lab/crates/clock
setup: |
  @include shared/panic-or-result.sh
checks:
  - name: Time passes the tests
    run: |
      sy-test /home/learner/lab/crates/clock <<'RS'
      use clock::Time;

      #[test]
      fn a_good_time() {
          assert_eq!(Time::new(9, 5).to_string(), "09:05");
          assert_eq!(Time::new(0, 0).to_string(), "00:00");
          assert_eq!(Time::new(23, 59).to_string(), "23:59");
      }

      #[test]
      #[should_panic(expected = "hour must be below 24, got 24")]
      fn hour_24_panics() {
          Time::new(24, 0);
      }

      #[test]
      #[should_panic(expected = "minute must be below 60, got 75")]
      fn minute_75_panics() {
          Time::new(12, 75);
      }

      #[test]
      fn checked_new() {
          assert_eq!(Time::checked_new(0, 0), Some(Time::new(0, 0)));
          assert_eq!(Time::checked_new(23, 59), Some(Time::new(23, 59)));
          assert_eq!(Time::checked_new(24, 0), None);
          assert_eq!(Time::checked_new(7, 60), None);
          assert_eq!(Time::checked_new(255, 255), None);
      }
      RS
    expect: ok
  - name: Clippy finds no panic without a Panics section
    run: cd /home/learner/lab/crates/clock && cargo clippy -q -- -W clippy::missing_panics_doc 2>&1 | grep -c 'Panics. section'
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/clock
    expect: ok
solution: |
  cd /home/learner/lab/crates/clock
  cat > src/lib.rs <<'RS'
  use std::fmt;

  /// A time of day, to the minute, on a 24-hour clock.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Time {
      hour: u8,
      minute: u8,
  }

  impl Time {
      /// The time `hour:minute`.
      ///
      /// # Panics
      ///
      /// Panics if `hour` is 24 or more, or `minute` is 60 or more. `Time::checked_new` returns
      /// `None` instead.
      pub fn new(hour: u8, minute: u8) -> Time {
          assert!(hour < 24, "hour must be below 24, got {hour}");
          assert!(minute < 60, "minute must be below 60, got {minute}");
          Time { hour, minute }
      }

      /// The time `hour:minute`, or `None` if `hour` is 24 or more, or `minute` is 60 or more.
      pub fn checked_new(hour: u8, minute: u8) -> Option<Time> {
          if hour < 24 && minute < 60 {
              Some(Time { hour, minute })
          } else {
              None
          }
      }
  }

  impl fmt::Display for Time {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "{:02}:{:02}", self.hour, self.minute)
      }
  }
  RS
  cargo build
```

```task
id: a-type-for-the-rule
title: A type for the rule
goal: |
  `~/lab/crates/percent` is a library whose `discounted(price, percent)` and `share(total, percent)` take a percentage as a `u8`, and each one checks with `assert!` that it is 100 or less. Give the rule a type, so that the functions need no checks:

  - `Percent`, which derives `Debug`, `Clone` and `Copy`, and whose field is private
  - `Percent::new(value)`, which returns `Err(PercentError(value))` for a value over 100 and the `Percent` otherwise, and a `value()` method, which returns the percentage as a `u8`
  - `discounted` and `share` take a `Percent` in place of the `u8`, and have no `assert!` left
hints:
  - "`pub struct Percent { value: u8 }`: with no `pub` on the field, code outside the crate can't build a `Percent` with braces, and has to call `Percent::new`."
  - "`new` returns `Result<Percent, PercentError>`: a percentage often comes from a user, such as a discount typed into a form, so one over 100 is expected now and then."
  - "`percent.value()` gives the `u8` back for the arithmetic: `u64::from(percent.value())`."
folder: /home/learner/lab/crates/percent
setup: |
  @include shared/panic-or-result.sh
checks:
  - name: Percent and the functions pass the tests
    run: |
      sy-test /home/learner/lab/crates/percent <<'RS'
      use percent::{Percent, PercentError, discounted, share};

      #[test]
      fn new_checks_the_range() {
          assert_eq!(Percent::new(0).unwrap().value(), 0);
          assert_eq!(Percent::new(100).unwrap().value(), 100);
          assert_eq!(Percent::new(101).unwrap_err(), PercentError(101));
          assert_eq!(Percent::new(255).unwrap_err().to_string(), "255% is over 100%");
      }

      #[test]
      fn the_functions_take_a_percent() {
          let p = Percent::new(20).unwrap();
          assert_eq!(discounted(250, p), 200);
          assert_eq!(share(250, p), 50);
          assert_eq!(discounted(99, Percent::new(100).unwrap()), 0);
          assert_eq!(share(99, Percent::new(0).unwrap()), 0);
      }
      RS
    expect: ok
  - name: No assert! is left
    run: grep -c 'assert!' /home/learner/lab/crates/percent/src/lib.rs
    expect: "0"
  - name: The field of Percent is private
    run: grep -c -E 'struct Percent *\(pub |^ *pub [a-z_]+ *:' /home/learner/lab/crates/percent/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/percent
    expect: ok
solution: |
  cd /home/learner/lab/crates/percent
  cat > src/lib.rs <<'RS'
  use thiserror::Error;

  /// A percentage over 100.
  #[derive(Debug, PartialEq, Eq, Error)]
  #[error("{0}% is over 100%")]
  pub struct PercentError(pub u8);

  /// A percentage, from 0 to 100.
  #[derive(Debug, Clone, Copy)]
  pub struct Percent {
      value: u8,
  }

  impl Percent {
      /// The percentage `value`.
      ///
      /// # Errors
      ///
      /// `value` is over 100.
      pub fn new(value: u8) -> Result<Percent, PercentError> {
          if value > 100 {
              return Err(PercentError(value));
          }
          Ok(Percent { value })
      }

      /// The percentage, from 0 to 100.
      pub fn value(&self) -> u8 {
          self.value
      }
  }

  /// `price` with `percent` off, rounded down.
  pub fn discounted(price: u64, percent: Percent) -> u64 {
      price - price * u64::from(percent.value()) / 100
  }

  /// `percent` of `total`, rounded down.
  pub fn share(total: u64, percent: Percent) -> u64 {
      total * u64::from(percent.value()) / 100
  }
  RS
  cargo build
```

```task
id: sort-the-unwraps
title: Sort the unwraps
goal: |
  `~/lab/crates/rates` is a library with two ways to get exchange rates: `default_rates()` reads the rates in `DEFAULTS`, a constant in the program, and `parse_rate(text)` reads one rate that a user typed, such as `USD=1.08`. Both end in `unwrap`, so a typo panics. `RateError` has a variant for each mistake a user can make. Decide which failures are bugs and which are expected:

  - `parse_rate` returns `Result<(String, f64), RateError>`: `NoEquals` with the text for a line with no `=`, and `BadRate` for a rate that isn't a number
  - `default_rates` still returns the `HashMap`, and says with `expect` why `DEFAULTS` can't fail
  - no `unwrap()` is left
hints:
  - "`split_once('=')` returns an `Option`. `.ok_or_else(|| RateError::NoEquals(text.to_string()))?` turns its `None` into the error and returns it."
  - "`BadRate` holds a `#[from] ParseFloatError`, so `?` on the `parse()` converts the error."
  - "`DEFAULTS` is text in the program: a bad line in it would be a bug to fix in the code, not an error for a caller. `parse_rate(line).expect(\"…should…\")` in the `map`."
folder: /home/learner/lab/crates/rates
setup: |
  @include shared/panic-or-result.sh
checks:
  - name: The rates pass the tests
    run: |
      sy-test /home/learner/lab/crates/rates <<'RS'
      use rates::{RateError, default_rates, parse_rate};

      #[test]
      fn the_defaults() {
          let rates = default_rates();
          assert_eq!(rates.len(), 3);
          assert_eq!(rates["USD"], 1.08);
      }

      #[test]
      fn a_good_line() {
          assert_eq!(parse_rate("JPY = 161.5").unwrap(), ("JPY".to_string(), 161.5));
      }

      #[test]
      fn no_equals() {
          let e = parse_rate("JPY 161.5").unwrap_err();
          assert!(matches!(e, RateError::NoEquals(_)));
          assert_eq!(e.to_string(), "\"JPY 161.5\" has no `=`");
      }

      #[test]
      fn a_bad_rate() {
          let e = parse_rate("JPY=lots").unwrap_err();
          assert!(matches!(e, RateError::BadRate(_)));
          assert_eq!(e.to_string(), "the rate is not a number");
      }
      RS
    expect: ok
  - name: No unwrap() is left
    run: grep -c 'unwrap()' /home/learner/lab/crates/rates/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/rates
    expect: ok
solution: |
  cd /home/learner/lab/crates/rates
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;
  use std::num::ParseFloatError;
  use thiserror::Error;

  /// The exchange rates the program starts with, one `CODE=rate` to a line.
  pub const DEFAULTS: &str = "EUR=1.0\nUSD=1.08\nGBP=0.86";

  /// Why a line isn't a rate.
  #[derive(Debug, Error)]
  pub enum RateError {
      /// The line has no `=` between the code and the rate.
      #[error("{0:?} has no `=`")]
      NoEquals(String),
      /// The rate isn't a number.
      #[error("the rate is not a number")]
      BadRate(#[from] ParseFloatError),
  }

  /// The rates in `DEFAULTS`, by currency code.
  pub fn default_rates() -> HashMap<String, f64> {
      DEFAULTS
          .lines()
          .map(|line| parse_rate(line).expect("every line of DEFAULTS should be a valid rate"))
          .collect()
  }

  /// The currency code and the rate in a line such as `USD=1.08`, which a user typed.
  ///
  /// # Errors
  ///
  /// The line has no `=`, or the rate isn't a number.
  pub fn parse_rate(text: &str) -> Result<(String, f64), RateError> {
      let (code, rate) = text
          .split_once('=')
          .ok_or_else(|| RateError::NoEquals(text.to_string()))?;
      Ok((code.trim().to_string(), rate.trim().parse()?))
  }
  RS
  cargo build
```
