---
id: proc-macro-crates
title: "Proc-macro crates"
summary: "A procedural macro is a Rust function the compiler runs on your code: it takes tokens and returns tokens. This lesson builds one from nothing, in a workspace, `~/lab/peek`: a crate of type `proc-macro` and a binary that calls its macros. A `show!` macro prints the `TokenStream` it's given while the compiler runs, then walks it tree by tree: identifiers, punctuation with its spacing, literals and groups. Two more macros return code, one from a string and one built from a token. Then the ways a macro fails, with a panic or a `compile_error!`, the rules a proc-macro crate must follow, and the shared library the compiler loads."
minutes: 40
objectives:
  - "Make a `proc-macro` crate with `[lib] proc-macro = true`, and call its macros from another crate in a workspace"
  - "Write a function-like macro with `#[proc_macro]`, a `pub fn` from `TokenStream` to `TokenStream` at the crate root"
  - "Print a `TokenStream` and walk its `TokenTree`s: `Ident`, `Punct` with its `Spacing`, `Literal` and `Group`"
  - "Return code by parsing a string or by building tokens, and report an error with a panic or a `compile_error!`"
  - "Explain when the macro runs, why cargo shows its output again on a fresh build, and what the crate builds to"
sources:
  - title: "The Rust Programming Language, Macros"
    url: https://doc.rust-lang.org/book/ch20-05-macros.html
  - title: "The Rust Reference, Procedural Macros"
    url: https://doc.rust-lang.org/reference/procedural-macros.html
  - title: "proc_macro, Struct TokenStream"
    url: https://doc.rust-lang.org/proc_macro/struct.TokenStream.html
  - title: "proc_macro, Enum TokenTree"
    url: https://doc.rust-lang.org/proc_macro/enum.TokenTree.html
  - title: "proc_macro, Enum Spacing"
    url: https://doc.rust-lang.org/proc_macro/enum.Spacing.html
  - title: "The Cargo Book, Cargo Targets"
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
resources:
  - title: "proc_macro, the crate"
    url: https://doc.rust-lang.org/proc_macro/index.html
    kind: reference
    note: "Everything the compiler gives a procedural macro: `TokenStream`, the four kinds of token tree, `Span`, `Delimiter` and `Spacing`."
  - title: "proc-macro-workshop"
    url: https://github.com/dtolnay/proc-macro-workshop
    kind: guide
    note: "Five procedural macros to write, step by step, each with tests that say what to do next."
---

## A function the compiler runs

A `macro_rules!` macro matches its input against patterns and writes a template. A procedural macro is different in kind. The Book: "Procedural macros accept some code as an input, operate on that code, and produce some code as an output rather than matching against patterns and replacing the code with other code as declarative macros do." The macro is an ordinary Rust function, and the compiler calls it while it compiles the code that uses it.

There are three kinds, and they differ only in how they're called:

| Kind | Called as | Defined with | Lesson |
| --- | --- | --- | --- |
| Function-like | `custom!(...)` | `#[proc_macro]` | this one, and function-like-macros |
| Derive | `#[derive(CustomDerive)]` on a struct, enum or union | `#[proc_macro_derive(CustomDerive)]` | derive-macros |
| Attribute | `#[custom_attribute]` on an item | `#[proc_macro_attribute]` | attribute-macros |

All three are functions from a `TokenStream` to a `TokenStream`, and all three live in a crate of their own. The Reference: "Procedural macros must be defined in the root of a crate with the crate type of proc-macro. The macros may not be used from the crate where they are defined, and can only be used when imported in another crate."

So every procedural macro needs two crates: the one that defines it and one that uses it. A Cargo workspace keeps them together. Make one in `~/lab/peek`, with a `Cargo.toml` that lists no packages yet, and create the two packages inside it:

```console runnable
$ mkdir ~/lab/peek
$ cd ~/lab/peek
$ cat Cargo.toml
[workspace]
resolver = "3"
members = []
$ cargo new --lib peek_macros
    Creating library `peek_macros` package
      Adding `peek_macros` as member of workspace at `/home/learner/lab/peek`
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo new demo
    Creating binary (application) `demo` package
      Adding `demo` as member of workspace at `/home/learner/lab/peek`
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[workspace]
resolver = "3"
members = ["demo","peek_macros"]
```

- `[workspace]` makes `~/lab/peek/Cargo.toml` a workspace's root manifest, with no package of its own. `resolver = "3"` is the resolver the 2024 edition uses; a workspace without a root package has no edition to take it from, so it's written out.
- `cargo new --lib peek_macros` creates the crate that will define the macros. `Adding `peek_macros` as member of workspace` is cargo noticing the workspace above the new folder and adding the package to `members`.
- `cargo new demo` creates a binary, the crate that will call them. The final `cat` shows both in `members`, in the order cargo sorts them.

The two packages share one `Cargo.lock` and one `target` folder, at the workspace's root.

## The proc-macro crate type

A procedural macro is a `pub fn` with an attribute that says which kind it is. `#[proc_macro]` makes a function-like macro, called with `!`, named after the function. Put this in `peek_macros/src/lib.rs`, a macro that prints what it's given and expands to nothing, and build:

```console runnable
$ cd peek_macros
$ cat src/lib.rs
use proc_macro::TokenStream;

#[proc_macro]
pub fn show(input: TokenStream) -> TokenStream {
    eprintln!("show! got: {input}");
    TokenStream::new()
}
$ cargo build
   Compiling peek_macros v0.1.0 (/home/learner/lab/peek/peek_macros)
error: the `proc_macro` attribute is only usable with crates of the `proc-macro` crate type
 --> peek_macros/src/lib.rs:3:3
  |
3 | #[proc_macro]
  |   ^^^^^^^^^^

error[E0432]: unresolved import `proc_macro`
 --> peek_macros/src/lib.rs:1:5
  |
1 | use proc_macro::TokenStream;
  |     ^^^^^^^^^^ use of unresolved module or unlinked crate `proc_macro`
  |
  = help: if you wanted to use a crate named `proc_macro`, use `cargo add proc_macro` to add it to your `Cargo.toml`

For more information about this error, try `rustc --explain E0432`.
error: could not compile `peek_macros` (lib) due to 2 previous errors
```

Two errors, both because `peek_macros` is still an ordinary library:

- `the `proc_macro` attribute is only usable with crates of the `proc-macro` crate type`: rustc compiles each crate as one type, and the `#[proc_macro]` attribute means something only in a crate of type `proc-macro`.
- E0432, `unresolved import `proc_macro``: `proc_macro` is the compiler's own crate for macro authors, shipped with Rust, and rustc only links it into a crate of type `proc-macro`. The help, `cargo add proc_macro`, would fetch an unrelated crate of that name from crates.io; it's not the fix.

The crate type comes from `Cargo.toml`. The Cargo Book: "The proc-macro field indicates that the library is a procedural macro (reference). This is only valid for the [lib] target." Add a `[lib]` section with it:

```console runnable
$ cat Cargo.toml
[package]
name = "peek_macros"
version = "0.1.0"
edition = "2024"

[lib]
proc-macro = true

[dependencies]
$ cargo build
   Compiling peek_macros v0.1.0 (/home/learner/lab/peek/peek_macros)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
```

- `[lib]` holds the settings of the package's library target, `src/lib.rs`.
- `proc-macro = true` makes cargo pass `--crate-type proc-macro` to rustc, which the last section shows. That brings in `proc_macro`, with no `extern crate` and nothing under `[dependencies]`.

The function itself follows the Reference's rule for a function-like macro: "The proc_macro attribute may only be applied to a pub function of type fn(TokenStream) -> TokenStream where TokenStream comes from the proc_macro crate."

- `input: TokenStream` is what's between the delimiters of the call.
- The `TokenStream` it returns replaces the call. `TokenStream::new()` is an empty stream: the call expands to nothing.
- `eprintln!` writes to standard error while the macro runs, and the macro runs inside the compiler. The Reference: "Procedural macros run during compilation, and thus have the same resources that the compiler has. For example, standard input, error, and output are the same that the compiler has access to."

## Calling it from another crate

`demo` depends on `peek_macros` like on any library, by path because it's in the same workspace. Then it imports the macro by name and calls it where an item goes:

```console runnable
$ cd ../demo
$ cargo add peek_macros --path ../peek_macros
      Adding peek_macros (local) to dependencies
$ cat src/main.rs
use peek_macros::show;

show!(1 + 2 * x);

fn main() {
    println!("main runs");
}
$ cargo run
   Compiling peek_macros v0.1.0 (/home/learner/lab/peek/peek_macros)
   Compiling demo v0.1.0 (/home/learner/lab/peek/demo)
show! got: 1 + 2 * x
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `/home/learner/lab/peek/target/debug/demo`
main runs
```

- `cargo add peek_macros --path ../peek_macros` adds `peek_macros = { path = "../peek_macros" }` to `demo/Cargo.toml`; `(local)` is cargo saying it found the package on disk, not on crates.io.
- `use peek_macros::show;` imports the macro like a function or a type. A procedural macro is an item at its crate's root, in the macro namespace, so it's imported by path. No `#[macro_export]` or textual order is involved, unlike `macro_rules!`.
- `show!(1 + 2 * x);` is a call at item level: an item-position call ends in `;`, as with `macro_rules!`. `x` is never defined, and nothing complains: the tokens are only ever given to `show`, which returns nothing, so `x` never reaches the code that's compiled.
- `show! got: 1 + 2 * x` appears between `Compiling demo` and `Finished`: it's printed by the macro, inside rustc, while rustc compiles `demo`. By the time the program runs, the macro is long gone, and the program prints only `main runs`.

Build again, with nothing changed, and the line is there again:

```console runnable
$ cargo run -v
       Fresh peek_macros v0.1.0 (/home/learner/lab/peek/peek_macros)
       Fresh demo v0.1.0 (/home/learner/lab/peek/demo)
show! got: 1 + 2 * x
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `/home/learner/lab/peek/target/debug/demo`
main runs
$ touch src/main.rs
$ cargo run -q
show! got: 1 + 2 * x
main runs
```

`cargo run -v` shows why: `Fresh peek_macros` and `Fresh demo` mean cargo compiled neither, so the macro didn't run. Cargo keeps what rustc printed while it compiled `demo`, the macro's line included, and prints it again each time the crate is fresh, so that a fresh build shows what the last real one did. `touch src/main.rs` makes `demo` older than its source, so cargo compiles it again, and the macro runs again. A macro runs once per compilation of the crate that calls it, not once per build and never when the program runs.

## What a TokenStream holds

The input is tokens, not Rust code. The tokens have to be ones Rust's lexer knows, but they don't have to form any Rust syntax:

```console runnable
$ cat src/main.rs
use peek_macros::show;

show!(SELECT name FROM users WHERE id = 7);
show!(1+2   *x);
show!(a /* a comment */ b // another
    c);
show!(
    /// A doc comment.
    struct S;
);

fn main() {}
$ cargo build -q
show! got: SELECT name FROM users WHERE id = 7
show! got: 1+2 *x
show! got: a b c
show! got: /// A doc comment.
struct S;
```

- `SELECT name FROM users WHERE id = 7` is SQL, and lexes as identifiers, a `=` and a literal. `show!` prints it as it was written.
- `1+2   *x` prints as `1+2 *x`: a `TokenStream` holds tokens, with no whitespace between them. The compiler remembers, for each token, whether the next one followed it directly, and the printer puts one space wherever it didn't. The three spaces were never in the stream.
- The comments are gone: `a /* a comment */ b // another` and the line break after it reach the macro as `a b c`. The lexer drops comments before anything sees the tokens.
- A doc comment isn't dropped. `/// A doc comment.` prints back as a doc comment, but it reaches the macro as tokens, which the walk below shows.

The documentation of `TokenStream`'s `Display` describes this text as "a string that is supposed to be losslessly convertible back into the same token stream (modulo spans)", and warns: "the exact form of the output is subject to change, e.g. there might be changes in the whitespace used between tokens." A macro should look at the tokens, not search their text.

Delimiters are the one thing the lexer insists on. A call whose `(`, `[` and `{` don't balance never reaches the macro:

```console runnable
$ cat src/main.rs
use peek_macros::show;

show!(a (b c);

fn main() {}
$ cargo build -q
error: this file contains an unclosed delimiter
 --> demo/src/main.rs:5:14
  |
3 | show!(a (b c);
  |      - unclosed delimiter
4 |
5 | fn main() {}
  |             ^

error: could not compile `demo` (bin "demo") due to 1 previous error
```

`this file contains an unclosed delimiter` comes from the lexer, before macro expansion: the `(` before `b` is never closed, and the error points to the end of the file, where the lexer was still looking for its `)`. A macro's input is always a balanced list of token trees.

### The tree, with Debug

`{input:#?}` prints the stream with `Debug`, which shows what it's made of:

```console runnable
$ cd ../peek_macros
$ cat src/lib.rs
use proc_macro::TokenStream;

#[proc_macro]
pub fn show(input: TokenStream) -> TokenStream {
    eprintln!("{input:#?}");
    TokenStream::new()
}
$ cd ../demo
$ cat src/main.rs
use peek_macros::show;

show!(x += (y));

fn main() {}
$ cargo build -q
TokenStream [
    Ident {
        ident: "x",
        span: #0 bytes(30..31),
    },
    Punct {
        ch: '+',
        spacing: Joint,
        span: #0 bytes(32..33),
    },
    Punct {
        ch: '=',
        spacing: Alone,
        span: #0 bytes(33..34),
    },
    Group {
        delimiter: Parenthesis,
        stream: TokenStream [
            Ident {
                ident: "y",
                span: #0 bytes(36..37),
            },
        ],
        span: #0 bytes(35..38),
    },
]
```

The stream of `x += (y)` is a list of four trees:

- `Ident { ident: "x", … }`: an identifier.
- `Punct { ch: '+', spacing: Joint, … }` and `Punct { ch: '=', spacing: Alone, … }`: `+=` is two tokens, one character each. `spacing: Joint` on the `+` says the next token, `=`, follows it with no space between, so together they can be the operator `+=`.
- `Group { delimiter: Parenthesis, stream: TokenStream [ … ] }`: a group is a delimited tree, with a stream of its own inside, here the `Ident` `y`. Brackets and braces make groups too.
- `span: #0 bytes(30..31)` on each token is where it came from: file `#0`, bytes 30 to 31 of it. `use peek_macros::show;` and the blank line after it are 24 bytes, and `show!(` 6 more, so `x` is byte 30. Spans are how a macro's errors point into the caller's code; spans-and-errors uses them.

### The four kinds of tree

`proc_macro::TokenTree` is an enum of those kinds: `Group`, "A token stream surrounded by bracket delimiters."; `Ident`, "An identifier."; `Punct`, "A single punctuation character (+, ,, $, etc.)."; and `Literal`, "A literal character ('a'), string ("hello"), number (2.3), etc." A `TokenStream` can be iterated, one `TokenTree` at a time. This `show!` prints each tree and its kind, with the delimiter of a group and the spacing of a punctuation mark:

```console runnable
$ cd ../peek_macros
$ cat src/lib.rs
use proc_macro::{TokenStream, TokenTree};

#[proc_macro]
pub fn show(input: TokenStream) -> TokenStream {
    for tree in input {
        let kind = match &tree {
            TokenTree::Group(group) => format!("Group, {:?}", group.delimiter()),
            TokenTree::Ident(_) => "Ident".to_string(),
            TokenTree::Punct(punct) => format!("Punct, {:?}", punct.spacing()),
            TokenTree::Literal(_) => "Literal".to_string(),
        };
        eprintln!("{:<12} {kind}", tree.to_string());
    }
    TokenStream::new()
}
$ cd ../demo
$ cat src/main.rs
use peek_macros::show;

show!(x += -1.5 'a ([b], c) "s" r#fn ::);
show!(
    /// Hi.
    fn f() {}
);

fn main() {}
$ cargo build -q
x            Ident
+            Punct, Joint
=            Punct, Alone
-            Punct, Alone
1.5          Literal
'            Punct, Joint
a            Ident
([b], c)     Group, Parenthesis
"s"          Literal
r#fn         Ident
:            Punct, Joint
:            Punct, Alone
#            Punct, Alone
[doc = " Hi."] Group, Bracket
fn           Ident
f            Ident
()           Group, Parenthesis
{}           Group, Brace
```

The first call, `x += -1.5 'a ([b], c) "s" r#fn ::`, is twelve trees:

- `x`, `+` (`Joint`) and `=` (`Alone`) are as in the `Debug` output. `=` is `Alone` because a space follows it.
- `-` and `1.5` are two trees: the minus isn't part of the number. The Reference, on tokens from source code: "Negation (e.g. -1) is supported as a part of integer and floating point literals." That is, a macro can build a `Literal` holding `-1`, but source code's `-1` reaches it as a `Punct` and a `Literal`.
- `'a` is a `'` and an `Ident` `a`, with `'` marked `Joint`. The Reference: "Lifetimes are broken into a ' character and an identifier."
- `([b], c)` is one tree, a `Group` with `Parenthesis`: the loop sees only the top level. The bracket group `[b]` is inside it, a level down.
- `"s"` is a `Literal`, quotes included, and `r#fn` is an `Ident`: a raw identifier is still one identifier.
- `::` is two `Punct`s, `Joint` then `Alone`. The Reference: "All multi-character operators are broken into single characters."

The second call holds a function with a doc comment. Here the comment is tokens: `#`, then a `Bracket` group holding `doc = " Hi."`. The compiler turns `/// Hi.` into the attribute `#[doc = " Hi."]` before any macro sees it, and `Display` printed it back as `///` in the earlier example. `fn`, `f`, `()` and `{}` follow: keywords are `Ident`s, and an empty `()` or `{}` is a `Group` with an empty stream.

The documentation of `Spacing` gives the rule for tokens from source code: `Joint` is set "When a Punct is immediately followed by another Punct without a whitespace. E.g. + is Joint in += and ++." and "When a single quote ' is immediately followed by an identifier without a whitespace." Everything else is `Alone`: "E.g. + is Alone in + =, +ident and +()."

## Returning tokens

A macro's output is a `TokenStream` too. There are two ways to make one: parse it from a string, or build it from token trees. `peek_macros` gets a macro of each:

```console runnable
$ cd ../peek_macros
$ cat src/lib.rs
use proc_macro::{Literal, TokenStream, TokenTree};

/// Defines `fn answer() -> u32`, which returns 42.
#[proc_macro]
pub fn make_answer(_input: TokenStream) -> TokenStream {
    "fn answer() -> u32 { 42 }".parse().unwrap()
}

/// The number of token trees it's given, as an integer literal.
#[proc_macro]
pub fn count(input: TokenStream) -> TokenStream {
    let n = input.into_iter().count();
    TokenTree::Literal(Literal::usize_unsuffixed(n)).into()
}
$ cd ../demo
$ cat src/main.rs
use peek_macros::{count, make_answer};

make_answer!();

fn main() {
    println!("{}", answer());
    let lengths = [0u8; count!(a (b c) [d])];
    println!("{} {}", count!(x += 1), lengths.len());
}
$ cargo run -q
42
4 3
```

- `make_answer` returns `"fn answer() -> u32 { 42 }".parse().unwrap()`, the Reference's own example. `TokenStream` implements `FromStr`, which runs the lexer on the string. The call `make_answer!();` is replaced by the function, and `main` calls `answer()`, which prints 42.
- `count` counts the token trees: `input.into_iter().count()`, at the top level only. `count!(a (b c) [d])` is 3, an `a` and two groups, and `count!(x += 1)` is 4, because `+=` is two trees.
- `Literal::usize_unsuffixed(n)` makes the integer literal `3`, with no `usize` suffix, so the compiler infers its type from where it's used, as with any `3` in source code. `TokenTree::Literal(…)` wraps it in a tree, and `.into()` makes a stream of that one tree, with `TokenStream`'s `From<TokenTree>`.
- `[0u8; count!(a (b c) [d])]` uses the call as an array's length, which must be a constant. It works because the macro's output is the literal `3` in the code, before type checking. A function can't do that.

`cargo expand`, run in `demo`, shows the code after expansion:

```console runnable
$ cargo expand -q

#![feature(prelude_import)]
extern crate std;
#[prelude_import]
use std::prelude::rust_2024::*;
use peek_macros::{count, make_answer};
fn answer() -> u32 {
    42
}
fn main() {
    {
        ::std::io::_print(format_args!("{0}\n", answer()));
    };
    let lengths = [0u8; 3];
    {
        ::std::io::_print(format_args!("{0} {1}\n", 4, lengths.len()));
    };
}
```

`make_answer!();` has become `fn answer() -> u32 { 42 }`, the array is `[0u8; 3]`, and `count!(x += 1)` is the `4` passed to `format_args!`. `use peek_macros::{count, make_answer};` stays: an import is an item like any other, although nothing uses it after expansion. `cargo expand` is the subcommand macro-basics introduced.

## When the macro can't expand

A macro returns a `TokenStream`, not a `Result`. The Reference: "Procedural macros have two ways of reporting errors. The first is to panic. The second is to emit a compile_error macro invocation." Make `count!()`, with nothing to count, an error, first with a panic:

```console runnable
$ cd ../peek_macros
$ sed -n '/^pub fn count/,$p' src/lib.rs
pub fn count(input: TokenStream) -> TokenStream {
    let n = input.into_iter().count();
    if n == 0 {
        panic!("count! needs at least one token");
    }
    TokenTree::Literal(Literal::usize_unsuffixed(n)).into()
}
$ cd ../demo
$ cat src/main.rs
use peek_macros::count;

fn main() {
    println!("{}", count!());
}
$ cargo build -q
error: proc macro panicked
 --> demo/src/main.rs:4:20
  |
4 |     println!("{}", count!());
  |                    ^^^^^^^^
  |
  = help: message: count! needs at least one token

error: could not compile `demo` (bin "demo") due to 1 previous error
```

The Reference: "Panics are caught by the compiler and are turned into a compiler error." The error is `proc macro panicked`, under the whole call, `count!()`, and the panic's message is a `help:` line. It's a hard error: the program isn't built.

The other way is to return a call to `compile_error!`, the standard macro whose expansion is an error with the message it's given. The macro returns it as tokens, parsed from a string:

```console runnable
$ cd ../peek_macros
$ sed -n '/^pub fn count/,$p' src/lib.rs
pub fn count(input: TokenStream) -> TokenStream {
    let n = input.into_iter().count();
    if n == 0 {
        return r#"compile_error!("count! needs at least one token")"#.parse().unwrap();
    }
    TokenTree::Literal(Literal::usize_unsuffixed(n)).into()
}
$ cd ../demo
$ cargo build -q
error: count! needs at least one token
 --> demo/src/main.rs:4:20
  |
4 |     println!("{}", count!());
  |                    ^^^^^^^^
  |
  = note: this error originates in the macro `count` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `demo` (bin "demo") due to 1 previous error
```

- `r#"compile_error!("count! needs at least one token")"#` is a raw string, so the quotes of the message need no escaping. Parsed, it's the tokens of a call: `compile_error`, `!` and a group holding a string literal.
- The call replaces `count!()`, and the compiler expands it: the error's message is the macro's own text, `count! needs at least one token`, with no `proc macro panicked` around it.
- The error points to the whole call, `count!()`. Tokens made by parsing a string get the call's span: the documentation of `FromStr` says "All tokens in the parsed stream get Span::call_site() spans."
- `this error originates in the macro `count`` says the error came out of an expansion.

`compile_error!` is the better way for errors the user caused: the message is the error, and spans-and-errors shows how to point it at the token that's wrong, not at the whole call. A panic is for a bug in the macro itself.

The output must also make sense where the call is. The compiler parses it as whatever that place expects:

```console runnable
$ cd ../peek_macros
$ sed -n '/^pub fn make_answer/,/^}/p' src/lib.rs
pub fn make_answer(_input: TokenStream) -> TokenStream {
    "let answer = 42;".parse().unwrap()
}
$ cd ../demo
$ cat src/main.rs
use peek_macros::make_answer;

make_answer!();

fn main() {}
$ cargo build -q
error: macro expansion ignores keyword `let` and any tokens following
 --> demo/src/main.rs:3:1
  |
3 | make_answer!();
  | ^^^^^^^^^^^^^^ caused by the macro expansion here
  |
  = note: the usage of `make_answer!` is likely invalid in item context

error: could not compile `demo` (bin "demo") due to 1 previous error
```

`let answer = 42;` is a statement, and `make_answer!();` is at item level, where a statement can't go. The compiler parsed what items it could, none, and reported the rest: `macro expansion ignores keyword `let` and any tokens following`, `the usage of `make_answer!` is likely invalid in item context`. The macro ran fine; its output is wrong for the place it's called.

One failure the compiler can't report. The Reference: "Endless loops are not caught by the compiler which hangs the compiler." A macro that never returns makes the build hang, with no error. And a macro can do anything its code does: read files, open connections, start programs. The Reference: "procedural macros have the same security concerns that Cargo’s build scripts have." Depending on a crate of macros is running its code on your machine when you build.

## The rules of a proc-macro crate

The crate type comes with rules, and each has its own error. A macro can't be used in the crate that defines it, because that crate is still being compiled when the macro would have to run:

```console runnable
$ cd ../peek_macros
$ cat src/lib.rs
use proc_macro::{Literal, TokenStream, TokenTree};

/// The number of token trees it's given, as an integer literal.
#[proc_macro]
pub fn count(input: TokenStream) -> TokenStream {
    let n = input.into_iter().count();
    TokenTree::Literal(Literal::usize_unsuffixed(n)).into()
}

const TWO: usize = count!(a b);
$ cargo build -q
error: can't use a procedural macro from the same crate that defines it
  --> peek_macros/src/lib.rs:10:20
   |
10 | const TWO: usize = count!(a b);
   |                    ^^^^^

error: could not compile `peek_macros` (lib) due to 1 previous error
```

A `proc-macro` crate's only public items are its macros. A `pub fn` helper, which another crate could otherwise call, is refused:

```console runnable
$ cat src/lib.rs
use proc_macro::{Literal, TokenStream, TokenTree};

/// The number of token trees it's given, as an integer literal.
#[proc_macro]
pub fn count(input: TokenStream) -> TokenStream {
    TokenTree::Literal(Literal::usize_unsuffixed(trees(input))).into()
}

pub fn trees(input: TokenStream) -> usize {
    input.into_iter().count()
}
$ cargo build -q
error: `proc-macro` crate types currently cannot export any items other than functions tagged with `#[proc_macro]`, `#[proc_macro_derive]`, or `#[proc_macro_attribute]`
 --> peek_macros/src/lib.rs:9:1
  |
9 | pub fn trees(input: TokenStream) -> usize {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

error: could not compile `peek_macros` (lib) due to 1 previous error
```

The macro's function must be `pub`. That one comes with an odd warning, `unused macro definition: `count``: the compiler counts the private function as a macro, which nothing can call.

```console runnable
$ cat src/lib.rs
use proc_macro::{Literal, TokenStream, TokenTree};

/// The number of token trees it's given, as an integer literal.
#[proc_macro]
fn count(input: TokenStream) -> TokenStream {
    TokenTree::Literal(Literal::usize_unsuffixed(trees(input))).into()
}

fn trees(input: TokenStream) -> usize {
    input.into_iter().count()
}
$ cargo build -q
error: functions tagged with `#[proc_macro]` must be `pub`
 --> peek_macros/src/lib.rs:5:1
  |
5 | fn count(input: TokenStream) -> TokenStream {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

warning: unused macro definition: `count`
 --> peek_macros/src/lib.rs:5:4
  |
5 | fn count(input: TokenStream) -> TokenStream {
  |    ^^^^^
  |
  = note: `#[warn(unused_macros)]` (part of `#[warn(unused)]`) on by default

error: could not compile `peek_macros` (lib) due to 1 previous error; 1 warning emitted
```

And it must be at the crate's root, not in a module. Here a module holds the real `count`, and a function at the root calls it:

```console runnable
$ cat src/lib.rs
use proc_macro::TokenStream;

mod counting {
    use proc_macro::{Literal, TokenStream, TokenTree};

    /// The number of token trees it's given, as an integer literal.
    #[proc_macro]
    pub fn count(input: TokenStream) -> TokenStream {
        TokenTree::Literal(Literal::usize_unsuffixed(input.into_iter().count())).into()
    }
}

/// The number of token trees it's given, as an integer literal.
#[proc_macro]
pub fn count(input: TokenStream) -> TokenStream {
    counting::count(input)
}
$ cargo build -q
error: functions tagged with `#[proc_macro]` must currently reside in the root of the crate
 --> peek_macros/src/lib.rs:8:5
  |
8 |     pub fn count(input: TokenStream) -> TokenStream {
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

error: could not compile `peek_macros` (lib) due to 1 previous error
```

All four are fixed the same way: the macros at the root, `pub`, and everything else private. A private helper function is fine, here `trees`, and so are private modules of helpers:

```console runnable
$ cat src/lib.rs
use proc_macro::{Literal, TokenStream, TokenTree};

/// Defines `fn answer() -> u32`, which returns 42.
#[proc_macro]
pub fn make_answer(_input: TokenStream) -> TokenStream {
    "fn answer() -> u32 { 42 }".parse().unwrap()
}

/// The number of token trees it's given, as an integer literal.
#[proc_macro]
pub fn count(input: TokenStream) -> TokenStream {
    TokenTree::Literal(Literal::usize_unsuffixed(trees(input))).into()
}

fn trees(input: TokenStream) -> usize {
    input.into_iter().count()
}
$ cargo build -q
```

## Built for the compiler

The crate type changes what the crate builds to. `cargo clean -p peek_macros` throws away its build, so that `cargo build -v` compiles it again and shows the `rustc` command:

```console runnable
$ cd ..
$ cargo build -v -p demo 2>&1 | grep -o "rustc --crate-name peek_macros.*--crate-type proc-macro[^-]*"
rustc --crate-name peek_macros --edition=2024 peek_macros/src/lib.rs --error-format=json --json=diagnostic-rendered-ansi,artifacts,future-incompat --crate-type proc-macro 
$ cargo build -v -p demo 2>&1 | grep -o -- "--extern proc_macro"
--extern proc_macro
$ ls target/debug/deps | grep peek_macros
libpeek_macros-7311c5cb3408fc30.so
peek_macros-7311c5cb3408fc30.d
$ file target/debug/deps/libpeek_macros-*.so
target/debug/deps/libpeek_macros-7311c5cb3408fc30.so: ELF 64-bit LSB shared object, ARM aarch64, version 1 (SYSV), dynamically linked, BuildID[sha1]=db3d2e671ec65d32b7870871d962ff785bf8db28, with debug_info, not stripped
$ cargo tree -p demo
demo v0.1.0 (/home/learner/lab/peek/demo)
└── peek_macros v0.1.0 (proc-macro) (/home/learner/lab/peek/peek_macros)
```

- `--crate-type proc-macro` is what `proc-macro = true` became.
- `--extern proc_macro` makes the compiler's `proc_macro` crate available, which is why `use proc_macro::TokenStream;` needs no dependency.
- `target/debug/deps` holds `libpeek_macros-7311c5cb3408fc30.so`: a `.so`, a shared library, where an ordinary library builds to an `.rlib`. The hash in the name tells apart builds of the same crate with different settings.
- `file` describes it: `ELF 64-bit LSB shared object, ARM aarch64`, a dynamic library for this machine. rustc loads it while compiling `demo` and calls `show`, `count` and the rest in it, so it's built for the machine the compiler runs on.
- `cargo tree` marks the dependency `(proc-macro)`. `demo`'s program doesn't contain `peek_macros` at all: only the code the macros wrote ends up in it.

## Check yourself

```quiz
id: crate-type
question: "`peek_macros/src/lib.rs` has a `#[proc_macro]` function, and `use proc_macro::TokenStream;` fails with E0432. What fixes it?"
options:
  - text: "`proc-macro = true` under `[lib]` in `peek_macros/Cargo.toml`"
    correct: true
  - text: "`cargo add proc_macro`"
    why: "That's the help's guess, and it would fetch an unrelated crate from crates.io. `proc_macro` comes with the compiler, linked into crates of type `proc-macro`."
  - text: "`extern crate proc_macro;` at the top of `lib.rs`"
    why: "rustc only provides `proc_macro` to a crate of type `proc-macro`. Once the crate is one, the `use` works with no `extern crate`."
explain: "The same key fixes the other error: \"the `proc_macro` attribute is only usable with crates of the `proc-macro` crate type\"."
```

```quiz
id: when-runs
question: "`show!` calls `eprintln!`, and `cargo run` prints `show! got: 1 + 2 * x` before `main runs`. When did the macro run?"
options:
  - text: "While rustc compiled `demo`, before the program existed"
    correct: true
  - text: "When the program started, before `main`"
    why: "The program only contains what the macro returned, nothing. The line appeared between `Compiling demo` and `Finished`."
  - text: "Each time `cargo run` runs"
    why: "Not when `demo` is fresh: then cargo prints the line it saved, and `cargo run -v` shows `Fresh demo`."
explain: "A macro runs once per compilation of the crate that calls it. `touch src/main.rs` forced one."
```

```quiz
id: replay
question: "A second `cargo run`, with nothing changed, prints `show! got: 1 + 2 * x` again. What does `cargo run -v` show about that?"
options:
  - text: "`Fresh demo`: nothing was compiled, and cargo printed what rustc had printed the last time it compiled `demo`"
    correct: true
  - text: "`Compiling demo`: cargo always compiles a crate that uses a procedural macro"
    why: "It showed `Fresh peek_macros` and `Fresh demo`, and `Finished` in 0.00s."
  - text: "`Running`: the program prints the line"
    why: "The program prints only `main runs`. The line comes before `Finished`."
explain: "Cargo keeps a crate's compiler output and shows it again when the crate is fresh."
```

```quiz
id: spacing
question: "What does a macro get for `x += 1`?"
options:
  - text: "Four trees: `Ident` `x`, `Punct` `+` marked `Joint`, `Punct` `=` marked `Alone`, `Literal` `1`"
    correct: true
  - text: "Three trees: `x`, the operator `+=` and `1`"
    why: "A `Punct` is one character. The Reference: \"All multi-character operators are broken into single characters.\" `count!(x += 1)` was 4."
  - text: "The string `x += 1`"
    why: "A macro gets a `TokenStream`; `Display` prints it as text, but the trees are what the macro reads."
explain: "`Joint` says the next token follows with no space, so `+` and `=` together can be `+=`."
```

```quiz
id: negative
question: "`show!(-1.5)` walks the stream at the top level. What does it see?"
options:
  - text: "A `Punct` `-` and a `Literal` `1.5`"
    correct: true
  - text: "One `Literal`, `-1.5`"
    why: "A `Literal` can hold a negative number only when a macro builds one. Source code's minus is a separate token."
  - text: "A `Group` holding `-` and `1.5`"
    why: "Only `()`, `[]` and `{}` make groups."
explain: "The walk printed `-` as `Punct, Alone` and `1.5` as `Literal`."
```

```quiz
id: doc-tokens
question: "A macro's input holds `/// Hi.` before a function. What tokens does that comment become?"
options:
  - text: "A `#` and a bracket group holding `doc = \" Hi.\"`: the attribute `#[doc = \" Hi.\"]`"
    correct: true
  - text: "Nothing: comments are dropped by the lexer"
    why: "Ordinary comments are. A doc comment is documentation, and the walk printed `#` and `[doc = \" Hi.\"]` for it."
  - text: "One `Literal`, the comment's text"
    why: "The text is a `Literal` inside the bracket group, after `doc` and `=`."
explain: "`Display` prints the attribute back as `///`, which hides the tokens; the walk shows them."
```

```quiz
id: parse-output
question: "`make_answer` returns `\"fn answer() -> u32 { 42 }\".parse().unwrap()`. What does `.parse()` do here?"
options:
  - text: "It runs the lexer on the string and gives a `TokenStream` whose tokens all have the call's span"
    correct: true
  - text: "It checks that the string is a valid function"
    why: "It only makes tokens. `\"let answer = 42;\"` parsed fine, and failed later, where the call was: \"macro expansion ignores keyword `let`\"."
  - text: "It compiles the function inside the macro"
    why: "The macro returns tokens; the compiler parses and compiles them where the call was."
explain: "The documentation of `FromStr` for `TokenStream`: \"All tokens in the parsed stream get Span::call_site() spans.\""
```

```quiz
id: compile-error
question: "`count!()` should be an error. Why return `compile_error!(\"count! needs at least one token\")` rather than panic with that message?"
options:
  - text: "The message becomes the error itself; a panic is reported as `proc macro panicked`, with the message as a `help:` line"
    correct: true
  - text: "A panic would crash the compiler"
    why: "The Reference: \"Panics are caught by the compiler and are turned into a compiler error.\""
  - text: "A panic is only a warning"
    why: "Both fail the build. They differ in what the user reads."
explain: "Both point at the call. spans-and-errors points an error at the token that's wrong."
```

```quiz
id: crate-rules
question: "Which of these does a `proc-macro` crate accept?"
options:
  - text: "A private `fn trees(input: TokenStream) -> usize` that a macro calls"
    correct: true
  - text: "A `pub fn trees` that other crates can call"
    why: "\"`proc-macro` crate types currently cannot export any items other than functions tagged with `#[proc_macro]`, `#[proc_macro_derive]`, or `#[proc_macro_attribute]`\"."
  - text: "A `#[proc_macro]` function inside `mod counting`"
    why: "\"functions tagged with `#[proc_macro]` must currently reside in the root of the crate\"."
explain: "Macros at the root and `pub`; everything else private."
```

```quiz
id: same-crate
question: "Why can't `peek_macros` call its own `count!`?"
options:
  - text: "The macro runs as a compiled library loaded by rustc, and `peek_macros` is the crate being compiled into that library"
    correct: true
  - text: "It needs `use crate::count;` first"
    why: "No import helps: \"can't use a procedural macro from the same crate that defines it\"."
  - text: "Macros can only be called from binaries"
    why: "Any other crate can call it, a library too."
explain: "The `.so` in `target/debug/deps` is what rustc loads to run the macros."
```

```command
id: add-path
question: In `~/lab/peek/demo`, add the workspace's `peek_macros`, in `../peek_macros`, as a dependency.
accept: [cargo add peek_macros --path ../peek_macros]
pattern: '^cargo add (peek_macros --path \.\./peek_macros/?|--path \.\./peek_macros/?( peek_macros)?)$'
placeholder: cargo add …
```

```command
id: build-verbose
question: At the workspace's root, build the `demo` package and its dependencies, printing the commands cargo runs.
accept: [cargo build -v -p demo]
pattern: '^cargo build (-v|--verbose) (-p|--package) demo$|^cargo build (-p|--package) demo (-v|--verbose)$'
placeholder: cargo build …
```

## Practice

```task
id: idents
title: Every identifier
goal: |
  `~/lab/idents` is meant to define a function-like macro, `idents!`, whose call is an array of the identifiers in its input, as string literals, in order: `idents!(a + b * c)` is `["a", "b", "c"]`. The crate isn't a proc-macro crate yet, and the macro returns an empty array.

  Make it work:

  - `idents!(a + b * c)` is `["a", "b", "c"]`, and keywords count: `idents!(let total = price * 2)` is `["let", "total", "price"]`;
  - identifiers inside groups count too, at any depth, in the order they're written: `idents!(f(x, [y]) { z })` is `["f", "x", "y", "z"]`;
  - input with no identifier gives an empty array: `idents!(1 + "two")`.
hints:
  - "The crate type first: `[lib]` with `proc-macro = true` in `Cargo.toml`."
  - "Walk the trees with a function that calls itself on `group.stream()` for each `TokenTree::Group`, and collects `ident.to_string()` for each `TokenTree::Ident`."
  - "Two ways to make the array: `format!(\"[{}]\", …)` with each name written with `{:?}`, then `.parse().unwrap()`; or a `Group` with `Delimiter::Bracket` around `Literal::string(&name)`s and `Punct::new(',', Spacing::Alone)`s."
folder: /home/learner/lab/idents
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/idents/Cargo.toml ]; then
    pkg /home/learner/lab/idents
    cat > /home/learner/lab/idents/src/lib.rs <<'RS'
  use proc_macro::TokenStream;

  /// The identifiers in its input, keywords included, at any depth and in order, as an array of
  /// string literals: `idents!(f(x) + y)` is `["f", "x", "y"]`.
  #[proc_macro]
  pub fn idents(_input: TokenStream) -> TokenStream {
      "[]".parse().unwrap()
  }
  RS
  fi
checks:
  - name: idents! lists the identifiers at any depth, in order
    run: |
      sy-test /home/learner/lab/idents <<'RS'
      use idents::idents;

      #[test]
      fn top_level() {
          assert_eq!(idents!(a + b * c).as_slice(), ["a", "b", "c"]);
          assert_eq!(idents!(let total = price * 2).as_slice(), ["let", "total", "price"]);
      }

      #[test]
      fn inside_groups() {
          assert_eq!(idents!(f(x, [y]) { z }).as_slice(), ["f", "x", "y", "z"]);
          assert_eq!(idents!(((deep))).as_slice(), ["deep"]);
      }

      #[test]
      fn none() {
          let names: [&str; 0] = idents!(1 + "two");
          assert!(names.is_empty());
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/idents
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/idents
  cat >> Cargo.toml <<'T'

  [lib]
  proc-macro = true
  T
  cat > src/lib.rs <<'RS'
  use proc_macro::{TokenStream, TokenTree};

  /// The identifiers in its input, keywords included, at any depth and in order, as an array of
  /// string literals: `idents!(f(x) + y)` is `["f", "x", "y"]`.
  #[proc_macro]
  pub fn idents(input: TokenStream) -> TokenStream {
      let mut names = Vec::new();
      collect(input, &mut names);
      let items: Vec<String> = names.iter().map(|name| format!("{name:?}")).collect();
      format!("[{}]", items.join(", ")).parse().unwrap()
  }

  /// Pushes the identifiers of `stream` onto `names`, those inside groups included.
  fn collect(stream: TokenStream, names: &mut Vec<String>) {
      for tree in stream {
          match tree {
              TokenTree::Ident(ident) => names.push(ident.to_string()),
              TokenTree::Group(group) => collect(group.stream(), names),
              TokenTree::Punct(_) | TokenTree::Literal(_) => {}
          }
      }
  }
  RS
  cargo build
```

```task
id: ops
title: Whole operators
goal: |
  `~/lab/ops` defines `ops!`, whose call is meant to be an array of the operators and other punctuation in its input, each written whole: `ops!(x += 1; y == z)` is meant to be `["+=", ";", "=="]`. It gives one string per character instead, `["+", "=", ";", "=", "="]`.

  Make it join the characters of each operator, using what each `Punct` says about the token after it:

  - `ops!(x += 1; y == 2 && z != 3)` is `["+=", ";", "==", "&&", "!="]`, and `ops!(a::b -> c => d)` is `["::", "->", "=>"]`;
  - inside groups too, in order: `ops!(f(a <= b), [c >>= 1])` is `["<=", ",", ">>="]`;
  - punctuation written apart stays apart: `ops!(- -x)` is `["-", "-"]`, and `ops!(a + -b)` is `["+", "-"]`.
hints:
  - "A `Punct` whose `spacing()` is `Spacing::Joint` is followed, with no space, by another `Punct`: keep adding characters to the current operator while the last one was `Joint`, and finish it at the first `Alone`."
  - "In `- -x`, both are `Alone`, because a space follows the first. Joining every `Punct` that follows another would give `--`."
folder: /home/learner/lab/ops
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ops/Cargo.toml ]; then
    macros /home/learner/lab/ops
    cat > /home/learner/lab/ops/src/lib.rs <<'RS'
  use proc_macro::{TokenStream, TokenTree};

  /// The operators and other punctuation in its input, at any depth and in order, each written
  /// whole, as an array of string literals: `ops!(x += 1; y == z)` is `["+=", ";", "=="]`.
  #[proc_macro]
  pub fn ops(input: TokenStream) -> TokenStream {
      let mut found = Vec::new();
      collect(input, &mut found);
      let items: Vec<String> = found.iter().map(|op| format!("{op:?}")).collect();
      format!("[{}]", items.join(", ")).parse().unwrap()
  }

  /// Pushes the punctuation of `stream` onto `found`, that inside groups included.
  fn collect(stream: TokenStream, found: &mut Vec<String>) {
      for tree in stream {
          match tree {
              TokenTree::Punct(punct) => found.push(punct.as_char().to_string()),
              TokenTree::Group(group) => collect(group.stream(), found),
              TokenTree::Ident(_) | TokenTree::Literal(_) => {}
          }
      }
  }
  RS
  fi
checks:
  - name: ops! gives each operator whole, inside groups too
    run: |
      sy-test /home/learner/lab/ops <<'RS'
      use ops::ops;

      #[test]
      fn whole() {
          assert_eq!(ops!(x += 1; y == 2 && z != 3).as_slice(), ["+=", ";", "==", "&&", "!="]);
          assert_eq!(ops!(a::b -> c => d).as_slice(), ["::", "->", "=>"]);
      }

      #[test]
      fn in_groups() {
          assert_eq!(ops!(f(a <= b), [c >>= 1]).as_slice(), ["<=", ",", ">>="]);
          assert_eq!(ops!((x..=y)).as_slice(), ["..="]);
      }

      #[test]
      fn apart() {
          assert_eq!(ops!(- -x).as_slice(), ["-", "-"]);
          assert_eq!(ops!(a + -b).as_slice(), ["+", "-"]);
          let none: [&str; 0] = ops!(a b);
          assert!(none.is_empty());
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/ops
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/ops
  cat > src/lib.rs <<'RS'
  use proc_macro::{Spacing, TokenStream, TokenTree};

  /// The operators and other punctuation in its input, at any depth and in order, each written
  /// whole, as an array of string literals: `ops!(x += 1; y == z)` is `["+=", ";", "=="]`.
  #[proc_macro]
  pub fn ops(input: TokenStream) -> TokenStream {
      let mut found = Vec::new();
      collect(input, &mut found);
      let items: Vec<String> = found.iter().map(|op| format!("{op:?}")).collect();
      format!("[{}]", items.join(", ")).parse().unwrap()
  }

  /// Pushes the punctuation of `stream` onto `found`, that inside groups included. Characters
  /// written together, each `Joint` but the last, make one operator.
  fn collect(stream: TokenStream, found: &mut Vec<String>) {
      let mut current = String::new();
      for tree in stream {
          match tree {
              TokenTree::Punct(punct) => {
                  current.push(punct.as_char());
                  if punct.spacing() == Spacing::Alone {
                      found.push(std::mem::take(&mut current));
                  }
              }
              TokenTree::Group(group) => collect(group.stream(), found),
              TokenTree::Ident(_) | TokenTree::Literal(_) => {}
          }
      }
  }
  RS
  cargo build
```

```task
id: even
title: An error, not a panic
goal: |
  `~/lab/even` defines `even!`, which takes one even integer literal and expands to it: `even!(4)` is `4`. On anything else it panics, so the user reads `proc macro panicked` and the panic's message as a `help:` line.

  Report the errors with `compile_error!` instead, so that the error's own message is the explanation:

  - `even!(4)` is still `4`, and `even!(10)` can be a constant's value: `const TEN: u64 = even!(10);`;
  - `even!(3)` fails to build with the error `even! needs an even integer literal, not 3`;
  - `even!(x)` fails with `even! needs an even integer literal, not x`: the message ends with the input, as `Display` writes it.
hints:
  - "Return early with the tokens of a call: `format!(\"compile_error!({:?})\", message)` writes the message as a string literal, quotes and escapes included; `.parse().unwrap()` makes it a `TokenStream`."
  - "`input.to_string()` is the input's text, for the message and for `parse::<u64>()`. Parse it before the `input` is returned, or clone it."
folder: /home/learner/lab/even
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/even/Cargo.toml ]; then
    macros /home/learner/lab/even
    cat > /home/learner/lab/even/src/lib.rs <<'RS'
  use proc_macro::TokenStream;

  /// Its input, which must be an even integer literal: `even!(4)` is `4`.
  #[proc_macro]
  pub fn even(input: TokenStream) -> TokenStream {
      let text = input.to_string();
      let n: u64 = text.parse().expect("even! needs an integer literal");
      if !n.is_multiple_of(2) {
          panic!("even! needs an even integer literal");
      }
      input
  }
  RS
  fi
checks:
  - name: even! passes an even literal through
    run: |
      sy-test /home/learner/lab/even <<'RS'
      use even::even;

      const TEN: u64 = even!(10);

      #[test]
      fn evens() {
          assert_eq!(even!(4), 4);
          assert_eq!(TEN, 10);
          assert_eq!(even!(0) + even!(2), 2);
      }
      RS
    expect: ok
    timeout: 120
  - name: even!(3) is the error, with its message
    run: |
      sy-test /home/learner/lab/even <<'RS' | grep -o -m 1 'error: even!.*'
      use even::even;

      #[test]
      fn odd() {
          assert_eq!(even!(3), 3);
      }
      RS
    expect: "error: even! needs an even integer literal, not 3"
    timeout: 120
  - name: even!(x) is the error, with its message
    run: |
      sy-test /home/learner/lab/even <<'RS' | grep -o -m 1 'error: even!.*'
      use even::even;

      #[test]
      fn not_a_number() {
          let x = 2;
          assert_eq!(even!(x), 2);
      }
      RS
    expect: "error: even! needs an even integer literal, not x"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/even
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/even
  cat > src/lib.rs <<'RS'
  use proc_macro::TokenStream;

  /// Its input, which must be an even integer literal: `even!(4)` is `4`.
  #[proc_macro]
  pub fn even(input: TokenStream) -> TokenStream {
      let text = input.to_string();
      match text.parse::<u64>() {
          Ok(n) if n.is_multiple_of(2) => input,
          _ => {
              let message = format!("even! needs an even integer literal, not {text}");
              format!("compile_error!({message:?})").parse().unwrap()
          }
      }
  }
  RS
  cargo build
```
