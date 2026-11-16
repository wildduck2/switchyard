---
id: validating-input
title: Validating input
summary: "Text that comes into a program from outside can be anything, including what someone typed on purpose to cheat or crash it. This lesson checks input once, at the edge of the program, against rules written down first; it allows only what is valid instead of blocking what looks bad, shows invisible characters with `{:?}`, and turns every way input can be wrong into an `Err` with a message a person can act on."
minutes: 40
objectives:
  - Say what input is, and why a program should check it once, at its edge, before using it
  - Write a function that checks text against written rules and returns `Ok` with a valid value or `Err` with a clear message
  - Ask what hostile input could do, and check for empty, huge, negative and unexpected values
  - Choose an allowlist over a blocklist, and print input with `{:?}` to see what is really in it
sources:
  - title: OWASP Input Validation Cheat Sheet
    url: https://cheatsheetseries.owasp.org/cheatsheets/Input_Validation_Cheat_Sheet.html
  - title: The standard library, str::parse
    url: https://doc.rust-lang.org/std/primitive.str.html#method.parse
  - title: The standard library, IntErrorKind
    url: https://doc.rust-lang.org/std/num/enum.IntErrorKind.html
  - title: The standard library, char::is_ascii_digit
    url: https://doc.rust-lang.org/std/primitive.char.html#method.is_ascii_digit
resources:
  - title: Parse, don't validate
    url: https://lexi-lambda.github.io/blog/2019/11/05/parse-don-t-validate/
    kind: article
    note: "A well-known essay on the idea behind this lesson: check input once, and turn it into a type that can only hold valid values."
  - title: The Rust Programming Language, Custom Types for Validation
    url: https://doc.rust-lang.org/book/ch09-03-to-panic-or-not-to-panic.html#custom-types-for-validation
    kind: guide
    note: "The Book's guessing game, with a type that holds only numbers from 1 to 100."
---

## Text from outside can be anything

A theatre sells tickets online. A box on the page asks how many tickets you want, and the program multiplies the number by the price. Nearly everyone types `2` or `4`. Then one person types `-1`, and the program pays them for a ticket. Another types `1000000`, and the program crashes in front of everybody.

**Input** is any data that comes into a program from outside it: what a person types, what a sensor sends, what a file holds. The program did not make it, so the program cannot trust it. In this course, programs keep their input in the code until [[input-and-output]]; the lists of texts in this lesson stand for what people would type.

To **validate** input is to check it against rules before using it, and to refuse it, with a clear reason, when it breaks one.

## What trusting input costs

The programs live in a project of their own; make it once, then paste each example into its `src/main.rs`:

```sh runnable
mkdir -p ~/lab/errors-as-values && cd ~/lab/errors-as-values && cargo new validating && cd validating
```

Here is the ticket program with no checks at all, run on three things people might type:

```rust
fn main() {
    let price = 2500; // cents for one ticket
    let typed = ["2", "-1", "1000000"];

    for text in typed {
        let quantity = text.parse::<i32>().expect("a quantity is a number");
        println!("{text} tickets cost {} cents", price * quantity);
    }
}
```

```console
$ cargo run
   Compiling validating v0.1.0 (/home/learner/lab/errors-as-values/validating)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/validating`
2 tickets cost 5000 cents
-1 tickets cost -2500 cents

thread 'main' (26953) panicked at src/main.rs:7:50:
attempt to multiply with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `"-1"` is a perfectly good `i32`, so `parse` is happy, and the order costs minus 2500 cents: the theatre would owe the customer money.
- `"1000000"` is a good `i32` too, but 2500 times a million does not fit in one, and the program stops with the overflow panic from [[expressions-and-operators]]. Everyone else's order stops with it.

Neither is a bug in Rust. Both are the program believing what it was told.

## Check once, at the edge

The **edge** of a program is where input comes in. Check there, once, and turn the text into a value that can only be valid. Everything inside then uses that value without checking again:

```text
  outside the program          the edge                  inside the program

  "2"  "-1"  ""  "lots"  -->   parse_quantity(text)  -->  a u32 from 1 to 20,
  "1000000"  " 3 "  "+5"       gives Ok or Err            and nothing else
                                  |
                                  v
                               Err: tell the person what to fix
```

Checking at the edge keeps the checks in one place, where they are easy to read and to get right. A program that checks a little here and a little there forgets one somewhere.

## What parse checks, and what it does not

`parse` already refuses a lot. Here it is on eight texts a person might type, asked for a `u32`, a whole number that cannot be negative:

```rust
fn main() {
    let typed = ["5", "+5", " 5", "5 ", "", "-5", "5.0", "4294967296"];

    for text in typed {
        println!("{text:?} -> {:?}", text.parse::<u32>());
    }
}
```

```console
$ cargo run
   Compiling validating v0.1.0 (/home/learner/lab/errors-as-values/validating)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/validating`
"5" -> Ok(5)
"+5" -> Ok(5)
" 5" -> Err(ParseIntError { kind: InvalidDigit })
"5 " -> Err(ParseIntError { kind: InvalidDigit })
"" -> Err(ParseIntError { kind: Empty })
"-5" -> Err(ParseIntError { kind: InvalidDigit })
"5.0" -> Err(ParseIntError { kind: InvalidDigit })
"4294967296" -> Err(ParseIntError { kind: PosOverflow })
```

- A `u32` refuses `"-5"`, so choosing a type that cannot be negative is already a check. That is why the quantity below is a `u32` and not an `i32`.
- `PosOverflow` means "a positive number too large for the type": a `u32` stops at 4294967295.
- `parse` refuses a space before or after the number, although a person who types `" 5"` clearly means 5. That is a rule you may want to relax, by trimming.
- `parse` accepts `"+5"`. That surprises most people. It may be harmless, but it shows that `parse` answers only "is this a `u32`?". Whether it is a sensible number of tickets is your rule, and yours to check.

## Write the rules down first

Before writing a check, write in plain words what valid input is. For a number of tickets in one order:

1. Spaces before and after the number are fine: remove them.
2. Something must be left after that.
3. Every character must be one of the digits 0 to 9.
4. The number must be from 1 to 20.

Each rule becomes one check, and each check its own message. Here is the function, with the same ten texts every rule has to deal with:

```rust
// how many tickets one order may have: a whole number from 1 to 20
fn parse_quantity(text: &str) -> Result<u32, String> {
    let text = text.trim();
    if text.is_empty() {
        return Err(String::from("type how many tickets you want"));
    }
    for c in text.chars() {
        if !c.is_ascii_digit() {
            return Err(format!("use only the digits 0 to 9, not {c:?}"));
        }
    }
    let Ok(quantity) = text.parse::<u32>() else {
        return Err(String::from("that is far more than one order can have"));
    };
    if quantity < 1 || quantity > 20 {
        return Err(format!("one order can have 1 to 20 tickets, not {quantity}"));
    }
    Ok(quantity)
}

fn main() {
    let typed = ["3", " 12 ", "", "-1", "+5", "0", "21", "99999999999", "2.5", "٣"];

    for text in typed {
        match parse_quantity(text) {
            Ok(quantity) => println!("{text:?}: {quantity} tickets"),
            Err(message) => println!("{text:?}: {message}"),
        }
    }
}
```

```console
$ cargo run
   Compiling validating v0.1.0 (/home/learner/lab/errors-as-values/validating)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/validating`
"3": 3 tickets
" 12 ": 12 tickets
"": type how many tickets you want
"-1": use only the digits 0 to 9, not '-'
"+5": use only the digits 0 to 9, not '+'
"0": one order can have 1 to 20 tickets, not 0
"21": one order can have 1 to 20 tickets, not 21
"99999999999": that is far more than one order can have
"2.5": use only the digits 0 to 9, not '.'
"٣": use only the digits 0 to 9, not '٣'
```

- Rule 1: `text.trim()` gives the text without the spaces, tabs and line breaks at its two ends, as in [[text]]. `let text = ...` shadows the old name, so the untrimmed text cannot be used by mistake.
- Rule 2: `is_empty()` is `true` for `""`. It runs after the trim, so `"   "` is caught too.
- Rule 3: `c.is_ascii_digit()` is `true` only for the ten characters `'0'` to `'9'`. The last text, `"٣"`, is the digit three in Arabic script; it is a real digit, but not one of the ten this rule allows.
- `parse` can still fail after rule 3: on a number too large for a `u32`. The `let else` turns that into a message of its own.
- Rule 4: `quantity < 1 || quantity > 20` catches 0 and anything above 20.
- `Ok(quantity)` is reached only when every rule holds.

Inside the program, the price is now 2500 times a number from 1 to 20, which is at most 50000. It cannot go negative and cannot overflow. The checks at the edge made that true for all the code after them.

````quiz
id: predict-plus-and-space
question: |
  What does this program print?

  ```rust
  fn main() {
      println!("{:?}", "+7".parse::<u32>());
      println!("{:?}", " 7".parse::<u32>());
      println!("{:?}", " 7".trim().parse::<u32>());
  }
  ```
options:
  - text: "`Ok(7)`, then `Err(ParseIntError { kind: InvalidDigit })`, then `Ok(7)`"
    correct: true
  - text: "`Err(ParseIntError { kind: InvalidDigit })`, then `Ok(7)`, then `Ok(7)`"
    why: "`parse` accepts a leading `+`, and refuses a space. People often expect the opposite."
  - text: "`Ok(7)`, `Ok(7)`, `Ok(7)`"
    why: "`parse` does not trim. The space in `\" 7\"` is not a digit."
  - text: "`Ok(+7)`, `Err(...)`, `Ok(7)`"
    why: "The `+` is only a sign; the number in the `Ok` is 7."
explain: "`parse` checks whether the text is a number of the type, with an optional sign. It does not remove spaces; `trim` does."
````

````quiz
id: predict-leading-zeros
question: |
  What does this program print?

  ```rust
  fn main() {
      for text in ["007", "7.0", "-0"] {
          println!("{:?}", text.parse::<u32>());
      }
  }
  ```
options:
  - text: "`Ok(7)`, `Err(ParseIntError { kind: InvalidDigit })`, `Err(ParseIntError { kind: InvalidDigit })`"
    correct: true
  - text: "`Err(...)`, `Ok(7)`, `Ok(0)`"
    why: "Leading zeros are fine for `parse`. A `.` is never a digit, and a `u32` takes no `-` at all, not even before 0."
  - text: "`Ok(007)`, `Ok(7)`, `Ok(0)`"
    why: "A number has no leading zeros: `\"007\"` is 7. And `\"7.0\"` is not a whole number to `parse`, even though it equals 7."
explain: "To `parse`, `\"007\"` is 7. If your rules say otherwise, for a card number say, that is a check you write yourself."
````

## Allow what is valid; do not block what looks bad

There are two ways to write a rule about characters:

- A **blocklist** lists what is forbidden: no `-`, no spaces. It refuses what its writer thought of, and lets through everything else, including what nobody thought of.
- An **allowlist** lists what is allowed: only `0` to `9`. It refuses everything else, including what nobody thought of.

Rule 3 above is an allowlist, and it refused `+`, `.` and `٣` without anyone listing them. A blocklist of "no `-`" would have let all three through. When you can say what valid input looks like, allow that and refuse the rest.

## Think like someone who wants to break it

A **security mindset** means asking, for every piece of input, what the worst thing someone could type would do, and checking for it. People sometimes type nonsense by accident; some type it on purpose, and input made to cheat a program or crash it is called **hostile input**. A short list to ask every time:

- **Nothing**: the empty text, or only spaces.
- **Too much**: a number too large for its type, a name a million characters long.
- **Too little**: zero, or a negative number where only positive ones make sense.
- **The unexpected**: signs, dots, letters from other alphabets, characters you cannot see.
- **The clever**: input that is valid by the rules but still wrong for the program, like a quantity of `-1` that turns a payment into a refund.

### Show what you really got

Some characters cannot be seen when printed. A **zero-width space** takes no room at all, so `"admin"` with one at the end looks exactly like `"admin"`. Someone could sign up with it and pass for the administrator. `{:?}` prints text in quotes, with every character you cannot see written as an **escape**: a backslash and a short code for the character:

```rust
fn main() {
    let names = ["admin", "admin\u{200b}", "ana\tbell", "line\nbreak"];

    for name in names {
        println!("{} | {:?}", name, name);
    }
}
```

```console
$ cargo run
   Compiling validating v0.1.0 (/home/learner/lab/errors-as-values/validating)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/validating`
admin | "admin"
admin​ | "admin\u{200b}"
ana	bell | "ana\tbell"
line
break | "line\nbreak"
```

- `\u{200b}` is the zero-width space, written by its number in Unicode, as in [[how-computers-store-data]]. With `{}`, the second name looks exactly like the first.
- `\t` is a tab and `\n` a line break. With `{}` they move the text around; with `{:?}` you can see them.

So when a program repeats input back, in an error message or while you debug, print it with `{:?}`. The messages above do: `not '٣'`, `not '+'`.

### Messages people can act on

A message for bad input is read by the person who typed it. A good one says what was wrong and what would be right, in their words: "one order can have 1 to 20 tickets, not 21". A bad one names the program's insides, `ParseIntError { kind: InvalidDigit }`, or says nothing useful, `invalid input`. Keep messages short and calm; the person did nothing wrong by making a typing mistake.

````quiz
id: predict-escape
question: |
  What does this program print?

  ```rust
  fn main() {
      let name = "tab\there";
      println!("{}", name.len());
      println!("{:?}", name);
  }
  ```
options:
  - text: "`8`, then `\"tab\\there\"`, with the quotes and a backslash before the `t`"
    correct: true
  - text: "`9`, then the text with a tab in it"
    why: "`\\t` is one character, a tab, so the text has 3 + 1 + 4 = 8. And `{:?}` writes the tab as `\\t` inside quotes."
  - text: "`7`, then `tabhere`"
    why: "The tab is a real character and counts. `{:?}` shows it instead of hiding it."
explain: "`\\t` in Rust text is one tab character. `{:?}` prints it back as the two characters `\\t`, in quotes, so you can see it."
````

```quiz
id: allowlist-or-blocklist
question: "A product code must be four capital letters A to Z. Which check is an allowlist?"
options:
  - text: "Every character must be one of `'A'` to `'Z'`, and there must be exactly four"
    correct: true
  - text: "The code must not contain a space, a `-` or a digit"
    why: "That lists what is forbidden, a blocklist. A lowercase letter, a `.` or a letter from another alphabet would get through."
  - text: "The code must not be empty"
    why: "Useful, but it says nothing about which characters are allowed."
explain: "An allowlist says what valid input is and refuses everything else, including what nobody thought of."
```

```quiz
id: where-to-validate
question: "A program reads ticket quantities and uses them in five different functions. Where should it check them?"
options:
  - text: Once, where the text comes in, turning it into a number already known to be valid
    correct: true
  - text: At the start of each of the five functions
    why: Five copies of the same checks drift apart, and one is always forgotten. Check once, at the edge, and pass the valid value on.
  - text: Nowhere; `parse` checks it
    why: "`parse` only checks that the text is a number of the type. It accepts 0, `+5` and 1000000."
explain: "Validate at the edge. After that, the code inside can trust the value."
```

## Practice

```task
id: seat-numbers
title: Check a seat number
goal: |
  `~/lab/errors-as-values/seats` is a library for a train's booking page. Its function `parse_seat` turns the seat number a passenger typed into a `u32`, but it trusts `parse` too much: it refuses `" 7 "`, and accepts `"0"`, `"+5"` and seats that do not exist. Make it follow its rules:

  - spaces before and after the number are fine;
  - every other character must be a digit 0 to 9;
  - seats are numbered 1 to 80.

  Everything else is an `Err` with a `String` that says what is wrong. The checks call `parse_seat` with good seat numbers and with the hostile ones from this lesson.
hints:
  - "Start with `let text = text.trim();`, then check `text.is_empty()`."
  - "Loop over `text.chars()` and return an `Err` for any `c` where `!c.is_ascii_digit()`."
  - "After those, `parse` only fails on a number too large for a `u32`; then check `seat < 1 || seat > 80`."
folder: /home/learner/lab/errors-as-values/seats
setup: |
  @include shared/validating.sh
checks:
  - name: Seats 1 to 80 are accepted, with spaces around them too
    run: |
      sy-test /home/learner/lab/errors-as-values/seats <<'RS'
      use seats::parse_seat;
      #[test]
      fn good() { assert_eq!(parse_seat("1"), Ok(1)); assert_eq!(parse_seat("42"), Ok(42)); assert_eq!(parse_seat("80"), Ok(80)); }
      #[test]
      fn spaces_around() { assert_eq!(parse_seat(" 7 "), Ok(7)); assert_eq!(parse_seat("\t12\n"), Ok(12)); }
      RS
    expect: ok
  - name: Nothing, 0, 81 and huge numbers are refused
    run: |
      sy-test /home/learner/lab/errors-as-values/seats <<'RS'
      use seats::parse_seat;
      #[test]
      fn refused() { for text in ["", "   ", "0", "81", "99999999999"] { assert!(parse_seat(text).is_err(), "{text:?} should be refused"); } }
      RS
    expect: ok
  - name: Signs, dots, spaces inside and other characters are refused
    run: |
      sy-test /home/learner/lab/errors-as-values/seats <<'RS'
      use seats::parse_seat;
      #[test]
      fn refused() { for text in ["+5", "-3", "4.0", "1 2", "٣", "seven", "12a"] { assert!(parse_seat(text).is_err(), "{text:?} should be refused"); } }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/errors-as-values/seats
  cat > src/lib.rs <<'RS'
  // the seat number in `text`, as a passenger typed it when booking; a seat is a whole number
  // from 1 to 80, written with the digits 0 to 9 only, and spaces before and after it are fine
  pub fn parse_seat(text: &str) -> Result<u32, String> {
      let text = text.trim();
      if text.is_empty() {
          return Err(String::from("type a seat number"));
      }
      for c in text.chars() {
          if !c.is_ascii_digit() {
              return Err(format!("use only the digits 0 to 9, not {c:?}"));
          }
      }
      let Ok(seat) = text.parse::<u32>() else {
          return Err(String::from("there is no seat with a number that large"));
      };
      if seat < 1 || seat > 80 {
          return Err(format!("seats are numbered 1 to 80, not {seat}"));
      }
      Ok(seat)
  }
  RS
  cargo build
```

```task
id: usernames
title: Allow, do not block
goal: |
  `~/lab/errors-as-values/signup` checks the usernames people choose. A username may have 3 to 15 characters, and each must be a lowercase letter `a` to `z`, a digit `0` to `9` or `_`. Its `check_username` is a blocklist that only refuses spaces, so it accepts eight of the nine names. Rewrite it as an allowlist, so that exactly `"ana_b"`, `"kofi99"` and `"jo_3"` are accepted and the other six are refused, each with a message, with no warnings. Leave `main` as it is.
hints:
  - "Count characters with `name.chars().count()`, not `name.len()`, which counts bytes."
  - "`c.is_ascii_lowercase()` is `true` only for the 26 letters `'a'` to `'z'`. For each `c` in `name.chars()`, it is allowed when `c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_'`."
  - "Return `Err(...)` with a message for the first rule a name breaks, and `Ok(())` at the end."
folder: /home/learner/lab/errors-as-values/signup
setup: |
  @include shared/validating.sh
checks:
  - name: Only ana_b, kofi99 and jo_3 are accepted
    run: |
      sy-run /home/learner/lab/errors-as-values/signup | grep ': accepted$'
    expect: |-
      "ana_b": accepted
      "kofi99": accepted
      "jo_3": accepted
  - name: The other six names are refused, each with a message
    run: |
      sy-run /home/learner/lab/errors-as-values/signup | grep -c ': refused: .'
    expect: "6"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-as-values/signup
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-as-values/signup
  cat > src/main.rs <<'RS'
  // a username may have 3 to 15 characters, each a lowercase letter a to z, a digit or _
  fn check_username(name: &str) -> Result<(), String> {
      let length = name.chars().count();
      if length < 3 || length > 15 {
          return Err(format!("use 3 to 15 characters, not {length}"));
      }
      for c in name.chars() {
          if !(c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_') {
              return Err(format!("use only a to z, 0 to 9 and _, not {c:?}"));
          }
      }
      Ok(())
  }

  fn main() {
      let names = [
          "ana_b",
          "li",
          "kofi99",
          "Admin",
          "admin\u{200b}",
          "rosa.m",
          "a_very_long_username_indeed",
          "sam lee",
          "jo_3",
      ];

      for name in names {
          match check_username(name) {
              Ok(()) => println!("{name:?}: accepted"),
              Err(message) => println!("{name:?}: refused: {message}"),
          }
      }
  }
  RS
  cargo run
```

```mistakes
- **Trusting `parse` to check your rules.** `parse` checks only that the text is a number of the type. `"+5".parse::<u32>()` is `Ok(5)` and `"0"` is `Ok(0)`; if those are wrong for your program, check for them yourself.
- **Checking before trimming.** `is_empty()` on `"   "` is `false`, so a text of spaces slips past the "something must be typed" check and gets a confusing message later. Trim first, then check.
- **Counting bytes instead of characters.** `"José".len()` is 5, because `é` takes two bytes in UTF-8, as [[text]] showed; `"José".chars().count()` is 4. A length rule for people's names counts characters.
- **An `i32` for something that cannot be negative.** `"-1".parse::<i32>()` is `Ok(-1)`, and a ticket order for minus one is a refund. A `u32` refuses the `-` for you.
- **A blocklist.** "No spaces" lets through `"Admin"`, `"rosa.m"` and a name with a zero-width space. List what is allowed instead.
- **Printing input with `{}` in an error message.** Invisible characters stay invisible, and the message can look wrong. Use `{:?}`.
```

## Words from this lesson

- **input**: data that comes into a program from outside it: typed, sent or read.
- **validate**: check input against rules before using it, and refuse it with a reason when it breaks one.
- **edge**: the place where input comes into a program, and the place to validate it.
- **`trim()`**: the text without the spaces, tabs and line breaks at its two ends.
- **`is_ascii_digit()`**: `true` only for the ten characters `'0'` to `'9'`.
- **`PosOverflow`**: the kind of `ParseIntError` for a number too large for its type.
- **blocklist**: a rule that lists what is forbidden and lets the rest through.
- **allowlist**: a rule that lists what is allowed and refuses the rest.
- **security mindset**: asking what the worst input could do, and checking for it.
- **hostile input**: input made on purpose to cheat a program or to crash it.
- **zero-width space**: a character that takes no room when printed, so it cannot be seen.
- **escape**: a backslash and a short code, such as `\t` or `\u{200b}`, that writes a character you cannot see.
