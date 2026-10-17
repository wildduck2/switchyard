---
id: invariants-and-privacy
title: Invariants and privacy
summary: "An invariant is a rule every value of a type keeps, such as `low <= high` for a range. Public fields let any code break it. Put the struct in a module, keep its fields private, and let a checking constructor, getters and checked setters be the only way in; read E0603, E0451, E0616, E0624 and E0423 when code reaches past them. Then choose whether a struct owns its data or borrows it, and read E0597 when a borrowing struct outlives what it borrows."
minutes: 35
objectives:
  - Say what an invariant is, and show how public fields let any code break one
  - Put a struct in a module, and read the privacy errors E0603, E0451, E0616, E0624 and E0423
  - Keep an invariant with a checking constructor, getters and checked setters, named as Rust code names them
  - Decide whether a struct owns its data or borrows it, and read E0597 when a borrowing struct outlives its data
sources:
  - title: The Rust Programming Language, 5.1 Defining and Instantiating Structs
    url: https://doc.rust-lang.org/book/ch05-01-defining-structs.html
  - title: The Rust Programming Language, 9.3 To panic! or Not to panic!
    url: https://doc.rust-lang.org/book/ch09-03-to-panic-or-not-to-panic.html
  - title: The Rust Reference, Visibility and privacy
    url: https://doc.rust-lang.org/reference/visibility-and-privacy.html
resources:
  - title: Rust API Guidelines, Future proofing
    url: https://rust-lang.github.io/api-guidelines/future-proofing.html
    kind: reference
    note: "C-STRUCT-PRIVATE: when a field may be public and when to hide it behind methods."
  - title: Rust API Guidelines, Naming
    url: https://rust-lang.github.io/api-guidelines/naming.html
    kind: reference
    note: "C-GETTER: getters are named after the field, without `get_`, and the few exceptions."
---

## An invariant, and how to break one

An **invariant** is a rule that every value of a type keeps. A `Range` from `low` to `high` should never have `low` above `high`, and its `len` method relies on that. Nothing stops `main` from building one that breaks the rule. The examples run in the `structs` package: `cd ~/lab/structs`, or `cargo new structs` in `~/lab` if it is not there.

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Range {
    low: u32,
    high: u32,
}

impl Range {
    fn len(&self) -> u32 {
        self.high - self.low
    }
}

fn main() {
    let ok = Range { low: 3, high: 10 };
    println!("{ok:?} has length {}", ok.len());
    let bad = Range { low: 10, high: 3 };
    println!("{bad:?} has length {}", bad.len());
}
$ cargo run -q
Range { low: 3, high: 10 } has length 7

thread 'main' (1738) panicked at src/main.rs:9:9:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The first range is fine. The second has `low` 10 and `high` 3, so `len` computes `3 - 10` in `u32`, and the result is below zero, which a `u32` cannot hold. A debug build checks for overflow and panics, "attempt to subtract with overflow", at `src/main.rs:9:9`: inside `len`, far from the line that built the bad value. A release build does not check, as [[common-concepts]] showed:

```console runnable
$ cargo run -q --release
Range { low: 3, high: 10 } has length 7
Range { low: 10, high: 3 } has length 4294967289
```

4294967289 is `3 - 10` wrapped around, 2³² − 7, and the program carries on with a length that is nonsense. The Book calls this a bad state, "when some assumption, guarantee, contract, or invariant has been broken, such as when invalid values, contradictory values, or missing values are passed to your code".

The fix is to make the bad value impossible to build: every `Range` comes from one function that checks, and no other code may set the fields. Rust's privacy rules do that, but they work per module, and so far every program has been a single module.

## Privacy is per module

The fields of that `Range` have no `pub`, so they are private, and `main` set them anyway. The Reference: "If an item is private, it may be accessed by the current module and its descendants." `main` and `Range` are both in the crate's root module, `src/main.rs`, so privacy never stood in the way.

`mod NAME { … }` makes a module inside the file. Everything in it is private to it unless marked `pub`. Modules in full are in [[modules-and-crates]]; here a module is a fence around a type. A private struct cannot even be named outside its module:

```console runnable
$ cat src/main.rs
mod range {
    #[derive(Debug)]
    struct Range {
        low: u32,
        high: u32,
    }
}

fn main() {
    let r = range::Range { low: 3, high: 10 };
    println!("{r:?}");
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0603]: struct `Range` is private
  --> src/main.rs:10:20
   |
10 |     let r = range::Range { low: 3, high: 10 };
   |                    ^^^^^ private struct
   |
note: the struct `Range` is defined here
  --> src/main.rs:3:5
   |
 3 |     struct Range {
   |     ^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0603](https://doc.rust-lang.org/error_codes/E0603.html), "struct `Range` is private". `range::Range` is a path: the module `range`, then the struct in it. `pub struct` makes the struct visible, but each field stays private unless it is `pub` as well; the Reference's own example declares "a public struct with a private field". A struct literal names every field, and outside the module it cannot name a private one:

```console runnable
$ cat src/main.rs
mod range {
    #[derive(Debug)]
    pub struct Range {
        low: u32,
        high: u32,
    }

    impl Range {
        pub fn len(&self) -> u32 {
            self.high - self.low
        }
    }
}

fn main() {
    let r = range::Range { low: 10, high: 3 };
    println!("{r:?} has length {}", r.len());
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0451]: fields `low` and `high` of struct `range::Range` are private
  --> src/main.rs:16:28
   |
16 |     let r = range::Range { low: 10, high: 3 };
   |                            ^^^      ^^^^ private field
   |                            |
   |                            private field

For more information about this error, try `rustc --explain E0451`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0451](https://doc.rust-lang.org/error_codes/E0451.html), "fields `low` and `high` of struct `range::Range` are private", pointing at each. This is the fence: `main` can no longer build `Range { low: 10, high: 3 }`.

## A constructor that checks

With the fields private, the module has to offer a way to build a `Range`. A public associated function, by convention `new`, checks its arguments and refuses bad ones:

```console runnable
$ cat src/main.rs
mod range {
    #[derive(Debug)]
    pub struct Range {
        low: u32,
        high: u32,
    }

    impl Range {
        pub fn new(low: u32, high: u32) -> Range {
            assert!(low <= high, "low {low} is above high {high}");
            Range { low, high }
        }

        pub fn len(&self) -> u32 {
            self.high - self.low
        }
    }
}

use range::Range;

fn main() {
    let ok = Range::new(3, 10);
    println!("{ok:?} has length {}", ok.len());
    let bad = Range::new(10, 3);
    println!("{bad:?} has length {}", bad.len());
}
$ cargo run -q
Range { low: 3, high: 10 } has length 7

thread 'main' (1814) panicked at src/main.rs:10:13:
low 10 is above high 3
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`use range::Range;` brings the name into scope, so `main` writes `Range::new` rather than `range::Range::new`. `assert!(condition, message…)` panics when the condition is false, with a message formatted like `println!`'s. The bad range now fails where it is made, at `src/main.rs:10:13` inside `new`, with a message that says what is wrong, not later in `len` with an overflow. And since `new` is the only way in, every `Range` that exists has `low <= high`, and `len` can count on it.

The Book does the same with a `Guess` type that holds a number from 1 to 100: "It's important that the `value` field be private so that code using the `Guess` struct is not allowed to set `value` directly: Code outside the `guessing_game` module must use the `Guess::new` function to create an instance of `Guess`, thereby ensuring that there's no way for a `Guess` to have a value that hasn't been checked by the conditions in the `Guess::new` function."

A panic is right when a bad argument is a bug in the calling code. The Book: "a contract violation always indicates a caller-side bug, and it's not a kind of error you want the calling code to have to explicitly handle." When bad input is expected, such as text a user typed, `new` returns an `Option` or a `Result` instead and the caller decides what to do; those are in [[enums-and-patterns]] and [[error-handling]].

## Getters and setters

Outside the module, private fields cannot be read or written either:

```console runnable
$ cat src/main.rs
mod range {
    #[derive(Debug)]
    pub struct Range {
        low: u32,
        high: u32,
    }

    impl Range {
        pub fn new(low: u32, high: u32) -> Range {
            assert!(low <= high, "low {low} is above high {high}");
            Range { low, high }
        }

        pub fn low(&self) -> u32 {
            self.low
        }

        pub fn high(&self) -> u32 {
            self.high
        }
    }
}

use range::Range;

fn main() {
    let mut r = Range::new(3, 10);
    println!("from {} to {}", r.low, r.high());
    r.low = 20;
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0616]: field `low` of struct `range::Range` is private
  --> src/main.rs:28:33
   |
28 |     println!("from {} to {}", r.low, r.high());
   |                                 ^^^ private field
   |
help: a method `low` also exists, call it with parentheses
   |
28 |     println!("from {} to {}", r.low(), r.high());
   |                                    ++

error[E0616]: field `low` of struct `range::Range` is private
  --> src/main.rs:29:7
   |
29 |     r.low = 20;
   |       ^^^ private field

For more information about this error, try `rustc --explain E0616`.
error: could not compile `structs` (bin "structs") due to 2 previous errors
```

[E0616](https://doc.rust-lang.org/error_codes/E0616.html) twice, for reading `r.low` and for assigning `r.low = 20`. The help line spots the method `low` and suggests calling it. A method that returns a field is a **getter**, and a field and a method can share a name: `r.low` is the field, `r.low()` the method. The API Guidelines name getters after the field, C-GETTER: "With a few exceptions, the `get_` prefix is not used for getters in Rust code." So `low()`, not `get_low()`.

A **setter** changes a field, and keeps the invariant while it does:

```console runnable
$ cat src/main.rs
mod range {
    #[derive(Debug)]
    pub struct Range {
        low: u32,
        high: u32,
    }

    impl Range {
        pub fn new(low: u32, high: u32) -> Range {
            assert!(low <= high, "low {low} is above high {high}");
            Range { low, high }
        }

        pub fn low(&self) -> u32 {
            self.low
        }

        pub fn high(&self) -> u32 {
            self.high
        }

        pub fn set_high(&mut self, high: u32) {
            assert!(self.low <= high, "high {high} is below low {}", self.low);
            self.high = high;
        }
    }
}

use range::Range;

fn main() {
    let mut r = Range::new(3, 10);
    println!("from {} to {}", r.low(), r.high());
    r.set_high(20);
    println!("from {} to {}", r.low(), r.high());
    r.set_high(1);
    println!("from {} to {}", r.low(), r.high());
}
$ cargo run -q
from 3 to 10
from 3 to 20

thread 'main' (1859) panicked at src/main.rs:23:13:
high 1 is below low 3
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`set_high(20)` keeps `low <= high` and goes through. `set_high(1)` would break it, and panics instead: "high 1 is below low 3". These getters return copies of `u32`s. A getter that returned `&mut u32` would hand the field out to be changed freely, and the fence would be gone.

A module can keep helper methods to itself, too:

```console runnable
$ cat src/main.rs
mod range {
    pub struct Range {
        low: u32,
        high: u32,
    }

    impl Range {
        pub fn new(low: u32, high: u32) -> Range {
            let r = Range { low, high };
            r.check();
            r
        }

        fn check(&self) {
            assert!(
                self.low <= self.high,
                "low {} is above high {}",
                self.low,
                self.high
            );
        }
    }
}

fn main() {
    let r = range::Range::new(3, 10);
    r.check();
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0624]: method `check` is private
  --> src/main.rs:27:7
   |
14 |         fn check(&self) {
   |         --------------- private method defined here
...
27 |     r.check();
   |       ^^^^^ private method

For more information about this error, try `rustc --explain E0624`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0624](https://doc.rust-lang.org/error_codes/E0624.html), "method `check` is private". `new` calls `check` freely, being in the same module. Methods are private by default like fields; the `pub` on `new` is what lets `main` call it.

Struct update syntax names fields as well, so it is closed too:

```console runnable
$ cat src/main.rs
mod range {
    #[derive(Debug)]
    pub struct Range {
        low: u32,
        high: u32,
    }

    impl Range {
        pub fn new(low: u32, high: u32) -> Range {
            assert!(low <= high, "low {low} is above high {high}");
            Range { low, high }
        }

        pub fn len(&self) -> u32 {
            self.high - self.low
        }
    }
}

use range::Range;

fn main() {
    let r = Range::new(3, 10);
    let wider = Range { low: 0, ..r };
    println!("{wider:?} has length {}", wider.len());
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0451]: fields `low` and `high` of struct `range::Range` are private
  --> src/main.rs:24:25
   |
24 |     let wider = Range { low: 0, ..r };
   |                         ^^^^^^    ^ field `high` is private
   |                         |
   |                         private field

For more information about this error, try `rustc --explain E0451`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

E0451 again: `low: 0` names a private field, and `..r` would copy the private `high`. Outside the module, `new` and the setters are the only ways to make or change a `Range`.

## Newtypes

A tuple struct's fields are private the same way: `pub struct Username(String);` has a private `String` inside. A **newtype** like this, a tuple struct around one private field, is the usual way to give an existing type a rule. Here a `Username` is a `String` that is not empty and is lowercase:

```console runnable
$ cat src/main.rs
mod user {
    #[derive(Debug)]
    pub struct Username(String);

    impl Username {
        pub fn new(name: &str) -> Username {
            assert!(!name.is_empty(), "a username cannot be empty");
            Username(name.to_lowercase())
        }

        pub fn as_str(&self) -> &str {
            &self.0
        }
    }
}

use user::Username;

fn main() {
    let good = Username::new("Ada");
    println!("{}", good.as_str());
    let empty = Username(String::new());
    println!("{empty:?}");
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0423]: cannot initialize a tuple struct which contains private fields
  --> src/main.rs:22:17
   |
22 |     let empty = Username(String::new());
   |                 ^^^^^^^^
   |
   = note: a struct named `Username` exists in another namespace
note: constructor is not visible here due to private fields
  --> src/main.rs:3:25
   |
 3 |     pub struct Username(String);
   |                         ^^^^^^ private field
help: consider making the field publicly accessible
   |
 3 |     pub struct Username(pub String);
   |                         +++

For more information about this error, try `rustc --explain E0423`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0423](https://doc.rust-lang.org/error_codes/E0423.html), "cannot initialize a tuple struct which contains private fields". A tuple struct's name is also a function that builds it, `Username(…)`, and the note says that "constructor is not visible here due to private fields". The help offers `pub String`, which would let anyone build an empty `Username`; the fix that keeps the rule is to call `Username::new`.

`as_str` is the getter. It returns `&str`, a borrowed view of the `String`, so callers can read the name but cannot change it or take it away. That is the usual shape of a getter for a `String` field: `fn name(&self) -> &str`.

## When fields can be public

Not every struct has an invariant. A point on a grid is valid with any `x` and any `y`, so there is nothing to guard:

```console runnable
$ cat src/main.rs
mod geometry {
    #[derive(Debug)]
    pub struct Point {
        pub x: i32,
        pub y: i32,
    }
}

use geometry::Point;

fn main() {
    let mut p = Point { x: 1, y: 2 };
    p.x = -40;
    println!("{p:?}, y is {}", p.y);
}
$ cargo run -q
Point { x: -40, y: 2 }, y is 2
```

`pub x` and `pub y` let `main` build a `Point` with a literal and set `p.x` directly. C-STRUCT-PRIVATE: "Making a field public is a strong commitment: it pins down a representation choice, and prevents the type from providing any validation or maintaining any invariants on the contents of the field, since clients can mutate it arbitrarily." And: "Public fields are most appropriate for struct types in the C spirit: compound, passive data structures. Otherwise, consider providing getter/setter methods and hiding fields instead."

The commitment is about the future as well: once other code writes `p.x`, the field can never be renamed, retyped or computed on demand without breaking that code. A private field behind a getter can change freely.

| The struct | Its fields |
| --- | --- |
| Every combination of field values is valid: a point, a color, a size | `pub` is fine |
| Some combinations are invalid: a range, a percentage, a username | private, with `new`, getters and checked setters |
| The representation may change later | private |

## Owning or borrowing

The other choice a struct makes is whether it owns its data or borrows it. Every struct so far has owned its fields: a `String`, never a `&str`. The Book: "This is a deliberate choice because we want each instance of this struct to own all of its data and for that data to be valid for as long as the entire struct is valid."

A struct can hold a reference instead, but it has to say so with a **lifetime parameter**, `<'a>`; a `&str` field without one is E0106, the missing-lifetime error. With one:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Word<'a> {
    text: &'a str,
    start: usize,
}

fn main() {
    let line = String::from("borrowed words");
    let first = Word {
        text: &line[0..8],
        start: 0,
    };
    let second = Word {
        text: &line[9..],
        start: 9,
    };
    println!("{first:?}");
    println!("{second:?}");
    println!("{} starts at byte {}", second.text, second.start);
}
$ cargo run -q
Word { text: "borrowed", start: 0 }
Word { text: "words", start: 9 }
words starts at byte 9
```

`struct Word<'a>` reads "a `Word` that borrows something for some lifetime `'a`", and `text: &'a str` is that borrow. `first` and `second` point into `line`'s heap buffer, and no text was copied: `&line[0..8]` and `&line[9..]` are string slices, from [[ownership]]. The price is that each `Word` is tied to `line`, and cannot outlive it:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Word<'a> {
    text: &'a str,
    start: usize,
}

fn main() {
    let first;
    {
        let line = String::from("borrowed words");
        first = Word {
            text: &line[0..8],
            start: 0,
        };
    }
    println!("{first:?}");
}
$ cargo build
   Compiling structs v0.1.0 (/home/learner/lab/structs)
error[E0597]: `line` does not live long enough
  --> src/main.rs:12:20
   |
10 |         let line = String::from("borrowed words");
   |             ---- binding `line` declared here
11 |         first = Word {
12 |             text: &line[0..8],
   |                    ^^^^ borrowed value does not live long enough
...
15 |     }
   |     - `line` dropped here while still borrowed
16 |     println!("{first:?}");
   |                ----- borrow later used here

For more information about this error, try `rustc --explain E0597`.
error: could not compile `structs` (bin "structs") due to 1 previous error
```

[E0597](https://doc.rust-lang.org/error_codes/E0597.html), "`line` does not live long enough": `line` is dropped at the end of the inner block, and `first` still borrows it at the `println!`. An owning `Word` has no such tie:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Word {
    text: String,
    start: usize,
}

fn main() {
    let first;
    {
        let line = String::from("owned words");
        first = Word {
            text: line[0..5].to_string(),
            start: 0,
        };
    }
    println!("{first:?}");
    println!("{} bytes from {}", first.text.len(), first.start);
}
$ cargo run -q
Word { text: "owned", start: 0 }
5 bytes from 0
```

`line[0..5].to_string()` copies the five bytes into a new `String` that `first` owns, so `first` outlives `line`. The cost is that copy, and its allocation.

| | Owning: `String`, `Vec<T>` | Borrowing: `&'a str`, `&'a [T]` |
| --- | --- | --- |
| Declared as | `struct Word { text: String }` | `struct Word<'a> { text: &'a str }` |
| Valid for | as long as the struct | no longer than the data it borrows |
| Returned from a function, kept, stored | freely | only while the owner lives |
| Costs | a copy and an allocation | nothing |

Own the data by default. Borrow for short-lived views into data that something else keeps, such as the words of a line while a parser works through it. Lifetimes in full are in [[lifetimes]].

## Check yourself

```quiz
id: same-module
question: "`Range` has private fields and is defined in `src/main.rs` next to `main`, with no `mod` around it. Can `main` build `Range { low: 10, high: 3 }`?"
options:
  - text: "Yes: private items are visible in their own module, and `main` is in the same one"
    correct: true
  - text: "No: E0451, the fields are private"
    why: "E0451 is reported only outside the module. The crate root holds both `main` and `Range`."
  - text: "No: struct literals need `pub` fields everywhere"
    why: "Every earlier program built structs with literals and no `pub` at all."
explain: "Privacy fences off a module. To protect an invariant, put the type in its own `mod` and leave the fields private."
```

```quiz
id: check-in-new
question: "Why check `low <= high` in `Range::new` rather than in `len`?"
options:
  - text: "So that every `Range` that exists is valid, and a bad one fails where it is made"
    correct: true
  - text: "Because `len` is not allowed to panic"
    why: "`len` did panic, with an overflow, in a debug build. In a release build it returned nonsense instead."
  - text: "Because `assert!` only works in associated functions"
    why: "`assert!` works in any function. The point is where the check sits: at the only way in."
explain: "With private fields and one checking constructor, every method can rely on the invariant without checking it again."
```

```quiz
id: getter-name
question: "`Account` has a private field `owner: String`. Which getter follows Rust's conventions?"
options:
  - text: "`pub fn owner(&self) -> &str`"
    correct: true
  - text: "`pub fn get_owner(&self) -> &str`"
    why: "C-GETTER: getters take the field's name without a `get_` prefix."
  - text: "`pub fn owner(&mut self) -> &mut String`"
    why: "That hands the field out to be changed freely, and any rule about owners is gone."
explain: "A getter borrows `self` and returns the field, or a view of it, such as `&str` for a `String`."
```

```quiz
id: public-fields
question: "Which struct can have all its fields public without risk?"
options:
  - text: "`Rgb { r: u8, g: u8, b: u8 }`"
    correct: true
  - text: "`Percent { value: u8 }`, meant to hold 0 to 100"
    why: "A `u8` holds up to 255, so a public `value` lets any code store 150."
  - text: "`Range { low: u32, high: u32 }`"
    why: "Some combinations are invalid, `low` above `high`. It needs private fields and a checking `new`."
explain: "Every `u8` is a valid color channel, so `Rgb` has no invariant to protect. A type with a rule keeps its fields private."
```

```quiz
id: own-or-borrow
question: "A `Config` is read from a file at startup and kept for the whole run. Should its `name` field be a `String` or a `&'a str`?"
options:
  - text: "A `String`: the `Config` owns its name and lives as long as it likes"
    correct: true
  - text: "A `&'a str`: it avoids a copy"
    why: "Then the text read from the file must outlive the `Config`, and every function that keeps one must carry the lifetime."
  - text: "Either: the compiler converts between them"
    why: "They are different types with different rules. A `&'a str` field ties the struct to its owner."
explain: "Own the data by default. Borrow for short-lived views into data something else keeps."
```

```quiz
id: newtype-constructor-visibility
question: "`pub struct Username(String);` is in a module, and code outside writes `Username(String::new())`. What happens, and what is the fix?"
options:
  - text: "E0423: a tuple struct's name is also the function that builds it, and that function is only as visible as the field — so outside code calls `Username::new`, which checks the rule"
    correct: true
  - text: "It compiles: the struct is `pub`, so its constructor is too"
    correct: false
  - text: "E0423, and the fix is `pub String`, which the help suggests"
    correct: false
  - text: "A warning that the invariant may be broken, and the program runs"
    correct: false
explain: "The help does offer `pub String`, and taking it would let anybody build an empty username — which is the rule the newtype exists to keep. A private field plus a checking constructor is the whole pattern."
```

```command
id: run-release
question: Run the package with optimizations on, without Cargo's progress lines.
accept: [cargo run -q --release, cargo run --release -q, cargo run --quiet --release, cargo run --release --quiet]
pattern: '^cargo run ((-q|--quiet) --release|--release (-q|--quiet))$'
placeholder: cargo run …
```

## Practice

```task
id: keep-percent-in-range
title: Keep a percent in range
goal: |
  `~/lab/records/percent` has a `Percent` with a public `value` field, and `main` builds one holding 150. Make the field private, give `Percent` a `pub fn new(value: u8) -> Percent` that panics when the value is above 100 and a getter `value`, and change `main` to use them, keeping both of its percents. The program then prints `ok: 40%` and panics at `Percent::new(150)`.
hints:
  - "With the field private, `main` gets E0451 for each struct literal and E0616 for each `.value`. Both go away once `main` calls `Percent::new(…)` and `.value()`."
  - "`assert!(condition, message)` panics with the message when the condition is false."
  - "The getter borrows `self` and returns the `u8`, `pub fn value(&self) -> u8`, inside an `impl Percent` in the module."
folder: /home/learner/lab/records/percent
setup: |
  @include shared/privacy.sh
checks:
  - name: cargo run prints the valid percent only
    run: sy-run /home/learner/lab/records/percent
    expect: "ok: 40%"
  - name: Percent::new(150) panics
    run: cd /home/learner/lab/records/percent && cargo run -q 2>&1 >/dev/null | grep -c 'panicked at src/main.rs'
    expect: "1"
  - name: value is private
    run: grep -c -E 'pub(\([a-z]+\))? +value *:' /home/learner/lab/records/percent/src/main.rs
    expect: "0"
  - name: Percent stays in its module
    run: grep -c '^mod percent' /home/learner/lab/records/percent/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/percent
    expect: ok
solution: |
  cd /home/learner/lab/records/percent
  cat > src/main.rs <<'RS'
  mod percent {
      pub struct Percent {
          value: u8,
      }

      impl Percent {
          pub fn new(value: u8) -> Percent {
              assert!(value <= 100, "{value} is above 100");
              Percent { value }
          }

          pub fn value(&self) -> u8 {
              self.value
          }
      }
  }

  use percent::Percent;

  fn main() {
      let ok = Percent::new(40);
      println!("ok: {}%", ok.value());
      let bad = Percent::new(150);
      println!("bad: {}%", bad.value());
  }
  RS
  cargo build
```

```task
id: account-getters
title: Getters for an account
goal: |
  `~/lab/records/account` keeps an `Account`'s fields private, and `main` asks for `acct.owner()` and `acct.balance()`, which do not exist yet (E0599). Add the two getters to `Account`, with `owner` returning a `&str`, and keep both fields private, so that the program prints `ada has 75`.
hints:
  - "A getter borrows `self` and returns the field: `pub fn balance(&self) -> u64`."
  - "For the `String` field, return a `&str` view, `&self.owner`, so callers can read the name but not change it."
  - "Making the fields `pub` would compile too, and would let any code set the balance. Keep them private."
folder: /home/learner/lab/records/account
setup: |
  @include shared/privacy.sh
checks:
  - name: cargo run prints the owner and balance
    run: sy-run /home/learner/lab/records/account
    expect: ada has 75
  - name: the fields stay private
    run: grep -c -E 'pub(\([a-z]+\))? +(owner|balance) *:' /home/learner/lab/records/account/src/main.rs
    expect: "0"
  - name: owner returns a &str
    run: grep -c -F 'fn owner(&self) -> &str' /home/learner/lab/records/account/src/main.rs
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/account
    expect: ok
solution: |
  cd /home/learner/lab/records/account
  cat > src/main.rs <<'RS'
  mod account {
      pub struct Account {
          owner: String,
          balance: u64,
      }

      impl Account {
          pub fn open(owner: &str) -> Account {
              Account {
                  owner: String::from(owner),
                  balance: 0,
              }
          }

          pub fn deposit(&mut self, amount: u64) {
              self.balance += amount;
          }

          pub fn owner(&self) -> &str {
              &self.owner
          }

          pub fn balance(&self) -> u64 {
              self.balance
          }
      }
  }

  use account::Account;

  fn main() {
      let mut acct = Account::open("ada");
      acct.deposit(50);
      acct.deposit(25);
      println!("{} has {}", acct.owner(), acct.balance());
  }
  RS
  cargo run
```

```task
id: own-the-titles
title: Own the titles
goal: |
  `~/lab/records/notes` builds three `Note`s in a loop, each borrowing a title made inside the loop, and fails with E0597. Make `Note` own its title as a `String`, so that the program prints `note 1`, `note 2` and `note 3`, one per line.
hints:
  - "E0597 says `title` is dropped at the end of each pass through the loop, while `notes` still borrows it."
  - "With a `title: String` field, `Note { title }` moves the `String` itself into the `Note`, which keeps it as long as it lives. The `<'a>` goes away with the reference."
folder: /home/learner/lab/records/notes
setup: |
  @include shared/privacy.sh
checks:
  - name: cargo run prints the three titles
    run: sy-run /home/learner/lab/records/notes
    expect: |
      note 1
      note 2
      note 3
  - name: Note owns a String
    run: "grep -c -E 'title: *String' /home/learner/lab/records/notes/src/main.rs"
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/notes
    expect: ok
solution: |
  cd /home/learner/lab/records/notes
  cat > src/main.rs <<'RS'
  struct Note {
      title: String,
  }

  fn main() {
      let mut notes = Vec::new();
      for n in 1..=3 {
          let title = format!("note {n}");
          notes.push(Note { title });
      }
      for note in &notes {
          println!("{}", note.title);
      }
  }
  RS
  cargo run
```
