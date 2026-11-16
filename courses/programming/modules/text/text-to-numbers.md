---
id: text-to-numbers
title: From text to numbers and back
summary: The text "42" is two characters, not a number. `parse` reads a number out of text and answers with `Ok` and the number, or `Err` and the reason when the text is not one. Handle both with `match`, then turn numbers back into text with `to_string` and `format!`.
minutes: 30
objectives:
  - Parse whole numbers and decimals from text with `parse::<type>()`
  - Handle text that is not a number with a `match` on `Ok` and `Err`, and read the reasons `parse` gives
  - Trim text before parsing it, and pick a type whose range fits the numbers
  - Turn numbers into text with `to_string` and `format!`, and say why `"10" < "9"` is true
sources:
  - title: Primitive Type str, method parse
    url: https://doc.rust-lang.org/std/primitive.str.html#method.parse
  - title: Struct std::num::ParseIntError
    url: https://doc.rust-lang.org/std/num/struct.ParseIntError.html
  - title: The Rust Programming Language, Programming a Guessing Game
    url: https://doc.rust-lang.org/book/ch02-00-guessing-game-tutorial.html
  - title: Error code E0284
    url: https://doc.rust-lang.org/error_codes/E0284.html
resources:
  - title: Rust by Example, To and from Strings
    url: https://doc.rust-lang.org/rust-by-example/conversion/string.html
    kind: guide
    note: Numbers to text and back, with `to_string` and `parse`.
  - title: Enum std::result::Result
    url: https://doc.rust-lang.org/std/result/enum.Result.html
    kind: reference
    note: Everything a `Result` can do; the errors-as-values module teaches it in full.
---

## Numbers that arrive as text

The thermometer log from the last lesson has readings like `12.5` in it, and you want their average. But a program cannot add up text, any more than you can add the word "twelve" to the word "nine" without first reading them as numbers. Whenever numbers come from people, files or other programs, they arrive as text, and the program has to read the number out of it. Going the other way, a message such as "3 items" needs the number 3 as text.

## "42" is not 42

The text `"42"` is two characters, `'4'` and `'2'`, stored as two bytes, the numbers 0x34 and 0x32 from [[how-computers-store-data]]. The number 42 is one value of a number type, such as `i32`. **Parsing** is reading text and working out the value it describes, here going from the characters to the number:

```text
 the text "42"                          the number 42
+--------+--------+                    +------------------+
|  '4'   |  '2'   |   --- parse --->   |        42        |
|  0x34  |  0x32  |                    |  one i32 value   |
+--------+--------+                    +------------------+
```

Parsing can fail. `"4x2"`, `""` and `"forty-two"` are not whole numbers, and `"300"` is a whole number that does not fit in a `u8`. So the method that parses does not give back a plain number. It gives back a **`Result`**: a value that is one of two things.

- **`Ok`**, holding the number, when the text was a number.
- **`Err`**, holding the reason, when it was not.

```text
 "42".parse::<i32>()     --->   Ok(42)
 "4x2".parse::<i32>()    --->   Err(invalid digit found in string)
```

Many languages stop the program, or quietly hand back 0, when text is not a number. Rust gives you an answer you have to look at, so the bad case cannot be forgotten. [[errors-as-values]] shows all of `Result`; this lesson needs only a `match` on its two cases.

## parse and its two answers

Make this lesson's project:

```console runnable
$ cd ~/lab/text
$ cargo new numbers
    Creating binary (application) `numbers` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd numbers
```

Put each program below in `src/main.rs` and run it in `~/lab/text/numbers`:

```rust
fn report(text: &str) {
    match text.parse::<i32>() {
        Ok(number) => println!("{text:?} is {number}, doubled {}", number * 2),
        Err(error) => println!("{text:?} is not a whole number: {error}"),
    }
}

fn main() {
    report("42");
    report("-7");
    report("4x2");
    report("");
    report(" 42");
    report("3.5");
    report("99999999999");
}
```

```console runnable
$ cargo run
   Compiling numbers v0.1.0 (/home/learner/lab/text/numbers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/numbers`
"42" is 42, doubled 84
"-7" is -7, doubled -14
"4x2" is not a whole number: invalid digit found in string
"" is not a whole number: cannot parse integer from empty string
" 42" is not a whole number: invalid digit found in string
"3.5" is not a whole number: invalid digit found in string
"99999999999" is not a whole number: number too large to fit in target type
```

- `text.parse::<i32>()` parses `text` as an `i32`. The `::<i32>` part tells `parse` which type to make, since it can make many. Rust programmers call the `::<>` the **turbofish**.
- The `match` has one arm for each case, as in [[decisions]]. The pattern `Ok(number)` matches an `Ok` and gives the number inside it the name `number`, for that arm to use. `Err(error)` does the same with the reason.
- `{text:?}` prints the text with quotes around it, the debug printing from [[values-and-types]], so you can see the empty string and the space in `" 42"`.
- "invalid digit found in string": a character that is not a digit. The `x` in "4x2", the space in " 42" and the point in "3.5" all count, because a whole number has no point.
- "cannot parse integer from empty string": there was nothing to read.
- "number too large to fit in target type": 99999999999 is a whole number, but larger than the biggest `i32`, 2147483647.

`"-7"` works: a minus sign at the start is part of a whole number.

## Which type?

The type in the turbofish decides what counts as a number:

```rust
fn main() {
    match "300".parse::<u8>() {
        Ok(n) => println!("u8: {n}"),
        Err(error) => println!("u8: {error}"),
    }
    match "12.5".parse::<f64>() {
        Ok(x) => println!("f64: {x}"),
        Err(error) => println!("f64: {error}"),
    }
    match "12,5".parse::<f64>() {
        Ok(x) => println!("f64: {x}"),
        Err(error) => println!("f64: {error}"),
    }
}
```

```console runnable
$ cargo run
   Compiling numbers v0.1.0 (/home/learner/lab/text/numbers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/numbers`
u8: number too large to fit in target type
f64: 12.5
f64: invalid float literal
```

- A `u8` holds 0 to 255, so `"300"` is too large, the limit from [[how-computers-store-data]]. Parsing checks the range for you, so text can never overflow a number.
- `f64` reads decimals with a point.
- `"12,5"`, written with a comma as in much of Europe, is not a decimal to Rust: "invalid float literal". A **float** is Rust's word for a decimal number such as an `f64`, because the point can be anywhere ("floating point").

## Clean the text, and give a default

Text typed by a person often has a space or a newline at its end. `trim`, from the last lesson, comes first. And a `match` is an expression with a value, as in [[decisions]], so it can choose a **default**: a value to use when the one you wanted is missing or bad, here a number for text that is not one:

```rust
fn main() {
    let typed = " 17\n";

    let age = match typed.trim().parse::<u32>() {
        Ok(n) => n,
        Err(_) => 0,
    };

    println!("next year you will be {}", age + 1);
}
```

```console runnable
$ cargo run
   Compiling numbers v0.1.0 (/home/learner/lab/text/numbers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/numbers`
next year you will be 18
```

- `typed.trim()` is `"17"`, which parses.
- `Ok(n) => n` makes the whole `match` worth `n`, 17, and `age` gets it.
- `Err(_) => 0` makes it worth 0 for text that is not a number. The `_` matches any reason without giving it a name, because this arm does not need it.
- `age` is a plain `u32`, so `age + 1` is ordinary arithmetic.

## Adding up a log

Splitting, trimming and parsing together read the thermometer log:

```rust
fn main() {
    let log = "Mon, 12.5
Tue, 14.0
Wed, broken
Thu, 9.5";

    let mut total = 0.0;
    let mut count = 0;

    for line in log.lines() {
        let mut column = 0;
        for field in line.split(',') {
            column += 1;
            if column == 2 {
                match field.trim().parse::<f64>() {
                    Ok(reading) => {
                        total += reading;
                        count += 1;
                    }
                    Err(_) => println!("skipping {line:?}"),
                }
            }
        }
    }

    println!("{count} readings, average {:.2}", total / count as f64);
}
```

```console runnable
$ cargo run
   Compiling numbers v0.1.0 (/home/learner/lab/text/numbers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/numbers`
skipping "Wed, broken"
3 readings, average 12.00
```

- Each line is split at the comma, and field 2, the reading, is trimmed and parsed.
- An arm with more than one thing to do takes a block in braces: `Ok(reading) => { ... }` adds the reading and counts it.
- The broken reading goes to the `Err` arm, which reports the line and leaves `total` and `count` alone. An arm that should do nothing at all takes an empty block: `Err(_) => {}`.
- `count as f64` turns the whole number 3 into the decimal 3.0, because Rust divides a decimal only by a decimal. (12.5 + 14.0 + 9.5) / 3 is 12, and `{:.2}` prints it with two decimal places.

## Numbers back to text

The other way never fails, since every number can be written as text:

```rust
fn main() {
    let copies = 120;
    let text = copies.to_string();
    println!("{text} is {} characters of text", text.len());

    let price = 4.5;
    let label = format!("{price:.2} EUR");
    let ticket = format!("ticket {:05}", 42);
    println!("{label}");
    println!("{ticket}");

    println!("{}", "10" < "9");
    println!("{}", 10 < 9);
}
```

```console runnable
$ cargo run
   Compiling numbers v0.1.0 (/home/learner/lab/text/numbers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/numbers`
120 is 3 characters of text
4.50 EUR
ticket 00042
true
false
```

- `copies.to_string()` makes the `String` "120", three characters.
- `format!` writes numbers with every placeholder from [[values-and-types]]: `{price:.2}` with two decimal places, `{:05}` five digits wide with zeros in front.
- `"10" < "9"` is `true`. Text is compared character by character, like words in a dictionary, and `'1'` comes before `'9'`, so "10" sorts first, the same way "apple" comes before "banana". As numbers, `10 < 9` is `false`. Parse numbers before you compare them.

## Check yourself

```rust
fn main() {
    match " 8".parse::<i32>() {
        Ok(n) => println!("got {n}"),
        Err(e) => println!("error: {e}"),
    }
}
```

```quiz
id: predict-space
question: What does this program print?
options:
  - text: "`error: invalid digit found in string`"
    correct: true
  - text: "`got 8`"
    why: "`parse` does not skip spaces: the space is a character that is not a digit. `trim` first."
  - text: "`got  8`"
    why: "A number has no spaces in it; the text never becomes one."
explain: "\" 8\" starts with a space. `\" 8\".trim().parse::<i32>()` would be `Ok(8)`."
```

```rust
fn main() {
    let mut total = 0;
    for piece in "4,x,6".split(',') {
        match piece.parse::<i32>() {
            Ok(n) => total += n,
            Err(_) => total += 100,
        }
    }
    println!("{total}");
}
```

```quiz
id: predict-default
question: What does this program print?
options:
  - text: "`110`"
    correct: true
  - text: "`10`"
    why: "The `Err` arm runs for `x` and adds 100."
  - text: "`4100x6`"
    why: "`total` is a number, and `+=` adds numbers. Nothing here joins text."
explain: "4 and 6 parse and are added; `x` does not, so its arm adds 100: 4 + 100 + 6."
```

```rust
fn main() {
    println!("{} {}", "25" < "3", 25 < 3);
}
```

```quiz
id: predict-text-compare
question: What does this program print?
options:
  - text: "`true false`"
    correct: true
  - text: "`false false`"
    why: "Text is compared character by character: `'2'` comes before `'3'`, so \"25\" is less than \"3\"."
  - text: "`true true`"
    why: "As numbers, 25 is not less than 3."
explain: "Text sorts like a dictionary, by its first different character. Parse before comparing numbers."
```

```rust
fn main() {
    match "256".parse::<u8>() {
        Ok(n) => println!("got {n}"),
        Err(e) => println!("error: {e}"),
    }
}
```

```quiz
id: predict-u8
question: What does this program print?
options:
  - text: "`error: number too large to fit in target type`"
    correct: true
  - text: "`got 0`"
    why: "Parsing never wraps around. It checks the range and reports the problem."
  - text: "`got 256`"
    why: "A `u8` stops at 255."
explain: "A `u8` holds 0 to 255; 256 needs one more bit than it has."
```

```rust
fn main() {
    let room = 7;
    let label = format!("Room {:03}", room);
    println!("{label} {}", label.len());
}
```

```quiz
id: predict-zero-pad
question: What does this program print?
options:
  - text: "`Room 007 8`"
    correct: true
  - text: "`Room 7 6`"
    why: "`{:03}` pads the number with zeros to 3 digits."
  - text: "`Room   7 8`"
    why: "The `0` in `{:03}` pads with zeros, not spaces."
explain: "\"Room \" is 5 characters and \"007\" is 3, so the label is 8."
```

## Practice

The **Prepare the sandbox for this task** button makes `~/lab/text/readings`, a library, and `~/lab/text/weather`, a program, if they are not there yet.

```task
id: total-readings
title: Add up a list of numbers
goal: |
  In `~/lab/text/readings/src/lib.rs`, finish `total`. It takes text with whole numbers separated by commas, such as `"3, 4, 5"`, and returns their sum as an `i32`. Spaces around a number do not matter, and a piece that is not a whole number is skipped. For example:

  - `total("3,4,5")` is `12`
  - `total(" 10 , -2, 7 ")` is `15`
  - `total("4,x,6")` is `10`
  - `total("")` is `0`

  Replace the `todo!()` with your code. The build must have no warnings.
hints:
  - "Walk the pieces with `for piece in list.split(',')` and keep a `mut` running total."
  - "`match piece.trim().parse::<i32>()`: add the number in the `Ok` arm, and do nothing in the `Err` arm, `Err(_) => {}`."
folder: /home/learner/lab/text/readings
setup: |
  @include shared/numbers.sh
checks:
  - name: Numbers with no spaces
    run: |
      sy-test /home/learner/lab/text/readings <<'RS'
      use readings::total;
      #[test]
      fn plain() { assert_eq!(total("3,4,5"), 12); assert_eq!(total("10"), 10); }
      RS
    expect: ok
  - name: Spaces around the numbers are ignored
    run: |
      sy-test /home/learner/lab/text/readings <<'RS'
      use readings::total;
      #[test]
      fn spaces() { assert_eq!(total(" 10 , -2, 7 "), 15); }
      RS
    expect: ok
  - name: Pieces that are not whole numbers are skipped
    run: |
      sy-test /home/learner/lab/text/readings <<'RS'
      use readings::total;
      #[test]
      fn skipped() { assert_eq!(total("4,x,6"), 10); assert_eq!(total(""), 0); assert_eq!(total("1.5, 2"), 2); assert_eq!(total("seven, 7"), 7); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/readings
    expect: no warnings
solution: |
  cd /home/learner/lab/text/readings
  cat > src/lib.rs <<'RS'
  // The sum of the whole numbers in a list such as "3, 4, 5". Pieces that
  // are not whole numbers are skipped.
  pub fn total(list: &str) -> i32 {
      let mut sum = 0;
      for piece in list.split(',') {
          match piece.trim().parse::<i32>() {
              Ok(n) => sum += n,
              Err(_) => {}
          }
      }
      sum
  }
  RS
  cargo build
```

```task
id: fix-weather
title: The week's average temperature
goal: |
  `~/lab/text/weather` reads a week of thermometer readings, one line per day, and should print how many days had a reading, their total and their average. On Wednesday the thermometer failed and wrote `??`, which must be skipped, not counted as a day. The program does not build: it uses what `parse` gives back as if it were a number. Fix it so that it prints exactly this line, with no warnings:

  ```text
  4 days, total 52, average 13
  ```
hints:
  - "`field.parse::<i32>()` says which type to make, and gives a `Result`, not a number."
  - "Put the two lines that use the reading inside the `Ok(reading) => { ... }` arm of a `match`, and do nothing in the `Err(_)` arm."
folder: /home/learner/lab/text/weather
setup: |
  @include shared/numbers.sh
checks:
  - name: The program prints the days, total and average
    run: sy-run /home/learner/lab/text/weather
    expect: 4 days, total 52, average 13
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/weather
    expect: no warnings
solution: |
  cd /home/learner/lab/text/weather
  cat > src/main.rs <<'RS'
  fn main() {
      // one line per day; ?? means the thermometer failed that day
      let log = "Mon 12
  Tue 15
  Wed ??
  Thu 9
  Fri 16";

      let mut total = 0;
      let mut days = 0;

      for line in log.lines() {
          let mut column = 0;
          for field in line.split_whitespace() {
              column += 1;
              if column == 2 {
                  match field.parse::<i32>() {
                      Ok(reading) => {
                          total += reading;
                          days += 1;
                      }
                      Err(_) => {}
                  }
              }
          }
      }

      println!("{days} days, total {total}, average {}", total / days);
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **Not saying which type to parse.** `parse` can make many types, and nothing in the code says which:

  ```text
  error[E0284]: type annotations needed
     3 |     match text.parse() {
       |                ^^^^^ cannot infer type of the type parameter `F` declared on the method `parse`
  help: consider specifying a concrete type for the type parameter `F`
     3 |     match text.parse::</* Type */>() {
  ```

  The middle of the message is about how `parse` is written inside Rust's library; the help shows the fix. Put the type in the turbofish: `text.parse::<i32>()`.
- **Using the `Result` as the number.** `parse` gives `Ok` or `Err`, not a number, so arithmetic on it does not build:

  ```text
  error[E0369]: cannot add `{integer}` to `Result<i32, ParseIntError>`
  ```

  and `total += reading`, with `reading` a `Result`, gives:

  ```text
  error[E0277]: cannot add-assign `Result<_, _>` to `{integer}`
  ```

  Take the number out with a `match` first.
- **Parsing text that still has spaces or a newline.** `" 42"` and `"42\n"` give "invalid digit found in string". `trim` first.
- **Parsing a decimal as a whole number.** `"3.5".parse::<i32>()` is an `Err`; use `f64` for numbers with a point.
- **Comparing numbers while they are still text.** `"10" < "9"` is `true`. Parse first, then compare.
````

## Words from this lesson

- **parsing**: reading text and working out the value it describes, such as the number 42 from "42".
- **`parse`**: the method that parses text into the type named in its turbofish, such as `parse::<i32>()`.
- **turbofish**: the `::<type>` after a method's name that says which type it should make.
- **`Result`**: a value that is either `Ok`, holding an answer, or `Err`, holding the reason there is none.
- **`Ok` and `Err`**: the two cases of a `Result`; a `match` takes the value out of each.
- **float**: a decimal number such as an `f64`, named for its floating point.
- **default**: the value a program uses when the one it wanted is missing or bad.
- **`to_string`**: the method that turns a number, or any value `println!` can print, into a `String`.
