---
id: rustfmt
title: "rustfmt"
summary: "rustfmt rewrites Rust source in the default Rust style, so nobody on a team has to argue about spaces, line breaks or the order of imports. This lesson formats a library with `cargo fmt`, checks it with `--check` the way CI does, runs `rustfmt` on its own and sees why it needs to be told the edition, configures it in `rustfmt.toml`, keeps a hand-aligned table out of its way with `#[rustfmt::skip]`, and finds the lines it leaves alone."
minutes: 35
objectives:
  - "Format a package with `cargo fmt`, and a file or standard input with `rustfmt`"
  - "Check formatting without changing files with `--check`, and read the diff and the exit status it gives"
  - "Explain how `edition` and `style_edition` differ, and why `rustfmt` run directly needs them in `rustfmt.toml`"
  - "Configure rustfmt with stable options in `rustfmt.toml`, and recognise the warnings for unknown and unstable ones"
  - "Keep code out of rustfmt's hands with `#[rustfmt::skip]`, and know what it never reformats"
sources:
  - title: "rustfmt: README"
    url: https://github.com/rust-lang/rustfmt/blob/main/README.md
  - title: "rustfmt: Configuring Rustfmt"
    url: https://rust-lang.github.io/rustfmt/
  - title: "The Rust Style Guide"
    url: https://doc.rust-lang.org/style-guide/index.html
  - title: "The Rust Style Guide: Rust style editions"
    url: https://doc.rust-lang.org/style-guide/editions.html
  - title: "Rust in Visual Studio Code: Formatting"
    url: https://code.visualstudio.com/docs/languages/rust#_formatting
resources:
  - title: "RFC 3338: Style evolution"
    url: https://rust-lang.github.io/rfcs/3338-style-evolution.html
    kind: spec
    note: "Why style changes wait for a style edition, and how `style_edition` came to be separate from `edition`."
  - title: "The Rust Style Guide: Expressions"
    url: https://doc.rust-lang.org/style-guide/expressions.html
    kind: reference
    note: "The rules behind the line breaks `cargo fmt` made in this lesson, such as where a `let` chain breaks."
  - title: "The Rust Style Guide: Items"
    url: https://doc.rust-lang.org/style-guide/items.html
    kind: reference
    note: "How `use` lists are sorted and broken, and the layout of functions, structs and impls."
---
## Why a formatter

The Rust Style Guide starts with the reason rustfmt exists: "Formatting code is a mostly mechanical task which takes both time and mental effort. By using an automatic formatting tool, a programmer is relieved of this task and can concentrate on more important things." It goes on: "by sticking to an established style guide (such as this one), programmers don't need to formulate ad hoc style rules, nor do they need to debate with other programmers what style rules should be used."

rustfmt is that tool. It reads Rust source and writes it back in the default Rust style, the one the Style Guide describes. Almost every Rust project runs it, with its default settings, so code from one crate looks like code from any other.

## The tools

rustfmt comes with Rust, as a rustup component:

```console runnable
$ rustup component list --installed
cargo-aarch64-unknown-linux-gnu
clippy-aarch64-unknown-linux-gnu
llvm-tools-aarch64-unknown-linux-gnu
rust-analyzer-aarch64-unknown-linux-gnu
rust-src
rust-std-aarch64-unknown-linux-gnu
rust-std-aarch64-unknown-linux-musl
rust-std-wasm32-wasip2
rustc-aarch64-unknown-linux-gnu
rustfmt-aarch64-unknown-linux-gnu
$ rustfmt --version
rustfmt 1.10.0-stable (b940084d7e 2026-09-28)
$ cargo fmt --version
rustfmt 1.10.0-stable (b940084d7e 2026-09-28)
```

- `rustup component list --installed` lists what this toolchain has. `rustfmt-aarch64-unknown-linux-gnu` is rustfmt, built for this machine's target, and `clippy-…` is the linter of the next lesson. A toolchain without it gets it with `rustup component add rustfmt`.
- `rustfmt --version` is the formatter: `1.10.0-stable`, and the commit and date of the Rust release it came with. rustfmt has its own version numbers, separate from rustc's 1.99.
- `cargo fmt --version` prints the same line. `cargo fmt` is a second program, `cargo-fmt`, that finds a package's files and runs `rustfmt` on them, so the two always come together.

## rustfmt on its own

With no file, `rustfmt` reads standard input and writes the formatted code to standard output:

```console runnable
$ echo 'fn     main() {}' | rustfmt
fn main() {}
$ echo 'fn add(a:i32,b:i32)->i32{a+b}' | rustfmt
fn add(a: i32, b: i32) -> i32 {
    a + b
}
$ echo 'fn add(a:i32,b:i32)->i32{a+b' | rustfmt; echo "exit=$?"
error: this file contains an unclosed delimiter
 --> <stdin>:1:30
  |
1 | fn add(a:i32,b:i32)->i32{a+b
  |                         -   ^
  |                         |
  |                         unclosed delimiter

exit=1
```

- `fn     main() {}` comes back as `fn main() {}`: one space between tokens.
- `fn add(a:i32,b:i32)->i32{a+b}` comes back on three lines: a space after each `:` and `,`, spaces around `->` and `+`, and the body on its own line, indented by 4 spaces. That is the default style: "Each level of indentation must be 4 spaces", and "Use spaces, not tabs."
- The third one is missing its `}`. rustfmt has to parse code before it can format it, and it reports the same error rustc would, `this file contains an unclosed delimiter`, with `<stdin>:1:30` as the place. It prints no code at all, and exits with 1. The README is plain about it: rustfmt doesn't work on "a program where any part of the program does not parse".

## Checking a package

`~/lab/shelf` is a library, typed in a hurry:

```console runnable
$ cargo new --lib shelf
    Creating library `shelf` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
use std::fmt;
use std::collections::HashMap;

#[derive(Debug,Clone)]
pub struct Book{pub title:String,pub pages:u32,pub shelf:char}

impl Book {
    pub fn new(title: &str, pages: u32, shelf: char) -> Book { Book { title: title.to_string(), pages: pages, shelf: shelf } }
}

impl fmt::Display for Book{
    fn fmt(&self,f:&mut fmt::Formatter)->fmt::Result{write!(f,"{} ({} pages, shelf {})",self.title,self.pages,self.shelf)}
}

/// The books on each shelf, in the order they were given.
pub fn by_shelf(books:&[Book])->HashMap<char,Vec<&Book>>{
  let mut map=HashMap::new();
  for b in books { map.entry(b.shelf).or_insert_with(Vec::new).push(b); }
  map
}

/// The first book, if it has more than `pages` pages.
pub fn thick_first(books: &[Book], pages: u32) -> Option<&Book> { if let Some(b) = books.first() && b.pages > pages { Some(b) } else { None } }
$ cargo build
   Compiling shelf v0.1.0 (/home/learner/lab/shelf)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
$ cargo fmt --check; echo "exit=$?"
Diff in /home/learner/lab/shelf/src/lib.rs:1:
-use std::fmt;
 use std::collections::HashMap;
+use std::fmt;
 
-#[derive(Debug,Clone)]
-pub struct Book{pub title:String,pub pages:u32,pub shelf:char}
+#[derive(Debug, Clone)]
+pub struct Book {
+    pub title: String,
+    pub pages: u32,
+    pub shelf: char,
+}
 
 impl Book {
-    pub fn new(title: &str, pages: u32, shelf: char) -> Book { Book { title: title.to_string(), pages: pages, shelf: shelf } }
+    pub fn new(title: &str, pages: u32, shelf: char) -> Book {
+        Book {
+            title: title.to_string(),
+            pages: pages,
+            shelf: shelf,
+        }
+    }
 }
 
-impl fmt::Display for Book{
-    fn fmt(&self,f:&mut fmt::Formatter)->fmt::Result{write!(f,"{} ({} pages, shelf {})",self.title,self.pages,self.shelf)}
+impl fmt::Display for Book {
+    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
+        write!(
+            f,
+            "{} ({} pages, shelf {})",
+            self.title, self.pages, self.shelf
+        )
+    }
 }
 
 /// The books on each shelf, in the order they were given.
Diff in /home/learner/lab/shelf/src/lib.rs:16:
-pub fn by_shelf(books:&[Book])->HashMap<char,Vec<&Book>>{
-  let mut map=HashMap::new();
-  for b in books { map.entry(b.shelf).or_insert_with(Vec::new).push(b); }
-  map
+pub fn by_shelf(books: &[Book]) -> HashMap<char, Vec<&Book>> {
+    let mut map = HashMap::new();
+    for b in books {
+        map.entry(b.shelf).or_insert_with(Vec::new).push(b);
+    }
+    map
 }
 
 /// The first book, if it has more than `pages` pages.
Diff in /home/learner/lab/shelf/src/lib.rs:23:
-pub fn thick_first(books: &[Book], pages: u32) -> Option<&Book> { if let Some(b) = books.first() && b.pages > pages { Some(b) } else { None } }
+pub fn thick_first(books: &[Book], pages: u32) -> Option<&Book> {
+    if let Some(b) = books.first()
+        && b.pages > pages
+    {
+        Some(b)
+    } else {
+        None
+    }
+}
 
exit=1
```

- `cargo build` works: the code is ugly, not wrong. rustfmt never changes what code does, only how it's laid out.
- `cargo fmt --check` doesn't change anything. It prints what `cargo fmt` would change, as a diff, and exits with 1. The README: "When running with `--check`, Rustfmt will exit with `0` if Rustfmt would not make any formatting changes to the input, and `1` if Rustfmt would make changes."
- Each `Diff in /home/learner/lab/shelf/src/lib.rs:1:` starts a part of the diff, at that line of the file. A `-` line is in the file now, a `+` line is what rustfmt would write, and a line with a space in front is the same in both.
- The two `use` lines swap: rustfmt sorts imports, so `std::collections::HashMap` comes before `std::fmt`.
- `#[derive(Debug,Clone)]` gets a space after the comma, and the struct gets a line for each field, each one with a trailing comma. The Style Guide: "In comma-separated lists of any kind, use a trailing comma when followed by a newline", so that adding a field later changes one line, not two.
- `write!(…)` is too long for one line, so its arguments go on lines of their own. `self.title, self.pages, self.shelf` share one line, though: after a format string, rustfmt keeps the arguments together when they fit.
- `by_shelf` was indented by 2 spaces, and its `for` loop had its body on the same line. Both change.
- `thick_first` has a `let` chain, `if let Some(b) = books.first() && b.pages > pages`. The Style Guide allows a chain on one line only when it has two parts and the first is a plain name or a literal. This one starts with a `let`, so each `&&` part goes on its own line, and the `{` gets a line of its own, so the condition and the body don't run together.

## Formatting it

`cargo fmt` with no options writes the changes:

```console runnable
$ cargo fmt; echo "exit=$?"
exit=0
$ git diff --stat
 src/lib.rs | 48 +++++++++++++++++++++++++++++++++++++-----------
 1 file changed, 37 insertions(+), 11 deletions(-)
$ cat src/lib.rs
use std::collections::HashMap;
use std::fmt;

#[derive(Debug, Clone)]
pub struct Book {
    pub title: String,
    pub pages: u32,
    pub shelf: char,
}

impl Book {
    pub fn new(title: &str, pages: u32, shelf: char) -> Book {
        Book {
            title: title.to_string(),
            pages: pages,
            shelf: shelf,
        }
    }
}

impl fmt::Display for Book {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(
            f,
            "{} ({} pages, shelf {})",
            self.title, self.pages, self.shelf
        )
    }
}

/// The books on each shelf, in the order they were given.
pub fn by_shelf(books: &[Book]) -> HashMap<char, Vec<&Book>> {
    let mut map = HashMap::new();
    for b in books {
        map.entry(b.shelf).or_insert_with(Vec::new).push(b);
    }
    map
}

/// The first book, if it has more than `pages` pages.
pub fn thick_first(books: &[Book], pages: u32) -> Option<&Book> {
    if let Some(b) = books.first()
        && b.pages > pages
    {
        Some(b)
    } else {
        None
    }
}
$ cargo fmt --check; echo "exit=$?"
exit=0
$ cargo fmt --check -- -l; echo "exit=$?"
exit=0
```

- `cargo fmt` prints nothing when it succeeds, and exits with 0. It changed `src/lib.rs` in place: `git diff --stat` counts 37 lines added and 11 removed, against the commit made before formatting.
- The file is now in the default style, exactly as the diff said.
- `cargo fmt --check` exits with 0 now: nothing left to change.
- `cargo fmt --check -- -l` prints nothing either. Everything after `--` goes to rustfmt, and rustfmt's `-l` (`--files-with-diff`) lists the files that need formatting, one per line, instead of the diff. It's handy for a CI log, or for a repository with hundreds of files.

`cargo fmt` formats every target in the package: the library, the binaries, and the files under `tests/`, `examples/` and `benches/`. From each one it follows the `mod` declarations to the module files. `cargo fmt --all` does the same for every package of a workspace.

## rustfmt and the edition

`rustfmt` can be run on a file directly. Here it fails:

```console runnable
$ rustfmt --check src/lib.rs; echo "exit=$?"
error: let chains are only allowed in Rust 2024 or later
  --> /home/learner/lab/shelf/src/lib.rs:42:8
   |
42 |     if let Some(b) = books.first()
   |        ^^^^^^^^^^^^^^^^^^^^^^^^^^^

exit=1
$ rustfmt --print-config current src/lib.rs | grep edition
edition = "2015"
style_edition = "2015"
$ rustfmt --edition 2024 --check src/lib.rs; echo "exit=$?"
exit=0
```

- `let chains are only allowed in Rust 2024 or later`. `shelf` is a Rust 2024 package, and the code is fine. But `rustfmt` run directly doesn't read `Cargo.toml`: the README says that "when running `rustfmt` directly, the `edition` defaults to 2015", and Rust 2015 has no `let` chains, so the file doesn't parse.
- `rustfmt --print-config current src/lib.rs` prints every setting rustfmt would use for that file, and `grep edition` picks two: `edition = "2015"` and `style_edition = "2015"`.
- `rustfmt --edition 2024 --check src/lib.rs` parses the file as Rust 2024, and finds nothing to change.

`cargo fmt` passes `--edition` for each crate, from the `edition` in its `Cargo.toml`. That is why `cargo fmt` worked. Editors, pre-commit hooks and scripts often run `rustfmt` on single files, though, and they need to be told.

## Two editions

`edition` and `style_edition` are two settings:

- `edition` is the Rust edition rustfmt parses the code as. The configuration guide: it "is important for syntax compatibility but does not directly control formatting behavior".
- `style_edition` is the edition of the Style Guide that decides the layout. When it isn't set, rustfmt uses the same value as `edition`.

The Style Guide changes only in style editions, the way the language changes only in editions: "to avoid breaking established code style, and CI jobs checking code style, changes to the default Rust style only appear in style editions." Rust 2015, 2018 and 2021 share one style. The 2024 style edition changed how names are sorted:

```console runnable
$ echo 'use std::num::{NonZeroU64, NonZeroU8, NonZeroU16, NonZeroU32};' | rustfmt --style-edition 2021
use std::num::{NonZeroU16, NonZeroU32, NonZeroU64, NonZeroU8};
$ echo 'use std::num::{NonZeroU64, NonZeroU8, NonZeroU16, NonZeroU32};' | rustfmt --style-edition 2024
use std::num::{NonZeroU8, NonZeroU16, NonZeroU32, NonZeroU64};
```

- `--style-edition 2021` sorts the four names character by character: `NonZeroU16` comes before `NonZeroU8`, because the character `1` comes before `8`.
- `--style-edition 2024` sorts them as people read numbers: `NonZeroU8`, then 16, 32 and 64. The Style Guide calls this version sorting: "sort x8, x16, x32, x64, x128 in that order".

So `rustfmt` and `cargo fmt` can disagree about a Rust 2024 crate even when the file parses: run directly, rustfmt uses the 2015 style, and puts `NonZeroU8` back at the end. Each one undoes what the other did.

## rustfmt.toml

rustfmt reads its settings from `rustfmt.toml`, or `.rustfmt.toml`, in the file's directory or any directory above it. When there is none, it looks in the home directory and in `~/.config/rustfmt/`. The configuration guide's advice is to set the edition there, so both ways of running rustfmt agree. Here is `shelf`'s, with two more settings:

```console runnable
$ cat rustfmt.toml
edition = "2024"
max_width = 80
use_field_init_shorthand = true
$ rustfmt --print-config current src/lib.rs | grep -E '^(max_width|use_field_init_shorthand|edition|style_edition) '
max_width = 80
edition = "2024"
style_edition = "2024"
use_field_init_shorthand = true
$ rustfmt --check src/lib.rs; echo "exit=$?"
Diff in /home/learner/lab/shelf/src/lib.rs:12:
     pub fn new(title: &str, pages: u32, shelf: char) -> Book {
         Book {
             title: title.to_string(),
-            pages: pages,
-            shelf: shelf,
+            pages,
+            shelf,
         }
     }
 }
exit=1
$ cargo fmt && git diff
diff --git a/src/lib.rs b/src/lib.rs
index a82b614..a5ea0f4 100644
--- a/src/lib.rs
+++ b/src/lib.rs
@@ -12,8 +12,8 @@ impl Book {
     pub fn new(title: &str, pages: u32, shelf: char) -> Book {
         Book {
             title: title.to_string(),
-            pages: pages,
-            shelf: shelf,
+            pages,
+            shelf,
         }
     }
 }
```

- `edition = "2024"` fixes `rustfmt` run directly, and `style_edition` follows it to 2024. `cargo fmt` gets the same edition from `Cargo.toml` either way, so this changes nothing for it.
- `max_width = 80` makes lines at most 80 columns wide, instead of the default 100.
- `use_field_init_shorthand = true` writes a field as `pages` instead of `pages: pages` when the value is a variable of the same name. The default is `false`: rustfmt changes layout, not code, unless an option asks.
- `rustfmt --print-config current` shows all four, read from the file.
- `rustfmt --check src/lib.rs` parses the file now, and finds one change to make. `cargo fmt` makes it, and `git diff` shows it: `pages,` and `shelf,`.

`shelf` had no line between 81 and 100 columns long, so `max_width = 80` changed nothing here.

## Settings on the command line

`--config` sets options for one run, over what the files say. `--print-config default` prints every option with its default value:

```console runnable
$ rustfmt --config max_width=60,tab_spaces=2 --check src/lib.rs | head -n 12
Diff in /home/learner/lab/shelf/src/lib.rs:3:
 
 #[derive(Debug, Clone)]
 pub struct Book {
-    pub title: String,
-    pub pages: u32,
-    pub shelf: char,
+  pub title: String,
+  pub pages: u32,
+  pub shelf: char,
 }
 
$ rustfmt --print-config default | wc -l
83
$ rustfmt --print-config default | head -n 8
max_width = 100
hard_tabs = false
tab_spaces = 4
newline_style = "Auto"
indent_style = "Block"
use_small_heuristics = "Default"
fn_call_width = 60
attr_fn_like_width = 70
```

- With `max_width=60,tab_spaces=2`, the struct's fields would move to an indent of 2 spaces. `head -n 12` cuts the diff short.
- The default configuration has 83 lines, one per option. The first few are the basics: `max_width = 100`, `hard_tabs = false` and `tab_spaces = 4`, `newline_style = "Auto"` (keep each file's line endings), and `use_small_heuristics = "Default"`.
- `fn_call_width = 60` and `attr_fn_like_width = 70` are two of the widths that decide when a call or an attribute's arguments are put one per line. `use_small_heuristics = "Default"` computes them from `max_width`: 60% and 70% of it. `use_small_heuristics = "Max"` sets them all to `max_width`, so more fits on one line.

`rustfmt --print-config default rustfmt.toml` writes the same list to a file, as a starting point.

## Mistakes rustfmt reports

rustfmt is lenient with names, and strict with values:

```console runnable
$ cat rustfmt.toml && cargo fmt --check; echo "exit=$?"
max_widht = 80
Warning: Unknown configuration option `max_widht`
exit=0
$ cat rustfmt.toml && cargo fmt --check; echo "exit=$?"
max_width = "80"
The file `/home/learner/lab/shelf/rustfmt.toml` failed to parse.
Error details: invalid type: string "80", expected usize
in `max_width`

exit=1
```

- `max_widht` is a typo. rustfmt prints `Warning: Unknown configuration option` and carries on with the default, 100, and exits with 0. A CI job that only looks at the exit status never sees it.
- `max_width = "80"` is a string where a number belongs. That stops rustfmt: `failed to parse`, with the reason, `invalid type: string "80", expected usize`, and exit status 1.

## Unstable options

Every option is stable or unstable. The configuration guide: "Stable options can always be used, while unstable options are only available on a nightly toolchain and must be opted into." Two popular ones, which merge and group imports, are unstable:

```console runnable
$ cat rustfmt.toml
edition = "2024"
max_width = 80
use_field_init_shorthand = true
imports_granularity = "Crate"
group_imports = "StdExternalCrate"
$ cargo fmt --check; echo "exit=$?"
Warning: can't set `imports_granularity = Crate`, unstable features are only available in nightly channel.
Warning: can't set `group_imports = StdExternalCrate`, unstable features are only available in nightly channel.
exit=0
$ cargo +nightly fmt --check; echo "exit=$?"
error: 'cargo-fmt' is not installed for the toolchain 'nightly-aarch64-unknown-linux-gnu'.
help: run `rustup component add --toolchain nightly-aarch64-unknown-linux-gnu rustfmt` to install it
exit=1
```

- Stable rustfmt warns, `can't set imports_granularity = Crate, unstable features are only available in nightly channel`, ignores both, and exits with 0. Nothing in the file changes.
- `cargo +nightly fmt` runs nightly's rustfmt, which would accept them. This machine's nightly has no rustfmt component, and the error says how to add one. A project that uses unstable options needs every contributor, and CI, to format with nightly.

Most projects keep to stable options. The configuration guide marks each option `Stable: Yes` or `Stable: No`, with a link to the issue that tracks it.

## Skipping code

Some code is laid out by hand on purpose, such as a table whose columns line up:

```console runnable
$ cargo fmt --check; echo "exit=$?"
Diff in /home/learner/lab/shelf/src/lib.rs:51:
 /// Prices in cents: a row for each size, a column for each binding.
 pub const PRICES: [[u32; 3]; 3] = [
     //  paper   cloth  leather
-    [    500,    750,   1200],  // small
-    [    900,   1350,   2100],  // medium
-    [   1500,   2250,   3500],  // large
+    [500, 750, 1200],   // small
+    [900, 1350, 2100],  // medium
+    [1500, 2250, 3500], // large
 ];
 
exit=1
$ tail -n 9 src/lib.rs

/// Prices in cents: a row for each size, a column for each binding.
#[rustfmt::skip]
pub const PRICES: [[u32; 3]; 3] = [
    //  paper   cloth  leather
    [    500,    750,   1200],  // small
    [    900,   1350,   2100],  // medium
    [   1500,   2250,   3500],  // large
];
$ cargo fmt --check; echo "exit=$?"
exit=0
```

- Without help, `cargo fmt` would squeeze the numbers to one space apart. It keeps the trailing comments lined up, but the columns of numbers are gone.
- `#[rustfmt::skip]` on the item tells rustfmt to leave that item as it is. The README: "For things you do not want rustfmt to mangle, use `#[rustfmt::skip]`." It's a tool attribute, and the Reference says what the compiler does with one: "When a tool is not in use, the tool's attributes are accepted without a warning."
- `cargo fmt --check` passes now, with the table untouched.

`#[rustfmt::skip]` works on items and statements. `#[rustfmt::skip::macros(name)]` leaves only the calls to the macro `name` alone. To skip a whole file, the attribute goes on its `mod` declaration, such as `#[rustfmt::skip] mod tables;`, because the form inside the file doesn't compile:

```console runnable
$ head -n 3 src/lib.rs
#![rustfmt::skip]
use std::collections::HashMap;
use std::fmt;
$ cargo build
   Compiling shelf v0.1.0 (/home/learner/lab/shelf)
error[E0658]: custom inner attributes are unstable
 --> src/lib.rs:1:4
  |
1 | #![rustfmt::skip]
  |    ^^^^^^^^^^^^^
  |
  = note: see issue #54726 <https://github.com/rust-lang/rust/issues/54726> for more information

For more information about this error, try `rustc --explain E0658`.
error: could not compile `shelf` (lib) due to 1 previous error
```

- `#![rustfmt::skip]`, with `!`, is an inner attribute: it applies to the module it's written in. The compiler accepts inner attributes from tools only on nightly: `custom inner attributes are unstable`, and the build stops. rustfmt itself would have skipped the file. Use them for the few places that need them: a skipped item is never formatted again, even when someone makes it messy.

## What rustfmt leaves alone

Some lines stay long however rustfmt is set up:

```console runnable
$ cargo fmt --check; echo "exit=$?"
exit=0
$ awk 'length > 80 { print FILENAME ":" FNR ": " length " columns" }' src/lib.rs
src/lib.rs:60: 131 columns
src/lib.rs:62: 108 columns
```

- `cargo fmt --check` passes, and the `awk` command finds two lines over 80 columns: line 60 is a comment, 131 columns, and line 62 is a string literal, 108.
- rustfmt doesn't break a string literal, because that would change the string. It doesn't rewrap comments either, unless `wrap_comments` is set, which is unstable. The README lists comments among the things rustfmt doesn't format.
- rustfmt reports neither line. `error_on_line_overflow`, which would, is unstable too.

The README lists the other things rustfmt formats only partly or not at all: macro definitions and most macro calls, code blocks inside comments, and code that doesn't parse. A macro call whose arguments parse like a function call's or an array's, such as `vec![1,2,3]`, is formatted that way. One whose arguments don't, such as `table!(1=>2, 3=>4)`, is left as written.

## In the editor and in CI

In VS Code, rust-analyzer formats with rustfmt: the Format Document command, or Shift+Alt+F (⇧⌥F on a Mac, Ctrl+Shift+I on Linux), formats the open file. Turning on the Editor: Format On Save setting formats each Rust file whenever it's saved. rust-analyzer runs the same `rustfmt`, with the same `rustfmt.toml`, so files saved in the editor pass `cargo fmt --check`.

In CI, the check is one command, which fails the job when anything isn't formatted:

```sh
cargo fmt --all --check
```

`--all` formats every package of the workspace, and the packages it depends on by local path. The exit status, 1, fails the job, and the diff in the log shows what to change. Running `cargo fmt` before committing is all it takes to keep it passing.

## Check yourself

```quiz
id: check-exit
question: "A CI job runs `cargo fmt --check` on a package with one badly indented line. What happens?"
options:
  - text: "It prints a diff of the change rustfmt would make, leaves the file alone, and exits with 1, which fails the job"
    correct: true
  - text: "It fixes the line and exits with 0"
    why: "That's `cargo fmt` without `--check`. With `--check`, no file changes."
  - text: "It fixes the line and exits with 1, so the job fails and the fix is in place"
    why: "`--check` never writes. \"Rustfmt will exit with `0` if Rustfmt would not make any formatting changes to the input, and `1` if Rustfmt would make changes.\""
explain: "`--check` is the CI form: a diff to read, and an exit status for the job."
```

```quiz
id: direct-edition
question: "`cargo fmt` formats a Rust 2024 package without a complaint, but `rustfmt src/lib.rs` fails with `let chains are only allowed in Rust 2024 or later`. Why?"
options:
  - text: "rustfmt run directly doesn't read `Cargo.toml`, and parses as Rust 2015 unless it's told the edition"
    correct: true
  - text: "The stable rustfmt can't parse `let` chains"
    why: "It can: `cargo fmt` formatted the same file, and `rustfmt --edition 2024` did too."
  - text: "`src/lib.rs` has to be formatted from the package's root with `cargo fmt`, never on its own"
    why: "rustfmt formats single files and standard input. It just needs the edition, from `--edition` or `rustfmt.toml`."
explain: "\"When running `cargo fmt`, the `edition` is automatically read from the `Cargo.toml` file. However, when running `rustfmt` directly, the `edition` defaults to 2015.\" `edition = \"2024\"` in `rustfmt.toml` fixes it for every way of running rustfmt."
```

```quiz
id: style-edition
question: "What does `style_edition` change?"
options:
  - text: "Which edition of the Style Guide rustfmt formats by, such as whether `NonZeroU8` sorts before or after `NonZeroU16`"
    correct: true
  - text: "Which Rust edition the code is parsed as"
    why: "That's `edition`. It \"is important for syntax compatibility but does not directly control formatting behavior\"."
  - text: "The edition `cargo fmt` writes into `Cargo.toml`"
    why: "rustfmt never edits `Cargo.toml`. It only reads the edition from it."
explain: "When `style_edition` isn't set it follows `edition`. The 2024 style edition brought version sorting: `x8, x16, x32, x64, x128`."
```

```quiz
id: unstable-option
question: "`rustfmt.toml` has `imports_granularity = \"Crate\"`, and `cargo fmt` runs on the stable toolchain. What happens?"
options:
  - text: "A warning that the option is unstable, and the file is formatted without it"
    correct: true
  - text: "An error, and nothing is formatted"
    why: "An unstable option is only a warning on stable: `can't set imports_granularity = Crate, unstable features are only available in nightly channel`. The exit status is 0."
  - text: "The imports are merged by crate, since the option is in the file"
    why: "Stable rustfmt ignores unstable options. Only nightly's rustfmt applies them."
explain: "A mistyped name is a warning too. A value of the wrong type, such as `max_width = \"80\"`, is the one that stops rustfmt."
```

```quiz
id: skip-table
question: "A constant holds a table with its numbers lined up in columns by hand, and `cargo fmt` keeps squeezing them. What's the usual fix?"
options:
  - text: "Put `#[rustfmt::skip]` on the constant"
    correct: true
  - text: "Set `disable_all_formatting = true` in `rustfmt.toml`"
    why: "That stops rustfmt formatting anything, in every file, to save one table."
  - text: "Put `#![rustfmt::skip]` at the top of the file"
    why: "That skips the whole module. Everything else in the file stops being formatted too."
explain: "Skip the smallest thing that needs it. A skipped item is never formatted again, so keep it to what is laid out on purpose."
```

```quiz
id: long-lines
question: "`max_width = 80`, and `cargo fmt --check` passes, but a line in the file is 108 columns long. What can that line be?"
options:
  - text: "A string literal, or a comment, that rustfmt can't break without changing it"
    correct: true
  - text: "Nothing: `--check` would have failed"
    why: "rustfmt reports no line it can't shorten. `error_on_line_overflow` would, and it's unstable."
  - text: "A line rustfmt hasn't reached yet, because it formats 80 columns at a time"
    why: "rustfmt formats the whole file. It leaves string literals and comments as they are."
explain: "Breaking a string literal would change the string, and rustfmt never changes what code does. Comments are only rewrapped with `wrap_comments`, which is unstable."
```

## Practice

```task
id: zones
title: Formatted, except the table
goal: |
  `~/lab/zones` is a library that prices parcels by zone and weight. `cargo fmt --check` fails on it: none of its files was formatted.

  Format the whole package so `cargo fmt --check` passes, except the table of zones in `src/zones.rs`. Its columns are lined up by hand, and it has to stay exactly as it is:

      pub const ZONES: [(&str, u32, u32); 4] = [
          ("local",       300,    50),
          ("national",    550,   120),
          ("europe",     1200,   350),
          ("world",      2500,   900),
      ];

  Skip nothing but the table, and don't change what the code does.
hints:
  - "`cargo fmt --check -- -l` lists the files that need formatting. There are three, and one of them is under `tests/`."
  - "`cargo fmt` would squeeze the table's columns too. Put `#[rustfmt::skip]` on the `ZONES` constant before you run it."
  - "If the table was squeezed already, put the four rows back as the goal shows them, then add the attribute."
folder: /home/learner/lab/zones
setup: |
  if [ ! -e /home/learner/lab/zones/Cargo.toml ]; then
    mkdir -p /home/learner/lab/zones/src /home/learner/lab/zones/tests
    cd /home/learner/lab/zones
    printf '[package]\nname = "zones"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! Shipping prices, by zone and weight.

  mod zones;

  pub use zones::{names,ZONES};

  /// The price in cents to send `grams` to `zone`, or None for a zone that isn't in ZONES.
  pub fn price(zone:&str,grams:u32)->Option<u32>{
      let (_,base,per_kg)=ZONES.iter().find(|(name,_,_)|*name==zone)?;
    Some(base+per_kg*grams.div_ceil(1000))
  }
  RS
    cat > src/zones.rs <<'RS'
  /// Each zone: its name, then the base price and the price per started kilogram, in cents.
  pub const ZONES: [(&str, u32, u32); 4] = [
      ("local",       300,    50),
      ("national",    550,   120),
      ("europe",     1200,   350),
      ("world",      2500,   900),
  ];

  /// The names of the zones, cheapest first.
  pub fn names()->Vec<&'static str>{ZONES.iter().map(|zone|zone.0).collect()}
  RS
    cat > tests/zones.rs <<'RS'
  use zones::{price,names};

  #[test]
  fn local_parcel(){assert_eq!(price("local",1500),Some(400));}

  #[test]
  fn unknown_zone() { assert_eq!(price("moon", 10), None); assert_eq!(names().len(),4); }
  RS
  fi
checks:
  - name: price and names work as before
    run: |
      sy-test /home/learner/lab/zones <<'RS'
      use zones::{ZONES, names, price};

      #[test]
      fn prices() {
          assert_eq!(price("local", 1500), Some(400));
          assert_eq!(price("world", 1), Some(3400));
          assert_eq!(price("europe", 0), Some(1200));
          assert_eq!(price("moon", 10), None);
      }

      #[test]
      fn table() {
          assert_eq!(names(), vec!["local", "national", "europe", "world"]);
          assert_eq!(ZONES[2], ("europe", 1200, 350));
      }
      RS
    expect: ok
    timeout: 180
  - name: cargo fmt --check passes
    run: |
      cd /home/learner/lab/zones
      if out=$(cargo fmt --check -- -l 2>&1); then echo formatted; else echo "$out" | sed 's|^/home/learner/lab/zones/||'; fi
    expect: formatted
    timeout: 60
  - name: Only the table is skipped
    run: |
      cd /home/learner/lab/zones
      skips=$(cat src/*.rs tests/*.rs | grep -c 'rustfmt::skip')
      table=$(grep -A2 -x -F '#[rustfmt::skip]' src/zones.rs | grep -c '^pub const ZONES')
      disabled=$(rustfmt --print-config current src/lib.rs 2>/dev/null | grep -c '^disable_all_formatting = true')
      echo "skips=$skips table=$table disabled=$disabled"
    expect: "skips=1 table=1 disabled=0"
  - name: The table keeps its columns
    run: |
      cd /home/learner/lab/zones
      grep -c -x -F -e '    ("local",       300,    50),' -e '    ("national",    550,   120),' -e '    ("europe",     1200,   350),' -e '    ("world",      2500,   900),' src/zones.rs
    expect: "4"
solution: |
  cd /home/learner/lab/zones
  sed -i 's|^pub const ZONES|#[rustfmt::skip]\npub const ZONES|' src/zones.rs
  cargo fmt
  cargo fmt --check
```

```task
id: atlas
title: The same format, either way
goal: |
  `~/lab/atlas` is a Rust 2024 library of map tiles. `cargo fmt --check` passes on it, but the team's CI job runs `ci.sh`, which checks each file of `src/` with `rustfmt --check` directly, and that fails.

  Add a `rustfmt.toml` to the package so that `rustfmt` run directly and `cargo fmt` format the code the same way, with the team's two rules:

  - lines are at most 90 columns wide;
  - a field whose value is a variable of the same name is written in the shorthand, `Tile { zoom, x, y }`.

  Then format the package, so that `sh ci.sh` and `cargo fmt --check` both pass. Leave `ci.sh` as it is.
hints:
  - "`sh ci.sh` shows what fails first: rustfmt, run on a file, parses it as Rust 2015 unless it's told the edition."
  - "`edition` in `rustfmt.toml` reaches `rustfmt` run directly. `style_edition` sets the layout, not the parser, so it's not enough on its own."
  - "The two rules are `max_width` and `use_field_init_shorthand`. `cargo fmt` applies them once they're in the file."
folder: /home/learner/lab/atlas
setup: |
  if [ ! -e /home/learner/lab/atlas/Cargo.toml ]; then
    mkdir -p /home/learner/lab/atlas/src
    cd /home/learner/lab/atlas
    printf '[package]\nname = "atlas"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > ci.sh <<'SH'
  #!/bin/sh
  # The formatting step of the team's CI job: rustfmt checks each file of src/.
  set -e
  for f in src/*.rs; do
      rustfmt --check "$f"
  done
  echo "formatting ok"
  SH
    cat > src/lib.rs <<'RS'
  //! Map tiles, by zoom level and position.

  use std::num::{NonZeroU8, NonZeroU16};

  /// A tile: its zoom level, from 1, and its column and row at that level.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Tile {
      pub zoom: NonZeroU8,
      pub x: u16,
      pub y: u16,
  }

  impl Tile {
      /// The tile at `zoom`, `x` and `y`, if there is one.
      pub fn new(zoom: u8, x: u16, y: u16) -> Option<Tile> {
          if let Some(zoom) = NonZeroU8::new(zoom)
              && let Some(side) = Tile::side(zoom)
              && x < side.get()
              && y < side.get()
          {
              Some(Tile {
                  zoom: zoom,
                  x: x,
                  y: y,
              })
          } else {
              None
          }
      }

      /// How many tiles there are across, and down, at `zoom`: 2 to the power of `zoom`.
      pub fn side(zoom: NonZeroU8) -> Option<NonZeroU16> {
          1u16.checked_shl(zoom.get().into())
              .and_then(NonZeroU16::new)
      }

      /// The tile one level up that covers this one, or None at zoom 1.
      pub fn parent(self) -> Option<Tile> {
          Tile::new(self.zoom.get() - 1, self.x / 2, self.y / 2)
      }
  }

  /// The tiles at `zoom` from `top_left` to `bottom_right`, both included, row by row.
  pub fn tiles_in_area(zoom: u8, top_left: (u16, u16), bottom_right: (u16, u16)) -> Vec<Tile> {
      let mut tiles = Vec::new();
      for y in top_left.1..=bottom_right.1 {
          for x in top_left.0..=bottom_right.0 {
              tiles.extend(Tile::new(zoom, x, y));
          }
      }
      tiles
  }
  RS
  fi
checks:
  - name: Tiles work as before
    run: |
      sy-test /home/learner/lab/atlas <<'RS'
      use atlas::{Tile, tiles_in_area};

      #[test]
      fn new_and_parent() {
          let t = Tile::new(3, 5, 7).unwrap();
          assert_eq!((t.zoom.get(), t.x, t.y), (3, 5, 7));
          assert_eq!(Tile::new(3, 8, 0), None);
          assert_eq!(Tile::new(0, 0, 0), None);
          assert_eq!(Tile::new(16, 0, 0), None);
          let p = t.parent().unwrap();
          assert_eq!((p.zoom.get(), p.x, p.y), (2, 2, 3));
          assert_eq!(Tile::new(1, 1, 1).unwrap().parent(), None);
      }

      #[test]
      fn area() {
          let tiles: Vec<(u16, u16)> = tiles_in_area(2, (1, 2), (2, 3)).iter().map(|t| (t.x, t.y)).collect();
          assert_eq!(tiles, vec![(1, 2), (2, 2), (1, 3), (2, 3)]);
          assert_eq!(tiles_in_area(1, (0, 0), (5, 5)).len(), 4);
      }
      RS
    expect: ok
    timeout: 180
  - name: ci.sh passes, and is as it was
    run: |
      cd /home/learner/lab/atlas
      if cmp -s ci.sh - <<'SH'
      #!/bin/sh
      # The formatting step of the team's CI job: rustfmt checks each file of src/.
      set -e
      for f in src/*.rs; do
          rustfmt --check "$f"
      done
      echo "formatting ok"
      SH
      then same=1; else same=0; fi
      sh ci.sh >/dev/null 2>&1
      echo "ci=$? same=$same"
    expect: "ci=0 same=1"
    timeout: 60
  - name: cargo fmt --check passes
    run: |
      cd /home/learner/lab/atlas
      if out=$(cargo fmt --check -- -l 2>&1); then echo formatted; else echo "$out" | sed 's|^/home/learner/lab/atlas/||'; fi
    expect: formatted
    timeout: 60
  - name: rustfmt run directly has the edition and the team's rules
    run: |
      cd /home/learner/lab/atlas
      rustfmt --print-config current src/lib.rs | awk -F' = ' '$1 ~ /^(edition|style_edition|max_width|use_field_init_shorthand)$/ { gsub(/"/, "", $2); printf "%s%s=%s", sep, $1, $2; sep = " " } END { print "" }'
    expect: "max_width=90 edition=2024 style_edition=2024 use_field_init_shorthand=true"
solution: |
  cd /home/learner/lab/atlas
  printf 'edition = "2024"\nmax_width = 90\nuse_field_init_shorthand = true\n' > rustfmt.toml
  cargo fmt
  sh ci.sh
```
