---
id: your-own-error-type
title: Your own error type
summary: "A `String` error can only be read. An enum with one variant for each way a function can fail can also be matched, so the caller can react differently to each, and the compiler checks that none is forgotten. This lesson writes such an enum for a bank account, gives it a method that words each error for people, passes it up with `?`, and compares errors with `==`."
minutes: 35
objectives:
  - Describe every way a function can fail as the variants of an enum, with the data each one needs
  - Write a method that turns each variant into a message for people
  - Match on the kind of error to react differently to each, and pass the enum up with `?`
  - Read E0004 when a new kind of error is added, and E0369 when errors cannot be compared
sources:
  - title: Rust by Example, Defining an error type
    url: https://doc.rust-lang.org/rust-by-example/error/multiple_error_types/define_error_type.html
  - title: The Rust Programming Language, The match Control Flow Construct
    url: https://doc.rust-lang.org/book/ch06-02-match.html
  - title: The rustc error index, E0004
    url: https://doc.rust-lang.org/error_codes/E0004.html
  - title: The rustc error index, E0369
    url: https://doc.rust-lang.org/error_codes/E0369.html
resources:
  - title: Rust by Example, Multiple error types
    url: https://doc.rust-lang.org/rust-by-example/error/multiple_error_types.html
    kind: guide
    note: Where to go after this lesson, for a function that meets errors of several types at once.
  - title: Comprehensive Rust, Error Handling
    url: https://google.github.io/comprehensive-rust/error-handling.html
    kind: guide
    note: "A course for people who already program; its error-handling chapter covers this lesson and goes further, to `Display`, `From` and errors that hold other errors."
---

## When the caller needs to know which failure

A cash machine asks your `withdraw` function for 450, and it fails. What should the machine do next? That depends on why it failed:

- the amount was 0: ask again;
- the balance is too low: offer to take out what there is;
- the amount is over the daily limit: say so, and suggest tomorrow.

With a `String` error, the machine's code gets a sentence like `"cannot take 450 from a balance of 300"`. To tell the cases apart it would have to look for words inside the text, and the day someone rewords a message, the machine breaks without a single warning. Text is for people to read. Code needs to know the **kind** of failure, as a value it can `match` on.

## An enum for every way it can fail

You already know the tool from [[enums-and-options]]: an enum, a value that is exactly one of a fixed set of kinds, each kind able to carry data. Write one variant for each way the function can fail, carrying what a message about it would need:

```text
WithdrawError is exactly one of:

  ZeroAmount                              nothing to carry
  NotEnoughMoney { balance, asked }       the two numbers a message needs
  OverDailyLimit { limit }                the limit that was passed
```

The programs live in a project of their own:

```sh runnable
mkdir -p ~/lab/errors-as-values && cd ~/lab/errors-as-values && cargo new error_type && cd error_type
```

```rust
// every way taking money out of an account can fail
#[derive(Debug, PartialEq)]
enum WithdrawError {
    ZeroAmount,
    NotEnoughMoney { balance: u32, asked: u32 },
    OverDailyLimit { limit: u32 },
}

const DAILY_LIMIT: u32 = 500;

fn withdraw(balance: u32, amount: u32) -> Result<u32, WithdrawError> {
    if amount == 0 {
        return Err(WithdrawError::ZeroAmount);
    }
    if amount > DAILY_LIMIT {
        return Err(WithdrawError::OverDailyLimit { limit: DAILY_LIMIT });
    }
    if amount > balance {
        return Err(WithdrawError::NotEnoughMoney { balance, asked: amount });
    }
    Ok(balance - amount)
}

fn main() {
    println!("{:?}", withdraw(300, 120));
    println!("{:?}", withdraw(300, 0));
    println!("{:?}", withdraw(300, 800));
    println!("{:?}", withdraw(300, 450));
}
```

```console
$ cargo run
   Compiling error_type v0.1.0 (/home/learner/lab/errors-as-values/error_type)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/error_type`
Ok(180)
Err(ZeroAmount)
Err(OverDailyLimit { limit: 500 })
Err(NotEnoughMoney { balance: 300, asked: 450 })
```

- The enum is an **error type**: a type made to describe failures. Its name says what failed, and its variants say how.
- `#[derive(Debug, PartialEq)]`, as in [[structs]], gives the type `{:?}` printing and `==` comparing. Both come up again below.
- `-> Result<u32, WithdrawError>`: the function now promises one of these three kinds when it fails, and nothing else. Reading its first line tells you everything that can go wrong.
- `NotEnoughMoney { balance, asked: amount }` fills the variant's fields; `balance` alone is short for `balance: balance`.
- The checks run in order, so 800 is reported as over the limit, not as too much for the balance.

## Words for people

`{:?}` printed `NotEnoughMoney { balance: 300, asked: 450 }`, which a programmer understands and a customer should never see. Give the error type a method, as in [[structs]], that turns each kind into a sentence:

```rust
// every way taking money out of an account can fail
#[derive(Debug, PartialEq)]
enum WithdrawError {
    ZeroAmount,
    NotEnoughMoney { balance: u32, asked: u32 },
    OverDailyLimit { limit: u32 },
}

impl WithdrawError {
    // the error in words a customer understands
    fn message(&self) -> String {
        match self {
            WithdrawError::ZeroAmount => String::from("choose an amount above 0"),
            WithdrawError::NotEnoughMoney { balance, asked } => {
                format!("you asked for {asked}, but your balance is {balance}")
            }
            WithdrawError::OverDailyLimit { limit } => {
                format!("you can take out at most {limit} a day")
            }
        }
    }
}

const DAILY_LIMIT: u32 = 500;

fn withdraw(balance: u32, amount: u32) -> Result<u32, WithdrawError> {
    if amount == 0 {
        return Err(WithdrawError::ZeroAmount);
    }
    if amount > DAILY_LIMIT {
        return Err(WithdrawError::OverDailyLimit { limit: DAILY_LIMIT });
    }
    if amount > balance {
        return Err(WithdrawError::NotEnoughMoney { balance, asked: amount });
    }
    Ok(balance - amount)
}

fn main() {
    let balance = 300;

    for amount in [120, 0, 800, 450] {
        match withdraw(balance, amount) {
            Ok(left) => println!("took out {amount}, {left} left"),
            Err(error) => println!("refused: {}", error.message()),
        }
    }
}
```

```console
$ cargo run
   Compiling error_type v0.1.0 (/home/learner/lab/errors-as-values/error_type)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/error_type`
took out 120, 180 left
refused: choose an amount above 0
refused: you can take out at most 500 a day
refused: you asked for 450, but your balance is 300
```

- `message(&self)` looks at the error without changing it, and gives back a `String`.
- `match self` has one arm per variant. The arms for variants with fields take the fields out by name and put them in the sentence.
- `main` prints `error.message()` for every kind. The words for people live in one place, next to the kinds they describe.

Rust's own way to make `{}` print a type of yours is a trait named `Display`. A **trait**, as the lesson on `?` said, is a promise a type keeps, and [[functions-as-values]] shows how a type keeps one; until then, a method like `message` does the same job with only what you know. [The Rust course's Error handling module](#/learn/rust/error-handling/custom-error-types) gives an error enum like this one its `Display`.

````quiz
id: predict-pin-error
question: |
  What does this program print?

  ```rust
  #[derive(Debug, PartialEq)]
  enum PinError {
      WrongLength(usize),
      NotADigit(char),
  }

  fn check_pin(pin: &str) -> Result<(), PinError> {
      if pin.len() != 4 {
          return Err(PinError::WrongLength(pin.len()));
      }
      for c in pin.chars() {
          if !c.is_ascii_digit() {
              return Err(PinError::NotADigit(c));
          }
      }
      Ok(())
  }

  fn main() {
      println!("{:?}", check_pin("1234"));
      println!("{:?}", check_pin("12"));
      println!("{:?}", check_pin("12a4"));
  }
  ```
options:
  - text: "`Ok(())`, `Err(WrongLength(2))`, `Err(NotADigit('a'))`"
    correct: true
  - text: "`Ok(1234)`, `Err(WrongLength(2))`, `Err(NotADigit('a'))`"
    why: "`check_pin` returns `Result<(), PinError>`: when the PIN is fine there is nothing to hand back, so the `Ok` holds `()`."
  - text: "`Ok(())`, `Err(WrongLength(2))`, `Err(WrongLength(4))`"
    why: "`\"12a4\"` has four characters, so the length check passes, and the loop finds the `'a'`."
  - text: "`Ok(())`, `Err(PinError::WrongLength(2))`, `Err(PinError::NotADigit('a'))`"
    why: "`{:?}` prints a variant's name without the enum's name in front."
explain: "Each check returns the first problem it finds, as a variant that carries the detail: the length, or the character."
````

## The caller decides by kind

Because the error is an enum, the code that receives it can `match` on the kind and react to each one differently. Here the cash machine reads the amount as a customer typed it, and offers what there is when the balance is too low:

```rust
#[derive(Debug, PartialEq)]
enum WithdrawError {
    NotANumber,
    ZeroAmount,
    NotEnoughMoney { balance: u32, asked: u32 },
    OverDailyLimit { limit: u32 },
}

impl WithdrawError {
    fn message(&self) -> String {
        match self {
            WithdrawError::NotANumber => String::from("type the amount in digits"),
            WithdrawError::ZeroAmount => String::from("choose an amount above 0"),
            WithdrawError::NotEnoughMoney { balance, asked } => {
                format!("you asked for {asked}, but your balance is {balance}")
            }
            WithdrawError::OverDailyLimit { limit } => {
                format!("you can take out at most {limit} a day")
            }
        }
    }
}

const DAILY_LIMIT: u32 = 500;

fn withdraw(balance: u32, amount: u32) -> Result<u32, WithdrawError> {
    if amount == 0 {
        return Err(WithdrawError::ZeroAmount);
    }
    if amount > DAILY_LIMIT {
        return Err(WithdrawError::OverDailyLimit { limit: DAILY_LIMIT });
    }
    if amount > balance {
        return Err(WithdrawError::NotEnoughMoney { balance, asked: amount });
    }
    Ok(balance - amount)
}

// the amount as the customer typed it at the cash machine
fn withdraw_typed(balance: u32, typed: &str) -> Result<u32, WithdrawError> {
    let Ok(amount) = typed.trim().parse::<u32>() else {
        return Err(WithdrawError::NotANumber);
    };
    let left = withdraw(balance, amount)?;
    Ok(left)
}

fn main() {
    let balance = 300;

    for typed in ["120", "lots", "450"] {
        match withdraw_typed(balance, typed) {
            Ok(left) => println!("{typed}: done, {left} left"),
            Err(WithdrawError::NotEnoughMoney { balance, .. }) => {
                println!("{typed}: not enough money; you can take out up to {balance}")
            }
            Err(error) => println!("{typed}: refused, {}", error.message()),
        }
    }
}
```

```console
$ cargo run
   Compiling error_type v0.1.0 (/home/learner/lab/errors-as-values/error_type)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/error_type`
120: done, 180 left
lots: refused, type the amount in digits
450: not enough money; you can take out up to 300
```

- A fourth variant, `NotANumber`, covers text that is not an amount. `withdraw_typed` turns a failed `parse` into it with `let else`, as in the last lesson.
- `withdraw(balance, amount)?` works because both functions fail with a `WithdrawError`: `?` passes the error up unchanged. One error type shared along a chain of calls is what makes `?` easy to use.
- In `main`, the arm `Err(WithdrawError::NotEnoughMoney { balance, .. })` catches one kind only. `..` means "the other fields, which this arm does not need".
- The last arm, `Err(error)`, takes every other kind, and prints its message.

## The compiler finds every place

Say the bank adds a new way to fail: a frozen account. Add the variant to the enum of the program with `message` above, build, and see what the compiler does:

```rust
// every way taking money out of an account can fail
#[derive(Debug, PartialEq)]
enum WithdrawError {
    ZeroAmount,
    NotEnoughMoney { balance: u32, asked: u32 },
    OverDailyLimit { limit: u32 },
    AccountFrozen,
}
```

```console
$ cargo build
   Compiling error_type v0.1.0 (/home/learner/lab/errors-as-values/error_type)
error[E0004]: non-exhaustive patterns: `&WithdrawError::AccountFrozen` not covered
  --> src/main.rs:13:15
   |
13 |         match self {
   |               ^^^^ pattern `&WithdrawError::AccountFrozen` not covered
   |
note: `WithdrawError` defined here
  --> src/main.rs:3:6
   |
 3 | enum WithdrawError {
   |      ^^^^^^^^^^^^^
...
 7 |     AccountFrozen,
   |     ------------- not covered
   = note: the matched value is of type `&WithdrawError`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
20 ~             },
21 +             &WithdrawError::AccountFrozen => todo!()
   |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `error_type` (bin "error_type") due to 1 previous error
```

E0004, the "every case" check from [[enums-and-options]]: the `match` in `message` has no arm for `AccountFrozen`. The `&` in front of it is there because `message` borrows the error (`&self`); write the arm as `WithdrawError::AccountFrozen => String::from("..."),`, like the others.

This is the payoff of an error enum: add a kind of failure, and the compiler lists every `match` that has to learn about it. A `String` error could not do that. One catch: an arm `_ =>` matches every kind, the new one too, so a `match` with one would build without a word. In a `match` over your own error kinds, name each one.

## Comparing errors

To check which error came back, you can compare with `==`. That needs the `PartialEq` in the `derive`; leave it out, and:

```rust
#[derive(Debug)]
enum WithdrawError {
    ZeroAmount,
    NotEnoughMoney { balance: u32, asked: u32 },
}

fn withdraw(balance: u32, amount: u32) -> Result<u32, WithdrawError> {
    if amount == 0 {
        return Err(WithdrawError::ZeroAmount);
    }
    if amount > balance {
        return Err(WithdrawError::NotEnoughMoney { balance, asked: amount });
    }
    Ok(balance - amount)
}

fn main() {
    if withdraw(300, 0) == Err(WithdrawError::ZeroAmount) {
        println!("zero is refused, as it should be");
    }
}
```

```console
$ cargo build
   Compiling error_type v0.1.0 (/home/learner/lab/errors-as-values/error_type)
error[E0369]: binary operation `==` cannot be applied to type `Result<u32, WithdrawError>`
  --> src/main.rs:18:25
   |
18 |     if withdraw(300, 0) == Err(WithdrawError::ZeroAmount) {
   |        ---------------- ^^ ------------------------------ Result<u32, WithdrawError>
   |        |
   |        Result<u32, WithdrawError>
   |
note: an implementation of `PartialEq` might be missing for `WithdrawError`
  --> src/main.rs:2:1
   |
 2 | enum WithdrawError {
   | ^^^^^^^^^^^^^^^^^^ must implement `PartialEq`
help: consider annotating `WithdrawError` with `#[derive(PartialEq)]`
   |
 2 + #[derive(PartialEq)]
 3 | enum WithdrawError {
   |

For more information about this error, try `rustc --explain E0369`.
error: could not compile `error_type` (bin "error_type") due to 1 previous error
```

E0369: `==` "cannot be applied to type `Result<u32, WithdrawError>`", and the note says why: `WithdrawError` has no `PartialEq`. Put `#[derive(Debug, PartialEq)]` back, keep the enum and `withdraw`, and replace `main` with this one, which compares errors with fields too:

```rust
fn main() {
    if withdraw(300, 0) == Err(WithdrawError::ZeroAmount) {
        println!("zero is refused, as it should be");
    }
    println!("{}", withdraw(300, 450) == Err(WithdrawError::NotEnoughMoney { balance: 300, asked: 450 }));
    println!("{}", withdraw(300, 100) == Ok(200));
}
```

```console
$ cargo run
   Compiling error_type v0.1.0 (/home/learner/lab/errors-as-values/error_type)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/error_type`
zero is refused, as it should be
true
true
```

Two `Result`s are equal when they are the same kind with equal insides. This is how the hidden checks of this module's tasks test your functions, and how you will write tests yourself in [[testing]].

````quiz
id: predict-problem-message
question: |
  What does this program print?

  ```rust
  enum Problem {
      Missing,
      TooCold { degrees: i32 },
  }

  impl Problem {
      fn message(&self) -> String {
          match self {
              Problem::Missing => String::from("no reading"),
              Problem::TooCold { degrees } => format!("{degrees} is below the alarm"),
          }
      }
  }

  fn check(reading: Option<i32>) -> Result<i32, Problem> {
      let Some(degrees) = reading else {
          return Err(Problem::Missing);
      };
      if degrees < 2 {
          return Err(Problem::TooCold { degrees });
      }
      Ok(degrees)
  }

  fn main() {
      for reading in [Some(5), None, Some(-1)] {
          match check(reading) {
              Ok(degrees) => println!("ok at {degrees}"),
              Err(problem) => println!("alarm: {}", problem.message()),
          }
      }
  }
  ```
options:
  - text: "`ok at 5`, `alarm: no reading`, `alarm: -1 is below the alarm`"
    correct: true
  - text: "`ok at 5`, `alarm: Missing`, `alarm: TooCold { degrees: -1 }`"
    why: "That is what `{:?}` would print, and `Problem` has no `Debug`. The program prints `problem.message()`."
  - text: "`ok at 5`, `alarm: no reading`, `ok at -1`"
    why: "-1 is below 2, so `check` gives back `TooCold`."
  - text: "`ok at 5`, then the program stops at `None`"
    why: "`let else` turns the `None` into an `Err(Problem::Missing)`; nothing panics."
explain: "`check` gives back one kind per problem, and `message` turns each kind into its sentence."
````

```quiz
id: why-an-enum
question: "Why give a function an error enum instead of a `String` error?"
options:
  - text: The caller can `match` on the kind of failure and react to each differently, and the compiler checks that every kind is handled
    correct: true
  - text: An enum error makes the program run faster
    why: Speed is not the reason. The reason is that code can tell the kinds apart without reading text.
  - text: "A `String` cannot be put in an `Err`"
    why: "`Result<u32, String>` works, as earlier lessons showed. It just gives the caller only words to go on."
explain: "Text is for people; a kind is for code. The enum gives both, with a `message` method for the words."
```

```quiz
id: new-variant
question: "An error enum gets a new variant, `AccountFrozen`. Its `message` method has a `match self` with one arm per old variant and no `_` arm. What happens at the next build?"
options:
  - text: "E0004: the `match` in `message` does not cover `AccountFrozen`"
    correct: true
  - text: It builds, and `message` gives an empty `String` for the new variant
    why: "A `match` must cover every variant. Rust never invents an answer for a missing arm."
  - text: It builds, and the program panics when an `AccountFrozen` error is printed
    why: "The compiler catches the missing arm before the program can run."
explain: "Every `match` over the enum that lacks the new variant fails to build, which is how you find them all. An `_ =>` arm would hide it."
```

## Practice

````task
id: a-new-way-to-fail
title: A new way to fail
goal: |
  `~/lab/errors-as-values/loans` lends library books. Someone added a fourth kind of failure, `CardBlocked`, to its `LoanError` enum, and now the program does not build. Give `CardBlocked` its message, `your card is blocked; please ask at the desk`, in an arm of its own, not a `_` arm, so that the program prints these five lines with no warnings:

  ```text
  Dune: lent, you now have 1
  Emma: every copy is out; you can reserve one
  Moby-Dick: the library has no book with that title
  Ulysses: you can borrow at most 3 books at once
  Dune: your card is blocked; please ask at the desk
  ```
hints:
  - "Build it and read E0004: it names the `match` and the variant it is missing."
  - "Add `LoanError::CardBlocked => String::from(\"your card is blocked; please ask at the desk\"),` to the `match` in `message`."
folder: /home/learner/lab/errors-as-values/loans
setup: |
  @include shared/error-type.sh
checks:
  - name: The program prints a line for each of the five requests
    run: sy-run /home/learner/lab/errors-as-values/loans
    expect: |-
      Dune: lent, you now have 1
      Emma: every copy is out; you can reserve one
      Moby-Dick: the library has no book with that title
      Ulysses: you can borrow at most 3 books at once
      Dune: your card is blocked; please ask at the desk
  - name: The only `_ =>` arm is the one in copies_on_shelf
    run: grep -c '_ =>' /home/learner/lab/errors-as-values/loans/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-as-values/loans
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-as-values/loans
  cat > src/main.rs <<'RS'
  // every way borrowing a book can fail
  #[derive(Debug, PartialEq)]
  enum LoanError {
      NoSuchBook,
      AllOnLoan,
      TooManyLoans { limit: u32 },
      CardBlocked,
  }

  impl LoanError {
      // the error in words a library member understands
      fn message(&self) -> String {
          match self {
              LoanError::NoSuchBook => String::from("the library has no book with that title"),
              LoanError::AllOnLoan => String::from("every copy is out; you can reserve one"),
              LoanError::TooManyLoans { limit } => {
                  format!("you can borrow at most {limit} books at once")
              }
              LoanError::CardBlocked => String::from("your card is blocked; please ask at the desk"),
          }
      }
  }

  const LOAN_LIMIT: u32 = 3;

  // how many copies of a title are on the shelf, or None when the library does not have it
  fn copies_on_shelf(title: &str) -> Option<u32> {
      match title {
          "Dune" => Some(2),
          "Emma" => Some(0),
          "Ulysses" => Some(1),
          _ => None,
      }
  }

  // lends one copy of `title` to a member who has `on_loan` books already, and gives back how
  // many they have after it
  fn borrow(title: &str, on_loan: u32, blocked: bool) -> Result<u32, LoanError> {
      if blocked {
          return Err(LoanError::CardBlocked);
      }
      if on_loan >= LOAN_LIMIT {
          return Err(LoanError::TooManyLoans { limit: LOAN_LIMIT });
      }
      let Some(copies) = copies_on_shelf(title) else {
          return Err(LoanError::NoSuchBook);
      };
      if copies == 0 {
          return Err(LoanError::AllOnLoan);
      }
      Ok(on_loan + 1)
  }

  fn main() {
      // a title, how many books the member has already, and whether their card is blocked
      let requests = [
          ("Dune", 0, false),
          ("Emma", 1, false),
          ("Moby-Dick", 1, false),
          ("Ulysses", 3, false),
          ("Dune", 1, true),
      ];

      for (title, on_loan, blocked) in requests {
          match borrow(title, on_loan, blocked) {
              Ok(loans) => println!("{title}: lent, you now have {loans}"),
              Err(error) => println!("{title}: {}", error.message()),
          }
      }
  }
  RS
  cargo run
````

```task
id: quantity-errors
title: Say which rule was broken
goal: |
  `~/lab/errors-as-values/tickets` is a library with an error enum, `QuantityError`, and its `message` method. Write the function `parse_quantity` in `src/lib.rs`, which turns a typed number of tickets into a `u32` and says which rule the text broke:

  - spaces before and after the number are fine;
  - nothing left after that is `Err(QuantityError::Empty)`;
  - the first character that is not a digit 0 to 9 gives `Err(QuantityError::NotADigit(c))`, with that character;
  - a number that is not from 1 to 20 is `Err(QuantityError::OutOfRange)`, and so is one too large for a `u32`.

  The checks compare what it gives back with `==`.
hints:
  - "Follow the shape of `parse_quantity` in the Validating input lesson, with a variant in place of each `String`."
  - "`return Err(QuantityError::NotADigit(c));` inside the loop over `text.chars()`."
  - "After the digit check, `let Ok(quantity) = text.parse::<u32>() else { return Err(QuantityError::OutOfRange); };`"
folder: /home/learner/lab/errors-as-values/tickets
setup: |
  @include shared/error-type.sh
checks:
  - name: Numbers from 1 to 20 are accepted, with spaces around them too
    run: |
      sy-test /home/learner/lab/errors-as-values/tickets <<'RS'
      use tickets::parse_quantity;
      #[test]
      fn good() { assert_eq!(parse_quantity("1"), Ok(1)); assert_eq!(parse_quantity("3"), Ok(3)); assert_eq!(parse_quantity(" 20 "), Ok(20)); }
      RS
    expect: ok
  - name: Empty text and text that is not digits give Empty and NotADigit
    run: |
      sy-test /home/learner/lab/errors-as-values/tickets <<'RS'
      use tickets::{parse_quantity, QuantityError};
      #[test]
      fn empty() { assert_eq!(parse_quantity(""), Err(QuantityError::Empty)); assert_eq!(parse_quantity("   "), Err(QuantityError::Empty)); }
      #[test]
      fn not_a_digit() { assert_eq!(parse_quantity("-1"), Err(QuantityError::NotADigit('-'))); assert_eq!(parse_quantity("2.5"), Err(QuantityError::NotADigit('.'))); assert_eq!(parse_quantity("+5"), Err(QuantityError::NotADigit('+'))); assert_eq!(parse_quantity("1 2"), Err(QuantityError::NotADigit(' '))); }
      RS
    expect: ok
  - name: 0, 21 and huge numbers give OutOfRange
    run: |
      sy-test /home/learner/lab/errors-as-values/tickets <<'RS'
      use tickets::{parse_quantity, QuantityError};
      #[test]
      fn out_of_range() { assert_eq!(parse_quantity("0"), Err(QuantityError::OutOfRange)); assert_eq!(parse_quantity("21"), Err(QuantityError::OutOfRange)); assert_eq!(parse_quantity("99999999999"), Err(QuantityError::OutOfRange)); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/errors-as-values/tickets
  cat > src/lib.rs <<'RS'
  // every way a typed number of tickets can be wrong
  #[derive(Debug, PartialEq)]
  pub enum QuantityError {
      // nothing was typed, or only spaces
      Empty,
      // a character that is not one of the digits 0 to 9, such as '-' or '.'
      NotADigit(char),
      // a number, but not from 1 to 20
      OutOfRange,
  }

  impl QuantityError {
      // the error in words a customer understands
      pub fn message(&self) -> String {
          match self {
              QuantityError::Empty => String::from("type how many tickets you want"),
              QuantityError::NotADigit(c) => format!("use only the digits 0 to 9, not {c:?}"),
              QuantityError::OutOfRange => String::from("one order can have 1 to 20 tickets"),
          }
      }
  }

  // the number of tickets in `text`: a whole number from 1 to 20, with spaces around it allowed
  pub fn parse_quantity(text: &str) -> Result<u32, QuantityError> {
      let text = text.trim();
      if text.is_empty() {
          return Err(QuantityError::Empty);
      }
      for c in text.chars() {
          if !c.is_ascii_digit() {
              return Err(QuantityError::NotADigit(c));
          }
      }
      let Ok(quantity) = text.parse::<u32>() else {
          return Err(QuantityError::OutOfRange);
      };
      if quantity < 1 || quantity > 20 {
          return Err(QuantityError::OutOfRange);
      }
      Ok(quantity)
  }
  RS
  cargo build
```

```mistakes
- **A new variant and an old `match`.** Adding a variant is ``error[E0004]: non-exhaustive patterns: `&WithdrawError::AccountFrozen` not covered`` at every `match` that lacks it. Add an arm for it, without the `&`.
- **A `_ =>` arm over your error kinds.** It builds today, and tomorrow it silently swallows the next kind you add, with the wrong message. Name every variant.
- **Forgetting the enum's name.** `return Err(ZeroAmount);` is ``error[E0425]: cannot find value `ZeroAmount` in this scope``. A variant's full name is `WithdrawError::ZeroAmount`.
- **Comparing without `PartialEq`.** `withdraw(300, 0) == Err(WithdrawError::ZeroAmount)` is ``error[E0369]: binary operation `==` cannot be applied to type `Result<u32, WithdrawError>` ``. Add `PartialEq` to the `derive`.
- **Fields only ever printed with `{:?}`.** With only `#[derive(Debug)]` and no code that reads a variant's fields, rustc warns ``fields `balance` and `asked` are never read``, because it does not count `{:?}` as reading them. A `message` method that uses the fields, or `PartialEq` in the `derive`, makes the warning go.
- **Showing `{:?}` to people.** `NotEnoughMoney { balance: 300, asked: 450 }` is for you. Print `error.message()` for the person.
```

## Words from this lesson

- **error type**: a type made to describe the ways something can fail, such as an enum with one variant per way.
- **kind** (of error): which variant of the error enum a failure is.
- **`message` method**: a method on the error type that turns each kind into a sentence for people.
- **`..` in a pattern**: "the other fields", which this arm does not need.
- **`PartialEq`**: what a type needs for `==`; `#[derive(PartialEq)]` gives it.
- **trait**: a promise a type keeps, such as `PartialEq` or `Display`.
- **`Display`**: the trait that lets `{}` print a type; this course uses a `message` method instead.
