---
id: result
title: Success or failure with Result
summary: "Some steps can fail: text that should be a number is not one, an account has too little money. Rust's answer is `Result`, a value that is either `Ok` with what you asked for or `Err` with what went wrong. This lesson reads `Result`s, handles both outcomes with `match`, and writes a function that returns one."
minutes: 35
objectives:
  - Say what `Ok` and `Err` hold, and read a function's `Result` type
  - Handle both outcomes of a `Result` with `match`
  - Write a function that returns `Ok` or `Err`
  - Read the errors and the warning the compiler gives when a `Result` is used as if it were the value
sources:
  - title: The Rust Programming Language, Recoverable Errors with Result
    url: https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html
  - title: The standard library, Result
    url: https://doc.rust-lang.org/std/result/enum.Result.html
  - title: The standard library, ParseIntError
    url: https://doc.rust-lang.org/std/num/struct.ParseIntError.html
  - title: The rustc error index, E0308
    url: https://doc.rust-lang.org/error_codes/E0308.html
resources:
  - title: Rust by Example, Result
    url: https://doc.rust-lang.org/rust-by-example/error/result.html
    kind: guide
    note: A short runnable example of a function that returns a `Result` and a `main` that matches on it.
  - title: The standard library, std::result
    url: https://doc.rust-lang.org/std/result/index.html
    kind: reference
    note: The overview page for `Result`, with every method it has, for when you want to look one up.
---

## When a step can fail

A thermometer sends your program its readings as text: `"18"`, `"21"`, `"24"`. One morning a reading arrives as `"--"`, because the sensor lost power for a moment. Your program turns each piece of text into a number, and `"--"` is not a number. What should happen?

Every real program meets steps like this one: text that should be a number and is not, money taken from an account that has too little, a seat booked on a train that is full. This lesson is about how a program says "this step did not work, and here is why", and how the code that asked can then decide what to do.

## Two ways to fail

In [[errors-and-debugging]] you met the first way: a **panic**, where the program stops at once and prints a message. A panic is right when the program itself is broken. It is the wrong answer for a sensor that skipped one reading: the other readings are fine, and the program should carry on with them.

The second way is to give back an answer that is either the value you wanted or a description of what went wrong. The code that asked looks at the answer and chooses what to do next: skip the reading, show a message, try again.

Many other languages have a third way, called **throwing an exception**: the function stops, and the error jumps out of it to whatever code is waiting to catch it, even though nothing in the function's first line warns you it can happen. Rust has no exceptions. A Rust function that can fail returns its failure as a value, and you can see that it might fail by reading its type. This is what the module's title, **errors as values**, means.

## A value that is one of two kinds

In [[enums-and-options]] you used `Option`, a value that is either `Some` with something inside or `None`. Rust has a second enum like it, called `Result`, and you have met it already: in [[text]], `parse` gave one back and you handled it with a `match`. A **`Result`** is either:

- **`Ok`** with the value you asked for inside, or
- **`Err`** with an **error** inside: a value that says what went wrong.

Turning the text `"42"` into a whole number works, and turning `"forty-two"` into one does not. Their two results look like this:

```text
  "42".parse::<i32>()               "forty-two".parse::<i32>()

  +----------------+                +------------------------------+
  | Ok             |                | Err                          |
  |   +------+     |                |   +----------------------+   |
  |   |  42  |     |                |   | ParseIntError        |   |
  |   +------+     |                |   | kind: InvalidDigit   |   |
  |   the number   |                |   +----------------------+   |
  +----------------+                |   why it did not work        |
                                    +------------------------------+
```

The difference from `Option` is the `Err` side. `None` only says "nothing here". `Err` says *why* there is nothing, so the program can tell the person what to fix.

## Your first Result

The programs in this lesson live in one project, `~/lab/errors-as-values/results`. Make it once:

```sh runnable
mkdir -p ~/lab/errors-as-values && cd ~/lab/errors-as-values && cargo new results && cd results
```

To try an example, open `src/main.rs` in the editor, replace what is in it with the example, save the file and run `cargo run` in the terminal. Here is the first one:

```rust
fn main() {
    let good = "42".parse::<i32>();
    let bad = "forty-two".parse::<i32>();

    println!("{:?}", good);
    println!("{:?}", bad);
}
```

```console
$ cargo run
   Compiling results v0.1.0 (/home/learner/lab/errors-as-values/results)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/results`
Ok(42)
Err(ParseIntError { kind: InvalidDigit })
```

- `"42".parse::<i32>()` asks Rust to turn the text `"42"` into an `i32`, as in [[text]]. The `::<i32>` part says which type to make.
- `parse` does not give back an `i32`. It gives back a `Result`: `Ok(42)` when the text is a number, and an `Err` when it is not.
- `{:?}`, the debug format from [[values-and-types]], prints the whole `Result`, the `Ok` or `Err` around the value included.
- **`ParseIntError`** is the standard library's error for text that is not a whole number. It is a struct, and its `kind` field says what was wrong: `InvalidDigit` means a character in the text is not a digit. Other kinds are `Empty`, for the empty text `""`, and `PosOverflow`, for a number too large for the type.

### Reading a Result's type

Every `Result` has two types in it, written in angle brackets after the name: first the type inside `Ok`, then the type inside `Err`. The type of `"42".parse::<i32>()` is:

```text
Result<i32, ParseIntError>
       ^^^  ^^^^^^^^^^^^^
       |    the error you get when it fails
       the value you get when it works
```

Read it as "an `i32`, or a `ParseIntError` saying why not". Parsing a decimal is the same shape with other types: `"21.5".parse::<f64>()` has the type `Result<f64, ParseFloatError>`.

## Handling both outcomes

To **handle** a `Result` is to look at which kind it is and do the right thing for each. The tool is `match`, the same `match` you used on `Option`:

```rust
fn main() {
    let readings = ["21", "19", "hot", "23"];

    for text in readings {
        match text.parse::<i32>() {
            Ok(degrees) => println!("{text}: {degrees} degrees"),
            Err(error) => println!("{text}: not a reading ({error})"),
        }
    }
}
```

```console
$ cargo run
   Compiling results v0.1.0 (/home/learner/lab/errors-as-values/results)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/results`
21: 21 degrees
19: 19 degrees
hot: not a reading (invalid digit found in string)
23: 23 degrees
```

- `match text.parse::<i32>()` looks at the `Result` that `parse` gives back.
- The arm `Ok(degrees) =>` runs when it is an `Ok`. The pattern takes the number out of the `Ok` and names it `degrees`, so the arm can use it as a plain `i32`.
- The arm `Err(error) =>` runs when it is an `Err`, and names the error inside `error`.
- `{error}` prints the error for people: `invalid digit found in string`. `{:?}` would print it for programmers, as `ParseIntError { kind: InvalidDigit }`.
- The loop carries on after `"hot"`. One bad reading did not stop the others.

Inside the `Ok` arm, and only there, you have a real number. The rest of the program never has to wonder whether `degrees` is valid: the `match` already checked.

````quiz
id: predict-two-parses
question: |
  What does this program print?

  ```rust
  fn main() {
      let a = "7".parse::<i32>();
      let b = "seven".parse::<i32>();
      println!("{:?} {:?}", a, b);
  }
  ```
options:
  - text: "`Ok(7) Err(ParseIntError { kind: InvalidDigit })`"
    correct: true
  - text: "`7 0`"
    why: "`parse` never turns a failure into 0. It gives back an `Err`, and `{:?}` prints the `Ok` and the `Err` around the values."
  - text: "`Ok(7)`, and then the program stops with a panic"
    why: "`parse` does not panic. A text that is not a number gives an `Err` value, which the program prints like any other value."
  - text: "`Ok(7) Err(\"seven\")`"
    why: "An `Err` from `parse` holds a `ParseIntError`, which says what kind of mistake the text has, not the text itself."
explain: "Both lines run. `\"seven\"` gives an `Err` holding a `ParseIntError` whose kind is `InvalidDigit`."
````

## Writing a function that can fail

Your own functions can return a `Result` too. Here is one for a bank account: it takes money out when there is enough, and says why not when there is not.

```rust
fn withdraw(balance: u32, amount: u32) -> Result<u32, String> {
    if amount > balance {
        Err(format!("cannot take {amount} from a balance of {balance}"))
    } else {
        Ok(balance - amount)
    }
}

fn main() {
    println!("{:?}", withdraw(100, 30));
    println!("{:?}", withdraw(100, 130));

    match withdraw(100, 130) {
        Ok(left) => println!("done, {left} left"),
        Err(message) => println!("refused: {message}"),
    }
}
```

```console
$ cargo run
   Compiling results v0.1.0 (/home/learner/lab/errors-as-values/results)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/results`
Ok(70)
Err("cannot take 130 from a balance of 100")
refused: cannot take 130 from a balance of 100
```

- `-> Result<u32, String>` is the promise in the function's first line: it gives back either a `u32`, the new balance, or a `String` that says why it could not.
- `Err(format!(...))` builds the error: a `String` made with `format!`, wrapped in `Err`.
- `Ok(balance - amount)` wraps the new balance in `Ok`. Writing `balance - amount` alone would not build, because the function promised a `Result`, not a `u32`.
- `main` prints the two results with `{:?}`, then handles one with `match`. The `{:?}` line shows the error `String` in quotes, `"cannot take 130 ..."`; `{message}` prints the same text without them.

Why not panic when the balance is too low? Because the function cannot know what the right reaction is. A cash machine shows a message, a shop asks for another card, a savings app offers a smaller amount. With a `Result`, `withdraw` reports and the **caller**, the code that called it, decides.

````quiz
id: predict-check-age
question: |
  What does this program print?

  ```rust
  fn check_age(age: u32) -> Result<u32, String> {
      if age > 130 {
          Err(format!("{age} is not an age"))
      } else {
          Ok(age)
      }
  }

  fn main() {
      match check_age(200) {
          Ok(age) => println!("age {age}"),
          Err(message) => println!("error: {message}"),
      }
      match check_age(30) {
          Ok(age) => println!("age {age}"),
          Err(message) => println!("error: {message}"),
      }
  }
  ```
options:
  - text: "`error: 200 is not an age`, then `age 30`"
    correct: true
  - text: "`age 200`, then `age 30`"
    why: "200 is more than 130, so `check_age` gives back the `Err`, and the `Err` arm runs."
  - text: "`error: 200 is not an age`, and nothing more"
    why: "An `Err` is only a value. The first `match` handles it, and the program goes on to the second."
  - text: "`Err(\"200 is not an age\")`, then `Ok(30)`"
    why: "The program prints with `{message}` and `{age}` inside the arms, not the whole `Result` with `{:?}`."
explain: "Each `match` runs one arm: the `Err` arm for 200, the `Ok` arm for 30."
````

````quiz
id: predict-empty-text
question: |
  What does this program print?

  ```rust
  fn main() {
      match "".parse::<u32>() {
          Ok(number) => println!("{number}"),
          Err(error) => println!("{error}"),
      }
  }
  ```
options:
  - text: "`cannot parse integer from empty string`"
    correct: true
  - text: "`0`"
    why: "Empty text is not the number 0. `parse` gives back an `Err` whose kind is `Empty`."
  - text: "`ParseIntError { kind: Empty }`"
    why: "That is what `{:?}` prints. `{error}` prints the message meant for people."
  - text: Nothing, since the text is empty
    why: "The `Err` arm runs and prints the error's message."
explain: "`{}` on a `ParseIntError` prints a sentence for people; `{:?}` prints the struct for programmers."
````

## The compiler keeps the two apart

A `Result` is not the value inside it, and Rust will not let you pretend it is. Try to put the result of `parse` straight into an `i32`:

```rust
fn main() {
    let degrees: i32 = "21".parse::<i32>();
    println!("{degrees}");
}
```

```console
$ cargo build
   Compiling results v0.1.0 (/home/learner/lab/errors-as-values/results)
error[E0308]: mismatched types
 --> src/main.rs:2:24
  |
2 |     let degrees: i32 = "21".parse::<i32>();
  |                  ---   ^^^^^^^^^^^^^^^^^^^ expected `i32`, found `Result<i32, ParseIntError>`
  |                  |
  |                  expected due to this
  |
  = note: expected type `i32`
             found enum `Result<i32, ParseIntError>`
help: consider using `Result::expect` to unwrap the `Result<i32, ParseIntError>` value, panicking if the value is a `Result::Err`
  |
2 |     let degrees: i32 = "21".parse::<i32>().expect("REASON");
  |                                           +++++++++++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `results` (bin "results") due to 1 previous error
```

Read it the way [[errors-and-debugging]] taught: error E0308, "mismatched types", on line 2. You said `i32`, and the right side is a `Result<i32, ParseIntError>`. Even though `"21"` is clearly a number, the compiler only looks at types, and `parse` can fail. The help offers `expect`, which you meet in the next lesson; it turns a failure into a panic, so it is not always what you want. A `match` is always a fix.

Rust also warns when you call a function that returns a `Result` and then ignore it. Here `main` takes money out and never looks at the answer:

```rust
fn withdraw(balance: u32, amount: u32) -> Result<u32, String> {
    if amount > balance {
        Err(format!("cannot take {amount} from a balance of {balance}"))
    } else {
        Ok(balance - amount)
    }
}

fn main() {
    withdraw(100, 130);
    println!("the money is on its way");
}
```

```console
$ cargo run
   Compiling results v0.1.0 (/home/learner/lab/errors-as-values/results)
warning: unused `Result` that must be used
  --> src/main.rs:10:5
   |
10 |     withdraw(100, 130);
   |     ^^^^^^^^^^^^^^^^^^
   |
   = note: this `Result` may be an `Err` variant, which should be handled
   = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
   |
10 |     let _ = withdraw(100, 130);
   |     +++++++

warning: `results` (bin "results") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/results`
the money is on its way
```

The program runs and tells a lie: the withdrawal failed, and it says the money is on its way. The warning, "unused `Result` that must be used", is the compiler pointing at exactly that line. A `Result` is marked **must use**: dropping one without looking is almost always a bug. The help's `let _ =` throws it away on purpose, which is rarely what you mean; handle it instead.

```quiz
id: result-type
question: "A function's first line is `fn book(free: u32, wanted: u32) -> Result<u32, String>`. What does a call give back?"
options:
  - text: "Either `Ok` with a `u32`, or `Err` with a `String`"
    correct: true
  - text: "A `u32` and a `String`, both at once"
    why: "A `Result` is one of two kinds, like an enum: `Ok` or `Err`, never both."
  - text: "A `u32`, or a panic with the `String` as its message"
    why: "A function that returns `Result` reports failure as an `Err` value. Nothing panics."
explain: "The first type in the angle brackets is what `Ok` holds, the second what `Err` holds."
```

```quiz
id: ignored-result
question: "`main` calls `withdraw(100, 130);` on a line of its own and never looks at what comes back. What happens?"
options:
  - text: The program builds with a warning, "unused `Result` that must be used", and the failure goes unnoticed
    correct: true
  - text: The program does not build
    why: It is a warning, not an error, so the program builds and runs. That is why the warning matters.
  - text: The program panics, because the withdrawal fails
    why: "`withdraw` gives back an `Err` value and nothing looks at it. No panic happens."
explain: "Fix the warning by handling the `Result`, for example with a `match`."
```

## Practice

Press **Prepare the sandbox for this task** on a task to make its project in `~/lab/errors-as-values`, then **Open in the editor** to work on it. Preparing again keeps your changes.

```task
id: fix-readings
title: A reading that is not a number
goal: |
  `~/lab/errors-as-values/thermometer` should print each reading of a thermometer, but it does not build. Make it build and print `18 degrees`, `21 degrees`, `-- is not a reading` and `24 degrees`, one per line, with no warnings.
hints:
  - "Build it and read the error: what type does the line ask for, and what type does `parse` give back?"
  - "Use `match` on `text.parse::<i32>()`, with one arm for `Ok(degrees)` and one for `Err(_)`. `_` means you do not need the error itself."
  - "The `Err` arm prints `{text} is not a reading`."
folder: /home/learner/lab/errors-as-values/thermometer
setup: |
  @include shared/result.sh
checks:
  - name: The program prints the three readings and the one that is not a reading
    run: sy-run /home/learner/lab/errors-as-values/thermometer
    expect: |-
      18 degrees
      21 degrees
      -- is not a reading
      24 degrees
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-as-values/thermometer
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-as-values/thermometer
  cat > src/main.rs <<'RS'
  fn main() {
      // the thermometer's readings, as text; one did not arrive right
      let readings = ["18", "21", "--", "24"];

      for text in readings {
          match text.parse::<i32>() {
              Ok(degrees) => println!("{degrees} degrees"),
              Err(_) => println!("{text} is not a reading"),
          }
      }
  }
  RS
  cargo run
```

````task
id: handle-the-booking
title: Handle both outcomes
goal: |
  `~/lab/errors-as-values/booking` books seats on a train with a function `book` that returns a `Result`. `main` calls it twice and ignores what comes back, so it says `booked` even when the train is full. Leave `book` as it is and change `main` so that it handles both outcomes. It must print exactly these two lines, with no warnings:

  ```text
  booked 2, 3 seats left
  not booked: only 5 seats are left
  ```
hints:
  - "Build it first: the two warnings point at the two lines that ignore a `Result`."
  - "`match book(free, 2) { Ok(left) => ..., Err(message) => ... }` gives you the seats left in `left`, and the reason in `message`."
  - "The second booking asks for 8 seats. Its message comes from `book`: print `not booked: {message}`."
folder: /home/learner/lab/errors-as-values/booking
setup: |
  @include shared/result.sh
checks:
  - name: The program reports the booking that worked and the one that did not
    run: sy-run /home/learner/lab/errors-as-values/booking
    expect: |-
      booked 2, 3 seats left
      not booked: only 5 seats are left
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-as-values/booking
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-as-values/booking
  cat > src/main.rs <<'RS'
  // books `wanted` seats on a train that has `free` seats left, and gives back how many stay free
  fn book(free: u32, wanted: u32) -> Result<u32, String> {
      if wanted > free {
          return Err(format!("only {free} seats are left"));
      }
      Ok(free - wanted)
  }

  fn main() {
      let free = 5;

      for wanted in [2, 8] {
          match book(free, wanted) {
              Ok(left) => println!("booked {wanted}, {left} seats left"),
              Err(message) => println!("not booked: {message}"),
          }
      }
  }
  RS
  cargo run
````

```task
id: write-grade
title: A function that can fail
goal: |
  `~/lab/errors-as-values/grades` is a **library**: a project with functions for other code to call, and no `main`, in `src/lib.rs`. Its function `grade` should turn an exam score into a letter grade: 90 and up is `'A'`, 80 to 89 is `'B'`, 70 to 79 is `'C'`, 60 to 69 is `'D'` and below 60 is `'F'`. A score above 100 is a mistake: then `grade` gives back an `Err` with a `String` that says what is wrong.

  Replace the `todo!` with the function's body. The checks call `grade` with many scores; `cargo build` in the folder tells you whether it builds.
hints:
  - "`todo!` is a placeholder: it builds, and panics if it ever runs. Delete the whole line."
  - "A `match score` with ranges, as in [[decisions]]: `90..=100 => Ok('A'),` and so on."
  - "The last arm, `_ =>`, catches every score above 100: `_ => Err(format!(\"a score is 0 to 100, not {score}\")),`."
  - "`pub` before `fn` lets code outside the library call the function. Keep it."
folder: /home/learner/lab/errors-as-values/grades
setup: |
  @include shared/result.sh
checks:
  - name: Scores from 90 to 100 are an A, and 80 to 89 a B
    run: |
      sy-test /home/learner/lab/errors-as-values/grades <<'RS'
      use grades::grade;
      #[test]
      fn top() { assert_eq!(grade(100), Ok('A')); assert_eq!(grade(95), Ok('A')); assert_eq!(grade(90), Ok('A')); assert_eq!(grade(89), Ok('B')); assert_eq!(grade(80), Ok('B')); }
      RS
    expect: ok
  - name: Lower scores are a C, a D or an F
    run: |
      sy-test /home/learner/lab/errors-as-values/grades <<'RS'
      use grades::grade;
      #[test]
      fn lower() { assert_eq!(grade(79), Ok('C')); assert_eq!(grade(70), Ok('C')); assert_eq!(grade(69), Ok('D')); assert_eq!(grade(60), Ok('D')); assert_eq!(grade(59), Ok('F')); assert_eq!(grade(0), Ok('F')); }
      RS
    expect: ok
  - name: A score above 100 is an Err
    run: |
      sy-test /home/learner/lab/errors-as-values/grades <<'RS'
      use grades::grade;
      #[test]
      fn too_high() { assert!(grade(101).is_err()); assert!(grade(250).is_err()); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/errors-as-values/grades
  cat > src/lib.rs <<'RS'
  // the letter grade for an exam score from 0 to 100:
  // 90 and up is 'A', 80 to 89 is 'B', 70 to 79 is 'C', 60 to 69 is 'D', and below 60 is 'F'.
  // A score above 100 is a mistake, and gives an error that says so.
  pub fn grade(score: u32) -> Result<char, String> {
      match score {
          90..=100 => Ok('A'),
          80..=89 => Ok('B'),
          70..=79 => Ok('C'),
          60..=69 => Ok('D'),
          0..=59 => Ok('F'),
          _ => Err(format!("a score is 0 to 100, not {score}")),
      }
  }
  RS
  cargo build
```

```mistakes
- **Using the `Result` as if it were the value.** `let degrees: i32 = text.parse::<i32>();` is `error[E0308]: mismatched types`, "expected `i32`, found `Result<i32, ParseIntError>`". Take the value out with a `match` first.
- **Forgetting `Ok` around the answer.** In a function that returns `Result<u32, String>`, a last line of `balance - amount` is `error[E0308]: mismatched types`, "expected `Result<u32, String>`, found `u32`", with the help "try wrapping the expression in `Ok`". Write `Ok(balance - amount)`.
- **Handling only the `Ok`.** A `match` with only an `Ok(degrees) =>` arm is ``error[E0004]: non-exhaustive patterns: `Err(_)` not covered``. As with every enum, `match` must cover every kind, and the help even writes the missing arm for you.
- **Calling a function that returns `Result` and ignoring it.** `withdraw(100, 130);` builds with ``warning: unused `Result` that must be used``, and the failure goes unnoticed. Handle the `Result` instead of throwing it away.
```

## Words from this lesson

- **`Result`**: an enum whose value is either `Ok` with a value or `Err` with an error.
- **`Ok`**: the kind of `Result` that means it worked, holding the value you asked for.
- **`Err`**: the kind of `Result` that means it failed, holding an error that says why.
- **error**: a value that describes what went wrong, such as a `String` or a `ParseIntError`.
- **errors as values**: Rust's way of failing, by returning the failure instead of jumping out of the function.
- **exception**: how many other languages fail: the function stops and the error jumps to code that catches it.
- **`ParseIntError`**: the error `parse` gives back when text is not a whole number of the type you asked for.
- **handle**: look at a `Result` and do the right thing for `Ok` and for `Err`.
- **caller**: the code that called a function, and gets its answer back.
- **must use**: a mark on `Result` that makes the compiler warn when one is ignored.
- **library**: a project of functions for other code to call, with a `src/lib.rs` and no `main`.
