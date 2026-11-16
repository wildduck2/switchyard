---
id: what-a-value-is
title: Values and their types
summary: "Every piece of data a program works with is a value, and every value has a type: whole number, decimal, text, character, or true and false. The type says what the value means and what you can do with it, and Rust checks it before your program ever runs."
minutes: 25
objectives:
  - Say what a value is, and give an example of each of the five basic kinds
  - Say what a type is, and name the type of a value from the way it is written
  - Read the compiler's error when a program mixes up two types
sources:
  - title: The Rust Programming Language, Data Types
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html
  - title: Rust by Example, Primitives
    url: https://doc.rust-lang.org/rust-by-example/primitives.html
  - title: Error code E0369
    url: https://doc.rust-lang.org/error_codes/E0369.html
resources:
  - title: Rust by Example, Literals and operators
    url: https://doc.rust-lang.org/rust-by-example/primitives/literals.html
    kind: guide
    note: Every kind of literal from this module on one short page, with a program you can run.
  - title: The Rust Reference, Literal expressions
    url: https://doc.rust-lang.org/reference/expressions/literal-expr.html
    kind: reference
    note: The exact rules for how each kind of value may be written, for when you want the whole story.
---

## A library card

A library keeps a card for every book: its title, its number of pages, its price, the shelf it sits on, and
whether someone has it at the moment. Those five facts are different kinds of thing. The title is words. The
pages are a count. The price has cents. The shelf is one letter. "On loan" is a yes or a no.

You never had to think about that difference on paper. A program does, because a computer stores and handles
each kind in its own way. This lesson names the kinds and shows how Rust keeps them apart.

## Values

A **value** is one piece of data a program works with: the number 310, the text `The Hobbit`, the letter `F`.
Everything a program reads, keeps, compares or prints is made of values.

Most values fall into one of five basic kinds:

| Kind | Examples | What it is for |
| --- | --- | --- |
| Whole number | `310`, `0`, `-12` | counting things: pages, people, seats |
| Decimal number | `8.99`, `36.6`, `-0.5` | measuring things: temperatures, weights, distances |
| Text | `"The Hobbit"`, `"oat milk"` | names, titles, messages |
| Character | `'F'`, `'7'`, `'?'` | exactly one letter, digit or symbol |
| True or false | `true`, `false` | answers to yes-or-no questions |

The library card above has one of each: a title, a page count, a price, a shelf letter, and an answer to "is it on
loan?".

## Types

A **type** is the kind a value belongs to. It answers two questions about the value:

- **What does it mean?** A computer stores everything as numbers. The type says how to read them back: as a count,
  as a measurement, as letters.
- **What can you do with it?** You can add two numbers. You can make text upper case. Adding a number to text has
  no sensible answer, so a program that tries is wrong.

Each kind in the table has a type name in Rust. You will use these names from the next lesson on:

| Kind | Rust's type | Said as |
| --- | --- | --- |
| Whole number | `i32` (and others, in the next lesson) | "i thirty-two" |
| Decimal number | `f64` | "f sixty-four" |
| Text | `&str` | "string slice", or just "string" |
| Character | `char` | "char" or "character" |
| True or false | `bool` | "bool" |

The `i` in `i32` stands for integer, the mathematician's word for a whole number, and the `f` in `f64` for
floating point, the way computers store decimals. The numbers say how much memory one value takes, which
[[how-computers-store-data]] explains; the next two lessons show why you would pick another size. The `&` at the
front of `&str` is part of the name for now, and [[memory-and-ownership]] explains it. `bool` is short for Boolean,
after George Boole, who worked out the arithmetic of true and false in the 1840s.

## The library card in Rust

This lesson's programs live in a folder of their own, `~/lab/values-and-types` (`~` is your home folder). Make it
and a new project in it, called `book`. The option `-p` tells `mkdir` to make every missing folder on the way and to
say nothing if the folder is already there, so the same command works on your second visit too:

```console runnable
$ mkdir -p ~/lab/values-and-types
$ cd ~/lab/values-and-types
$ cargo new book
    Creating binary (application) `book` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd book
```

Open `src/main.rs` in the editor, replace everything in it with this program, and save:

```rust
fn main() {
    println!("Title: {}", "The Hobbit");
    println!("Pages: {}", 310);
    println!("Price: {}", 8.99);
    println!("Shelf: {}", 'F');
    println!("On loan: {}", true);
}
```

Then run it in the terminal:

```console runnable
$ cargo run
   Compiling book v0.1.0 (/home/learner/lab/values-and-types/book)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/book`
Title: The Hobbit
Pages: 310
Price: 8.99
Shelf: F
On loan: true
```

The first three lines come from Cargo: it compiled the program, finished, and ran it. The five lines after them are
what the program printed. Each `println!` line does the same thing:

- The text in double quotes, `"Title: {}"`, is printed as it is, except for the `{}`.
- The `{}` is a **placeholder**: a hole that the value after the comma fills. In the first line, that value is
  `"The Hobbit"`, so the line printed is `Title: The Hobbit`.

The five values are the five kinds from the table. Look at how each one is written:

- `"The Hobbit"` is text, because it is inside **double quotes**.
- `310` is a whole number, because it is only digits.
- `8.99` is a decimal number, because it has a **decimal point**, a dot.
- `'F'` is a character, because it is inside **single quotes**.
- `true` is a true-or-false value. It is a word Rust knows, written in lower case with no quotes.

A value written straight into the code like this is called a **literal**: you can read it literally, as it
stands. How you write a literal decides its type. Rust does not guess from the meaning: `"310"` in double quotes
is text, even though it looks like a number.

## Seeing the kind: `{:?}`

The printed card above hides the kinds. `Pages: 310` would look the same whether 310 was a number or the text
`"310"`. A second placeholder, `{:?}`, prints a value the way a programmer writes it, so you can see its kind.
Change `src/main.rs` to this:

```rust
fn main() {
    println!("{:?}", "The Hobbit");
    println!("{:?}", 310);
    println!("{:?}", 8.99);
    println!("{:?}", 'F');
    println!("{:?}", true);
    println!("{:?} {:?} {:?}", 310, "310", 310.0);
}
```

```console runnable
$ cargo run
   Compiling book v0.1.0 (/home/learner/lab/values-and-types/book)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/book`
"The Hobbit"
310
8.99
'F'
true
310 "310" 310.0
```

- Text comes out with its double quotes, and a character with its single quotes.
- The last line has three placeholders, filled in order by the three values after the text in quotes. They are three
  different values: the whole number `310`, the text `"310"`, and the decimal number `310.0`. `{:?}` shows the
  difference that `{}` would hide.

A mistake in a program is called a **bug**, and finding and fixing one is **debugging**. `{:?}` is called the
**debug view**, because it is meant for you, the programmer, while you look for a bug. The last lesson of this
module, *Printing values*, covers both placeholders in full.

## Why a program cares: the first type error

Adding 1 to the number of pages makes sense. Change the program to this, and run it:

```rust
fn main() {
    println!("{}", 310 + 1);
}
```

```console runnable
$ cargo run
   Compiling book v0.1.0 (/home/learner/lab/values-and-types/book)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/book`
311
```

`310 + 1` is worked out first, and the placeholder gets the answer, 311. ([[expressions-and-operators]] covers
adding and the rest of arithmetic.) Now add a second line that adds 1 to the *text* `"310"`:

```rust
fn main() {
    println!("{}", 310 + 1);
    println!("{}", "310" + 1);
}
```

```console runnable
$ cargo run
   Compiling book v0.1.0 (/home/learner/lab/values-and-types/book)
error[E0369]: cannot add `{integer}` to `&str`
 --> src/main.rs:3:26
  |
3 |     println!("{}", "310" + 1);
  |                    ----- ^ - {integer}
  |                    |
  |                    &str

For more information about this error, try `rustc --explain E0369`.
error: could not compile `book` (bin "book") due to 1 previous error
```

Nothing ran: not even the first line, which was fine. The compiler checks every value's type before it makes the
program, and it refused. This is a **type error**: a value of one type used where it makes no sense. Read the
message line by line:

- The headline, error[E0369]: cannot add `{integer}` to `&str`, says what went wrong. **E0369** is its **error
  code**, a name you can look up. The rest says you tried to add a whole number to text. `{integer}` is how
  the compiler writes "some whole number", and `&str` is the type of text.
- `--> src/main.rs:3:26` is where: the file, line 3, column 26 (the 26th character on the line, the `+`).
- The drawing under it copies line 3 and marks it up. The `^` points at the `+`. The dashes under `"310"` are
  labelled `&str`, and the dash under `1` is labelled `{integer}`: the two types that do not go together.
- `rustc --explain E0369` prints a longer explanation of the error code. The same text is online in the error
  index, whose page for E0369 is in this lesson's sources.
- The last line says the program could not be compiled, so there is nothing to run.

Delete the second line again, or put `310` back without quotes, and the program builds.

A type error caught by the compiler is the cheapest bug you will ever have. It shows up before the program
runs, it says where it is, and nobody using your program ever sees it. Languages that check types before running,
like Rust, are called **statically typed**. Some languages, such as Python and JavaScript, check types only while
the program runs, and JavaScript even answers `"310" + 1` with the text `"3101"` instead of an error. Rust asks you
to say what you mean.

## How Rust knows a value's type

You never wrote the word `i32` or `&str` in the programs above, and Rust still knew every type. It looks at how
each literal is written, as in the list above: quotes, a decimal point, plain digits. When a whole number could be
several sizes, as `{integer}` in the error says, it waits to see if something decides, and if nothing does, it
picks `i32`. A decimal number picks `f64` the same way. Working a type out for you like this is called **type
inference**, and you will lean on it in every program you write. The next two lessons show how to choose a type
yourself when the one Rust picks does not fit.

## Check yourself

```quiz
id: kind-of-quoted-number
question: "What type of value is `\"42\"`, with the double quotes?"
options:
  - text: Text, a `&str`
    correct: true
  - text: A whole number
    why: "Double quotes make any literal text, even when what is inside looks like a number."
  - text: A character
    why: "A character is in single quotes and holds exactly one symbol, like `'4'`."
explain: "How a literal is written decides its type. `42` is a whole number, `\"42\"` is text, `'4'` is a character."
```

```quiz
id: kind-of-literal
question: "Which of these values is a decimal number?"
options:
  - text: "`7.0`"
    correct: true
  - text: "`7`"
    why: "Digits with no decimal point make a whole number."
  - text: "`'7'`"
    why: "Single quotes make a character: the symbol 7, not a number."
  - text: "`\"7.0\"`"
    why: "Double quotes make text, whatever is inside."
explain: "A decimal point makes a decimal number, an `f64`, even when nothing comes after the point but a zero."
```

```quiz
id: debug-view-text
question: "What does `println!(\"{:?}\", \"310\");` print?"
options:
  - text: "`\"310\"`, with the double quotes"
    correct: true
  - text: "`310`"
    why: "That is what `{}` prints. The debug view `{:?}` shows text with its quotes."
  - text: "`'310'`"
    why: "Single quotes are for a character, and `{:?}` shows the quotes a value was written with."
explain: "`{:?}` prints a value the way you would write it in code, so text keeps its double quotes."
```

```quiz
id: why-e0369
question: "Why does `println!(\"{}\", \"310\" + 1);` not build?"
options:
  - text: "`\"310\"` is text and `1` is a number, and Rust has no way to add a number to text"
    correct: true
  - text: "`println!` can only print numbers"
    why: "It prints text too: `println!(\"{}\", \"310\");` builds and prints 310."
  - text: "The program builds, and prints 311"
    why: "Rust never turns text into a number by itself. The compiler stops with error E0369."
explain: "The compiler checks every type before it makes the program. Text plus a number is a type error, E0369."
```

```quiz
id: which-runs
question: "A program's first line is fine, and its second line has a type error. When you run `cargo run`, what happens?"
options:
  - text: Nothing runs; the compiler stops with the error
    correct: true
  - text: The first line runs, then the program stops at the second
    why: "The compiler checks the whole program before anything runs. A program with an error is never made."
  - text: Both lines run, and the second prints an error message
    why: "The error is the compiler's, before running. Your program never starts."
explain: "Type errors are caught while compiling. That is why they are cheap: no one ever runs the broken program."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its project in `~/lab/values-and-types`, if it is
not there yet, and **Open in the editor** opens it.

```task
id: fix-book-record
title: Fix the book record
goal: |
  `~/lab/values-and-types/book_record` prints a library card, but it does not build: two of its values are not written as values. Fix them so that it prints these six lines, with no warnings: `Title: Dune`, `Author: Frank Herbert`, `Pages: 412`, `Price: 9.99`, `Shelf: H` and `On loan: false`. "On loan" must be a true-or-false value, not text.
hints:
  - "Run `cargo run` in the folder and read the first error: `Frank Herbert` without quotes is not a value Rust knows."
  - "Text goes in double quotes: `\"Frank Herbert\"`."
  - "`no` is not a Rust value. The answer to a yes-or-no question is `true` or `false`, with no quotes."
folder: /home/learner/lab/values-and-types/book_record
setup: |
  @include shared/values.sh
checks:
  - name: The program prints the six lines of the card
    run: sy-run /home/learner/lab/values-and-types/book_record
    expect: |-
      Title: Dune
      Author: Frank Herbert
      Pages: 412
      Price: 9.99
      Shelf: H
      On loan: false
  - name: On loan is the bool false, not text
    run: grep -c -E ',[[:space:]]*false[[:space:]]*\)' /home/learner/lab/values-and-types/book_record/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/values-and-types/book_record
    expect: no warnings
solution: |
  cd /home/learner/lab/values-and-types/book_record
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Title: {}", "Dune");
      println!("Author: {}", "Frank Herbert");
      println!("Pages: {}", 412);
      println!("Price: {}", 9.99);
      println!("Shelf: {}", 'H');
      println!("On loan: {}", false);
  }
  RS
  cargo run
```

```task
id: make-a-type-error
title: Make a type error on purpose
goal: |
  `~/lab/values-and-types/type_error` prints `12 + 1`, which is 13. Break it on purpose: put the `12` in double quotes, so that it is the text `"12"`, and leave the `+ 1` as it is. Run `cargo build` and read the error the compiler gives you. The check passes when the program fails to build with E0369.
hints:
  - "The line becomes `println!(\"{}\", \"12\" + 1);`."
  - "`cargo build` compiles without running, which is all you need to see the error."
folder: /home/learner/lab/values-and-types/type_error
setup: |
  @include shared/values.sh
checks:
  - name: The 12 is now text
    run: grep -c '"12"' /home/learner/lab/values-and-types/type_error/src/main.rs
    expect: "1"
  - name: The build fails with E0369
    run: sy-build /home/learner/lab/values-and-types/type_error
    expect: E0369
solution: |
  cd /home/learner/lab/values-and-types/type_error
  cat > src/main.rs <<'RS'
  fn main() {
      println!("{}", "12" + 1);
  }
  RS
  cargo build
```

```mistakes Common mistakes
- **Leaving the quotes off text.** `println!("Author: {}", Tolkien);` gives error[E0425]: cannot find value `Tolkien` in this scope. Without quotes, Rust reads a word as the name of something, and nothing is called `Tolkien`. Two words, `Frank Herbert`, give error: expected one of `!`, `,`, `.`, `::`, `?`, `{`, or an operator, found `Herbert`. Put text in double quotes.
- **Writing yes or no for true or false.** `println!("On loan: {}", yes);` gives error[E0425]: cannot find value `yes` in this scope. The only two values of this kind are `true` and `false`.
- **Capital `True`.** error[E0425]: cannot find value `True` in this scope, and the help underneath says "you may want to use a bool value instead" and shows `true`. Rust is **case-sensitive**: a capital letter and a small one are different characters to it, so `True` and `true` are different words.
- **Expecting `"310"` to be a number.** Text that looks like a number is still text. `"310" + 1` is error[E0369]: cannot add `{integer}` to `&str`. Leave the quotes off a number you want to count or calculate with.
- **Reading only the last line of an error.** `error: could not compile` says that the build failed, not why. The reason, and the line it is on, are above it.
```

## Words from this lesson

- **value**: one piece of data a program works with, such as `310`, `"The Hobbit"` or `true`.
- **type**: the kind a value belongs to, which says what it means and what you can do with it.
- **literal**: a value written straight into the code, like `8.99` or `'F'`.
- **placeholder**: a `{}` or `{:?}` in `println!`'s text, filled by a value after the comma.
- **bug**: a mistake in a program; **debugging** is finding and fixing one.
- **debug view**: what `{:?}` prints, a value as a programmer would write it, quotes and all.
- **type error**: using a value of one type where it makes no sense, which the compiler refuses.
- **error code**: the number in `error[E0369]`, which you can look up with `rustc --explain`.
- **statically typed**: checking every value's type before the program runs, as Rust does.
- **type inference**: the compiler working out a value's type for you from how it is written.
- **case-sensitive**: treating capital and small letters as different, as Rust does with `True` and `true`.
- **`i32`, `f64`, `&str`, `char`, `bool`**: Rust's types for a whole number, a decimal, text, a character, and true or false.
