---
id: utf-8
title: Bytes and characters
summary: Rust keeps text in UTF-8, where one character takes from one to four bytes. That is why `len` counts bytes, why a string cannot be indexed by position, and why a slice must not cut a character in half. Walk text by character with `chars`, by byte with `bytes`, and ask each character what kind it is.
minutes: 30
objectives:
  - Explain how UTF-8 stores each character in one to four bytes, and why `len` counts bytes
  - Count and walk a string's characters with `chars`, and its bytes with `bytes`
  - Say why `text[0]` does not build and why a byte range that cuts a character panics
  - Test characters with methods such as `is_alphabetic`, `is_uppercase` and `is_ascii_digit`
sources:
  - title: The Rust Programming Language, Storing UTF-8 Encoded Text with Strings
    url: https://doc.rust-lang.org/book/ch08-02-strings.html
  - title: Primitive Type char
    url: https://doc.rust-lang.org/std/primitive.char.html
  - title: Struct std::string::String, UTF-8
    url: https://doc.rust-lang.org/std/string/struct.String.html#utf-8
  - title: Error code E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
resources:
  - title: UTF-8, Wikipedia
    url: https://en.wikipedia.org/wiki/UTF-8
    kind: article
    note: The table of which bytes UTF-8 uses for which numbers, with worked examples.
  - title: Unicode character code charts
    url: https://www.unicode.org/charts/
    kind: reference
    note: Every character Unicode has, by script, with its U+ number.
---

## When "café" has five letters

A café prints its menu on a small sign that holds a fixed number of letters, so the program that prints it counts the letters of every dish. It says "café" has 5. A shop in Tokyo uses the same program, and it says the two characters of 日本 (Japan) are 6. Neither program has a bug in its arithmetic: they are counting **bytes**, and a character is not always one byte. This lesson shows how Rust stores text, so that you count, walk and cut it the right way.

## Characters as numbers, numbers as bytes

In [[how-computers-store-data]] you saw that **Unicode** gives every character a number, its code point, written `U+` and the number in hexadecimal: `a` is U+0061, `é` is U+00E9, `日` is U+65E5. A byte holds a number from 0 to 255, which is far too small for most of those numbers. So text needs a rule for writing each character's number as bytes. Such a rule is an **encoding**, and the one Rust uses for every `String` and `&str` is **UTF-8**.

UTF-8 uses as few bytes as each character needs:

| Character numbers | Bytes in UTF-8 | Examples |
| --- | --- | --- |
| U+0000 to U+007F | 1 | `a` `Z` `7`, the space, every ASCII character |
| U+0080 to U+07FF | 2 | `é` `ü` `ñ` `Ж` `α` |
| U+0800 to U+FFFF | 3 | `日` `本` `€` |
| U+10000 to U+10FFFF | 4 | `🙂` and most other emoji |

The first row is ASCII, so English text in UTF-8 is exactly the same bytes as in ASCII. Here is "café" in memory, one box per byte:

```text
 byte index:    0      1      2      3      4
             +------+------+------+------+------+
 byte (hex): |  63  |  61  |  66  |  c3  |  a9  |
             +------+------+------+------+------+
 character:  |  c   |  a   |  f   |      é      |
             +------+------+------+-------------+
```

Four characters, five bytes. The **byte index** of a byte is its position, counted from 0. `é` starts at index 3 and takes two bytes, 3 and 4, together.

## Counting bytes and characters

This lesson's examples live in their own project:

```console runnable
$ cd ~/lab/text
$ cargo new characters
    Creating binary (application) `characters` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd characters
```

Put each program below in `src/main.rs` and run it in `~/lab/text/characters`:

```rust
fn describe(word: &str) {
    println!("{word}: bytes = {}, characters = {}", word.len(), word.chars().count());
}

fn main() {
    describe("tea");
    describe("café");
    describe("日本");
    describe("🙂");
}
```

```console runnable
$ cargo run
   Compiling characters v0.1.0 (/home/learner/lab/text/characters)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/characters`
tea: bytes = 3, characters = 3
café: bytes = 5, characters = 4
日本: bytes = 6, characters = 2
🙂: bytes = 4, characters = 1
```

- `word.len()` is the number of bytes the text takes. Rust stores text as bytes, and counting them is instant, so that is what `len` gives.
- `word.chars()` hands out the characters of the text one at a time, and `.count()` counts how many it handed out. To do that, it has to read the whole text from the start, since it cannot know where each character ends without looking at its bytes.
- For "tea", every character is one byte and the two numbers agree. As soon as the text has a character outside ASCII, they do not.

Use `len` when you need the size in bytes, and `chars().count()` when you mean "how many characters", such as the letters on a sign.

## Walking a string

`chars()` and `bytes()` can each drive a `for` loop, the way a range did in [[repetition]]. Something that hands out values one at a time like this is an **iterator**; [[functions-as-values]] shows everything else iterators can do.

```rust
fn main() {
    let word = "café";

    for c in word.chars() {
        println!("{c}: number U+{:04X}, UTF-8 bytes: {}", c as u32, c.len_utf8());
    }

    for b in word.bytes() {
        print!("{b:02x} ");
    }
    println!();
}
```

```console runnable
$ cargo run
   Compiling characters v0.1.0 (/home/learner/lab/text/characters)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/characters`
c: number U+0063, UTF-8 bytes: 1
a: number U+0061, UTF-8 bytes: 1
f: number U+0066, UTF-8 bytes: 1
é: number U+00E9, UTF-8 bytes: 2
63 61 66 c3 a9 
```

- `for c in word.chars()` runs the loop once per character, with `c` a `char`. A `char` value always has room for any character, whatever its number.
- `c as u32` turns the character into its Unicode number, as in [[how-computers-store-data]]. `{:04X}` prints that number in hexadecimal with capital letters, padded with zeros to four digits, so it reads like the `U+` numbers in Unicode's charts.
- `c.len_utf8()` is how many bytes that character takes in UTF-8.
- `for b in word.bytes()` runs once per byte, with `b` a `u8`, a number from 0 to 255. `{b:02x}` prints it in small hexadecimal with two digits. `é`'s two bytes, `c3 a9`, are what UTF-8 makes of the number E9.
- `print!` is `println!` without the newline at the end, so all the bytes go on one line, and the empty `println!()` after the loop ends that line.

## Why you cannot ask for character number 0

In many languages, `word[0]` gives the first character. In Rust it does not build:

```rust
fn main() {
    let word = "café";
    let first = word[0];
    println!("{first}");
}
```

```console runnable
$ cargo run
   Compiling characters v0.1.0 (/home/learner/lab/text/characters)
error[E0277]: the type `str` cannot be indexed by `{integer}`
   --> src/main.rs:3:22
    |
  3 |     let first = word[0];
    |                      ^ string indices are ranges of `usize`
    |
    = help: the trait `SliceIndex<str>` is not implemented for `{integer}`
    = note: you can use `.chars().nth()` or `.bytes().nth()`
            for more information, see chapter 8 in The Book: <https://doc.rust-lang.org/book/ch08-02-strings.html#indexing-into-strings>
help: `usize` implements trait `SliceIndex<T>`
   --> /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/index.rs:179:1
    |
179 | const unsafe impl<T> SliceIndex<[T]> for usize {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SliceIndex<[T]>`
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/bstr/traits.rs:197:1
    |
197 | unsafe impl SliceIndex<ByteStr> for usize {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SliceIndex<ByteStr>`
    = note: required for `str` to implement `Index<{integer}>`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `characters` (bin "characters") due to 1 previous error
```

Only the first lines matter here. "the type `str` cannot be indexed by `{integer}`": **indexing** means picking one item by its position, with square brackets, and a string does not allow it with a single number. (`str` is the text itself, the thing a `&str` looks at.) The arrow's label, "string indices are ranges of `usize`", says what it does allow, which the next section shows. The note links to the Book's page about exactly this. The `help:` part after it points into the source of Rust's own standard library, and you can skip it.

Why does Rust refuse? A position could mean a byte or a character. Byte 4 of "café" is half of `é`, which is not a character at all. And character 3 cannot be found without reading every byte before it, so a `[3]` that looks instant would quietly read the whole string. Rust would rather you say what you mean: walk `chars()` and count.

## Slicing by bytes

A range of byte indexes in the brackets gives a **slice**: a `&str` that looks at part of the text. The range is written as in a `for` loop, `start..end`, from `start` up to but not including `end`:

```rust
fn main() {
    let word = "café";
    println!("{}", &word[0..3]);
    println!("{}", &word[3..5]);
    println!("{}", &word[0..4]);
}
```

```console runnable
$ cargo run
   Compiling characters v0.1.0 (/home/learner/lab/text/characters)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/characters`
caf
é

thread 'main' (26316) panicked at src/main.rs:5:25:
end byte index 4 is not a char boundary; it is inside 'é' (bytes 3..5 of string)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `&word[0..3]` is bytes 0, 1 and 2: "caf".
- `&word[3..5]` is bytes 3 and 4: the two bytes of "é".
- `&word[0..4]` would end in the middle of `é`, and that is not text. The program builds, because the compiler cannot know what text a variable will hold, but it **panics** when it runs, the way [[errors-and-debugging]] showed: it stops with a message. A **char boundary** is a byte index where a character starts, or the very end of the text, and a slice may only begin and end on one. "not a char boundary" says the cut falls inside a character, and the message names the character and its bytes. (The number after `thread 'main'` changes from run to run.)

```figure text-cafe-char-boundaries
`&word[0..3]` and `&word[3..5]` start and end where a character starts or at the end, but `&word[0..4]` ends between the two bytes of `é`, so it panics.
```

A slice by bytes is safe when you know where each character starts, for example in text you know is ASCII, or at a position that a search returned (the Searching and changing text lesson does that). To take characters, walk `chars()`.

## Asking a character what it is

A `char` has methods that answer questions about it with `true` or `false`. Counting with them is the counting loop from [[repetition]]:

```rust
fn main() {
    let name = "Zoë Ångström, 1985";
    let mut letters = 0;
    let mut capitals = 0;
    let mut digits = 0;
    let mut spaces = 0;

    for c in name.chars() {
        if c.is_alphabetic() {
            letters += 1;
        }
        if c.is_uppercase() {
            capitals += 1;
        }
        if c.is_ascii_digit() {
            digits += 1;
        }
        if c.is_whitespace() {
            spaces += 1;
        }
    }

    println!("letters: {letters}, capitals: {capitals}, digits: {digits}, spaces: {spaces}");
    println!("characters: {}, bytes: {}", name.chars().count(), name.len());
}
```

```console runnable
$ cargo run
   Compiling characters v0.1.0 (/home/learner/lab/text/characters)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/characters`
letters: 11, capitals: 2, digits: 4, spaces: 2
characters: 18, bytes: 21
```

- `is_alphabetic()` is true for a letter in any alphabet: `ë`, `Å` and `ö` count, as would `Ж` or `日`.
- `is_uppercase()` is true for a capital letter: `Z` and `Å`.
- `is_ascii_digit()` is true for `0` to `9`.
- `is_whitespace()` is true for a space, a tab or a newline.
- The last line shows the gap again: three of the 18 characters take two bytes each, so the text is 21 bytes.

## Check yourself

```rust
fn main() {
    let word = "naïve";
    println!("{} {}", word.len(), word.chars().count());
}
```

```quiz
id: predict-naive
question: What does this program print?
options:
  - text: "`6 5`"
    correct: true
  - text: "`5 5`"
    why: "`len` counts bytes, and `ï` takes two of them."
  - text: "`5 6`"
    why: "The first number is `len`, the bytes, which is the larger one here."
explain: "\"naïve\" has 5 characters, and `ï` (U+00EF) takes 2 bytes in UTF-8, so it is 6 bytes."
```

```rust
fn main() {
    let mut count = 0;
    for c in "Ada Lovelace".chars() {
        if c.is_uppercase() {
            count += 1;
        }
    }
    println!("{count}");
}
```

```quiz
id: predict-capitals
question: What does this program print?
options:
  - text: "`2`"
    correct: true
  - text: "`12`"
    why: "That is every character. The `if` adds 1 only for capital letters."
  - text: "`1`"
    why: "Both `A` and `L` are capitals."
explain: "The loop looks at all 12 characters, and only `A` and `L` are upper case."
```

```rust
fn main() {
    for b in "hé".bytes() {
        print!("{b} ");
    }
    println!();
}
```

```quiz
id: predict-bytes
question: "What does this program print? (`h` is 104, and `é` is the two bytes `c3 a9` in hexadecimal.)"
options:
  - text: "`104 195 169`"
    correct: true
  - text: "`104 233`"
    why: "233 is `é`'s Unicode number, E9. `bytes()` hands out the bytes UTF-8 stores, and there are two of them."
  - text: "`h é`"
    why: "`bytes()` hands out numbers, each a `u8`, not characters."
explain: "c3 is 195 and a9 is 169 in decimal. `{b}` prints each byte as a decimal number."
```

```rust
fn main() {
    let city = "Zürich";
    println!("{}", &city[0..3]);
}
```

```quiz
id: predict-slice
question: What does this program print?
options:
  - text: "`Zü`"
    correct: true
  - text: "`Zür`"
    why: "The range counts bytes, not characters, and `ü` takes two of them."
  - text: It panics, because byte 3 is inside a character
    why: "`Z` is byte 0 and `ü` is bytes 1 and 2, so byte 3 is where `r` starts: a boundary."
explain: "Bytes 0 to 2 are `Z` and the two bytes of `ü`. A slice must start and end on a character boundary, and this one does."
```

```quiz
id: why-no-index
question: "Why does `let first = word[0];` not build when `word` is a `&str`?"
options:
  - text: A position in UTF-8 text could fall inside a character, and finding the nth character means reading from the start
    correct: true
  - text: Strings in Rust start counting at 1
    why: "Positions start at 0 everywhere in Rust. The problem is what a single number would mean."
  - text: "`word` would need to be a `String`"
    why: "A `String` cannot be indexed by a number either."
explain: "Rust allows a byte range, `&word[0..1]`, which panics if it cuts a character; for characters, walk `chars()`."
```

## Practice

The **Prepare the sandbox for this task** button makes `~/lab/text/badge`, a library, and `~/lab/text/city_codes`, a program, if they are not there yet.

```task
id: badge-fits
title: Does the name fit on the badge?
goal: |
  A conference prints name badges with room for 8 characters. `fits_on_badge` in `~/lab/text/badge/src/lib.rs` decides whether a name fits, and it is wrong for names like "Zoë Åsa", which has 7 characters but 9 bytes. Fix it so that it counts characters, not bytes: `true` for a name of 8 characters or fewer, `false` for a longer one, in any language. The build must have no warnings.
hints:
  - "`len()` counts bytes. What counts characters?"
  - "`name.chars().count()` is the number of characters."
folder: /home/learner/lab/text/badge
setup: |
  @include shared/utf8.sh
checks:
  - name: Short and long names in plain English letters
    run: |
      sy-test /home/learner/lab/text/badge <<'RS'
      use badge::fits_on_badge;
      #[test]
      fn ascii() { assert!(fits_on_badge("Ada")); assert!(fits_on_badge("Margaret")); assert!(!fits_on_badge("Bartholomew")); }
      RS
    expect: ok
  - name: Names with accents count each letter once
    run: |
      sy-test /home/learner/lab/text/badge <<'RS'
      use badge::fits_on_badge;
      #[test]
      fn accents() { assert!(fits_on_badge("Zoë Åsa")); assert!(fits_on_badge("Søren Kø")); assert!(!fits_on_badge("Jürgen Müller")); }
      RS
    expect: ok
  - name: Names in other scripts
    run: |
      sy-test /home/learner/lab/text/badge <<'RS'
      use badge::fits_on_badge;
      #[test]
      fn scripts() { assert!(fits_on_badge("李小龍")); assert!(fits_on_badge("Дмитрий")); assert!(!fits_on_badge("Αλέξανδρος")); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/badge
    expect: no warnings
solution: |
  cd /home/learner/lab/text/badge
  cat > src/lib.rs <<'RS'
  // A name badge has room for 8 characters.
  pub fn fits_on_badge(name: &str) -> bool {
      name.chars().count() <= 8
  }
  RS
  cargo build
```

```task
id: city-codes
title: Three-character city codes
goal: |
  `~/lab/text/city_codes` should print a code made of the first three characters of each city's name. It takes the first three bytes instead, so "Zürich" comes out as "Zü", and "Москва" (Moscow) makes it panic. Change `print_code` so that it takes characters, and the program prints exactly these four lines, with no warnings:

  ```text
  Osl
  Zür
  Мос
  東京都
  ```
hints:
  - "Walk the city's characters with `for c in city.chars()`, and count how many you have printed in a `mut` counter."
  - "Print each character with `print!(\"{c}\")`, leave the loop with `break` once the counter is 3, and end the line with `println!()` after the loop."
folder: /home/learner/lab/text/city_codes
setup: |
  @include shared/utf8.sh
checks:
  - name: The program prints the four codes
    run: sy-run /home/learner/lab/text/city_codes
    expect: |-
      Osl
      Zür
      Мос
      東京都
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/city_codes
    expect: no warnings
solution: |
  cd /home/learner/lab/text/city_codes
  cat > src/main.rs <<'RS'
  // prints a three-character code for a city
  fn print_code(city: &str) {
      let mut taken = 0;
      for c in city.chars() {
          if taken == 3 {
              break;
          }
          print!("{c}");
          taken += 1;
      }
      println!();
  }

  fn main() {
      print_code("Oslo");
      print_code("Zürich");
      print_code("Москва");
      print_code("東京都");
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **Using `len` as the number of characters.** It is the number of bytes. For text that may hold any character, count with `chars().count()`.
- **Indexing a string with a number.** `word[0]` does not build:

  ```text
  error[E0277]: the type `str` cannot be indexed by `{integer}`
    3 |     let first = word[0];
      |                      ^ string indices are ranges of `usize`
  ```

  Walk `chars()` instead, and stop at the one you want.
- **Slicing through the middle of a character.** The program builds and then panics:

  ```text
  end byte index 4 is not a char boundary; it is inside 'é' (bytes 3..5 of string)
  ```

  Byte ranges are only safe at positions you know are boundaries. Tests with plain English words will never find this bug, so test with words like "café" and "日本" too.
- **Thinking a `char` is a byte.** A `char` holds any character; a `u8` from `bytes()` holds one byte, which may be only part of a character.
````

## Words from this lesson

- **byte**: eight bits, a number from 0 to 255; text is stored as bytes.
- **Unicode**: the standard that gives every character a number, written like U+00E9.
- **encoding**: a rule for writing characters' numbers as bytes.
- **UTF-8**: the encoding Rust uses for all text, with one to four bytes per character.
- **byte index**: the position of a byte in a string, counted from 0.
- **iterator**: something that hands out values one at a time, such as `chars()` or `bytes()`, which a `for` loop can walk.
- **indexing**: picking one item by its position with square brackets; a string does not allow it with a single number.
- **slice**: a `&str` that looks at part of a string, taken with a byte range, such as `&word[0..3]`.
- **char boundary**: a byte index where a character starts, or the end of the text; the only places a slice may begin or end.
- **panic**: the program stopping while it runs, with a message saying why.
