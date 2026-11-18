---
id: option-instead-of-null
title: Option instead of null
summary: "Many answers might be \"nothing\": a book that is not in the catalog, the highest reading of an empty list. Rust has no null value; it says \"maybe\" with Option, an enum that is either Some with a value inside or None, and the compiler makes you handle both."
minutes: 35
objectives:
  - Explain what null is in other languages and why Rust uses `Option` instead
  - Write a function that returns `Option`, giving `Some(value)` or `None`
  - Handle both cases with `match`, and use `unwrap_or`, `is_some` and `is_none` where they fit
sources:
  - title: The Rust Programming Language, The Option Enum and Its Advantages Over Null Values
    url: https://doc.rust-lang.org/book/ch06-01-defining-an-enum.html#the-option-enum-and-its-advantages-over-null-values
  - title: Module std::option
    url: https://doc.rust-lang.org/std/option/index.html
  - title: Enum std::option::Option
    url: https://doc.rust-lang.org/std/option/enum.Option.html
resources:
  - title: Rust by Example, Option
    url: https://doc.rust-lang.org/rust-by-example/std/option.html
    kind: guide
    note: "A division that returns `None` for a zero divisor, handled with `match`."
  - title: Rustlings, options exercises
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/12_options
    kind: lab
    note: Small programs to fix that return and handle `Option` values.
---

## When the answer might be "nothing"

A library's catalog program is asked for a book. If the book is on the shelf, the answer is where. If it is
not, there is no position to give. A thermometer program is asked for the day's highest reading, but the
sensor sent no readings today: there is no highest.

Answers like these are everywhere: the first item of a list that may be empty, the price of something a shop
may not sell, a phone number someone may not have given. A program needs a way to say "there is no value"
that nobody can forget to check.

## The idea: maybe a value

Many languages answer "nothing" with a special value called **null**, which any variable may hold in place of
a real value. A program that forgets to check for null and uses it anyway crashes, or does something worse. Tony
Hoare, who invented null, later called it a "billion-dollar mistake", for the cost of the bugs it has caused.
Other programs use a pretend value instead: JavaScript's `indexOf` answers -1 for "not found", which is a real
number that can slip into arithmetic.

Rust has no null. A value of type `u32` is always a real `u32`. When an answer might be missing, the type says
so: it is an **`Option`**, an enum with two variants:

```text
  Option<usize>         a position that might not exist

    Some(2)     [ Some | 2 ]      there is a value, and here it is
    None        [ None ]          there is no value
```

- **`Some`** is a tuple variant that carries the value.
- **`None`** is a unit variant that carries nothing.

`Option` is defined in Rust's **standard library**, the code that comes with every Rust installation. Here is
its definition, from the sandbox's copy of that library, with the lines for the compiler's own tools taken out:

```rust
pub enum Option<T> {
    /// No value.
    None,
    /// Some value of type `T`.
    Some(T),
}
```

Lines that start with `///` are doc comments, as in [[functions]], and `pub` lets code outside the library use
the type, which [[organizing-code]] covers. `<T>` is a **type parameter**: a stand-in for any type, chosen where
the `Option` is used. `Option<usize>` is "maybe a `usize`", whose `Some` holds a `usize`; `Option<f64>` is
"maybe an `f64`". One definition serves every type. You will write your own types and functions with a type
parameter in [[functions-as-values]].

You have met `Option` already: popping from a vector in [[lists]] gave `Some(item)`, or `None` when the vector
was empty. `Option`, `Some` and `None` are so common that every Rust program can use them by name, with no
`Option::` in front. The names every program gets for free like this make up the **prelude**.

## A function that might not find anything

```rust
fn find_book(shelf: &[&str], wanted: &str) -> Option<usize> {
    for position in 0..shelf.len() {
        if shelf[position] == wanted {
            return Some(position);
        }
    }
    None
}

fn main() {
    let shelf = ["Matilda", "Dune", "Emma", "Ulysses"];
    println!("{:?}", find_book(&shelf, "Emma"));
    println!("{:?}", find_book(&shelf, "Beloved"));
}
```

```console
$ cargo run
   Compiling catalog v0.1.0 (/home/learner/lab/enums-and-options/catalog)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/catalog`
Some(2)
None
```

- `-> Option<usize>` says what the function gives back: maybe a position. `usize` is the type of a position
  in a list, as in [[lists]]. Anyone who calls `find_book` can see from this line alone that the answer may be
  missing.
- The loop checks each position, from 0 up to the last. When the title matches, `return Some(position);`
  leaves the function at once with the position inside a `Some`.
- If the loop ends without finding it, the function reaches its last line, `None`, and that is its value.
- `{:?}` prints `Some(2)`: `"Emma"` is at position 2, counting from 0. `"Beloved"` is not there, so `None`.

### An Option is not the value inside it

An `Option<usize>` is not a `usize`, and Rust will not treat it as one. Try to add 1 to the answer to number
the books from 1:

```rust
let position = find_book(&shelf, "Emma");
println!("Emma is book number {}", position + 1);
```

```console
$ cargo build
   Compiling catalog v0.1.0 (/home/learner/lab/enums-and-options/catalog)
error[E0369]: cannot add `{integer}` to `Option<usize>`
   --> src/main.rs:13:49
    |
 13 |     println!("Emma is book number {}", position + 1);
    |                                        -------- ^ - {integer}
    |                                        |
    |                                        Option<usize>
    |
note: `Option<usize>` does not implement `Add<{integer}>`
   --> /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/option.rs:598:1
    |
598 | pub enum Option<T> {
    | ^^^^^^^^^^^^^^^^^^ `Option<usize>` is defined in another crate

For more information about this error, try `rustc --explain E0369`.
error: could not compile `catalog` (bin "catalog") due to 1 previous error
```

E0369 says `+` does not work between an `Option<usize>` and a whole number. `Add` is the name Rust gives to
the ability to use `+`, and the note points into the standard library's `option.rs`, where `Option` is
defined; a **crate** is a package of Rust code, here the standard library. The compiler is asking the
question null lets you skip: what should happen when there is no book? This is the whole point of `Option`.
The check cannot be forgotten, because the program does not build without it.

## Handling both cases with match

`Option` is an enum, so `match` takes it apart like any other, and the `Some` arm names the value inside:

```rust
fn main() {
    let shelf = ["Matilda", "Dune", "Emma", "Ulysses"];
    for wanted in ["Emma", "Beloved"] {
        match find_book(&shelf, wanted) {
            Some(position) => println!("{} is book number {}", wanted, position + 1),
            None => println!("{} is not on the shelf", wanted),
        }
    }
}
```

```console
$ cargo run
   Compiling catalog v0.1.0 (/home/learner/lab/enums-and-options/catalog)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/catalog`
Emma is book number 3
Beloved is not on the shelf
```

Inside the `Some(position)` arm, `position` is a plain `usize`, and `position + 1` works. The `None` arm says
what to do when there is nothing. Leave the `None` arm out and the build stops with the error from the last
lesson, ``error[E0004]: non-exhaustive patterns: `None` not covered``.

## Options all over the standard library

Many methods in the standard library answer with an `Option` whenever an answer might not exist:

```rust
fn main() {
    let mut queue = vec!["Ana", "Ben", "Chen"];
    println!("{:?}", queue.get(1));
    println!("{:?}", queue.get(7));
    println!("{:?}", queue.first());
    println!("{:?}", queue.pop());
    println!("{:?}", queue);
    let title = "Dune";
    println!("{:?}", title.find('n'));
    println!("{:?}", title.find('z'));
}
```

```console
$ cargo run
   Compiling stdlib v0.1.0 (/home/learner/lab/enums-and-options/stdlib)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/stdlib`
Some("Ben")
None
Some("Ana")
Some("Chen")
["Ana", "Ben"]
Some(2)
None
```

- `get(1)` is the item at position 1, if there is one: `Some("Ben")`. `get(7)` is `None`, where `queue[7]`
  would have stopped the program with a panic, as in [[lists]].
- `first()` is the first item, or `None` for an empty list.
- `pop()` takes the last item off: `Some("Chen")`, and the vector is left with two.
- `find('n')` is the position of the first `'n'` in the text, `Some(2)`; there is no `'z'`, so `None`.

## Writing your own: the highest reading

A list of temperatures has a highest reading, unless it is empty. Returning `Option<f64>` says exactly that:

```rust
fn highest(readings: &[f64]) -> Option<f64> {
    if readings.is_empty() {
        return None;
    }
    let mut best = readings[0];
    for position in 1..readings.len() {
        if readings[position] > best {
            best = readings[position];
        }
    }
    Some(best)
}

fn main() {
    let monday = vec![3.5, 7.0, 6.5];
    let tuesday: Vec<f64> = Vec::new();
    match highest(&monday) {
        Some(degrees) => println!("Monday: highest {} degrees", degrees),
        None => println!("Monday: no readings"),
    }
    match highest(&tuesday) {
        Some(degrees) => println!("Tuesday: highest {} degrees", degrees),
        None => println!("Tuesday: no readings"),
    }
}
```

```console
$ cargo run
   Compiling thermometer v0.1.0 (/home/learner/lab/enums-and-options/thermometer)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/thermometer`
Monday: highest 7 degrees
Tuesday: no readings
```

`is_empty()` is `true` for a list with no items, and then there is nothing to compare, so the function
answers `None` straight away. Otherwise it starts from the first reading and keeps the larger one as it walks
the rest, then wraps the result in `Some`. (`{}` prints the `f64` 7.0 as `7`.)

Why not return 0.0 for an empty list? Because 0.0 is a real temperature. A program that printed "highest 0
degrees" for a broken sensor would be lying, and nothing would tell you.

## Shortcuts for common cases

A full `match` is not always needed. Three methods of `Option` cover common cases:

```rust
fn main() {
    let shelf = ["Matilda", "Dune", "Emma", "Ulysses"];
    println!("{}", find_book(&shelf, "Dune").is_some());
    println!("{}", find_book(&shelf, "Beloved").is_none());

    let nickname: Option<&str> = None;
    println!("Hello, {}!", nickname.unwrap_or("reader"));
    let nickname = Some("Sam");
    println!("Hello, {}!", nickname.unwrap_or("reader"));
}
```

```console
$ cargo run
   Compiling catalog v0.1.0 (/home/learner/lab/enums-and-options/catalog)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/catalog`
true
true
Hello, reader!
Hello, Sam!
```

- `is_some()` is `true` when there is a value, and `is_none()` when there is not. Use them when you only need
  yes or no: "do we have this book?"
- `unwrap_or("reader")` gives the value inside a `Some`, or the **default** you give it, a value to use
  instead, for `None`. Choose a default that cannot be mistaken for a real answer.
- `let nickname: Option<&str> = None;` writes the type out, because `None` alone does not say what kind of
  value is missing. Here Rust could work it out from the `unwrap_or("reader")` below, but when nothing in the
  code says what the `Some` would hold, it stops with ``error[E0282]: type annotations needed for `Option<_>` ``.

There is also `unwrap()`, which gives the value inside a `Some` and **panics**, stopping the program as in
[[errors-and-debugging]], on a `None`:

```rust
fn main() {
    let shelf = ["Matilda", "Dune", "Emma", "Ulysses"];
    let position = find_book(&shelf, "Emma").unwrap();
    println!("Emma is book number {}", position + 1);
    let position = find_book(&shelf, "Beloved").unwrap();
    println!("Beloved is book number {}", position + 1);
}
```

```console
$ cargo run
   Compiling catalog v0.1.0 (/home/learner/lab/enums-and-options/catalog)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/catalog`
Emma is book number 3

thread 'main' (59663) panicked at src/main.rs:14:49:
called `Option::unwrap()` on a `None` value
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The first `unwrap` gets the 2 out of `Some(2)`. The second meets `None` and stops the program, so the last
line never prints. (The number after `main` changes from run to run.) `unwrap` throws away the protection
`Option` gives you, so it belongs only where `None` truly cannot happen. [[errors-as-values]] weighs `unwrap`
against the other choices.

```note Option in your own structs
A field can be an `Option` too. A library book might have `borrower: Option<String>`: `Some` with a name while
it is on loan, `None` while it is on the shelf. The type itself tells every reader that the borrower may be
missing.
```

## Check yourself

````quiz
id: predict-get
question: |
  What does this program print?

  ```rust
  fn main() {
      let scores = vec![12, 30, 7];
      println!("{:?} {:?}", scores.get(2), scores.get(3));
  }
  ```
options:
  - text: "`Some(7) None`"
    correct: true
  - text: "`Some(30) Some(7)`"
    why: "Positions count from 0: position 2 is the third score, 7, and there is no position 3."
  - text: "`7` and then a panic"
    why: "`get` never panics. It answers `None` for a position past the end; `scores[3]` would panic."
  - text: "`Some(7) Some(0)`"
    why: "Rust never makes up a value for a missing item."
explain: "`get` answers with an `Option`: `Some` with the item when the position exists, `None` when it does not."
````

````quiz
id: predict-unwrap-or
question: |
  `find_book` is the lesson's function. What does this print?

  ```rust
  fn main() {
      let shelf = ["Matilda", "Dune", "Emma"];
      let a = find_book(&shelf, "Dune").unwrap_or(99);
      let b = find_book(&shelf, "Beloved").unwrap_or(99);
      println!("{} {}", a, b);
  }
  ```
options:
  - text: "`1 99`"
    correct: true
  - text: "`2 99`"
    why: "\"Dune\" is the second title, at position 1, since positions count from 0."
  - text: "`Some(1) None`"
    why: "`unwrap_or` takes the value out of the `Some`, or gives the default for `None`. Both are plain numbers."
  - text: "`1` and then a panic"
    why: "`unwrap_or` never panics; that is `unwrap`."
explain: "`Some(1)` gives 1, and `None` gives the default, 99."
````

````quiz
id: predict-highest-negative
question: |
  `highest` is the lesson's function. What does this print?

  ```rust
  fn main() {
      let monday = vec![-4.0, -1.5, -3.0];
      match highest(&monday) {
          Some(degrees) => println!("Monday: highest {} degrees", degrees),
          None => println!("Monday: no readings"),
      }
  }
  ```
options:
  - text: "`Monday: highest -1.5 degrees`"
    correct: true
  - text: "`Monday: highest -4 degrees`"
    why: "-4.0 is the first reading, but -1.5 is greater, so `best` is replaced."
  - text: "`Monday: highest 0 degrees`"
    why: "`best` starts from the first reading, not from 0, so it works for lists of negative numbers too."
  - text: "`Monday: no readings`"
    why: "The list has three readings, so it is not empty."
explain: "Starting from the first reading instead of from 0 is what makes `highest` right on a cold day."
````

```quiz
id: why-not-a-number
question: "Why does `find_book(&shelf, \"Emma\") + 1` not build?"
options:
  - text: "The answer is an `Option<usize>`, and the program has not said what to do when it is `None`"
    correct: true
  - text: "`find_book` cannot be used in an expression"
    why: "It can. Its answer is an `Option`, which `match`, `unwrap_or` and others take apart."
  - text: "`usize` numbers cannot be added to"
    why: "They can. The answer is not a `usize` yet; it is maybe a `usize`."
explain: "E0369. Handle the `Some` and the `None` first, then do arithmetic on the number inside."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/enums-and-options`,
if they are not there: `coldest` and `phone_book`.

````task
id: coldest-reading
title: The coldest reading
goal: |
  `~/lab/enums-and-options/coldest` reports the coldest temperature of each day, but its function `coldest` is
  not written yet: its body is `todo!()`. Write it so that it returns `None` for a day with no readings and
  `Some` with the lowest reading otherwise. The program should print:

  ```text
  Monday: coldest -2.5 degrees
  Tuesday: no readings
  Wednesday: coldest 4.5 degrees
  Thursday: coldest -6 degrees
  ```

  with no warnings.
hints:
  - "Start like the lesson's `highest`: `if readings.is_empty() { return None; }`."
  - "Then keep the lowest so far: start from `readings[0]` and replace it when a reading is lower, `<` instead of `>`."
  - "End with `Some(lowest)` as the last line, with no semicolon."
folder: /home/learner/lab/enums-and-options/coldest
setup: |
  @include shared/option.sh
checks:
  - name: Each day shows its coldest reading, or no readings
    run: sy-run /home/learner/lab/enums-and-options/coldest
    expect: |-
      Monday: coldest -2.5 degrees
      Tuesday: no readings
      Wednesday: coldest 4.5 degrees
      Thursday: coldest -6 degrees
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/coldest
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/coldest
  cat > src/main.rs <<'RS'
  // the lowest reading, or None when there are no readings
  fn coldest(readings: &[f64]) -> Option<f64> {
      if readings.is_empty() {
          return None;
      }
      let mut lowest = readings[0];
      for position in 1..readings.len() {
          if readings[position] < lowest {
              lowest = readings[position];
          }
      }
      Some(lowest)
  }

  fn report(day: &str, readings: &[f64]) {
      match coldest(readings) {
          Some(degrees) => println!("{}: coldest {} degrees", day, degrees),
          None => println!("{}: no readings", day),
      }
  }

  fn main() {
      let monday = vec![3.0, -2.5, 1.0, -1.0];
      let tuesday: Vec<f64> = Vec::new();
      let wednesday = vec![4.5];
      let thursday = vec![-0.5, -6.0, -3.25];
      report("Monday", &monday);
      report("Tuesday", &tuesday);
      report("Wednesday", &wednesday);
      report("Thursday", &thursday);
  }
  RS
  cargo run
````

````task
id: phone-extensions
title: Who has an extension?
goal: |
  `~/lab/enums-and-options/phone_book` looks up office phone extensions, but it does not build: it prints the
  answer of `extension` as if it were a number, and it is an `Option<u32>`. Dara is not in the phone book.
  Change `main` so that it handles both cases and prints:

  ```text
  call Chen on extension 251
  Dara has no extension, call reception on 100
  call Ana on extension 214
  ```

  with no warnings.
hints:
  - "Build first: E0277 says an `Option<u32>` cannot be printed with `{}`."
  - "Replace the `println!` with `match number { Some(ext) => ..., None => ... }`, one `println!` in each arm."
folder: /home/learner/lab/enums-and-options/phone_book
setup: |
  @include shared/option.sh
checks:
  - name: The program prints an extension, or the reception number for Dara
    run: sy-run /home/learner/lab/enums-and-options/phone_book
    expect: |-
      call Chen on extension 251
      Dara has no extension, call reception on 100
      call Ana on extension 214
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/phone_book
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/phone_book
  cat > src/main.rs <<'RS'
  fn extension(phone_book: &[(&str, u32)], name: &str) -> Option<u32> {
      for position in 0..phone_book.len() {
          if phone_book[position].0 == name {
              return Some(phone_book[position].1);
          }
      }
      None
  }

  fn main() {
      let phone_book = [("Ana", 214), ("Ben", 230), ("Chen", 251)];
      for name in ["Chen", "Dara", "Ana"] {
          let number = extension(&phone_book, name);
          match number {
              Some(ext) => println!("call {} on extension {}", name, ext),
              None => println!("{} has no extension, call reception on 100", name),
          }
      }
  }
  RS
  cargo run
````

````mistakes
- **Using an `Option` as the value inside it.** Arithmetic fails with E0369, as in the lesson, and putting an
  `Option` where a plain value is expected fails with E0308:

  ```text
  error[E0308]: mismatched types
   --> src/main.rs:3:26
    |
  3 |     let greeting: &str = nickname;
    |                   ----   ^^^^^^^^ expected `&str`, found `Option<&str>`
    |                   |
    |                   expected due to this
  ```

  Take the value out first, with `match` or `unwrap_or`. (The compiler's help suggests `expect`, which panics
  on `None` like `unwrap`; see [[errors-as-values]].)
- **Forgetting the `None` arm.** ``error[E0004]: non-exhaustive patterns: `None` not covered``. Say what the
  program should do when there is no value.
- **Reaching for `unwrap()` to make the error go away.** It builds, and then panics with
  ``called `Option::unwrap()` on a `None` value`` the first time the value is missing. Handle `None` instead.
- **A default that looks like a real answer.** `highest(&readings).unwrap_or(0.0)` prints 0 degrees for a day
  with no readings, a temperature that never happened. Use a `match` and say "no readings".
- **Writing `Some` around a value that is never missing.** If a function always has an answer, return the
  plain value. `Option` in a type is a promise that `None` can happen, and every caller has to handle it.
````

## Words from this lesson

- **null**: in many languages, a "no value" that any variable may hold, which crashes programs that forget to check it; Rust has none.
- **`Option<T>`**: the standard library's enum for a value that may be missing, `Some(value)` or `None`.
- **`Some`**: the variant of `Option` that carries a value.
- **`None`**: the variant of `Option` that means there is no value.
- **type parameter**: a stand-in such as `T` in `Option<T>`, replaced by a real type where it is used.
- **standard library**: the code that comes with every Rust installation, where `Option` and `Vec` are defined.
- **prelude**: the names every Rust program can use without bringing them in, such as `Option`, `Some` and `None`.
- **crate**: a package of Rust code; the standard library is one.
- **`unwrap_or(default)`**: the value inside a `Some`, or `default` for `None`.
- **`is_some()`, `is_none()`**: `true` when there is a value, or when there is not.
- **`unwrap()`**: the value inside a `Some`; it panics on `None`.
- **default**: a value to use when the real one is missing.
