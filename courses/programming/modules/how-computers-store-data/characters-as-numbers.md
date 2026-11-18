---
id: characters-as-numbers
title: Characters as numbers
summary: "A computer stores a letter as a number from a table everyone agrees on: ASCII numbers 128 English letters, digits and signs, and Unicode extends the same idea to every writing system and emoji. In Rust, `as` and `char::from` turn a char into its number and back, and the numbers explain why capitals sort first and how to get a digit's value."
minutes: 25
objectives:
  - Say how a character code gives every character a number, and what ASCII and Unicode are
  - Turn a char into its number with `as`, and a number into a char with `char::from`
  - Use the layout of the ASCII table to change case, get a digit's value and compare letters
sources:
  - title: Primitive type char
    url: https://doc.rust-lang.org/std/primitive.char.html
  - title: The Rust Reference, Character literals
    url: https://doc.rust-lang.org/reference/tokens.html#character-literals
  - title: CS50x 2026, Lecture 0 notes, ASCII
    url: https://cs50.harvard.edu/x/notes/0/#ascii
resources:
  - title: What is Unicode?
    url: https://www.unicode.org/standard/WhatIsUnicode.html
    kind: article
    note: The Unicode Consortium's own short answer, on one page.
  - title: Unicode code charts
    url: https://www.unicode.org/charts/
    kind: reference
    note: Every block of Unicode, with the number of every character in it, from Latin to emoji.
  - title: ASCII (Wikipedia)
    url: https://en.wikipedia.org/wiki/ASCII
    kind: article
    note: The whole table of 128 codes, with what the control characters were for on old teleprinters.
---

## How does a computer store "Hi"?

You type `Hi` into a chat, and a moment later it appears on a phone on the other side of the world. On the way
it was bits, and bits are only numbers. So the two computers had to agree, ahead of time, which number means `H`
and which means `i`. That agreement is a table, and this lesson is about it: the reason a `char` from
[[values-and-types]] is really a number in disguise.

## A table of characters

A **character code** gives every character a number, and stores the number. The table everyone used for decades
is **ASCII**, from 1963: 128 characters, numbered 0 to 127, which fit in 7 bits. It has the English letters, the
digits, punctuation, the space, and a few **control characters**, codes that mean an action rather than a sign,
such as 10 for "new line". The layout is not random:

```text
  0 to 31    control characters (10 is a new line)
 32          space
 48 to 57    the digits '0' to '9'
 65 to 90    the capitals 'A' to 'Z'
 97 to 122   the small letters 'a' to 'z'
             punctuation such as '!', '?' and '@' fills the gaps
```

`as`, which converted between number types in the lesson on negative numbers, also turns a `char` into its number. Make
a project for this lesson:

```console runnable
$ cd ~/lab/how-computers-store-data
$ cargo new chars
    Creating binary (application) `chars` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd chars
```

```rust
fn main() {
    println!("{:?} is number {}", 'A', 'A' as u32);
    println!("{:?} is number {}", 'B', 'B' as u32);
    println!("{:?} is number {}", 'a', 'a' as u32);
    println!("{:?} is number {}", '0', '0' as u32);
    println!("{:?} is number {}", ' ', ' ' as u32);
}
```

```console runnable
$ cargo run
   Compiling chars v0.1.0 (/home/learner/lab/how-computers-store-data/chars)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chars`
'A' is number 65
'B' is number 66
'a' is number 97
'0' is number 48
' ' is number 32
```

`{:?}` prints a char with its single quotes, which makes the space visible. The digit `'0'` is not the number 0:
it is a sign that looks like zero, and its code is 48.

Control characters have no sign to type, so Rust writes the common ones as an **escape**: a backslash and a letter
that stand for one character. `'\n'` is a new line and `'\t'` a tab, the jump to the next column. Each is still
one character with one code:

```rust
fn main() {
    println!("{:?} is number {}", '\n', '\n' as u32);
    println!("{:?} is number {}", '\t', '\t' as u32);
}
```

```console runnable
$ cargo run
   Compiling chars v0.1.0 (/home/learner/lab/how-computers-store-data/chars)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chars`
'\n' is number 10
'\t' is number 9
```

Every `println!` you have written ends its line by printing a 10 after the text.

A `for` loop over a range works with characters too, since characters are numbers in order. This prints part of
the table in three bases, using the formats from the lesson on binary and hexadecimal:

```rust
fn main() {
    for letter in 'A'..='F' {
        println!("{letter}  {:>3}  {:#04x}  {:08b}", letter as u8, letter as u8, letter as u8);
    }
}
```

```console runnable
$ cargo run
   Compiling chars v0.1.0 (/home/learner/lab/how-computers-store-data/chars)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chars`
A   65  0x41  01000001
B   66  0x42  01000010
C   67  0x43  01000011
D   68  0x44  01000100
E   69  0x45  01000101
F   70  0x46  01000110
```

`letter as u8` gives the code as one byte, which is enough for any ASCII character. `{:#04x}` is hex with the
`0x` prefix, padded to four characters in all.

## Doing arithmetic with letters

Because characters are numbers, the table's layout turns some text jobs into arithmetic.

**Small and capital letters are 32 apart**, and 32 is a single bit, the one worth 32. **Digits start at 48**, so a
digit's value is its code minus the code of `'0'`. To go from a number back to a character, `char::from` takes a
`u8` and gives the `char` with that code. And `b'A'` is a **byte literal**: the code of an ASCII character written
directly as a `u8`, 65 here.

```rust
fn main() {
    let big = 'G' as u8;
    let small = 'g' as u8;
    println!("G is {big:3} = {big:08b}");
    println!("g is {small:3} = {small:08b}");
    println!("difference: {}", small - big);
    let code: u8 = 72;
    println!("{code} is {:?}", char::from(code));
    println!("{}", b'A');
    println!("{:?}", char::from(b'A' + 2));
}
```

```console runnable
$ cargo run
   Compiling chars v0.1.0 (/home/learner/lab/how-computers-store-data/chars)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chars`
G is  71 = 01000111
g is 103 = 01100111
difference: 32
72 is 'H'
65
'C'
```

- `G` and `g` differ in exactly one bit, the third from the left. ASCII's designers put it there on purpose.
- `char::from(code)` turns 72 back into `'H'`.
- `b'A' + 2` is 67, two letters after `A`, and `char::from` makes it `'C'`. Moving along the alphabet is adding.

Comparing characters compares their codes:

```rust
fn main() {
    let digit = '7';
    let wrong = digit as u32;
    let right = digit as u32 - '0' as u32;
    println!("{wrong} {right}");
    println!("{}", 'Z' < 'a');
    println!("{}", 'B' > 'A');
}
```

```console runnable
$ cargo run
   Compiling chars v0.1.0 (/home/learner/lab/how-computers-store-data/chars)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chars`
55 7
true
true
```

`'7' as u32` is 55, the code. Taking away the code of `'0'`, 48, leaves the value 7. And `'Z' < 'a'` is `true`,
because 90 is less than 97: every capital comes before every small letter. That is why a computer sorting names
by their codes puts `Zoe` before `adam`.

### Going round the alphabet

Moving along the alphabet is adding, but what comes 4 letters after `Y`? Not `]`, the sign at code 93, but `C`,
going round from `Z` back to `A` the way a clock goes round from 12 back to 1. The trick is to number the letters
from 0, so `A` is place 0 and `Z` place 25, and keep the remainder by 26 with `%` from
[[expressions-and-operators]]: any place past 25 comes back round to the start.

```rust
fn main() {
    let place = 'Y' as u8 - b'A';
    println!("Y is at place {place}");
    let moved = (place + 4) % 26;
    println!("4 places on is place {moved}");
    println!("{:?}", char::from(b'A' + moved));
}
```

```console runnable
$ cargo run
   Compiling chars v0.1.0 (/home/learner/lab/how-computers-store-data/chars)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chars`
Y is at place 24
4 places on is place 2
'C'
```

24 + 4 is 28, and 28 % 26 is 2, which is `C`. Without the `% 26`, `b'A' + 28` would be 93, the `]`. You use this
in the second task below.

## Unicode: every writing system

ASCII was made for English. It has no `é`, no `ж`, no `€`, no `中` and no emoji. For a while, every country had
its own table for codes 128 to 255, and a file written in one looked like nonsense in another. **Unicode** ended
that: one table for every writing system in the world, with more than 150,000 characters so far and room for
1,114,112. A character's number in Unicode is its **code point**, written `U+` and four or more hex digits: `A` is
U+0041. The first 128 code points are ASCII, so every ASCII code is still right.

A Rust `char` holds any Unicode code point, and `as u32` gives it:

```rust
fn main() {
    println!("{} is U+{:04X}, number {}", 'A', 'A' as u32, 'A' as u32);
    println!("{} is U+{:04X}, number {}", 'é', 'é' as u32, 'é' as u32);
    println!("{} is U+{:04X}, number {}", 'ж', 'ж' as u32, 'ж' as u32);
    println!("{} is U+{:04X}, number {}", '€', '€' as u32, '€' as u32);
    println!("{} is U+{:04X}, number {}", '中', '中' as u32, '中' as u32);
    println!("{} is U+{:04X}, number {}", '😀', '😀' as u32, '😀' as u32);
}
```

```console runnable
$ cargo run
   Compiling chars v0.1.0 (/home/learner/lab/how-computers-store-data/chars)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/chars`
A is U+0041, number 65
é is U+00E9, number 233
ж is U+0436, number 1078
€ is U+20AC, number 8364
中 is U+4E2D, number 20013
😀 is U+1F600, number 128512
```

The emoji's number, 128,512, needs 17 bits, more than two bytes can hold. A character you cannot type can be
written by its code point, with the escape `\u{...}` and the hex digits between the curly brackets:

```rust
fn main() {
    let euro = '\u{20AC}';
    let e_acute = '\u{E9}';
    println!("{euro} {e_acute}");
    println!("{}", '€' == '\u{20AC}');
    println!("{}", 'é' as u8);
    println!("{}", char::MAX as u32);
}
```

```console runnable
$ cargo run
   Compiling chars v0.1.0 (/home/learner/lab/how-computers-store-data/chars)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/chars`
€ é
true
233
1114111
```

`char::MAX` is the highest code point, 1,114,111 (U+10FFFF). Unicode numbers the characters; how those numbers
are written into the bytes of a text file is a separate question with its own answer, UTF-8, which [[text]] shows
in one picture.

## Check yourself

````quiz
id: code-of-c
question: |
  What does this line print?

  ```rust
  println!("{}", 'C' as u32);
  ```
options:
  - text: "`67`"
    correct: true
  - text: "`3`"
    why: "C is the third letter, but its code counts from 65 for A."
  - text: "`C`"
    why: "`as u32` turns the character into its number before `{}` prints it."
  - text: "`99`"
    why: "99 is small `c`, 32 further on."
explain: "A is 65, B is 66, C is 67."
````

````quiz
id: case-gap
question: |
  What does this line print?

  ```rust
  println!("{}", 'a' as u8 - 'A' as u8);
  ```
options:
  - text: "`32`"
    correct: true
  - text: "`0`"
    why: "They are the same letter to you, but different characters with different codes."
  - text: "`26`"
    why: "There are 26 letters, but six punctuation signs sit between `Z` (90) and `a` (97)."
explain: "97 - 65 = 32, the gap between every small letter and its capital."
````

````quiz
id: digit-value
question: |
  What does this line print?

  ```rust
  println!("{}", '9' as u32 - '0' as u32);
  ```
options:
  - text: "`9`"
    correct: true
  - text: "`57`"
    why: "57 is the code of `'9'`. Taking away 48, the code of `'0'`, leaves its value."
  - text: "It does not build: a char minus a char"
    why: "Both sides were turned into `u32` with `as` first, so this subtracts numbers."
explain: "The digits are in order from 48, so a digit's value is its distance from `'0'`."
````

````quiz
id: last-letter
question: |
  What does this line print?

  ```rust
  println!("{:?}", char::from(b'a' + 25));
  ```
options:
  - text: "`'z'`"
    correct: true
  - text: "`'y'`"
    why: "`a` itself is step 0, so 25 steps on is the 26th letter."
  - text: "`122`"
    why: "`char::from` turns the number back into a character, and `{:?}` prints it with quotes."
explain: "97 + 25 = 122, the code of `z`."
````

````quiz
id: count-before-n
question: |
  What does this program print?

  ```rust
  fn main() {
      let mut count = 0;
      for letter in 'a'..='z' {
          if letter < 'n' {
              count = count + 1;
          }
      }
      println!("{count}");
  }
  ```
options:
  - text: "`13`"
    correct: true
  - text: "`14`"
    why: "`<` leaves out `n` itself: only `a` to `m` count."
  - text: "`26`"
    why: "The `if` counts only the letters whose code is below the code of `n`."
explain: "`a` to `m` are 13 letters, the first half of the alphabet."
````

```quiz
id: sort-order
question: "A program sorts the names `adam`, `Zoe` and `Ben` by their characters' codes. Which comes first?"
options:
  - text: "`Ben`"
    correct: true
  - text: "`adam`"
    why: "Every capital (65 to 90) has a lower code than every small letter (97 to 122)."
  - text: "`Zoe`"
    why: "`Z` is 90 and `B` is 66, so `Ben` is before `Zoe`."
explain: "B (66) < Z (90) < a (97). Sorting the way people expect needs more than comparing codes."
```

````mistakes Mistakes beginners make here
- **Two characters between single quotes.** A `char` is exactly one character:
  ```text
  error: character literal may only contain one codepoint
  2 |     let initials = 'AB';
    |                    ^^^^
  help: if you meant to write a string literal, use double quotes
  ```
- **Adding a number to a char.** Rust will not guess that you mean the code:
  ```text
  error[E0369]: cannot add `{integer}` to `char`
  2 |     let next = 'A' + 1;
    |                --- ^ - {integer}
    |                |
    |                char
  ```
  Turn it into a number first, then back: `char::from(b'A' + 1)`.
- **A number other than a `u8` turned into a char with `as`.** Only a `u8` is certain to be a valid code:
  ```text
  error[E0604]: only `u8` can be cast as `char`, not `u32`
  3 |     let letter = code as char;
    |                  ^^^^^^^^^^^^ invalid cast
  help: consider using `char::from_u32` instead
  ```
  `char::from_u32` works for any code point, and gives back an answer that may be "no character", which you
  learn to handle in [[enums-and-options]].
- **`as u8` on a character past 255.** It keeps the lowest byte of the code point, with no error: `'€' as u8` is
  172, because U+20AC's last two hex digits are `AC`. Use `as u32` for anything that is not plain ASCII.
- **Using a digit's code as its value.** `'7' as u32` is 55. Subtract `'0' as u32` to get 7.
````

## Practice

The **Prepare the sandbox for this task** button makes each task's project in
`~/lab/how-computers-store-data`, if it is not there already. **Open in the editor** opens it in VS Code.

```task
id: fix-digit-values
title: What a digit is worth
goal: |
  `~/lab/how-computers-store-data/digit_values` should print what each digit character from `'0'` to `'9'` is worth, but it prints their codes: `0 is worth 48` and so on. Fix it so that it prints `0 is worth 0`, `1 is worth 1`, up to `9 is worth 9`, one per line, with no warnings.
hints:
  - "The digits' codes start at 48, the code of `'0'`."
  - "`digit as u32 - '0' as u32`"
folder: /home/learner/lab/how-computers-store-data/digit_values
setup: |
  @include shared/characters-as-numbers.sh
checks:
  - name: The program prints each digit's value
    run: sy-run /home/learner/lab/how-computers-store-data/digit_values
    expect: |-
      0 is worth 0
      1 is worth 1
      2 is worth 2
      3 is worth 3
      4 is worth 4
      5 is worth 5
      6 is worth 6
      7 is worth 7
      8 is worth 8
      9 is worth 9
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/digit_values
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/digit_values
  cat > src/main.rs <<'RS'
  fn main() {
      // what each digit character is worth, for adding up the digits of a code
      for digit in '0'..='9' {
          let value = digit as u32 - '0' as u32;
          println!("{digit} is worth {value}");
      }
  }
  RS
  cargo run
```

```task
id: finish-caesar-shift
title: A secret code from Roman times
goal: |
  Julius Caesar is said to have hidden messages by moving every letter three places along the alphabet, so `A` became `D`, and `X` went round to `A`. In `~/lab/how-computers-store-data/caesar`, finish `shift`: it gets a capital letter from `A` to `Z` and a number of places `by`, from 0 to 25, and returns the letter that many places on, going round from `Z` back to `A`. When it is right, the program prints `A shifted by 3 is D`, `X shifted by 3 is A`, `Z shifted by 1 is A`, `M shifted by 13 is Z` and `H shifted by 0 is H`, with no warnings.
hints:
  - "`letter as u8 - b'A'` is the letter's place in the alphabet, from 0 for `A` to 25 for `Z`."
  - "Add `by` and keep the remainder by 26 with `%`, so that 26 goes round to 0."
  - "`char::from(b'A' + moved)` turns a place back into a capital letter."
folder: /home/learner/lab/how-computers-store-data/caesar
setup: |
  @include shared/characters-as-numbers.sh
checks:
  - name: The program shifts each letter, going round after Z
    run: sy-run /home/learner/lab/how-computers-store-data/caesar
    expect: |-
      A shifted by 3 is D
      X shifted by 3 is A
      Z shifted by 1 is A
      M shifted by 13 is Z
      H shifted by 0 is H
  - name: The placeholder todo!() is gone
    run: grep -c 'todo!' /home/learner/lab/how-computers-store-data/caesar/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/caesar
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/caesar
  cat > src/main.rs <<'RS'
  fn main() {
      show('A', 3);
      show('X', 3);
      show('Z', 1);
      show('M', 13);
      show('H', 0);
  }

  fn show(letter: char, by: u8) {
      println!("{letter} shifted by {by} is {}", shift(letter, by));
  }

  // moves a capital letter `by` places along the alphabet, going round from Z back to A
  fn shift(letter: char, by: u8) -> char {
      let place = letter as u8 - b'A';
      let moved = (place + by) % 26;
      char::from(b'A' + moved)
  }
  RS
  cargo run
```

```task
id: finish-to-upper
title: Capitals by arithmetic
goal: |
  In `~/lab/how-computers-store-data/upper`, finish `to_upper` with the 32 between small letters and capitals: it returns the capital of a small letter from `a` to `z`, and any other character as it is. Do it with arithmetic, not with Rust's ready-made `to_ascii_uppercase` or `to_uppercase`, which the checks look for. When it is right, the program prints `a -> A`, `q -> Q`, `z -> Z`, `Q -> Q`, `7 -> 7` and `é -> é`, one per line, with no warnings.
hints:
  - "First ask whether `c` is a small letter: `c >= 'a' && c <= 'z'`."
  - "For a small letter, `char::from(c as u8 - 32)`. For anything else, give back `c`."
  - "Why check first? `'7' as u8 - 32` is 23, a control character, not a capital 7."
folder: /home/learner/lab/how-computers-store-data/upper
setup: |
  @include shared/characters-as-numbers.sh
checks:
  - name: The program makes small letters capitals and leaves the rest alone
    run: sy-run /home/learner/lab/how-computers-store-data/upper
    expect: |-
      a -> A
      q -> Q
      z -> Z
      Q -> Q
      7 -> 7
      é -> é
  - name: The placeholder is gone, and no ready-made method does the work
    run: |
      grep -c 'todo!' /home/learner/lab/how-computers-store-data/upper/src/main.rs
      grep -c -E 'to_ascii_uppercase|to_uppercase' /home/learner/lab/how-computers-store-data/upper/src/main.rs
    expect: |-
      0
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/upper
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/upper
  cat > src/main.rs <<'RS'
  fn main() {
      show('a');
      show('q');
      show('z');
      show('Q');
      show('7');
      show('é');
  }

  fn show(c: char) {
      println!("{c} -> {}", to_upper(c));
  }

  // the capital of a small letter from a to z; any other character comes back as it is
  fn to_upper(c: char) -> char {
      if c >= 'a' && c <= 'z' {
          char::from(c as u8 - 32)
      } else {
          c
      }
  }
  RS
  cargo run
```

## Words from this lesson

- **character code**: a table that gives every character a number, so text can be stored as numbers.
- **ASCII**: the 1963 character code for English: 128 characters, numbered 0 to 127.
- **control character**: a code that means an action, such as 10 for a new line, rather than a sign.
- **Unicode**: the character code for every writing system, whose first 128 codes are ASCII's.
- **code point**: a character's number in Unicode, written `U+` and hex digits, such as U+20AC for `€`.
- **`char::from`**: turns a `u8` code into the `char` it stands for.
- **byte literal**: an ASCII character's code written as a `u8`, such as `b'A'` for 65.
- **escape**: a backslash code for a character, such as `'\n'` for a new line or `'\u{20AC}'` for U+20AC.
