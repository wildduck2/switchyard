---
id: handling-a-result
title: Handling a Result
summary: "`match` always works on a `Result`, but Rust has shorter ways too: `let else` and `if let` from the last module, `unwrap_or` for a default, and `expect` and `unwrap`, which panic on an `Err`. Each one costs something different. This lesson tries them all on the same thermometer readings and says when each is the right choice."
minutes: 35
objectives:
  - Handle a `Result` with `match`, `let else` and `if let`
  - Replace an error with a default using `unwrap_or`, and say what that hides
  - Turn an error into a panic with `expect` and `unwrap`, read the panic message, and word an `expect` message well
  - Choose the way that fits what the program must do when a step fails
sources:
  - title: The Rust Programming Language, Shortcuts for Panic on Error
    url: https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html#shortcuts-for-panic-on-error
  - title: The standard library, Result
    url: https://doc.rust-lang.org/std/result/enum.Result.html
  - title: Rust by Example, let-else
    url: https://doc.rust-lang.org/rust-by-example/flow_control/let_else.html
resources:
  - title: The standard library, std::result, Method overview
    url: https://doc.rust-lang.org/std/result/index.html#method-overview
    kind: reference
    note: "Every method a `Result` has, grouped by what it does; `unwrap_or`, `expect`, `is_ok` and `ok` are all there."
  - title: Rustlings, error handling exercises
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/13_error_handling
    kind: lab
    note: Small programs to fix by handling their `Result`s, the same kind of practice as this lesson's tasks.
---

## You have a Result: now what?

A weather station sends you hourly temperatures as text, and you want their average. Most readings are numbers; now and then the sensor sends `"n/a"` or nothing at all. For each reading, `parse` gives you a `Result`, and you have to decide what a bad one means: skip it, count it as some fixed number, or stop the whole program?

The `match` from the last lesson can do any of these, but it takes four or five lines every time. Rust has shorter ways, and each one makes a different decision for you. This lesson shows all of them on the same readings, so you can see what each one costs.

## The ways at a glance

| Way | When it is `Ok` | When it is `Err` | What it costs |
| --- | --- | --- | --- |
| `match` | your code for `Ok` runs | your code for `Err` runs | the most lines, and nothing is hidden |
| `let else` | you get the value | your code must leave: `continue`, `break` or `return` | a few lines; the error itself is not used |
| `if let Ok(...)` | your code runs | nothing happens | the failure passes silently |
| `unwrap_or(default)` | you get the value | you get the default | the failure passes silently, and the default looks like real data |
| `expect("why")` | you get the value | the program panics with your message | the whole program stops |
| `unwrap()` | you get the value | the program panics with a general message | the whole program stops, and says little about why |

The programs live in a project of their own. Make it once:

```sh runnable
mkdir -p ~/lab/errors-as-values && cd ~/lab/errors-as-values && cargo new handling && cd handling
```

## The value or leave: let else

In [[enums-and-options]] you used `let else` on an `Option`. It works the same on a `Result`: the pattern `Ok(degrees)` either matches, and you have the value, or it does not, and the `else` block runs. The `else` block must leave, with `continue`, `break` or `return`, because after it the code needs a `degrees` that does not exist.

```rust
fn main() {
    let readings = ["21", "19", "hot", "23"];
    let mut total = 0;
    let mut count = 0;

    for text in readings {
        let Ok(degrees) = text.parse::<i32>() else {
            println!("skipping {text:?}");
            continue;
        };
        total += degrees;
        count += 1;
    }

    println!("average of {count} readings: {}", total / count);
}
```

```console
$ cargo run
   Compiling handling v0.1.0 (/home/learner/lab/errors-as-values/handling)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/handling`
skipping "hot"
average of 3 readings: 21
```

- `let Ok(degrees) = text.parse::<i32>() else { ... };` takes the number out when `parse` worked.
- When it did not, the `else` block prints which text it skips and `continue` starts the next turn of the loop, as in [[repetition]].
- `{text:?}` prints the text in quotes, so even an empty reading shows up as `""` instead of nothing.
- The average is of the three good readings: (21 + 19 + 23) / 3 is 21, in whole numbers.

This is the shape to reach for when a bad item should be skipped and the rest kept.

## Only when it worked: if let

`if let` runs a block only when the pattern matches, and does nothing otherwise:

```rust
fn main() {
    let price = "250";

    if let Ok(cents) = price.parse::<u32>() {
        println!("two of them cost {}", cents * 2);
    }

    println!("{}", "250".parse::<u32>().is_ok());
    println!("{}", "2.50".parse::<u32>().is_err());
    println!("{:?}", "2.50".parse::<u32>().ok());
}
```

```console
$ cargo run
   Compiling handling v0.1.0 (/home/learner/lab/errors-as-values/handling)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/handling`
two of them cost 500
true
true
None
```

- The `if let` block ran, because `"250"` is a number. Had the price been `"2.50"`, nothing would print at all. That silence is the cost: use `if let` when doing nothing really is the right reaction to a failure.
- **`is_ok()`** and **`is_err()`** ask which kind a `Result` is, and give back `true` or `false`. They are handy in an `if`, but they do not hand you the value.
- **`ok()`** turns a `Result` into an `Option`: `Ok(value)` becomes `Some(value)` and any `Err` becomes `None`. The error itself is thrown away.

## A default instead: unwrap_or

**`unwrap_or(default)`** gives you the value inside an `Ok`, or, when it is an `Err`, a **default**: a value you chose to use in place of a missing one. It is one short line. Here every reading that is not a number counts as 0:

```rust
fn main() {
    let readings = ["21", "19", "hot", "23"];
    let mut total = 0;

    for text in readings {
        total += text.parse::<i32>().unwrap_or(0);
    }

    println!("average: {}", total / 4);
}
```

```console
$ cargo run
   Compiling handling v0.1.0 (/home/learner/lab/errors-as-values/handling)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/handling`
average: 15
```

The program says 15, and the real average of the readings it had is 21. The `"hot"` became a reading of 0 degrees, and nothing on the screen says so. That is the cost of a default: the failure is gone, and the default looks exactly like real data.

A default is right when it really is the answer the program should use, not a way to make an error go quiet. A recipe step with no minutes written on it takes the usual time; a missing setting takes its standard value. A thermometer reading is not like that: 0 degrees is a temperature, and inventing one changes the result.

````quiz
id: predict-unwrap-or
question: |
  What does this program print?

  ```rust
  fn main() {
      let scores = ["8", "x", "10"];
      let mut total = 0;
      for text in scores {
          total += text.parse::<u32>().unwrap_or(0);
      }
      println!("{total}");
  }
  ```
options:
  - text: "`18`"
    correct: true
  - text: "`810`"
    why: "`parse` turns each text into a `u32`, and `+=` adds numbers. Text is never joined here."
  - text: The program panics on `"x"`
    why: "`unwrap_or` never panics. On an `Err` it gives the default, 0."
  - text: "`6`, the average"
    why: "The program only adds up; it never divides."
explain: "8 + 0 + 10 is 18. The `\"x\"` silently counted as 0."
````

## Stop the program: unwrap and expect

**`unwrap()`** gives you the value inside an `Ok`, and panics on an `Err`. It is the shortest way of all, and the bluntest:

```rust
fn main() {
    let readings = ["21", "19", "hot", "23"];

    for text in readings {
        let degrees = text.parse::<i32>().unwrap();
        println!("{degrees} degrees");
    }
}
```

```console
$ cargo run
   Compiling handling v0.1.0 (/home/learner/lab/errors-as-values/handling)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/handling`
21 degrees
19 degrees

thread 'main' (7709) panicked at src/main.rs:5:43:
called `Result::unwrap()` on an `Err` value: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Read the panic as in [[errors-and-debugging]]:

- `thread 'main' (7709) panicked at src/main.rs:5:43:` says where: line 5, column 43, the `unwrap`. The number in brackets is the thread's ID, which changes every run.
- ``called `Result::unwrap()` on an `Err` value:`` says what: `unwrap` met an `Err`. Then comes the error, printed with `{:?}`.
- The two good readings printed first. The third stopped the program, and `23` never printed.

**`expect("...")`** does the same, with a message of yours in front of the error. Write the message as what should have been true, so that the person who reads the panic learns which promise broke:

```rust
fn main() {
    let readings = ["21", "19", "hot", "23"];

    for text in readings {
        let degrees = text.parse::<i32>().expect("every reading should be a whole number");
        println!("{degrees} degrees");
    }
}
```

```console
$ cargo run
   Compiling handling v0.1.0 (/home/learner/lab/errors-as-values/handling)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/handling`
21 degrees
19 degrees

thread 'main' (8788) panicked at src/main.rs:5:43:
every reading should be a whole number: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Same place, same stop, and now the panic says which rule was broken: "every reading should be a whole number". That is why programmers who do panic choose `expect` over `unwrap`.

Both cost the same thing: the whole program stops at the first bad reading. For a thermometer that skips one reading, that is the wrong reaction. When a panic is the right one is the subject of this module's last lesson, "Panic or Result?". For now: if the failure can happen while the program is used, and it is not a bug in your own code, do not `unwrap`.

````quiz
id: predict-expect
question: |
  What does this program print when it runs?

  ```rust
  fn main() {
      let pages = "12a".parse::<u32>().expect("pages should be a number");
      println!("{pages}");
  }
  ```
options:
  - text: "A panic whose message is `pages should be a number: ParseIntError { kind: InvalidDigit }`, and nothing from `println!`"
    correct: true
  - text: "`12`"
    why: "`parse` does not stop at the first character it cannot read. The whole text must be a number, and `\"12a\"` is not."
  - text: "`pages should be a number`, and then the program carries on"
    why: "`expect` panics on an `Err`. The message is part of the panic, and the program stops there."
  - text: "It does not build, because `\"12a\"` is not a number"
    why: "The compiler does not run `parse`. The text is only checked when the program runs."
explain: "`expect` puts its message, a colon and the error together, and the `println!` after it never runs."
````

````quiz
id: predict-let-else
question: |
  What does this program print?

  ```rust
  fn main() {
      let ages = ["31", "", "-4", "12"];
      let mut count = 0;
      for text in ages {
          let Ok(age) = text.parse::<u32>() else {
              continue;
          };
          count += 1;
          println!("{age}");
      }
      println!("{count} ages");
  }
  ```
options:
  - text: "`31`, `12`, then `2 ages`"
    correct: true
  - text: "`31`, `-4`, `12`, then `3 ages`"
    why: "A `u32` cannot be negative, so `\"-4\"` is an `Err` for it and is skipped like the empty text."
  - text: "`31`, `0`, `-4`, `12`, then `4 ages`"
    why: "`let else` never invents a value. A text that does not parse runs the `else` block, and `continue` skips the rest of that turn."
  - text: "`31`, and then a panic on the empty text"
    why: "Nothing here panics. The `else` block skips the bad texts."
explain: "Two of the four texts are whole numbers a `u32` can hold. The others reach `continue` before `count += 1`."
````

````quiz
id: predict-ok-and-is-err
question: |
  What does this program print?

  ```rust
  fn main() {
      println!("{:?}", "3".parse::<u8>().ok());
      println!("{:?}", "300".parse::<u8>().ok());
      println!("{}", "300".parse::<u8>().is_err());
  }
  ```
options:
  - text: "`Some(3)`, `None`, `true`"
    correct: true
  - text: "`Some(3)`, `Some(44)`, `false`"
    why: "300 does not fit in a `u8`, which stops at 255. `parse` gives an `Err`, never a wrapped-around number."
  - text: "`Ok(3)`, `Err(...)`, `true`"
    why: "`ok()` turns the `Result` into an `Option`: `Some` or `None`."
  - text: "`3`, `0`, `true`"
    why: "`{:?}` prints the whole `Option`, `Some(3)`, and an `Err` turns into `None`, not 0."
explain: "`ok()` gives `Some(value)` for an `Ok` and `None` for any `Err`; `is_err()` asks whether it is an `Err`."
````

```quiz
id: hidden-failure
question: "Which two ways let a bad reading pass without any sign on the screen?"
options:
  - text: "`unwrap_or(0)`"
    correct: true
    why: "The bad reading becomes a 0 that looks like real data."
  - text: "`if let Ok(degrees) = ...` with no `else`"
    correct: true
    why: "Nothing runs for an `Err`, so nothing shows."
  - text: "`expect(\"...\")`"
    why: "An `Err` makes the program panic and print your message. That is loud, not hidden."
  - text: "A `match` whose `Err` arm prints the error"
    why: "The `Err` arm runs and says what went wrong."
explain: "A quiet way is fine when quiet is right. When it is not, use `match` or `let else` and say what happened."
```

## Choosing

Ask what the program should do when this step fails, and pick the way that does exactly that:

- **Carry on without this item, and say so**: `let else` with `continue`, or `match`.
- **Use a value that really is the right answer for a missing one**: `unwrap_or`.
- **Do something different, using what the error says**: `match`, with code in the `Err` arm.
- **Stop, because going on would be wrong and the failure is a bug**: `expect` with a message that says what should have been true.
- **`unwrap`**: in a quick experiment you will throw away. In a program other people use, prefer `expect`, so that a panic says why.

## Practice

````task
id: skip-bad-readings
title: Skip the bad readings
goal: |
  `~/lab/errors-as-values/averages` averages a weather station's hourly readings, but it panics on the first one that is not a number. Make it skip every reading that is not a number, printing `skipped` and the text in quotes for each, and then the average of the good ones. It must print these three lines, with no warnings:

  ```text
  skipped "n/a"
  skipped ""
  average of 4 readings: 16
  ```
hints:
  - "Run it to see the panic, and which line it points at."
  - "`let Ok(degrees) = text.parse::<i32>() else { ... };` gives you the number, or runs the `else` block."
  - "In the `else` block, print with `{text:?}` to get the quotes, and leave the turn with `continue;` before `total` and `count` change."
folder: /home/learner/lab/errors-as-values/averages
setup: |
  @include shared/handling.sh
checks:
  - name: The program skips the two bad readings and averages the other four
    run: sy-run /home/learner/lab/errors-as-values/averages
    expect: |-
      skipped "n/a"
      skipped ""
      average of 4 readings: 16
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-as-values/averages
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-as-values/averages
  cat > src/main.rs <<'RS'
  fn main() {
      // hourly readings from a weather station; a broken sensor sends text that is not a number
      let readings = ["14", "15", "n/a", "17", "", "18"];
      let mut total = 0;
      let mut count = 0;

      for text in readings {
          let Ok(degrees) = text.parse::<i32>() else {
              println!("skipped {text:?}");
              continue;
          };
          total += degrees;
          count += 1;
      }

      println!("average of {count} readings: {}", total / count);
  }
  RS
  cargo run
````

````task
id: timer-default
title: A default that is the right answer
goal: |
  `~/lab/errors-as-values/timer` prints how long each step of a recipe takes. The recipe card says that a step whose minutes are missing or are not a number takes the usual 5 minutes, but the program panics on the first such step. Make it use 5 for those steps, so that it prints these four lines, with no warnings:

  ```text
  boil the water: 8 minutes
  cook the pasta: 11 minutes
  make the sauce: 5 minutes
  stir in the cheese: 5 minutes
  ```
hints:
  - "Here a default is not hiding a mistake: the card says what a missing number means."
  - "`unwrap_or(5)` gives the number from an `Ok`, or 5 from an `Err`."
folder: /home/learner/lab/errors-as-values/timer
setup: |
  @include shared/handling.sh
checks:
  - name: The program prints every step, with 5 minutes where the card has no number
    run: sy-run /home/learner/lab/errors-as-values/timer
    expect: |-
      boil the water: 8 minutes
      cook the pasta: 11 minutes
      make the sauce: 5 minutes
      stir in the cheese: 5 minutes
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-as-values/timer
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-as-values/timer
  cat > src/main.rs <<'RS'
  fn main() {
      // each step of a recipe and its minutes, as written on the card; a step whose minutes are
      // missing or are not a number takes the usual 5 minutes
      let steps = [
          ("boil the water", "8"),
          ("cook the pasta", "11"),
          ("make the sauce", ""),
          ("stir in the cheese", "a few"),
      ];

      for (step, minutes) in steps {
          let minutes = minutes.parse::<u32>().unwrap_or(5);
          println!("{step}: {minutes} minutes");
      }
  }
  RS
  cargo run
````

```mistakes
- **An `else` block that does not leave.** A `let Ok(degrees) = ... else { println!("skipping"); };` with no `continue`, `break` or `return` is ``error[E0308]: `else` clause of `let...else` does not diverge``. **Diverge** means "never reach the code after it": after the `else` block there would be no `degrees` to use, so the block must leave.
- **A default of the wrong type.** `text.parse::<i32>().unwrap_or("0")` is `error[E0308]: mismatched types`, "expected `i32`, found `&str`". The default must be the same type as the value in the `Ok`: write `unwrap_or(0)`.
- **`unwrap` on data from outside the program.** Text from a sensor or a person will one day not be a number. `unwrap` then stops the whole program with ``called `Result::unwrap()` on an `Err` value``, for a problem that skipping one item would have handled.
- **Skipping everything.** When every reading is bad, `count` stays 0 and `total / count` panics with `attempt to divide by zero`. Check `count` before you divide by it.
```

## Words from this lesson

- **`let else`**: take the value out of an `Ok`, or run an `else` block that must leave.
- **`if let`**: run a block only when a `Result` is `Ok`, and do nothing when it is `Err`.
- **`is_ok()` / `is_err()`**: ask whether a `Result` is an `Ok` or an `Err`, as `true` or `false`.
- **`ok()`**: turn a `Result` into an `Option`, throwing the error away.
- **`unwrap_or`**: the value in an `Ok`, or a default you give when it is an `Err`.
- **default**: a value used in place of a missing one.
- **`unwrap`**: the value in an `Ok`, or a panic with a general message.
- **`expect`**: the value in an `Ok`, or a panic with your message in front of the error.
- **diverge**: leave, with `continue`, `break`, `return` or a panic, so that the code after is never reached.
