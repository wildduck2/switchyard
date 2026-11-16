---
id: strings-and-string-slices
title: String and &str
summary: Rust has two types for text. A `String` owns its text and can change it; a `&str` looks at text that something else holds. Make one from the other, lend a `String` to a function that takes `&str`, and read the errors that come from mixing them up.
minutes: 30
objectives:
  - Say what a `String` and a `&str` are, and which of the two owns its text
  - Make a `String` from a `&str` with `String::from` and `to_string`, and lend a `String` as a `&str` with `&`
  - Write functions that take `&str`, and fix the E0308 errors that come from mixing the two types
sources:
  - title: The Rust Programming Language, Storing UTF-8 Encoded Text with Strings
    url: https://doc.rust-lang.org/book/ch08-02-strings.html
  - title: Struct std::string::String
    url: https://doc.rust-lang.org/std/string/struct.String.html
  - title: Primitive Type str
    url: https://doc.rust-lang.org/std/primitive.str.html
  - title: Error code E0308
    url: https://doc.rust-lang.org/error_codes/E0308.html
resources:
  - title: Rust by Example, Strings
    url: https://doc.rust-lang.org/rust-by-example/std/str.html
    kind: guide
    note: Short runnable examples of `String` and `&str` side by side.
  - title: The Rust Programming Language, The Slice Type
    url: https://doc.rust-lang.org/book/ch04-03-slices.html
    kind: book
    note: Where `&str` comes from; read it after the memory and ownership module.
  - title: Rustlings, strings exercises
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/09_strings
    kind: lab
    note: Small exercises that ask you to pick `String` or `&str` in the right places.
---

## Two jobs for text

A library's catalog program prints a card for every book. Some text in it is typed into the program by whoever wrote it, such as the title "The Hobbit". Other text the program puts together while it runs, such as a card that says "Shelf A: The Hobbit", which did not exist until the program made it. Rust has a type for each of these two jobs, and you will meet both on almost every page of Rust you ever read.

## Owning text and looking at text

A **string** is the programmer's word for a piece of text: a run of characters, one after another. In [[values-and-types]] you wrote strings between double quotes, such as `"Hello, world!"`. Rust has two string types:

- **`String`** is text the variable **owns**. Owning means the variable is responsible for that text: it keeps the text in memory of its own, it can change it, and it can make it longer.
- **`&str`** (say "string slice", or "ref str") is text the variable only **looks at**. The text belongs to something else, and a `&str` is a view of it: you can read it, but not change it.

Think of a recipe. The recipe printed in the library's cookbook is something you can read but not write on: that is a `&str`. A copy of it in your own notebook is yours: you can cross out a line, add a note at the bottom, or throw it away. That is a `String`.

```text
 inside the program file                      memory the String owns
 (read only)                                  (room to grow)
+-------------------------------+            +---+---+---+---+---+---+---+---+---+---+
| ...  T h e   H o b b i t  ... |            | T | h | e |   | H | o | b | b | i | t |
+-------------------------------+            +---+---+---+---+---+---+---+---+---+---+
          ^                                    ^
          |                                    |
   title: &str                          copy: String
   looks at the text                    owns its own copy
```

Most programming languages have a single string type and never tell you who owns the text. Rust makes you say it, because knowing who owns each piece of memory is how Rust knows when that memory can be given back. [[memory-and-ownership]] tells that whole story. For this module, the rule is short: own text with `String`, look at text with `&str`.

## Making a String

This lesson's examples live in one project. Make it, and go into its folder:

```console runnable
$ mkdir -p ~/lab/text
$ cd ~/lab/text
$ cargo new strings
    Creating binary (application) `strings` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd strings
```

Open `src/main.rs` of this project in the editor, as in [[what-programming-is]], and replace what is in it with each program below before you run it. Every `cargo run` in this lesson runs in `~/lab/text/strings`.

```rust
fn main() {
    let title = "The Hobbit";
    let copy = String::from(title);
    let another = "Dune".to_string();
    let empty = String::new();

    println!("{title}");
    println!("{copy}");
    println!("{another}");
    println!("[{empty}]");
    println!("{} {} {}", title.len(), copy.len(), empty.len());
}
```

```console runnable
$ cargo run
   Compiling strings v0.1.0 (/home/learner/lab/text/strings)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/strings`
The Hobbit
The Hobbit
Dune
[]
10 10 0
```

Line by line:

- `let title = "The Hobbit";` is a **string literal**: text typed straight into the source code between double quotes. Its type is `&str`. The text is stored inside the program file itself, and `title` looks at it there.
- `String::from(title)` makes a new `String` with a copy of that text, in memory that `copy` owns. The two colons, `::`, mean "the function `from` that belongs to the type `String`". [[structs]] shows how to write functions like that for your own types.
- `"Dune".to_string()` does the same job in another way. `to_string` is a **method**: a function that belongs to a type and is called with a dot after a value, as in `value.method()`. Here the value is the literal `"Dune"`, and the method gives back a `String` holding a copy of it.
- `String::new()` makes an empty `String`, with no text in it yet. The brackets around `{empty}` show that nothing is printed between them.
- `.len()` is a method that gives the length of a string. For these titles, that is the number of letters, with the space in "The Hobbit" counted too: 10. The next lesson shows that `len` really counts bytes, which is not always the same thing.

`println!` prints both kinds the same way. The difference between them is not what they show, it is who holds the text.

## A String can change, a &str cannot

Owning is what lets you change text. Here is a `String` growing; `mut`, from [[variables-and-state]], lets the variable change, and the `push_str` method adds text to the end. You will use `push_str` properly in the Building text lesson.

```rust
fn main() {
    let mut title = String::from("Dune");
    title.push_str(" Messiah");
    println!("{title}");
}
```

```console runnable
$ cargo run
   Compiling strings v0.1.0 (/home/learner/lab/text/strings)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/strings`
Dune Messiah
```

Try the same with a `&str`:

```rust
fn main() {
    let title = "Dune";
    title.push_str(" Messiah");
    println!("{title}");
}
```

```console runnable
$ cargo run
   Compiling strings v0.1.0 (/home/learner/lab/text/strings)
error[E0599]: no method named `push_str` found for reference `&str` in the current scope
 --> src/main.rs:3:11
  |
3 |     title.push_str(" Messiah");
  |           ^^^^^^^^ method not found in `&str`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `strings` (bin "strings") due to 1 previous error
```

A `&str` has no `push_str` at all: you cannot write on the cookbook's page. The error says "reference `&str`": a **reference** is a value that points at something held elsewhere, and the `&` in `&str` is the sign of one.

## Lending a String as a &str

Most functions that only read text should take a `&str` parameter. Then they accept both kinds of text:

```rust
fn print_card(title: &str) {
    println!("| {title} |");
}

fn main() {
    let film = String::from("Metropolis");

    print_card("Nosferatu");
    print_card(&film);
    print_card(film.as_str());
    println!("{film} is still here");
}
```

```console runnable
$ cargo run
   Compiling strings v0.1.0 (/home/learner/lab/text/strings)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/strings`
| Nosferatu |
| Metropolis |
| Metropolis |
Metropolis is still here
```

- `print_card("Nosferatu")` passes a literal, which is already a `&str`.
- `print_card(&film)` puts `&` in front of the `String`. That **lends** the text to the function: `print_card` gets a `&str` that looks at the text `film` owns. Rust's own word for lending is **borrowing**, and you read `&film` as "a reference to `film`". The function looks while it runs and is done when it returns.
- `film.as_str()` is a method that does the same thing as `&film`.
- The last line still prints `film`: lending a `String` does not give it away. `film` owned the text before the calls and still owns it after them.

Forget the `&`, and the types do not match:

```rust
fn print_card(title: &str) {
    println!("| {title} |");
}

fn main() {
    let film = String::from("Metropolis");

    print_card(film);
}
```

```console runnable
$ cargo run
   Compiling strings v0.1.0 (/home/learner/lab/text/strings)
error[E0308]: mismatched types
 --> src/main.rs:8:16
  |
8 |     print_card(film);
  |     ---------- ^^^^ expected `&str`, found `String`
  |     |
  |     arguments to this function are incorrect
  |
note: function defined here
 --> src/main.rs:1:4
  |
1 | fn print_card(title: &str) {
  |    ^^^^^^^^^^ -----------
help: consider borrowing here
  |
8 |     print_card(&film);
  |                +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `strings` (bin "strings") due to 1 previous error
```

Read it as [[errors-and-debugging]] taught. E0308, **mismatched types**, means a value of one type was given where another was needed. The arrows point at `film`: "expected `&str`, found `String`". The note shows the function's first line, where `title: &str` says what it wants. The help shows the fix, with a `+` under the one character to add: `&film`.

## From &str to String

The other direction needs a copy. A `&str` only looks at text, so to get text you own, you make a new `String` from it:

```rust
fn main() {
    let title: String = "The Hobbit";
    println!("{title}");
}
```

```console runnable
$ cargo run
   Compiling strings v0.1.0 (/home/learner/lab/text/strings)
error[E0308]: mismatched types
 --> src/main.rs:2:25
  |
2 |     let title: String = "The Hobbit";
  |                ------   ^^^^^^^^^^^^ expected `String`, found `&str`
  |                |
  |                expected due to this
  |
help: try using a conversion method
  |
2 |     let title: String = "The Hobbit".to_string();
  |                                     ++++++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `strings` (bin "strings") due to 1 previous error
```

The same error number, the other way round: `title` was declared a `String`, and a literal is a `&str`. A **conversion** turns a value of one type into a value of another, and the help suggests one, `.to_string()`. `String::from("The Hobbit")` works just as well. The same happens when a function promises to return a `String` and its last line is a literal:

```rust
fn guest_name() -> String {
    "Guest"
}

fn main() {
    println!("Welcome, {}", guest_name());
}
```

```console runnable
$ cargo run
   Compiling strings v0.1.0 (/home/learner/lab/text/strings)
error[E0308]: mismatched types
 --> src/main.rs:2:5
  |
1 | fn guest_name() -> String {
  |                    ------ expected `String` because of return type
2 |     "Guest"
  |     ^^^^^^^ expected `String`, found `&str`
  |
help: try using a conversion method
  |
2 |     "Guest".to_string()
  |            ++++++++++++

For more information about this error, try `rustc --explain E0308`.
error: could not compile `strings` (bin "strings") due to 1 previous error
```

The four ways across, in one table:

| You have | You want | Write |
| --- | --- | --- |
| a `&str` called `text` | a `String` | `String::from(text)` or `text.to_string()` |
| a `String` called `text` | a `&str` | `&text` or `text.as_str()` |

## Comparing text

`==` compares two strings character by character, and it works between a `String` and a `&str`. A `match`, from [[decisions]], works on a `&str` too, with literals as its patterns:

```rust
fn shelf_for(genre: &str) -> &str {
    match genre {
        "poetry" => "Shelf P",
        "history" => "Shelf H",
        _ => "Shelf G",
    }
}

fn main() {
    let asked = String::from("history");

    println!("{}", shelf_for("poetry"));
    println!("{}", shelf_for(&asked));
    println!("{}", shelf_for("Poetry"));
    println!("{}", asked == "history");
    println!("{}", asked == "History");
}
```

```console runnable
$ cargo run
   Compiling strings v0.1.0 (/home/learner/lab/text/strings)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/strings`
Shelf P
Shelf H
Shelf G
true
false
```

- `shelf_for` returns a `&str`: each answer is a literal, stored in the program file, so the function can hand back a view of it.
- `"Poetry"` with a capital P is not `"poetry"`, so it falls through to `_` and gets "Shelf G". Upper and lower case letters are different characters. The Searching and changing text lesson shows how to compare without caring about case.
- `asked == "history"` compares a `String` with a `&str` and is `true`; with a capital H it is `false`.

## Check yourself

Trace each program by hand before you pick an answer.

```rust
fn main() {
    let a = "tea";
    let b = String::from(a);
    let c = String::new();
    println!("{} {} {}", a.len(), b.len(), c.len());
}
```

```quiz
id: predict-lengths
question: What does this program print?
options:
  - text: "`3 3 0`"
    correct: true
  - text: "`3 0 0`"
    why: "`String::from(a)` copies the text, so `b` holds \"tea\" too."
  - text: "`3 3 1`"
    why: "`String::new()` holds no text at all, so its length is 0."
explain: "`b` is a copy of the three letters of `a`, and `c` is an empty `String`. The kind of string does not change its length."
```

```rust
fn shelf_for(genre: &str) -> &str {
    if genre == "poetry" { "P" } else { "G" }
}

fn main() {
    let asked = String::from("Poetry");
    println!("{} {}", shelf_for(&asked), shelf_for("poetry"));
}
```

```quiz
id: predict-shelf
question: What does this program print?
options:
  - text: "`G P`"
    correct: true
  - text: "`P P`"
    why: "`asked` holds \"Poetry\" with a capital P, and `==` compares every character exactly."
  - text: It does not build, because `shelf_for` takes a `&str` and `asked` is a `String`
    why: "`&asked` lends the `String` as a `&str`, which is what the function takes."
explain: "\"Poetry\" is not \"poetry\", so the first call gives `G`; the second call matches and gives `P`."
```

```rust
fn main() {
    let first = String::from("tea");
    let second = "tea";
    let third = "Tea";
    println!("{} {}", first == second, second == third);
}
```

```quiz
id: predict-compare
question: What does this program print?
options:
  - text: "`true false`"
    correct: true
  - text: "`false false`"
    why: "`==` compares the text, not the kind of string: a `String` and a `&str` with the same letters are equal."
  - text: "`true true`"
    why: "A capital T is a different character from a small t."
explain: "`first` and `second` hold the same three letters. `third` starts with a capital letter, so it is different."
```

```quiz
id: literal-type
question: "What is the type of `\"Dune\"`, written in a program between double quotes?"
options:
  - text: "`&str`"
    correct: true
  - text: "`String`"
    why: "A literal is stored in the program file, and the program only looks at it. `String::from(\"Dune\")` makes a `String`."
  - text: "`char`"
    why: "A `char` is one character in single quotes, such as `'D'`."
explain: "Every string literal is a `&str`: a view of text that is part of the program itself."
```

```quiz
id: fix-borrow
question: "`fn print_card(title: &str)` and `let film = String::from(\"Metropolis\");`. Which calls build? Pick every one."
options:
  - text: "`print_card(&film);`"
    correct: true
  - text: "`print_card(film.as_str());`"
    correct: true
  - text: "`print_card(\"Metropolis\");`"
    correct: true
  - text: "`print_card(film);`"
    why: "That passes the `String` itself: E0308, expected `&str`, found `String`."
explain: "A `&str` parameter takes a literal, or a `String` lent with `&` or `as_str()`."
```

## Practice

The **Prepare the sandbox for this task** button of each task below makes two packages in `~/lab/text`, if they are not there yet: `catalog`, a program, and `loans`, a **library**, which is a package of functions with no `main`, for other code to call. The checks of a library task call your function with several inputs and compare what it returns.

```task
id: fix-catalog
title: Fix the catalog cards
goal: |
  `~/lab/text/catalog` should print two catalog cards, but it does not build. Read the errors with `cargo run`, fix them, and keep `print_card` as it is, taking two `&str` parameters. The program must print exactly these two lines, with no warnings:

  ```text
  The Left Hand of Darkness, by Ursula K. Le Guin
  Kindred, by Octavia E. Butler
  ```
hints:
  - "The first error: a literal is a `&str`, and `title` is declared a `String`. Make a `String` from the literal with `String::from` or `.to_string()`."
  - "The second error: `print_card` takes `&str`, and `title` and `author` are `String`s. Lend them with `&`."
folder: /home/learner/lab/text/catalog
setup: |
  @include shared/strings.sh
checks:
  - name: The program prints both cards
    run: sy-run /home/learner/lab/text/catalog
    expect: |-
      The Left Hand of Darkness, by Ursula K. Le Guin
      Kindred, by Octavia E. Butler
  - name: print_card still takes two &str parameters
    run: |
      grep -c -F 'fn print_card(title: &str, author: &str)' /home/learner/lab/text/catalog/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/catalog
    expect: no warnings
solution: |
  cd /home/learner/lab/text/catalog
  cat > src/main.rs <<'RS'
  fn print_card(title: &str, author: &str) {
      println!("{title}, by {author}");
  }

  fn main() {
      let title: String = String::from("The Left Hand of Darkness");
      let author = String::from("Ursula K. Le Guin");

      print_card(&title, &author);
      print_card("Kindred", "Octavia E. Butler");
  }
  RS
  cargo run
```

```task
id: loan-period
title: How long can I borrow it?
goal: |
  In `~/lab/text/loans/src/lib.rs`, finish `loan_period`. It takes the kind of item as a `&str` and returns a `String`:

  - `"book"` gives `"3 weeks"`
  - `"dvd"` and `"magazine"` give `"1 week"`
  - anything else, even `"Book"` with a capital B, gives `"not for loan"`

  The function starts with `todo!()`, a placeholder that builds but stops the program with "not yet implemented" if it ever runs: replace it with your code. `pub` in front of `fn` lets code outside this library call the function, which is how the checks reach it; [[organizing-code]] explains it. The build must have no warnings.
hints:
  - "A `match` on `kind` with the literals `\"book\"`, `\"dvd\"` and `\"magazine\"` as patterns, and `_` for everything else."
  - "Each answer is a literal, a `&str`, and the function returns a `String`: write `String::from(\"3 weeks\")` or `\"3 weeks\".to_string()`."
folder: /home/learner/lab/text/loans
setup: |
  @include shared/strings.sh
checks:
  - name: A book is lent for 3 weeks
    run: |
      sy-test /home/learner/lab/text/loans <<'RS'
      use loans::loan_period;
      #[test]
      fn book() { assert_eq!(loan_period("book"), "3 weeks"); }
      RS
    expect: ok
  - name: DVDs and magazines are lent for 1 week
    run: |
      sy-test /home/learner/lab/text/loans <<'RS'
      use loans::loan_period;
      #[test]
      fn short() { assert_eq!(loan_period("dvd"), "1 week"); assert_eq!(loan_period("magazine"), "1 week"); }
      RS
    expect: ok
  - name: Anything else is not for loan
    run: |
      sy-test /home/learner/lab/text/loans <<'RS'
      use loans::loan_period;
      #[test]
      fn other() { assert_eq!(loan_period("map"), "not for loan"); assert_eq!(loan_period("Book"), "not for loan"); assert_eq!(loan_period(""), "not for loan"); }
      RS
    expect: ok
  - name: A String lent with & works too
    run: |
      sy-test /home/learner/lab/text/loans <<'RS'
      use loans::loan_period;
      #[test]
      fn lent() { let kind = String::from("dvd"); assert_eq!(loan_period(&kind), "1 week"); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/loans
    expect: no warnings
solution: |
  cd /home/learner/lab/text/loans
  cat > src/lib.rs <<'RS'
  // How long the library lends one kind of item.
  pub fn loan_period(kind: &str) -> String {
      match kind {
          "book" => String::from("3 weeks"),
          "dvd" => String::from("1 week"),
          "magazine" => String::from("1 week"),
          _ => String::from("not for loan"),
      }
  }
  RS
  cargo build
```

````mistakes Common mistakes
- **Passing a `String` where a `&str` is wanted.** Lend it with `&`:

  ```text
  error[E0308]: mismatched types
  8 |     print_card(film);
    |     ---------- ^^^^ expected `&str`, found `String`
  help: consider borrowing here
  ```

- **Putting a literal where a `String` is wanted.** A literal is a `&str`; convert it:

  ```text
  error[E0308]: mismatched types
  2 |     let title: String = "The Hobbit";
    |                ------   ^^^^^^^^^^^^ expected `String`, found `&str`
  help: try using a conversion method
  ```

- **Writing text in single quotes.** Single quotes are for one `char`; text takes double quotes:

  ```text
  error: character literal may only contain one codepoint
  2 |     let title = 'Dune';
    |                 ^^^^^^
  help: if you meant to write a string literal, use double quotes
  ```

- **Trying to change a `&str`.** It only looks at text. Make a `String` with `mut` to change it:

  ```text
  error[E0599]: no method named `push_str` found for reference `&str` in the current scope
  ```

- **Expecting `==` to ignore case.** `"Poetry" == "poetry"` is `false`: a capital letter is a different character. No error tells you; the program just takes the other branch.
````

## Words from this lesson

- **string**: a piece of text in a program, a run of characters.
- **`String`**: text that a variable owns; it can change and grow.
- **`&str`** (string slice): a view of text that something else holds; it can be read, not changed.
- **owning**: being responsible for a value and the memory it lives in.
- **string literal**: text typed into the source code between double quotes; its type is `&str`.
- **method**: a function that belongs to a type, called with a dot after a value, as in `title.len()`.
- **reference**: a value that points at something held elsewhere, written with `&`.
- **lending** (borrowing): giving a function a reference to a value, with `&`, so it can look without taking it.
- **conversion**: turning a value of one type into a value of another, such as `to_string()`.
- **mismatched types** (E0308): the error for a value of one type where another type was needed.
- **library**: a package of functions with no `main`, for other code to call.
