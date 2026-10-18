---
id: expressions-and-syntax
title: Expressions and syntax
summary: "Read Rust's syntax the way the Reference defines it: the three kinds of keywords and the raw identifiers that get around them, the string, byte and C string literals and their escapes, the precedence table that decides how operators group, blocks as expressions and scopes, and assignment, which has the value `()`, runs its right side first and can take tuples and arrays apart."
minutes: 50
objectives:
  - "Say what rustc does to a source file before tokenizing it: the byte order mark, the CRLF pairs and the shebang"
  - Use a keyword as a name with a raw identifier, and move a package to the 2024 edition when it uses `gen`
  - Write string, raw string, byte string and C string literals, and the escapes each accepts
  - Predict how operators group from the precedence table, and add the parentheses rustc and Clippy ask for
  - Use a block as an expression and a scope, and say when an `if` or a block needs a semicolon
  - Assign and compound-assign, take tuples and arrays apart with destructuring assignment, and say which side runs first
sources:
  - title: The Rust Reference, Input format
    url: https://doc.rust-lang.org/reference/input-format.html
  - title: The Rust Reference, Keywords
    url: https://doc.rust-lang.org/reference/keywords.html
  - title: The Rust Reference, Identifiers
    url: https://doc.rust-lang.org/reference/identifiers.html
  - title: The Rust Reference, Tokens
    url: https://doc.rust-lang.org/reference/tokens.html
  - title: The Rust Reference, Expressions
    url: https://doc.rust-lang.org/reference/expressions.html
  - title: The Rust Reference, Block expressions
    url: https://doc.rust-lang.org/reference/expressions/block-expr.html
  - title: The Rust Reference, Operator expressions
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html
  - title: "The Rust Programming Language, Appendix A: Keywords"
    url: https://doc.rust-lang.org/book/appendix-01-keywords.html
resources:
  - title: "The Rust Programming Language, Appendix B: Operators and Symbols"
    url: https://doc.rust-lang.org/book/appendix-02-operators.html
    kind: reference
    note: Every operator and symbol in tables, with what each one does and the trait that lets your own types use it.
  - title: The Rust Edition Guide, gen keyword
    url: https://doc.rust-lang.org/edition-guide/rust-2024/gen-keyword.html
    kind: guide
    note: "Why the 2024 edition reserves `gen`, and how `cargo fix --edition` renames a `gen` to `r#gen`."
  - title: Allowed-by-default lints
    url: https://doc.rust-lang.org/rustc/lints/listing/allowed-by-default.html
    kind: reference
    note: "rustc's lints that are off until you turn them on, such as `ambiguous_negative_literals`, each with an example."
---

## Before the first token

The earlier lessons used the Book's words for Rust's syntax. This one reads it as the Reference defines it, and the Reference begins before the tokens do. A source file is read as "a sequence of Unicode characters encoded in UTF-8", and three things are done to that sequence before any of it is tokenized: a byte order mark at the front is dropped, each carriage return and line feed pair becomes a line feed, and a shebang line is removed. The files in this section are in `~/lab/input` and go through `rustc` on their own, because what they show is a property of the file rather than of a package.

A shebang is the line a kernel reads when it is asked to run a file, and a Rust source file may carry one: "If a shebang is present, it is removed from the input sequence (and is therefore ignored)."

```console runnable
$ mkdir -p /home/learner/lab/input
$ cd /home/learner/lab/input
$ cat shebang.rs
#!/usr/bin/env rust-script
fn main() {
    println!("the first line is gone before the parser sees the file");
}
$ rustc --edition 2024 shebang.rs && ./shebang
the first line is gone before the parser sees the file
```

The parser never saw that line. The rule cannot be that a first line beginning with `#!` is always a shebang, because `#!` is also how an inner attribute starts, and a crate's inner attributes sit on the first line too:

```console runnable
$ cat attr.rs
#![allow(dead_code)]
fn unused() {}
fn main() {}
$ rustc --edition 2024 attr.rs
```

Nothing came back, which is the point: the first line was read as an attribute and switched off the warning the same file gets without it.

```console runnable
$ cat noattr.rs
fn unused() {}
fn main() {}
$ rustc --edition 2024 noattr.rs
warning: function `unused` is never used
 --> noattr.rs:1:4
  |
1 | fn unused() {}
  |    ^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: 1 warning emitted
```

So the rule looks past the `#!`: the line is a shebang unless the next token is a `[`. The next token, not the next character — a line break in between changes nothing:

```console runnable
$ cat split.rs
#!
[allow(dead_code)]
fn unused() {}
fn main() {}
$ rustc --edition 2024 split.rs
```

No warning again, so `#!` on one line and `[allow(dead_code)]` on the next were still read as one attribute. Anything other than a `[` makes it a shebang, whatever the line says:

```console runnable
$ cat words.rs
#! this line is not Rust at all
fn main() {}
$ rustc --edition 2024 words.rs
```

And a shebang only counts where the kernel looks for one, at the very start of the file:

```console runnable
$ cat late.rs
fn main() {}
#!/usr/bin/env rust-script
$ rustc --edition 2024 late.rs
error: expected `[`, found `/`
 --> late.rs:2:3
  |
2 | #!/usr/bin/env rust-script
  |   ^ expected `[`
  |
  = note: the token sequence `#!` here looks like the start of a shebang interpreter directive but it is not
  = help: if you meant this to be a shebang interpreter directive, move it to the very start of the file

error: aborting due to 1 previous error
```

rustc's note is that the token sequence looks like the start of a shebang interpreter directive but is not, and its help is to move it to the very start of the file.

### A mark in front of the file

Editors that came from Windows sometimes write a byte order mark — the three bytes `ef bb bf`, which are U+FEFF encoded as UTF-8 — in front of a file. The rule is one sentence: "If the first character in the sequence is U+FEFF (BYTE ORDER MARK), it is removed."

```console runnable
$ printf '\xef\xbb\xbffn main() {\n    println!("there is a byte order mark in front of this file");\n}\n' > bom.rs
$ head -c 16 bom.rs | od -c
0000000 357 273 277   f   n       m   a   i   n   (   )       {  \n    
0000020
$ rustc --edition 2024 bom.rs && ./bom
there is a byte order mark in front of this file
```

`od -c` prints the bytes it has no character for in octal, so the mark shows up as `357 273 277` before the `f` of `fn`. That removal happens before the shebang is looked for, so a file can carry both:

```console runnable
$ printf '\xef\xbb\xbf#!/usr/bin/env rust-script\nfn main() {\n    println!("a mark and a shebang, both gone");\n}\n' > bomshebang.rs
$ head -c 16 bomshebang.rs | od -c
0000000 357 273 277   #   !   /   u   s   r   /   b   i   n   /   e   n
0000020
$ rustc --edition 2024 bomshebang.rs && ./bomshebang
a mark and a shebang, both gone
```

The first character only. A mark anywhere else is an ordinary character, and no token may start with it:

```console runnable
$ printf 'fn main() {\n\xef\xbb\xbf    println!("a mark on the second line");\n}\n' > bommid.rs
$ rustc --edition 2024 bommid.rs
error: unknown start of token: \u{feff}
 --> bommid.rs:2:1
  |
2 | ﻿    println!("a mark on the second line");
  | ^

error: aborting due to 1 previous error
```

The encoding itself is not negotiable either — "It is an error if the file is not valid UTF-8":

```console runnable
$ printf 'fn main() {}\n// \xff\n' > notutf8.rs
$ od -c notutf8.rs
0000000   f   n       m   a   i   n   (   )       {   }  \n   /   /    
0000020 377  \n
0000022
$ rustc --edition 2024 notutf8.rs
error: couldn't read `notutf8.rs`: stream did not contain valid UTF-8
 --> notutf8.rs:2:4
  |
2 | // �
  |    ^ byte `255` is not valid utf-8

error: aborting due to 1 previous error
```

rustc points at the byte, not just at the file: byte 255 cannot appear on its own in UTF-8, and the span is the column where it sits.

### Carriage returns

"Each pair of characters U+000D (CR) immediately followed by U+000A (LF) is replaced by a single U+000A (LF)." That is why a file saved with Windows line endings compiles like one saved with Unix line endings, and it reaches inside string literals: a raw string, which keeps every character it spans, keeps only the line feed.

```console runnable
$ printf 'fn main() {\n    let s = r"a\r\nb";\n    println!("{:?}", s.as_bytes());\n}\n' > crlf.rs
$ cat -A crlf.rs
fn main() {$
    let s = r"a^M$
b";$
    println!("{:?}", s.as_bytes());$
}$
$ rustc --edition 2024 crlf.rs && ./crlf
[97, 10, 98]
```

`cat -A` ends each line with a `$` and writes a carriage return as `^M`, so the file really does have a CRLF inside the raw string, and the program still prints 97, 10, 98 — an `a`, one line feed, a `b`. The replacement is made once over the file, not repeatedly, and a carriage return that is not part of a pair is left alone: "Other occurrences of the character U+000D (CR) are left in place (they are treated as whitespace)."

### The same three, inside include!

These three are properties of reading a source file rather than of the command line, so the `include!` macro ([[declarative-macros]]) does them too, with one limit the Reference states as "Shebang removal when invoked in an item context (as opposed to expression or statement contexts)". Here the include is at item position, so the included file's shebang goes:

```console runnable
$ cat part.rs
#!/usr/bin/env rust-script
pub fn greet() {
    println!("the included file had a shebang of its own");
}
$ cat inc.rs
include!("part.rs");

fn main() {
    greet();
    println!("{:?}", include_str!("part.rs").lines().next());
}
$ rustc --edition 2024 inc.rs && ./inc
the included file had a shebang of its own
Some("#!/usr/bin/env rust-script")
```

`greet` was compiled from a file whose first line is not Rust, and `include_str!`, which reads that same file as text, still has the line: "The include_str! and include_bytes! macros do not apply these transformations."

At expression position nothing is stripped, and the parse stops on the shebang:

```console runnable
$ cat num.rs
#!/usr/bin/env rust-script
7
$ cat incexpr.rs
fn main() {
    let n = include!("num.rs");
    println!("{n}");
}
$ rustc --edition 2024 incexpr.rs
error: expected `[`, found `/`
 --> num.rs:1:3
  |
1 | #!/usr/bin/env rust-script
  |   ^ expected `[`
  |
  = note: the token sequence `#!` here looks like the start of a shebang interpreter directive but it is not
  = help: if you meant this to be a shebang interpreter directive, move it to the very start of the file

error: non-expression macro in expression position: include
 --> incexpr.rs:2:13
  |
2 |     let n = include!("num.rs");
  |             ^^^^^^^^^^^^^^^^^^

error: aborting due to 2 previous errors
```

The first error is the one from the start of this section, reported inside `num.rs` this time; the second falls out of it, because a macro whose contents would not parse cannot stand where an expression belongs.

## Keywords

The words you cannot use as names come next. "Rust divides keywords into three categories": **strict**, **reserved** and **weak**. The rest of this lesson's programs are in `~/lab/syntax/syntax`:

```console runnable
$ cd /home/learner/lab/syntax
$ cargo new syntax
    Creating binary (application) `syntax` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd syntax
$ cat src/main.rs
fn main() {
    let match = 5;
    println!("{match}");
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error: expected identifier, found keyword `match`
 --> src/main.rs:2:9
  |
2 |     let match = 5;
  |         ^^^^^ expected identifier, found keyword
  |
help: escape `match` to use it as an identifier
  |
2 |     let r#match = 5;
  |         ++

error[E0425]: cannot find value `r#match` in this scope
 --> src/main.rs:3:16
  |
3 |     println!("{match}");
  |                ^^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `syntax` (bin "syntax") due to 2 previous errors
```

`match` is a strict keyword: "These keywords can only be used in their correct contexts." They cannot name a variable, a function or its parameters, a field, a type, a module or a crate, or anything else you name. The second error follows from the first: the `let` did not parse, so there is no variable for `{match}` to print.

The help shows the way out, a **raw identifier**: "A raw identifier is like a normal identifier, but prefixed by `r#`. (Note that the `r#` prefix is not included as part of the actual identifier.)"

```console runnable
$ cat src/main.rs
fn r#match(r#fn: i32) -> i32 {
    r#fn * 2
}

fn main() {
    let r#type = r#match(21);
    println!("{}", r#type);
}
$ cargo run -q
42
```

`r#match` is a function named `match`, with a parameter named `fn`, and `r#type` a variable named `type`. The Book: "_Raw identifiers_ are the syntax that lets you use keywords where they wouldn’t normally be allowed." You will rarely name your own things this way; raw identifiers matter when a name comes from somewhere else, such as a field named after a JSON key `type`, or a library written for an older edition.

The strict keywords are `as`, `async`, `await`, `break`, `const`, `continue`, `crate`, `dyn`, `else`, `enum`, `extern`, `false`, `fn`, `for`, `if`, `impl`, `in`, `let`, `loop`, `match`, `mod`, `move`, `mut`, `pub`, `ref`, `return`, `self`, `Self`, `static`, `struct`, `super`, `trait`, `true`, `type`, `unsafe`, `use`, `where` and `while`, and `_`. Book Appendix A lists them with what each one does.

### Reserved keywords and editions

**Reserved** keywords "aren't used yet, but they are reserved for future use": `abstract`, `become`, `box`, `do`, `final`, `gen`, `macro`, `override`, `priv`, `try`, `typeof`, `unsized`, `virtual` and `yield`. They have the same restrictions as strict keywords, so that Rust can give them a meaning later without breaking programs that used them as names. A program written before a word was reserved shows what happens:

```console runnable
$ cat src/main.rs
fn gen(sides: u32) -> u32 {
    sides / 2 + 1
}

fn main() {
    println!("rolled {}", gen(6));
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error: expected identifier, found reserved keyword `gen`
 --> src/main.rs:1:4
  |
1 | fn gen(sides: u32) -> u32 {
  |    ^^^ expected identifier, found reserved keyword
  |
help: escape `gen` to use it as an identifier
  |
1 | fn r#gen(sides: u32) -> u32 {
  |    ++

error: expected expression, found reserved keyword `gen`
 --> src/main.rs:6:27
  |
6 |     println!("rolled {}", gen(6));
  |                           ^^^ expected expression

error: could not compile `syntax` (bin "syntax") due to 2 previous errors
```

`gen` "was added as a reserved keyword in the 2024 edition", to make room for `gen` blocks, a planned way to write iterators. An **edition** is a set of such changes that a package opts into with the `edition` key of its `Cargo.toml`; `cargo new` writes the newest, 2024. On the 2021 edition the same program builds:

```console runnable
$ sed -i 's/^edition = "2024"/edition = "2021"/' Cargo.toml && grep edition Cargo.toml && cargo run -q
edition = "2021"
rolled 4
```

Each crate picks its own edition, and crates of different editions work together. That is the second use of raw identifiers: "raw identifiers allow you to use libraries written in a different Rust edition than your crate uses." A 2021 library can have a function named `gen`, and 2024 code calls it as `r#gen`.

To move a package to a newer edition, `cargo fix --edition` rewrites the code that the next edition would break, while the package is still on the old one:

```console runnable
$ cargo fix --edition
error: the working directory of this package has uncommitted changes, and `cargo fix` can potentially perform destructive changes; if you'd like to suppress this error pass `--allow-dirty`, or commit the changes to these files:

  * .gitignore (dirty)
  * Cargo.lock (dirty)
  * Cargo.toml (dirty)
  * src/ (dirty)
```

`cargo new` made the package a Git repository, and `cargo fix` changes files in place, so it stops when there are changes that are not committed, which would be hard to tell apart from its own. Commit them first, or pass `--allow-dirty` to go ahead:

```console runnable
$ cargo fix --edition --allow-dirty
   Migrating Cargo.toml from 2021 edition to 2024
    Checking syntax v0.1.0 (/home/learner/lab/syntax/syntax)
   Migrating src/main.rs from 2021 edition to 2024
       Fixed src/main.rs (2 fixes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
$ cat src/main.rs
fn r#gen(sides: u32) -> u32 {
    sides / 2 + 1
}

fn main() {
    println!("rolled {}", r#gen(6));
}
$ grep edition Cargo.toml && sed -i 's/^edition = "2021"/edition = "2024"/' Cargo.toml && grep edition Cargo.toml && cargo run -q
edition = "2021"
edition = "2024"
rolled 4
```

"Fixed src/main.rs (2 fixes)": the function and the call are now `r#gen`. `cargo fix` leaves the `edition` key at 2021; the `sed` command changes it, and the program builds and runs on 2024. [[editions-and-stability]] covers editions and what each one changed.

A few keywords cannot be raw identifiers at all, since they already mean something wherever a name can go:

```console runnable
$ cat src/main.rs
fn main() {
    let r#self = 1;
    println!("{}", r#self);
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error: `self` cannot be a raw identifier
 --> src/main.rs:2:9
  |
2 |     let r#self = 1;
  |         ^^^^^^

error: `self` cannot be a raw identifier
 --> src/main.rs:3:20
  |
3 |     println!("{}", r#self);
  |                    ^^^^^^

error: could not compile `syntax` (bin "syntax") due to 2 previous errors
```

The same goes for `_`, `crate`, `Self` and `super`.

### Weak keywords

"These keywords have special meaning only in certain contexts": `'static`, `macro_rules`, `raw`, `safe` and `union`. Anywhere else they are ordinary names:

```console runnable
$ cat src/main.rs
fn main() {
    let union = 1;
    let safe = 2;
    let raw = 3;
    println!("{union} {safe} {raw}");
}
$ cargo run -q
1 2 3
```

`union` is a keyword only in a union declaration, `safe` only inside an `extern` block, and `raw` only in `&raw const` and `&raw mut`, which [[unsafe-rust]] uses.

## Literals

A **literal** is a value written out in the source: `5`, `2.0`, `true`, `'z'`, `"hello"`. The Scalar types lesson covered the number, `bool` and `char` literals. The string literals have more forms:

```console runnable
$ cat src/main.rs
fn main() {
    println!("quote: \" backslash: \\ hex: \x41 unicode: \u{1F980}");
    println!("{}", r"raw: C:\new\temp, no escapes");
    println!("{}", r#"raw with "quotes" inside"#);
    let joined = "one, \
                  two";
    println!("{joined}");
    let lines = "first
second";
    println!("{lines}");
    println!("{} {:?} {:?}", b'A', b"hi", c"hi");
    println!("{} {} {}", 1_000_000, 0xff, 1e3);
}
$ cargo run -q
quote: " backslash: \ hex: A unicode: 🦀
raw: C:\new\temp, no escapes
raw with "quotes" inside
one, two
first
second
65 [104, 105] "hi"
1000000 255 1000
```

Line by line:

- An **escape** starts with a backslash. `\"` is a double quote inside the string and `\\` a backslash. `\x41` is the ASCII character with the hex value 41, `A`: "exactly two _hex digits_ with value up to `0x7F`". `\u{1F980}` is any Unicode character by its hex number, with "up to six _hex digits_" in braces, here the crab. The others are `\n` for a line break, `\r` and `\t` for a carriage return and a tab, `\0` for the NUL character, and `\'` for a single quote.
- `r"…"` is a **raw string**: "Raw string literals do not process any escapes", so the backslashes stay as they are, which suits Windows paths and regular expressions.
- A raw string cannot hold a `"`, which would end it, unless it starts with `r#"`: then it ends only at a `"` followed by a `#`, and more `#`s, `r##"…"##`, allow `"#` inside.
- A backslash at the end of a line removes the line break and the next line's leading spaces, so `joined` is `one, two` on one line.
- A line break inside a string with no backslash stays in the string, and `lines` prints on two lines.
- `b'A'` is a **byte literal**: a `u8`, 65, the ASCII number of `A`. `b"hi"` is a **byte string**, an array of bytes, and `{:?}` prints the numbers, `[104, 105]`. Both accept only ASCII characters and escapes.
- `c"hi"` is a **C string**: the bytes followed by a NUL byte, the way the C language ends a string, for passing text to C code. [[ffi]] uses them. `{:?}` prints it like a string.
- `1_000_000` is a million, `0xff` 255, and `1e3` the `f64` 1000.

An escape that Rust does not know is an error, which catches the classic mistake with Windows paths:

```console runnable
$ cat src/main.rs
fn main() {
    println!("C:\data\new");
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error: unknown character escape: `d`
 --> src/main.rs:2:18
  |
2 |     println!("C:\data\new");
  |                  ^ unknown character escape
  |
  = help: for more information, visit <https://doc.rust-lang.org/reference/tokens.html#literals>
help: if you meant to write a literal backslash (perhaps escaping in a regular expression), consider a raw string literal
  |
2 |     println!(r"C:\data\new");
  |              +

error: could not compile `syntax` (bin "syntax") due to 1 previous error
```

`\d` is not an escape. Worse, `\n` is: had the path been `C:\new`, it would have built and printed `C:` and `ew` on two lines. The help is right, a raw string, `r"C:\data\new"`; the other fix is to double each backslash, `"C:\\data\\new"`.

## Operator precedence

"The precedence of Rust operators and expressions is ordered as follows, going from strong to weak":

| Operator or expression | Groups |
| --- | --- |
| Paths | |
| Method calls | |
| Field expressions | left to right |
| Function calls and array indexing | |
| `?` | |
| Unary `-`, `!`, `*`, `&` and `&mut` | |
| `as` | left to right |
| `*` `/` `%` | left to right |
| `+` `-` | left to right |
| `<<` `>>` | left to right |
| `&` | left to right |
| `^` | left to right |
| `\|` | left to right |
| `==` `!=` `<` `>` `<=` `>=` | require parentheses |
| `&&` | left to right |
| `\|\|` | left to right |
| `..` `..=` | require parentheses |
| `=` `+=` `-=` `*=` `/=` `%=` `&=` `\|=` `^=` `<<=` `>>=` | right to left |
| `return`, `break` and closures | |

An operator higher in the table **binds tighter**: it takes its operands first. "Binary Operators at the same precedence level are grouped in the order given by their associativity", the second column. Some of the results surprise people coming from other languages:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", -2i32.pow(2));
    println!("{}", (-2i32).pow(2));
    println!("{}", 2 + 3 * 4);
    println!("{}", 10 - 4 - 3);
    println!("{}", 1 << 2 + 1);
    let x = 6;
    println!("{}", x & 1 == 0);
    println!("{}", x > 1 && x < 10 || x == 0);
}
$ cargo run -q
-4
4
14
3
8
true
true
```

- `-2i32.pow(2)` is -4. A method call binds tighter than the unary minus, so this is `-(2i32.pow(2))`: the minus is not part of the literal. `(-2i32).pow(2)` squares -2, 4.
- `2 + 3 * 4` is 14, `*` before `+`, as in arithmetic.
- `10 - 4 - 3` is 3: left to right, `(10 - 4) - 3`.
- `1 << 2 + 1` is 8: `+` binds tighter than `<<`, so this is `1 << 3`.
- `x & 1 == 0` is `true` for an even `x`: in Rust `&` binds tighter than `==`, so it is `(x & 1) == 0`. C groups it the other way, `x & (1 == 0)`, a classic bug that Rust's table avoids.
- `&&` binds tighter than `||`: `(x > 1 && x < 10) || x == 0`.

Code that relies on the table is hard to read. Clippy, the linter that rust-analyzer runs each time you save a file, warns about the shift:

```console runnable
$ cargo clippy -q
warning: operator precedence might not be obvious
 --> src/main.rs:6:20
  |
6 |     println!("{}", 1 << 2 + 1);
  |                    ^^^^^^^^^^ help: consider parenthesizing your expression: `1 << (2 + 1)`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#precedence
  = note: `#[warn(clippy::precedence)]` on by default
```

The negative literal has a lint in rustc itself, `ambiguous_negative_literals`, but it is **allowed by default**: off until you turn it on. `cargo rustc` builds the package like `cargo build`, and passes the flags after `--` to rustc; `-W` turns a lint on as a warning:

```console runnable
$ cargo rustc -q -- -W ambiguous-negative-literals
warning: `-` has lower precedence than method calls, which might be unexpected
 --> src/main.rs:2:20
  |
2 |     println!("{}", -2i32.pow(2));
  |                    ^^^^^^^^^^^^
  |
  = note: e.g. `-4.abs()` equals `-4`; while `(-4).abs()` equals `4`
  = note: requested on the command line with `-W ambiguous-negative-literals`
help: add parentheses around the `-` and the literal to call the method on a negative literal
  |
2 |     println!("{}", (-2i32).pow(2));
  |                    +     +
help: add parentheses around the literal and the method call to keep the current behavior
  |
2 |     println!("{}", -(2i32.pow(2)));
  |                     +           +
```

The two help lines show both meanings in parentheses, so you can pick the one you meant.

### Parentheses that rustc requires

The comparisons and the ranges "require parentheses": they do not group at all, and a chain of them is an error, not a left-to-right grouping:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let ok = 1 < x < 10;
    println!("{ok}");
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error: comparison operators cannot be chained
 --> src/main.rs:3:16
  |
3 |     let ok = 1 < x < 10;
  |                ^   ^
  |
help: split the comparison into two
  |
3 |     let ok = 1 < x && x < 10;
  |                    ++++

error: could not compile `syntax` (bin "syntax") due to 1 previous error
```

`1 < x < 10` is not the mathematical "between": `1 < x` is a `bool`, and a `bool` cannot be compared with 10. The help writes the test as two comparisons; `(1..10).contains(&x)` is another way, with the range from the Control flow lesson.

One more parse surprise, with `as`:

```console runnable
$ cat src/main.rs
fn main() {
    let a: u8 = 5;
    let b: usize = 10;
    if a as usize < b {
        println!("smaller");
    }
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error: `<` is interpreted as a start of generic arguments for `usize`, not a comparison
 --> src/main.rs:4:19
  |
4 |     if a as usize < b {
  |                   ^ --- interpreted as generic arguments
  |                   |
  |                   not interpreted as comparison
  |
help: try comparing the cast value
  |
4 |     if (a as usize) < b {
  |        +          +

error: could not compile `syntax` (bin "syntax") due to 1 previous error
```

After `as`, the parser expects a type, and a type followed by `<` starts generic arguments, like `Vec<u8>`, which [[generics-and-traits]] covers. Parentheses end the cast before the comparison.

## Blocks

"A _block expression_, or _block_, is a control flow expression and anonymous namespace scope for items and variable declarations." The Functions and comments lesson used the first half, a block's value. The second half means that what a block declares stays inside it:

```console runnable
$ cat src/main.rs
fn main() {
    let area = {
        fn square(n: u32) -> u32 {
            n * n
        }
        let side = 4;
        square(side) + 1
    };
    println!("{area}");

    let nothing = {
        println!("a block with no final expression");
    };
    println!("{nothing:?}");
}
$ cargo run -q
17
a block with no final expression
()
```

The block declares a function, `square`, and a variable, `side`, and its value is its final expression, `square(side) + 1`, 17. "When a block does not contain a final operand", the Reference's name for that final expression, "the block has unit type and unit value": `nothing` is `()`. Outside the block, neither name exists:

```console runnable
$ cat src/main.rs
fn main() {
    let area = {
        fn square(n: u32) -> u32 {
            n * n
        }
        let side = 4;
        square(side)
    };
    println!("{area} {}", square(side));
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error[E0425]: cannot find value `side` in this scope
 --> src/main.rs:9:34
  |
9 |     println!("{area} {}", square(side));
  |                                  ^^^^
  |
help: the binding `side` is available in a different scope in the same function
 --> src/main.rs:6:13
  |
6 |         let side = 4;
  |             ^^^^

error[E0425]: cannot find function `square` in this scope
 --> src/main.rs:9:27
  |
9 |     println!("{area} {}", square(side));
  |                           ^^^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `syntax` (bin "syntax") due to 2 previous errors
```

Two [E0425](https://doc.rust-lang.org/error_codes/E0425.html) errors, and a help that points at the `side` the code meant, in "a different scope in the same function". A function declared inside a block, an **item**, works anywhere in that block, even above its declaration; a `let` variable only from the statement after it on.

A statement usually ends with a semicolon, but "an expression that consists of only a block expression or control flow expression", such as an `if`, a `match`, a loop or a block, "can omit the trailing semicolon". That is why the loops and `if`s of the earlier lessons had no semicolon after their closing bracket. The catch: "When the trailing semicolon is omitted, the result must be type `()`."

```console runnable
$ cat src/main.rs
fn main() {
    let x = 3;
    if x > 2 { 1 } else { 2 }
    println!("done");
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error[E0308]: mismatched types
 --> src/main.rs:3:16
  |
3 |     if x > 2 { 1 } else { 2 }
  |     -----------^-------------
  |     |          |
  |     |          expected `()`, found integer
  |     expected this to be `()`

error[E0308]: mismatched types
 --> src/main.rs:3:27
  |
3 |     if x > 2 { 1 } else { 2 }
  |     ----------------------^--
  |     |                     |
  |     |                     expected `()`, found integer
  |     expected this to be `()`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `syntax` (bin "syntax") due to 2 previous errors
```

The `if` has arms of type integer, and with no semicolon it is a statement whose type must be `()`. Use its value, `let y = if …;`, or end it with a semicolon to drop it:

```console runnable
$ sed -i 's/else { 2 }$/else { 2 };/' src/main.rs && grep else src/main.rs && cargo run -q
    if x > 2 { 1 } else { 2 };
done
```

## Assignment

"An _assignment expression_ moves a value into a specified place": a variable, as so far, or a field or an element. An assignment is an expression, but its value is never the value assigned: "An assignment expression always produces the unit value."

```console runnable
$ cat src/main.rs
fn main() {
    let mut y = 0;
    let x = y = 6;
    println!("{x:?} {y}");
}
$ cargo run -q
warning: value assigned to `y` is never read
 --> src/main.rs:2:17
  |
2 |     let mut y = 0;
  |                 ^ this value is reassigned later and never used
3 |     let x = y = 6;
  |             ----- `y` is overwritten here before the previous value is read
  |
  = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

() 6
```

`x` is `()`, and `y` is 6. `x = y = 6`, which sets both in C or JavaScript, sets only `y` in Rust, and `x` gets the assignment's value, `()`. The warning is a side effect: the 0 that `y` started with is never read. To set two variables, write two statements.

Rust has no `++` or `--`, and rustc says so:

```console runnable
$ cat src/main.rs
fn main() {
    let mut x = 1;
    x++;
    println!("{x}");
}
$ cargo build
   Compiling syntax v0.1.0 (/home/learner/lab/syntax/syntax)
error: Rust has no postfix increment operator
 --> src/main.rs:3:6
  |
3 |     x++;
  |      ^^ not a valid postfix operator
  |
help: use `+= 1` instead
  |
3 -     x++;
3 +     x += 1;
  |

error: could not compile `syntax` (bin "syntax") due to 1 previous error
```

**Compound assignment** combines an operator with assignment, for every arithmetic and bit operator:

```console runnable
$ cat src/main.rs
fn main() {
    let mut x = 10;
    x += 5;
    x -= 3;
    x *= 2;
    x /= 4;
    x %= 4;
    x <<= 3;
    x |= 1;
    println!("{x}");
}
$ cargo run -q
17
```

10, then 15, 12, 24, 6, 2, 16 and 17. `x += 5` is `x = x + 5`, written once; compound assignments, like `=`, have the value `()`.

### Destructuring assignment

A `let` takes a tuple or an array apart with a pattern, as in the Compound types lesson. An assignment can too: "Destructuring assignment is a counterpart to destructuring pattern matches for variable declaration, permitting assignment to complex values, such as tuples or structs."

```console runnable
$ cat src/main.rs
fn main() {
    let (mut a, mut b) = (1, 2);
    (a, b) = (b, a);
    println!("swapped: {a} {b}");

    let (mut x, mut y) = (0, 1);
    for _ in 0..10 {
        (x, y) = (y, x + y);
    }
    println!("fib(10) = {x}");

    let (first, last);
    [first, .., last] = [1, 2, 3, 4, 5];
    println!("{first} {last}");

    let n;
    (n, _) = (7, "ignored");
    println!("{n}");
}
$ cargo run -q
swapped: 2 1
fib(10) = 55
1 5
7
```

- `(a, b) = (b, a);` swaps two variables, with no temporary variable. The right side is evaluated first, the tuple `(2, 1)`, and only then assigned.
- The Fibonacci loop moves a pair forward in one line: `(x, y) = (y, x + y)` uses the old `x` and `y` on the right.
- `let (first, last);` declares two variables without values. A variable that is assigned once does not need `mut`, and `[first, .., last]` takes the ends of the array, with `..` for the rest.
- `_` skips an element: "Underscore expressions and empty range expressions may be used to ignore certain values, without binding them."

### Which side runs first

In most expressions, the operands run left to right. Assignment is the exception: "The assigned value operand is evaluated first, followed by the assignee expression." A function that prints its label shows the order:

```console runnable
$ cat src/main.rs
fn pick(label: &str, value: usize) -> usize {
    println!("{label}");
    value
}

fn main() {
    let mut a = [0; 3];
    a[pick("index", 0)] = pick("value", 9);
    a[pick("index", 1)] += pick("value", 5);
    println!("{a:?}");
}
$ cargo run -q
value
index
value
index
[9, 5, 0]
```

The value is computed before the index, in both lines. For a compound assignment, the rule depends on the types: "If the types of both operands are known, prior to monomorphization, to be primitive, the right hand side is evaluated first", as here with `usize`. With other types, such as your own, `+=` is a method call, and the left side runs first. It rarely matters, unless both sides print, change something or can panic.

## Check yourself

```quiz
id: shebang-or-attribute
question: "A file's first line is `#![no_std]`. Is that a shebang, and what reaches the parser?"
options:
  - text: Not a shebang, and the whole line reaches the parser as an inner attribute
    correct: true
  - text: A shebang, so the line is removed and the crate is not `no_std`
    why: The line is a shebang only when the token after the `#!` is something other than a `[`.
  - text: Not a shebang, and rustc rejects a `#!` on the first line
    why: "`#!` on the first line is ordinary: it starts either a shebang or an inner attribute, and both compile."
explain: Shebang removal looks at the next token after the `#!`. A `[` means an inner attribute, anything else means a shebang, and a line break between the two changes nothing.
```

```quiz
id: mark-and-crlf
question: A colleague sends you a file their editor saved with a byte order mark in front and CRLF line endings. What does rustc make of it?
options:
  - text: It drops the mark and replaces each CRLF with a single LF, then tokenizes what is left
    correct: true
  - text: It rejects the file, since a source file has to be plain UTF-8 with Unix line endings
    why: Both are handled before tokenizing; only a byte sequence that is not valid UTF-8 is rejected.
  - text: It keeps both, and the mark becomes whitespace in front of the first item
    why: "A mark is removed only as the first character; anywhere else it is an error, since no token starts with U+FEFF."
explain: A mark at the front is removed, CRLF pairs become LFs, and a shebang goes — in that order — and only then does the file become tokens.
```

```quiz
id: raw-identifier
question: "`match` is a keyword. How do you declare and call a function named `match`?"
options:
  - text: "`fn r#match(…)`, called as `r#match(…)`"
    correct: true
  - text: "`fn match(…)`, since a function name is not an expression"
    why: "A strict keyword cannot name anything, a function included: \"expected identifier, found keyword `match`\"."
  - text: "`fn _match(…)`, called as `match(…)`"
    why: "`_match` is a different name, and the call would be a `match` expression."
explain: "The `r#` prefix makes a raw identifier, and it is not part of the name: `r#match` is named `match`."
```

```quiz
id: gen-edition
question: "A package with a function named `gen` builds on the 2021 edition but not on 2024. Why?"
options:
  - text: "`gen` became a reserved keyword in the 2024 edition"
    correct: true
  - text: The 2024 standard library has its own function named `gen`
    why: "rustc says \"expected identifier, found reserved keyword `gen`\": the name is reserved, not taken."
  - text: The 2024 edition does not allow functions with one-word names
    why: Names are not limited by length; only keywords are off limits.
explain: "Rename it to `r#gen`, by hand or with `cargo fix --edition` while the package is still on 2021, then change the edition."
```

```quiz
id: raw-self
question: "Which of these is not a valid raw identifier?"
options:
  - text: "`r#self`"
    correct: true
  - text: "`r#match`"
    why: Any strict or reserved keyword can be a raw identifier except a few.
  - text: "`r#gen`"
    why: "`gen` is a reserved keyword, and raw identifiers exist to name things after such words."
explain: "\"`self` cannot be a raw identifier\", and neither can `_`, `crate`, `Self` or `super`."
```

```quiz
id: weak-keyword
question: "Does `let union = 1;` build?"
options:
  - text: Yes; `union` is a weak keyword, a keyword only where a union is declared
    correct: true
  - text: No; it needs `r#union`
    why: Raw identifiers are for strict and reserved keywords. A weak keyword is an ordinary name in other places.
  - text: No; `union` is reserved
    why: "`union` is in use, for declaring unions, but only as a weak keyword."
explain: "The weak keywords are `'static`, `macro_rules`, `raw`, `safe` and `union`."
```

```quiz
id: raw-string
question: "Which literal is the text `C:\\new`, a backslash and all?"
options:
  - text: "`r\"C:\\new\"`"
    correct: true
  - text: "`\"C:\\new\"`"
    why: "`\\n` is the line break escape, so this is `C:`, a line break and `ew`."
  - text: "`b\"C:\\new\"`"
    why: "A byte string processes escapes too, and it is an array of bytes, not text."
explain: "A raw string does not process escapes. `\"C:\\\\new\"`, with the backslash doubled, is the same text."
```

```quiz
id: negative-method
question: "What is `-2i32.pow(2)`?"
options:
  - text: "-4"
    correct: true
  - text: "4"
    why: "The method call binds tighter than the minus, so the square is taken first. `(-2i32).pow(2)` is 4."
  - text: An error, since a method cannot be called on a literal
    why: "A literal with a suffix, like `2i32`, has a type and its methods."
explain: "Method calls are at the top of the precedence table, above unary `-`. rustc's `ambiguous_negative_literals` lint, allowed by default, flags it."
```

```quiz
id: bitand-eq
question: "`x` is 6. What is `x & 1 == 0`?"
options:
  - text: "`true`, because it is `(x & 1) == 0`"
    correct: true
  - text: "`false`, because it is `x & (1 == 0)`"
    why: "That is C's grouping. In Rust `&` binds tighter than `==`."
  - text: An error; comparisons require parentheses
    why: "Only a chain of comparisons is an error. Here there is one comparison, and `&` binds tighter."
explain: "6 & 1 is 0, and 0 == 0 is `true`: the test for an even number."
```

```quiz
id: chained-comparison
question: "What does rustc do with `let ok = 1 < x < 10;`?"
options:
  - text: "An error: comparison operators cannot be chained"
    correct: true
  - text: "It builds, and `ok` is `true` when `x` is between 1 and 10"
    why: Comparisons do not group, so the chain is not read as \"between\".
  - text: "It builds, as `(1 < x) < 10`"
    why: "That would compare a `bool` with 10. Comparisons \"require parentheses\" instead of grouping."
explain: "Write `1 < x && x < 10`, or `(1..10).contains(&x)`."
```

```quiz
id: assignment-value
question: "`let mut y = 0; let x = y = 6;` What are `x` and `y`?"
options:
  - text: "`x` is `()`, `y` is 6"
    correct: true
  - text: Both are 6
    why: "An assignment always has the value `()`, so chained assignment does not set both."
  - text: "`x` is 6, `y` is 0"
    why: "The assignment `y = 6` runs, so `y` is 6, and its value, `()`, goes into `x`."
explain: "\"An assignment expression always produces the unit value.\""
```

```quiz
id: statement-if
question: "`if x > 2 { 1 } else { 2 }` stands alone as a statement, with no semicolon, before another statement. What does rustc say?"
options:
  - text: "E0308: expected `()`, found integer"
    correct: true
  - text: Nothing; the value is dropped
    why: "Without a semicolon, an `if` used as a statement must have the type `()`. With a semicolon, the value is dropped."
  - text: "E0317: `if` may be missing an `else` clause"
    why: "The `if` has an `else`; the problem is the type of its arms."
explain: "\"When the trailing semicolon is omitted, the result must be type `()`.\" Add the semicolon, or use the value."
```

```quiz
id: assignment-order
question: "In `a[index()] = value();`, which function runs first?"
options:
  - text: "`value()`"
    correct: true
  - text: "`index()`, since it is on the left"
    why: "Assignment is the exception to left to right: \"The assigned value operand is evaluated first\"."
  - text: The order is unspecified
    why: The Reference specifies it.
explain: "For `+=` on primitive types, the right side runs first too."
```

```command
id: lint-negative-literals
question: "Build the package in the current folder with rustc's allowed-by-default lint `ambiguous_negative_literals` turned on as a warning."
accept: [cargo rustc -- -W ambiguous-negative-literals]
pattern: '^cargo rustc( -q)? -- -W ambiguous[-_]negative[-_]literals$'
placeholder: cargo rustc …
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its package in `~/lab/syntax`, if it is not there: `dice` and `bits`.

```task
id: edition-gen
title: A gen on the 2024 edition
goal: |
  `~/lab/syntax/dice` is a 2021 edition package with a function named `gen`. Move it to the 2024 edition, keeping the function's name `gen`, so that `edition = "2024"` is in its `Cargo.toml` and it still prints `rolled 4`, with no warnings.
hints:
  - "On 2024, `gen` is a reserved keyword, and a raw identifier, `r#gen`, uses it as a name."
  - "`cargo fix --edition --allow-dirty`, run while the package is still on 2021, renames the function and the call for you; then change the `edition` key."
folder: /home/learner/lab/syntax/dice
setup: |
  @include shared/syntax.sh
checks:
  - name: Cargo.toml says edition 2024
    run: grep -c '^edition = "2024"$' /home/learner/lab/syntax/dice/Cargo.toml
    expect: "1"
  - name: The program prints rolled 4
    run: sy-run /home/learner/lab/syntax/dice
    expect: rolled 4
  - name: The function is still named gen
    run: grep -c 'fn r#gen(' /home/learner/lab/syntax/dice/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/syntax/dice
    expect: no warnings
solution: |
  cd /home/learner/lab/syntax/dice
  cargo fix --edition --allow-dirty
  sed -i 's/^edition = "2021"/edition = "2024"/' Cargo.toml
  cargo run
```

```task
id: fix-precedence
title: Precedence bugs
goal: |
  `~/lab/syntax/bits` should print a mask with the lowest 3 bits set, `111` in binary, and -3 squared, 9. It prints `mask: 100` and `square: -9`, because two expressions group differently than they read. Add parentheses so that it prints `mask: 111` and `square: 9`, with no warnings from Clippy or from rustc's `ambiguous_negative_literals` lint.
hints:
  - "`-` binds tighter than `<<`, so `1 << bits - 1` is `1 << (bits - 1)`. The mask is one less than `1 << bits`."
  - "A method call binds tighter than a unary minus, so `-3i32.pow(2)` is `-(3i32.pow(2))`."
folder: /home/learner/lab/syntax/bits
setup: |
  @include shared/syntax.sh
checks:
  - name: The program prints mask 111 and square 9
    run: sy-run /home/learner/lab/syntax/bits
    expect: |-
      mask: 111
      square: 9
  - name: Clippy and ambiguous_negative_literals find nothing
    run: |
      cd /home/learner/lab/syntax/bits || exit
      cargo clean --offline -q -p bits 2>/dev/null
      out=$(cargo clippy --offline --message-format short -- -W ambiguous-negative-literals 2>&1) || { echo "build failed: $(sy-build .)"; exit; }
      w=$(printf '%s\n' "$out" | grep -E '^[^ ]+:[0-9]+:[0-9]+: warning')
      echo "${w:-no warnings}"
    expect: no warnings
solution: |
  cd /home/learner/lab/syntax/bits
  sed -i 's/1 << bits - 1/(1 << bits) - 1/; s/-3i32\.pow(2)/(-3i32).pow(2)/' src/main.rs
  cargo run
```

```exercise
id: gcd
title: Euclid's algorithm with destructuring assignment
prompt: |
  The greatest common divisor of two numbers is the largest number that divides both: `gcd(48, 18)` is 6. Euclid's algorithm finds it without trying divisors: while `b` is not 0, replace the pair `(a, b)` with `(b, a % b)`; when `b` reaches 0, `a` is the answer. `gcd(48, 18)` goes through `(18, 12)`, `(12, 6)` and `(6, 0)`, so 6.

  Write `gcd` with a loop that updates both numbers in one destructuring assignment, `(a, b) = (b, a % b)`, with no temporary variable. `gcd(0, 0)` is 0, and `gcd(n, 0)` and `gcd(0, n)` are `n`. Function parameters are like `let` variables, immutable unless declared `mut`: shadow them with `let (mut a, mut b) = (a, b);`, or write `mut a: u64` in the signature.
file: /home/learner/lab/syntax/gcd/src/lib.rs
lang: rust
starter: |
  /// The greatest common divisor of `a` and `b`; `gcd(0, 0)` is 0.
  pub fn gcd(a: u64, b: u64) -> u64 {
      todo!("compute gcd({a}, {b}) with Euclid's algorithm")
  }
lint:
  - name: "A destructuring assignment updates the pair, as in `(a, b) = (b, a % b)`"
    match: '^\s*\(\s*\w+\s*,\s*\w+\s*\)\s*=[^=]'
before: |
  @include shared/lib.sh
  lib /home/learner/lab/syntax/gcd
checks:
  - name: gcd finds the common divisor in either order
    run: |
      sy-test /home/learner/lab/syntax/gcd <<'RS'
      use gcd::gcd;
      #[test]
      fn common() { assert_eq!(gcd(48, 18), 6); assert_eq!(gcd(18, 48), 6); assert_eq!(gcd(17, 5), 1); assert_eq!(gcd(270, 192), 6); }
      RS
    expect: ok
  - name: gcd handles 0
    run: |
      sy-test /home/learner/lab/syntax/gcd <<'RS'
      use gcd::gcd;
      #[test]
      fn zero() { assert_eq!(gcd(0, 9), 9); assert_eq!(gcd(9, 0), 9); assert_eq!(gcd(0, 0), 0); }
      RS
    expect: ok
  - name: gcd works for the largest u64
    run: |
      sy-test /home/learner/lab/syntax/gcd <<'RS'
      use gcd::gcd;
      #[test]
      fn largest() { assert_eq!(gcd(u64::MAX, u64::MAX), u64::MAX); assert_eq!(gcd(u64::MAX, 5), 5); }
      RS
    expect: ok
solution: |
  /// The greatest common divisor of `a` and `b`; `gcd(0, 0)` is 0.
  pub fn gcd(a: u64, b: u64) -> u64 {
      // the parameters are immutable, so shadow them with mutable copies
      let (mut a, mut b) = (a, b);
      // gcd(a, b) is gcd(b, a % b), until b is 0
      while b != 0 {
          (a, b) = (b, a % b);
      }
      a
  }
```
