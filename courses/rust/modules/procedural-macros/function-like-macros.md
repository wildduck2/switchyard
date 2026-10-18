---
id: function-like-macros
title: "Function-like macros"
summary: "A function-like procedural macro is called like `vec!`, and gets the tokens between its delimiters. That lets it take syntax of its own, and syn is how a macro parses it: a type for each part of the syntax, with an impl of syn's `Parse` trait that reads it from a `ParseStream`. This lesson writes `hashmap!(\"one\" => 1, ...)` with `Token![=>]` and `Punctuated`, watches the stream move as it parses, and gets syn's error messages for free. Then it checks the input as no `macro_rules!` macro can, rejecting a key given twice. Last, it builds `machine!`, a small language for state machines, with a block in braces, a keyword of its own, `start`, a choice between two kinds of line with `lookahead1`, and its own checks."
minutes: 50
objectives:
  - "Write a function-like macro with `#[proc_macro]` whose output fits where it's called: an expression, or items"
  - "Implement syn's `Parse` for a type of your own, reading tokens from a `ParseStream` with `parse`, `Token![...]` and `is_empty`"
  - "Parse a list with `Punctuated::parse_terminated`, and a block with `braced!`"
  - "Define a keyword of your own with `custom_keyword!`, and choose between kinds of input with `lookahead1` and `peek`"
  - "Check the input while parsing it, and report a problem with `syn::Error` at the tokens that caused it"
sources:
  - title: "The Rust Reference, Procedural Macros"
    url: https://doc.rust-lang.org/reference/procedural-macros.html
  - title: "The Rust Programming Language, Macros"
    url: https://doc.rust-lang.org/book/ch20-05-macros.html
  - title: "syn, Module parse"
    url: https://docs.rs/syn/latest/syn/parse/index.html
  - title: "syn, Struct ParseBuffer"
    url: https://docs.rs/syn/latest/syn/parse/struct.ParseBuffer.html
  - title: "syn, Struct Lookahead1"
    url: https://docs.rs/syn/latest/syn/parse/struct.Lookahead1.html
  - title: "syn, Struct Punctuated"
    url: https://docs.rs/syn/latest/syn/punctuated/struct.Punctuated.html
  - title: "syn, Macro Token"
    url: https://docs.rs/syn/latest/syn/macro.Token.html
  - title: "syn, Macro braced"
    url: https://docs.rs/syn/latest/syn/macro.braced.html
  - title: "syn, Macro parenthesized"
    url: https://docs.rs/syn/latest/syn/macro.parenthesized.html
  - title: "syn, Macro custom_keyword"
    url: https://docs.rs/syn/latest/syn/macro.custom_keyword.html
resources:
  - title: "syn's lazy-static example"
    url: https://github.com/dtolnay/syn/tree/master/examples/lazy-static
    kind: guide
    note: "A function-like macro with a `Parse` impl for `static ref NAME: TYPE = EXPR;`, which also reports an error and a warning on input it dislikes, through an API that needs nightly."
  - title: "The Little Book of Rust Macros"
    url: https://lukaswirth.dev/tlborm/
    kind: book
    note: "The `macro_rules!` side, for comparing what a declarative macro can parse with what a `Parse` impl can."
---

## Syntax of your own

A function-like procedural macro is called the way a `macro_rules!` macro is, `name!(...)`, and proc-macro-crates already wrote some with `#[proc_macro]`. The Reference: "A function-like macro invocation of a function-like procedural macro will pass what is inside the delimiters of the macro invocation as the input TokenStream argument and replace the entire macro invocation with the output TokenStream of the function."

What's inside the delimiters can be any tokens, so the macro can take syntax that isn't Rust. The Book's example is `sql!(SELECT * FROM posts WHERE id=1)`: "This macro would parse the SQL statement inside it and check that it’s syntactically correct, which is much more complex processing than a macro_rules! macro can do."

Parsing tokens by hand, one `TokenTree` at a time, is what proc-macro-crates did, and it gets long fast. syn has a framework for it: a type for each piece of the syntax, and an impl of syn's `Parse` trait that reads one from the tokens. This lesson writes two macros that way.

## A workspace for the lesson

`~/lab/fnlike` holds a proc-macro crate and a program, as in attribute-macros:

```console runnable
$ mkdir ~/lab/fnlike
$ cd ~/lab/fnlike
$ cat Cargo.toml
[workspace]
resolver = "3"
members = []
$ cargo new -q --lib fnlike_macros
$ cargo new -q app
$ cd fnlike_macros
$ cargo add -q syn --features full
$ cargo add -q quote proc-macro2
$ cat Cargo.toml
[package]
name = "fnlike_macros"
version = "0.1.0"
edition = "2024"

[dependencies]
proc-macro2 = "1.0.107"
quote = "1.0.47"
syn = { version = "3.0.9", features = ["full"] }

[lib]
proc-macro = true
$ cd ../app
$ cargo add -q fnlike_macros --path ../fnlike_macros
```

- `cargo add -q syn --features full`: syn with `full`, for `Expr`, an expression, which the first macro parses.
- `cargo add -q quote proc-macro2` adds two crates in one command. `proc-macro2` is the crate behind syn's and quote's `TokenStream`, the one that works outside a macro; the second macro has a function that returns it.
- `cargo add` keeps `[dependencies]` sorted by name, so `proc-macro2` comes first.

## hashmap!: a first Parse impl

`hashmap!("one" => 1, "two" => 2)` makes a `HashMap` from `KEY => VALUE` pairs with commas between them. Each pair is a type with a `Parse` impl, and the list is syn's `Punctuated`:

```console runnable
$ cd ../fnlike_macros
$ cat src/lib.rs
use proc_macro::TokenStream;
use quote::quote;
use syn::parse::{Parse, ParseStream};
use syn::punctuated::Punctuated;
use syn::{Expr, Token, parse_macro_input};

/// One `KEY => VALUE` of a `hashmap!`.
struct Entry {
    key: Expr,
    value: Expr,
}

impl Parse for Entry {
    fn parse(input: ParseStream) -> syn::Result<Self> {
        let key = input.parse()?;
        input.parse::<Token![=>]>()?;
        let value = input.parse()?;
        Ok(Entry { key, value })
    }
}

/// `hashmap!(KEY => VALUE, ...)` makes a `HashMap` with those entries.
#[proc_macro]
pub fn hashmap(input: TokenStream) -> TokenStream {
    let parser = Punctuated::<Entry, Token![,]>::parse_terminated;
    let entries = parse_macro_input!(input with parser);
    let keys = entries.iter().map(|entry| &entry.key);
    let values = entries.iter().map(|entry| &entry.value);
    quote! {
        {
            let mut map = ::std::collections::HashMap::new();
            #(map.insert(#keys, #values);)*
            map
        }
    }
    .into()
}
$ cd ../app
$ cat src/main.rs
use fnlike_macros::hashmap;

fn main() {
    let numbers = hashmap!(
        "one" => 1,
        "two" => 2,
        "three" => 1 + 2,
    );
    let mut keys: Vec<_> = numbers.keys().collect();
    keys.sort();
    println!("{keys:?}");
    println!("{}", numbers["three"]);
}
$ cargo run -q
["one", "three", "two"]
3
```

- `struct Entry` holds one pair: two `Expr`s, since a key and a value can be any expression.
- `impl Parse for Entry` is how syn reads an `Entry`. `parse` takes a `ParseStream`, and syn's documentation says what that is: "Input to a Syn parser function." It's a cursor over the tokens: each call that parses something takes it off the front and moves past it.
- `let key = input.parse()?;` parses one node of the type `key` needs, here an `Expr` (from `Entry { key, value }`). `?` passes on syn's error if the tokens aren't one.
- `input.parse::<Token![=>]>()?` parses the `=>`, and throws it away. `Token![=>]` is syn's type for that token; its documentation: "A type-macro that expands to the name of the Rust type representation of a given token." There's one for each Rust keyword and punctuation: `Token![,]`, `Token![;]`, `Token![struct]`.
- `Punctuated::<Entry, Token![,]>::parse_terminated` is a parser for the whole list. Its documentation: "Parses zero or more occurrences of T separated by punctuation of type P, with optional trailing punctuation." `parse_macro_input!(input with parser)` runs it, as `syn::meta::parser` ran in attribute-macros.
- `#(map.insert(#keys, #values);)*` writes one `insert` per entry, taking a key and a value from the two iterators each time.

The macro is called where an expression goes, `let numbers = hashmap!(...)`, so its output must be one expression. The braces around it make a block, whose value is its last line, `map`. The Reference lists where a function-like macro can be called: "Function-like procedural macros may be invoked in any macro invocation position", which is statements, expressions, patterns, types, and places where items go. Its output has to be the right thing for the place.

`["one", "three", "two"]` is the keys, sorted, because a `HashMap` keeps them in no particular order, and `3` is the value for `"three"`. `cargo expand` shows what the macro wrote:

```console runnable
$ cargo expand -q main

fn main() {
    let numbers = {
        let mut map = ::std::collections::HashMap::new();
        map.insert("one", 1);
        map.insert("two", 2);
        map.insert("three", 1 + 2);
        map
    };
    let mut keys: Vec<_> = numbers.keys().collect();
    keys.sort();
    {
        ::std::io::_print(format_args!("{0:?}\n", keys));
    };
    {
        ::std::io::_print(format_args!("{0}\n", numbers["three"]));
    };
}
```

`"three" => 1 + 2` became `map.insert("three", 1 + 2)`. The macro doesn't work out `1 + 2`: it moves the expression's tokens into its output, and the compiler does the rest.

## Watching the stream

A `ParseStream` prints the tokens it has left. Add an `eprintln!` at the start of `Entry::parse`; `sed -n '13,21p'` shows the changed function:

```console runnable
$ cd ../fnlike_macros
$ sed -n '13,21p' src/lib.rs
impl Parse for Entry {
    fn parse(input: ParseStream) -> syn::Result<Self> {
        eprintln!("Entry from: {input}");
        let key = input.parse()?;
        input.parse::<Token![=>]>()?;
        let value = input.parse()?;
        Ok(Entry { key, value })
    }
}
$ cd ../app
$ cargo run -q
Entry from: "one" => 1, "two" => 2, "three" => 1 + 2,
Entry from: "two" => 2, "three" => 1 + 2,
Entry from: "three" => 1 + 2,
["one", "three", "two"]
3
```

- `Entry::parse` ran three times, and each time the stream started at a new entry: the one before it, and its comma, were already parsed.
- The last entry still has the trailing comma after it. `parse_terminated` takes the comma, sees the end of the stream, and stops. Its documentation: "Parsing continues until the end of this parse stream. The entire content of this parse stream must consist of T and P."
- These lines come out while `app` compiles, before the program's own output.

## Errors for free

syn's documentation for parsing: "If the caller provides syntactically invalid input to the procedural macro, they will receive a helpful compiler error message pointing out the exact token that triggered the failure to parse." The `eprintln!` is still in, and shows how far parsing got. A missing `=>` first:

```console runnable
$ cat src/main.rs
use fnlike_macros::hashmap;

fn main() {
    let numbers = hashmap!("one" => 1, "two" 2);
    println!("{}", numbers.len());
}
$ cargo build -q
Entry from: "one" => 1, "two" 2
Entry from: "two" 2
error: expected `=>`
 --> app/src/main.rs:4:46
  |
4 |     let numbers = hashmap!("one" => 1, "two" 2);
  |                                              ^

error: could not compile `app` (bin "app") due to 1 previous error
$ sed -i 's/"one" => 1, "two" 2/"one" => 1; "two" => 2/' src/main.rs
$ sed -n '4p' src/main.rs
    let numbers = hashmap!("one" => 1; "two" => 2);
$ cargo build -q
Entry from: "one" => 1; "two" => 2
error: expected `,`
 --> app/src/main.rs:4:38
  |
4 |     let numbers = hashmap!("one" => 1; "two" => 2);
  |                                      ^

error: could not compile `app` (bin "app") due to 1 previous error
```

- `"two" 2`: `Entry::parse` started on `"two" 2`, parsed `"two"` as the key, and `input.parse::<Token![=>]>()` found `2`. The error is syn's, "expected `=>`", and it points at the `2`.
- `sed -i` changed line 4 of `main.rs` to put a `;` where the comma was, and `sed -n '4p'` prints that line.
- `"one" => 1; "two" => 2`: the first entry parsed, and `parse_terminated` wanted a `,` or the end, and found `;`: "expected `,`", at the `;`. There's one `Entry from:` line, since the second entry was never started.

Nothing in the macro mentions either error. The `?` after each parse passed syn's error up, and `parse_macro_input!` turned it into the compile error.

## Checking the input

A `macro_rules!` macro matches its input against patterns; it can't compare one part of the input with another. A procedural macro is Rust code, and can. `hashmap!` with string-literal keys can reject a key given twice, before the program ever runs. The `eprintln!` goes away with the new `lib.rs`:

```console runnable
$ cd ../fnlike_macros
$ cat src/lib.rs
use std::collections::HashSet;

use proc_macro::TokenStream;
use quote::quote;
use syn::parse::{Parse, ParseStream};
use syn::punctuated::Punctuated;
use syn::{Expr, LitStr, Token, parse_macro_input};

/// One `"KEY" => VALUE` of a `hashmap!`.
struct Entry {
    key: LitStr,
    value: Expr,
}

impl Parse for Entry {
    fn parse(input: ParseStream) -> syn::Result<Self> {
        let key = input.parse()?;
        input.parse::<Token![=>]>()?;
        let value = input.parse()?;
        Ok(Entry { key, value })
    }
}

/// `hashmap!("KEY" => VALUE, ...)` makes a `HashMap` with those entries. Its keys are string
/// literals, and no two can be the same.
#[proc_macro]
pub fn hashmap(input: TokenStream) -> TokenStream {
    let parser = Punctuated::<Entry, Token![,]>::parse_terminated;
    let entries = parse_macro_input!(input with parser);
    let mut seen = HashSet::new();
    for entry in &entries {
        if !seen.insert(entry.key.value()) {
            let message = format!("duplicate key {:?}", entry.key.value());
            return syn::Error::new(entry.key.span(), message).to_compile_error().into();
        }
    }
    let keys = entries.iter().map(|entry| &entry.key);
    let values = entries.iter().map(|entry| &entry.value);
    quote! {
        {
            let mut map = ::std::collections::HashMap::new();
            #(map.insert(#keys, #values);)*
            map
        }
    }
    .into()
}
$ cd ../app
$ cat src/main.rs
use fnlike_macros::hashmap;

fn main() {
    let numbers = hashmap!(
        "one" => 1,
        "two" => 2,
        "one" => 3,
    );
    println!("{}", numbers.len());
}
$ cargo build -q
error: duplicate key "one"
 --> app/src/main.rs:7:9
  |
7 |         "one" => 3,
  |         ^^^^^

error: could not compile `app` (bin "app") due to 1 previous error
$ sed -i 's/"one" => 3/"three" => 3/' src/main.rs
$ cargo run -q
3
$ sed -i 's/"two" => 2/2 => "two"/' src/main.rs
$ cargo build -q
error: expected string literal
 --> app/src/main.rs:6:9
  |
6 |         2 => "two",
  |         ^

error: could not compile `app` (bin "app") due to 1 previous error
```

- `key: LitStr`: a key is now a string literal, and `input.parse()?` parses one, since that's the field's type.
- `seen` is a `HashSet` of the keys' values. `seen.insert(...)` returns `false` when the value was already there: that key is a duplicate.
- `syn::Error::new(entry.key.span(), message)` makes an error at that key, and `to_compile_error()` turns it into the tokens of a `compile_error!`, as in derive-macros.
- `{:?}` formats the `String` with quotes around it, so the message reads `duplicate key "one"`.

The error points at the second `"one"`, the one that's a duplicate. With the key changed to `"three"`, the program runs and prints the map's length, `3`.

The key's type checks the rest: `2 => "two"` is `expected string literal` at the `2`, from `LitStr`'s `Parse` impl.

## machine!: a small language

`hashmap!`'s syntax is close to Rust's. A macro can take syntax that isn't, like this description of a door:

```rust
machine! {
    Door {
        start Closed;
        Closed + open => Open;
        Open + close => Closed;
    }
}
```

- `Door` is the name of the state machine, and the lines in braces describe it.
- `start Closed;` says which state the machine starts in.
- `Closed + open => Open;` is a transition: the event `open` takes a `Door` that's `Closed` to `Open`.

From that, the macro writes an enum `Door` with a variant per state, `Door::start()`, and a method per event that returns the next state, or `None` when the event doesn't apply. The parsing and code generation go in a module of their own, `src/machine.rs`; the proc-macro function has to be in the crate's root, and the rest doesn't:

```console runnable
$ cd ../fnlike_macros
$ cat src/machine.rs
use proc_macro2::TokenStream;
use quote::quote;
use syn::parse::{Parse, ParseStream};
use syn::{Ident, Token, braced};

mod kw {
    syn::custom_keyword!(start);
}

/// `FROM + EVENT => TO;`: EVENT takes the machine from state FROM to state TO.
struct Transition {
    from: Ident,
    event: Ident,
    to: Ident,
}

/// A line inside the braces: `start STATE;` or a transition.
enum Line {
    Start(Ident),
    Transition(Transition),
}

impl Parse for Line {
    fn parse(input: ParseStream) -> syn::Result<Self> {
        let lookahead = input.lookahead1();
        let line = if lookahead.peek(kw::start) {
            input.parse::<kw::start>()?;
            Line::Start(input.parse()?)
        } else if lookahead.peek(Ident) {
            let from = input.parse()?;
            input.parse::<Token![+]>()?;
            let event = input.parse()?;
            input.parse::<Token![=>]>()?;
            let to = input.parse()?;
            Line::Transition(Transition { from, event, to })
        } else {
            return Err(lookahead.error());
        };
        input.parse::<Token![;]>()?;
        Ok(line)
    }
}

/// `NAME { LINE... }`
pub struct Machine {
    name: Ident,
    start: Ident,
    transitions: Vec<Transition>,
}

impl Parse for Machine {
    fn parse(input: ParseStream) -> syn::Result<Self> {
        let name: Ident = input.parse()?;
        let content;
        braced!(content in input);
        let mut start = None;
        let mut transitions = Vec::new();
        while !content.is_empty() {
            match content.parse()? {
                Line::Start(state) => start = Some(state),
                Line::Transition(transition) => transitions.push(transition),
            }
        }
        let Some(start) = start else {
            return Err(syn::Error::new(name.span(), "machine needs a start state"));
        };
        Ok(Machine {
            name,
            start,
            transitions,
        })
    }
}

/// The enum of the states, its `start()`, and a method per event.
pub fn expand(machine: &Machine) -> TokenStream {
    let name = &machine.name;
    let start = &machine.start;
    let mut states = vec![start];
    let mut events = Vec::new();
    for transition in &machine.transitions {
        for state in [&transition.from, &transition.to] {
            if !states.contains(&state) {
                states.push(state);
            }
        }
        if !events.contains(&&transition.event) {
            events.push(&transition.event);
        }
    }
    let methods = events.iter().map(|event| {
        let transitions = machine.transitions.iter().filter(|t| &t.event == *event);
        let from = transitions.clone().map(|t| &t.from);
        let to = transitions.map(|t| &t.to);
        quote! {
            #[allow(unreachable_patterns)]
            pub fn #event(self) -> ::std::option::Option<Self> {
                match self {
                    #(#name::#from => ::std::option::Option::Some(#name::#to),)*
                    _ => ::std::option::Option::None,
                }
            }
        }
    });
    quote! {
        #[derive(Debug, Clone, Copy, PartialEq, Eq)]
        pub enum #name {
            #(#states),*
        }

        impl #name {
            pub fn start() -> Self {
                #name::#start
            }

            #(#methods)*
        }
    }
}
$ sed -n '1,3p' src/lib.rs
mod machine;

use std::collections::HashSet;
$ tail -n 8 src/lib.rs

/// `machine!(NAME { start STATE; FROM + EVENT => TO; ... })` makes an enum NAME of the states, with
/// `NAME::start()`, and a method per event that returns the state the event leads to, if any.
#[proc_macro]
pub fn machine(input: TokenStream) -> TokenStream {
    let machine = parse_macro_input!(input as machine::Machine);
    machine::expand(&machine).into()
}
```

Its pieces, from the top:

- `mod kw { syn::custom_keyword!(start); }` makes a type, `kw::start`, for the word `start`. `start` isn't a Rust keyword, so there's no `Token![start]`. syn's documentation: "Define a type that supports parsing and printing a given identifier as if it were a keyword." The `kw` module is its suggestion: "As a convention, it is recommended that this macro be invoked within a module called kw or keyword and that the resulting parser be invoked with a kw:: or keyword:: prefix."
- `Transition` holds one `FROM + EVENT => TO`, three `Ident`s.
- `Line` is one line inside the braces, either kind.

`Line::parse` has to choose which kind of line comes next before parsing it. `input.lookahead1()` is syn's tool for that. Its documentation: "Support for checking the next token in a stream to decide how to parse."

- `lookahead.peek(kw::start)` is true if the next token is `start`. Peeking looks without taking: the stream doesn't move.
- `lookahead.peek(Ident)` is true for an identifier. `start` is an identifier too, since it isn't a Rust keyword, so it's checked first.
- If neither matched, `lookahead.error()` is the error. Lookahead1 remembers what it was asked about, and the documentation says why that matters: "An important advantage over ParseStream::peek is that here we automatically construct an appropriate error message based on the token alternatives that get peeked. If you are producing your own error message, go ahead and use ParseStream::peek instead."
- In each branch, the tokens are parsed in order: `kw::start` then the state, or the three names with `Token![+]` and `Token![=>]` between them. Both kinds end with `Token![;]`.

`Machine::parse` reads the name, then the braces:

- `braced!(content in input)` parses a pair of braces from `input`, and makes `content` a stream of what's inside them. Its documentation: "Parse a set of curly braces and expose their content to subsequent parsers." `let content;` declares the variable first, for the macro to fill in. `parenthesized!` and `bracketed!` do the same for `( )` and `[ ]`.
- `while !content.is_empty()` parses lines until the braces' content runs out. `is_empty` "Returns whether there are no more tokens remaining to be parsed from this stream."
- `content.parse()?` parses a `Line`, the type the `match` arms name.
- Without a `start` line, the error points at the machine's name.

`expand` writes the code, and returns `proc_macro2::TokenStream`, quote's type, since it isn't the proc-macro function itself:

- `states` is every state, in the order it first appears: the start state, then each transition's `from` and `to` if they aren't there yet. `Ident`s compare by name.
- `events` is every event, once, in order.
- Each event becomes a method with the event's name, `pub fn #event(self)`, whose `match` has one arm per transition on that event. `#name` isn't an iterator, and quote writes it in each copy of the repetition.
- `_ => None` covers the states the event doesn't apply to. When the event applies to every state, rustc would warn that `_` can't be reached, and `#[allow(unreachable_patterns)]` stops that.
- The enum derives `Clone` and `Copy`, so the methods can take `self` by value.

`lib.rs` gets `mod machine;` at the top, and the macro at the end, which parses a `machine::Machine` and calls `machine::expand`. `tail -n 8` prints the file's last 8 lines:

```console runnable
$ cd ../app
$ cat src/main.rs
use fnlike_macros::machine;

machine! {
    Door {
        start Closed;
        Closed + open => Open;
        Open + close => Closed;
        Closed + lock => Locked;
        Locked + unlock => Closed;
    }
}

fn main() {
    let door = Door::start();
    println!("{door:?}");
    let door = door.open().unwrap();
    println!("{door:?}");
    println!("{:?}", door.lock());
    println!("{:?}", door.close().and_then(Door::lock));
}
$ cargo run -q
Closed
Open
None
Some(Locked)
```

- `machine! { ... }` is in the place of an item, outside any function, and writes items: the enum and its `impl`. Called with braces, it needs no `;` after it.
- `Door::start()` is `Closed`. `open()` takes it to `Open`, and `unwrap()` takes the state out of the `Some`.
- `door.lock()` is `None`: there's no `Open + lock` transition.
- `door.close().and_then(Door::lock)` closes the door, then locks it: `Some(Locked)`.

`cargo expand` with the item's name shows the enum:

```console runnable
$ cargo expand -q Door

pub enum Door {
    Closed,
    Open,
    Locked,
}
$ cargo expand -q | sed -n '/^impl Door {/,/^}/p'

impl Door {
    pub fn start() -> Self {
        Door::Closed
    }
    #[allow(unreachable_patterns)]
    pub fn open(self) -> ::std::option::Option<Self> {
        match self {
            Door::Closed => ::std::option::Option::Some(Door::Open),
            _ => ::std::option::Option::None,
        }
    }
    #[allow(unreachable_patterns)]
    pub fn close(self) -> ::std::option::Option<Self> {
        match self {
            Door::Open => ::std::option::Option::Some(Door::Closed),
            _ => ::std::option::Option::None,
        }
    }
    #[allow(unreachable_patterns)]
    pub fn lock(self) -> ::std::option::Option<Self> {
        match self {
            Door::Closed => ::std::option::Option::Some(Door::Locked),
            _ => ::std::option::Option::None,
        }
    }
    #[allow(unreachable_patterns)]
    pub fn unlock(self) -> ::std::option::Option<Self> {
        match self {
            Door::Locked => ::std::option::Option::Some(Door::Closed),
            _ => ::std::option::Option::None,
        }
    }
}
```

- `cargo expand -q Door` shows the enum without its `#[derive(...)]`: the derives have run, and their impls are separate items, which this leaves out with the `impl Door` block.
- `cargo expand -q | sed -n '/^impl Door {/,/^}/p'` expands all of `main.rs` and prints the lines from `impl Door {` to the next line that's just `}`: the methods the macro wrote, one per event.

## The language's errors

Three mistakes in `main.rs`, made with `sed -i`. A transition without its first state, a missing `;`, and no `start` line (`sed` with two `-e` commands: the first puts the `;` back, and `/start Closed;/d` deletes the line that matches):

```console runnable
$ sed -i 's/        Closed + lock => Locked;/        + lock => Locked;/' src/main.rs
$ cargo build -q
error: expected `start` or identifier
 --> app/src/main.rs:8:9
  |
8 |         + lock => Locked;
  |         ^

error: could not compile `app` (bin "app") due to 1 previous error
$ sed -i 's/        + lock => Locked;/        Closed + lock => Locked/' src/main.rs
$ cargo build -q
error: expected `;`
 --> app/src/main.rs:9:9
  |
9 |         Locked + unlock => Closed;
  |         ^^^^^^

error: could not compile `app` (bin "app") due to 1 previous error
$ sed -i -e 's/        Closed + lock => Locked$/        Closed + lock => Locked;/' -e '/start Closed;/d' src/main.rs
$ cargo build -q
error: machine needs a start state
 --> app/src/main.rs:4:5
  |
4 |     Door {
  |     ^^^^

error: could not compile `app` (bin "app") due to 1 previous error
```

- `+ lock => Locked;`: "expected `start` or identifier". `lookahead1` built the message from the two things `Line::parse` peeked for.
- `Closed + lock => Locked` without its `;`: `Token![;]` found `Locked`, the next line's first token.
- No `start`: the macro's own error, `machine needs a start state`, at `Door`.

## Checks syn can't make

The syntax can be right and the machine still be wrong: two `start` lines, or `Closed + open` going to two places. Only the macro knows those rules. Add the checks to the `match` in `Machine::parse`; `sed -n '60,82p'` shows the new loop:

```console runnable
$ cd ../fnlike_macros
$ sed -n '60,82p' src/machine.rs
                Line::Start(state) => {
                    if start.is_some() {
                        let message = "a machine has one start state";
                        return Err(syn::Error::new(state.span(), message));
                    }
                    start = Some(state);
                }
                Line::Transition(transition) => {
                    let taken = transitions.iter().any(|t: &Transition| {
                        t.from == transition.from && t.event == transition.event
                    });
                    if taken {
                        let message = format!(
                            "`{}` already has a transition on `{}`",
                            transition.from, transition.event
                        );
                        return Err(syn::Error::new(transition.event.span(), message));
                    }
                    transitions.push(transition);
                }
            }
        }
        let Some(start) = start else {
$ cd ../app
$ cat src/main.rs
use fnlike_macros::machine;

machine! {
    Door {
        start Closed;
        Closed + open => Open;
        Open + close => Closed;
        Closed + open => Locked;
    }
}

fn main() {
    println!("{:?}", Door::start().open());
}
$ cargo build -q
error: `Closed` already has a transition on `open`
 --> app/src/main.rs:8:18
  |
8 |         Closed + open => Locked;
  |                  ^^^^

error: could not compile `app` (bin "app") due to 1 previous error
$ sed -i 's/        Closed + open => Locked;/        start Open;/' src/main.rs
$ cargo build -q
error: a machine has one start state
 --> app/src/main.rs:8:15
  |
8 |         start Open;
  |               ^^^^

error: could not compile `app` (bin "app") due to 1 previous error
$ sed -i '/        start Open;/d' src/main.rs
$ cargo run -q
Some(Open)
```

- A second `start` line is an error at its state.
- `taken` is true when an earlier transition has the same `from` and `event`. Then the error points at the second one's event.
- `Closed + open => Locked;` after `Closed + open => Open;`: "`Closed` already has a transition on `open`", under that `open`.
- `start Open;` as a second start: `a machine has one start state`, under `Open`.
- Without the extra line, the machine is fine, and `Door::start().open()` is `Some(Open)`.

The checks are plain Rust over the parsed lines. A macro that rejects input with a clear message, at the right tokens, is most of what makes it pleasant to use; spans-and-errors goes further, with several errors at once and errors in the generated code.

## Check yourself

```quiz
id: input
question: "`hashmap!(\"one\" => 1)` is called. What does the `#[proc_macro]` function get as its `TokenStream`?"
options:
  - text: "`\"one\" => 1`, what's inside the parentheses"
    correct: true
  - text: "`hashmap!(\"one\" => 1)`, the whole call"
    why: "The Reference: the macro gets \"what is inside the delimiters of the macro invocation\"."
  - text: "The `let` statement the call is part of"
    why: "Only an attribute macro gets an item. A function-like macro gets its own input, and its output replaces the call."
explain: "Its output replaces the whole call, so it has to fit there: an expression in `let numbers = hashmap!(...)`."
```

```quiz
id: parse-stream
question: "In `Entry::parse`, what does `let key = input.parse()?;` do to `input`?"
options:
  - text: "Parses an `Expr` off the front of the stream and moves past it, so the next parse starts after the key"
    correct: true
  - text: "Nothing: it only looks at the next token"
    why: "That's `peek`. The `eprintln!` showed each `Entry::parse` starting where the last one stopped."
  - text: "Parses the whole rest of the stream as one expression"
    why: "An `Expr` ends where an expression can't go on: at the `=>`, which `Token![=>]` parses next."
explain: "A `ParseStream` is a cursor: every successful parse moves it forward."
```

```quiz
id: token-macro
question: "What is `Token![=>]` in `input.parse::<Token![=>]>()?`?"
options:
  - text: "syn's type for the `=>` token, so `parse` knows what to parse"
    correct: true
  - text: "A function that checks for `=>`"
    why: "It's used as a type, in the turbofish. syn: \"A type-macro that expands to the name of the Rust type representation of a given token.\""
  - text: "A string, `\"=>\"`, compared with the next token"
    why: "Each token has a type of its own. A mismatch is a parse error: \"expected `=>`\"."
explain: "There's one for each Rust keyword and punctuation. A word that isn't a Rust keyword needs `custom_keyword!`."
```

```quiz
id: terminated
question: "Which of these does `Punctuated::<Entry, Token![,]>::parse_terminated` accept?"
options:
  - text: "No entries, entries separated by commas, and a comma after the last one too"
    correct: true
  - text: "Only entries separated by commas, with no comma after the last"
    why: "\"with optional trailing punctuation\": `\"three\" => 1 + 2,` ended with one."
  - text: "Entries separated by `,` or `;`"
    why: "`P` is `Token![,]`. `\"one\" => 1; \"two\" => 2` was \"expected `,`\" at the `;`."
explain: "It also parses to the end of the stream: anything left over that isn't an `Entry` or a comma is an error."
```

```quiz
id: duplicate
question: "Why can `hashmap!` reject `\"one\"` given twice, when a `macro_rules!` macro couldn't?"
options:
  - text: "It's Rust code with the parsed keys in hand: it compares their values with a `HashSet` and returns a `syn::Error` for the second"
    correct: true
  - text: "syn checks for duplicate keys"
    why: "syn parsed two `LitStr`s and had no opinion. The check is the `seen.insert(...)` loop in the macro."
  - text: "`HashMap::insert` fails on a duplicate at compile time"
    why: "`insert` runs when the program runs, and replaces the old value. The error came before that, from the macro."
explain: "The error has the second key's span, so it points at that `\"one\"`."
```

```quiz
id: custom-keyword
question: "Why does `machine!` define `kw::start` with `custom_keyword!` rather than using `Token![start]`?"
options:
  - text: "`start` isn't a Rust keyword, so syn has no token type for it"
    correct: true
  - text: "`Token!` only works for punctuation"
    why: "`Token![struct]` and `Token![static]` exist, for Rust's keywords."
  - text: "So that `start` can't be used as an identifier anywhere in the program"
    why: "It's a keyword only to this macro's parser. Elsewhere `start` is an ordinary name, as in `Door::start()`."
explain: "syn's convention is a module called `kw`, and `input.peek(kw::start)` and `input.parse::<kw::start>()` then work like a built-in keyword's."
```

```quiz
id: lookahead-order
question: "`Line::parse` checks `lookahead.peek(kw::start)` before `lookahead.peek(Ident)`. What would checking `Ident` first do?"
options:
  - text: "Treat `start Closed;` as a transition, since `start` is an identifier too, and fail on the missing `+`"
    correct: true
  - text: "Nothing different: `peek(Ident)` never matches a custom keyword"
    why: "`Ident` doesn't match Rust's keywords, and `start` isn't one: it's an identifier that only this macro treats specially."
  - text: "Make the macro fail to compile"
    why: "The order of the checks is ordinary control flow. The macro would compile and misread its input."
explain: "Check the specific case before the general one, as in a `match`."
```

```quiz
id: lookahead-error
question: "A line `+ lock => Locked;` gives \"expected `start` or identifier\". Where does the message come from?"
options:
  - text: "From `lookahead.error()`, which lists what the lookahead was asked to peek for"
    correct: true
  - text: "From a message written in `Line::parse`"
    why: "No string in `Line::parse` says that. `Lookahead1` built it from the two `peek` calls."
  - text: "From rustc, which can't parse the line"
    why: "rustc doesn't parse a macro's input; it hands it over as tokens. The error is syn's."
explain: "syn's documentation: lookahead1 will \"automatically construct an appropriate error message based on the token alternatives that get peeked\"."
```

```quiz
id: braced
question: "What does `braced!(content in input)` do in `Machine::parse`?"
options:
  - text: "Parses the `{ }` from `input` and makes `content` a stream of what's between them"
    correct: true
  - text: "Checks that the whole input is in braces, and returns it as a string"
    why: "`content` is a parse stream, read with `content.parse()?` and `content.is_empty()`."
  - text: "Parses everything up to a `{`"
    why: "The name was parsed before, with `input.parse()`. `braced!` expects the braces next."
explain: "`parenthesized!` and `bracketed!` do the same for `( )` and `[ ]`."
```

```quiz
id: output-place
question: "`machine! { Door { ... } }` is written outside any function. What must its output be?"
options:
  - text: "Items, such as the `enum Door` and its `impl`"
    correct: true
  - text: "An expression, as `hashmap!`'s block was"
    why: "A block expression can't stand where items go. `hashmap!` was called inside `main`, in a `let`."
  - text: "Anything: the compiler fits it in"
    why: "The output replaces the call, and is parsed as what goes in that place."
explain: "The Reference lists the places a function-like macro can be called: statements, expressions, patterns, types and items."
```

```command
id: add-two
question: In the macro crate's folder, add `quote` and `proc-macro2` as dependencies in one command.
accept: [cargo add quote proc-macro2]
pattern: '^cargo add (quote proc-macro2|proc-macro2 quote)$'
placeholder: cargo add …
```

```command
id: expand-main
question: In `app`, show the function `main` after every macro has run.
accept: [cargo expand main]
pattern: '^cargo expand( -q| --quiet)? main$|^cargo expand main( -q| --quiet)?$'
placeholder: cargo expand …
```

## Practice

```task
id: duration
title: Units as keywords
goal: |
  `~/lab/duration` has a function-like macro, `duration!`, that turns a length of time written with units into a `std::time::Duration`, worked out while compiling: `duration!(5 s)` is `Duration::from_millis(5000)`. It only knows seconds.

  Make it take any of four units, `h`, `min`, `s` and `ms`, each after a whole number with a space between:

  - one or more parts, largest unit first: `duration!(1 h 30 min)` is 90 minutes, and `duration!(2 min 3 s 40 ms)` is 123,040 milliseconds;
  - the result can still be used in a `const`;
  - a word that isn't a unit, `duration!(3 days)`, is the compile error ``expected one of: `h`, `min`, `s`, `ms` ``;
  - a unit after a smaller one, `duration!(30 s 1 min)`, or given twice, `duration!(1 s 2 s)`, is the compile error `units go from largest to smallest, each once`, at that unit.
hints:
  - "One `syn::custom_keyword!` per unit, in the `kw` module: `h`, `min`, `s` and `ms`."
  - "`let lookahead = input.lookahead1();`, then `lookahead.peek(kw::h)` and the rest, with `Err(lookahead.error())` at the end, makes the `expected one of:` error for you, in the order the units were peeked."
  - "Parse parts in a loop until `input.is_empty()`. A custom keyword's value has a public `span` field, for an error at that unit: `input.parse::<kw::min>()?.span`. Keep the size of the last unit, and reject one that isn't smaller."
folder: /home/learner/lab/duration
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/duration/Cargo.toml ]; then
    macros /home/learner/lab/duration 'quote = "1"
  syn = "3"'
    cat > /home/learner/lab/duration/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::parse::{Parse, ParseStream};
  use syn::{LitInt, parse_macro_input};

  mod kw {
      syn::custom_keyword!(s);
  }

  /// The input of `duration!`, in milliseconds.
  struct Duration {
      millis: u64,
  }

  impl Parse for Duration {
      fn parse(input: ParseStream) -> syn::Result<Self> {
          let count: LitInt = input.parse()?;
          let count: u64 = count.base10_parse()?;
          input.parse::<kw::s>()?;
          Ok(Duration {
              millis: count * 1000,
          })
      }
  }

  /// `duration!(1 h 30 min)` is the `std::time::Duration` 1 hour and 30 minutes long, worked out
  /// while compiling. The units are `h`, `min`, `s` and `ms`, largest first, each at most once.
  #[proc_macro]
  pub fn duration(input: TokenStream) -> TokenStream {
      let Duration { millis } = parse_macro_input!(input as Duration);
      quote!(::std::time::Duration::from_millis(#millis)).into()
  }
  RS
  fi
checks:
  - name: Every unit, alone and together
    run: |
      sy-test /home/learner/lab/duration <<'RS'
      use std::time::Duration;

      use duration::duration;

      const TIMEOUT: Duration = duration!(1 min 30 s);

      #[test]
      fn units() {
          assert_eq!(duration!(5 s), Duration::from_secs(5));
          assert_eq!(duration!(2 h), Duration::from_secs(7200));
          assert_eq!(duration!(250 ms), Duration::from_millis(250));
          assert_eq!(duration!(1 h 30 min), Duration::from_secs(5400));
          assert_eq!(duration!(2 min 3 s 40 ms), Duration::from_millis(123_040));
          assert_eq!(duration!(1 h 1 ms), Duration::from_millis(3_600_001));
      }

      #[test]
      fn in_a_const() {
          assert_eq!(TIMEOUT, Duration::from_secs(90));
      }
      RS
    expect: ok
    timeout: 120
  - name: A word that isn't a unit is the error, listing the units
    run: |
      sy-test /home/learner/lab/duration <<'RS' | grep -o -m 1 'error: expected.*'
      use duration::duration;

      fn main() {
          let _ = duration!(3 days);
      }
      RS
    expect: "error: expected one of: `h`, `min`, `s`, `ms`"
    timeout: 120
  - name: Units out of order or repeated are errors
    run: |
      sy-test /home/learner/lab/duration <<'RS' | grep -c 'error: units go from largest to smallest, each once'
      use duration::duration;

      fn main() {
          let _ = duration!(30 s 1 min);
          let _ = duration!(1 s 2 s);
      }
      RS
    expect: "2"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/duration
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/duration
  cat > src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::parse::{Parse, ParseStream};
  use syn::{LitInt, parse_macro_input};

  mod kw {
      syn::custom_keyword!(h);
      syn::custom_keyword!(min);
      syn::custom_keyword!(s);
      syn::custom_keyword!(ms);
  }

  /// The input of `duration!`, in milliseconds.
  struct Duration {
      millis: u64,
  }

  impl Parse for Duration {
      fn parse(input: ParseStream) -> syn::Result<Self> {
          let mut millis = 0;
          // the size of the last unit, in milliseconds: each one must be smaller
          let mut last = u64::MAX;
          loop {
              let count: LitInt = input.parse()?;
              let count: u64 = count.base10_parse()?;
              let lookahead = input.lookahead1();
              let (size, span) = if lookahead.peek(kw::h) {
                  (3_600_000, input.parse::<kw::h>()?.span)
              } else if lookahead.peek(kw::min) {
                  (60_000, input.parse::<kw::min>()?.span)
              } else if lookahead.peek(kw::s) {
                  (1000, input.parse::<kw::s>()?.span)
              } else if lookahead.peek(kw::ms) {
                  (1, input.parse::<kw::ms>()?.span)
              } else {
                  return Err(lookahead.error());
              };
              if size >= last {
                  let message = "units go from largest to smallest, each once";
                  return Err(syn::Error::new(span, message));
              }
              last = size;
              millis += count * size;
              if input.is_empty() {
                  return Ok(Duration { millis });
              }
          }
      }
  }

  /// `duration!(1 h 30 min)` is the `std::time::Duration` 1 hour and 30 minutes long, worked out
  /// while compiling. The units are `h`, `min`, `s` and `ms`, largest first, each at most once.
  #[proc_macro]
  pub fn duration(input: TokenStream) -> TokenStream {
      let Duration { millis } = parse_macro_input!(input as Duration);
      quote!(::std::time::Duration::from_millis(#millis)).into()
  }
  RS
  cargo build
```

```task
id: config
title: Fields in braces
goal: |
  `~/lab/config` has a function-like macro, `config!`, that writes a struct and its `Default` impl from a list of fields in braces:

  ```rust
  config! {
      Server {
          port: u16,
          verbose: bool,
      }
  }
  ```

  makes `pub struct Server { pub port: u16, pub verbose: bool }`, deriving `Debug`, `Clone` and `PartialEq`, and an `impl Default` that gives each field its type's default.

  Let a field have a default of its own:

  - `port: u16 = 8080` makes `Server::default().port` 8080; the default is any expression, `"localhost".to_string()` or `1 + 2`;
  - a field without `= ...` still gets its type's default, and fields of both kinds can be mixed, with or without a comma after the last;
  - a field name given twice is the compile error ``duplicate field `NAME` ``, at the second one.
hints:
  - "After the type, `input.peek(Token![=])` says whether a default follows. Parse the `=` and an `Expr` if it does, and keep it in an `Option<Expr>` field."
  - "Build each field's line of the `Default` impl with a `match` on the option: `quote!(#name: #default)` or `quote!(#name: ::std::default::Default::default())`."
  - "Check for duplicates in the macro, before writing any code: a `HashSet` of `field.name.to_string()`, and `syn::Error::new(field.name.span(), ...)` for the second."
folder: /home/learner/lab/config
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/config/Cargo.toml ]; then
    macros /home/learner/lab/config 'quote = "1"
  syn = { version = "3", features = ["full"] }'
    cat > /home/learner/lab/config/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::parse::{Parse, ParseStream};
  use syn::punctuated::Punctuated;
  use syn::{Ident, Token, Type, braced, parse_macro_input};

  /// `NAME: TYPE`, one field of a `config!`.
  struct Field {
      name: Ident,
      ty: Type,
  }

  impl Parse for Field {
      fn parse(input: ParseStream) -> syn::Result<Self> {
          let name = input.parse()?;
          input.parse::<Token![:]>()?;
          let ty = input.parse()?;
          Ok(Field { name, ty })
      }
  }

  /// `NAME { FIELD, ... }`
  struct Config {
      name: Ident,
      fields: Punctuated<Field, Token![,]>,
  }

  impl Parse for Config {
      fn parse(input: ParseStream) -> syn::Result<Self> {
          let name = input.parse()?;
          let content;
          braced!(content in input);
          let fields = content.parse_terminated(Field::parse, Token![,])?;
          Ok(Config { name, fields })
      }
  }

  /// `config! { NAME { FIELD: TYPE = DEFAULT, ... } }` makes a struct NAME with those public fields,
  /// and a `Default` impl that gives each field its DEFAULT, or its type's default when it has no
  /// `= DEFAULT`.
  #[proc_macro]
  pub fn config(input: TokenStream) -> TokenStream {
      let Config { name, fields } = parse_macro_input!(input as Config);
      let names = fields.iter().map(|field| &field.name);
      let types = fields.iter().map(|field| &field.ty);
      let defaults = fields.iter().map(|field| {
          let name = &field.name;
          quote!(#name: ::std::default::Default::default())
      });
      quote! {
          #[derive(Debug, Clone, PartialEq)]
          pub struct #name {
              #(pub #names: #types,)*
          }

          impl ::std::default::Default for #name {
              fn default() -> Self {
                  #name {
                      #(#defaults,)*
                  }
              }
          }
      }
      .into()
  }
  RS
  fi
checks:
  - name: Fields with and without defaults
    run: |
      sy-test /home/learner/lab/config <<'RS'
      use config::config;

      config! {
          Server {
              port: u16 = 8080,
              host: String = "localhost".to_string(),
              verbose: bool,
              retries: u32 = 1 + 2,
          }
      }

      config! {
          Point {
              x: i32,
              y: i32 = -1
          }
      }

      config! {
          Empty {}
      }

      #[test]
      fn defaults() {
          let server = Server::default();
          assert_eq!(server.port, 8080);
          assert_eq!(server.host, "localhost");
          assert!(!server.verbose);
          assert_eq!(server.retries, 3);
          assert_eq!(Point::default(), Point { x: 0, y: -1 });
          assert_eq!(Empty::default(), Empty {});
      }

      #[test]
      fn public_fields() {
          let server = Server {
              port: 1,
              ..Server::default()
          };
          assert_eq!(server.port, 1);
          assert_eq!(server.host, "localhost");
      }
      RS
    expect: ok
    timeout: 120
  - name: A field given twice is the error, with its name
    run: |
      sy-test /home/learner/lab/config <<'RS' | grep -o -m 1 'error: duplicate.*'
      use config::config;

      config! {
          Server {
              port: u16 = 8080,
              host: String,
              port: u16,
          }
      }
      RS
    expect: "error: duplicate field `port`"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/config
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/config
  cat > src/lib.rs <<'RS'
  use std::collections::HashSet;

  use proc_macro::TokenStream;
  use quote::quote;
  use syn::parse::{Parse, ParseStream};
  use syn::punctuated::Punctuated;
  use syn::{Expr, Ident, Token, Type, braced, parse_macro_input};

  /// `NAME: TYPE` or `NAME: TYPE = DEFAULT`, one field of a `config!`.
  struct Field {
      name: Ident,
      ty: Type,
      default: Option<Expr>,
  }

  impl Parse for Field {
      fn parse(input: ParseStream) -> syn::Result<Self> {
          let name = input.parse()?;
          input.parse::<Token![:]>()?;
          let ty = input.parse()?;
          let default = if input.peek(Token![=]) {
              input.parse::<Token![=]>()?;
              Some(input.parse()?)
          } else {
              None
          };
          Ok(Field { name, ty, default })
      }
  }

  /// `NAME { FIELD, ... }`
  struct Config {
      name: Ident,
      fields: Punctuated<Field, Token![,]>,
  }

  impl Parse for Config {
      fn parse(input: ParseStream) -> syn::Result<Self> {
          let name = input.parse()?;
          let content;
          braced!(content in input);
          let fields = content.parse_terminated(Field::parse, Token![,])?;
          Ok(Config { name, fields })
      }
  }

  /// `config! { NAME { FIELD: TYPE = DEFAULT, ... } }` makes a struct NAME with those public fields,
  /// and a `Default` impl that gives each field its DEFAULT, or its type's default when it has no
  /// `= DEFAULT`.
  #[proc_macro]
  pub fn config(input: TokenStream) -> TokenStream {
      let Config { name, fields } = parse_macro_input!(input as Config);
      let mut seen = HashSet::new();
      for field in &fields {
          if !seen.insert(field.name.to_string()) {
              let message = format!("duplicate field `{}`", field.name);
              return syn::Error::new(field.name.span(), message)
                  .to_compile_error()
                  .into();
          }
      }
      let names = fields.iter().map(|field| &field.name);
      let types = fields.iter().map(|field| &field.ty);
      let defaults = fields.iter().map(|field| {
          let name = &field.name;
          match &field.default {
              Some(default) => quote!(#name: #default),
              None => quote!(#name: ::std::default::Default::default()),
          }
      });
      quote! {
          #[derive(Debug, Clone, PartialEq)]
          pub struct #name {
              #(pub #names: #types,)*
          }

          impl ::std::default::Default for #name {
              fn default() -> Self {
                  #name {
                      #(#defaults,)*
                  }
              }
          }
      }
      .into()
  }
  RS
  cargo build
```

```task
id: reach
title: A check over the whole input
goal: |
  `~/lab/reach` has the lesson's `machine!`, with its checks: one `start` line, and one transition per state and event. A machine can still have a state that no path leads to from the start, which is almost always a mistake.

  Add two things:

  - a state that can't be reached from the start state, by any sequence of events, is the compile error `` `STATE` can't be reached from `START` ``, at the first place that state is named; for `Broken + fix => Closed;` in a door that never breaks, it's `` `Broken` can't be reached from `Closed` ``. A state is unreachable even when a transition leads to it, if that transition's own state is unreachable;
  - the enum gets an associated function, `states()`, returning `&'static [Self]`: every state, in the order the enum lists them.
hints:
  - "Reachability is a search: start a list with the start state, and for each state in the list, add the `to` of every transition from it that isn't in the list yet. A `while` over an index works, as the list grows while you walk it."
  - "`expand` already builds `states`, in order of first appearance, with each state's first `Ident`. The first one not in the reached list is the error, with that `Ident`'s span; `expand` can return `error.to_compile_error()`."
  - "`states()` is `&[#(#name::#states),*]` in the generated `impl`."
folder: /home/learner/lab/reach
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/reach/Cargo.toml ]; then
    macros /home/learner/lab/reach 'proc-macro2 = "1"
  quote = "1"
  syn = "3"'
    cat > /home/learner/lab/reach/src/lib.rs <<'RS'
  mod machine;

  use proc_macro::TokenStream;
  use syn::parse_macro_input;

  /// `machine!(NAME { start STATE; FROM + EVENT => TO; ... })` makes an enum NAME of the states, with
  /// `NAME::start()`, and a method per event that returns the state the event leads to, if any.
  #[proc_macro]
  pub fn machine(input: TokenStream) -> TokenStream {
      let machine = parse_macro_input!(input as machine::Machine);
      machine::expand(&machine).into()
  }
  RS
    cat > /home/learner/lab/reach/src/machine.rs <<'RS'
  use proc_macro2::TokenStream;
  use quote::quote;
  use syn::parse::{Parse, ParseStream};
  use syn::{Ident, Token, braced};

  mod kw {
      syn::custom_keyword!(start);
  }

  /// `FROM + EVENT => TO;`: EVENT takes the machine from state FROM to state TO.
  struct Transition {
      from: Ident,
      event: Ident,
      to: Ident,
  }

  /// A line inside the braces: `start STATE;` or a transition.
  enum Line {
      Start(Ident),
      Transition(Transition),
  }

  impl Parse for Line {
      fn parse(input: ParseStream) -> syn::Result<Self> {
          let lookahead = input.lookahead1();
          let line = if lookahead.peek(kw::start) {
              input.parse::<kw::start>()?;
              Line::Start(input.parse()?)
          } else if lookahead.peek(Ident) {
              let from = input.parse()?;
              input.parse::<Token![+]>()?;
              let event = input.parse()?;
              input.parse::<Token![=>]>()?;
              let to = input.parse()?;
              Line::Transition(Transition { from, event, to })
          } else {
              return Err(lookahead.error());
          };
          input.parse::<Token![;]>()?;
          Ok(line)
      }
  }

  /// `NAME { LINE... }`
  pub struct Machine {
      name: Ident,
      start: Ident,
      transitions: Vec<Transition>,
  }

  impl Parse for Machine {
      fn parse(input: ParseStream) -> syn::Result<Self> {
          let name: Ident = input.parse()?;
          let content;
          braced!(content in input);
          let mut start = None;
          let mut transitions = Vec::new();
          while !content.is_empty() {
              match content.parse()? {
                  Line::Start(state) => {
                      if start.is_some() {
                          let message = "a machine has one start state";
                          return Err(syn::Error::new(state.span(), message));
                      }
                      start = Some(state);
                  }
                  Line::Transition(transition) => {
                      let taken = transitions.iter().any(|t: &Transition| {
                          t.from == transition.from && t.event == transition.event
                      });
                      if taken {
                          let message = format!(
                              "`{}` already has a transition on `{}`",
                              transition.from, transition.event
                          );
                          return Err(syn::Error::new(transition.event.span(), message));
                      }
                      transitions.push(transition);
                  }
              }
          }
          let Some(start) = start else {
              return Err(syn::Error::new(name.span(), "machine needs a start state"));
          };
          Ok(Machine {
              name,
              start,
              transitions,
          })
      }
  }

  /// The enum of the states, its `start()`, and a method per event.
  pub fn expand(machine: &Machine) -> TokenStream {
      let name = &machine.name;
      let start = &machine.start;
      let mut states = vec![start];
      let mut events = Vec::new();
      for transition in &machine.transitions {
          for state in [&transition.from, &transition.to] {
              if !states.contains(&state) {
                  states.push(state);
              }
          }
          if !events.contains(&&transition.event) {
              events.push(&transition.event);
          }
      }
      let methods = events.iter().map(|event| {
          let transitions = machine.transitions.iter().filter(|t| &t.event == *event);
          let from = transitions.clone().map(|t| &t.from);
          let to = transitions.map(|t| &t.to);
          quote! {
              #[allow(unreachable_patterns)]
              pub fn #event(self) -> ::std::option::Option<Self> {
                  match self {
                      #(#name::#from => ::std::option::Option::Some(#name::#to),)*
                      _ => ::std::option::Option::None,
                  }
              }
          }
      });
      quote! {
          #[derive(Debug, Clone, Copy, PartialEq, Eq)]
          pub enum #name {
              #(#states),*
          }

          impl #name {
              pub fn start() -> Self {
                  #name::#start
              }

              #(#methods)*
          }
      }
  }
  RS
  fi
checks:
  - name: states() lists every state, and the machine still works
    run: |
      sy-test /home/learner/lab/reach <<'RS'
      use reach::machine;

      machine! {
          Light {
              start Red;
              Red + next => Green;
              Green + next => Yellow;
              Yellow + next => Red;
              Green + fail => Off;
              Off + fix => Red;
          }
      }

      #[test]
      fn states() {
          assert_eq!(
              Light::states(),
              [Light::Red, Light::Green, Light::Yellow, Light::Off]
          );
      }

      #[test]
      fn transitions() {
          let light = Light::start().next().unwrap();
          assert_eq!(light, Light::Green);
          assert_eq!(light.fail().and_then(Light::fix), Some(Light::Red));
          assert_eq!(Light::Red.fail(), None);
      }
      RS
    expect: ok
    timeout: 120
  - name: A state nothing leads to is the error
    run: |
      sy-test /home/learner/lab/reach <<'RS' | grep -o -m 1 'error: .*reached.*'
      use reach::machine;

      machine! {
          Door {
              start Closed;
              Closed + open => Open;
              Open + close => Closed;
              Broken + fix => Closed;
          }
      }
      RS
    expect: "error: `Broken` can't be reached from `Closed`"
    timeout: 120
  - name: States that only lead to each other are the error too
    run: |
      sy-test /home/learner/lab/reach <<'RS' | grep -o -m 1 'error: .*reached.*'
      use reach::machine;

      machine! {
          Door {
              start Closed;
              Closed + open => Open;
              Open + close => Closed;
              Broken + fix => Fixed;
              Fixed + smash => Broken;
          }
      }
      RS
    expect: "error: `Broken` can't be reached from `Closed`"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/reach
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/reach
  python3 - <<'PY'
  p = "src/machine.rs"; t = open(p).read()
  old = """    let methods = events.iter().map(|event| {"""
  new = """    let mut reached = vec![start];
      let mut next = 0;
      while next < reached.len() {
          let state = reached[next];
          for transition in &machine.transitions {
              if &transition.from == state && !reached.contains(&&transition.to) {
                  reached.push(&transition.to);
              }
          }
          next += 1;
      }
      if let Some(state) = states.iter().find(|state| !reached.contains(state)) {
          let message = format!("`{state}` can't be reached from `{start}`");
          return syn::Error::new(state.span(), message).to_compile_error();
      }
      let methods = events.iter().map(|event| {"""
  assert t.count(old) == 1
  t = t.replace(old, new)
  old = """            pub fn start() -> Self {
                  #name::#start
              }
  """
  new = """            pub fn start() -> Self {
                  #name::#start
              }

              pub fn states() -> &'static [Self] {
                  &[#(#name::#states),*]
              }
  """
  assert t.count(old) == 1
  t = t.replace(old, new)
  open(p, "w").write(t)
  PY
  cargo build
```
