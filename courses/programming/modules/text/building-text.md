---
id: building-text
title: Building text
summary: A `String` can grow. Add one character with `push` and a piece of text with `push_str`, build text in a loop, and make a whole line at once with `format!`, which takes the same `{}` placeholders as `println!` but gives you the text instead of printing it.
minutes: 30
objectives:
  - Grow a `mut String` with `push` for a `char` and `push_str` for a `&str`
  - Build text in a loop, with a separator between the pieces and not after the last one
  - Make a `String` with `format!`, using widths, alignment and decimal places
  - Read the errors for mixing up `push` and `push_str`, a missing `mut` and `+` on two `&str`
sources:
  - title: The Rust Programming Language, Updating a String
    url: https://doc.rust-lang.org/book/ch08-02-strings.html#updating-a-string
  - title: Macro std::format
    url: https://doc.rust-lang.org/std/macro.format.html
  - title: Module std::fmt
    url: https://doc.rust-lang.org/std/fmt/index.html
  - title: Struct std::string::String
    url: https://doc.rust-lang.org/std/string/struct.String.html
resources:
  - title: Rust by Example, Formatted print
    url: https://doc.rust-lang.org/rust-by-example/hello/print.html
    kind: guide
    note: Every placeholder `format!` and `println!` share, with examples to run.
  - title: Error code E0596
    url: https://doc.rust-lang.org/error_codes/E0596.html
    kind: reference
    note: The full explanation of the error for changing something that is not `mut`.
---

## Text that is not there yet

A shop's till prints a receipt. When the first item is scanned, the till does not know how many more will follow, so it cannot write the receipt in one go. It adds a line for each item as it comes, then a line with the total. Programs build text this way all the time: a list that grows as items are added, a line of a report, a message made from several values. A `String` is made for this, because it owns its text and can make it longer.

## A String that grows

Two methods add to the end of a `String`:

- **`push`** adds one `char`, written in single quotes: `list.push(',')`.
- **`push_str`** adds a piece of text, a `&str`, in double quotes: `list.push_str(" milk")`.

Both change the `String`, so the variable must be `mut`, as in [[variables-and-state]]. Here is a shopping list, with the text it holds after each line:

```text
                                       list holds
let mut list = String::new();          ""
list.push_str("eggs");                 "eggs"
list.push(',');                        "eggs,"
list.push_str(" milk");                "eggs, milk"
list.push_str(", bread");              "eggs, milk, bread"
```

A `String` keeps its bytes in a block of memory it owns. When the next piece does not fit, it gets a bigger block, moves its bytes there and carries on, without you doing anything. [[memory-and-ownership]] shows where that memory is.

Make this lesson's project:

```console runnable
$ cd ~/lab/text
$ cargo new building
    Creating binary (application) `building` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd building
```

Put each program below in `src/main.rs` and run it in `~/lab/text/building`:

```rust
fn main() {
    let mut list = String::new();
    println!("[{list}] {} bytes", list.len());

    list.push_str("eggs");
    list.push(',');
    list.push_str(" milk");
    list.push_str(", bread");

    println!("[{list}] {} bytes", list.len());
}
```

```console runnable
$ cargo run
   Compiling building v0.1.0 (/home/learner/lab/text/building)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/building`
[] 0 bytes
[eggs, milk, bread] 17 bytes
```

The list starts empty, 0 bytes, and ends 17 bytes long: 4 for "eggs", 1 for the comma, 5 for " milk", 7 for ", bread".

## Building in a loop

A loop can add a piece each time round. This progress bar adds one `#` for each step done and one `-` for each step left:

```rust
fn main() {
    let done = 6;
    let total = 10;
    let mut bar = String::from("[");

    for _ in 0..done {
        bar.push('#');
    }
    for _ in done..total {
        bar.push('-');
    }
    bar.push(']');

    println!("{bar} {}%", done * 100 / total);
}
```

```console runnable
$ cargo run
   Compiling building v0.1.0 (/home/learner/lab/text/building)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/building`
[######----] 60%
```

- `for _ in 0..done` runs 6 times. The `_` is a name for a loop value you do not need: the loop only counts.
- `done..total` is 6 to 9, four more turns, each adding a `-`.
- `bar` started as `"["` and ends with `]`, so the bar is 12 characters in all.

A list with a **separator**, a piece of text that goes between items, needs one more idea. Put the separator before every item except the first, and the list never ends with a stray comma:

```rust
fn main() {
    let mut line = String::new();

    for n in 1..=5 {
        if !line.is_empty() {
            line.push_str(", ");
        }
        line.push_str(&n.to_string());
    }

    println!("{line}");
}
```

```console runnable
$ cargo run
   Compiling building v0.1.0 (/home/learner/lab/text/building)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/building`
1, 2, 3, 4, 5
```

- `line.is_empty()` calls **`is_empty`**, which is `true` when the `String` holds no text yet, the same as `line.len() == 0`. With `!` in front, from [[expressions-and-operators]], the `if` adds `", "` only when something is already there.
- `n.to_string()` turns the number into text, a `String`: 1 becomes "1". `push_str` wants a `&str`, so `&` lends the new `String` to it, as in the String and &str lesson.

Putting the separator after every item instead gives `1, 2, 3, 4, 5, `: the off-by-one mistake from [[repetition]], in text form.

## format!: a whole line at once

**`format!`** takes the same text and `{}` placeholders as `println!`, from [[values-and-types]], but it does not print. It gives back the finished text as a new `String`, for you to keep, change or pass on.

```rust
fn main() {
    let item = "bread";
    let cents = 250;

    let tag = format!("{item}: {}.{:02}", cents / 100, cents % 100);
    let boxed = format!("[{:<8}|{:>6}]", item, cents);

    println!("{tag}");
    println!("{boxed}");
    println!("{} and {} bytes", tag.len(), boxed.len());
}
```

```console runnable
$ cargo run
   Compiling building v0.1.0 (/home/learner/lab/text/building)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/building`
bread: 2.50
[bread   |   250]
11 and 17 bytes
```

- The price is kept in whole cents, 250, so it is exact; [[how-computers-store-data]] showed why money in decimals is not. `cents / 100` is 2 and `cents % 100` is 50, with the division and remainder from [[expressions-and-operators]].
- `{:02}` prints a number at least 2 digits wide, with zeros in front when it is shorter: 5 cents would print as `05`.
- `{:<8}` pads `bread` with spaces on the right to 8 characters, and `{:>6}` pads `250` on the left to 6, as in [[values-and-types]].
- Both `tag` and `boxed` are ordinary `String`s, with lengths of their own.

## Putting it together: a receipt

A function can make each line with `format!`, and `main` can collect the lines into one `String`:

```rust
fn receipt_line(item: &str, cents: u32) -> String {
    format!("{:<10}{:>4}.{:02}", item, cents / 100, cents % 100)
}

fn main() {
    let mut receipt = String::new();

    receipt.push_str(&receipt_line("bread", 250));
    receipt.push('\n');
    receipt.push_str(&receipt_line("milk", 99));
    receipt.push('\n');
    receipt.push_str(&"-".repeat(17));
    receipt.push('\n');
    receipt.push_str(&receipt_line("total", 349));

    println!("{receipt}");
}
```

```console runnable
$ cargo run
   Compiling building v0.1.0 (/home/learner/lab/text/building)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/building`
bread        2.50
milk         0.99
-----------------
total        3.49
```

- `receipt_line` returns a `String` made by `format!`. `push_str` takes a `&str`, so `&receipt_line(...)` lends the new line to it.
- `'\n'` is the **newline** character, which ends a line of text; the backslash and `n` together are one `char`. Pushing it is what puts the next line underneath.
- `"-".repeat(17)` calls **`repeat`**, which makes a `String` of the text repeated 17 times, a line of dashes as wide as the others.
- `receipt` now holds all four lines, and one `println!` prints them.

## What about +?

Many languages join text with `+`. Rust does too, with a rule that trips up beginners: the left side must be a `String` you own.

```rust
fn main() {
    let name = "Ada" + " Lovelace";
    println!("{name}");
}
```

```console runnable
$ cargo run
   Compiling building v0.1.0 (/home/learner/lab/text/building)
error[E0369]: cannot add `&str` to `&str`
 --> src/main.rs:2:22
  |
2 |     let name = "Ada" + " Lovelace";
  |                ----- ^ ----------- &str
  |                |     |
  |                |     `+` cannot be used to concatenate two `&str` strings
  |                &str
  |
  = note: string concatenation requires an owned `String` on the left
help: create an owned `String` from a string reference
  |
2 |     let name = "Ada".to_owned() + " Lovelace";
  |                     +++++++++++

For more information about this error, try `rustc --explain E0369`.
error: could not compile `building` (bin "building") due to 1 previous error
```

**Concatenate** means join texts end to end. "string concatenation requires an owned `String` on the left": two literals only look at text, and neither has room to grow. The help's `to_owned()` makes a `String`, like `to_string()`. Using `+` on a `String` also uses that `String` up, a rule [[memory-and-ownership]] explains, so this course builds text with `push_str` and `format!`, which have no such catch: `format!("{} {}", "Ada", "Lovelace")` does the job here.

## Check yourself

```rust
fn main() {
    let mut laugh = String::from("ha");
    for _ in 0..3 {
        laugh.push_str("ha");
    }
    laugh.push('!');
    println!("{laugh}");
}
```

```quiz
id: predict-laugh
question: What does this program print?
options:
  - text: "`hahahaha!`"
    correct: true
  - text: "`hahaha!`"
    why: "The `String` starts with one \"ha\", and the loop adds three more."
  - text: "`ha!`"
    why: "`push_str` changes `laugh` each time round the loop."
explain: "One \"ha\" to start, three added by the loop (0, 1 and 2), then the `!`."
```

```rust
fn main() {
    let mut line = String::new();
    for n in 1..4 {
        line.push_str(&n.to_string());
        line.push('-');
    }
    println!("{line}");
}
```

```quiz
id: predict-separator
question: What does this program print?
options:
  - text: "`1-2-3-`"
    correct: true
  - text: "`1-2-3`"
    why: "The `-` is pushed after every number, the last one too. Putting it before every number but the first avoids that."
  - text: "`1-2-3-4-`"
    why: "`1..4` stops before 4."
explain: "Three turns, each adding a number and a dash. A separator added after each item leaves one at the end."
```

```rust
fn main() {
    let name = "tea";
    let label = format!("[{:>5}]", name);
    println!("{} {}", label, label.len());
}
```

```quiz
id: predict-format-width
question: What does this program print?
options:
  - text: "`[  tea] 7`"
    correct: true
  - text: "`[tea  ] 7`"
    why: "`>` puts the padding on the left, so the text is pushed to the right."
  - text: "`[  tea] 3`"
    why: "`label` is the whole formatted text: two brackets, two spaces and three letters."
explain: "`{:>5}` makes `tea` 5 characters wide, right-aligned, and the brackets add 2 more."
```

```rust
fn main() {
    let border = "=-".repeat(3);
    let title = format!("{border} {} {border}", "Menu");
    println!("{title}");
}
```

```quiz
id: predict-repeat
question: What does this program print?
options:
  - text: "`=-=-=- Menu =-=-=-`"
    correct: true
  - text: "`=-=- Menu =-=-`"
    why: "`repeat(3)` writes the text three times: `=-=-=-`."
  - text: "`{border} Menu {border}`"
    why: "`format!` fills in a variable's name in braces, as `println!` does."
explain: "`border` is \"=-=-=-\", and `format!` puts it on both sides of \"Menu\"."
```

```quiz
id: format-or-println
question: What is the difference between `format!` and `println!`?
options:
  - text: "`format!` gives back the text as a `String`; `println!` prints it"
    correct: true
  - text: "`format!` cannot use widths such as `{:>5}`"
    why: "Both take exactly the same placeholders."
  - text: "`println!` can only print a `&str`"
    why: "`println!` prints numbers, `char`s, `String`s and more, as does `format!`."
explain: "Use `format!` when you need the text in a variable, a function's return value or a bigger `String`."
```

## Practice

The **Prepare the sandbox for this task** button makes `~/lab/text/progress`, a program, and `~/lab/text/price_tags`, a library, if they are not there yet.

```task
id: fix-progress-bar
title: Fix the progress bar
goal: |
  `~/lab/text/progress` should draw a bar of 8 steps with 3 of them done, and it does not build. Fix it, reading each error as it comes (fixing the first may show you a second), so that it prints exactly this line, with no warnings:

  ```text
  [###.....] 3 of 8
  ```
hints:
  - "`push` adds one `char`, written in single quotes."
  - "A `String` that changes must be declared with `let mut`."
folder: /home/learner/lab/text/progress
setup: |
  @include shared/building.sh
checks:
  - name: The program prints the bar
    run: sy-run /home/learner/lab/text/progress
    expect: "[###.....] 3 of 8"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/progress
    expect: no warnings
solution: |
  cd /home/learner/lab/text/progress
  cat > src/main.rs <<'RS'
  fn main() {
      let done = 3;
      let total = 8;
      let mut bar = String::from("[");

      for _ in 0..done {
          bar.push('#');
      }
      for _ in done..total {
          bar.push('.');
      }
      bar.push(']');

      println!("{bar} {done} of {total}");
  }
  RS
  cargo run
```

```task
id: price-tag
title: Price tags
goal: |
  In `~/lab/text/price_tags/src/lib.rs`, finish `price_tag`. It takes an item's name and its price in whole cents, and returns the tag as a `String`: the name, a colon and a space, then the price in euros with exactly two digits after the point. For example:

  - `price_tag("bread", 250)` is `"bread: 2.50"`
  - `price_tag("milk", 99)` is `"milk: 0.99"`
  - `price_tag("gum", 5)` is `"gum: 0.05"`
  - `price_tag("cheese", 1205)` is `"cheese: 12.05"`

  Replace the `todo!()` with your code. The build must have no warnings.
hints:
  - "The euros are `cents / 100` and the cents left over are `cents % 100`."
  - "`format!(\"{item}: {}.{:02}\", ...)` pads the cents to two digits, so 5 becomes `05`."
folder: /home/learner/lab/text/price_tags
setup: |
  @include shared/building.sh
checks:
  - name: Prices of a euro or more
    run: |
      sy-test /home/learner/lab/text/price_tags <<'RS'
      use price_tags::price_tag;
      #[test]
      fn euros() { assert_eq!(price_tag("bread", 250), "bread: 2.50"); assert_eq!(price_tag("cheese", 1205), "cheese: 12.05"); assert_eq!(price_tag("cake", 2000), "cake: 20.00"); }
      RS
    expect: ok
  - name: Prices under a euro keep their zeros
    run: |
      sy-test /home/learner/lab/text/price_tags <<'RS'
      use price_tags::price_tag;
      #[test]
      fn cents() { assert_eq!(price_tag("milk", 99), "milk: 0.99"); assert_eq!(price_tag("gum", 5), "gum: 0.05"); assert_eq!(price_tag("water", 0), "water: 0.00"); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/text/price_tags
    expect: no warnings
solution: |
  cd /home/learner/lab/text/price_tags
  cat > src/lib.rs <<'RS'
  // The tag for an item that costs `cents` cents: "bread: 2.50" for bread at 250.
  pub fn price_tag(item: &str, cents: u32) -> String {
      format!("{item}: {}.{:02}", cents / 100, cents % 100)
  }
  RS
  cargo build
```

````mistakes Common mistakes
- **Giving `push` a piece of text.** `push` takes one `char`; for text in double quotes, use `push_str`:

  ```text
  error[E0308]: mismatched types
     3 |     list.push(", milk");
       |          ---- ^^^^^^^^ expected `char`, found `&str`
  help: you might have meant to use `push_str`
  ```

  The error's `note: method defined here` points into Rust's own library, at the line where `push` is written, showing that it takes `ch: char`.
- **Giving `push_str` a `char`.** It wants a `&str`, so double quotes:

  ```text
  error[E0308]: mismatched types
     3 |     list.push_str(',');
       |          -------- ^^^ expected `&str`, found `char`
  help: if you meant to write a string literal, use double quotes
  ```

- **Forgetting `mut`.** Adding to a `String` changes it:

  ```text
  error[E0596]: cannot borrow `list` as mutable, as it is not declared as mutable
  3 |     list.push_str(", milk");
    |     ^^^^ cannot borrow as mutable
  help: consider changing this to be mutable
  ```

  "Borrow as mutable" means "lend it to a method that changes it", which [[memory-and-ownership]] explains; the fix is `let mut list`.
- **Pushing a number.** `push_str` takes text. Turn the number into text first, `&items.to_string()`, or build the line with `format!`:

  ```text
  error[E0308]: mismatched types
     4 |     line.push_str(items);
       |          -------- ^^^^^ expected `&str`, found integer
  ```

- **Joining two literals with `+`.** E0369, "cannot add `&str` to `&str`". Use `format!`.
- **A separator after the last item.** No error; the text just ends in `, `. Add the separator before each item that is not the first.
````

## Words from this lesson

- **`push`**: the method that adds one `char` to the end of a `String`.
- **`push_str`**: the method that adds a `&str` to the end of a `String`.
- **`is_empty`**: the method that is `true` when a string holds no text.
- **separator**: text that goes between the items of a list, such as `", "`.
- **`format!`**: makes a `String` from text and `{}` placeholders, the way `println!` prints them.
- **newline**: the character `'\n'`, which ends a line of text.
- **`repeat`**: the method that makes a `String` of a text written a number of times.
- **concatenate**: join pieces of text end to end.
