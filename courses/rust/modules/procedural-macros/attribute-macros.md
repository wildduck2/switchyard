---
id: attribute-macros
title: "Attribute macros"
summary: "An attribute macro is an attribute you write yourself, like `#[test]`: it gets the item it's on, and what it returns replaces the item. This lesson starts with the Reference's `show_streams`, which prints the two token streams an attribute macro gets, and sees what's in them, what happens when the macro returns nothing, and where an attribute macro can go. Then it builds `#[trace]`, which prints a line when a function starts and another when it ends: it parses the function with `syn`'s `full` feature, wraps its body, finds out why a `return` skips the second line and fixes it with a closure, and takes options, `#[trace(name = \"...\", ret)]`, parsed with `syn::meta::parser`."
minutes: 45
objectives:
  - "Write an attribute macro with `#[proc_macro_attribute]`, and say what its two `TokenStream`s hold and what happens to the item it returns"
  - "Say where an attribute macro can be used, and what a macro that returns nothing does to the item"
  - "Parse a function into a `syn::ItemFn` with syn's `full` feature, change its body with `parse_quote!` and return it with `quote!`"
  - "Wrap a function's body in a closure so that `return` and `?` don't skip the code after it"
  - "Parse an attribute's options, `key = value` and flags, with `syn::meta::parser` and `parse_macro_input!(... with ...)`, and report unknown ones"
sources:
  - title: "The Rust Reference, Procedural Macros"
    url: https://doc.rust-lang.org/reference/procedural-macros.html
  - title: "The Rust Programming Language, Macros"
    url: https://doc.rust-lang.org/book/ch20-05-macros.html
  - title: "syn, Struct ItemFn"
    url: https://docs.rs/syn/latest/syn/struct.ItemFn.html
  - title: "syn, Function syn::meta::parser"
    url: https://docs.rs/syn/latest/syn/meta/fn.parser.html
  - title: "syn, Struct ParseNestedMeta"
    url: https://docs.rs/syn/latest/syn/meta/struct.ParseNestedMeta.html
  - title: "syn, Macro parse_macro_input"
    url: https://docs.rs/syn/latest/syn/macro.parse_macro_input.html
  - title: "syn, Struct LitStr"
    url: https://docs.rs/syn/latest/syn/struct.LitStr.html
  - title: "syn 3.0.0 release notes"
    url: https://github.com/dtolnay/syn/releases/tag/3.0.0
resources:
  - title: "syn's trace-var example"
    url: https://github.com/dtolnay/syn/tree/master/examples/trace-var
    kind: guide
    note: "An attribute macro that rewrites a function's body to print every assignment to the variables it names, with syn's `fold` feature."
  - title: "Tracking issue for procedural macros and \"hygiene 2.0\", rust-lang/rust#54727"
    url: https://github.com/rust-lang/rust/issues/54727
    kind: reference
    note: "The issue E0658 points to for an attribute macro on a statement, which is still unstable."
---

## An attribute of your own

`#[test]`, `#[allow(...)]` and `#[derive(...)]` are attributes the compiler knows. An attribute macro is one that a proc-macro crate defines. The Book: "Attribute-like macros are similar to custom derive macros, but instead of generating code for the derive attribute, they allow you to create new attributes. They’re also more flexible: derive only works for structs and enums; attributes can be applied to other items as well, such as functions."

The Book's example is a web framework's `#[route(GET, "/")]` on a function `fn index()`. The macro is a function with two `TokenStream` parameters: the first gets what's inside the attribute's parentheses, `GET, "/"`, and the second gets the function it's on.

The other difference from a derive is what happens to the output. A derive's items are added after the type, and the type stays. The Reference, for an attribute macro: "The item to which the attribute is applied is replaced by the zero or more items in the returned TokenStream." The macro gets the item and decides what's left of it: the same item, a changed one, more items, or nothing.

## A workspace for the lesson

`~/lab/attrs` is a workspace, as `~/lab/hello` was in derive-macros, with a proc-macro crate and a program that uses it:

```console runnable
$ mkdir ~/lab/attrs
$ cd ~/lab/attrs
$ cat Cargo.toml
[workspace]
resolver = "3"
members = []
$ cargo new -q --lib attrs_macros
$ cargo new -q app
$ cd attrs_macros
$ cat Cargo.toml
[package]
name = "attrs_macros"
version = "0.1.0"
edition = "2024"

[dependencies]

[lib]
proc-macro = true
$ cd ../app
$ cargo add -q attrs_macros --path ../attrs_macros
```

- The workspace's `Cargo.toml` has `members = []`, and `cargo new` adds each new package to it.
- `-q`, quiet, leaves out the lines `cargo new` and `cargo add` print when they succeed.
- `attrs_macros/Cargo.toml` gets a `[lib]` table with `proc-macro = true`, which makes it a proc-macro crate. A table can go anywhere in the file; here it's at the end, after `[dependencies]`.
- `cargo add -q attrs_macros --path ../attrs_macros`, in `app`, makes `app` depend on the macro crate by its path.

## The two token streams

The Reference's `show_streams` is an attribute macro that prints what it gets and changes nothing. It prints with `eprintln!` here, as `show!` did in proc-macro-crates:

```console runnable
$ cd ../attrs_macros
$ cat src/lib.rs
use proc_macro::TokenStream;

#[proc_macro_attribute]
pub fn show_streams(attr: TokenStream, item: TokenStream) -> TokenStream {
    eprintln!("attr: \"{attr}\"");
    eprintln!("item: \"{item}\"");
    item
}
$ cd ../app
$ cat src/main.rs
use attrs_macros::show_streams;

// Example: Basic function.
#[show_streams]
fn invoke1() {}

// Example: Attribute with input.
#[show_streams(bar)]
fn invoke2() {}

// Example: Multiple tokens in the input.
#[show_streams(multiple => tokens)]
fn invoke3() {}

// Example: Delimiters in the input.
#[show_streams { delimiters }]
fn invoke4() {}

fn main() {
    invoke1();
    invoke2();
    invoke3();
    invoke4();
}
$ cargo run -q
attr: ""
item: "fn invoke1() {}"
attr: "bar"
item: "fn invoke2() {}"
attr: "multiple => tokens"
item: "fn invoke3() {}"
attr: "delimiters"
item: "fn invoke4() {}"
```

- `#[proc_macro_attribute]` makes `show_streams` an attribute macro, used as `#[show_streams]`. The Reference: "The proc_macro_attribute attribute defines an attribute macro which can be used as an outer attribute." Outer means written before the item, as `#[...]`.
- The function takes two `TokenStream`s and returns one. `attr` is what's inside the attribute, `item` is the item. Returning `item` as it came makes the attribute do nothing.
- The four `eprintln!` pairs come out while `cargo run` compiles `app`, one pair per use of the attribute. The program itself prints nothing: the four functions are empty.

What each use gave the macro:

- `#[show_streams]` alone: `attr` is empty.
- `#[show_streams(bar)]`: `attr` is `bar`, without the parentheses.
- `#[show_streams(multiple => tokens)]`: `attr` is `multiple => tokens`. It isn't valid Rust, and it doesn't have to be: an attribute holds tokens, and only the macro decides what they mean.
- `#[show_streams { delimiters }]`: braces work as well as parentheses, and they're left out too.

The Reference: "The first TokenStream parameter is the delimited token tree following the attribute’s name but not including the outer delimiters. If the applied attribute contains only the attribute name or the attribute name followed by empty delimiters, the TokenStream is empty."

`item` is the function each time: `fn invoke1() {}` and so on. The `// Example:` comments before each one aren't in it: an ordinary comment isn't a token.

## The item, with its other attributes

The Reference: "The second TokenStream is the rest of the item, including other attributes on the item." A struct with a doc comment, a derive before the macro's attribute, and an `allow` after it, and an `impl` with the attribute too:

```console runnable
$ cat src/main.rs
use attrs_macros::show_streams;

/// A point.
#[derive(Debug)]
#[show_streams(on a struct)]
#[allow(dead_code)]
struct Point {
    x: i32,
}

#[show_streams]
impl Point {
    fn new() -> Self {
        Point { x: 0 }
    }
}

fn main() {
    println!("{:?}", Point::new());
}
$ cargo run -q
attr: "on a struct"
item: "/// A point.
#[allow(dead_code)] struct Point { x: i32, }"
attr: ""
item: "impl Point { fn new() -> Self { Point { x: 0 } } }"
Point { x: 0 }
```

- The struct's `item` starts with `/// A point.`: a doc comment is an attribute, `#[doc = " A point."]`, and a `TokenStream` prints it back as a comment. Then comes `#[allow(dead_code)]`, which was after `#[show_streams(...)]`. It's there to stop rustc from warning that `x` is never read.
- `#[derive(Debug)]` isn't in `item`. It was above `#[show_streams(...)]`, and the compiler handles an item's attributes from the top: it had already taken the derive off the struct when `show_streams` ran. The derive still did its work: `println!("{:?}", ...)` printed `Point { x: 0 }` with the `Debug` impl it wrote. An attribute macro only sees the attributes below its own.
- The tokens print with a space between each, so `Point { x: i32, }` keeps the comma after the last field that the source had, and loses the line breaks.
- On an `impl`, `item` is the whole `impl` block, with its functions inside.

An attribute macro can go on more than functions. The Reference lists where: "Attribute macros can only be used on" items, items in `extern` blocks, inherent and trait implementations, and trait definitions.

## Returning nothing

What the macro returns replaces the item, and that includes returning nothing. Add a second macro to `attrs_macros/src/lib.rs`, after `show_streams`, that returns an empty `TokenStream`. `sed -n '10,14p'` prints lines 10 to 14 of the file (`-n` stops `sed` printing every line, and `10,14p` prints those), which is the new function:

```console runnable
$ cd ../attrs_macros
$ sed -n '10,14p' src/lib.rs
#[proc_macro_attribute]
pub fn gone(_attr: TokenStream, _item: TokenStream) -> TokenStream {
    TokenStream::new()
}
$ cd ../app
$ cat src/main.rs
use attrs_macros::gone;

#[gone]
fn greet() {
    println!("hello");
}

fn main() {
    greet();
}
$ cargo build -q
error[E0425]: cannot find function `greet` in this scope
 --> app/src/main.rs:9:5
  |
9 |     greet();
  |     ^^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `app` (bin "app") due to 1 previous error
```

- `TokenStream::new()` is an empty stream: no items.
- `#[gone]` on `greet` replaced `greet` with nothing. The macro reported nothing; the error comes later, from the code that calls `greet`: E0425, "cannot find function `greet` in this scope".

A macro that drops or renames the item it's on breaks code that uses it, far from the attribute. Most attribute macros give back the item they got, changed.

## Not on a statement

The Reference's list doesn't have statements. Put the attribute on a `let`:

```console runnable
$ cat src/main.rs
use attrs_macros::show_streams;

fn main() {
    #[show_streams]
    let x = 1;
    println!("{x}");
}
$ cargo build -q
error[E0658]: macro attributes on statements are unstable
 --> app/src/main.rs:4:5
  |
4 |     #[show_streams]
  |     ^^^^^^^^^^^^^^^
  |
  = note: see issue #54727 <https://github.com/rust-lang/rust/issues/54727> for more information

attr: ""
item: "let x = 1;"
For more information about this error, try `rustc --explain E0658`.
error: could not compile `app` (bin "app") due to 1 previous error
```

- E0658, "macro attributes on statements are unstable": an attribute macro on a statement needs a nightly feature, tracked in issue #54727.
- The macro still ran, and printed `attr: ""` and `item: "let x = 1;"`. The compiler expands the macro and reports the error.

The Reference has one more rule: "Attribute macros cannot be used as an inner attribute." An inner attribute is written `#![...]` inside what it applies to, as `#![allow(dead_code)]` at the top of a file; `#![show_streams]` isn't allowed.

## A function, parsed

The next macro changes a function, and to change it, it parses it. syn's type for a function is `ItemFn`:

```rust
pub struct ItemFn {
    pub attrs: Vec<Attribute>,
    pub vis: Visibility,
    pub modifiers: FnModifiers,
    pub sig: Signature,
    pub block: Box<Block>,
}
```

- `attrs`: the attributes on the function, the ones below the macro's own.
- `vis`: `pub`, `pub(crate)`, or nothing.
- `modifiers`: new in syn 3, "Additional optional information about a function", and empty for an ordinary one. The release notes say the new `...Modifiers` structs are there "To reserve more room for language evolution".
- `sig`: the signature, from `fn` to the return type: `sig.ident` is the name, `sig.inputs` the parameters, `sig.output` the return type.
- `block`: the body, its braces and the statements in them.

syn's documentation for it says "Available on crate feature full only." A derive only needs the `derive` feature, for types; functions, statements and expressions are in `full`:

```console runnable
$ cd ../attrs_macros
$ cargo add syn --features full
    Updating crates.io index
      Adding syn v3.0.9 to dependencies
             Features:
             + clone-impls
             + derive
             + full
             + parsing
             + printing
             + proc-macro
             - extra-traits
             - fold
             - test
             - visit
             - visit-mut
    Updating crates.io index
     Locking 4 packages to highest Rust 1.99.0 compatible versions
      Adding proc-macro2 v1.0.107
      Adding quote v1.0.47
      Adding syn v3.0.9
      Adding unicode-ident v1.0.27
$ cargo add -q quote
```

- `cargo add syn --features full` adds syn with `full` on: `+ full` in the feature list. `extra-traits` stays off, so these types have no `Debug`.
- `Locking 4 packages` writes `Cargo.lock` with syn and the crates it depends on, `proc-macro2`, `quote` and `unicode-ident`. `to highest Rust 1.99.0 compatible versions`: cargo picks the newest version of each that works with the installed compiler.
- `quote` is already in the lock, because syn depends on it. `cargo add -q quote` makes it a dependency of `attrs_macros` itself, so the macro can use `quote!`.

## #[trace]: lines around a call

`#[trace]` makes a function print `enter NAME` when it's called and `exit NAME` when it returns. The first version puts the function's body in a `let`, between two `eprintln!`s:

```console runnable
$ cat src/lib.rs
use proc_macro::TokenStream;
use quote::quote;
use syn::{ItemFn, parse_macro_input, parse_quote};

/// Prints `enter NAME` and `exit NAME` around each call of the function.
#[proc_macro_attribute]
pub fn trace(_attr: TokenStream, item: TokenStream) -> TokenStream {
    let mut function = parse_macro_input!(item as ItemFn);
    let name = function.sig.ident.to_string();
    let block = &function.block;
    function.block = parse_quote!({
        eprintln!("enter {}", #name);
        let result = #block;
        eprintln!("exit {}", #name);
        result
    });
    quote!(#function).into()
}
$ cd ../app
$ cat src/main.rs
use attrs_macros::trace;

#[trace]
fn add(a: i32, b: i32) -> i32 {
    a + b
}

#[trace]
fn first_even(numbers: &[i32]) -> Option<i32> {
    for &n in numbers {
        if n % 2 == 0 {
            return Some(n);
        }
    }
    None
}

fn main() {
    println!("{}", add(2, 3));
    println!("{:?}", first_even(&[1, 4, 5]));
}
$ cargo run -q
enter add
exit add
5
enter first_even
Some(4)
```

- `parse_macro_input!(item as ItemFn)` parses the item into an `ItemFn`, as it parsed a `DeriveInput` in derive-macros. `_attr` isn't used yet.
- `function.sig.ident.to_string()` is the function's name as a `String`. `quote!` writes a `String` as a string literal, so `#name` becomes `"add"`.
- `function.block = parse_quote!({ ... })` gives the function a new body. `parse_quote!` parses the tokens into the type it's assigned to, here `Box<Block>`.
- `let result = #block;` puts the old body, braces and all, where an expression goes: a block is an expression, and its value is its last expression. Then `exit` is printed, and `result` is the new body's value.
- `quote!(#function)` writes the whole function back out, its attributes, visibility and signature as they were and its new body.

`add` printed both lines. `first_even` printed `enter first_even` and `Some(4)`, and no `exit first_even`. `cargo expand -q first_even` shows the function after the macro ran; the argument to `cargo expand` names one item, so it prints only that:

```console runnable
$ cargo expand -q first_even

fn first_even(numbers: &[i32]) -> Option<i32> {
    {
        ::std::io::_eprint(format_args!("enter {0}\n", "first_even"));
    };
    let result = {
        for &n in numbers {
            if n % 2 == 0 {
                return Some(n);
            }
        }
        None
    };
    {
        ::std::io::_eprint(format_args!("exit {0}\n", "first_even"));
    };
    result
}
```

- `eprintln!` has become `::std::io::_eprint(format_args!(...))`, its own expansion.
- The old body is inside `let result = { ... };`, and its `return Some(n);` is still there. `return` leaves the function, not the block around it: `first_even` returned `Some(4)` from inside the `let`, and the code after it never ran.

The same goes for `?`, which returns from the function on an error. A macro that puts the user's body inside a function can't let the body leave early that way.

## The body in a closure

The fix is to give the body a function of its own. A closure is one, and `return` in a closure returns from the closure:

```console runnable
$ cd ../attrs_macros
$ sed -n '7,20p' src/lib.rs
pub fn trace(_attr: TokenStream, item: TokenStream) -> TokenStream {
    let mut function = parse_macro_input!(item as ItemFn);
    let name = function.sig.ident.to_string();
    let output = &function.sig.output;
    let block = &function.block;
    function.block = parse_quote!({
        eprintln!("enter {}", #name);
        let result = (move || #output #block)();
        eprintln!("exit {}", #name);
        result
    });
    quote!(#function).into()
}
$ cd ../app
$ cargo run -q
enter add
exit add
5
enter first_even
exit first_even
Some(4)
$ cargo expand -q first_even

fn first_even(numbers: &[i32]) -> Option<i32> {
    {
        ::std::io::_eprint(format_args!("enter {0}\n", "first_even"));
    };
    let result = (move || -> Option<i32> {
        for &n in numbers {
            if n % 2 == 0 {
                return Some(n);
            }
        }
        None
    })();
    {
        ::std::io::_eprint(format_args!("exit {0}\n", "first_even"));
    };
    result
}
```

- `sed -n '7,20p' src/lib.rs` prints the function, lines 7 to 20.
- `function.sig.output` is the return type, a `syn::ReturnType`: `-> Option<i32>` for `first_even`, or no tokens at all for a function that returns nothing.
- `(move || #output #block)()` makes a closure with the function's return type and the old body, and calls it at once. `move` moves the arguments the body uses into the closure; it's called once, so nothing needs them afterwards.
- `return Some(n)` now returns from the closure, the closure's value goes into `result`, and the `exit` line runs.

The output has `exit first_even`. The expansion shows the closure, `(move || -> Option<i32> { ... })()`, and the `return` inside it.

A closure with a return type written out, `|| -> T`, has to have a block for its body, and `#block` is one, with its braces. The return type makes the closure return what the function did, so a `return` or a `?` inside means what it meant in the function.

`?` works the same way:

```console runnable
$ cat src/main.rs
use attrs_macros::trace;

#[trace]
fn parse_sum(a: &str, b: &str) -> Result<i32, std::num::ParseIntError> {
    Ok(a.parse::<i32>()? + b.parse::<i32>()?)
}

fn main() {
    println!("{:?}", parse_sum("2", "3"));
    println!("{:?}", parse_sum("2", "three"));
}
$ cargo run -q
enter parse_sum
exit parse_sum
Ok(5)
enter parse_sum
exit parse_sum
Err(ParseIntError { kind: InvalidDigit })
```

- `parse_sum("2", "3")` is `Ok(5)`, and `parse_sum("2", "three")` returns the error from `"three".parse()`, `Err(ParseIntError { kind: InvalidDigit })`, through `?`.
- Both calls print `exit parse_sum`: the `?` left the closure, not `parse_sum`.

A method works too:

```console runnable
$ cat src/main.rs
use attrs_macros::trace;

struct Counter {
    count: u32,
}

impl Counter {
    #[trace]
    fn bump(&mut self) -> u32 {
        self.count += 1;
        self.count
    }
}

fn main() {
    let mut counter = Counter { count: 0 };
    counter.bump();
    println!("{}", counter.bump());
}
$ cargo run -q
enter bump
exit bump
enter bump
exit bump
2
```

- `#[trace]` on `bump` in an `impl` block gets just the method. `ItemFn` parses it, `&mut self` included.
- In the closure, `self` is the method's `self`, and `move` moves the `&mut Counter` into it. `bump` runs twice, printing its lines twice, and the second call returns `2`.

And on something that isn't a function:

```console runnable
$ cat src/main.rs
use attrs_macros::trace;

#[trace]
struct Counter {
    count: u32,
}

fn main() {}
$ cargo build -q
error: expected `fn`
 --> app/src/main.rs:4:1
  |
4 | struct Counter {
  | ^^^^^^

error: could not compile `app` (bin "app") due to 1 previous error
```

`ItemFn` can't parse a struct. `parse_macro_input!` turns syn's error into the compile error, "expected `fn`", at the token where parsing stopped, `struct`. A derive is only ever given a type, because rustc checks; an attribute macro is given whatever it's on, and has to check itself. Parsing the item as the type the macro needs does that.

## Options

`#[trace]` ignores its `attr`. Two options make it take some: `name = "..."` prints another name than the function's, and `ret` prints the value it returns. syn has a parser for options written that way, `key = value` and flags with commas between them. Its documentation: "Make a parser that is usable with parse_macro_input! in a #[proc_macro_attribute] macro."

```console runnable
$ cd ../attrs_macros
$ cat src/lib.rs
use proc_macro::TokenStream;
use quote::quote;
use syn::{ItemFn, LitStr, parse_macro_input, parse_quote};

/// Prints `enter NAME` and `exit NAME` around each call of the function. Options:
/// `name = "..."` prints that instead of the function's name, and `ret` prints the result too.
#[proc_macro_attribute]
pub fn trace(attr: TokenStream, item: TokenStream) -> TokenStream {
    let mut label: Option<LitStr> = None;
    let mut ret = false;
    let options = syn::meta::parser(|meta| {
        if meta.path.is_ident("name") {
            label = Some(meta.value()?.parse()?);
            Ok(())
        } else if meta.path.is_ident("ret") {
            ret = true;
            Ok(())
        } else {
            Err(meta.error("unknown trace option"))
        }
    });
    parse_macro_input!(attr with options);

    let mut function = parse_macro_input!(item as ItemFn);
    let name = match label {
        Some(label) => label.value(),
        None => function.sig.ident.to_string(),
    };
    let exit = if ret {
        quote! { eprintln!("exit {} = {:?}", #name, result); }
    } else {
        quote! { eprintln!("exit {}", #name); }
    };
    let output = &function.sig.output;
    let block = &function.block;
    function.block = parse_quote!({
        eprintln!("enter {}", #name);
        let result = (move || #output #block)();
        #exit
        result
    });
    quote!(#function).into()
}
$ cd ../app
$ cat src/main.rs
use attrs_macros::trace;

#[trace(name = "parse both", ret)]
fn parse_sum(a: &str, b: &str) -> Result<i32, std::num::ParseIntError> {
    Ok(a.parse::<i32>()? + b.parse::<i32>()?)
}

#[trace(ret)]
fn add(a: i32, b: i32) -> i32 {
    a + b
}

fn main() {
    println!("{:?}", parse_sum("2", "three"));
    println!("{}", add(2, 3));
}
$ cargo run -q
enter parse both
exit parse both = Err(ParseIntError { kind: InvalidDigit })
Err(ParseIntError { kind: InvalidDigit })
enter add
exit add = 5
5
```

- `syn::meta::parser(|meta| ...)` makes a parser from a closure, which it calls once per option. `meta` is a `ParseNestedMeta`: `meta.path` is the option's name.
- `meta.path.is_ident("name")` is true for an option called `name`. `meta.value()?` moves past the `=`, and fails if there isn't one; `.parse()?` parses what follows. Its type comes from `label: Option<LitStr>`: a string literal.
- `ret` is a flag, a name with nothing after it, so finding it is enough.
- Any other name is `Err(meta.error("unknown trace option"))`, an error pointing at the option.
- `parse_macro_input!(attr with options)` runs the parser over `attr`, and on an error returns the compile error from the macro, as `parse_macro_input!(... as ...)` did. Once it's done, `label` and `ret` hold what it found.
- `label.value()` is the string inside the literal, without its quotes. Without a `name`, it's the function's name as before.
- `exit` is one `eprintln!` or the other, built with `quote!` before the body and put in it with `#exit`. With `ret`, it prints `result` with `{:?}`.

`#[trace(name = "parse both", ret)]` printed `enter parse both`, and on the way out the value, `exit parse both = Err(...)`. `#[trace(ret)]` on `add` printed `exit add = 5`.

The commas are syn's work. Its documentation: "The syn::meta library will take care of dealing with the commas including trailing commas, and producing sensible error messages on unexpected input." Mistakes in the options, made with `sed -i`, which changes `src/main.rs` in place: `s/OLD/NEW/` replaces `OLD` with `NEW`, and `\[` and `\]` match the brackets themselves, which `sed` would otherwise read as a set of characters:

```console runnable
$ sed -i 's/#\[trace(ret)\]/#[trace(result)]/' src/main.rs
$ cargo build -q
error: unknown trace option
 --> app/src/main.rs:8:9
  |
8 | #[trace(result)]
  |         ^^^^^^

error: could not compile `app` (bin "app") due to 1 previous error
$ sed -i 's/#\[trace(result)\]/#[trace(name = add)]/' src/main.rs
$ cargo build -q
error: expected string literal
 --> app/src/main.rs:8:16
  |
8 | #[trace(name = add)]
  |                ^^^

error: could not compile `app` (bin "app") due to 1 previous error
$ sed -i 's/#\[trace(name = add)\]/#[trace(ret, ret)]/' src/main.rs
$ cargo build -q
$ sed -i 's/#\[trace(ret, ret)\]/#[trace(ret,)]/' src/main.rs
$ cargo build -q
```

- `#[trace(result)]`: `unknown trace option`, the macro's own error, under `result`, where `meta.error` put it.
- `#[trace(name = add)]`: `expected string literal`, under `add`. That's syn's error from parsing a `LitStr`, passed on by the `?`.
- `#[trace(ret, ret)]` builds, printing nothing: the closure saw `ret` twice and set `ret = true` twice. syn doesn't look for an option given twice; a macro that wants that to be an error checks in its closure.
- `#[trace(ret,)]` builds too: the trailing comma is fine, as the documentation says.

## Code the macro can't check

`ret` prints the result with `{:?}`, which needs `Debug`. A function that returns a type without it:

```console runnable
$ cat src/main.rs
use attrs_macros::trace;

struct Total(i32);

#[trace(ret)]
fn total(a: i32, b: i32) -> Total {
    Total(a + b)
}

fn main() {
    println!("{}", total(2, 3).0);
}
$ cargo build -q
error[E0277]: `Total` doesn't implement `Debug`
 --> app/src/main.rs:5:1
  |
5 | #[trace(ret)]
  | ^^^^^^^^^^^^^ `Total` cannot be formatted using `{:?}` because it doesn't implement `Debug`
  |
  = help: the trait `Debug` is not implemented for `Total`
  = note: this error originates in the macro `$crate::format_args_nl` which comes from the expansion of the attribute macro `trace` (in Nightly builds, run with -Z macro-backtrace for more info)
help: consider annotating `Total` with `#[derive(Debug)]`
  |
3 + #[derive(Debug)]
4 | struct Total(i32);
  |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `app` (bin "app") due to 1 previous error
```

- E0277, "`Total` doesn't implement `Debug`", points at `#[trace(ret)]`, not at anything the user wrote in the function. The `eprintln!` came from the macro, with the attribute's span, so the error is reported there.
- The note says where the code came from: "this error originates in the macro `$crate::format_args_nl` which comes from the expansion of the attribute macro `trace`". `format_args_nl` is what `eprintln!` expands to.
- The help, `#[derive(Debug)]` on `Total`, is the fix on the user's side.

The macro couldn't have known: it sees tokens, `Total` is a name to it, and the types are checked after it has run. A macro that writes code with requirements like `Debug` should say so in its documentation, and spans-and-errors shows how to point such an error at the code that causes it.

## Check yourself

```quiz
id: replaced
question: "An attribute macro returns a `TokenStream`. What happens to the item the attribute was on?"
options:
  - text: "It's replaced by what the macro returns, which can be the item itself, a changed one, several items or none"
    correct: true
  - text: "It stays, and what the macro returns is added after it"
    why: "That's a derive. The Reference, for an attribute macro: \"The item to which the attribute is applied is replaced by the zero or more items in the returned TokenStream.\""
  - text: "It stays unless the macro returns an empty stream"
    why: "`show_streams` returned `item` to keep the item. `gone` returned nothing, and `greet` was gone."
explain: "That's why `show_streams` ends with `item`: returning what it got is how an attribute macro leaves the item as it was."
```

```quiz
id: attr-stream
question: "The Book's `#[route(GET, \"/\")]` is on `fn index() {}`. What is the macro's first `TokenStream`, `attr`?"
options:
  - text: "`GET, \"/\"`, without the parentheses"
    correct: true
  - text: "`(GET, \"/\")`, with them"
    why: "\"not including the outer delimiters\": `#[show_streams(bar)]` gave `attr: \"bar\"`."
  - text: "`route(GET, \"/\")`, the whole attribute"
    why: "The name picks the macro and isn't passed to it. `#[show_streams]` alone gave an empty `attr`."
explain: "The function, `fn index() {}`, is the second stream, `item`."
```

```quiz
id: other-attrs
question: "A struct has `#[derive(Debug)]`, then `#[show_streams]`, then `#[allow(dead_code)]`. Which of them are in `show_streams`'s `item`?"
options:
  - text: "Only `#[allow(dead_code)]`, the one below it"
    correct: true
  - text: "Both, since `item` includes the item's other attributes"
    why: "The derive was above, and had been taken off the struct when `show_streams` ran: `item` started with the doc comment and `#[allow(dead_code)]`."
  - text: "Neither: `item` is the struct without attributes"
    why: "`item` held `#[allow(dead_code)]`, and the doc comment as `/// A point.`"
explain: "The derive still worked: the program printed `Point { x: 0 }` with its `Debug`."
```

```quiz
id: gone
question: "`#[gone]` returns `TokenStream::new()`, and is on `fn greet()`, which `main` calls. What does the build say?"
options:
  - text: "E0425, cannot find function `greet`, at the call in `main`"
    correct: true
  - text: "Nothing: an empty stream means the macro did nothing"
    why: "An empty stream is zero items, and they replace `greet`. The function is gone."
  - text: "An error at `#[gone]`, from the macro"
    why: "The macro returned without an error. The trouble only shows where `greet` is used."
explain: "A macro that drops or renames the item breaks code far from the attribute."
```

```quiz
id: statement
question: "`#[show_streams]` is on `let x = 1;` inside `main`. What happens?"
options:
  - text: "E0658, macro attributes on statements are unstable; the macro still ran and printed its two lines"
    correct: true
  - text: "It works: `item` is `let x = 1;`"
    why: "The macro did print `item: \"let x = 1;\"`, but the build failed: on stable, an attribute macro goes on items, not statements."
  - text: "The macro never runs"
    why: "Its `attr: \"\"` and `item: \"let x = 1;\"` lines were in the output, next to the error."
explain: "The Reference lists where attribute macros go: items, items in `extern` blocks, implementations and trait definitions."
```

```quiz
id: full
question: "Why does `attrs_macros` add syn with `--features full`?"
options:
  - text: "`ItemFn`, syn's type for a function, is only in the `full` feature"
    correct: true
  - text: "Attribute macros need `full` and derives don't"
    why: "It's about the syntax parsed, not the kind of macro. An attribute macro that only goes on structs could parse a `DeriveInput` without `full`."
  - text: "`full` gives the syntax tree `Debug`"
    why: "That's `extra-traits`, which stayed off: `- extra-traits`."
explain: "syn's documentation for `ItemFn`: \"Available on crate feature full only.\""
```

```quiz
id: early-return
question: "The first `#[trace]` put the body in `let result = #block;` between the two `eprintln!`s. Why did `first_even` print no `exit` line?"
options:
  - text: "Its `return Some(n)` returned from `first_even`, so the code after the `let` never ran"
    correct: true
  - text: "`eprintln!` output is lost when a function returns an `Option`"
    why: "`exit add` printed, and printing has nothing to do with the type. `cargo expand` showed the `return` inside `let result = { ... };`."
  - text: "The macro wasn't called for `first_even`"
    why: "`enter first_even` printed."
explain: "`return` leaves the function, not the block. `?` does the same on an error."
```

```quiz
id: closure
question: "`#[trace]` now writes `let result = (move || #output #block)();`. What does `#output` add?"
options:
  - text: "The function's return type on the closure, `-> Option<i32>`, so the closure returns what the function did"
    correct: true
  - text: "The value the function returned"
    why: "`function.sig.output` is a `ReturnType`, from the signature. The value is `result`."
  - text: "Nothing needed: it's there to print the type"
    why: "It's tokens in the closure, `(move || -> Option<i32> { ... })()`, as `cargo expand` showed."
explain: "With the body in a closure, `return` and `?` leave the closure, and the `exit` line runs."
```

```quiz
id: name-literal
question: "`#[trace(name = add)]` fails with `expected string literal` under `add`. Where does that error come from?"
options:
  - text: "From syn: `meta.value()?.parse()?` parses a `LitStr`, and `add` isn't one"
    correct: true
  - text: "From the macro's `meta.error(\"unknown trace option\")`"
    why: "`name` is a known option. That error is for an unknown name, as `#[trace(result)]` got."
  - text: "From rustc, which only allows literals in attributes"
    why: "An attribute holds any tokens: `#[show_streams(multiple => tokens)]` was fine."
explain: "The `?` passes syn's error out of the closure, and `parse_macro_input!` makes it the compile error."
```

```quiz
id: duplicates
question: "With `syn::meta::parser`, what do `#[trace(ret, ret)]` and `#[trace(ret,)]` do?"
options:
  - text: "Both build: the closure is called for each `ret`, and a trailing comma is fine"
    correct: true
  - text: "Both fail: syn rejects a repeated option and a trailing comma"
    why: "syn only handles the commas, \"including trailing commas\". A repeated option is the macro's business, and this one doesn't check."
  - text: "The first fails and the second builds"
    why: "Nothing in the closure looks at whether `ret` is already set."
explain: "A macro that wants a repeated option to be an error checks for it in its closure."
```

```quiz
id: no-debug
question: "`#[trace(ret)]` is on a function returning `Total`, which has no `Debug`. Where does E0277 point?"
options:
  - text: "At `#[trace(ret)]`, because the `eprintln!` that needs `Debug` came from the macro with the attribute's span"
    correct: true
  - text: "At `Total` in the function's signature"
    why: "The error is about code the macro wrote. The note says it \"originates in\" `format_args_nl`, from \"the expansion of the attribute macro `trace`\"."
  - text: "Nowhere: the macro checks the type and reports its own error"
    why: "The macro sees tokens. Types are checked after it runs, and it couldn't know `Total` has no `Debug`."
explain: "The help, `#[derive(Debug)]` on `Total`, is the fix on the user's side."
```

```command
id: add-syn-full
question: In the macro crate's folder, add `syn` with its `full` feature on.
accept: [cargo add syn --features full]
pattern: '^cargo add syn (--features[ =]|-F ?)(full|"full"|''full'')$|^cargo add (--features[ =]|-F ?)(full|"full"|''full'') syn$'
placeholder: cargo add …
```

```command
id: expand-one
question: In `app`, show the function `first_even` after every macro has run, and nothing else.
accept: [cargo expand first_even]
pattern: '^cargo expand( -q| --quiet)? first_even$|^cargo expand first_even( -q| --quiet)?$'
placeholder: cargo expand …
```

## Practice

```task
id: ensure
title: A check before the body
goal: |
  `~/lab/ensure` is a proc-macro crate with an attribute macro, `#[ensure(CONDITION)]`, that's meant to check a condition each time a function is called, before its body runs. For now it gives back the function as it got it, and checks nothing.

  Make it check:

  - `#[ensure(n > 0)]` on `fn halve(n: i32) -> i32` makes `halve(0)` panic with the message `ensure failed: n > 0`, before the body runs; `halve(8)` is `4`, as before;
  - the condition is any expression on the function's arguments, and on `self` in a method: `#[ensure(self.items.len() >= 2)]`;
  - two `#[ensure(...)]` on one function check both conditions;
  - `#[ensure]` with no condition is the compile error `ensure needs a condition`.
hints:
  - "`parse_macro_input!(attr as Expr)` parses the condition, and `#condition` in `quote!` or `parse_quote!` writes it back. `stringify!(#condition)` in the generated code makes it a string."
  - "`function.block.stmts.insert(0, parse_quote! { assert!(#condition, \"ensure failed: {}\", stringify!(#condition)); })` puts the check before the body's first statement, so a `return` in the body can't skip it."
  - "`attr.is_empty()` is true for `#[ensure]`. `syn::Error::new(Span::call_site(), \"ensure needs a condition\")`, with `proc_macro2::Span`, reports the error at the attribute."
folder: /home/learner/lab/ensure
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ensure/Cargo.toml ]; then
    macros /home/learner/lab/ensure 'proc-macro2 = "1"
  quote = "1"
  syn = { version = "3", features = ["full"] }'
    cat > /home/learner/lab/ensure/src/lib.rs <<'RS'
  use proc_macro::TokenStream;

  /// `#[ensure(CONDITION)]` checks CONDITION each time the function is called, before its body
  /// runs, and panics with `ensure failed: CONDITION` if it's false.
  #[proc_macro_attribute]
  pub fn ensure(_attr: TokenStream, item: TokenStream) -> TokenStream {
      item
  }
  RS
  fi
checks:
  - name: A false condition panics before the body
    run: |
      sy-test /home/learner/lab/ensure <<'RS'
      use ensure::ensure;

      #[ensure(n > 0)]
      fn halve(n: i32) -> i32 {
          n / 2
      }

      #[ensure(index < items.len())]
      fn take(items: &mut Vec<i32>, index: usize) -> i32 {
          items.remove(index)
      }

      #[test]
      fn holds() {
          assert_eq!(halve(8), 4);
          assert_eq!(take(&mut vec![7, 8], 1), 8);
      }

      #[test]
      #[should_panic(expected = "ensure failed: n > 0")]
      fn fails() {
          halve(0);
      }

      #[test]
      #[should_panic(expected = "ensure failed: index < items.len()")]
      fn before_the_body() {
          take(&mut vec![7, 8], 2);
      }
      RS
    expect: ok
    timeout: 120
  - name: Methods and two conditions
    run: |
      sy-test /home/learner/lab/ensure <<'RS'
      use ensure::ensure;

      struct Stack {
          items: Vec<u32>,
      }

      impl Stack {
          #[ensure(self.items.len() >= 2)]
          fn pop_two(&mut self) -> u32 {
              self.items.pop().unwrap_or(0) + self.items.pop().unwrap_or(0)
          }
      }

      #[ensure(low <= high)]
      #[ensure(high < 100)]
      fn width(low: u32, high: u32) -> u32 {
          if low == high {
              return 0;
          }
          high - low
      }

      #[test]
      fn method() {
          let mut stack = Stack { items: vec![1, 2, 3] };
          assert_eq!(stack.pop_two(), 5);
      }

      #[test]
      #[should_panic(expected = "ensure failed: self.items.len() >= 2")]
      fn method_fails() {
          Stack { items: vec![1] }.pop_two();
      }

      #[test]
      fn both_hold() {
          assert_eq!(width(3, 3), 0);
          assert_eq!(width(2, 5), 3);
      }

      #[test]
      #[should_panic(expected = "ensure failed: low <= high")]
      fn first_fails() {
          width(5, 2);
      }

      #[test]
      #[should_panic(expected = "ensure failed: high < 100")]
      fn second_fails() {
          width(1, 200);
      }
      RS
    expect: ok
    timeout: 120
  - name: No condition is the error, with its message
    run: |
      sy-test /home/learner/lab/ensure <<'RS' | grep -o -m 1 'error: ensure.*'
      use ensure::ensure;

      #[ensure]
      fn always() {}
      RS
    expect: "error: ensure needs a condition"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/ensure
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/ensure
  cat > src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use proc_macro2::Span;
  use quote::quote;
  use syn::{Expr, ItemFn, parse_macro_input, parse_quote};

  /// `#[ensure(CONDITION)]` checks CONDITION each time the function is called, before its body
  /// runs, and panics with `ensure failed: CONDITION` if it's false.
  #[proc_macro_attribute]
  pub fn ensure(attr: TokenStream, item: TokenStream) -> TokenStream {
      if attr.is_empty() {
          let error = syn::Error::new(Span::call_site(), "ensure needs a condition");
          return error.to_compile_error().into();
      }
      let condition = parse_macro_input!(attr as Expr);
      let mut function = parse_macro_input!(item as ItemFn);
      function.block.stmts.insert(
          0,
          parse_quote! {
              assert!(#condition, "ensure failed: {}", stringify!(#condition));
          },
      );
      quote!(#function).into()
  }
  RS
  cargo build
```

```task
id: retry
title: A body run again
goal: |
  `~/lab/retry` has an attribute macro, `#[retry(N)]`, for functions that return a `Result`: it runs the function's body up to N times, and returns the first `Ok`, or the last `Err` when all N attempts fail. It puts the body in a loop as it is, and that works for a body whose last expression is the `Err`, but not for one that leaves early.

  Make it:

  - retry a body that fails with `?` or with `return Err(...)` too: `#[retry(4)]` on a function whose `text.parse()?` fails twice and then works returns the `Ok` from the third attempt;
  - work for any arguments, a `String` among them: `#[retry(3)] fn greet(name: String) -> Result<String, String>`;
  - reject `#[retry(0)]` with the compile error `retry needs at least one attempt`.
hints:
  - "With `let result = #block;`, a `?` or a `return` in the body leaves the whole function, on the first attempt. Put the body in a closure with the function's return type, as `#[trace]` did."
  - "Leave out `move`: the loop makes a new closure each time round, and a `move` closure takes a `String` argument the first time, so the second can't: `use of moved value`."
  - "`syn::Error::new(literal.span(), \"retry needs at least one attempt\")` reports the error under the number."
folder: /home/learner/lab/retry
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/retry/Cargo.toml ]; then
    macros /home/learner/lab/retry 'quote = "1"
  syn = { version = "3", features = ["full"] }'
    cat > /home/learner/lab/retry/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::{ItemFn, LitInt, parse_macro_input, parse_quote};

  /// `#[retry(N)]` on a function that returns a `Result` runs its body up to N times: it returns the
  /// first `Ok`, or the last `Err` when all N attempts fail.
  #[proc_macro_attribute]
  pub fn retry(attr: TokenStream, item: TokenStream) -> TokenStream {
      let literal = parse_macro_input!(attr as LitInt);
      let attempts: u32 = match literal.base10_parse() {
          Ok(attempts) => attempts,
          Err(error) => return error.to_compile_error().into(),
      };
      let mut function = parse_macro_input!(item as ItemFn);
      let block = &function.block;
      function.block = parse_quote!({
          let mut attempt = 0;
          loop {
              attempt += 1;
              let result = #block;
              if result.is_ok() || attempt == #attempts {
                  return result;
              }
          }
      });
      quote!(#function).into()
  }
  RS
  fi
checks:
  - name: An Err is retried until an Ok, or until the last attempt
    run: |
      sy-test /home/learner/lab/retry <<'RS'
      use std::sync::atomic::{AtomicU32, Ordering};

      use retry::retry;

      static FLAKY: AtomicU32 = AtomicU32::new(0);
      static BROKEN: AtomicU32 = AtomicU32::new(0);

      #[retry(5)]
      fn flaky() -> Result<u32, String> {
          let call = FLAKY.fetch_add(1, Ordering::SeqCst) + 1;
          if call < 3 { Err(format!("call {call} failed")) } else { Ok(call) }
      }

      #[retry(2)]
      fn broken() -> Result<(), String> {
          let call = BROKEN.fetch_add(1, Ordering::SeqCst) + 1;
          Err(format!("call {call} failed"))
      }

      #[test]
      fn until_ok() {
          assert_eq!(flaky(), Ok(3));
          assert_eq!(FLAKY.load(Ordering::SeqCst), 3);
      }

      #[test]
      fn gives_up() {
          assert_eq!(broken(), Err("call 2 failed".to_string()));
          assert_eq!(BROKEN.load(Ordering::SeqCst), 2);
      }
      RS
    expect: ok
    timeout: 120
  - name: A ? or a return is retried too, with any arguments
    run: |
      sy-test /home/learner/lab/retry <<'RS'
      use std::sync::atomic::{AtomicU32, Ordering};

      use retry::retry;

      static PARSES: AtomicU32 = AtomicU32::new(0);
      static GREETS: AtomicU32 = AtomicU32::new(0);

      #[retry(4)]
      fn parse_on_third(input: &str) -> Result<i32, std::num::ParseIntError> {
          let call = PARSES.fetch_add(1, Ordering::SeqCst) + 1;
          let text = if call < 3 { "not yet" } else { input };
          let number: i32 = text.parse()?;
          Ok(number)
      }

      #[retry(3)]
      fn greet(name: String) -> Result<String, String> {
          let call = GREETS.fetch_add(1, Ordering::SeqCst) + 1;
          if call < 2 {
              return Err(format!("{name} is not ready"));
          }
          Ok(format!("hello, {name}"))
      }

      #[test]
      fn question_mark() {
          assert_eq!(parse_on_third("42"), Ok(42));
          assert_eq!(PARSES.load(Ordering::SeqCst), 3);
      }

      #[test]
      fn early_return() {
          assert_eq!(greet("Ada".to_string()), Ok("hello, Ada".to_string()));
          assert_eq!(GREETS.load(Ordering::SeqCst), 2);
      }
      RS
    expect: ok
    timeout: 120
  - name: Zero attempts is the error, with its message
    run: |
      sy-test /home/learner/lab/retry <<'RS' | grep -o -m 1 'error: retry.*'
      use retry::retry;

      #[retry(0)]
      fn never() -> Result<(), ()> {
          Ok(())
      }
      RS
    expect: "error: retry needs at least one attempt"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/retry
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/retry
  cat > src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::{ItemFn, LitInt, parse_macro_input, parse_quote};

  /// `#[retry(N)]` on a function that returns a `Result` runs its body up to N times: it returns the
  /// first `Ok`, or the last `Err` when all N attempts fail.
  #[proc_macro_attribute]
  pub fn retry(attr: TokenStream, item: TokenStream) -> TokenStream {
      let literal = parse_macro_input!(attr as LitInt);
      let attempts: u32 = match literal.base10_parse() {
          Ok(attempts) => attempts,
          Err(error) => return error.to_compile_error().into(),
      };
      if attempts == 0 {
          let error = syn::Error::new(literal.span(), "retry needs at least one attempt");
          return error.to_compile_error().into();
      }
      let mut function = parse_macro_input!(item as ItemFn);
      let output = &function.sig.output;
      let block = &function.block;
      function.block = parse_quote!({
          let mut attempt = 0;
          loop {
              attempt += 1;
              let result = (|| #output #block)();
              if result.is_ok() || attempt == #attempts {
                  return result;
              }
          }
      });
      quote!(#function).into()
  }
  RS
  cargo build
```

```task
id: clamp
title: Options with expressions
goal: |
  `~/lab/clamp` has an attribute macro, `#[clamp(...)]`, for functions that return a number: `#[clamp(max = 100)]` makes a result above 100 come back as 100. It reads its options with `syn::meta::parser`, and only knows `max`.

  Make it:

  - take `min` too: `#[clamp(min = 0, max = 100)]` makes a result below 0 come back as 0; either option can be left out, they can come in either order, and each takes any expression, `-1.0` or a constant's name;
  - clamp a result that the body returns early, with `return`, as well as its last expression;
  - reject `#[clamp]` with no option with the compile error `clamp needs min or max`, and keep the error `unknown clamp option` for any other name.
hints:
  - "Add a `min` branch to the parser's closure, as `max` has, and a `let result = if result < #min { #min } else { result };` before the `max` one."
  - "An early `return` leaves the function before the code after `let result = #block;` runs. A closure, as in `#[trace]`, keeps the result for that code."
  - "With no option, the parser's closure is never called, and both options are still `None` after `parse_macro_input!`. `syn::Error::new(Span::call_site(), ...)`, with `proc_macro2::Span`, reports the error at the attribute."
folder: /home/learner/lab/clamp
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/clamp/Cargo.toml ]; then
    macros /home/learner/lab/clamp 'proc-macro2 = "1"
  quote = "1"
  syn = { version = "3", features = ["full"] }'
    cat > /home/learner/lab/clamp/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::{Expr, ItemFn, parse_macro_input, parse_quote};

  /// `#[clamp(min = LOW, max = HIGH)]` on a function that returns a number keeps its result between
  /// LOW and HIGH: a result below LOW comes back as LOW, and one above HIGH as HIGH. Either option
  /// can be left out, but not both.
  #[proc_macro_attribute]
  pub fn clamp(attr: TokenStream, item: TokenStream) -> TokenStream {
      let mut max: Option<Expr> = None;
      let options = syn::meta::parser(|meta| {
          if meta.path.is_ident("max") {
              max = Some(meta.value()?.parse()?);
              Ok(())
          } else {
              Err(meta.error("unknown clamp option"))
          }
      });
      parse_macro_input!(attr with options);

      let mut function = parse_macro_input!(item as ItemFn);
      let high = max.map(|max| quote! { let result = if result > #max { #max } else { result }; });
      let block = &function.block;
      function.block = parse_quote!({
          let result = #block;
          #high
          result
      });
      quote!(#function).into()
  }
  RS
  fi
checks:
  - name: Results are kept between min and max
    run: |
      sy-test /home/learner/lab/clamp <<'RS'
      use clamp::clamp;

      const LIMIT: f64 = 1.5;

      #[clamp(min = 0, max = 100)]
      fn percent(part: i32, whole: i32) -> i32 {
          part * 100 / whole
      }

      #[clamp(max = LIMIT, min = -1.0)]
      fn double(x: f64) -> f64 {
          x * 2.0
      }

      #[clamp(min = 10)]
      fn at_least_ten(x: u32) -> u32 {
          x
      }

      #[test]
      fn both() {
          assert_eq!(percent(1, 2), 50);
          assert_eq!(percent(3, 2), 100);
          assert_eq!(percent(-1, 2), 0);
      }

      #[test]
      fn any_order() {
          assert_eq!(double(0.25), 0.5);
          assert_eq!(double(5.0), 1.5);
          assert_eq!(double(-3.0), -1.0);
      }

      #[test]
      fn min_only() {
          assert_eq!(at_least_ten(3), 10);
          assert_eq!(at_least_ten(30), 30);
      }
      RS
    expect: ok
    timeout: 120
  - name: An early return is clamped too
    run: |
      sy-test /home/learner/lab/clamp <<'RS'
      use clamp::clamp;

      #[clamp(min = 0, max = 10)]
      fn steps(n: i32) -> i32 {
          if n > 100 {
              return n;
          }
          n / 10
      }

      #[clamp(max = 5)]
      fn first_big(numbers: &[u32]) -> u32 {
          for &n in numbers {
              if n > 3 {
                  return n;
              }
          }
          0
      }

      #[test]
      fn early_return() {
          assert_eq!(steps(500), 10);
          assert_eq!(steps(50), 5);
          assert_eq!(steps(-30), 0);
          assert_eq!(first_big(&[1, 9, 2]), 5);
      }
      RS
    expect: ok
    timeout: 120
  - name: An unknown option is still an error
    run: |
      sy-test /home/learner/lab/clamp <<'RS' | grep -o -m 1 'error: unknown.*'
      use clamp::clamp;

      #[clamp(minimum = 0)]
      fn limited() -> i32 {
          1
      }
      RS
    expect: "error: unknown clamp option"
    timeout: 120
  - name: No option is the error, with its message
    run: |
      sy-test /home/learner/lab/clamp <<'RS' | grep -o -m 1 'error: clamp.*'
      use clamp::clamp;

      #[clamp]
      fn limited() -> i32 {
          1
      }
      RS
    expect: "error: clamp needs min or max"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/clamp
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/clamp
  cat > src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use proc_macro2::Span;
  use quote::quote;
  use syn::{Expr, ItemFn, parse_macro_input, parse_quote};

  /// `#[clamp(min = LOW, max = HIGH)]` on a function that returns a number keeps its result between
  /// LOW and HIGH: a result below LOW comes back as LOW, and one above HIGH as HIGH. Either option
  /// can be left out, but not both.
  #[proc_macro_attribute]
  pub fn clamp(attr: TokenStream, item: TokenStream) -> TokenStream {
      let mut min: Option<Expr> = None;
      let mut max: Option<Expr> = None;
      let options = syn::meta::parser(|meta| {
          if meta.path.is_ident("min") {
              min = Some(meta.value()?.parse()?);
              Ok(())
          } else if meta.path.is_ident("max") {
              max = Some(meta.value()?.parse()?);
              Ok(())
          } else {
              Err(meta.error("unknown clamp option"))
          }
      });
      parse_macro_input!(attr with options);
      if min.is_none() && max.is_none() {
          let error = syn::Error::new(Span::call_site(), "clamp needs min or max");
          return error.to_compile_error().into();
      }

      let mut function = parse_macro_input!(item as ItemFn);
      let low = min.map(|min| quote! { let result = if result < #min { #min } else { result }; });
      let high = max.map(|max| quote! { let result = if result > #max { #max } else { result }; });
      let output = &function.sig.output;
      let block = &function.block;
      function.block = parse_quote!({
          let result = (move || #output #block)();
          #low
          #high
          result
      });
      quote!(#function).into()
  }
  RS
  cargo build
```
