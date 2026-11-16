---
id: the-question-mark
title: Passing errors up with ?
summary: "Often a function cannot do anything useful about an error, and the right move is to hand it to its caller. This lesson does that by hand with `match` and `return`, then with the `?` operator, which does it in one character. It follows an error up a chain of calls, lets `main` return a `Result`, and reads the two errors rustc gives when `?` cannot be used."
minutes: 35
objectives:
  - Pass an error to the caller with `match` and `return Err(...)`, then with `?`
  - Say what `?` does with an `Ok` and with an `Err`, and which functions can use it
  - Follow an error up a chain of calls to the code that handles it
  - Read E0277 when `?` is used in the wrong function or on the wrong error type, and fix it
sources:
  - title: The Rust Programming Language, Propagating Errors
    url: https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html#propagating-errors
  - title: The Rust Reference, The try propagation expression
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#the-try-propagation-expression
  - title: Rust by Example, Introducing ?
    url: https://doc.rust-lang.org/rust-by-example/error/result/enter_question_mark.html
  - title: The rustc error index, E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
resources:
  - title: Rust by Example, Early returns
    url: https://doc.rust-lang.org/rust-by-example/error/result/early_returns.html
    kind: guide
    note: "The `match` and `return` way this lesson starts with, written out on a small program, just before `?` replaces it."
  - title: Rust by Example, Unpacking options with ?
    url: https://doc.rust-lang.org/rust-by-example/error/option_unwrap/question_mark.html
    kind: guide
    note: "`?` on `Option`, with a longer chain of calls than this lesson's."
---

## An error nobody here can fix

A shop's receipt is a list of lines, each with a price in cents and a quantity, both as text: `("250", "3")` is three of something at 250 cents. Adding up the receipt means turning two texts into numbers for every line, and any of them can fail.

The function that works out one line cannot fix a quantity typed as `"two"`. It does not know whether to ask the cashier again, skip the line or refuse the whole receipt. The honest thing for it to do is stop and hand the error to its caller, which knows more. Handing an error up to the caller is called **propagating** it, and Rust has an operator just for that.

The programs live in a project of their own:

```sh runnable
mkdir -p ~/lab/errors-as-values && cd ~/lab/errors-as-values && cargo new question_mark && cd question_mark
```

## Passing an error up by hand

Here is the line's total, written with what you already know: a `match` for each `parse`, and `return` to leave early with the error.

```rust
use std::num::ParseIntError;

// the cost of one line on a receipt: a price in cents times a quantity
fn line_total(price: &str, quantity: &str) -> Result<u32, ParseIntError> {
    let price = match price.parse::<u32>() {
        Ok(cents) => cents,
        Err(error) => return Err(error),
    };
    let quantity = match quantity.parse::<u32>() {
        Ok(count) => count,
        Err(error) => return Err(error),
    };
    Ok(price * quantity)
}

fn main() {
    println!("{:?}", line_total("250", "3"));
    println!("{:?}", line_total("250", "three"));
}
```

```console
$ cargo run
   Compiling question_mark v0.1.0 (/home/learner/lab/errors-as-values/question_mark)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/question_mark`
Ok(750)
Err(ParseIntError { kind: InvalidDigit })
```

- `use std::num::ParseIntError;` brings the name `ParseIntError` from the standard library into view, so the function's type can say it. Without the line you would write `std::num::ParseIntError` every time. [[organizing-code]] says more about `use`.
- `-> Result<u32, ParseIntError>`: the function gives back the total, or the error that `parse` gave it.
- Each `match` gives the number out of an `Ok`, which `let` names. On an `Err`, `return Err(error)` leaves the function at once and hands the very same error to the caller.
- `"three"` fails in the second `match`, and the caller gets that error.

It works, but most of its lines are about errors, and every function in a chain of calls would repeat them.

## The question mark

**`?`** after an expression that gives a `Result` does exactly what each of those `match`es did:

- on an `Ok`, it takes the value out, and the expression is that value;
- on an `Err`, it returns from the function at once, handing the `Err` to the caller.

```text
price.parse::<u32>()?

   Ok(250)  ->  the whole expression is 250, and the function goes on
   Err(e)   ->  return Err(e): the function stops here, and its caller gets e
```

The same function, with `?`:

```rust
use std::num::ParseIntError;

// the cost of one line on a receipt: a price in cents times a quantity
fn line_total(price: &str, quantity: &str) -> Result<u32, ParseIntError> {
    let price = price.parse::<u32>()?;
    let quantity = quantity.parse::<u32>()?;
    Ok(price * quantity)
}

fn main() {
    println!("{:?}", line_total("250", "3"));
    println!("{:?}", line_total("250", "three"));
}
```

```console
$ cargo run
   Compiling question_mark v0.1.0 (/home/learner/lab/errors-as-values/question_mark)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/question_mark`
Ok(750)
Err(ParseIntError { kind: InvalidDigit })
```

The output is the same, and the function now reads like the steps it takes when all goes well: parse the price, parse the quantity, multiply. Each `?` marks a place where it may leave early. Note what `?` does not do: it does not handle the error. It only passes it on, and some caller further up still has to `match` it.

````quiz
id: predict-question-mark-stops
question: |
  What does this program print?

  ```rust
  use std::num::ParseIntError;

  fn add(a: &str, b: &str) -> Result<u32, ParseIntError> {
      let a = a.parse::<u32>()?;
      println!("first is {a}");
      let b = b.parse::<u32>()?;
      println!("second is {b}");
      Ok(a + b)
  }

  fn main() {
      println!("{:?}", add("4", "x"));
  }
  ```
options:
  - text: "`first is 4`, then `Err(ParseIntError { kind: InvalidDigit })`"
    correct: true
  - text: "`first is 4`, `second is 0`, then `Ok(4)`"
    why: "`?` never turns an error into 0. On an `Err` it returns from `add` at once."
  - text: "`Err(ParseIntError { kind: InvalidDigit })` only"
    why: "The first `parse` works, so its `?` gives 4 and the function goes on to print `first is 4`."
  - text: "`first is 4`, then a panic"
    why: "`?` does not panic. It hands the `Err` back to `main`, which prints it."
explain: "The second `?` meets an `Err` and returns it, so `second is` never prints and `main` prints the `Err` with `{:?}`."
````

## Up a chain of calls

`?` is at its best when errors travel through several functions. Here the whole receipt is added up by a second function, which calls `line_total` for every line:

```rust
use std::num::ParseIntError;

fn line_total(price: &str, quantity: &str) -> Result<u32, ParseIntError> {
    let price = price.parse::<u32>()?;
    let quantity = quantity.parse::<u32>()?;
    Ok(price * quantity)
}

// the whole receipt: every line's total, added up
fn receipt_total(lines: &[(&str, &str)]) -> Result<u32, ParseIntError> {
    let mut total = 0;
    for (price, quantity) in lines {
        println!("adding {quantity} at {price}");
        total += line_total(price, quantity)?;
    }
    Ok(total)
}

fn main() {
    let good = [("250", "3"), ("99", "2")];
    let bad = [("250", "3"), ("99", "two"), ("400", "1")];

    match receipt_total(&good) {
        Ok(cents) => println!("total: {cents} cents"),
        Err(error) => println!("cannot add up the receipt: {error}"),
    }
    match receipt_total(&bad) {
        Ok(cents) => println!("total: {cents} cents"),
        Err(error) => println!("cannot add up the receipt: {error}"),
    }
}
```

```console
$ cargo run
   Compiling question_mark v0.1.0 (/home/learner/lab/errors-as-values/question_mark)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/question_mark`
adding 3 at 250
adding 2 at 99
total: 948 cents
adding 3 at 250
adding two at 99
cannot add up the receipt: invalid digit found in string
```

- `lines: &[(&str, &str)]` is a slice of pairs, as in [[lists]] and [[structs]]: each item is a price and a quantity.
- `total += line_total(price, quantity)?;` adds the line's total when it is an `Ok`, and returns the error from `receipt_total` when it is an `Err`.
- On the bad receipt, the third line, `("400", "1")`, is never reached: the second line's error ended `receipt_total`.

Draw the calls as a stack, as in [[functions]], and follow the error up:

```text
  main            match receipt_total(&bad)     handles it: prints the message
    ^
  receipt_total   line_total(...)?              passes it up
    ^
  line_total      quantity.parse::<u32>()?      passes it up
    ^
  parse           "two" is not a number         the error starts here
```

The error is made at the bottom, passed up by each `?`, and handled at the top, by the one function that knows what to do with it. The functions in between stay short.

## Where ? can be used

`?` may return from the function it is in, so it only works in a function whose return type can hold the error. Try it in a plain `main`:

```rust
fn main() {
    let price = "250".parse::<u32>()?;
    println!("{price}");
}
```

```console
$ cargo build
   Compiling question_mark v0.1.0 (/home/learner/lab/errors-as-values/question_mark)
error[E0277]: the `?` operator can only be used in a function that returns `Result` or `Option` (or another type that implements `FromResidual`)
 --> src/main.rs:2:37
  |
1 | fn main() {
  | --------- this function should return `Result` or `Option` to accept `?`
2 |     let price = "250".parse::<u32>()?;
  |                                     ^ cannot use the `?` operator in a function that returns `()`
  |
help: consider adding return type
  |
1 ~ fn main() -> Result<(), Box<dyn std::error::Error>> {
2 |     let price = "250".parse::<u32>()?;
3 |     println!("{price}");
4 +     Ok(())
  |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `question_mark` (bin "question_mark") due to 1 previous error
```

E0277 says it plainly: `?` "can only be used in a function that returns `Result` or `Option`", and this `main` returns `()`, Rust's empty value, the one a function with no result gives back. The type in the help, `Box<dyn std::error::Error>`, is a way to hold any kind of error; you will not need it in this course, and [the Rust course's Error handling module](#/learn/rust/error-handling/box-dyn-error) explains it. Two simpler fixes: handle the error in `main` with a `match`, or give `main` a `Result` type of its own, as the next part shows.

### main can return a Result

`main` may return `Result<(), E>`. When it returns an `Err`, Rust prints `Error:` and the error with `{:?}`, and the program ends, reporting that it failed:

```rust
use std::num::ParseIntError;

fn main() -> Result<(), ParseIntError> {
    let price = "250".parse::<u32>()?;
    println!("price: {price}");
    let quantity = "three".parse::<u32>()?;
    println!("quantity: {quantity}");
    Ok(())
}
```

```console
$ cargo run
   Compiling question_mark v0.1.0 (/home/learner/lab/errors-as-values/question_mark)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/question_mark`
price: 250
Error: ParseIntError { kind: InvalidDigit }
```

- `-> Result<(), ParseIntError>`: when all goes well there is no value to give back, so the `Ok` holds `()`.
- `Ok(())` at the end says "it worked". Leave it out and the function no longer returns a `Result`.
- The second `?` met an `Err` and returned it from `main`, so `quantity:` never printed. [[input-and-output]] shows how a program that fails like this tells the terminal it failed.

`Error: ParseIntError { kind: InvalidDigit }` is a message for a programmer, not for the person using the program. It is fine for quick tools; a program for other people handles its errors and prints a sentence instead.

````quiz
id: predict-main-returns-result
question: |
  What does this program print?

  ```rust
  use std::num::ParseIntError;

  fn main() -> Result<(), ParseIntError> {
      println!("start");
      let pages = "".parse::<u32>()?;
      println!("{pages} pages");
      Ok(())
  }
  ```
options:
  - text: "`start`, then `Error: ParseIntError { kind: Empty }`"
    correct: true
  - text: "`start`, then `0 pages`"
    why: "Empty text is not 0. `parse` gives an `Err`, and `?` returns it from `main`."
  - text: "`Error: ParseIntError { kind: Empty }` only"
    why: "`println!(\"start\")` runs before the failing line."
  - text: "It does not build, because `main` cannot return a `Result`"
    why: "`main` may return `Result<(), E>`. Rust prints `Error:` and the error when it is an `Err`."
explain: "The `?` returns the `Err` from `main`; Rust prints it with `{:?}` after `Error:`."
````

## The error types must match

`?` hands the error up as it is. So the error it meets must be the type the function promised. Here the function promises a `String` and `parse` gives a `ParseIntError`:

```rust
fn price_in_cents(text: &str) -> Result<u32, String> {
    let cents = text.parse::<u32>()?;
    Ok(cents)
}

fn main() {
    println!("{:?}", price_in_cents("250"));
}
```

```console
$ cargo build
   Compiling question_mark v0.1.0 (/home/learner/lab/errors-as-values/question_mark)
error[E0277]: `?` couldn't convert the error to `String`
 --> src/main.rs:2:36
  |
1 | fn price_in_cents(text: &str) -> Result<u32, String> {
  |                                  ------------------- expected `String` because of this
2 |     let cents = text.parse::<u32>()?;
  |                      --------------^ the trait `From<ParseIntError>` is not implemented for `String`
  |                      |
  |                      this can't be annotated with `?` because it has type `Result<_, ParseIntError>`
  |
  = note: the question mark operation (`?`) implicitly performs a conversion on the error value using the `From` trait
  = help: `String` implements trait `From<T>`:
            From<&String>
            From<&mut str>
            From<&str>
            From<Box<str>>
            From<Cow<'_, str>>
            From<char>

For more information about this error, try `rustc --explain E0277`.
error: could not compile `question_mark` (bin "question_mark") due to 1 previous error
```

Read the first lines and the arrows; the list at the end is detail you can skip. "`?` couldn't convert the error to `String`": the function promised a `String` error (the line marked "expected `String` because of this"), and this `parse` gives a `Result<_, ParseIntError>`. A **trait**, which you meet in [[functions-as-values]], is a promise a type keeps; here the message means that Rust knows no way to make a `String` from a `ParseIntError` by itself.

There are two fixes. One is to promise the error you really have: `-> Result<u32, ParseIntError>`, as `line_total` did. The other is to turn the error into the promised type yourself, before passing it up. `let else` does that neatly, and lets you write a better message too:

```rust
fn price_in_cents(text: &str) -> Result<u32, String> {
    let Ok(cents) = text.parse::<u32>() else {
        return Err(format!("{text:?} is not a price in cents"));
    };
    Ok(cents)
}

fn line_total(price: &str, quantity: &str) -> Result<u32, String> {
    let price = price_in_cents(price)?;
    let Ok(quantity) = quantity.parse::<u32>() else {
        return Err(format!("{quantity:?} is not a quantity"));
    };
    Ok(price * quantity)
}

fn main() {
    let lines = [("250", "3"), ("2.50", "3"), ("250", "three")];

    for (price, quantity) in lines {
        match line_total(price, quantity) {
            Ok(cents) => println!("{cents} cents"),
            Err(message) => println!("error: {message}"),
        }
    }
}
```

```console
$ cargo run
   Compiling question_mark v0.1.0 (/home/learner/lab/errors-as-values/question_mark)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/question_mark`
750 cents
error: "2.50" is not a price in cents
error: "three" is not a quantity
```

- `price_in_cents` turns a failed `parse` into a `String` that says which text was wrong.
- In `line_total`, `price_in_cents(price)?` works: both promise a `String` error, so `?` can pass it up unchanged.
- The next lesson goes one better, with an error type of your own that every function in the chain shares.

## ? on an Option

`?` also works on an `Option`, in a function that returns an `Option`: a `Some` gives its value, and a `None` returns `None` at once.

```rust
// how much warmer the last reading is than the first, if there are any readings
fn change(readings: &[i32]) -> Option<i32> {
    let first = readings.first()?;
    let last = readings.last()?;
    Some(last - first)
}

fn main() {
    println!("{:?}", change(&[18, 21, 24]));
    println!("{:?}", change(&[]));
}
```

```console
$ cargo run
   Compiling question_mark v0.1.0 (/home/learner/lab/errors-as-values/question_mark)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/question_mark`
Some(6)
None
```

`first()` and `last()` give the first and the last item of a slice, as an `Option`: `None` when the slice is empty. With no readings, the first `?` returns `None` from `change`.

`?` keeps the two apart, though: in a function that returns a `Result`, a `?` on an `Option` is E0277 again, "the `?` operator can only be used on `Result`s, not `Option`s, in a function that returns `Result`". Turn the `Option` into a `Result` with a `let else`, as above, and return the `Err` you want.

````quiz
id: predict-option-question-mark
question: |
  What does this program print?

  ```rust
  fn second_length(words: &[&str]) -> Option<usize> {
      let word = words.get(1)?;
      Some(word.len())
  }

  fn main() {
      println!("{:?}", second_length(&["tea", "milk"]));
      println!("{:?}", second_length(&["tea"]));
  }
  ```
options:
  - text: "`Some(4)`, then `None`"
    correct: true
  - text: "`Some(3)`, then `None`"
    why: "`get(1)` is the second item, `\"milk\"`, since counting starts at 0."
  - text: "`Some(4)`, then a panic"
    why: "`get` gives `None` for an index past the end, and `?` returns that `None`. Only `words[1]` would panic."
  - text: "`4`, then `0`"
    why: "The function returns an `Option`, and `{:?}` prints the `Some` around the value."
explain: "With one word, `words.get(1)` is `None`, and `?` returns `None` from `second_length` at once."
````

```quiz
id: where-question-mark-works
question: "In which function can `text.parse::<u32>()?` be written as it is?"
options:
  - text: "`fn parse_price(text: &str) -> Result<u32, ParseIntError>`"
    correct: true
  - text: "`fn main()`"
    why: "This `main` returns `()`, which cannot hold an error. That is E0277."
  - text: "`fn parse_price(text: &str) -> Result<u32, String>`"
    why: "The error would be a `ParseIntError`, and the function promises a `String`: \"`?` couldn't convert the error to `String`\"."
  - text: "`fn parse_price(text: &str) -> Option<u32>`"
    why: "A `?` on a `Result` needs a function that returns a `Result`; an `Option` cannot hold the error."
explain: "`?` returns the error from the function it is in, so that function must return a `Result` with the same error type."
```

````quiz
id: predict-double
question: |
  What does this program print?

  ```rust
  use std::num::ParseIntError;

  fn double(text: &str) -> Result<u32, ParseIntError> {
      let n = text.parse::<u32>()?;
      Ok(n * 2)
  }

  fn main() {
      for text in ["5", "five", "21"] {
          match double(text) {
              Ok(n) => println!("{n}"),
              Err(_) => println!("skip"),
          }
      }
  }
  ```
options:
  - text: "`10`, `skip`, `42`"
    correct: true
  - text: "`10`, then the program stops"
    why: "`?` returns the error from `double`, not from `main`. The `match` in `main` handles it, and the loop goes on."
  - text: "`10`, `0`, `42`"
    why: "On an `Err`, `?` leaves `double` before `n * 2`, and `main` prints `skip`."
explain: "Each call either gives `Ok` with double the number or passes the error up to `main`, where the `Err(_)` arm prints `skip`."
````

## Practice

````task
id: use-the-question-mark
title: Shorten it with ?
goal: |
  `~/lab/errors-as-values/timetable` works out how long trains take from their timetable. Its two functions, `minutes_of_day` and `journey_minutes`, pass errors up by hand, with four `match`es and four `return Err(error)`s. Rewrite both with `?` instead, so that no `return Err` is left and `main` keeps the only `match`. The program must print the same three lines as before, with no warnings:

  ```text
  07:45 to 09:10 takes 85 minutes
  12:05 to 13:x0: the timetable has a bad time (invalid digit found in string)
  18:30 to 21:00 takes 150 minutes
  ```
hints:
  - "Run it first and keep the three lines it prints: they must not change."
  - "`let hours = match hours.parse::<u32>() { Ok(number) => number, Err(error) => return Err(error), };` becomes `let hours = hours.parse::<u32>()?;`."
  - "The same goes for the two `match`es on `minutes_of_day(...)` in `journey_minutes`."
folder: /home/learner/lab/errors-as-values/timetable
setup: |
  @include shared/question-mark.sh
checks:
  - name: The program prints the two journeys and the bad time, as before
    run: sy-run /home/learner/lab/errors-as-values/timetable
    expect: |-
      07:45 to 09:10 takes 85 minutes
      12:05 to 13:x0: the timetable has a bad time (invalid digit found in string)
      18:30 to 21:00 takes 150 minutes
  - name: src/main.rs has no return Err left, and one match, in main
    run: |
      grep -c 'return Err' /home/learner/lab/errors-as-values/timetable/src/main.rs
      grep -c -w 'match' /home/learner/lab/errors-as-values/timetable/src/main.rs
    expect: |-
      0
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-as-values/timetable
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-as-values/timetable
  cat > src/main.rs <<'RS'
  use std::num::ParseIntError;

  // minutes since midnight for a time written as hours and minutes, such as "07" and "45"
  fn minutes_of_day(hours: &str, minutes: &str) -> Result<u32, ParseIntError> {
      let hours = hours.parse::<u32>()?;
      let minutes = minutes.parse::<u32>()?;
      Ok(hours * 60 + minutes)
  }

  // how many minutes a train takes, from its departure to its arrival on the same day
  fn journey_minutes(depart: (&str, &str), arrive: (&str, &str)) -> Result<u32, ParseIntError> {
      let start = minutes_of_day(depart.0, depart.1)?;
      let end = minutes_of_day(arrive.0, arrive.1)?;
      Ok(end - start)
  }

  fn main() {
      // each train's departure and arrival, as hours and minutes; one was typed wrong
      let trains = [
          (("07", "45"), ("09", "10")),
          (("12", "05"), ("13", "x0")),
          (("18", "30"), ("21", "00")),
      ];

      for (depart, arrive) in trains {
          let route = format!("{}:{} to {}:{}", depart.0, depart.1, arrive.0, arrive.1);
          match journey_minutes(depart, arrive) {
              Ok(minutes) => println!("{route} takes {minutes} minutes"),
              Err(error) => println!("{route}: the timetable has a bad time ({error})"),
          }
      }
  }
  RS
  cargo run
````

```task
id: playlist-length
title: Add up a playlist
goal: |
  `~/lab/errors-as-values/playlist` is a library for a music player. Write its two functions, in `src/lib.rs`:

  - `track_seconds(minutes, seconds)` gives the length of one track in seconds: `track_seconds("3", "25")` is `Ok(205)`. When either text is not a whole number, it gives back the error from `parse`.
  - `playlist_seconds(tracks)` adds up the lengths of all the tracks, and gives `Ok(0)` for an empty list. The first track whose length is not a number makes it fail with that track's error, and the tracks after it are not looked at.

  Use `?` to pass the errors up. `cargo build` in the folder tells you whether it builds; the checks call both functions.
hints:
  - "In `track_seconds`: `let minutes = minutes.parse::<u32>()?;`, the same for `seconds`, then `Ok(minutes * 60 + seconds)`."
  - "In `playlist_seconds`: a `let mut total = 0;`, a `for (minutes, seconds) in tracks` loop that does `total += track_seconds(minutes, seconds)?;`, and `Ok(total)` after the loop."
folder: /home/learner/lab/errors-as-values/playlist
setup: |
  @include shared/question-mark.sh
checks:
  - name: track_seconds gives a track's length, or the error from parse
    run: |
      sy-test /home/learner/lab/errors-as-values/playlist <<'RS'
      use playlist::track_seconds;
      #[test]
      fn lengths() { assert_eq!(track_seconds("3", "25"), Ok(205)); assert_eq!(track_seconds("0", "59"), Ok(59)); assert_eq!(track_seconds("10", "0"), Ok(600)); }
      #[test]
      fn bad_lengths() { assert_eq!(track_seconds("3", "2x"), Err("2x".parse::<u32>().unwrap_err())); assert_eq!(track_seconds("", "10"), Err("".parse::<u32>().unwrap_err())); }
      RS
    expect: ok
  - name: playlist_seconds adds up every track
    run: |
      sy-test /home/learner/lab/errors-as-values/playlist <<'RS'
      use playlist::playlist_seconds;
      #[test]
      fn totals() { assert_eq!(playlist_seconds(&[("3", "25"), ("4", "05"), ("2", "30")]), Ok(600)); assert_eq!(playlist_seconds(&[("1", "00")]), Ok(60)); assert_eq!(playlist_seconds(&[]), Ok(0)); }
      RS
    expect: ok
  - name: playlist_seconds fails with the first bad track's error
    run: |
      sy-test /home/learner/lab/errors-as-values/playlist <<'RS'
      use playlist::playlist_seconds;
      #[test]
      fn first_error() { assert_eq!(playlist_seconds(&[("3", "25"), ("x", "05"), ("", "30")]), Err("x".parse::<u32>().unwrap_err())); assert_eq!(playlist_seconds(&[("", "1"), ("x", "2")]), Err("".parse::<u32>().unwrap_err())); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/errors-as-values/playlist
  cat > src/lib.rs <<'RS'
  use std::num::ParseIntError;

  // the length in seconds of one track, written as minutes and seconds, such as "3" and "25"
  pub fn track_seconds(minutes: &str, seconds: &str) -> Result<u32, ParseIntError> {
      let minutes = minutes.parse::<u32>()?;
      let seconds = seconds.parse::<u32>()?;
      Ok(minutes * 60 + seconds)
  }

  // the length in seconds of a whole playlist: every track's length, added up; the first track
  // whose length is not a number makes it fail with that track's error
  pub fn playlist_seconds(tracks: &[(&str, &str)]) -> Result<u32, ParseIntError> {
      let mut total = 0;
      for (minutes, seconds) in tracks {
          total += track_seconds(minutes, seconds)?;
      }
      Ok(total)
  }
  RS
  cargo build
```

```mistakes
- **`?` in a function that returns nothing.** `?` in a plain `fn main()` is `` error[E0277]: the `?` operator can only be used in a function that returns `Result` or `Option` ``. Handle the error with a `match` there, or give the function a `Result` type.
- **Error types that do not match.** `?` on a `parse` in a function that returns `Result<u32, String>` is `` error[E0277]: `?` couldn't convert the error to `String` ``. Promise the error you have, or turn it into a `String` with `let else` and `return Err(...)`.
- **Forgetting `Ok(())` at the end.** A `fn main() -> Result<(), ParseIntError>` whose last line is a `println!` is `error[E0308]: mismatched types`, "expected `Result<(), ParseIntError>`, found `()`". End it with `Ok(())`.
- **`?` on an `Option` in a function that returns a `Result`.** That is `` error[E0277]: the `?` operator can only be used on `Result`s, not `Option`s, in a function that returns `Result` ``. Use `let Some(value) = ... else { return Err(...); };` to choose the error.
- **Thinking `?` handles the error.** It only passes it on. If no function up the chain has a `match`, the error reaches `main`, and a `main` that returns `Result` ends the program with `Error:` and the error.
```

## Words from this lesson

- **propagate**: pass an error up to the caller instead of handling it where it happened.
- **`?`**: after a `Result`, take the value out of an `Ok`, or return the `Err` from the function at once; after an `Option`, the same with `Some` and `None`.
- **`return Err(...)`**: leave a function early, handing an error to its caller.
- **`use`**: a line that brings a name from the standard library into view, such as `use std::num::ParseIntError;`.
- **`()`**: Rust's empty value, which a function with no result gives back; `Ok(())` means "it worked, and there is nothing to hand back".
- **trait**: a promise a type keeps; the E0277 messages about `?` name one.
- **`first()` / `last()`**: the first or the last item of a slice, as an `Option`.
