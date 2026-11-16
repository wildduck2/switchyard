---
id: printing-values
title: Printing values
summary: "`println!` and `print!` fill a format string's placeholders with values. This lesson covers the two views, `{}` for people and `{:?}` for programmers, then widths, alignment and decimal places, so your output lines up like a receipt or a timetable."
minutes: 30
objectives:
  - Print with print! and println!, filling a format string's placeholders in order or by position
  - Choose between {} for people and {:?} for debugging, and say what each shows
  - Line output up in columns with a width and an alignment, and round decimals with a precision
  - Read the compiler's errors for placeholders and values that do not match
sources:
  - title: Module std::fmt
    url: https://doc.rust-lang.org/std/fmt/index.html
  - title: Rust by Example, Formatted print
    url: https://doc.rust-lang.org/rust-by-example/hello/print.html
  - title: Macro std::println
    url: https://doc.rust-lang.org/std/macro.println.html
resources:
  - title: Rust by Example, Debug
    url: https://doc.rust-lang.org/rust-by-example/hello/print/print_debug.html
    kind: guide
    note: "More on `{:?}`, including the pretty form `{:#?}` you will use for bigger values later."
  - title: Rust by Example, Formatting
    url: https://doc.rust-lang.org/rust-by-example/hello/print/fmt.html
    kind: guide
    note: More format specifiers, such as hexadecimal and binary, which [[how-computers-store-data]] uses.
---

## Output that lines up

A shop's receipt has the item names in one column and the prices in another, every price with two decimal places
and its digits lined up on the right. A train station's board does the same with destinations, platforms and
times. Output like that is easy to read because someone decided exactly how each value is printed. This lesson shows
how to make those decisions in Rust, and how to print a value so that you can see exactly what it is.

## `print!` and `println!`

You have used `println!` since your first program, and you met its partner, `print!`, in [[what-programming-is]]: it
prints the same way but does not end the line, so whatever comes next goes on the same line. Make this lesson's
project:

```console runnable
$ mkdir -p ~/lab/values-and-types
$ cd ~/lab/values-and-types
$ cargo new printing
    Creating binary (application) `printing` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd printing
```

Put this in `src/main.rs`:

```rust
fn main() {
    print!("Loading");
    print!("...");
    println!("done");
    println!();
    println!("Next line");
}
```

```console runnable
$ cargo run
   Compiling printing v0.1.0 (/home/learner/lab/values-and-types/printing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/printing`
Loading...done

Next line
```

- The two `print!` lines and the first `println!` all print on one line: `print!` adds nothing at the end, and
  `println!` adds a new line, `\n`.
- `println!()` with nothing in it prints only the new line, which makes an empty line.

Everything a program prints this way goes to its **standard output**: the main stream of text a program sends out.
In a terminal, standard output appears on the screen. The checks in this course's tasks read your program's
standard output to see what it printed.

The `!` in the names marks them as **macros**, as you saw in [[what-programming-is]]. A macro is a piece of code
that writes more code for you while the program is compiled. That is how the compiler can check your placeholders
against your values before the program runs, as you will see at the end of this lesson.

Every program after this one in the lesson goes into `src/main.rs` in place of the one before: replace everything in
the file, save, and run `cargo run`.

## Format strings and arguments

The text in quotes at the start of a `println!` is its **format string**: what to print, with placeholders where the
values go. The values after it, separated by commas, are its **arguments**: as with a command in the terminal,
they tell it what to work on.

```rust
fn main() {
    println!("{} costs {} and weighs {} kg", "bread", 2.5, 0.8);
    println!("{0} and {1}, then {0} again", "tea", "toast");
    println!("Use {{}} to print a value");
}
```

```console runnable
$ cargo run
   Compiling printing v0.1.0 (/home/learner/lab/values-and-types/printing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/printing`
bread costs 2.5 and weighs 0.8 kg
tea and toast, then tea again
Use {} to print a value
```

- The first line has three placeholders and three arguments. They are filled in order: the first `{}` gets the first
  argument, the second gets the second, and so on.
- In the second line, a number inside the braces picks an argument by its position, counting from 0. `{0}` is
  `"tea"` and `{1}` is `"toast"`, and `{0}` can be used twice.
- To print a brace itself, double it: `{{` prints `{` and `}}` prints `}`.

## Two views: `{}` and `{:?}`

Every type in this module can be printed two ways:

- `{}` is the **Display** view, for the people who use your program: plain, tidy, no quotes.
- `{:?}` is the **Debug** view, for you while you look for a mistake: the value written as it would be in code.

```rust
fn main() {
    println!("{} costs {}", "bread", 2.5);
    println!("{:?} costs {:?}", "bread", 2.5);
    println!("{} {:?}", 'F', 'F');
    println!("{} {:?}", 3.0, 3.0);
    println!("{} {:?}", "milk ", "milk ");
    println!("{} {:?}", "two\nlines", "two\nlines");
}
```

```console runnable
$ cargo run
   Compiling printing v0.1.0 (/home/learner/lab/values-and-types/printing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/printing`
bread costs 2.5
"bread" costs 2.5
F 'F'
3 3.0
milk  "milk "
two
lines "two\nlines"
```

| Value | `{}` prints | `{:?}` prints |
| --- | --- | --- |
| `"bread"` | bread | "bread" |
| `'F'` | F | 'F' |
| `3.0` | 3 | 3.0 |
| `"milk "` | milk (and an invisible space) | "milk " |
| `"two\nlines"` | two lines of output | "two\nlines" |

The Debug view is the one to reach for when output looks right but is not. `"milk "` ends with a space, which `{}`
prints as nothing you can see; the quotes of `{:?}` show it. A new line inside text is shown as `\n` instead of
breaking the line. Later in the course, lists and records of your own can be printed with `{:?}` too, long before you
decide how they should look to a person.

## Width and alignment

A number after a colon in the placeholder is a **width**: the least number of characters the value takes up. If the
value is shorter, the rest is filled with spaces, called **padding**. The square brackets in this program only show
where each value starts and ends:

```rust
fn main() {
    println!("[{:8}]", "milk");
    println!("[{:8}]", 42);
    println!("[{:<8}]", 42);
    println!("[{:>8}]", "milk");
    println!("[{:^8}]", "milk");
    println!("[{:-^12}]", "menu");
    println!("[{:03}]", 7);
    println!("[{:3}]", "elephant");
}
```

```console runnable
$ cargo run
   Compiling printing v0.1.0 (/home/learner/lab/values-and-types/printing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/printing`
[milk    ]
[      42]
[42      ]
[    milk]
[  milk  ]
[----menu----]
[007]
[elephant]
```

- `{:8}` makes each value 8 characters wide. By default, text goes to the left and numbers to the right, the way
  you would write them in a table.
- An **alignment** before the width chooses: `<` for left, `>` for right, `^` for the centre.
- A character before the alignment is the **fill**, used for padding instead of a space: `{:-^12}` centres `menu`
  in 12 characters of dashes.
- A `0` before the width pads a number with zeros: `{:03}` prints 7 as `007`, as on a ticket number.
- A width is a minimum, never a limit. `elephant` has 8 characters, so `{:3}` prints all of it; Rust never cuts a
  value short.

## Decimal places

A dot and a number in the placeholder is a **precision**: for a float, how many digits to print after the point.
The value is **rounded** to that many places:

```rust
fn main() {
    println!("{:.2}", 3.14159);
    println!("{:.1}", 36.66);
    println!("{:.0}", 7.8);
    println!("{:.2}", 2.5);
    println!("[{:8.2}]", 2.5);
    println!("[{:<8.2}]", 2.5);
}
```

```console runnable
$ cargo run
   Compiling printing v0.1.0 (/home/learner/lab/values-and-types/printing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/printing`
3.14
36.7
8
2.50
[    2.50]
[2.50    ]
```

- `{:.2}` rounds 3.14159 to two places, `3.14`, and `{:.1}` rounds 36.66 up to `36.7`.
- `{:.0}` prints no decimals at all: 7.8 rounds to `8`.
- A precision can add digits too: 2.5 becomes `2.50`, which is how a price should look.
- Width and precision go together, width first: `{:8.2}` is 8 characters wide with 2 decimal places. An alignment
  goes in front of both, as in `{:<8.2}`.

Rounding happens only in what is printed. The value itself does not change.

```figure values-and-types-placeholder-parts
Each part of the placeholder sets one thing, and the parts always come in this order: fill, alignment, width, precision.
```

## Putting it together: a timetable

The pieces combine into one placeholder in this order: fill and alignment, then `0` if you want zeros, then width,
then precision. A station board, with a separate width for each column:

```rust
fn main() {
    println!("{:<12}{:>8}{:>10}", "To", "Platform", "Leaves");
    println!("{:<12}{:>8}{:>10}", "Leeds", 4, "09:15");
    println!("{:<12}{:>8}{:>10}", "York", 11, "09:40");
    println!("{:<12}{:>8}{:>10}", "Edinburgh", 2, "10:05");
    println!("{:-<30}", "");
    println!("{:<12}{:>18.2}", "Fare to York", 23.5);
}
```

```console runnable
$ cargo run
   Compiling printing v0.1.0 (/home/learner/lab/values-and-types/printing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/printing`
To          Platform    Leaves
Leeds              4     09:15
York              11     09:40
Edinburgh          2     10:05
------------------------------
Fare to York             23.50
```

- Every row uses the same three widths, 12, 8 and 10, so the columns line up, whatever the values.
- The header uses the same widths and alignments as the rows, so `Platform` sits over the platform numbers.
- `{:-<30}` with the empty string `""` prints nothing, padded with 30 dashes: a ruled line.
- The fare line splits its 30 characters as 12 and 18, and rounds 23.5 to `23.50`.

## When placeholders and values do not match

`println!` checks, while compiling, that every placeholder has a value and every value has a placeholder. One value
short:

```rust
fn main() {
    println!("{} costs {}", "bread");
}
```

```console runnable
$ cargo run
   Compiling printing v0.1.0 (/home/learner/lab/values-and-types/printing)
error: 2 positional arguments in format string, but there is 1 argument
 --> src/main.rs:2:15
  |
2 |     println!("{} costs {}", "bread");
  |               ^^       ^^   -------

error: could not compile `printing` (bin "printing") due to 1 previous error
```

A **positional argument** is one filled in order, as `{}` is. The drawing marks the two placeholders with `^^` and
the one argument with dashes, so you can count them. Many languages would print `bread costs` and something odd, or
stop with an error while the program runs; Rust catches it before. The other errors of this kind are in the
mistakes below.

## Check yourself

```quiz
id: right-aligned
question: "What does `println!(\"[{:>5}]\", 42);` print?"
options:
  - text: "`[   42]`"
    correct: true
  - text: "`[42   ]`"
    why: "`>` aligns to the right. `<` would put 42 on the left."
  - text: "`[42]`"
    why: "A width of 5 pads the two digits with three spaces."
explain: "The width makes the value 5 characters wide, and `>` puts the padding on the left."
```

```quiz
id: two-places
question: "What does `println!(\"{:.2}\", 3.14159);` print?"
options:
  - text: "`3.14`"
    correct: true
  - text: "`3.14159`"
    why: "`.2` is a precision: two digits after the point."
  - text: "`  3.14159`"
    why: "A number after a dot is a precision, not a width. A width comes before the dot."
explain: "`{:.2}` rounds a float to two decimal places in what is printed."
```

```quiz
id: round-up
question: "What does `println!(\"{:.1}\", 9.99);` print?"
options:
  - text: "`10.0`"
    correct: true
  - text: "`9.9`"
    why: "A precision rounds, it does not just cut: 9.99 is closer to 10.0 than to 9.9."
  - text: "`9.99`"
    why: "`.1` keeps one digit after the point."
explain: "Rounding 9.99 to one place carries all the way up, to `10.0`."
```

```quiz
id: zero-padded
question: "What does `println!(\"{:03}\", 7);` print?"
options:
  - text: "`007`"
    correct: true
  - text: "`  7`"
    why: "The `0` before the width pads with zeros instead of spaces."
  - text: "`7.000`"
    why: "There is no dot, so this is a width, not a precision."
explain: "`{:03}`: at least 3 characters wide, padded with zeros."
```

```quiz
id: print-no-newline
question: "What does this print? `print!(\"a\"); print!(\"b\"); println!(\"c\");`"
options:
  - text: "`abc`, on one line"
    correct: true
  - text: "`a`, `b` and `c` on three lines"
    why: "`print!` does not end the line; only `println!` does."
  - text: "`ab` on one line and `c` on the next"
    why: "Nothing ends the line until the `println!`, which prints `c` and then the new line."
explain: "`print!` leaves the line open, so all three letters land on one line."
```

```quiz
id: by-position
question: "What does `println!(\"{1} {0}\", \"world\", \"hello\");` print?"
options:
  - text: "`hello world`"
    correct: true
  - text: "`world hello`"
    why: "`{1}` is the argument at position 1, counting from 0: `\"hello\"`."
  - text: It does not build
    why: "Numbers in the braces pick arguments by position; both exist."
explain: "Positions count from 0, so `{0}` is the first argument and `{1}` the second."
```

```quiz
id: width-minimum
question: "What does `println!(\"[{:3}]\", \"elephant\");` print?"
options:
  - text: "`[elephant]`"
    correct: true
  - text: "`[ele]`"
    why: "A width is a minimum. Rust never cuts a value to fit it."
  - text: It does not build
    why: "Any width works with any value."
explain: "`elephant` is already longer than 3 characters, so there is nothing to pad."
```

```command
id: two-decimals-placeholder
question: "Write the placeholder that prints a float with exactly two digits after the decimal point."
accept: ["{:.2}"]
pattern: '^\{:\.2\}$'
placeholder: "{…}"
explain: "A dot and a number after the colon set the precision."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their projects in `~/lab/values-and-types`, if they
are not there: `receipt` and `shopping_log`.

```task
id: line-up-the-receipt
title: Line up the receipt
goal: |
  `~/lab/values-and-types/receipt` prints a receipt, but nothing lines up: each line is a name, a space and a price. Change its placeholders, not its values, so that the names are in a column 10 characters wide, aligned left, and the prices in a column 8 characters wide, aligned right, each price with two decimal places. The header's `Price` is right-aligned in the same 8 characters. The program then prints these five lines:

      Item         Price
      milk          1.20
      bread         2.50
      apples        3.05
      Total         6.75

  The prices stay the numbers `1.2`, `2.5`, `3.05` and `6.75` in the code.
hints:
  - "Replace the two placeholders and the space between them with `{:<10}{:>8}`."
  - "For the prices, add a precision after the width: `{:>8.2}`."
folder: /home/learner/lab/values-and-types/receipt
setup: |
  @include shared/printing.sh
checks:
  - name: The receipt lines up
    run: sy-run /home/learner/lab/values-and-types/receipt
    expect: |-
      Item         Price
      milk          1.20
      bread         2.50
      apples        3.05
      Total         6.75
  - name: The four prices are still numbers, printed with two decimal places
    run: |
      grep -c -E '\.2\}' /home/learner/lab/values-and-types/receipt/src/main.rs
      grep -c -E ',[[:space:]]*(1\.2|2\.5|3\.05|6\.75)[[:space:]]*\)' /home/learner/lab/values-and-types/receipt/src/main.rs
    expect: |-
      4
      4
solution: |
  cd /home/learner/lab/values-and-types/receipt
  cat > src/main.rs <<'RS'
  fn main() {
      println!("{:<10}{:>8}", "Item", "Price");
      println!("{:<10}{:>8.2}", "milk", 1.2);
      println!("{:<10}{:>8.2}", "bread", 2.5);
      println!("{:<10}{:>8.2}", "apples", 3.05);
      println!("{:<10}{:>8.2}", "Total", 6.75);
  }
  RS
  cargo run
```

```task
id: show-the-spaces
title: Show what is really there
goal: |
  `~/lab/values-and-types/shopping_log` prints four shopping items, and its output looks almost right. But one item ends with a space, one is empty, and one starts with a space, and `{}` hides all three problems. Change the program to print every item with the Debug view, so that it prints `"bread"`, `"milk "`, `""` and `" eggs"`, quotes included, on four lines.
hints:
  - "The Debug placeholder is `{:?}`."
  - "Change the placeholders only; the values must stay as they are, so the problems show."
folder: /home/learner/lab/values-and-types/shopping_log
setup: |
  @include shared/printing.sh
checks:
  - name: The program prints the four items in the Debug view
    run: sy-run /home/learner/lab/values-and-types/shopping_log
    expect: |-
      "bread"
      "milk "
      ""
      " eggs"
  - name: All four lines use the Debug placeholder
    run: grep -c -F '{:?}' /home/learner/lab/values-and-types/shopping_log/src/main.rs
    expect: "4"
solution: |
  cd /home/learner/lab/values-and-types/shopping_log
  cat > src/main.rs <<'RS'
  fn main() {
      println!("{:?}", "bread");
      println!("{:?}", "milk ");
      println!("{:?}", "");
      println!("{:?}", " eggs");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **More placeholders than values.** `println!("{} costs {}", "bread");` gives error: 2 positional arguments in format string, but there is 1 argument. Count the `{}` and the values after the format string.
- **A value with no placeholder.** `println!("bread costs", 2.5);` gives error: argument never used, and the help: format specifiers use curly braces, consider adding a format specifier, which shows where a `{}` could go.
- **Braces meant as text.** `println!("Use {} to print a value");` gives error: 1 positional argument in format string, but no arguments were given. To print braces, double them: `{{}}`.
- **A brace left open.** `println!("{:.2", 2.5);` gives error: invalid format string: expected `}` but string was terminated, with a note that says how to print a `{`.
- **Forgetting the colon.** `{?}` gives error: invalid format string: expected `}`, found `?`, and the help: add a colon before the format specifier: `:?`.
- **A value where the format string goes.** `println!(2.5);` gives error: format argument must be a string literal, and the help shows `println!("{}", 2.5);`.
```

## Words from this lesson

- **`print!`**: prints like `println!`, but does not end the line.
- **standard output**: the main stream of text a program prints, which the terminal shows and the checks read.
- **macro**: code that writes more code while the program is compiled; its name ends in `!`, as in `println!`.
- **format string**: the text in quotes at the start of `println!`, with placeholders where values go.
- **argument**: a value given to `println!` after the format string, to fill a placeholder.
- **positional argument**: an argument filled in order, or picked by its position counting from 0, as in `{1}`.
- **Display**: the `{}` view, plain output for the people using your program.
- **Debug**: the `{:?}` view, a value as it is written in code, for finding mistakes.
- **width**: the least number of characters a value takes, as in `{:8}`.
- **padding**: the spaces, or fill characters, that make a value up to its width.
- **alignment**: where a value sits in its width: `<` left, `>` right, `^` centre.
- **fill**: the character used for padding instead of a space, as in `{:-^12}`.
- **precision**: how many digits to print after the point, as in `{:.2}`.
- **round**: replace a number with the nearest one that has fewer digits, as 36.66 becomes 36.7.
