---
id: formatting-and-display
title: Formatting and display
summary: "`Display` is the trait behind `{}`, and it is written by hand: one `fmt` method that writes into a `Formatter`. Then the full format syntax: positional, named and captured arguments, width, fill and alignment, sign, `#` and `0`, precision, escaped braces, and the compile errors for a format string that does not match its arguments. Make your own `Display` respect width with `Formatter::pad`, and append to a `String` with `write!` and `writeln!`."
minutes: 40
objectives:
  - Implement `Display` for a struct, and read the E0308 a stray semicolon in `fmt` causes
  - Pick arguments by position, by name and by capturing a variable, and read the errors for a format string that does not match its arguments
  - Use width, fill, alignment, sign, `#`, `0` and precision, and predict what each prints
  - Make a `Display` implementation respect width and alignment with `Formatter::pad`, and append formatted text to a `String` with `write!` and `writeln!`
sources:
  - title: Module std::fmt
    url: https://doc.rust-lang.org/std/fmt/index.html
  - title: Trait std::fmt::Display
    url: https://doc.rust-lang.org/std/fmt/trait.Display.html
  - title: The Rust Programming Language, 5.2 An Example Program Using Structs
    url: https://doc.rust-lang.org/book/ch05-02-example-structs.html
resources:
  - title: Struct std::fmt::Formatter
    url: https://doc.rust-lang.org/std/fmt/struct.Formatter.html
    kind: reference
    note: "`pad`, `width`, `precision`, `alternate` and the rest of what a `fmt` method can ask about the format spec."
  - title: Macro std::write
    url: https://doc.rust-lang.org/std/macro.write.html
    kind: reference
    note: "`write!` into a `String` through `fmt::Write`, or into a file or socket through `io::Write`."
---

## Display for your own type

`println!("{}", rect)` needs `Rectangle` to implement `Display`, and `#[derive(Display)]` does not exist. The standard library's documentation says why: "`Display` is similar to `Debug`, but `Display` is for user-facing output, and so cannot be derived." There is no single right way to show a rectangle to a person, so you write it. The examples run in the `rectangles` package: `cd ~/lab/rectangles`, or `cargo new rectangles` in `~/lab` if it is not there.

```console runnable
$ cat src/main.rs
use std::fmt;

#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl fmt::Display for Rectangle {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}x{}", self.width, self.height)
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    println!("{rect}");
    println!("{rect:?}");
    let text = rect.to_string();
    println!("{text} is {} bytes", text.len());
    let framed = format!("[{rect}]");
    println!("{framed}");
}
$ cargo run -q
30x50
Rectangle { width: 30, height: 50 }
30x50 is 5 bytes
[30x50]
```

Line by line:

- `use std::fmt;` brings the `fmt` module into scope, so the code can write `fmt::Display`, `fmt::Formatter` and `fmt::Result` rather than `std::fmt::…` each time.
- `impl fmt::Display for Rectangle` implements the trait `Display` for the type `Rectangle`. It is an `impl` block like the ones for methods, but it supplies the methods a trait asks for. `Display` asks for one, `fmt`. Traits in full are in [[generics-and-traits]].
- `fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result` is the signature the trait fixes. The standard library writes it `Formatter<'_>`, which is the same type with its lifetime shown; lifetimes are in [[lifetimes]].
- `write!(f, "{}x{}", …)` works like `format!`, but writes into `f` instead of building a `String`. It returns a `fmt::Result`, and as the tail expression of `fmt`, that is what `fmt` returns.

`{rect}` now prints with `Display`, `30x50`, and `{rect:?}` still prints with `Debug`. `to_string` came for free: std::fmt says "To convert a single value to a string, use the `to_string` method. This will use the `Display` formatting trait." And `format!` builds a `String` with the same syntax as `println!`.

The two traits have different jobs. std::fmt: "`fmt::Display` implementations assert that the type can be faithfully represented as a UTF-8 string at all times. It is not expected that all types implement the `Display` trait." And: "`fmt::Debug` implementations should be implemented for all public types. Output will typically represent the internal state as faithfully as possible."

The usual slip in a `fmt` method is a semicolon after `write!`:

```console runnable
$ cat src/main.rs
use std::fmt;

struct Rectangle {
    width: u32,
    height: u32,
}

impl fmt::Display for Rectangle {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}x{}", self.width, self.height);
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    println!("{rect}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0308]: mismatched types
  --> src/main.rs:9:46
   |
 9 |     fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
   |        ---                                   ^^^^^^^^^^^ expected `Result<(), Error>`, found `()`
   |        |
   |        implicitly returns `()` as its body has no tail or `return` expression
10 |         write!(f, "{}x{}", self.width, self.height);
   |                                                    - help: remove this semicolon to return this value
   |
   = note:   expected enum `Result<(), std::fmt::Error>`
           found unit type `()`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html): with the semicolon, `write!(…)` is a statement, the body has no tail expression, and `fmt` "implicitly returns `()`" where a `Result<(), std::fmt::Error>` is expected. The help line says to remove the semicolon. `fmt::Result` is that `Result` type under a shorter name. Formatting into a `String` never fails; std::fmt explains that `fmt` "only returns a `Result` because writing to the underlying stream might fail", and that an implementation should return an error only when the `Formatter` gave it one.

## Choosing the arguments

A format string can take its arguments in order, by position, by name, or straight from a variable in scope:

```console runnable
$ cat src/main.rs
fn main() {
    let name = "Ada";
    let year = 1843;
    println!("{} wrote in {}", name, year);
    println!("{0} wrote in {1}; {0} again", name, year);
    println!("{who} wrote in {when}", who = name, when = year);
    println!("{name} wrote in {year}");
    println!("{name} wrote in {}", year + 1);
    println!("{1} {} {0} {}", 1, 2);
}
$ cargo run -q
Ada wrote in 1843
Ada wrote in 1843; Ada again
Ada wrote in 1843
Ada wrote in 1843
Ada wrote in 1844
2 1 1 2
```

- `{}` takes the next argument in order: `name`, then `year`.
- `{0}` and `{1}` take arguments by position, counting from 0, and a position can repeat: `{0}` prints `Ada` twice.
- `who = name, when = year` are named arguments, and `{who}` and `{when}` use them.
- `{name}` and `{year}` with no arguments at all **capture** the variables of those names. std::fmt: "If a named parameter does not appear in the argument list, `format!` will reference a variable with that name in the current scope."
- Only a plain variable name can be captured. `year + 1` is an expression, so it goes in the argument list, and `{name}` and `{}` mix in one string.
- `{1} {} {0} {}` prints `2 1 1 2`. The `{}`s keep their own count, ignoring the numbered ones: "parameters that explicitly name their argument do not affect parameters that do not name an argument in terms of positional specifiers." It works; it does not read well.

The compiler checks every format string against its arguments. std::fmt: "It is required by the compiler for this to be a string literal; it cannot be a variable passed in (in order to perform validity checking)." Mismatches are compile errors:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    println!("{} by {}", rect.width);
    println!("{}", rect.width, rect.height);
    println!("{rect.width}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error: 2 positional arguments in format string, but there is 1 argument
  --> src/main.rs:11:15
   |
11 |     println!("{} by {}", rect.width);
   |               ^^    ^^   ----------

error: argument never used
  --> src/main.rs:12:32
   |
12 |     println!("{}", rect.width, rect.height);
   |              ----              ^^^^^^^^^^^ argument never used
   |              |
   |              formatting specifier missing

error: invalid format string: field access isn't supported
  --> src/main.rs:13:16
   |
13 |     println!("{rect.width}");
   |                ^^^^^^^^^^ not supported in format string
   |
   = note: consider moving this expression to a local variable and then using the local here instead
help: consider using a positional formatting argument instead
   |
13 -     println!("{rect.width}");
13 +     println!("{0}", rect.width);
   |

error: could not compile `rectangles` (bin "rectangles") due to 3 previous errors
```

Three errors, none with a code, all from the format string. Two `{}` with one argument. An extra argument with no `{}` for it, "argument never used"; std::fmt: "A format string is required to use all of its arguments, otherwise it is a compile-time error." And `{rect.width}`: "field access isn't supported" inside the braces. The help moves it to the argument list, and the note suggests a local variable, which `{name}` can then capture.

## The format spec

After the colon in `{:…}` comes the **format spec**. std::fmt gives its grammar; every part is optional, and the parts that are present come in this order:

```text
format_spec := [[fill]align][sign]['#']['0'][width]['.' precision][type]
```

### Width, fill and alignment

```console runnable
$ cat src/main.rs
fn main() {
    println!("[{:5}]", 42);
    println!("[{:5}]", "ab");
    println!("[{:<5}]", 42);
    println!("[{:^5}]", "ab");
    println!("[{:>5}]", "ab");
    println!("[{:*^9}]", "mid");
    println!("[{:-<9}]", 7);
    let w = 7;
    println!("[{:>w$}]", "ab");
    println!("[{:>1$}]", "ab", 4);
    println!("[{:2}]", "longer than two");
}
$ cargo run -q
[   42]
[ab   ]
[42   ]
[ ab  ]
[   ab]
[***mid***]
[7--------]
[     ab]
[  ab]
[longer than two]
```

- `{:5}` pads to at least 5 characters. Numbers go right and text goes left by default. std::fmt: "The default fill/alignment for non-numerics is a space and left-aligned. The default for numeric formatters is also a space character but with right-alignment."
- `<`, `^` and `>` align left, center and right. Centering `ab` in 5 leaves 3 spaces, and the odd one goes on the right.
- A character before the alignment is the fill: `*^9` centers in stars, `-<9` pads with dashes.
- `w$` takes the width from the variable `w`, and `1$` from argument 1. The argument used as a width must be a `usize`.
- Width is a minimum. `longer than two` is not cut to 2 characters.

### Sign, `#`, `0` and the type

```console runnable
$ cat src/main.rs
fn main() {
    println!("{:+} {:+} {}", 5, -5, -5);
    println!(
        "{:x} {:X} {:#x} {:o} {:#o} {:b} {:#b}",
        255, 255, 255, 8, 8, 5, 5
    );
    println!("{:08} {:08} {:+08}", 42, -42, 42);
    println!("{:#010x} {:#010b}", 255, 5);
    println!("{:e} {:E}", 1234.5, 0.00012);
}
$ cargo run -q
+5 -5 -5
ff FF 0xff 10 0o10 101 0b101
00000042 -0000042 +0000042
0x000000ff 0b00000101
1.2345e3 1.2E-4
```

`cargo fmt` split the long `println!` over several lines; it does that to every file in the package.

- `+` prints the sign of positive numbers too. Negative numbers always get theirs.
- The letter at the end chooses a trait other than `Display`: `x` and `X` hexadecimal, `o` octal, `b` binary, `e` and `E` scientific notation, and `?` is `Debug`.
- `#` asks for the alternate form: `0x`, `0o` and `0b` prefixes, and with `?`, the pretty-printed `{:#?}`.
- `0` pads with zeros, after the sign: `-0000042` has one zero fewer than `00000042`, both 8 wide. With `#`, the prefix counts toward the width: `0x000000ff` is 10 characters.

| After the colon | Trait | `255` prints |
| --- | --- | --- |
| nothing | `Display` | `255` |
| `?` | `Debug` | `255` |
| `x`, `X` | `LowerHex`, `UpperHex` | `ff`, `FF` |
| `o` | `Octal` | `377` |
| `b` | `Binary` | `11111111` |
| `e`, `E` | `LowerExp`, `UpperExp` | `2.55e2`, `2.55E2` |

### Precision

```console runnable
$ cat src/main.rs
fn main() {
    let pi = 3.14159265;
    println!("{:.2} {:.0} {:.4}", pi, pi, pi);
    println!("[{:8.3}] [{:<8.3}] [{:08.3}] [{:+.1}]", pi, pi, pi, pi);
    println!("[{:.3}] [{:>6.3}]", "truncated", "truncated");
    println!("[{:.2}]", 7);
    let places = 1;
    println!("{pi:.places$} {:.*}", 3, pi);
    println!("{:.1} {:.1} {:.0} {:.0}", 0.25, 0.35, 2.5, 3.5);
}
$ cargo run -q
3.14 3 3.1416
[   3.142] [3.142   ] [0003.142] [+3.1]
[tru] [   tru]
[7]
3.1 3.142
0.2 0.3 2 4
```

- For floats, precision is the number of digits after the point: `3.14`, `3`, `3.1416`.
- It combines with the rest: `8.3` is 8 wide with 3 decimals, `08.3` pads with zeros, `+.1` adds the sign.
- For text it is a maximum width, and longer text is cut: `tru`. Then width and alignment apply to what is left.
- For integers it is ignored: `{:.2}` of `7` prints `7`. std::fmt: "For integral types, this is ignored."
- `.places$` takes the precision from a variable, and `.*` takes two arguments, the precision first and then the value: `3` and `pi` print `3.142`.
- The last line rounds. std::fmt: "Rust uses round half-to-even, which is the default rounding mode in IEEE 754": 0.25 rounds to `0.2`, 2.5 to `2` and 3.5 to `4`, each half going to the even digit. 0.35 is not a half at all: as an `f64` it is stored as 0.34999999999999997…, the nearest binary fraction, so it rounds down to `0.3`.

### Braces

A literal `{` or `}` is written twice:

```console runnable
$ cat src/main.rs
fn main() {
    let n = 5;
    println!("{{}} and {{{n}}}");
}
$ cargo run -q
{} and {5}
```

`{{}}` prints `{}`, and `{{{n}}}` is an escaped `{`, then `{n}`, then an escaped `}`. A single `{` starts a format, and the compiler says so:

```console runnable
$ cat src/main.rs
fn main() {
    let n = 5;
    println!("{ n is {n}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error: invalid format string: expected `}`, found `n`
 --> src/main.rs:3:17
  |
3 |     println!("{ n is {n}");
  |               - ^ expected `}` in format string
  |               |
  |               because of this opening brace
  |
  = note: if you intended to print `{`, you can escape it using `{{`

error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

## Display that respects width

Padding is not automatic for your own types:

```console runnable
$ cat src/main.rs
use std::fmt;

struct Rectangle {
    width: u32,
    height: u32,
}

impl fmt::Display for Rectangle {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}x{}", self.width, self.height)
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    println!("[{rect:>10}]");
    println!("[{:>10}]", rect.to_string());
}
$ cargo run -q
[30x50]
[     30x50]
```

`{rect:>10}` printed `30x50` with no padding at all. `write!` writes the text straight into the `Formatter` and ignores the spec it was asked for. std::fmt: "It is up to each format trait implementation to correctly adhere to the requested formatting parameters." The `to_string()` line pads, because there the `{:>10}` applies to a `String`, and `String`'s `Display` honors it.

`Formatter::pad` does the honoring: it "takes a string slice and emits it to the internal buffer after applying the relevant formatting flags specified". Build the text first, then pad it:

```console runnable
$ cat src/main.rs
use std::fmt;

struct Rectangle {
    width: u32,
    height: u32,
}

impl fmt::Display for Rectangle {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        let text = if f.alternate() {
            format!("{} by {}", self.width, self.height)
        } else {
            format!("{}x{}", self.width, self.height)
        };
        f.pad(&text)
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    println!("[{rect}]");
    println!("[{rect:>10}]");
    println!("[{rect:<10}]");
    println!("[{rect:.^10}]");
    println!("[{rect:#}]");
    println!("[{rect:>#12}]");
}
$ cargo run -q
[30x50]
[     30x50]
[30x50     ]
[..30x50...]
[30 by 50]
[    30 by 50]
```

Width, alignment and fill now work: `[     30x50]`, `[30x50     ]`, `[..30x50...]`. `f.alternate()` "determines if the `#` flag was specified", so `{rect:#}` prints the long form, `30 by 50`, and `{rect:>#12}` asks for both, with the parts in the grammar's order: alignment, then `#`, then width. The `Formatter` answers other questions the same way: `f.width()`, `f.precision()`, `f.fill()`, `f.sign_plus()`. `width` and `precision` return an `Option`, since the spec may not have one; `Option` is in [[enums-and-patterns]].

The price of `pad` is the `String` that `format!` builds on every call. For most types that is nothing to worry about.

## Writing into a String

`format!` builds a new `String` each time. `write!` and `writeln!` append to a `String` you already have. std::fmt: "This is used to prevent intermediate allocations of format strings and instead directly write the output."

```console runnable
$ cat src/main.rs
use std::fmt::Write;

fn main() {
    let mut report = String::new();
    for (name, score) in [("ada", 92), ("grace", 87), ("linus", 9)] {
        writeln!(report, "{name:<6}{score:>4}").unwrap();
    }
    print!("{report}");
    println!("{} bytes", report.len());
}
$ cargo run -q
ada     92
grace   87
linus    9
33 bytes
```

- `use std::fmt::Write;` brings in the trait whose method `write!` calls on a `String`.
- `writeln!` is `write!` plus a `\n`, as `println!` is `print!` plus one.
- `.unwrap()`: `writeln!` returns a `Result`, as `write!` did in `fmt`. Writing into a `String` cannot fail, and `.unwrap()` takes the value out of a `Result` that succeeded; it would panic on one that failed. `Result` is in [[error-handling]].
- `print!` adds no newline. The report already ends with one.
- `{name:<6}{score:>4}` lines up the columns, and each line is 6 + 4 + 1 = 11 bytes: 33 for three.

Without the `use`, the macro has no method to call:

```console runnable
$ cat src/main.rs
fn main() {
    let mut report = String::new();
    writeln!(report, "{:<6}{:>4}", "ada", 92).unwrap();
    print!("{report}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0599]: cannot write into `String`
   --> src/main.rs:3:14
    |
  3 |     writeln!(report, "{:<6}{:>4}", "ada", 92).unwrap();
    |              ^^^^^^
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/fmt/mod.rs:214:8
    |
214 |     fn write_fmt(&mut self, args: Arguments<'_>) -> Result {
    |        --------- the method is available for `String` here
    |
note: must implement `io::Write`, `fmt::Write`, or have a `write_fmt` method
   --> src/main.rs:3:14
    |
  3 |     writeln!(report, "{:<6}{:>4}", "ada", 92).unwrap();
    |              ^^^^^^
    = help: items from traits can only be used if the trait is in scope
help: trait `Write` which provides `write_fmt` is implemented but not in scope; perhaps you want to import it
    |
  1 + use std::fmt::Write;
    |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

[E0599](https://doc.rust-lang.org/error_codes/E0599.html), "cannot write into `String`". The note says what is needed, `io::Write`, `fmt::Write` or a `write_fmt` method, and the help names the trait to import: `use std::fmt::Write;`. There are two `Write` traits: `std::fmt::Write` for strings, and `std::io::Write` for files, sockets and standard output, in [[cli-and-io]].

Without the `.unwrap()`, it compiles with a warning:

```console runnable
$ cat src/main.rs
use std::fmt::Write;

fn main() {
    let mut report = String::new();
    writeln!(report, "{:<6}{:>4}", "ada", 92);
    print!("{report}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
warning: unused `Result` that must be used
 --> src/main.rs:5:5
  |
5 |     writeln!(report, "{:<6}{:>4}", "ada", 92);
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: this `Result` may be an `Err` variant, which should be handled
  = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
  |
5 |     let _ = writeln!(report, "{:<6}{:>4}", "ada", 92);
  |     +++++++

warning: `rectangles` (bin "rectangles") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.21s
```

`#[must_use]` on `Result` makes an ignored one a warning: "this `Result` may be an `Err` variant, which should be handled". `let _ =` would silence it by throwing the `Result` away; `.unwrap()` says that a failure here would be a bug.

The whole family takes the same format strings:

| Macro | Writes to |
| --- | --- |
| `format!` | a new `String`, which it returns |
| `print!`, `println!` | standard output |
| `eprint!`, `eprintln!` | standard error |
| `write!`, `writeln!` | the writer given as the first argument |

## Check yourself

```quiz
id: why-display-by-hand
question: "Why is there no `#[derive(Display)]`?"
options:
  - text: "`Display` is output for people, and only the type's author knows what that should look like"
    correct: true
  - text: "`Display` has no methods to generate"
    why: "It has one, `fmt`. A derive could generate it, if there were one right answer."
  - text: "Derives only work on traits from `std::fmt`"
    why: "`Clone`, `PartialEq` and `Hash` derive and are not in `std::fmt`; `Debug` is in `std::fmt` and derives."
explain: "`Debug` shows the fields, and a derive can do that. `Display` is a choice, such as `30x50` or `30 by 50`."
```

```quiz
id: default-alignment
question: "What do `format!(\"[{:5}]\", \"ab\")` and `format!(\"[{:5}]\", 42)` return?"
options:
  - text: "`[ab   ]` and `[   42]`"
    correct: true
  - text: "`[   ab]` and `[   42]`"
    why: "Text goes left by default; only numbers go right."
  - text: "`[ab]` and `[42]`"
    why: "A width pads to at least that many characters."
explain: "Without an alignment, text is left-aligned and numbers right-aligned. `<`, `^` and `>` choose."
```

```quiz
id: precision-on-text
question: "What does `format!(\"{:.3}\", \"truncated\")` return?"
options:
  - text: "`tru`"
    correct: true
  - text: "`truncated`"
    why: "For text, precision is a maximum width, and longer text is cut."
  - text: "It does not compile: precision is for numbers"
    why: "Precision works on text as a maximum width. On integers it is ignored."
explain: "For floats, precision counts digits after the point. For text it cuts. For integers it does nothing."
```

```quiz
id: write-ignores-width
question: "A `Display` implementation ends with `write!(f, \"{}x{}\", self.width, self.height)`. What does `{rect:>10}` print for a 30 by 50 rectangle?"
options:
  - text: "`30x50`, with no padding"
    correct: true
  - text: "`     30x50`"
    why: "Padding is up to the implementation, and `write!` ignores the width. `f.pad` would apply it."
  - text: "A compile error: `Rectangle` does not support width"
    why: "Any format spec compiles for a `Display` type. Whether it has an effect depends on `fmt`."
explain: "Build the text, then end `fmt` with `f.pad(&text)` to honor width, fill and alignment."
```

```quiz
id: write-needs-trait
question: "`writeln!(report, \"{name}\")` with `report` a `String` fails with E0599, cannot write into `String`. What is missing?"
options:
  - text: "`use std::fmt::Write;`"
    correct: true
  - text: "`use std::io::Write;`"
    why: "`io::Write` is for files, sockets and standard output. `String` implements `fmt::Write`."
  - text: "`report` must be declared `mut`"
    why: "That is a different error, E0596. E0599 means the method `write_fmt` is not in scope."
explain: "A trait's methods can be called only when the trait is in scope. The help line names the `use`."
```

```quiz
id: only-a-name-is-captured
question: "`println!(\"{name} wrote in {}\", year + 1)` works and `println!(\"{rect.width}\")` does not. What is the rule?"
options:
  - text: "Only a plain variable name is captured from the surrounding scope: anything that is an expression, a field read included, goes in the argument list"
    correct: true
  - text: "Captures work for numbers and not for strings"
    correct: false
  - text: "A format string may not mix captures with positional arguments"
    correct: false
  - text: "Field reads are captured too, but only when the struct implements `Display`"
    correct: false
explain: "The format string is checked at compile time, which is also why it has to be a literal rather than a variable. A mismatch between the string and the arguments is an error, not a surprise at run time."
```

```command
id: format-the-package
question: Reformat every file in the package the way rustfmt lays it out.
accept: [cargo fmt]
pattern: '^cargo fmt$'
placeholder: cargo …
```

## Practice

```task
id: display-for-size
title: Display for a size
goal: |
  `~/lab/records/screen` prints a `Size` with `{screen}` and calls `screen.to_string()`, and fails with E0277 and E0599. Implement `Display` for `Size` so that the program prints `screen 1920x1080`, then `1920x1080 has 9 characters`.
hints:
  - "`Display` has one method, `fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result`, in an `impl fmt::Display for Size` block, with `use std::fmt;` at the top of the file."
  - "End `fmt` with `write!(f, …)` and no semicolon: its `fmt::Result` is what `fmt` returns."
  - "`to_string` comes with `Display`. There is nothing more to write for it."
folder: /home/learner/lab/records/screen
setup: |
  @include shared/display.sh
checks:
  - name: cargo run prints the size twice
    run: sy-run /home/learner/lab/records/screen
    expect: |
      screen 1920x1080
      1920x1080 has 9 characters
  - name: Size implements Display
    run: grep -c 'Display for Size' /home/learner/lab/records/screen/src/main.rs
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/screen
    expect: ok
solution: |
  cd /home/learner/lab/records/screen
  cat > src/main.rs <<'RS'
  use std::fmt;

  struct Size {
      width: u32,
      height: u32,
  }

  impl fmt::Display for Size {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "{}x{}", self.width, self.height)
      }
  }

  fn main() {
      let screen = Size {
          width: 1920,
          height: 1080,
      };
      println!("screen {screen}");
      let label = screen.to_string();
      println!("{label} has {} characters", label.len());
  }
  RS
  cargo run
```

```task
id: align-the-scores
title: Align the scores
goal: |
  `~/lab/records/scores` builds a table into a `String` with `writeln!`, and fails with E0599. Make it compile, then change its two format strings so that every line, the header included, has the name left-aligned in a column 8 characters wide and the score right-aligned in a column 6 wide, scores with one decimal place, and nothing between the columns.
hints:
  - "E0599's help line names the `use` the file needs."
  - "Once it compiles, the scores print as `92.5`, `87` and `9`: `{}` drops the `.0`. A precision of 1 keeps it."
  - "`{name:<8}` pads the name to 8 on the right, and `{score:>6.1}` right-aligns the score in 6 with one decimal. The header takes the same widths, `{:<8}{:>6}`."
folder: /home/learner/lab/records/scores
setup: |
  @include shared/display.sh
checks:
  - name: cargo run prints the aligned table
    run: sy-run /home/learner/lab/records/scores
    expect: |
      name     score
      ada       92.5
      grace     87.0
      linus      9.0
  - name: the table is still written with writeln!
    run: grep -c 'writeln!(out' /home/learner/lab/records/scores/src/main.rs
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/scores
    expect: ok
solution: |
  cd /home/learner/lab/records/scores
  cat > src/main.rs <<'RS'
  use std::fmt::Write;

  fn table(rows: &[(&str, f64)]) -> String {
      let mut out = String::new();
      writeln!(out, "{:<8}{:>6}", "name", "score").unwrap();
      for (name, score) in rows {
          writeln!(out, "{name:<8}{score:>6.1}").unwrap();
      }
      out
  }

  fn main() {
      let rows = [("ada", 92.5), ("grace", 87.0), ("linus", 9.0)];
      print!("{}", table(&rows));
  }
  RS
  cargo run
```

```task
id: pad-the-tag
title: Pad the tag
goal: |
  `~/lab/records/tag` prints a `Tag` right-aligned, left-aligned and centered in 8 columns, but its `Display` ignores the width, and all three lines print `[#rust]`. Change only the `fmt` method so that the three lines print `#rust` padded to 8: three spaces before it, then three after it, then one before and two after.
hints:
  - "`write!` sends the text straight to the `Formatter`, and nothing applies the width."
  - "Build the text with `format!`, then end `fmt` with `f.pad(&text)`: `pad` applies width, fill and alignment."
folder: /home/learner/lab/records/tag
setup: |
  @include shared/display.sh
checks:
  - name: cargo run prints the padded tags
    run: sy-run /home/learner/lab/records/tag
    expect: |
      [   #rust]
      [#rust   ]
      [ #rust  ]
  - name: main still asks for the three alignments
    run: grep -c -F '[{tag:^8}]' /home/learner/lab/records/tag/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/tag
    expect: ok
solution: |
  cd /home/learner/lab/records/tag
  cat > src/main.rs <<'RS'
  use std::fmt;

  struct Tag {
      name: String,
  }

  impl fmt::Display for Tag {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          f.pad(&format!("#{}", self.name))
      }
  }

  fn main() {
      let tag = Tag {
          name: String::from("rust"),
      };
      println!("[{tag:>8}]");
      println!("[{tag:<8}]");
      println!("[{tag:^8}]");
  }
  RS
  cargo run
```
