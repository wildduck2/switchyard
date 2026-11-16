---
id: splitting-and-trimming
title: Splitting and trimming
summary: Real text arrives with extra spaces and many values run together. Cut the spaces off its edges with `trim`, break it into words with `split_whitespace`, into lines with `lines` and into fields with `split`, and walk the pieces with a `for` loop.
minutes: 30
objectives:
  - Remove spaces, tabs and newlines from the edges of text with `trim`, `trim_start` and `trim_end`
  - Break text into words with `split_whitespace` and into lines with `lines`
  - Break a line into fields with `split`, pick a field by counting, and say why `split(' ')` gives empty pieces
sources:
  - title: Primitive Type str, method trim
    url: https://doc.rust-lang.org/std/primitive.str.html#method.trim
  - title: Primitive Type str, method split
    url: https://doc.rust-lang.org/std/primitive.str.html#method.split
  - title: Primitive Type str, method split_whitespace
    url: https://doc.rust-lang.org/std/primitive.str.html#method.split_whitespace
  - title: Primitive Type str, method lines
    url: https://doc.rust-lang.org/std/primitive.str.html#method.lines
resources:
  - title: The Rust Programming Language, Methods for Iterating Over Strings
    url: https://doc.rust-lang.org/book/ch08-02-strings.html#methods-for-iterating-over-strings
    kind: book
    note: The Book's short section on walking a string by character and by byte.
  - title: Comma-separated values, Wikipedia
    url: https://en.wikipedia.org/wiki/Comma-separated_values
    kind: article
    note: The CSV format behind most data with fields split by commas, and its tricky cases.
---

## Text that arrives in one piece

A thermometer records the day, the temperature and the weather, and someone pastes a week of it into your program as text:

```text
Mon, 12.5, sunny
Tue, 14.0, cloudy
Wed,  9.5 , rain
```

To work with it, the program has to break it into lines, break each line into **fields**, the separate values in it (the day, the reading, the weather), and cut off the spaces that someone's typing left around them. These three jobs, trimming, splitting into lines and splitting into fields, come first in almost every program that reads text made by people.

## Trimming the edges

**Whitespace** is the characters you cannot see: spaces, tabs and newlines. **`trim`** gives you the text without the whitespace at its start and its end. It does not change the text; it gives back a `&str` that looks at the middle part:

```text
 typed:          "   apples  \n"
                     ^^^^^^
 typed.trim():   looks at just these six letters; typed is unchanged
```

Make this lesson's project:

```console runnable
$ cd ~/lab/text
$ cargo new splitting
    Creating binary (application) `splitting` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd splitting
```

Put each program below in `src/main.rs` and run it in `~/lab/text/splitting`:

```rust
fn main() {
    let typed = "   apples  \n";

    println!("[{typed}]");
    println!("[{}]", typed.trim());
    println!("[{}]", typed.trim_start());
    println!("[{}]", typed.trim_end());
    println!("[{}]", "**SALE**".trim_matches('*'));
}
```

```console runnable
$ cargo run
   Compiling splitting v0.1.0 (/home/learner/lab/text/splitting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/splitting`
[   apples  
]
[apples]
[apples  
]
[   apples]
[SALE]
```

- The brackets show where each piece of text starts and ends. The first print shows `typed` as it is: three spaces, "apples", two spaces and a newline, which puts the `]` on the next line.
- `trim()` takes whitespace off both ends.
- `trim_start()` takes it off the start only, so the spaces and the newline at the end stay.
- `trim_end()` takes it off the end only.
- `trim_matches('*')` trims a character you choose, here the stars, from both ends.

## Breaking text into words

**`split_whitespace`** breaks text into words: the pieces between runs of whitespace, however many spaces there are. Like `chars()` in the Bytes and characters lesson, it is an iterator that a `for` loop can walk, and each piece it hands out is a `&str` looking at part of the original text. Nothing is copied.

```rust
fn main() {
    let sentence = "  the quick   brown fox ";

    let mut count = 0;
    for word in sentence.split_whitespace() {
        count += 1;
        println!("word {count}: [{word}]");
    }
    println!("{count} words");

    for piece in sentence.split(' ') {
        print!("[{piece}]");
    }
    println!();
}
```

```console runnable
$ cargo run
   Compiling splitting v0.1.0 (/home/learner/lab/text/splitting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/splitting`
word 1: [the]
word 2: [quick]
word 3: [brown]
word 4: [fox]
4 words
[][][the][quick][][][brown][fox][]
```

- `split_whitespace()` gives the four words and skips every space around them. Counting them is the counter from [[repetition]].
- **`split(' ')`** is different: it cuts at every single space. Two spaces in a row have nothing between them, so that piece is empty, `[]`. The two spaces at the start give two empty pieces, the three between "quick" and "brown" give two, and the space at the end gives one more.

For words typed by people, use `split_whitespace`. `split` is for data where the separator means something, the next section's fields.

## Breaking text into lines

**`lines`** breaks text into lines, at each newline. The newline itself is not part of any line. Text in double quotes may run over several lines of your program, and the line breaks are part of the text:

```rust
fn main() {
    let log = "Mon, 12.5, sunny
Tue, 14.0, cloudy
Wed,  9.5 , rain";

    for line in log.lines() {
        println!("line: [{line}]");
    }
}
```

```console runnable
$ cargo run
   Compiling splitting v0.1.0 (/home/learner/lab/text/splitting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/splitting`
line: [Mon, 12.5, sunny]
line: [Tue, 14.0, cloudy]
line: [Wed,  9.5 , rain]
```

The lines of the literal start at the left edge of the file on purpose. Everything between the quotes is text, spaces too, so a line indented to line up with the code would have those spaces in front:

```rust
fn main() {
    let shelf = "Dune
        Emma";

    for line in shelf.lines() {
        println!("[{line}]");
    }
}
```

```console runnable
$ cargo run
   Compiling splitting v0.1.0 (/home/learner/lab/text/splitting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/splitting`
[Dune]
[        Emma]
```

`trim` on each line would take those spaces off again, which is what you do with text you did not type yourself.

## Breaking a line into fields

**`split(',')`** breaks a line into fields at each comma. The separator can be a `char`, such as `','`, or a `&str`, such as `", "`. To pick out a field, count the pieces as they come and keep the one you want:

```text
 "Wed,  9.5 , rain"
  ---,------,-----
   |     |      field 3: " rain"
   |     field 2: "  9.5 "
   field 1: "Wed"
```

```rust
fn main() {
    let log = "Mon, 12.5, sunny
Tue, 14.0, cloudy
Wed,  9.5 , rain";

    for line in log.lines() {
        let mut column = 0;
        let mut day = "";
        let mut weather = "";

        for field in line.split(',') {
            column += 1;
            if column == 1 {
                day = field.trim();
            }
            if column == 3 {
                weather = field.trim();
            }
        }

        println!("{day}: {weather}");
    }
}
```

```console runnable
$ cargo run
   Compiling splitting v0.1.0 (/home/learner/lab/text/splitting)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/splitting`
Mon: sunny
Tue: cloudy
Wed: rain
```

- The outer loop takes one line at a time. The inner loop takes one field of that line at a time, a loop inside a loop as in [[repetition]].
- `column` counts the fields of the current line. It starts again at 0 for each line, because the `let` is inside the outer loop.
- `day` and `weather` are `mut` variables holding a `&str`. They start as `""`, the **empty string**, and the inner loop sets them when it reaches field 1 and field 3.
- `field.trim()` cuts the spaces around each field, so `" rain"` becomes `"rain"`.

[[lists]] shows how to keep all the fields of a line in a list instead, and pick one by its position.

## Check yourself

```rust
fn main() {
    for piece in "a,,b,".split(',') {
        print!("[{piece}]");
    }
    println!();
}
```

```quiz
id: predict-empty-fields
question: What does this program print?
options:
  - text: "`[a][][b][]`"
    correct: true
  - text: "`[a][b]`"
    why: "`split` keeps the empty pieces: between the two commas, and after the last one."
  - text: "`[a][][b]`"
    why: "There is a piece after the last comma too, and it is empty."
explain: "Three commas make four pieces: \"a\", \"\", \"b\" and \"\"."
```

```rust
fn main() {
    let shelf = "Dune; Emma ;  Ulysses";
    for title in shelf.split(';') {
        print!("[{}]", title.trim());
    }
    println!();
}
```

```quiz
id: predict-trimmed-fields
question: What does this program print?
options:
  - text: "`[Dune][Emma][Ulysses]`"
    correct: true
  - text: "`[Dune][ Emma ][  Ulysses]`"
    why: "Each piece is trimmed before it is printed."
  - text: "`[Dune; Emma ;  Ulysses]`"
    why: "`split(';')` cuts the text at each semicolon."
explain: "The line splits into three fields at the semicolons, and `trim` takes the spaces off each."
```

```rust
fn main() {
    let typed = " \t hi there \n";
    println!("[{}]", typed.trim());
}
```

```quiz
id: predict-trim
question: "What does this program print? (`\\t` is a tab, and `\\n` a newline.)"
options:
  - text: "`[hi there]`"
    correct: true
  - text: "`[hithere]`"
    why: "`trim` only cuts the edges. The space between the words stays."
  - text: "`[\\t hi there]`"
    why: "A tab is whitespace too, and `trim` removes it."
explain: "The space, tab and space at the start and the space and newline at the end are whitespace; the middle is kept."
```

```rust
fn main() {
    let poem = "roses are red
violets are blue";
    let mut lines = 0;
    let mut words = 0;
    for line in poem.lines() {
        lines += 1;
        for _ in line.split_whitespace() {
            words += 1;
        }
    }
    println!("{lines} lines, {words} words");
}
```

```quiz
id: predict-lines-words
question: What does this program print?
options:
  - text: "`2 lines, 6 words`"
    correct: true
  - text: "`1 lines, 6 words`"
    why: "The literal runs over two lines of the program, so the text has a newline in it."
  - text: "`2 lines, 3 words`"
    why: "`words` is not set back to 0 for each line, so it counts the words of both."
explain: "`lines` gives \"roses are red\" and \"violets are blue\", three words each."
```

```quiz
id: trim-changes
question: "`let name = \"  Ada \";` and then a line with just `name.trim();`. What does `name` hold after it?"
options:
  - text: "Still `\"  Ada \"`"
    correct: true
  - text: "`\"Ada\"`"
    why: "`trim` gives back a new `&str` and leaves the text alone. Keep its answer: `let name = name.trim();`."
explain: "The compiler warns about it, too: the result of `trim` \"must be used\"."
```

## Practice

The **Prepare the sandbox for this task** button makes `~/lab/text/word_count`, a program, and `~/lab/text/books`, a library, if they are not there yet.

```task
id: fix-word-count
title: Count the words of a review
goal: |
  `~/lab/text/word_count` prints each word of a book review in brackets, one per line, and then how many there are. It says 17 words, and prints empty brackets and a word with a newline inside it. Fix it so that it prints exactly this, with no warnings:

  ```text
  [A]
  [quiet,]
  [slow]
  [book.]
  [I]
  [loved]
  [every]
  [page]
  [of]
  [it.]
  10 words
  ```

  Leave the review's text as it is.
hints:
  - "`split(' ')` cuts at every single space, so two spaces in a row make an empty piece, and a newline is not a space."
  - "One method breaks text at any run of spaces, tabs and newlines."
folder: /home/learner/lab/text/word_count
setup: |
  @include shared/splitting.sh
checks:
  - name: The program prints the ten words and the count
    run: sy-run /home/learner/lab/text/word_count
    expect: |-
      [A]
      [quiet,]
      [slow]
      [book.]
      [I]
      [loved]
      [every]
      [page]
      [of]
      [it.]
      10 words
  - name: The review's text is unchanged
    run: |
      grep -c -F 'let review = "  A quiet,  slow   book.' /home/learner/lab/text/word_count/src/main.rs
      grep -c -x -F '  I loved every page of it. ";' /home/learner/lab/text/word_count/src/main.rs
    expect: |-
      1
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/word_count
    expect: no warnings
solution: |
  cd /home/learner/lab/text/word_count
  cat > src/main.rs <<'RS'
  fn main() {
      let review = "  A quiet,  slow   book.
    I loved every page of it. ";

      let mut words = 0;
      for word in review.split_whitespace() {
          words += 1;
          println!("[{word}]");
      }
      println!("{words} words");
  }
  RS
  cargo run
```

```task
id: book-author
title: The author of a catalog line
goal: |
  A library exports its catalog as lines of fields separated by semicolons: the title, the author and the year, such as `Dune; Frank Herbert; 1965`. In `~/lab/text/books/src/lib.rs`, finish `author`: it returns the second field of a line, without the spaces around it, or `""` when the line has no second field. For example:

  - `author("Dune; Frank Herbert; 1965")` is `"Frank Herbert"`
  - `author("  Emma ;Jane Austen ; 1815 ")` is `"Jane Austen"`
  - `author("Beowulf")` is `""`

  Replace the `todo!()` with your code. The build must have no warnings.
hints:
  - "Walk the fields with `for field in line.split(';')`, counting them in a `mut` variable."
  - "When the count reaches 2, `return field.trim();` ends the function with that answer. After the loop, return `\"\"`."
folder: /home/learner/lab/text/books
setup: |
  @include shared/splitting.sh
checks:
  - name: The author of a full line
    run: |
      sy-test /home/learner/lab/text/books <<'RS'
      use books::author;
      #[test]
      fn full() { assert_eq!(author("Dune; Frank Herbert; 1965"), "Frank Herbert"); }
      RS
    expect: ok
  - name: Spaces around the fields are trimmed
    run: |
      sy-test /home/learner/lab/text/books <<'RS'
      use books::author;
      #[test]
      fn spaces() { assert_eq!(author("  Emma ;Jane Austen ; 1815 "), "Jane Austen"); assert_eq!(author("Kindred;   Octavia E. Butler"), "Octavia E. Butler"); }
      RS
    expect: ok
  - name: A line with no second field gives the empty string
    run: |
      sy-test /home/learner/lab/text/books <<'RS'
      use books::author;
      #[test]
      fn missing() { assert_eq!(author("Beowulf"), ""); assert_eq!(author(""), ""); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/books
    expect: no warnings
solution: |
  cd /home/learner/lab/text/books
  cat > src/lib.rs <<'RS'
  // The author in a catalog line such as "Dune; Frank Herbert; 1965": the
  // second field without the spaces around it, or "" when there is none.
  pub fn author(line: &str) -> &str {
      let mut column = 0;
      for field in line.split(';') {
          column += 1;
          if column == 2 {
              return field.trim();
          }
      }
      ""
  }
  RS
  cargo build
```

````mistakes Common mistakes
- **Calling `trim` and not keeping the answer.** `trim` changes nothing; it returns the trimmed text. The compiler warns:

  ```text
  warning: unused return value of `core::str::<impl str>::trim` that must be used
  3 |     typed.trim();
    |     ^^^^^^^^^^^^
    = note: this returns the trimmed string as a slice, without modifying the original
  ```

  Keep it in a variable, reusing the name if you like: `let typed = typed.trim();`.
- **Splitting words with `split(' ')`.** Double spaces, tabs and newlines give empty or joined pieces. Use `split_whitespace`.
- **Printing what `split_whitespace` gives back.** It is not text but an iterator, which hands out words one at a time to a loop:

  ```text
  error[E0277]: `SplitWhitespace<'_>` doesn't implement `std::fmt::Display`
  4 |     println!("{words}");
    |               ^^^^^^^ `SplitWhitespace<'_>` cannot be formatted with the default formatter
  ```

  `SplitWhitespace` is the name of that iterator's type (the `<'_>` after it is a detail about borrowing that you can ignore here). Walk it with `for word in ...` and print each word.
- **Indenting the lines of a multi-line literal.** The spaces become part of the text. Start those lines at the left edge, or `trim` each line.
- **Forgetting the empty fields.** `"a,,b".split(',')` has an empty middle field. Code that counts fields must expect them.
````

## Words from this lesson

- **field**: one of the separate values in a line of data, such as the day in `Mon, 12.5, sunny`.
- **whitespace**: the characters you cannot see: spaces, tabs and newlines.
- **`trim`**: gives the text without the whitespace at its start and end; `trim_start` and `trim_end` do one side.
- **`split_whitespace`**: breaks text into words at any run of whitespace.
- **`split`**: breaks text at every place a separator appears, keeping the empty pieces.
- **`lines`**: breaks text into lines at each newline.
- **empty string**: text with no characters in it, `""`.
