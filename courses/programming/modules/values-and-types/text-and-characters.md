---
id: text-and-characters
title: Text and characters
summary: "Text in double quotes is a string, and one symbol in single quotes is a character. This lesson writes both, puts quotes, new lines and backslashes inside text with escape sequences, and reads the errors that come from mixing up the two kinds of quotes."
minutes: 25
objectives:
  - Write text as a string literal and a single symbol as a char literal, and tell the two apart
  - Put quotes, new lines, tabs and backslashes inside text with escape sequences
  - Read the compiler's errors for text with the wrong quotes, or quotes left unclosed
sources:
  - title: The Rust Programming Language, Data Types, The Character Type
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html
  - title: The Rust Reference, Tokens, Character and string literals
    url: https://doc.rust-lang.org/reference/tokens.html
  - title: Primitive type char
    url: https://doc.rust-lang.org/std/primitive.char.html
resources:
  - title: The Rust Reference, Textual types
    url: https://doc.rust-lang.org/reference/types/textual.html
    kind: reference
    note: "What a `char` and a `str` are, in two short paragraphs."
  - title: Primitive type str
    url: https://doc.rust-lang.org/std/primitive.str.html
    kind: reference
    note: "Everything you can ask a piece of text, for when you reach [[text]]."
---

## Titles and shelf letters

A library catalogue prints titles, such as *Moby Dick*, and next to each a shelf, such as F. A title is any amount of
text: one word, five words, or none. A shelf is always exactly one letter. Rust has a type for each, and it tells
them apart by their quotes.

## Strings and characters

A **character** is one symbol: a letter, a digit, a space, a punctuation mark, a letter from any alphabet, or a
symbol such as ☕. A **string** is text: any number of characters in a row, from none at all to a whole book.

In Rust:

- A **string literal** is text in **double quotes**: `"Moby Dick"`. Its type is `&str`.
- A **char literal** is exactly one character in **single quotes**: `'F'`. Its type is `char`.

```text
 "Moby Dick"                                'F'
 +---+---+---+---+---+---+---+---+---+     +---+
 | M | o | b | y |   | D | i | c | k |     | F |
 +---+---+---+---+---+---+---+---+---+     +---+
  a string: 9 characters in a row          a char: exactly one
```

The space in the middle of `Moby Dick` is a character too. And `""`, two double quotes with nothing between them, is
the **empty string**: text with no characters in it, like a blank line on a form.

## Strings and characters in Rust

Make this lesson's project:

```console runnable
$ mkdir -p ~/lab/values-and-types
$ cd ~/lab/values-and-types
$ cargo new text
    Creating binary (application) `text` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd text
```

Put this in `src/main.rs`:

```rust
fn main() {
    println!("{}", "Moby Dick");
    println!("{}", 'M');
    println!("{} {} {} {}", 'é', 'ß', 'Ж', '☕');
    println!("{:?} {:?} {:?}", 7, '7', "7");
    println!("[{}]", "");
}
```

```console runnable
$ cargo run
   Compiling text v0.1.0 (/home/learner/lab/values-and-types/text)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/text`
Moby Dick
M
é ß Ж ☕
7 '7' "7"
[]
```

- A string and a char both print as the characters in them, without quotes.
- A `char` is not only the letters on an English keyboard. Rust's characters come from **Unicode**, a worldwide list
  that gives a number to every character of every writing system, and to symbols such as ☕. [[how-computers-store-data]]
  shows those numbers, and [[text]] shows what they mean for strings.
- The debug view shows three different values: the number `7`, the character `'7'`, and the text `"7"`. Only the
  first is a number you could count with.
- The empty string prints nothing, so the brackets around it touch.

Every program after this one in the lesson goes into `src/main.rs` in place of the one before: replace everything in
the file, save, and run `cargo run`.

A string can hold a single character too: `"F"` is text that happens to be one letter long. It prints the same as
`'F'`, but it is a `&str`, not a `char`, and Rust keeps the two apart. Use `char` when a value is always exactly one
character, such as a shelf letter or a grade, and a string for anything else.

## Escape sequences

Text in double quotes ends at the next double quote. So how do you print a quote? Try a library note:

```rust
fn main() {
    println!("Note: "Return by Friday"");
}
```

```console runnable
$ cargo run
   Compiling text v0.1.0 (/home/learner/lab/values-and-types/text)
error: prefix `Friday` is unknown
 --> src/main.rs:2:32
  |
2 |     println!("Note: "Return by Friday"");
  |                                ^^^^^^ unknown prefix
  |
  = note: prefixed identifiers and literals are reserved since Rust 2021
help: consider inserting whitespace here
  |
2 |     println!("Note: "Return by Friday "");
  |                                      +

error: expected `,`, found `by`
 --> src/main.rs:2:29
  |
2 |     println!("Note: "Return by Friday"");
  |                             ^^ expected `,`

error: could not compile `text` (bin "text") due to 2 previous errors
```

These errors are confusing, and for a good reason: the compiler is confused too. It read `"Note: "` as the whole
text, then found the words `Return by Friday` sitting outside any quotes, which is not Rust. The first error is about
`Friday"`, a word stuck to a quote, which Rust saves for future use (a **prefix**). The second says that after the
text, it expected a comma. When errors make no sense, look for a quote that ends text too early.

The fix is an **escape sequence**: a backslash, `\`, followed by a character, which together stand for one character
that would otherwise be hard to write. The ones you will use:

| Write | You get |
| --- | --- |
| `\"` | a double quote, inside a string |
| `\'` | a single quote, inside a char: `'\''` |
| `\n` | a **new line**: the text goes on at the start of the next line |
| `\t` | a **tab**: a jump to the next column |
| `\\` | one backslash |

Here is the library note again, with its quotes escaped, and the other escapes beside it:

```rust
fn main() {
    println!("Note: \"Return by Friday\"");
    println!("Shelf:\tF");
    println!("Line one\nLine two");
    println!("A backslash: \\");
    println!("{}", '\'');
}
```

```console runnable
$ cargo run
   Compiling text v0.1.0 (/home/learner/lab/values-and-types/text)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/text`
Note: "Return by Friday"
Shelf:	F
Line one
Line two
A backslash: \
'
```

- `\"` printed a plain `"`, and the text went on after it.
- `\t` jumped to the next tab column, the way the Tab key does in a document.
- `\n` broke one `println!` into two lines of output. `println!` itself adds a `\n` at the end of everything it
  prints; that is the difference from `print!`, which you met in [[what-programming-is]].
- `\\` printed one backslash. A single `\` always starts an escape sequence, so a real backslash needs two.

The escape sequence is two characters in your code, but one character in the value.

## Raw strings

Some text is full of backslashes, such as a Windows folder, `C:\Books\Fiction`. Doubling each one works, and so does
a **raw string**: an `r` in front of the opening quote, a prefix Rust does know, which turns escapes off, so every
backslash stays as it is.

```rust
fn main() {
    println!("{}", r"Scanned to: C:\Books\Fiction");
    println!("{}", "Scanned to: C:\\Books\\Fiction");
}
```

```console runnable
$ cargo run
   Compiling text v0.1.0 (/home/learner/lab/values-and-types/text)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/text`
Scanned to: C:\Books\Fiction
Scanned to: C:\Books\Fiction
```

Both print the same text. Without the `r` or the doubling, `\B` and `\F` would be escapes that do not exist, and the
compiler says so (see the mistakes below).

## The wrong quotes

A char holds exactly one character, so a title in single quotes does not build:

```rust
fn main() {
    println!("{}", 'Dune');
}
```

```console runnable
$ cargo run
   Compiling text v0.1.0 (/home/learner/lab/values-and-types/text)
error: character literal may only contain one codepoint
 --> src/main.rs:2:20
  |
2 |     println!("{}", 'Dune');
  |                    ^^^^^^
  |
help: if you meant to write a string literal, use double quotes
  |
2 -     println!("{}", 'Dune');
2 +     println!("{}", "Dune");
  |

error: could not compile `text` (bin "text") due to 1 previous error
```

A **codepoint** is Unicode's word for one character's number, so "may only contain one codepoint" means "may only
contain one character". The help shows the fix as a before-and-after: the line marked `-` is yours, and the line
marked `+` is what it would become, `"Dune"` in double quotes. Many errors end with a help like this one, and it is
usually the fix.

What you cannot do with text yet: join two strings into one, or change the text inside one. Those need the second
text type, `String`, which [[text]] introduces along with counting, splitting and searching text.

## Check yourself

```quiz
id: which-is-char
question: "Which of these is a `char`?"
options:
  - text: "`'a'`"
    correct: true
  - text: "`\"a\"`"
    why: "Double quotes make a string, even with one character in it."
  - text: "`'ab'`"
    why: "A char holds exactly one character; this is the error \"character literal may only contain one codepoint\"."
explain: "Single quotes and exactly one character make a `char`."
```

```quiz
id: debug-char
question: "What does `println!(\"{} and {:?}\", \"F\", 'F');` print?"
options:
  - text: "`F and 'F'`"
    correct: true
  - text: "`\"F\" and 'F'`"
    why: "The first placeholder is `{}`, which prints text without its quotes."
  - text: "`F and F`"
    why: "The second placeholder is the debug view, which shows a char's single quotes."
explain: "`{}` prints only the characters; `{:?}` shows the quotes too, and with them the type."
```

```quiz
id: new-line-escape
question: "How many lines does `println!(\"one\\ntwo\\nthree\");` print?"
options:
  - text: "3"
    correct: true
  - text: "1"
    why: "Each `\\n` in the text starts a new line."
  - text: "2"
    why: "There are two `\\n`, and they make three lines: one before, one between, one after."
explain: "`\\n` is one character, a new line. The `\\` and `n` together stand for it."
```

```quiz
id: escaped-quotes
question: "What does `println!(\"She said \\\"hi\\\"\");` print?"
options:
  - text: "`She said \"hi\"`"
    correct: true
  - text: "`She said \\\"hi\\\"`"
    why: "The backslashes are part of the escape sequences; only the quotes are printed."
  - text: It does not build
    why: "With the backslashes, the inner quotes do not end the text."
explain: "`\\\"` stands for a double quote inside a string."
```

```quiz
id: empty-string-debug
question: "What does `println!(\"{:?}\", \"\");` print?"
options:
  - text: "`\"\"`, two double quotes"
    correct: true
  - text: Nothing, an empty line
    why: "That is what `{}` prints. The debug view shows the quotes, even with nothing between them."
  - text: It does not build
    why: "`\"\"` is a valid string: the empty string."
explain: "The debug view makes the empty string visible, which `{}` cannot."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their projects in `~/lab/values-and-types`, if they
are not there: `library_card` and `parcel_label`.

```task
id: fix-library-card
title: Fix the library card
goal: |
  `~/lab/values-and-types/library_card` prints a catalogue card, but it has four mistakes with quotes. Fix it so that it prints `Dune`, `Shelf: H`, `Note: "Return by Friday"` and `Scanned to: C:\Books\Fiction` on four lines, with no warnings. The shelf is one letter, so make it a `char`.
hints:
  - "A title is text, so it goes in double quotes."
  - "A char is one character in single quotes: `'H'`."
  - "Inside a string, a double quote is written `\\\"` and a backslash `\\\\`. Or make the last string raw, with an `r` before its opening quote."
folder: /home/learner/lab/values-and-types/library_card
setup: |
  @include shared/text.sh
checks:
  - name: The program prints the four lines of the card
    run: sy-run /home/learner/lab/values-and-types/library_card
    expect: |-
      Dune
      Shelf: H
      Note: "Return by Friday"
      Scanned to: C:\Books\Fiction
  - name: The shelf is the char 'H'
    run: grep -c "'H'" /home/learner/lab/values-and-types/library_card/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/values-and-types/library_card
    expect: no warnings
solution: |
  cd /home/learner/lab/values-and-types/library_card
  cat > src/main.rs <<'RS'
  fn main() {
      println!("{}", "Dune");
      println!("Shelf: {}", 'H');
      println!("Note: \"Return by Friday\"");
      println!("Scanned to: C:\\Books\\Fiction");
  }
  RS
  cargo run
```

```task
id: label-in-one-line
title: A label from one println
goal: |
  `~/lab/values-and-types/parcel_label` prints a parcel label with three `println!` lines. Add a fourth line, `Handle with care`, and print all four lines with a single `println!`, so that the program prints `To: Sam Lee`, `12 Harbour Road`, `Contents: "glass"` and `Handle with care` on four lines.
hints:
  - "`\\n` inside the text starts a new line."
  - "Keep the `\\\"` around `glass`: the quotes are part of the label."
folder: /home/learner/lab/values-and-types/parcel_label
setup: |
  @include shared/text.sh
checks:
  - name: The program prints the four lines of the label
    run: sy-run /home/learner/lab/values-and-types/parcel_label
    expect: |-
      To: Sam Lee
      12 Harbour Road
      Contents: "glass"
      Handle with care
  - name: src/main.rs has one println
    run: grep -c 'println!' /home/learner/lab/values-and-types/parcel_label/src/main.rs
    expect: "1"
solution: |
  cd /home/learner/lab/values-and-types/parcel_label
  cat > src/main.rs <<'RS'
  fn main() {
      println!("To: Sam Lee\n12 Harbour Road\nContents: \"glass\"\nHandle with care");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Text in single quotes.** `'Dune'` gives error: character literal may only contain one codepoint, and the help shows `"Dune"`. Two words, `'Moby Dick'`, give a stranger pair: error: prefix `Dick` is unknown and error[E0762]: unterminated character literal, both with the same help to use double quotes.
- **A quote inside text, unescaped.** `"Note: "Return by Friday""` ends the text at the second quote, and gives error: prefix `Friday` is unknown and error: expected `,`, found `by`. Write each inner quote as `\"`.
- **A single backslash.** `"C:\Books"` gives error: unknown character escape: `B`, with a help that suggests a raw string, `r"C:\Books"`. Or double it: `"C:\\Books"`.
- **A quote left open.** `"Moby Dick);` with no closing quote gives error[E0765]: unterminated double quote string, which points at the opening quote and runs to the end of the file. Look for the quote that has no partner.
- **An empty char.** `''` gives error: empty character literal. A char always holds exactly one character; for a space, write `' '`.
- **Curly quotes copied from a document.** A word processor turns `"Dune"` into `“Dune”`, and `println!("{}", “Dune”);` gives error: unknown start of token: `\u{201c}`, with the help: Unicode characters '“' (Left Double Quotation Mark) and '”' (Right Double Quotation Mark) look like '"' (Quotation Mark), but are not. Rust only knows the straight quotes your keyboard types.
```

## Words from this lesson

- **character**: one symbol, such as a letter, digit, space or ☕.
- **string**: text, any number of characters in a row.
- **string literal**: text in double quotes, of type `&str`.
- **char literal**: exactly one character in single quotes, of type `char`.
- **empty string**: `""`, text with no characters.
- **Unicode**: the worldwide list that gives every character of every writing system a number.
- **codepoint**: Unicode's word for the number of one character, and so for one character.
- **prefix**: a word stuck to the front of a quote, such as the `r` of a raw string; Rust saves the others for later use.
- **escape sequence**: a backslash and a character, such as `\n` or `\"`, that stand for one hard-to-write character.
- **new line** and **tab**: the characters `\n`, which starts a new line, and `\t`, which jumps to the next column.
- **raw string**: a string with an `r` before its quote, `r"..."`, in which backslashes are not escapes.
