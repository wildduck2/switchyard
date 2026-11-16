---
id: panic-or-result
title: Panic or Result?
summary: "Some failures are part of normal life: a passenger picks a zone that does not exist, a booking does not fit. Others mean the program itself is wrong. This lesson gives one question that decides between them, who can fix it?, and uses it: a `Result` and carry on for the first kind, a panic that stops the program for the second, `expect` where the code knows more than the compiler, and `Option` or `Result` in place of a crash on input a function should expect."
minutes: 35
objectives:
  - Decide between a panic and a `Result` by asking who can fix the problem
  - Report a failed item and carry on with the rest, instead of stopping at the first one
  - Stop with `panic!` when the program's own data or promises are broken, and with `expect` where a failure is impossible
  - Return an `Option` or a `Result` instead of panicking on input a function should expect
sources:
  - title: The Rust Programming Language, To panic! or Not to panic!
    url: https://doc.rust-lang.org/book/ch09-03-to-panic-or-not-to-panic.html
  - title: The Rust Programming Language, Unrecoverable Errors with panic!
    url: https://doc.rust-lang.org/book/ch09-01-unrecoverable-errors-with-panic.html
  - title: The standard library, the panic! macro
    url: https://doc.rust-lang.org/std/macro.panic.html
resources:
  - title: The Rust Programming Language, Guidelines for Error Handling
    url: https://doc.rust-lang.org/book/ch09-03-to-panic-or-not-to-panic.html#guidelines-for-error-handling
    kind: guide
    note: "The Book's rules for choosing, with the idea of a contract a caller can break."
  - title: Rust by Example, panic
    url: https://doc.rust-lang.org/rust-by-example/error/panic.html
    kind: guide
    note: A short example of calling `panic!` yourself, and what the program prints when it does.
---

## Two programs, two problems

A ticket machine asks a passenger which zone they are going to, and they press 4. There is no zone 4. The machine should say so and let them choose again; the next passenger in the queue does not care what the last one pressed.

Now a different program, one that works out fares from a list of journeys written into its own code. One journey goes through zone 4, which does not exist. That is not a passenger's mistake: the program itself is wrong, and every fare it works out from here on may be wrong too.

Both are "zone 4 does not exist". The first should be reported and the program should carry on; the second should stop the program, loudly, so that a programmer fixes it. This lesson is about telling the two apart.

## The question: who can fix it?

Ask who could fix the problem:

- **The person using the program, or the world outside it**: a mistyped number, a full train, a sensor that skipped a reading. These are **expected failures**: they happen while a correct program is being used. Return a `Result`, and let the caller report it and carry on.
- **Only a programmer, by changing the code**: the program's own data is wrong, or one part of it broke a promise another part relies on. That is a **bug**. Panic, so that the program stops before it does damage, and the message points at the bug.

The Rust Book puts it the same way: "when failure is expected, it's more appropriate to return a `Result` than to make a `panic!` call", and a panic is for a **bad state**, "when some assumption, guarantee, contract, or invariant has been broken".

| What went wrong | Who can fix it | Choose |
| --- | --- | --- |
| a passenger chose zone 4 at the machine | the passenger | `Result` |
| a booking asks for more seats than are left | the customer | `Result` |
| a reading from a sensor is missing | nobody right now; the program should go on | `Option` or `Result` |
| a journey in the program's own list has zone 4 | a programmer | panic |
| the program computed an index that is past the end of its own list | a programmer | panic |
| `"25".parse::<u32>()` on text written into the code fails | it cannot fail | `expect` |

The programs live in a project of their own:

```sh runnable
mkdir -p ~/lab/errors-as-values && cd ~/lab/errors-as-values && cargo new panic_or_result && cd panic_or_result
```

## Report and carry on

A bank runs the day's payments from one account. One payment is too large for the balance. Here is the program written with `unwrap`, which turns every refusal into a panic:

```rust
fn withdraw(balance: u32, amount: u32) -> Result<u32, String> {
    if amount > balance {
        return Err(format!("cannot take {amount} from a balance of {balance}"));
    }
    Ok(balance - amount)
}

fn main() {
    // the day's payments from one account, in order
    let payments = [40, 25, 500, 10];
    let mut balance = 100;

    for amount in payments {
        balance = withdraw(balance, amount).unwrap();
        println!("paid {amount}, balance {balance}");
    }
    println!("end of day: {balance}");
}
```

```console
$ cargo run
   Compiling panic_or_result v0.1.0 (/home/learner/lab/errors-as-values/panic_or_result)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/panic_or_result`
paid 40, balance 60
paid 25, balance 35

thread 'main' (45233) panicked at src/main.rs:14:45:
called `Result::unwrap()` on an `Err` value: "cannot take 500 from a balance of 35"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

A payment of 500 from a balance of 35 is an expected failure: it happens to accounts every day. Yet it stopped the whole day, and the payment of 10 after it, which would have worked, never ran. Handle the `Err` instead, and the rest of the batch goes on:

```rust
fn withdraw(balance: u32, amount: u32) -> Result<u32, String> {
    if amount > balance {
        return Err(format!("cannot take {amount} from a balance of {balance}"));
    }
    Ok(balance - amount)
}

fn main() {
    // the day's payments from one account, in order
    let payments = [40, 25, 500, 10];
    let mut balance = 100;

    for amount in payments {
        match withdraw(balance, amount) {
            Ok(left) => {
                balance = left;
                println!("paid {amount}, balance {balance}");
            }
            Err(message) => println!("refused {amount}: {message}"),
        }
    }
    println!("end of day: {balance}");
}
```

```console
$ cargo run
   Compiling panic_or_result v0.1.0 (/home/learner/lab/errors-as-values/panic_or_result)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/panic_or_result`
paid 40, balance 60
paid 25, balance 35
refused 500: cannot take 500 from a balance of 35
paid 10, balance 25
end of day: 25
```

- The `Ok` arm changes `balance` only when the payment went through.
- The `Err` arm reports the refusal and leaves `balance` as it was.
- The loop goes on to the payment of 10, and the day ends with a true balance.

`withdraw` itself did not change: it reported the failure as a `Result` from the start. What changed is that the caller stopped turning that report into a crash.

````quiz
id: predict-batch-carries-on
question: |
  What does this program print?

  ```rust
  fn book(free: u32, wanted: u32) -> Result<u32, String> {
      if wanted > free {
          return Err(format!("only {free} left"));
      }
      Ok(free - wanted)
  }

  fn main() {
      let mut free = 5;
      for wanted in [2, 4, 3] {
          match book(free, wanted) {
              Ok(left) => free = left,
              Err(message) => println!("refused {wanted}: {message}"),
          }
      }
      println!("{free} free");
  }
  ```
options:
  - text: "`refused 4: only 3 left`, then `0 free`"
    correct: true
  - text: "`refused 4: only 3 left`, then `3 free`"
    why: "After the refusal the loop goes on, and the booking of 3 fits in the 3 seats left."
  - text: "`refused 4: only 5 left`, then `0 free`"
    why: "The first booking took 2 of the 5 seats, so `free` is 3 when the 4 is asked for."
  - text: "`refused 4: only 3 left`, and then the program stops"
    why: "The `Err` arm only prints. Nothing stops the loop."
explain: "2 is booked (3 left), 4 is refused, 3 is booked (0 left). Only the refusal prints inside the loop."
````

````quiz
id: predict-batch-unwrap
question: |
  The same bookings, with `unwrap`. What does the program print before it stops?

  ```rust
  fn book(free: u32, wanted: u32) -> Result<u32, String> {
      if wanted > free {
          return Err(format!("only {free} left"));
      }
      Ok(free - wanted)
  }

  fn main() {
      let mut free = 5;
      for wanted in [2, 4, 3] {
          free = book(free, wanted).unwrap();
          println!("{free} free");
      }
  }
  ```
options:
  - text: "`3 free`, then a panic with ``called `Result::unwrap()` on an `Err` value: \"only 3 left\"``"
    correct: true
  - text: "`3 free`, `0 free`"
    why: "The booking of 4 does not fit in 3 seats, so `unwrap` panics there; the booking of 3 never runs."
  - text: "A panic before anything prints"
    why: "The first booking, 2 of 5 seats, works, and its line prints before the second one fails."
explain: "`unwrap` turns the expected refusal into a panic, and the bookings after it are lost."
````

## Stop: the program itself is wrong

Now the fares program, whose list of journeys is written in its own code. Its price table knows zones 1 to 3, and a zone outside them can only mean a mistake in the program. **`panic!`** stops the program on purpose, with a message you write:

```rust
// the price in cents of a ticket for one zone; the network has zones 1 to 3
fn zone_price(zone: u32) -> u32 {
    match zone {
        1 => 250,
        2 => 320,
        3 => 410,
        _ => panic!("there is no zone {zone}; zones are 1 to 3"),
    }
}

fn main() {
    // a journey through zones 1, 2 and then 4: a mistake in the program's own data
    let journey = [1, 2, 4];
    let mut total = 0;

    for zone in journey {
        total += zone_price(zone);
        println!("zone {zone}, total so far {total}");
    }
}
```

```console
$ cargo run
   Compiling panic_or_result v0.1.0 (/home/learner/lab/errors-as-values/panic_or_result)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/panic_or_result`
zone 1, total so far 250
zone 2, total so far 570

thread 'main' (48450) panicked at src/main.rs:7:14:
there is no zone 4; zones are 1 to 3
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `panic!("...")` works like `println!`, `{zone}` included, but it stops the program and prints the message as a panic.
- The panic names the line of the `panic!`, and the message says what was wrong. A programmer reading it knows where to look.
- Going on would have been worse: a fare with a made-up price for zone 4 looks like a real fare.

If a passenger chose the zone, the same function should return a `Result`, because then zone 4 is an expected failure:

```rust
// the price in cents of a ticket for the zone a passenger chose at the machine
fn zone_price(zone: u32) -> Result<u32, String> {
    match zone {
        1 => Ok(250),
        2 => Ok(320),
        3 => Ok(410),
        _ => Err(format!("there is no zone {zone}; choose 1, 2 or 3")),
    }
}

fn main() {
    // what passengers chose today
    for zone in [2, 4, 1] {
        match zone_price(zone) {
            Ok(cents) => println!("zone {zone}: {cents} cents"),
            Err(message) => println!("zone {zone}: {message}"),
        }
    }
}
```

```console
$ cargo run
   Compiling panic_or_result v0.1.0 (/home/learner/lab/errors-as-values/panic_or_result)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/panic_or_result`
zone 2: 320 cents
zone 4: there is no zone 4; choose 1, 2 or 3
zone 1: 250 cents
```

The same check, the same zone 4; the answer depends only on where the number came from.

## When you know more than the compiler

Sometimes a step returns a `Result` even though you can see it will never fail. The compiler cannot see that:

```rust
fn main() {
    let minutes = "25".parse::<u32>().expect("25 is written in digits, so it parses");
    println!("{minutes} minutes");
}
```

```console
$ cargo run
   Compiling panic_or_result v0.1.0 (/home/learner/lab/errors-as-values/panic_or_result)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/panic_or_result`
25 minutes
```

The text is written in the program, not typed by anyone, so it is always `"25"`. Handling an `Err` that cannot happen would be code nobody can test. `expect` is right here, with a message that says why it cannot fail: if someone later changes the text to `"twenty-five"`, the panic tells them which promise they broke.

## A crash a function should not cause

A function that computes an average divides by the number of readings. Called with no readings at all, it divides by zero:

```rust
fn average(readings: &[i32]) -> i32 {
    let mut total = 0;
    for reading in readings {
        total += reading;
    }
    total / readings.len() as i32
}

fn main() {
    println!("{}", average(&[18, 21, 24]));
    println!("{}", average(&[]));
}
```

```console
$ cargo run
   Compiling panic_or_result v0.1.0 (/home/learner/lab/errors-as-values/panic_or_result)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/panic_or_result`
21

thread 'main' (51266) panicked at src/main.rs:6:5:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`readings.len() as i32` turns the count of readings, a `usize`, into an `i32`, so that it can divide the total. An empty list of readings is not a bug: a sensor that sent nothing today is an ordinary day. So the function should say "there is no average" instead of crashing, and an `Option` says exactly that:

```rust
// the average of some readings, or None when there are none to average
fn average(readings: &[i32]) -> Option<i32> {
    if readings.is_empty() {
        return None;
    }
    let mut total = 0;
    for reading in readings {
        total += reading;
    }
    Some(total / readings.len() as i32)
}

fn main() {
    println!("{:?}", average(&[18, 21, 24]));
    println!("{:?}", average(&[]));
}
```

```console
$ cargo run
   Compiling panic_or_result v0.1.0 (/home/learner/lab/errors-as-values/panic_or_result)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/panic_or_result`
Some(21)
None
```

Choose `Option` when "nothing" needs no explanation, as here, and `Result` when the caller needs to know why. Rust's own lists do the same: `readings[5]` panics when there is no item 5, and `readings.get(5)`, from [[lists]], gives back an `Option` for a caller who expects that the item may be missing.

## Leave the choice to the caller

A function deep inside a program rarely knows whether a failure should stop everything. `withdraw` cannot tell whether it runs in a cash machine, which should show a message, or in a batch of payments, which should go on with the next one. So a function that meets an expected failure returns a `Result`, and the choice is made by the code that knows the situation, often `main`.

The one exception is a quick experiment, a program you write to try something and then throw away. There `unwrap` keeps the code short, and that is fine. Before anyone else uses the program, go through every `unwrap`: handle the `Err`, or turn it into an `expect` that says why it cannot happen.

```quiz
id: choose-typed-date
question: "A booking form gets the date `31-02`, which does not exist. What should the function that reads dates do?"
options:
  - text: Return an `Err` that says the date does not exist, so the form can ask again
    correct: true
  - text: "`panic!`, because the date is impossible"
    why: The person who typed it can fix it. A typing mistake is an expected failure, not a bug in the program.
  - text: Return the 28th of February instead
    why: A made-up default looks like real data, and the person never learns of their mistake.
explain: "Who can fix it? The person typing. So: a `Result`."
```

```quiz
id: choose-own-table
question: "A program builds a table of 12 months itself, then reads month 13 from it, because of a mistake in a loop it computes. What fits best?"
options:
  - text: "A panic: the program broke its own promise, and only a programmer can fix it"
    correct: true
  - text: A `Result`, so that the caller can try month 12 instead
    why: No caller can do anything useful about a bug in the loop. Every caller would have to handle an error that should never happen.
  - text: Read some other month and carry on
    why: Going on with wrong data hides the bug and spreads its damage.
explain: "Indexing past the end already panics in Rust, for this reason: an index the program computed wrongly is a bug."
```

```quiz
id: choose-literal
question: "`let port: u16 = \"8080\".parse().expect(\"8080 is a valid port number\");` with the text written in the program. Is `expect` right here?"
options:
  - text: Yes. The text is fixed in the code and always parses, and the message says why
    correct: true
  - text: "No. Every `Result` must be handled with `match`"
    why: "A `match` with an `Err` arm that can never run is code nobody can test. `expect` with the reason is clearer."
  - text: "No. `parse` should never be used on text written in the program"
    why: "It is fine; the program just knows more than the compiler about this text."
explain: "When you know more than the compiler, `expect` with a message that says why it cannot fail."
```

```quiz
id: choose-two-kinds
question: "Which two situations should panic?"
options:
  - text: "The program's own list of prices, written into its code, has a negative price"
    correct: true
    why: "Only a programmer can fix the program's own data."
  - text: "A function is promised by its own program that a count is never 0, and it is 0"
    correct: true
    why: "Some part of the program broke a promise another part relies on: a bug."
  - text: "A customer asks to withdraw more than their balance"
    why: "That happens every day to correct programs. Return a `Result`."
  - text: "A file the user named does not exist"
    why: "The user can fix it by naming another file. Return a `Result`; [[input-and-output]] shows how."
explain: "Panic for bugs, broken promises inside the program. Return a `Result` for what the outside world does."
```

## Practice

````task
id: report-and-carry-on
title: Report and carry on
goal: |
  `~/lab/errors-as-values/cinema` books the evening's seats for a showing, one booking at a time. A booking that does not fit is an ordinary event, but the program turns it into a panic with `expect` and loses every booking after it. Make it report each refused booking and carry on, without changing `book`, so that it prints these six lines, with no warnings:

  ```text
  booked 4, 6 free
  refused 9: only 6 seats are left
  refused 0: a booking needs at least one seat
  booked 3, 3 free
  booked 2, 1 free
  seats still free: 1
  ```
hints:
  - "Replace `free = book(free, wanted).expect(...)` and the `println!` after it with a `match book(free, wanted)`."
  - "In the `Ok(left)` arm, set `free = left;` and print the booking; in the `Err(message)` arm, print `refused {wanted}: {message}`."
folder: /home/learner/lab/errors-as-values/cinema
setup: |
  @include shared/panic-or-result.sh
checks:
  - name: The program reports the two refused bookings and books the rest
    run: sy-run /home/learner/lab/errors-as-values/cinema
    expect: |-
      booked 4, 6 free
      refused 9: only 6 seats are left
      refused 0: a booking needs at least one seat
      booked 3, 3 free
      booked 2, 1 free
      seats still free: 1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-as-values/cinema
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-as-values/cinema
  cat > src/main.rs <<'RS'
  // books `wanted` seats for a showing with `free` seats left, and gives back how many stay free
  fn book(free: u32, wanted: u32) -> Result<u32, String> {
      if wanted == 0 {
          return Err(String::from("a booking needs at least one seat"));
      }
      if wanted > free {
          return Err(format!("only {free} seats are left"));
      }
      Ok(free - wanted)
  }

  fn main() {
      // the evening's bookings, in the order they came in
      let bookings = [4, 9, 0, 3, 2];
      let mut free = 10;

      for wanted in bookings {
          match book(free, wanted) {
              Ok(left) => {
                  free = left;
                  println!("booked {wanted}, {free} free");
              }
              Err(message) => println!("refused {wanted}: {message}"),
          }
      }
      println!("seats still free: {free}");
  }
  RS
  cargo run
````

```task
id: no-panic-for-people
title: No panic for a typing mistake
goal: |
  `~/lab/errors-as-values/bills` is a library for a restaurant's till. Its `split_bill` shares a bill evenly between a number of people that a waiter types in, and panics when that number is 0. A waiter's typing mistake is not a bug in the program, so change `split_bill` to return `Result<u32, String>`: `Ok` with each person's share, rounded up to a whole cent as now, or an `Err` with a message when the number of people is 0. It must never panic.
hints:
  - "Change the return type to `Result<u32, String>`."
  - "Replace the `panic!` with `return Err(String::from(\"...\"));`."
  - "Wrap both answers at the end in `Ok`: `Ok(share)` and `Ok(share + 1)`."
folder: /home/learner/lab/errors-as-values/bills
setup: |
  @include shared/panic-or-result.sh
checks:
  - name: A bill is split evenly, each share rounded up to a whole cent
    run: |
      sy-test /home/learner/lab/errors-as-values/bills <<'RS'
      use bills::split_bill;
      #[test]
      fn shares() { assert_eq!(split_bill(1000, 4), Ok(250)); assert_eq!(split_bill(1000, 3), Ok(334)); assert_eq!(split_bill(999, 1), Ok(999)); assert_eq!(split_bill(0, 2), Ok(0)); }
      RS
    expect: ok
  - name: Zero people gives an Err, not a panic
    run: |
      sy-test /home/learner/lab/errors-as-values/bills <<'RS'
      use bills::split_bill;
      #[test]
      fn zero_people() { assert!(split_bill(1000, 0).is_err()); assert!(split_bill(0, 0).is_err()); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/errors-as-values/bills
  cat > src/lib.rs <<'RS'
  // splits a restaurant bill of `total_cents` evenly between `people`, rounding each share up to
  // a whole cent so that the bill is always covered; `people` is what a waiter typed into the
  // till, so it can be any number
  pub fn split_bill(total_cents: u32, people: u32) -> Result<u32, String> {
      if people == 0 {
          return Err(String::from("a bill is split between at least 1 person"));
      }
      let share = total_cents / people;
      if total_cents % people == 0 {
          Ok(share)
      } else {
          Ok(share + 1)
      }
  }
  RS
  cargo build
```

```mistakes
- **`unwrap` or `expect` on an expected failure.** A booking that does not fit, a typed number that is not one: with `unwrap` each stops the whole program with ``called `Result::unwrap()` on an `Err` value``, and every item after it is lost. Handle the `Err`.
- **Panicking inside a function on input it should expect.** A function that panics on 0 people decides for every caller that a typing mistake ends the program. Return a `Result`, and let the caller choose.
- **A `Result` for a bug.** If only a programmer can fix it, every caller's `Err` arm is code that can never do anything useful. Panic, with a message that says which promise broke.
- **An `expect` message that says what happened instead of what should be true.** `expect("parse failed")` repeats what the panic already says. `expect("25 is written in digits, so it parses")` tells the reader which promise broke.
- **Dividing by a count that can be 0.** `total / readings.len() as i32` with no readings panics with `attempt to divide by zero`. Check first, and return `None` or an `Err`.
```

## Words from this lesson

- **expected failure**: a failure that happens while a correct program is being used, such as a typing mistake; return a `Result`.
- **bug**: a mistake in the program itself, which only changing the code can fix; panic.
- **bad state**: what the Book calls a situation where a promise inside the program has been broken.
- **`panic!`**: stops the program on purpose, with a message written like `println!`.
- **report and carry on**: handle a failed item's `Err`, say what happened, and go on with the next item.
- **`as`**: turns a number into another number type, as in `readings.len() as i32`.
- **quick experiment**: a program written to try something and thrown away, where `unwrap` is fine.
