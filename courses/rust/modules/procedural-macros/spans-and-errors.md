---
id: spans-and-errors
title: "Spans and errors"
summary: "Every token a macro gets or writes has a span, which says where in the source it comes from, and a compiler error is only as good as the span it points at. This lesson builds `#[derive(Describe)]` and moves its errors from the derive to the tokens at fault: with `syn::Error::new` at a token's span, `new_spanned` across a whole node, and `combine` to report every bad attribute at once. It uses `quote_spanned!` to place an error in the code the macro writes, then turns to what spans also decide: hygiene, where `Span::mixed_site()` keeps a macro's local variable from capturing the caller's, and `format_ident!`, which makes new names with the span of your choice."
minutes: 50
objectives:
  - "Return a `syn::Result` from a macro's expansion, and turn its error into a `compile_error!` with `into_compile_error`"
  - "Point an error at the input that caused it with `syn::Error::new` and a token's span, or with `new_spanned` for a node of several tokens"
  - "Report several errors at once with `syn::Error::combine`"
  - "Give the code a macro writes the span of the input it came from with `quote_spanned!`, so the compiler's errors in it point there"
  - "Tell call-site hygiene from mixed-site hygiene, and keep a macro's local variables apart from the caller's with `Span::mixed_site()`"
  - "Make an identifier with `format_ident!`, and choose its span"
sources:
  - title: "The Rust Reference, Procedural Macros"
    url: https://doc.rust-lang.org/reference/procedural-macros.html
  - title: "proc_macro, Struct Span"
    url: https://doc.rust-lang.org/proc_macro/struct.Span.html
  - title: "syn, Struct Error"
    url: https://docs.rs/syn/latest/syn/struct.Error.html
  - title: "syn, Module spanned"
    url: https://docs.rs/syn/latest/syn/spanned/index.html
  - title: "syn, Struct ParseNestedMeta"
    url: https://docs.rs/syn/latest/syn/meta/struct.ParseNestedMeta.html
  - title: "quote, Macro quote_spanned"
    url: https://docs.rs/quote/latest/quote/macro.quote_spanned.html
  - title: "quote, Macro format_ident"
    url: https://docs.rs/quote/latest/quote/macro.format_ident.html
resources:
  - title: "syn's heapsize example"
    url: https://github.com/dtolnay/syn/tree/master/examples/heapsize
    kind: guide
    note: "A derive that adds up each field's heap size. It writes each field's access with `quote_spanned!(f.span()=> &self.#name)`, so a field whose type lacks the trait is the one the error points at."
  - title: "The proc-macro workshop"
    url: https://github.com/dtolnay/proc-macro-workshop
    kind: lab
    note: "Five macro projects with tests, several of which are the errors a macro must give, at the right tokens: `#[sorted]`, for one, points at the variant that's out of order."
---

## Where an error points

Every token has a span. `proc_macro`'s documentation says what one is: "A region of source code, along with macro expansion information." A token from the macro's input keeps the span of the place it was written. A token the macro makes needs one too, and `quote!` gives it one. Its documentation: "Any interpolated tokens preserve the Span information provided by their ToTokens implementation. Tokens that originate within the quote! invocation are spanned with Span::call_site()."

When the compiler reports an error, it underlines the span of the tokens at fault. So a macro's spans decide where errors in its input and its output point: at the right word, or at the whole macro call. This lesson moves a derive's errors from the call to the tokens at fault. Near the end, it shows the other thing a span decides, which is what a name refers to.

## A workspace for the lesson

`~/lab/spans` holds a proc-macro crate and a program, as in function-like-macros, with `proc-macro = true` under `[lib]` in `spans_macros/Cargo.toml`:

```console runnable
$ mkdir ~/lab/spans
$ cd ~/lab/spans
$ cat Cargo.toml
[workspace]
resolver = "3"
members = []
$ cargo new -q --lib spans_macros
$ cargo new -q app
$ cd spans_macros
$ cargo add -q syn --features full
$ cargo add -q quote proc-macro2
$ cd ../app
$ cargo add -q spans_macros --path ../spans_macros
```

## derive(Describe)

`#[derive(Describe)]` gives a struct a method, `describe`, that writes the struct's name and each field's name and value, the value with its `Display` impl:

```console runnable
$ cd ../spans_macros
$ cat src/lib.rs
use proc_macro::TokenStream;
use proc_macro2::Span;
use quote::quote;
use syn::{Data, DeriveInput, Field, Fields, parse_macro_input};

/// `#[derive(Describe)]` on a struct with named fields gives it a method, `describe`, that writes
/// the struct's name, then each field's name and value, the value with its `Display` impl.
#[proc_macro_derive(Describe)]
pub fn derive_describe(input: TokenStream) -> TokenStream {
    let input = parse_macro_input!(input as DeriveInput);
    expand(&input)
        .unwrap_or_else(syn::Error::into_compile_error)
        .into()
}

/// The `impl` with `describe`, or the reason there can't be one.
fn expand(input: &DeriveInput) -> syn::Result<proc_macro2::TokenStream> {
    let Data::Struct(data) = &input.data else {
        let message = "Describe needs a struct";
        return Err(syn::Error::new(Span::call_site(), message));
    };
    let Fields::Named(fields) = &data.fields else {
        let message = "Describe needs named fields";
        return Err(syn::Error::new(Span::call_site(), message));
    };
    let name = &input.ident;
    let parts = fields.named.iter().map(part);
    Ok(quote! {
        impl #name {
            pub fn describe(&self) -> ::std::string::String {
                let parts: ::std::vec::Vec<::std::string::String> = ::std::vec![#(#parts),*];
                ::std::format!("{} {{ {} }}", ::std::stringify!(#name), parts.join(", "))
            }
        }
    })
}

/// `NAME: VALUE` for one field, as a `String`.
fn part(field: &Field) -> proc_macro2::TokenStream {
    let name = &field.ident;
    quote!(::std::format!("{}: {}", ::std::stringify!(#name), self.#name))
}
$ cd ../app
$ cat src/main.rs
use spans_macros::Describe;

#[derive(Describe)]
struct Point {
    x: i32,
    y: i32,
}

#[derive(Describe)]
struct Person {
    name: String,
    age: u32,
}

fn main() {
    let point = Point { x: 1, y: -2 };
    println!("{}", point.describe());
    let person = Person {
        name: "Ada".to_string(),
        age: 36,
    };
    println!("{}", person.describe());
}
$ cargo run -q
Point { x: 1, y: -2 }
Person { name: Ada, age: 36 }
```

- `expand` does the work, and returns `syn::Result<proc_macro2::TokenStream>`: the code it wrote, or an error. Inside it, an error is `return Err(...)`, and further on a `?` passes one on.
- `derive_describe` turns an error into a `compile_error!` with `unwrap_or_else(syn::Error::into_compile_error)`. That's the shape syn's documentation suggests, and it says when it's needed: "For errors that arise later than the initial parsing stage, the .to_compile_error() or .into_compile_error() methods can be used to perform an explicit conversion to compile_error!." `to_compile_error` borrows the error, and `into_compile_error` takes it by value, which is what `unwrap_or_else` hands its function.
- The first two lines of `expand` reject what Describe can't handle, for now with `Span::call_site()`.
- `part` writes one field's `NAME: VALUE` as a `String`. `stringify!(#name)` turns the field's name into a string literal, and `self.#name` is its value, formatted with `{}`: its `Display`.
- `describe` puts the parts in a `Vec<String>` and joins them with `, `. In a format string, `{{` and `}}` are a literal `{` and `}`.
- Every path in the generated code starts with `::std::`, because that code lands in the user's module, where `String` or `format!` could be something else. The Reference recommends it: "This often includes using absolute paths to items in libraries (for example, ::std::option::Option instead of Option)".

`Point { x: 1, y: -2 }` looks like `Debug`'s output, but the values are their `Display`: `Ada`, without quotes.

## Errors at the call site

Three things Describe can't handle: an enum, a tuple struct, and a struct with a type parameter:

```console runnable
$ cat src/main.rs
use spans_macros::Describe;

#[derive(Describe)]
enum Shape {
    Circle(f64),
    Square(f64),
}

#[derive(Describe)]
struct Pair(i32, i32);

#[derive(Describe)]
struct Labeled<T> {
    label: String,
    value: T,
}

fn main() {}
$ cargo build -q
error: Describe needs a struct
 --> app/src/main.rs:3:10
  |
3 | #[derive(Describe)]
  |          ^^^^^^^^
  |
  = note: this error originates in the derive macro `Describe` (in Nightly builds, run with -Z macro-backtrace for more info)

error: Describe needs named fields
 --> app/src/main.rs:9:10
  |
9 | #[derive(Describe)]
  |          ^^^^^^^^
  |
  = note: this error originates in the derive macro `Describe` (in Nightly builds, run with -Z macro-backtrace for more info)

error[E0107]: missing generics for struct `Labeled`
  --> app/src/main.rs:13:8
   |
13 | struct Labeled<T> {
   |        ^^^^^^^ expected 1 generic argument
   |
note: struct defined here, with 1 generic parameter: `T`
  --> app/src/main.rs:13:8
   |
13 | struct Labeled<T> {
   |        ^^^^^^^ -
help: add missing generic argument
   |
13 | struct Labeled<T><T> {
   |               +++

For more information about this error, try `rustc --explain E0107`.
error: could not compile `app` (bin "app") due to 3 previous errors
```

- The first two errors are the macro's own. `Span::call_site()` is, in `proc_macro`'s words, "The span of the invocation of the current procedural macro.", and a derive is called by its name in `#[derive(...)]`. They say what's wrong, but they point at the derive, not at what in the struct is wrong.
- "this error originates in the derive macro `Describe`" is rustc noting that the span came from a macro.
- The third error isn't the macro's. Describe ignores generics, so it wrote `impl Labeled` without the `<T>`. rustc's E0107, "missing generics for struct `Labeled`", underlines `Labeled`, and its help suggests `struct Labeled<T><T>`, a change to code the user wrote correctly. When a macro can't handle some input, it should say so, before the compiler finds the code it wrote wrong.
- The file has three derives, each a separate call of the macro, so the errors from all three come out in one build.

## Errors at the input

syn's syntax tree keeps the tokens it parsed, and their spans, so an error can point at the input that caused it. syn's `Error::new` takes a span, and its documentation says when to use it: "Use Error::new when the error needs to be triggered on some span other than where the parse stream is currently positioned." The checks at the start of `expand` change:

```console runnable
$ cd ../spans_macros
$ sed -n '1,4p' src/lib.rs
use proc_macro::TokenStream;
use quote::quote;
use syn::spanned::Spanned;
use syn::{Data, DeriveInput, Field, Fields, parse_macro_input};
$ sed -n '/^fn expand/,/^    let name/p' src/lib.rs
fn expand(input: &DeriveInput) -> syn::Result<proc_macro2::TokenStream> {
    let data = match &input.data {
        Data::Struct(data) => data,
        Data::Enum(data) => {
            let message = "Describe needs a struct, not an enum";
            return Err(syn::Error::new(data.enum_token.span, message));
        }
        Data::Union(data) => {
            let message = "Describe needs a struct, not a union";
            return Err(syn::Error::new(data.union_token.span, message));
        }
    };
    let Fields::Named(fields) = &data.fields else {
        let message = "Describe needs named fields";
        return Err(syn::Error::new(data.fields.span(), message));
    };
    if !input.generics.params.is_empty() {
        let message = "Describe doesn't support generic parameters";
        return Err(syn::Error::new(input.generics.span(), message));
    }
    let name = &input.ident;
$ cd ../app
$ cargo build -q
error: Describe needs a struct, not an enum
 --> app/src/main.rs:4:1
  |
4 | enum Shape {
  | ^^^^

error: Describe needs named fields
  --> app/src/main.rs:10:12
   |
10 | struct Pair(i32, i32);
   |            ^^^^^^^^^^

error: Describe doesn't support generic parameters
  --> app/src/main.rs:13:15
   |
13 | struct Labeled<T> {
   |               ^

error: could not compile `app` (bin "app") due to 3 previous errors
```

- `data.enum_token` is the `enum` keyword, a `Token![enum]`, and a keyword's token has a public `span` field. `data.union_token` is the same for a `union`.
- `.span()` on `data.fields` and `input.generics` comes from syn's `Spanned` trait, imported with `use syn::spanned::Spanned;`. syn's documentation calls it "A trait that can provide the Span of the complete contents of a syntax tree node." It works on anything that can be written as tokens.
- `input.generics.params` is the list between `<` and `>`, empty for a struct without generics. The check comes before the `impl` is written, so E0107 is gone.
- `Span` isn't imported any more: nothing uses `Span::call_site()`.

The errors point at the input now:

- `enum` is underlined, the keyword that makes `Shape` an enum.
- `(i32, i32)` is underlined, all of it. A tuple struct's fields are a group in parentheses, and a group's span runs from `(` to `)`.
- Under `Labeled<T>`, only the `<`.

`Spanned` promised "the complete contents", and gave the first token. Its documentation explains: "The underlying proc_macro::Span::join method is nightly-only. When called from within a procedural macro in a nightly compiler, Spanned will use join to produce the intended span. When not using a nightly compiler, only the span of the first token of the syntax tree node is returned."

## new_spanned

The same page has the way around it: "In the common case of wanting to use the joined span as the span of a syn::Error, consider instead using syn::Error::new_spanned which is able to span the error correctly under the complete syntax tree node without needing the unstable join." The generics check changes to it:

```console runnable
$ cd ../spans_macros
$ grep -n 'new_spanned' src/lib.rs
35:        return Err(syn::Error::new_spanned(&input.generics, message));
$ cd ../app
$ cargo build -q
error: Describe needs a struct, not an enum
 --> app/src/main.rs:4:1
  |
4 | enum Shape {
  | ^^^^

error: Describe needs named fields
  --> app/src/main.rs:10:12
   |
10 | struct Pair(i32, i32);
   |            ^^^^^^^^^^

error: Describe doesn't support generic parameters
  --> app/src/main.rs:13:15
   |
13 | struct Labeled<T> {
   |               ^^^

error: could not compile `app` (bin "app") due to 3 previous errors
```

- `new_spanned` takes the node rather than a span, here `&input.generics`. Its documentation: "This allows the resulting Error to attempt to span all tokens inside of tokens."
- `<T>` is underlined now, all three tokens. The error keeps the spans of the node's first and last tokens, and the `compile_error!` it turns into starts at one and ends at the other. The compiler underlines everything between, without `join`.
- The other two errors are the same as before: `enum` is one token, and the fields one group.

syn's advice is still to start with `new`: "When in doubt it’s recommended to stick to Error::new (or ParseStream::error)!" `new_spanned` is for an error about a node of several tokens, where the first one alone would mislead.

## Errors in the code a macro writes

Some mistakes only the compiler can find. Describe formats each field with `{}`, and whether a field's type has `Display` is a question for the type checker, which runs after the macro has finished. A post with a list of tags:

```console runnable
$ cat src/main.rs
use spans_macros::Describe;

#[derive(Describe)]
struct Post {
    title: String,
    tags: Vec<String>,
    likes: u32,
}

fn main() {}
$ cargo build -q
error[E0277]: `Vec<String>` doesn't implement `std::fmt::Display`
 --> app/src/main.rs:3:10
  |
3 | #[derive(Describe)]
  |          ^^^^^^^^ `Vec<String>` cannot be formatted with the default formatter
  |
  = help: the trait `std::fmt::Display` is not implemented for `Vec<String>`
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead
  = note: this error originates in the macro `$crate::__export::format_args` which comes from the expansion of the derive macro `Describe` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0277`.
error: could not compile `app` (bin "app") due to 1 previous error
```

- E0277 says what's wrong: "`Vec<String>` doesn't implement `std::fmt::Display`".
- It points at `Describe`. The `format!` call that needs `Display` came from `quote!`, which gave its tokens `Span::call_site()`. In a struct of twenty fields, the user has to find the one at fault.
- The note names `format_args`, the macro inside `format!`, and the derive it came from.

`quote_spanned!` is the fix. Its documentation: "Same as quote!, but applies a given span to all tokens originating within the macro invocation." `part` uses it, with the field name's span:

```console runnable
$ cd ../spans_macros
$ sed -n '/^fn part/,/^}/p' src/lib.rs
fn part(field: &Field) -> proc_macro2::TokenStream {
    let name = &field.ident;
    quote_spanned!(name.span()=> ::std::format!("{}: {}", ::std::stringify!(#name), self.#name))
}
$ cd ../app
$ cargo build -q
error[E0277]: `Vec<String>` doesn't implement `std::fmt::Display`
 --> app/src/main.rs:6:5
  |
6 |     tags: Vec<String>,
  |     ^^^^ `Vec<String>` cannot be formatted with the default formatter
  |
  = help: the trait `std::fmt::Display` is not implemented for `Vec<String>`
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead

For more information about this error, try `rustc --explain E0277`.
error: could not compile `app` (bin "app") due to 1 previous error
```

- `quote_spanned!(name.span()=> ...)` is a span, then `=>`, then the tokens. There's no space before the `=>`, and the documentation says why: "The lack of space before the => should look jarring to Rust programmers and this is intentional."
- `name.span()` is `Spanned` again. `name` is the field's `Option<Ident>`, which is tokens too.
- `::std::format!`, its arguments and `self.` now have the span of `tags` in the struct. `#name` is interpolated, and keeps its own span, which is the same one. The documentation: "Any interpolated tokens preserve the Span information provided by their ToTokens implementation. Tokens that originate within the quote_spanned! invocation are spanned with the given span argument."
- The error now underlines `tags`, on the line that shows its type. There's no note about a derive macro: as far as rustc can tell, the tokens at fault are the user's.

syn's heapsize example (in Resources) does the same, with `quote_spanned!(f.span()=> &self.#name)`.

## #[describe(skip)]

A field that can't be described can be left out, with a helper attribute, `#[describe(skip)]`. Three changes to `lib.rs`: the derive declares the attribute, `expand` builds `parts` in a loop, and a new function, `skipped`, reads the attribute:

```console runnable
$ cd ../spans_macros
$ grep -n 'proc_macro_derive' src/lib.rs
8:#[proc_macro_derive(Describe, attributes(describe))]
$ sed -n '/^    let mut parts/,/^    }/p' src/lib.rs
    let mut parts = Vec::new();
    for field in &fields.named {
        if !skipped(field)? {
            parts.push(part(field));
        }
    }
$ sed -n '/^fn skipped/,$p' src/lib.rs
fn skipped(field: &Field) -> syn::Result<bool> {
    let mut skip = false;
    for attr in &field.attrs {
        if attr.path().is_ident("describe") {
            attr.parse_nested_meta(|meta| {
                if meta.path.is_ident("skip") {
                    skip = true;
                    Ok(())
                } else {
                    Err(meta.error("expected `skip`"))
                }
            })?;
        }
    }
    Ok(skip)
}
$ cd ../app
$ cat src/main.rs
use spans_macros::Describe;

#[derive(Describe)]
struct Post {
    title: String,
    #[describe(skip)]
    tags: Vec<String>,
    likes: u32,
}

fn main() {
    let post = Post {
        title: "Spans".to_string(),
        tags: vec!["rust".to_string(), "macros".to_string()],
        likes: 3,
    };
    println!("{}", post.describe());
    println!("{} tags", post.tags.len());
}
$ cargo run -q
Post { title: Spans, likes: 3 }
2 tags
```

- `attributes(describe)` in `#[proc_macro_derive]` lets fields carry `#[describe(...)]`, as in derive-macros.
- The loop pushes a part for each field that isn't skipped. `skipped(field)?` passes on an error from `skipped`, and `expand` returns it.
- `skipped` looks for an attribute whose path is `describe`, and reads what's inside its parentheses with `parse_nested_meta`. The closure runs once for each item, with `meta.path` its name.
- `skip` sets `skip`. Anything else is ``meta.error("expected `skip`")``. syn's documentation says where that error points: "The span of the resulting error will cover meta.path and everything that has been parsed so far since it."

`Post { title: Spans, likes: 3 }`: `tags` is left out, and `2 tags` shows it's still there.

## One error at a time

Two fields with wrong options, `hide` and `skp`:

```console runnable
$ cat src/main.rs
use spans_macros::Describe;

#[derive(Describe)]
struct Post {
    title: String,
    #[describe(hide)]
    tags: Vec<String>,
    #[describe(skp)]
    likes: u32,
}

fn main() {}
$ cargo build -q
error: expected `skip`
 --> app/src/main.rs:6:16
  |
6 |     #[describe(hide)]
  |                ^^^^

error: could not compile `app` (bin "app") due to 1 previous error
```

Only `hide` is reported, at the word itself, though `skp` is wrong too. The `?` after `skipped(field)` returned the first error, and `expand` never read the next field. Fixing `hide` and building again would show `skp`: one build per mistake.

## Every error at once

`syn::Error` can hold several. Its `combine` method: "Add another error message to self such that when to_compile_error() is called, both errors will be emitted together." Lines 38 to 52 of `lib.rs`, the loop that builds `parts`:

```console runnable
$ cd ../spans_macros
$ sed -n '38,52p' src/lib.rs
    let mut parts = Vec::new();
    let mut errors: Option<syn::Error> = None;
    for field in &fields.named {
        match skipped(field) {
            Ok(true) => {}
            Ok(false) => parts.push(part(field)),
            Err(error) => match &mut errors {
                Some(first) => first.combine(error),
                None => errors = Some(error),
            },
        }
    }
    if let Some(errors) = errors {
        return Err(errors);
    }
$ cd ../app
$ cargo build -q
error: expected `skip`
 --> app/src/main.rs:6:16
  |
6 |     #[describe(hide)]
  |                ^^^^

error: expected `skip`
 --> app/src/main.rs:8:16
  |
8 |     #[describe(skp)]
  |                ^^^

error: could not compile `app` (bin "app") due to 2 previous errors
```

- `errors` starts as `None`. The first error goes in as it is, and each one after it is combined into it with `first.combine(error)`.
- `match &mut errors` looks inside without moving it, so `Some(first)` is a `&mut syn::Error`, which `combine` needs.
- A field without an error goes on as before: skipped, or a part.
- After the loop, if there were errors, `expand` returns them all, as one `syn::Error`.

Both errors come out, each under its own word: "due to 2 previous errors".

## Spans and names: hygiene

A span isn't only a place. The "macro expansion information" in it decides what an identifier refers to. The Reference: "Procedural macros are unhygienic. This means they behave as if the output token stream was simply written inline to the code it’s next to."

`hashmap!` from function-like-macros shows what that means. Its code goes in a module, `src/hashmap.rs`, with the macro itself in `lib.rs`:

```console runnable
$ cd ../spans_macros
$ cat src/hashmap.rs
use proc_macro2::TokenStream;
use quote::quote;
use syn::parse::{Parse, ParseStream};
use syn::punctuated::Punctuated;
use syn::{Expr, Token};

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

/// The input of a `hashmap!`: entries with commas between them.
pub struct Entries(Punctuated<Entry, Token![,]>);

impl Parse for Entries {
    fn parse(input: ParseStream) -> syn::Result<Self> {
        Ok(Entries(Punctuated::parse_terminated(input)?))
    }
}

/// A block that makes the `HashMap`.
pub fn expand(entries: &Entries) -> TokenStream {
    let keys = entries.0.iter().map(|entry| &entry.key);
    let values = entries.0.iter().map(|entry| &entry.value);
    quote! {
        {
            let mut map = ::std::collections::HashMap::new();
            #(map.insert(#keys, #values);)*
            map
        }
    }
}
$ sed -n '1,3p' src/lib.rs
mod hashmap;

use proc_macro::TokenStream;
$ tail -n 6 src/lib.rs
/// `hashmap!(KEY => VALUE, ...)` makes a `HashMap` with those entries.
#[proc_macro]
pub fn hashmap(input: TokenStream) -> TokenStream {
    let entries = parse_macro_input!(input as hashmap::Entries);
    hashmap::expand(&entries).into()
}
$ cd ../app
$ cat src/main.rs
use spans_macros::hashmap;

fn main() {
    let map = vec![10, 20, 30];
    let sizes = hashmap!("map" => map.len());
    println!("{sizes:?}");
}
$ cargo run -q
warning: unused variable: `map`
 --> app/src/main.rs:4:9
  |
4 |     let map = vec![10, 20, 30];
  |         ^^^ help: if this is intentional, prefix it with an underscore: `_map`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

{"map": 0}
```

- `hashmap.rs` has function-like-macros' code. `Entries` wraps the `Punctuated` list in a type with a `Parse` impl, so that the macro can write `parse_macro_input!(input as hashmap::Entries)`, and `entries.0` is the list inside it.
- `mod hashmap;` goes at the top of `lib.rs`, and the macro at the bottom. The module and the function can both be called `hashmap`: Rust keeps the names of modules and of functions apart.
- In `main.rs`, the caller has a vector called `map`, and puts its length in the map.

The vector has 3 elements, and the map says `0`. The macro's block declares `let mut map`, and the caller's `map.len()` lands inside that block, after it. Both `map`s have call-site spans, so they're the same name in the same place, and the nearest one is the macro's, the `HashMap` being filled, which is empty when `map.len()` runs. rustc's warning agrees: the caller's `map` is never used.

## mixed_site

`proc_macro`'s `Span` has a second kind of span for this, `Span::mixed_site()`: "A span that represents macro_rules hygiene, and sometimes resolves at the macro definition site (local variables, labels, $crate) and sometimes at the macro call site (everything else). The span location is taken from the call-site." `expand` gives everything it writes that span, with `quote_spanned!`:

```console runnable
$ cd ../spans_macros
$ sed -n '1,2p' src/hashmap.rs
use proc_macro2::{Span, TokenStream};
use quote::quote_spanned;
$ sed -n '/^pub fn expand/,/^}/p' src/hashmap.rs
pub fn expand(entries: &Entries) -> TokenStream {
    let keys = entries.0.iter().map(|entry| &entry.key);
    let values = entries.0.iter().map(|entry| &entry.value);
    quote_spanned! {Span::mixed_site()=>
        {
            let mut map = ::std::collections::HashMap::new();
            #(map.insert(#keys, #values);)*
            map
        }
    }
}
$ cd ../app
$ cargo run -q
{"map": 3}
$ cargo expand -q main | sed -n '/let sizes/,/^    };/p'

    let sizes = {
        let mut map = ::std::collections::HashMap::new();
        map.insert("map", map.len());
        map
    };
```

- `quote_spanned! {Span::mixed_site()=>` replaces `quote! {`, and the imports change to match: `Span` from `proc_macro2`, and `quote_spanned` for `quote`.
- The macro's `map` is now a local variable with mixed-site hygiene, and resolves at the macro's definition: the caller's tokens can't see it. The keys and values are interpolated, so they keep the caller's spans, and the `map` in `map.len()` is the caller's vector. `{"map": 3}`.
- `::std::collections::HashMap` isn't a local variable, label or `$crate`, so it still resolves where the macro is called, as it did before.
- `cargo expand` prints the same text as it would have before the change: two `map`s, with nothing to tell them apart. Hygiene is in the spans, and spans don't show in text.

Call-site hygiene is right for names the caller is meant to use, like the method a derive adds. `proc_macro`'s documentation: "Identifiers created with this span will be resolved as if they were written directly at the macro call location (call-site hygiene) and other code at the macro call site will be able to refer to them as well." Mixed-site is right for a macro's own variables. A third kind, `Span::def_site()`, which resolves everything at the macro's definition, is nightly-only.

## New names: format_ident!

Describe adds a method with a fixed name. A macro that makes names from its input builds `Ident`s, and quote's `format_ident!` does that, with `format!`'s syntax. Its documentation: "Formatting macro for constructing Idents." `#[derive(IsVariant)]` gives an enum one method per variant, `is_` and the variant's name in snake case, in a module of its own:

```console runnable
$ cd ../spans_macros
$ cat src/is_variant.rs
use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use syn::{Data, DeriveInput};

/// `TimedOut` as `timed_out`.
fn snake_case(name: &str) -> String {
    let mut snake = String::new();
    for (i, c) in name.chars().enumerate() {
        if c.is_uppercase() && i > 0 {
            snake.push('_');
        }
        snake.extend(c.to_lowercase());
    }
    snake
}

/// An `impl` with an `is_` method for each variant.
pub fn expand(input: &DeriveInput) -> syn::Result<TokenStream> {
    let Data::Enum(data) = &input.data else {
        let message = "IsVariant needs an enum";
        return Err(syn::Error::new(input.ident.span(), message));
    };
    let name = &input.ident;
    let methods = data.variants.iter().map(|variant| {
        let variant_name = &variant.ident;
        let method = format_ident!("is_{}", snake_case(&variant_name.to_string()));
        quote! {
            pub fn #method(&self) -> bool {
                ::std::matches!(self, #name::#variant_name { .. })
            }
        }
    });
    Ok(quote! {
        impl #name {
            #(#methods)*
        }
    })
}
$ sed -n '1,3p' src/lib.rs
mod hashmap;
mod is_variant;

$ tail -n 9 src/lib.rs
/// `#[derive(IsVariant)]` on an enum gives it a method for each variant, `is_` and the variant's
/// name in snake case, which says whether the value is that variant.
#[proc_macro_derive(IsVariant)]
pub fn derive_is_variant(input: TokenStream) -> TokenStream {
    let input = parse_macro_input!(input as DeriveInput);
    is_variant::expand(&input)
        .unwrap_or_else(syn::Error::into_compile_error)
        .into()
}
$ cd ../app
$ cat src/main.rs
use spans_macros::IsVariant;

#[derive(IsVariant)]
enum Job {
    Queued,
    Running(u8),
    TimedOut { after: u32 },
}

fn main() {
    let jobs = [Job::Queued, Job::Running(40), Job::TimedOut { after: 30 }];
    for job in &jobs {
        let text = match job {
            Job::Queued => "queued".to_string(),
            Job::Running(percent) => format!("{percent}% done"),
            Job::TimedOut { after } => format!("timed out after {after}s"),
        };
        let kinds = (job.is_queued(), job.is_running(), job.is_timed_out());
        println!("{text}: {kinds:?}");
    }
}
$ cargo run -q
queued: (true, false, false)
40% done: (false, true, false)
timed out after 30s: (false, false, true)
$ cargo expand -q | sed -n '/^impl Job {/,/^}/p'

impl Job {
    pub fn is_queued(&self) -> bool {
        #[allow(non_exhaustive_omitted_patterns)]
        match self {
            Job::Queued { .. } => true,
            _ => false,
        }
    }
    pub fn is_running(&self) -> bool {
        #[allow(non_exhaustive_omitted_patterns)]
        match self {
            Job::Running { .. } => true,
            _ => false,
        }
    }
    pub fn is_timed_out(&self) -> bool {
        #[allow(non_exhaustive_omitted_patterns)]
        match self {
            Job::TimedOut { .. } => true,
            _ => false,
        }
    }
}
```

- `snake_case` puts a `_` before each uppercase letter but the first, and lowercases it: `TimedOut` is `timed_out`. `to_lowercase()` returns an iterator, since some characters lowercase to more than one, and `extend` adds them all.
- `format_ident!("is_{}", ...)` makes the `Ident` `is_timed_out`. It panics if the result isn't a valid identifier; `is_` and a variant's name always is one.
- The method's body is `matches!(self, Job::Running { .. })`. A pattern with `{ .. }` matches a variant of any kind, unit, tuple or struct, so one pattern serves all three.
- `lib.rs` gets `mod is_variant;` after `mod hashmap;`, and the derive at the end.
- `main`'s `match` reads each variant's data, so rustc doesn't warn about fields no code reads.

`cargo expand` shows the methods, with `matches!` expanded to a `match`. The `#[allow(non_exhaustive_omitted_patterns)]` comes from `matches!`'s own definition.

## Names a macro shares

Methods are items, not local variables, so mixed-site hygiene wouldn't hide them either: a derive's methods are the caller's to see, and to clash with. The Reference's advice for helper items a user isn't meant to call is "ensuring that generated functions have names that are unlikely to clash with other functions (like __internal_foo instead of foo)". For `is_running`, the name is the point. An `impl` of the user's own with the same method:

```console runnable
$ tail -n 6 src/main.rs

impl Job {
    fn is_running(&self) -> bool {
        true
    }
}
$ cargo build -q
error[E0592]: duplicate definitions with name `is_running`
  --> app/src/main.rs:3:10
   |
 3 | #[derive(IsVariant)]
   |          ^^^^^^^^^ duplicate definitions for `is_running`
...
24 |     fn is_running(&self) -> bool {
   |     ---------------------------- other definition for `is_running`
   |
   = note: this error originates in the derive macro `IsVariant` (in Nightly builds, run with -Z macro-backtrace for more info)

error[E0034]: multiple applicable items in scope
  --> app/src/main.rs:18:43
   |
18 |         let kinds = (job.is_queued(), job.is_running(), job.is_timed_out());
   |                                           ^^^^^^^^^^ multiple `is_running` found
   |
note: candidate #1 is defined in an impl for the type `Job`
  --> app/src/main.rs:3:10
   |
 3 | #[derive(IsVariant)]
   |          ^^^^^^^^^
note: candidate #2 is defined in an impl for the type `Job`
  --> app/src/main.rs:24:5
   |
24 |     fn is_running(&self) -> bool {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   = note: this error originates in the derive macro `IsVariant` (in Nightly builds, run with -Z macro-backtrace for more info)

Some errors have detailed explanations: E0034, E0592.
For more information about an error, try `rustc --explain E0034`.
error: could not compile `app` (bin "app") due to 2 previous errors
```

- E0592, "duplicate definitions with name `is_running`": the derive's, and the user's.
- E0034: the call `job.is_running()` finds two methods and can't choose.
- Both errors show the derive's method at `IsVariant`: its tokens came from `quote!`, with call-site spans.

## A name's span

`format_ident!`'s documentation says where its result's span comes from: "The Span of the first Ident argument is used as the span of the final identifier, falling back to Span::call_site when no identifiers are provided." `snake_case(...)` is a `String`, so `is_running` has a call-site span. A call with an argument it doesn't take shows that span; the `sed` also deletes the user's `impl` (`/^impl Job {/,$d` deletes from that line to the end of the file):

```console runnable
$ sed -i -e '/^impl Job {/,$d' -e 's/job.is_running()/job.is_running(true)/' src/main.rs
$ cargo build -q
error[E0061]: this method takes 0 arguments but 1 argument was supplied
  --> app/src/main.rs:18:43
   |
18 |         let kinds = (job.is_queued(), job.is_running(true), job.is_timed_out());
   |                                           ^^^^^^^^^^ ---- unexpected argument of type `bool`
   |
note: method defined here
  --> app/src/main.rs:3:10
   |
 3 | #[derive(IsVariant)]
   |          ^^^^^^^^^
   = note: this error originates in the derive macro `IsVariant` (in Nightly builds, run with -Z macro-backtrace for more info)
help: remove the extra argument
   |
18 -         let kinds = (job.is_queued(), job.is_running(true), job.is_timed_out());
18 +         let kinds = (job.is_queued(), job.is_running(), job.is_timed_out());
   |

For more information about this error, try `rustc --explain E0061`.
error: could not compile `app` (bin "app") due to 1 previous error
```

E0061 points at the call, and its note, "method defined here", at `IsVariant`.

The `span` argument sets the span: "Alternatively, the span can be overridden by passing the span named argument." Each method gets the span of its variant's name:

```console runnable
$ cd ../spans_macros
$ grep -n -A1 'let snake' src/is_variant.rs
26:        let snake = snake_case(&variant_name.to_string());
27-        let method = format_ident!("is_{}", snake, span = variant_name.span());
$ cd ../app
$ cargo build -q
error[E0061]: this method takes 0 arguments but 1 argument was supplied
  --> app/src/main.rs:18:43
   |
18 |         let kinds = (job.is_queued(), job.is_running(true), job.is_timed_out());
   |                                           ^^^^^^^^^^ ---- unexpected argument of type `bool`
   |
note: method defined here
  --> app/src/main.rs:6:5
   |
 6 |     Running(u8),
   |     ^^^^^^^
help: remove the extra argument
   |
18 -         let kinds = (job.is_queued(), job.is_running(true), job.is_timed_out());
18 +         let kinds = (job.is_queued(), job.is_running(), job.is_timed_out());
   |

For more information about this error, try `rustc --explain E0061`.
error: could not compile `app` (bin "app") due to 1 previous error
```

The note now points at `Running`, the variant that `is_running` is about. The rest of the method, `pub fn` and its body, still has call-site spans; only the name changed.

## The rules so far

- An error about the input: a `syn::Error` at the tokens at fault, with `new` and a token's span, or `new_spanned` for a node of several tokens.
- Several errors: `combine`, so that one build shows them all.
- An error the compiler will find in the code a macro writes: `quote_spanned!` with the span of the input that code came from.
- A macro's own local variables: `Span::mixed_site()`. Names the caller uses: call-site spans, or the span of the input they're named after.

testing-macros pins this down with tests, including tests that a macro's errors stay what they are.

## Check yourself

```quiz
id: call-site
question: "A derive returns `syn::Error::new(Span::call_site(), \"...\")` as a `compile_error!`. Where does the error point?"
options:
  - text: "At the macro's name in `#[derive(...)]`"
    correct: true
  - text: "At the first line of the struct"
    why: "That's the input's span. `Span::call_site()` is \"The span of the invocation of the current procedural macro.\""
  - text: "At the line in the macro's own crate that made the error"
    why: "rustc reports errors in the user's code. \"Describe needs a struct\" pointed at `Describe` in `app/src/main.rs`."
explain: "It says what's wrong, but not where in the struct: the reason to give errors the input's spans."
```

```quiz
id: into-compile-error
question: "Why does `derive_describe` call `unwrap_or_else(syn::Error::into_compile_error)` and not `to_compile_error`?"
options:
  - text: "`unwrap_or_else` hands the error to its function by value, and `into_compile_error` takes it by value"
    correct: true
  - text: "`to_compile_error` only works while parsing"
    why: "Both work at any time, and turn the error into the same `compile_error!`; they differ in taking `&self` or `self`."
  - text: "`into_compile_error` also converts to `proc_macro::TokenStream`"
    why: "Both return `proc_macro2::TokenStream`. The `.into()` after it converts."
explain: "With `to_compile_error`, the call would be `unwrap_or_else(|error| error.to_compile_error())`."
```

```quiz
id: first-token
question: "`syn::Error::new(input.generics.span(), message)` underlined only the `<` of `Labeled<T>`. Why?"
options:
  - text: "On stable Rust, `Spanned::span` returns the span of the node's first token, since joining spans is nightly-only"
    correct: true
  - text: "`input.generics` only holds the `<`"
    why: "It holds `<T>`: `new_spanned(&input.generics, ...)` underlined all three tokens."
  - text: "rustc underlines one token per error"
    why: "`(i32, i32)` was underlined whole, and so was `<T>` with `new_spanned`."
explain: "syn: \"When not using a nightly compiler, only the span of the first token of the syntax tree node is returned.\""
```

```quiz
id: new-spanned
question: "How does `syn::Error::new_spanned(&input.generics, message)` underline all of `<T>` on stable Rust?"
options:
  - text: "It keeps the spans of the node's first and last tokens, and its `compile_error!` starts at one and ends at the other"
    correct: true
  - text: "It calls `Span::join`"
    why: "`join` is nightly-only. syn recommends `new_spanned` because it works \"without needing the unstable join\"."
  - text: "It copies the node's tokens into the error message"
    why: "The message is the `message` argument. The node only gives the error its spans."
explain: "It takes the node itself, not a span, which is why it can see both ends."
```

```quiz
id: one-error
question: "Two fields had wrong options, `hide` and `skp`, and the build reported only `hide`. Why?"
options:
  - text: "The `?` after `skipped(field)` returned the first error, and `expand` stopped before the next field"
    correct: true
  - text: "rustc reports one error per derive"
    why: "After `combine`, the same derive gave two errors in one build."
  - text: "`parse_nested_meta` stops at the first bad attribute in a struct"
    why: "It reads one attribute. The loop over the fields is `expand`'s, and `?` left it."
explain: "`combine` collects the errors instead, so that one build shows all of them."
```

```quiz
id: generated-error
question: "Before `quote_spanned!`, why did \"`Vec<String>` doesn't implement `std::fmt::Display`\" point at `Describe` rather than at `tags`?"
options:
  - text: "The `format!` call that needs `Display` was written by `quote!`, which gives its tokens `Span::call_site()`"
    correct: true
  - text: "Describe checks every field's type for `Display`"
    why: "The macro never looks at the types. The type checker found the error, after the macro had run."
  - text: "rustc always reports type errors in macro output at the macro"
    why: "After the change to `quote_spanned!`, the same error pointed at `tags`."
explain: "The error is reported at the span of the tokens at fault, wherever they came from."
```

```quiz
id: interpolated
question: "In `quote_spanned!(name.span()=> ::std::format!(\"{}: {}\", ::std::stringify!(#name), self.#name))`, which tokens get `name.span()`?"
options:
  - text: "Every token written in the macro call: `::std::format!`, its string, `self`, the dots and the commas. `#name` keeps its own span"
    correct: true
  - text: "Only `#name`"
    why: "Interpolated tokens keep the span from their `ToTokens`. The span argument is for the rest."
  - text: "All of them, `#name` too, which is why the span must be the name's"
    why: "quote: \"Any interpolated tokens preserve the Span information provided by their ToTokens implementation.\""
explain: "`#name`'s own span is also the field name's, so the whole argument is in one place."
```

```quiz
id: call-site-map
question: "`let map = vec![10, 20, 30];` then `hashmap!(\"map\" => map.len())` gave `{\"map\": 0}`. Why 0?"
options:
  - text: "The macro's `let mut map` has a call-site span, so the caller's `map.len()` inside the block means the macro's empty `HashMap`"
    correct: true
  - text: "`map.len()` runs before the vector is made"
    why: "The vector is made on the line before. rustc warned that it's never used: nothing reads it."
  - text: "`hashmap!` evaluates its values after the map is returned"
    why: "Each value is evaluated in its `map.insert(...)`, inside the block, while the map is still empty."
explain: "The Reference: procedural macros \"behave as if the output token stream was simply written inline to the code it’s next to.\""
```

```quiz
id: mixed-site
question: "Under `Span::mixed_site()`, which names in the macro's output resolve at the macro's definition rather than where it's called?"
options:
  - text: "Local variables, labels and `$crate`"
    correct: true
  - text: "Every name"
    why: "That's `Span::def_site()`, which is nightly-only. With `mixed_site`, `::std::collections::HashMap` still resolved at the call site."
  - text: "None: it only changes where errors point"
    why: "It changed what `map` in `map.len()` meant: `{\"map\": 0}` became `{\"map\": 3}`."
explain: "Everything else resolves at the call site, which is why the methods a derive adds can still clash with the user's."
```

```quiz
id: ident-span
question: "`format_ident!(\"is_{}\", snake)`, with `snake` a `String`: what's the new identifier's span?"
options:
  - text: "`Span::call_site()`, since none of the arguments is an `Ident`"
    correct: true
  - text: "The span of the variant it was made from"
    why: "The macro can't know that: `snake` is a `String`. \"method defined here\" pointed at `IsVariant` until `span = variant_name.span()` was added."
  - text: "It has none until `quote!` gives it one"
    why: "Every `Ident` has a span. `quote!` keeps an interpolated token's span."
explain: "\"The Span of the first Ident argument is used as the span of the final identifier, falling back to Span::call_site when no identifiers are provided.\""
```

```command
id: explain-error
question: "rustc said to try `rustc --explain` for its error codes. Show the explanation of E0592, the duplicate definitions error."
accept: [rustc --explain E0592]
pattern: '^rustc --explain E0592$'
placeholder: rustc …
```

```command
id: delete-to-end
question: "In `app`, delete every line of `src/main.rs` from the line `impl Job {` to the end of the file, with `sed`, in place."
accept: ["sed -i '/^impl Job {/,$d' src/main.rs"]
pattern: '^sed -i ''/\^?impl Job \{/,\$d'' src/main\.rs$'
placeholder: sed -i …
```

## Practice

```task
id: getters
title: Errors where they belong
goal: |
  `~/lab/getters` has a derive, `Getters`, that gives a struct a method for each field, returning a reference to it. `#[getter(name = "NAME")]` names the method, and `#[getter(skip)]` leaves the field out. It works, but every error it gives points at `#[derive(Getters)]`, and some are worse.

  Make each error point at the tokens at fault:

  - on an enum, `Getters needs a struct` at the `enum` keyword; on a tuple struct, `Getters needs named fields` at its parenthesized fields;
  - an option that isn't `skip` or `name` is `unknown getter option` at that option's name, and every such option in the struct is reported in one build;
  - a `name` that isn't an identifier, like `name = "2nd"`, is an error at the string, not a panic.

  The checks compare where the errors are (each one's line and column in the test file), so the messages are yours to keep or improve.
hints:
  - "`data.enum_token.span` is the `enum` keyword's span. A tuple struct's fields are one group, and `data.fields.span()`, with `syn::spanned::Spanned`, is the span of the whole group."
  - "`meta.error(...)` makes an error at the option's name. Report all of them with an `Option<syn::Error>` that each error is `combine`d into, and `continue` past a field whose options failed."
  - "`format_ident!` panics on a string that isn't an identifier. `LitStr::parse::<Ident>()` parses the string's content instead, and its error, and the `Ident` it returns, have the string's span."
folder: /home/learner/lab/getters
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/getters/Cargo.toml ]; then
    macros /home/learner/lab/getters 'proc-macro2 = "1"
  quote = "1"
  syn = "3"'
    cat > /home/learner/lab/getters/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use proc_macro2::Span;
  use quote::{format_ident, quote};
  use syn::{Data, DeriveInput, Field, Fields, LitStr, parse_macro_input};

  /// The options of a field's `#[getter(...)]`.
  struct Options {
      skip: bool,
      name: Option<LitStr>,
  }

  /// Reads a field's `#[getter(skip)]` and `#[getter(name = "NAME")]`.
  fn options(field: &Field) -> syn::Result<Options> {
      let mut options = Options {
          skip: false,
          name: None,
      };
      for attr in &field.attrs {
          if attr.path().is_ident("getter") {
              attr.parse_nested_meta(|meta| {
                  if meta.path.is_ident("skip") {
                      options.skip = true;
                      Ok(())
                  } else if meta.path.is_ident("name") {
                      options.name = Some(meta.value()?.parse()?);
                      Ok(())
                  } else {
                      Err(syn::Error::new(Span::call_site(), "unknown getter option"))
                  }
              })?;
          }
      }
      Ok(options)
  }

  /// `#[derive(Getters)]` gives a struct with named fields a method for each field that returns a
  /// reference to it, named after the field or after its `#[getter(name = "NAME")]`. A field with
  /// `#[getter(skip)]` gets none.
  #[proc_macro_derive(Getters, attributes(getter))]
  pub fn derive_getters(input: TokenStream) -> TokenStream {
      let input = parse_macro_input!(input as DeriveInput);
      expand(&input)
          .unwrap_or_else(syn::Error::into_compile_error)
          .into()
  }

  /// The `impl` with the getters, or the reason there can't be one.
  fn expand(input: &DeriveInput) -> syn::Result<proc_macro2::TokenStream> {
      let Data::Struct(data) = &input.data else {
          let message = "Getters needs a struct";
          return Err(syn::Error::new(Span::call_site(), message));
      };
      let Fields::Named(fields) = &data.fields else {
          let message = "Getters needs named fields";
          return Err(syn::Error::new(Span::call_site(), message));
      };
      let mut getters = Vec::new();
      for field in &fields.named {
          let options = options(field)?;
          if options.skip {
              continue;
          }
          let field_name = field.ident.as_ref().unwrap();
          let ty = &field.ty;
          let method = match &options.name {
              Some(name) => format_ident!("{}", name.value()),
              None => field_name.clone(),
          };
          getters.push(quote! {
              pub fn #method(&self) -> &#ty {
                  &self.#field_name
              }
          });
      }
      let name = &input.ident;
      let (impl_generics, ty_generics, where_clause) = input.generics.split_for_impl();
      Ok(quote! {
          impl #impl_generics #name #ty_generics #where_clause {
              #(#getters)*
          }
      })
  }
  RS
  fi
checks:
  - name: Getters, names and skips still work
    run: |
      sy-test /home/learner/lab/getters <<'RS'
      use getters::Getters;

      #[derive(Getters)]
      struct Post {
          title: String,
          #[getter(name = "like_count")]
          likes: u32,
          #[getter(skip)]
          draft: bool,
      }

      #[derive(Getters)]
      struct Wrapper<T: Clone> {
          inner: T,
      }

      impl Post {
          // a getter named `draft` would be a second definition
          fn draft(&self) -> bool {
              !self.draft
          }
      }

      #[test]
      fn getters() {
          let post = Post {
              title: "Spans".to_string(),
              likes: 3,
              draft: true,
          };
          assert_eq!(post.title(), "Spans");
          assert_eq!(*post.like_count(), 3);
          assert!(!post.draft());
          let wrapper = Wrapper { inner: vec![1, 2] };
          assert_eq!(wrapper.inner(), &vec![1, 2]);
      }
      RS
    expect: ok
    timeout: 120
  - name: An enum and a tuple struct are errors at the enum keyword and the fields
    run: |
      sy-test /home/learner/lab/getters <<'RS' | grep -o 'rs:[0-9]*:[0-9]*' | paste -sd ' '
      use getters::Getters;

      #[derive(Getters)]
      enum Shape {
          Circle(f64),
      }

      #[derive(Getters)]
      struct Pair(i32, i32);
      RS
    expect: "rs:4:1 rs:9:12"
    timeout: 120
  - name: Every unknown option is an error at its name, in one build
    run: |
      sy-test /home/learner/lab/getters <<'RS' | grep -o 'rs:[0-9]*:[0-9]*' | paste -sd ' '
      use getters::Getters;

      #[derive(Getters)]
      struct Post {
          #[getter(hide)]
          title: String,
          #[getter(skip, rnme = "count")]
          likes: u32,
      }
      RS
    expect: "rs:5:14 rs:7:20"
    timeout: 120
  - name: A name that isn't an identifier is an error at the string
    run: |
      sy-test /home/learner/lab/getters <<'RS' | grep -o 'rs:[0-9]*:[0-9]*' | paste -sd ' '
      use getters::Getters;

      #[derive(Getters)]
      struct Post {
          #[getter(name = "2nd")]
          title: String,
      }
      RS
    expect: "rs:5:21"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/getters
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/getters
  cat > src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::spanned::Spanned;
  use syn::{Data, DeriveInput, Field, Fields, Ident, LitStr, parse_macro_input};

  /// The options of a field's `#[getter(...)]`.
  struct Options {
      skip: bool,
      name: Option<Ident>,
  }

  /// Reads a field's `#[getter(skip)]` and `#[getter(name = "NAME")]`.
  fn options(field: &Field) -> syn::Result<Options> {
      let mut options = Options {
          skip: false,
          name: None,
      };
      for attr in &field.attrs {
          if attr.path().is_ident("getter") {
              attr.parse_nested_meta(|meta| {
                  if meta.path.is_ident("skip") {
                      options.skip = true;
                      Ok(())
                  } else if meta.path.is_ident("name") {
                      let name: LitStr = meta.value()?.parse()?;
                      // the Ident, or the error, has the string's span
                      options.name = Some(name.parse()?);
                      Ok(())
                  } else {
                      Err(meta.error("unknown getter option"))
                  }
              })?;
          }
      }
      Ok(options)
  }

  /// `#[derive(Getters)]` gives a struct with named fields a method for each field that returns a
  /// reference to it, named after the field or after its `#[getter(name = "NAME")]`. A field with
  /// `#[getter(skip)]` gets none.
  #[proc_macro_derive(Getters, attributes(getter))]
  pub fn derive_getters(input: TokenStream) -> TokenStream {
      let input = parse_macro_input!(input as DeriveInput);
      expand(&input)
          .unwrap_or_else(syn::Error::into_compile_error)
          .into()
  }

  /// The `impl` with the getters, or the reason there can't be one.
  fn expand(input: &DeriveInput) -> syn::Result<proc_macro2::TokenStream> {
      let data = match &input.data {
          Data::Struct(data) => data,
          Data::Enum(data) => {
              let message = "Getters needs a struct";
              return Err(syn::Error::new(data.enum_token.span, message));
          }
          Data::Union(data) => {
              let message = "Getters needs a struct";
              return Err(syn::Error::new(data.union_token.span, message));
          }
      };
      let Fields::Named(fields) = &data.fields else {
          let message = "Getters needs named fields";
          return Err(syn::Error::new(data.fields.span(), message));
      };
      let mut getters = Vec::new();
      let mut errors: Option<syn::Error> = None;
      for field in &fields.named {
          let options = match options(field) {
              Ok(options) => options,
              Err(error) => {
                  match &mut errors {
                      Some(first) => first.combine(error),
                      None => errors = Some(error),
                  }
                  continue;
              }
          };
          if options.skip {
              continue;
          }
          let field_name = field.ident.as_ref().unwrap();
          let ty = &field.ty;
          let method = options.name.unwrap_or_else(|| field_name.clone());
          getters.push(quote! {
              pub fn #method(&self) -> &#ty {
                  &self.#field_name
              }
          });
      }
      if let Some(errors) = errors {
          return Err(errors);
      }
      let name = &input.ident;
      let (impl_generics, ty_generics, where_clause) = input.generics.split_for_impl();
      Ok(quote! {
          impl #impl_generics #name #ty_generics #where_clause {
              #(#getters)*
          }
      })
  }
  RS
  cargo build
```

```task
id: total
title: The field at fault
goal: |
  `~/lab/total` has a derive, `Total`, that gives a struct a method, `total`, adding up its fields as `f64`s, each converted with `f64::from`. A field whose type has no such conversion, a `u64` for one, is a compile error, and the error points at `#[derive(Total)]`, whichever field it is.

  Make the error for each such field point at that field's line, the line that shows its name and type. `total` must work as it does now, for any number of fields, none included.
hints:
  - "The error is the compiler's, in the code the macro writes, so the fix is in the tokens' spans: `quote_spanned!` instead of `quote!` for each field's term."
  - "Give every token of the term the same span, the field name's: `quote_spanned!(name.span()=> ...)`, with `syn::spanned::Spanned` in scope for `.span()` on the `Option<Ident>`."
folder: /home/learner/lab/total
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/total/Cargo.toml ]; then
    macros /home/learner/lab/total 'proc-macro2 = "1"
  quote = "1"
  syn = "3"'
    cat > /home/learner/lab/total/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use proc_macro2::Span;
  use quote::quote;
  use syn::{Data, DeriveInput, Fields, parse_macro_input};

  /// `#[derive(Total)]` gives a struct with named fields a method, `total`, that adds up its fields
  /// as `f64`s, each converted with `f64::from`.
  #[proc_macro_derive(Total)]
  pub fn derive_total(input: TokenStream) -> TokenStream {
      let input = parse_macro_input!(input as DeriveInput);
      expand(&input)
          .unwrap_or_else(syn::Error::into_compile_error)
          .into()
  }

  /// The `impl` with `total`, or the reason there can't be one.
  fn expand(input: &DeriveInput) -> syn::Result<proc_macro2::TokenStream> {
      let Data::Struct(data) = &input.data else {
          let message = "Total needs a struct";
          return Err(syn::Error::new(Span::call_site(), message));
      };
      let Fields::Named(fields) = &data.fields else {
          let message = "Total needs named fields";
          return Err(syn::Error::new(Span::call_site(), message));
      };
      let terms = fields.named.iter().map(|field| {
          let name = &field.ident;
          quote!(f64::from(self.#name))
      });
      let name = &input.ident;
      Ok(quote! {
          impl #name {
              pub fn total(&self) -> f64 {
                  0.0 #(+ #terms)*
              }
          }
      })
  }
  RS
  fi
checks:
  - name: total adds up the fields
    run: |
      sy-test /home/learner/lab/total <<'RS'
      use total::Total;

      #[derive(Total)]
      struct Order {
          items: u8,
          shipping: f32,
          discount: i32,
          tax: f64,
      }

      #[derive(Total)]
      struct Empty {}

      #[test]
      fn totals() {
          let order = Order {
              items: 3,
              shipping: 4.5,
              discount: -2,
              tax: 0.25,
          };
          assert_eq!(order.total(), 5.75);
          assert_eq!(Empty {}.total(), 0.0);
      }
      RS
    expect: ok
    timeout: 120
  - name: Each field that has no conversion is an error on its own line
    run: |
      sy-test /home/learner/lab/total <<'RS' | grep -o 'rs:[0-9]*' | uniq | paste -sd ' '
      use total::Total;

      #[derive(Total)]
      struct Stats {
          visits: u32,
          bytes: u64,
          ratio: f32,
          delta: i64,
      }
      RS
    expect: "rs:6 rs:8"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/total
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/total
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  old = "        quote!(f64::from(self.#name))\n"
  assert t.count(old) == 1
  t = t.replace(old, "        quote_spanned!(name.span()=> f64::from(self.#name))\n")
  old = "use quote::quote;\nuse syn::{"
  assert t.count(old) == 1
  t = t.replace(old, "use quote::{quote, quote_spanned};\nuse syn::spanned::Spanned;\nuse syn::{")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: max
title: Variables of its own
goal: |
  `~/lab/max` has a function-like macro, `max!`, that's the largest of its values: `max!(3, 9, 4)` is `9`. It evaluates each value once, in order, keeping the largest so far in a variable of its own, `max`, and each new value in another, `value`.

  It goes wrong when the caller's values use variables with those names: with `let max = 10;` and `let value = 20;`, `max!(max, 5, value)` should be `20`, and isn't.

  Make the macro's two variables its own, so that a caller's `max` and `value` mean the caller's. Everything else stays: each value evaluated once, in order, any type that `>` compares, and `max!()` the compile error `max! needs at least one value`.
hints:
  - "`Span::mixed_site()` gives local variables the hygiene of `macro_rules!`: they resolve at the macro's definition, out of the caller's reach."
  - "`quote_spanned! {Span::mixed_site()=> ...}` gives every token the macro writes that span. The values are interpolated, so they keep the caller's spans."
folder: /home/learner/lab/max
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/max/Cargo.toml ]; then
    macros /home/learner/lab/max 'proc-macro2 = "1"
  quote = "1"
  syn = { version = "3", features = ["full"] }'
    cat > /home/learner/lab/max/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use proc_macro2::Span;
  use quote::quote;
  use syn::punctuated::Punctuated;
  use syn::{Expr, Token, parse_macro_input};

  /// `max!(EXPR, ...)` is the largest of its values, compared with `>`. Each value is evaluated once,
  /// in order.
  #[proc_macro]
  pub fn max(input: TokenStream) -> TokenStream {
      let parser = Punctuated::<Expr, Token![,]>::parse_terminated;
      let values = parse_macro_input!(input with parser);
      let mut values = values.into_iter();
      let Some(first) = values.next() else {
          let message = "max! needs at least one value";
          return syn::Error::new(Span::call_site(), message)
              .into_compile_error()
              .into();
      };
      quote! {
          {
              let mut max = #first;
              #(
                  let value = #values;
                  if value > max {
                      max = value;
                  }
              )*
              max
          }
      }
      .into()
  }
  RS
  fi
checks:
  - name: The largest value, each evaluated once
    run: |
      sy-test /home/learner/lab/max <<'RS'
      use max::max;

      #[test]
      fn largest() {
          assert_eq!(max!(3, 9, 4), 9);
          assert_eq!(max!(7), 7);
          assert_eq!(max!(2.5, -1.0, 2.75,), 2.75);
          assert_eq!(max!("pear", "apple", "plum"), "plum");
      }

      #[test]
      fn once_each() {
          let mut calls = Vec::new();
          let mut next = |n: i32| {
              calls.push(n);
              n
          };
          assert_eq!(max!(next(1), next(5), next(3)), 5);
          assert_eq!(calls, [1, 5, 3]);
      }
      RS
    expect: ok
    timeout: 120
  - name: A caller's max and value are the caller's
    run: |
      sy-test /home/learner/lab/max <<'RS'
      use max::max;

      #[test]
      fn callers_names() {
          let max = 10;
          let value = 20;
          assert_eq!(max!(max, 5, value), 20);
          assert_eq!(max!(1, max), 10);
      }
      RS
    expect: ok
    timeout: 120
  - name: No values is the error
    run: |
      sy-test /home/learner/lab/max <<'RS' | grep -o -m 1 'error: max!.*'
      use max::max;

      #[test]
      fn none() {
          let _: i32 = max!();
      }
      RS
    expect: "error: max! needs at least one value"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/max
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/max
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  old = "    quote! {\n        {\n            let mut max"
  assert t.count(old) == 1
  t = t.replace(old, "    quote_spanned! {Span::mixed_site()=>\n        {\n            let mut max")
  old = "use quote::quote;\n"
  assert t.count(old) == 1
  t = t.replace(old, "use quote::quote_spanned;\n")
  open(p, "w").write(t)
  PY
  cargo build
```
