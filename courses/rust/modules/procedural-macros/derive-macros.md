---
id: derive-macros
title: "Derive macros"
summary: "A derive macro reads a struct, enum or union and writes code that goes next to it, most often an `impl`. This lesson builds the Book's `HelloMacro` in a workspace, `~/lab/hello`, with `syn` to parse the type and `quote` to write the impl. Then it grows a second derive, `Describe`, that walks a struct's fields, named or numbered: it learns to name its trait so the user's imports don't matter, to carry the type's generics into the impl with the bounds it needs, to report an error the `syn` way, and to read a helper attribute, `#[describe(skip)]`. Last, the trait's crate re-exports the derives, so one dependency brings both."
minutes: 45
objectives:
  - "Write a derive macro with `#[proc_macro_derive]` that parses its input into a `syn::DeriveInput` and returns an impl built with `quote!`"
  - "Read a `DeriveInput`: its name, generics, attributes and its data, a struct's fields named, numbered or none"
  - "Write paths in the generated code that work whatever the user imported, and carry the type's generics into the impl with `split_for_impl`, adding bounds with `parse_quote!`"
  - "Generate code per field with `quote!`'s repetition and `Fields::members`, and report an unsupported input with `syn::Error`"
  - "Declare a helper attribute with `attributes(...)` and read it with `parse_nested_meta`, and re-export the derives from the trait's crate"
sources:
  - title: "The Rust Programming Language, Macros"
    url: https://doc.rust-lang.org/book/ch20-05-macros.html
  - title: "The Rust Reference, Procedural Macros"
    url: https://doc.rust-lang.org/reference/procedural-macros.html
  - title: "syn, Struct DeriveInput"
    url: https://docs.rs/syn/latest/syn/struct.DeriveInput.html
  - title: "syn, Struct Generics"
    url: https://docs.rs/syn/latest/syn/struct.Generics.html
  - title: "syn, Enum Fields"
    url: https://docs.rs/syn/latest/syn/enum.Fields.html
  - title: "syn, Struct Attribute"
    url: https://docs.rs/syn/latest/syn/struct.Attribute.html
  - title: "syn, Struct Error"
    url: https://docs.rs/syn/latest/syn/struct.Error.html
  - title: "quote, Macro quote"
    url: https://docs.rs/quote/latest/quote/macro.quote.html
resources:
  - title: "syn's heapsize example"
    url: https://github.com/dtolnay/syn/tree/master/examples/heapsize
    kind: guide
    note: "A complete derive macro: bounds on every type parameter, named and numbered fields, and spans that point an error at the field that caused it."
  - title: "syn 3.0.0 release notes"
    url: https://github.com/dtolnay/syn/releases/tag/3.0.0
    kind: reference
    note: "What changed in the syntax tree from syn 2, which the Book's listings use."
---

## Code next to a type

`#[derive(Debug)]` on a struct gives it an `impl Debug` that nobody typed. A derive macro is a procedural macro that does the same for a trait of your own. The Reference says what goes in and what comes out: "The input TokenStream is the token stream of the item to which the derive attribute is applied. The output TokenStream must be a (possibly empty) set of items. These items are appended following the input item within the same module or block."

So a derive never changes the type it's on. It reads the type, and adds items after it, usually one `impl`.

Reading a type from raw tokens means parsing Rust, which is the job of two crates that nearly every procedural macro uses. The Book: "The syn crate parses Rust code from a string into a data structure that we can perform operations on. The quote crate turns syn data structures back into Rust code."

## The Book's HelloMacro

The Book's example is a trait, `HelloMacro`, and a derive for it that writes an impl printing the type's name. It takes three crates: the trait's, the derive's, and a program that uses both. A workspace in `~/lab/hello` holds them:

```console runnable
$ mkdir ~/lab/hello
$ cd ~/lab/hello
$ cat Cargo.toml
[workspace]
resolver = "3"
members = []
$ cargo new --lib hello_macro
    Creating library `hello_macro` package
      Adding `hello_macro` as member of workspace at `/home/learner/lab/hello`
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo new --lib hello_macro_derive
    Creating library `hello_macro_derive` package
      Adding `hello_macro_derive` as member of workspace at `/home/learner/lab/hello`
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo new pancakes
    Creating binary (application) `pancakes` package
      Adding `pancakes` as member of workspace at `/home/learner/lab/hello`
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

- `hello_macro` will hold the trait, `hello_macro_derive` the derive macro, and `pancakes` the program. The names follow the Book's convention: "For a crate named foo, a custom derive procedural macro crate is called foo_derive."
- The Book nests `hello_macro_derive` inside `hello_macro`'s folder and makes `pancakes` elsewhere. Side by side in one workspace they're the same three crates, with one `target` and one `Cargo.lock`.

The trait has one associated function, with no `self`:

```console runnable
$ cd hello_macro
$ cat src/lib.rs
pub trait HelloMacro {
    fn hello_macro();
}
```

The derive crate is a proc-macro crate, as in proc-macro-crates, and depends on `syn` and `quote`:

```console runnable
$ cd ../hello_macro_derive
$ cat Cargo.toml
[package]
name = "hello_macro_derive"
version = "0.1.0"
edition = "2024"

[lib]
proc-macro = true

[dependencies]
$ cargo add syn quote
    Updating crates.io index
      Adding syn v3.0.9 to dependencies
             Features:
             + clone-impls
             + derive
             + parsing
             + printing
             + proc-macro
             - extra-traits
             - fold
             - full
             - test
             - visit
             - visit-mut
      Adding quote v1.0.47 to dependencies
             Features:
             + proc-macro
    Updating crates.io index
     Locking 4 packages to highest Rust 1.99.0 compatible versions
$ cat Cargo.toml
[package]
name = "hello_macro_derive"
version = "0.1.0"
edition = "2024"

[lib]
proc-macro = true

[dependencies]
quote = "1.0.47"
syn = "3.0.9"
```

- `cargo add syn quote` takes the newest versions, `syn v3.0.9` and `quote v1.0.47`. The Book's listing asks for `syn = "2.0"`. syn 3.0.0 came out in July 2026, with changes to the syntax tree that this lesson's code doesn't touch; the Book's code builds with either.
- syn's `Features` are parts of the crate you choose. `+` marks the ones on by default: `derive` (the types a derive macro reads, `DeriveInput` among them), `parsing` (turning tokens into those types), `printing` (turning them back into tokens, which `quote` uses), `proc-macro` (converting to and from the compiler's `TokenStream`) and `clone-impls`.
- `-` marks the ones off. `full` adds the rest of the language, functions and expressions among them, which attribute-macros needs. `extra-traits` adds `Debug`, `Eq` and `Hash` to the syntax tree, which the next sections use. `fold`, `visit` and `visit-mut` walk a syntax tree. Each feature is more code to compile, so syn compiles only what's asked for.
- `Locking 4 packages`: `syn`, `quote`, and what they need, `proc-macro2` and `unicode-ident`.

The Book's derive, Listing 20-42:

```console runnable
$ cat src/lib.rs
use proc_macro::TokenStream;
use quote::quote;

#[proc_macro_derive(HelloMacro)]
pub fn hello_macro_derive(input: TokenStream) -> TokenStream {
    // Construct a representation of Rust code as a syntax tree
    // that we can manipulate.
    let ast = syn::parse(input).unwrap();

    // Build the trait implementation.
    impl_hello_macro(&ast)
}

fn impl_hello_macro(ast: &syn::DeriveInput) -> TokenStream {
    let name = &ast.ident;
    let generated = quote! {
        impl HelloMacro for #name {
            fn hello_macro() {
                println!("Hello, Macro! My name is {}!", stringify!(#name));
            }
        }
    };
    generated.into()
}
$ cargo build
   Compiling proc-macro2 v1.0.107
   Compiling quote v1.0.47
   Compiling unicode-ident v1.0.27
   Compiling syn v3.0.9
   Compiling hello_macro_derive v0.1.0 (/home/learner/lab/hello/hello_macro_derive)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.92s
```

- `#[proc_macro_derive(HelloMacro)]` makes the function a derive macro named `HelloMacro`, used as `#[derive(HelloMacro)]`. The function's own name, `hello_macro_derive`, isn't seen outside the crate.
- `syn::parse(input)` parses the tokens of the type into a `syn::DeriveInput`. Nothing names that type here: `impl_hello_macro(&ast)` takes a `&syn::DeriveInput`, and inference picks it. `.unwrap()` panics if parsing fails.
- `quote! { … }` writes the impl as tokens. Its documentation: "Variable interpolation is done with #var (similar to $var in macro_rules! macros). This grabs the var variable that is currently in scope and inserts it in that location in the output tokens." `#name` is replaced by the type's name, here an `Ident`.
- `stringify!(#name)` is in the output, not run by the macro: the generated code holds `stringify!(Pancakes)`, which the compiler turns into the string literal `"Pancakes"` when it compiles `pancakes`.
- `quote!` gives a `proc_macro2::TokenStream`, a copy of the compiler's type that works outside a macro too. `generated.into()` converts it into the `proc_macro::TokenStream` the derive returns.
- `cargo build` compiles `proc-macro2`, `unicode-ident`, `quote` and `syn` before the derive crate. They're compiled once, and only for the compiler to load.

## Using the derive

`pancakes` depends on both crates, by path, and imports from both:

```console runnable
$ cd ../pancakes
$ cargo add hello_macro --path ../hello_macro
      Adding hello_macro (local) to dependencies
$ cargo add hello_macro_derive --path ../hello_macro_derive
      Adding hello_macro_derive (local) to dependencies
$ cat src/main.rs
use hello_macro::HelloMacro;
use hello_macro_derive::HelloMacro;

#[derive(HelloMacro)]
struct Pancakes;

fn main() {
    Pancakes::hello_macro();
}
$ cargo run
   Compiling hello_macro_derive v0.1.0 (/home/learner/lab/hello/hello_macro_derive)
   Compiling hello_macro v0.1.0 (/home/learner/lab/hello/hello_macro)
   Compiling pancakes v0.1.0 (/home/learner/lab/hello/pancakes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.18s
     Running `/home/learner/lab/hello/target/debug/pancakes`
Hello, Macro! My name is Pancakes!
```

- `use hello_macro::HelloMacro;` imports the trait. `use hello_macro_derive::HelloMacro;` imports the derive macro. They have the same name and don't clash: a trait lives in the type namespace and a macro in the macro namespace, as a type and a function can share a name.
- `#[derive(HelloMacro)]` calls the derive with the tokens of `struct Pancakes;`, and its impl is compiled with the rest of `main.rs`.
- `Pancakes::hello_macro()` calls the associated function that the impl defined, which prints `Hello, Macro! My name is Pancakes!`.

`cargo expand` shows the code after every macro ran:

```console runnable
$ cargo expand -q

#![feature(prelude_import)]
extern crate std;
#[prelude_import]
use std::prelude::rust_2024::*;
use hello_macro::HelloMacro;
use hello_macro_derive::HelloMacro;
struct Pancakes;
impl HelloMacro for Pancakes {
    fn hello_macro() {
        {
            ::std::io::_print(
                format_args!("Hello, Macro! My name is {0}!\n", "Pancakes"),
            );
        };
    }
}
fn main() {
    Pancakes::hello_macro();
}
```

`struct Pancakes;` is as it was written, and the impl follows it, as the Reference says. `stringify!(Pancakes)` has become `"Pancakes"`, and `println!` its own expansion, `::std::io::_print(format_args!(…))`.

What went in, what came back, and where the compiler put it:

```diagram derive-pipeline
A derive from tokens to items: syn parses the type, quote writes the impl, and the compiler appends it after the item.
```

## Names in the generated code

Leave out the derive's import, and the derive isn't found:

```console runnable
$ cat src/main.rs
use hello_macro::HelloMacro;

#[derive(HelloMacro)]
struct Pancakes;

fn main() {
    Pancakes::hello_macro();
}
$ cargo build -q
error: cannot find derive macro `HelloMacro` in this scope
 --> pancakes/src/main.rs:3:10
  |
3 | #[derive(HelloMacro)]
  |          ^^^^^^^^^^
  |
note: `HelloMacro` is a trait, not a derive macro
 --> hello_macro/src/lib.rs:1:1
  |
1 | pub trait HelloMacro {
  | ^^^^^^^^^^^^^^^^^^^^
  = help: consider implementing `HelloMacro` for your type manually

error[E0599]: no associated function or constant named `hello_macro` found for struct `Pancakes` in the current scope
 --> pancakes/src/main.rs:7:15
  |
4 | struct Pancakes;
  | --------------- associated function or constant `hello_macro` not found for this struct
...
7 |     Pancakes::hello_macro();
  |               ^^^^^^^^^^^ associated function or constant not found in `Pancakes`
  |
  = help: items from traits can only be used if the trait is implemented and in scope
  = note: the following trait defines an item `hello_macro`, perhaps you need to implement it:
          candidate #1: `HelloMacro`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `pancakes` (bin "pancakes") due to 2 previous errors
```

- `cannot find derive macro `HelloMacro` in this scope`: a derive is found by name like anything else, and the name in scope is the trait's. The note says so: "`HelloMacro` is a trait, not a derive macro".
- E0599 follows: nothing implemented `HelloMacro` for `Pancakes`, so it has no `hello_macro`.

Put that import back and leave out the trait's:

```console runnable
$ cat src/main.rs
use hello_macro_derive::HelloMacro;

#[derive(HelloMacro)]
struct Pancakes;

fn main() {
    Pancakes::hello_macro();
}
$ cargo build -q
error[E0404]: cannot find trait `HelloMacro` in this scope
 --> pancakes/src/main.rs:3:10
  |
3 | #[derive(HelloMacro)]
  |          ^^^^^^^^^^ not found in this scope
  |
  = note: a derive macro named `HelloMacro` exists in another namespace
  = note: this error originates in the derive macro `HelloMacro` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0404`.
error: could not compile `pancakes` (bin "pancakes") due to 1 previous error
```

E0404, `cannot find trait `HelloMacro` in this scope`, and the note says where: "this error originates in the derive macro `HelloMacro`". The derive wrote `impl HelloMacro for Pancakes`, and that code is compiled in `pancakes`'s `main.rs`, where the name `HelloMacro` means whatever `main.rs` imported. quote's documentation: "Tokens that originate within the quote! invocation are spanned with Span::call_site()." A call-site span makes the names in the output resolve as if the user had typed them where the derive is, so the user's imports decide what `HelloMacro` means.

A derive can't count on the user's imports. It names its trait by a path that works anywhere, from the crate root. `::hello_macro::HelloMacro` is the trait in the crate `hello_macro`; the leading `::` means a crate, never a module of the user's that happens to be called `hello_macro`. This version also uses `parse_macro_input!`, which the next section explains:

```console runnable
$ cd ../hello_macro_derive
$ cat src/lib.rs
use proc_macro::TokenStream;
use quote::quote;
use syn::{DeriveInput, parse_macro_input};

#[proc_macro_derive(HelloMacro)]
pub fn hello_macro_derive(input: TokenStream) -> TokenStream {
    let ast = parse_macro_input!(input as DeriveInput);
    impl_hello_macro(&ast)
}

fn impl_hello_macro(ast: &DeriveInput) -> TokenStream {
    let name = &ast.ident;
    let generated = quote! {
        impl ::hello_macro::HelloMacro for #name {
            fn hello_macro() {
                println!("Hello, Macro! My name is {}!", stringify!(#name));
            }
        }
    };
    generated.into()
}
$ cd ../pancakes
$ cargo build -q
error[E0599]: no associated function or constant named `hello_macro` found for struct `Pancakes` in the current scope
 --> pancakes/src/main.rs:7:15
  |
4 | struct Pancakes;
  | --------------- associated function or constant `hello_macro` not found for this struct
...
7 |     Pancakes::hello_macro();
  |               ^^^^^^^^^^^ associated function or constant not found in `Pancakes`
  |
  = help: items from traits can only be used if the trait is in scope
help: trait `HelloMacro` which provides `hello_macro` is implemented but not in scope; perhaps you want to import it
  |
1 + use hello_macro::HelloMacro;
  |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `pancakes` (bin "pancakes") due to 1 previous error
```

The derive's error is gone. What's left is E0599 for the call in `main`: calling a trait's function needs the trait in scope, and the help says it found the trait "implemented but not in scope". That's the user's own code, not the derive's, and the fix is the import the help suggests.

The path assumes the user depends on the crate under the name `hello_macro`. A user who renames it in `Cargo.toml` breaks the path; the last section shows the usual way around it.

With both imports back, it runs as before:

```console runnable
$ cat src/main.rs
use hello_macro::HelloMacro;
use hello_macro_derive::HelloMacro;

#[derive(HelloMacro)]
struct Pancakes;

fn main() {
    Pancakes::hello_macro();
}
$ cargo run -q
Hello, Macro! My name is Pancakes!
```

## What syn parses

The `DeriveInput` is a tree of syn's types, and with the `extra-traits` feature it has a `Debug` to print it with. Turn the feature on, and print the input from inside the derive:

```console runnable
$ cd ../hello_macro_derive
$ cargo add syn --features extra-traits
    Updating crates.io index
      Adding syn v3.0.9 to dependencies
             Features:
             + clone-impls
             + derive
             + extra-traits
             + parsing
             + printing
             + proc-macro
             - fold
             - full
             - test
             - visit
             - visit-mut
$ sed -n '6,10p' src/lib.rs
pub fn hello_macro_derive(input: TokenStream) -> TokenStream {
    let ast = parse_macro_input!(input as DeriveInput);
    eprintln!("{ast:#?}");
    impl_hello_macro(&ast)
}
$ cd ../pancakes
$ cargo build -q
DeriveInput {
    attrs: [],
    vis: Visibility::Inherited,
    ident: Ident {
        ident: "Pancakes",
        span: #0 bytes(95..103),
    },
    generics: Generics {
        lt_token: None,
        params: [],
        gt_token: None,
        where_clause: None,
    },
    data: Data::Struct {
        struct_token: Token![struct],
        fields: Fields::Unit,
        semi_token: Some(
            Token![;],
        ),
    },
}
```

- `cargo add syn --features extra-traits` updates the existing dependency; the list now has `+ extra-traits`.
- `parse_macro_input!(input as DeriveInput)` replaces the Book's `syn::parse(input).unwrap()`. On a parse error it returns a compile error instead of panicking. syn's documentation shows its expansion:

  ```rust
  match syn::parse::<$Type>($variable) {
      Ok(syntax_tree) => syntax_tree,
      Err(err) => return proc_macro::TokenStream::from(err.to_compile_error()),
  }
  ```

- `eprintln!("{ast:#?}")` prints while rustc compiles `pancakes`, as `show!` did in proc-macro-crates.

The tree, for `struct Pancakes;`:

- `attrs: []`: no attributes on the struct. `#[derive(HelloMacro)]` itself isn't among them; the derive gets the item without it.
- `vis: Visibility::Inherited`: no `pub`, so the item has the visibility it inherits, private to its module.
- `ident`: the name, with its span, `#0 bytes(95..103)`: bytes 95 to 103 of `main.rs`, where `Pancakes` is written. An error placed at this span points at the name.
- `generics`: no `<`, no parameters, no `>`, no `where`.
- `data: Data::Struct`, with `fields: Fields::Unit`, a struct with no fields, and the `;` that ends it. The other kinds of data are `Data::Enum` and `Data::Union`.

A struct with more in it:

```console runnable
$ cat src/main.rs
use hello_macro::HelloMacro;
use hello_macro_derive::HelloMacro;

/// A stack of pancakes.
#[derive(HelloMacro)]
pub struct Stack<T> {
    count: u8,
    pub top: T,
}

fn main() {
    Stack::<String>::hello_macro();
}
$ cargo build -q
DeriveInput {
    attrs: [
        Attribute {
            pound_token: Token![#],
            style: AttrStyle::Outer,
            bracket_token: Bracket,
            meta: Meta::NameValue {
                path: Path {
                    leading_colon: None,
                    segments: [
                        PathSegment {
                            ident: Ident {
                                ident: "doc",
                                span: #0 bytes(66..90),
                            },
                            arguments: PathArguments::None,
                        },
                    ],
                },
                eq_token: Token![=],
                value: Expr::Lit {
                    attrs: [],
                    lit: Lit::Str {
                        token: " A stack of pancakes.",
                    },
                },
            },
        },
    ],
    vis: Visibility::Public(
        Token![pub],
    ),
    ident: Ident {
        ident: "Stack",
        span: #0 bytes(124..129),
    },
    generics: Generics {
        lt_token: Some(
            Token![<],
        ),
        params: [
            GenericParam::Type(
                TypeParam {
                    attrs: [],
                    ident: Ident {
                        ident: "T",
                        span: #0 bytes(130..131),
                    },
                    colon_token: None,
                    bounds: [],
                    default: None,
                },
            ),
        ],
        gt_token: Some(
            Token![>],
        ),
        where_clause: None,
    },
    data: Data::Struct {
        struct_token: Token![struct],
        fields: Fields::Named {
            brace_token: Brace,
            named: [
                Field {
                    attrs: [],
                    vis: Visibility::Inherited,
                    modifiers: FieldModifiers,
                    ident: Some(
                        Ident {
                            ident: "count",
                            span: #0 bytes(139..144),
                        },
                    ),
                    colon_token: Some(
                        Token![:],
                    ),
                    ty: Type::Path {
                        attrs: [],
                        qself: None,
                        path: Path {
                            leading_colon: None,
                            segments: [
                                PathSegment {
                                    ident: Ident {
                                        ident: "u8",
                                        span: #0 bytes(146..148),
                                    },
                                    arguments: PathArguments::None,
                                },
                            ],
                        },
                    },
                    default: None,
                },
                Token![,],
                Field {
                    attrs: [],
                    vis: Visibility::Public(
                        Token![pub],
                    ),
                    modifiers: FieldModifiers,
                    ident: Some(
                        Ident {
                            ident: "top",
                            span: #0 bytes(158..161),
                        },
                    ),
                    colon_token: Some(
                        Token![:],
                    ),
                    ty: Type::Path {
                        attrs: [],
                        qself: None,
                        path: Path {
                            leading_colon: None,
                            segments: [
                                PathSegment {
                                    ident: Ident {
                                        ident: "T",
                                        span: #0 bytes(163..164),
                                    },
                                    arguments: PathArguments::None,
                                },
                            ],
                        },
                    },
                    default: None,
                },
                Token![,],
            ],
        },
        semi_token: None,
    },
}
error[E0107]: missing generics for struct `Stack`
 --> pancakes/src/main.rs:6:12
  |
6 | pub struct Stack<T> {
  |            ^^^^^ expected 1 generic argument
  |
note: struct defined here, with 1 generic parameter: `T`
 --> pancakes/src/main.rs:6:12
  |
6 | pub struct Stack<T> {
  |            ^^^^^ -
help: add missing generic argument
  |
6 | pub struct Stack<T><T> {
  |                 +++

For more information about this error, try `rustc --explain E0107`.
error: could not compile `pancakes` (bin "pancakes") due to 1 previous error
```

- The doc comment is an attribute, as proc-macro-crates found: `Meta::NameValue` with the path `doc` and the value `Lit::Str`, `" A stack of pancakes."`.
- `vis: Visibility::Public`, for `pub`.
- `generics` holds one parameter, `GenericParam::Type`, named `T`, with no bounds and no default.
- `fields: Fields::Named`, and in it `named`, a list of `Field`s with a `Token![,]` after each: syn keeps the commas, so that the tokens can be printed back as written.
- Each `Field` has its `attrs`, its `vis` (`pub top`, private `count`), its `ident`, `Some` of a name, and its `ty`, the type as a `Type::Path`.
- `modifiers: FieldModifiers` and `default: None` are new in syn 3: room for syntax the language may add to fields, such as default values, `count: u8 = 3`. The release notes: "To reserve more room for language evolution, there are 10 new non-exhaustive structs in the syntax tree".

The tree comes before an error. The derive wrote `impl ::hello_macro::HelloMacro for Stack`, but `Stack` is generic, and E0107 says so: `missing generics for struct `Stack``. The error points at `Stack` in the user's struct, because `#name` carries the span of the name in the input, and the help suggests `Stack<T><T>`, a fix to the struct where the generated code is wrong. Errors in generated code are reported on the tokens they came from, and the help can't see the macro.

## Generics: split_for_impl

An impl for a generic type repeats its parameters twice: `impl<T> HelloMacro for Stack<T>`. The first list declares them, with their bounds; the second uses them, names only. syn's `Generics` has a method that splits them; its documentation: "Split a type’s generics into the pieces required for impl’ing a trait for that type."

```console runnable
$ cd ../hello_macro_derive
$ cat src/lib.rs
use proc_macro::TokenStream;
use quote::quote;
use syn::{DeriveInput, parse_macro_input};

#[proc_macro_derive(HelloMacro)]
pub fn hello_macro_derive(input: TokenStream) -> TokenStream {
    let ast = parse_macro_input!(input as DeriveInput);
    impl_hello_macro(&ast)
}

fn impl_hello_macro(ast: &DeriveInput) -> TokenStream {
    let name = &ast.ident;
    let (impl_generics, ty_generics, where_clause) = ast.generics.split_for_impl();
    let generated = quote! {
        impl #impl_generics ::hello_macro::HelloMacro for #name #ty_generics #where_clause {
            fn hello_macro() {
                println!("Hello, Macro! My name is {}!", stringify!(#name));
            }
        }
    };
    generated.into()
}
$ cd ../pancakes
$ cat src/main.rs
use hello_macro::HelloMacro;
use hello_macro_derive::HelloMacro;

/// A stack of pancakes.
#[derive(HelloMacro)]
pub struct Stack<T> {
    count: u8,
    pub top: T,
}

#[derive(HelloMacro)]
struct Plate<'a, T: Clone, const N: usize>
where
    T: Default,
{
    stacks: [&'a Stack<T>; N],
}

fn main() {
    Stack::<String>::hello_macro();
    Plate::<'static, u8, 2>::hello_macro();
}
$ cargo run -q
warning: field `count` is never read
 --> pancakes/src/main.rs:7:5
  |
6 | pub struct Stack<T> {
  |            ----- field in this struct
7 |     count: u8,
  |     ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: field `stacks` is never read
  --> pancakes/src/main.rs:16:5
   |
12 | struct Plate<'a, T: Clone, const N: usize>
   |        ----- field in this struct
...
16 |     stacks: [&'a Stack<T>; N],
   |     ^^^^^^

Hello, Macro! My name is Stack!
Hello, Macro! My name is Plate!
```

- `split_for_impl()` returns three values. `impl_generics` prints the parameters with their bounds, for after `impl`. `ty_generics` prints only their names, for after the type's name. `where_clause` is the `where` clause, an `Option` that prints nothing when there's none.
- Each prints nothing for a type without generics, so the same quote works for `Pancakes`.
- `Plate` has all three kinds of parameter, a lifetime, a type with a bound and a const, plus a `where` clause. Both types get their impl and print their names. The two warnings are about fields this program never reads, which the derive has nothing to do with.

The impls, from `cargo expand`:

```console runnable
$ cargo expand -q 2>&1 | grep -A 1 '^impl'
impl<T> ::hello_macro::HelloMacro for Stack<T> {
    fn hello_macro() {
--
impl<'a, T: Clone, const N: usize> ::hello_macro::HelloMacro for Plate<'a, T, N>
where
```

`impl<T> … for Stack<T>`, and `impl<'a, T: Clone, const N: usize> … for Plate<'a, T, N>` followed by `where`, with `T: Default` on the line after. The bound `T: Clone` stays in the first list, and the second has names only.

## A derive that reads the fields

`HelloMacro` only uses the type's name. A derive that reads the fields writes code per field. A second trait, in `hello_macro`, describes a value with its fields, and a second derive in `hello_macro_derive` implements it. One proc-macro crate can export any number of derives.

```console runnable
$ cd ../hello_macro
$ cat src/lib.rs
pub trait HelloMacro {
    fn hello_macro();
}

pub trait Describe {
    /// The value's type and fields: `Order { id: 7, item: crepe }`.
    fn describe(&self) -> String;
}
$ cd ../hello_macro_derive
$ cat src/lib.rs
…
#[proc_macro_derive(Describe)]
pub fn describe_derive(input: TokenStream) -> TokenStream {
    let ast = parse_macro_input!(input as DeriveInput);
    let name = &ast.ident;
    let Data::Struct(data) = &ast.data else {
        panic!("Describe only works on structs");
    };
    let parts = data.fields.iter().map(|field| {
        let ident = &field.ident;
        quote! { format!("{}: {}", stringify!(#ident), self.#ident) }
    });
    let generated = quote! {
        impl ::hello_macro::Describe for #name {
            fn describe(&self) -> String {
                let parts: &[String] = &[#(#parts),*];
                format!("{} {{ {} }}", stringify!(#name), parts.join(", "))
            }
        }
    };
    generated.into()
}
$ cd ../pancakes
$ cat src/main.rs
use hello_macro::{Describe, HelloMacro};
use hello_macro_derive::{Describe, HelloMacro};

#[derive(HelloMacro)]
struct Pancakes;

#[derive(Describe)]
struct Order {
    id: u32,
    item: String,
}

fn main() {
    Pancakes::hello_macro();
    let order = Order { id: 7, item: String::from("crepe") };
    println!("{}", order.describe());
}
$ cargo run -q
Hello, Macro! My name is Pancakes!
Order { id: 7, item: crepe }
```

The `…` stands for the `HelloMacro` derive, as before. The new one:

- `let Data::Struct(data) = &ast.data else { … }` takes a struct's data, and panics for an enum or a union, for now.
- `data.fields.iter()` gives each `Field`, whatever kind of fields the struct has.
- `field.ident` is an `Option<Ident>`. Interpolated, `Some(id)` writes `id` and `None` writes nothing.
- Each field gets a `quote!` of its own: `format!("{}: {}", stringify!(id), self.id)`, which gives `"id: 7"`. `parts` is an iterator of those token streams.
- `#(#parts),*` writes them all, with a comma between them. quote's documentation: "Repetition is done using #(...)* or #(...),* again similar to macro_rules!. This iterates through the elements of any variable interpolated within the repetition and inserts a copy of the repetition body for each one."
- `"{} {{ {} }}"` is a format string in the generated code: `{{` and `}}` are a literal `{` and `}`, so `Order { id: 7, item: crepe }` comes out.

`pancakes` imports the new trait and derive with the old ones, and derives `Describe` for `Order`. `Order { id: 7, item: crepe }` is the result. The generated impl:

```console runnable
$ cargo expand -q 2>&1 | sed -n '/^impl ::hello_macro::Describe/,/^}/p'
impl ::hello_macro::Describe for Order {
    fn describe(&self) -> String {
        let parts: &[String] = &[
            ::alloc::__export::must_use({
                ::alloc::fmt::format(format_args!("{0}: {1}", "id", self.id))
            }),
            ::alloc::__export::must_use({
                ::alloc::fmt::format(format_args!("{0}: {1}", "item", self.item))
            }),
        ];
        ::alloc::__export::must_use({
            ::alloc::fmt::format(
                format_args!("{0} {{ {1} }}", "Order", parts.join(", ")),
            )
        })
    }
}
```

One `format!` per field, now expanded to `::alloc::fmt::format(format_args!(…))`, with `stringify!` already turned into `"id"` and `"item"`.

## Numbered fields

A tuple struct's fields have no names:

```console runnable
$ sed -n '13,14p' src/main.rs
#[derive(Describe)]
struct Meters(f64);
$ cargo build -q
error: unexpected token: `)`
  --> pancakes/src/main.rs:13:18
   |
13 | #[derive(Describe)]
   |                  ^

error[E0277]: `Meters` doesn't implement `std::fmt::Display`
  --> pancakes/src/main.rs:13:10
   |
13 | #[derive(Describe)]
   |          ^^^^^^^^ `Meters` cannot be formatted with the default formatter
   |
help: the trait `std::fmt::Display` is not implemented for `Meters`
  --> pancakes/src/main.rs:14:1
   |
14 | struct Meters(f64);
   | ^^^^^^^^^^^^^
   = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead
   = note: required for `&Meters` to implement `std::fmt::Display`
   = note: this error originates in the macro `$crate::__export::format_args` which comes from the expansion of the derive macro `Describe` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0277`.
error: could not compile `pancakes` (bin "pancakes") due to 2 previous errors
```

`field.ident` is `None`, so the derive wrote `format!("{}: {}", stringify!(), self.)`. `unexpected token: `)`` points at the `)` that closes `derive(Describe)`: every token that `quote!` wrote has the derive's span, so a syntax error in the output points at the derive. The parser read `self.)` as `self` to carry on, and the second error follows from that: `Meters`, the type of `self`, isn't `Display`.

A tuple field is reached by its number, `self.0`. Numbering the fields with `enumerate` seems to do it:

```console runnable
$ cd ../hello_macro_derive
$ sed -n '27,30p' src/lib.rs
    let parts = data.fields.iter().enumerate().map(|(i, field)| match &field.ident {
        Some(ident) => quote! { format!("{}: {}", stringify!(#ident), self.#ident) },
        None => quote! { format!("{}: {}", #i, self.#i) },
    });
$ cd ../pancakes
$ cargo build -q
error: suffixes on a tuple index are invalid
  --> pancakes/src/main.rs:13:10
   |
13 | #[derive(Describe)]
   |          ^^^^^^^^ invalid suffix `usize`
   |
   = note: this error originates in the derive macro `Describe` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `pancakes` (bin "pancakes") due to 1 previous error
```

`invalid suffix `usize``: `i` is a `usize`, and quote writes an integer with its type's suffix, `0usize`, which is right for a value but not for a tuple index; `self.0usize` isn't Rust.

syn has the right type for it, `syn::Index`, which writes `0`; `Index::from(i)` makes one. And `Fields` has a method that gives a field's name or its index, whichever it has. Its documentation: "Get an iterator over the fields of a struct or variant as Members. This iterator can be used to iterate over a named or unnamed struct or variant’s fields uniformly."

```console runnable
$ cd ../hello_macro_derive
$ sed -n '27,29p' src/lib.rs
    let parts = data.fields.members().map(|member| {
        quote! { format!("{}: {}", stringify!(#member), self.#member) }
    });
$ cd ../pancakes
$ cargo run -q
Hello, Macro! My name is Pancakes!
Order { id: 7, item: crepe }
Meters { 0: 2.5 }
```

- `members()` gives `Member::Named(ident)` for a named field and `Member::Unnamed(index)` for a tuple field. Either way, `#member` writes what goes after `self.`: `self.id`, `self.0`.
- `stringify!(#member)` gives `"0"` for the tuple field, so `Meters(2.5)` describes as `Meters { 0: 2.5 }`.

## An error for the wrong input

`Describe` on an enum hits the panic:

```console runnable
$ sed -n '16,20p' src/main.rs
#[derive(Describe)]
enum Topping {
    Syrup,
    Butter,
}
$ cargo build -q
error: proc-macro derive panicked
  --> pancakes/src/main.rs:16:10
   |
16 | #[derive(Describe)]
   |          ^^^^^^^^
   |
   = help: message: Describe only works on structs

error: could not compile `pancakes` (bin "pancakes") due to 1 previous error
```

`proc-macro derive panicked`, at the derive, with the message as `help: message:`, as for the function-like macro in proc-macro-crates. syn's documentation on errors: "The correct way to report errors back to the compiler from a procedural macro is by emitting an appropriately spanned invocation of compile_error! in the generated code. This produces a better diagnostic message than simply panicking the macro."

`syn::Error` builds one:

```console runnable
$ cd ../hello_macro_derive
$ sed -n '24,27p' src/lib.rs
    let Data::Struct(data) = &ast.data else {
        let error = syn::Error::new(name.span(), "Describe only works on structs");
        return error.to_compile_error().into();
    };
$ cd ../pancakes
$ cargo build -q
error: Describe only works on structs
  --> pancakes/src/main.rs:17:6
   |
17 | enum Topping {
   |      ^^^^^^^

error: could not compile `pancakes` (bin "pancakes") due to 1 previous error
```

- `syn::Error::new(span, message)` is an error at a span. `name.span()` is where the input wrote the type's name.
- `error.to_compile_error()` returns the tokens of a `compile_error!` call with that message and that span. `.into()` makes them the derive's output, which is the whole output here.
- The error is the message itself, `Describe only works on structs`, and it points at `Topping`, not at the derive. spans-and-errors goes further with spans.

## Bounds for generic fields

`Describe` uses `split_for_impl` now, as `HelloMacro` does, and `pancakes` gets a generic struct, `Pair<T>`:

```console runnable
$ cat src/main.rs
use hello_macro::{Describe, HelloMacro};
use hello_macro_derive::{Describe, HelloMacro};

#[derive(HelloMacro)]
struct Pancakes;

#[derive(Describe)]
struct Order {
    id: u32,
    item: String,
}

#[derive(Describe)]
struct Meters(f64);

#[derive(Describe)]
struct Pair<T> {
    left: T,
    right: T,
}

fn main() {
    Pancakes::hello_macro();
    let order = Order { id: 7, item: String::from("crepe") };
    println!("{}", order.describe());
    println!("{}", Meters(2.5).describe());
    println!("{}", Pair { left: 1, right: 2 }.describe());
}
$ cd ../hello_macro_derive
$ sed -n '31,33p' src/lib.rs
    let (impl_generics, ty_generics, where_clause) = ast.generics.split_for_impl();
    let generated = quote! {
        impl #impl_generics ::hello_macro::Describe for #name #ty_generics #where_clause {
$ cd ../pancakes
$ cargo build -q
error[E0277]: `T` doesn't implement `std::fmt::Display`
  --> pancakes/src/main.rs:16:10
   |
16 | #[derive(Describe)]
   |          ^^^^^^^^ `T` cannot be formatted with the default formatter
   |
   = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead
   = note: this error originates in the macro `$crate::__export::format_args` which comes from the expansion of the derive macro `Describe` (in Nightly builds, run with -Z macro-backtrace for more info)
help: consider restricting type parameter `T` with trait `Display`
   |
17 | struct Pair<T: std::fmt::Display> {
   |              +++++++++++++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `pancakes` (bin "pancakes") due to 2 previous errors
```

E0277, `T` doesn't implement `std::fmt::Display`. The impl is for every `T`, and its `format!` needs `self.left` to be `Display`, which an arbitrary `T` isn't. The count says 2 errors and one is printed: there's one for `left` and one for `right`, with the same text at the same place, and rustc prints it once. The help, to bound `T` on the struct, would make every `Pair` need `Display`, for a derive's sake.

The usual fix is a bound on the impl, for each type parameter. syn's heapsize example does it this way:

```console runnable
$ cd ../hello_macro_derive
$ sed -n '31,39p' src/lib.rs
    let mut generics = ast.generics.clone();
    for param in &mut generics.params {
        if let GenericParam::Type(param) = param {
            param.bounds.push(parse_quote!(::std::fmt::Display));
        }
    }
    let (impl_generics, ty_generics, where_clause) = generics.split_for_impl();
    let generated = quote! {
        impl #impl_generics ::hello_macro::Describe for #name #ty_generics #where_clause {
$ cd ../pancakes
$ cargo run -q
Hello, Macro! My name is Pancakes!
Order { id: 7, item: crepe }
Meters { 0: 2.5 }
Pair { left: 1, right: 2 }
$ cargo expand -q 2>&1 | grep -A 1 'Describe for Pair'
impl<T: ::std::fmt::Display> ::hello_macro::Describe for Pair<T> {
    fn describe(&self) -> String {
```

- `ast.generics.clone()` is a copy to change; the input itself stays as it is.
- `generics.params` holds every parameter, and `GenericParam::Type` picks the type parameters, leaving lifetimes and consts alone.
- `param.bounds.push(…)` adds a bound. `parse_quote!` is, in syn's words, a "Quasi-quotation macro that accepts input like the quote! macro but uses type inference to figure out a return type for those tokens": here the type of a bound, parsed from `::std::fmt::Display`, a path from the crate root again.
- `cargo expand` shows `impl<T: ::std::fmt::Display> ::hello_macro::Describe for Pair<T>`. A `Pair<Vec<u8>>` can still exist; it only has no `describe`.

The standard derives do the same: `#[derive(Clone)]` on `Pair<T>` writes `impl<T: Clone> Clone for Pair<T>`. A bound per parameter is a guess, and sometimes a wrong one. A field of type `Vec<T>` needs `Vec<T>: Display`, which no `T` gives, and a `PhantomData<T>` field needs nothing from `T` at all.

## Helper attributes

A derive often needs settings per field: here, a field to leave out. The Reference: "Derive macros can declare derive macro helper attributes to be used within the scope of the item to which the derive macro is applied. These attributes are inert."

Mark `Order`'s new field with `#[describe(skip)]`, before the derive knows of it:

```console runnable
$ sed -n '7,13p' src/main.rs
#[derive(Describe)]
struct Order {
    id: u32,
    item: String,
    #[describe(skip)]
    note: String,
}
$ cargo build -q
error: cannot find attribute `describe` in this scope
  --> pancakes/src/main.rs:11:7
   |
11 |     #[describe(skip)]
   |       ^^^^^^^^

error: could not compile `pancakes` (bin "pancakes") due to 1 previous error
```

`cannot find attribute `describe` in this scope`: an attribute has to be known to the compiler, and nothing declared `describe`.

The declaration goes in the derive's own attribute, `attributes(describe)`. The derive then reads it from the fields. The code grows enough that it returns errors with `?`, so it moves into a function that returns a `syn::Result`, the shape syn's documentation shows for `into_compile_error`:

```console runnable
$ cd ../hello_macro_derive
$ cargo add proc-macro2
    Updating crates.io index
      Adding proc-macro2 v1.0.107 to dependencies
             Features:
             + proc-macro
             - nightly
             - span-locations
$ cat src/lib.rs
use proc_macro::TokenStream;
use quote::quote;
use syn::{Data, DeriveInput, Field, GenericParam, parse_macro_input, parse_quote};

…
#[proc_macro_derive(Describe, attributes(describe))]
pub fn describe_derive(input: TokenStream) -> TokenStream {
    let ast = parse_macro_input!(input as DeriveInput);
    expand_describe(&ast)
        .unwrap_or_else(syn::Error::into_compile_error)
        .into()
}

fn expand_describe(ast: &DeriveInput) -> syn::Result<proc_macro2::TokenStream> {
    let name = &ast.ident;
    let Data::Struct(data) = &ast.data else {
        return Err(syn::Error::new(name.span(), "Describe only works on structs"));
    };
    let mut parts = Vec::new();
    for (field, member) in data.fields.iter().zip(data.fields.members()) {
        if skipped(field)? {
            continue;
        }
        parts.push(quote! { format!("{}: {}", stringify!(#member), self.#member) });
    }
    let mut generics = ast.generics.clone();
    for param in &mut generics.params {
        if let GenericParam::Type(param) = param {
            param.bounds.push(parse_quote!(::std::fmt::Display));
        }
    }
    let (impl_generics, ty_generics, where_clause) = generics.split_for_impl();
    Ok(quote! {
        impl #impl_generics ::hello_macro::Describe for #name #ty_generics #where_clause {
            fn describe(&self) -> String {
                let parts: &[String] = &[#(#parts),*];
                format!("{} {{ {} }}", stringify!(#name), parts.join(", "))
            }
        }
    })
}

/// Whether `field` has the helper attribute `#[describe(skip)]`.
fn skipped(field: &Field) -> syn::Result<bool> {
    let mut skip = false;
    for attr in &field.attrs {
        if attr.path().is_ident("describe") {
            attr.parse_nested_meta(|meta| {
                if meta.path.is_ident("skip") {
                    skip = true;
                    Ok(())
                } else {
                    Err(meta.error("unknown describe option"))
                }
            })?;
        }
    }
    Ok(skip)
}
$ cd ../pancakes
$ cargo run -q
warning: field `note` is never read
  --> pancakes/src/main.rs:12:5
   |
 8 | struct Order {
   |        ----- field in this struct
...
12 |     note: String,
   |     ^^^^
   |
   = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

Hello, Macro! My name is Pancakes!
Order { id: 7, item: crepe }
Meters { 0: 2.5 }
Pair { left: 1, right: 2 }
```

- `#[proc_macro_derive(Describe, attributes(describe))]` declares `describe` as `Describe`'s helper. It's known on the item and its fields wherever `Describe` is derived. "Inert" means the compiler does nothing with it: it stays on the field, and `Describe` reads it.
- `cargo add proc-macro2` lets the code name the type `quote!` returns, in `syn::Result<proc_macro2::TokenStream>`.
- `expand_describe(&ast).unwrap_or_else(syn::Error::into_compile_error)` gives the impl, or the error's `compile_error!`, and `.into()` either one.
- `data.fields.iter().zip(data.fields.members())` pairs each `Field`, which holds the attributes, with its `Member`, which goes after `self.`. A skipped field just gets no part.
- In `skipped`, `attr.path().is_ident("describe")` picks out the field's `describe` attributes, ignoring the rest: doc comments, other derives' helpers.
- `parse_nested_meta` parses what's in the parentheses, as Rust's own attributes write it: names, `name = value`, `name(...)`, separated by commas. It calls the closure once per name, with the name in `meta.path`.
- `meta.error(…)` is a `syn::Error` for a name it doesn't know. Its documentation: "Report that the attribute’s content did not conform to expectations." The `?` after `parse_nested_meta` passes it up.

`Order { id: 7, item: crepe }` leaves `note` out, and rustc now warns that nothing reads `note`: the derive's code no longer does.

A misspelled option:

```console runnable
$ sed -i 's/describe(skip)/describe(hide)/' src/main.rs
$ cargo build -q
error: unknown describe option
  --> pancakes/src/main.rs:11:16
   |
11 |     #[describe(hide)]
   |                ^^^^

error[E0599]: no method named `describe` found for struct `Order` in the current scope
  --> pancakes/src/main.rs:31:26
   |
 8 | struct Order {
   | ------------ method `describe` not found for this struct
...
31 |     println!("{}", order.describe());
   |                          ^^^^^^^^ method not found in `Order`
   |
   = help: items from traits can only be used if the trait is implemented and in scope
   = note: the following trait defines an item `describe`, perhaps you need to implement it:
           candidate #1: `Describe`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `pancakes` (bin "pancakes") due to 2 previous errors
$ sed -i 's/describe(hide)/describe(skip)/' src/main.rs
```

- `unknown describe option` points at `hide`: `meta.error` places the error on the name it was called for.
- E0599 follows. When the derive returns an error, its output is only the `compile_error!`, with no impl, so every call to `describe` fails too. The first error is the one to read.

## One crate for the trait and its derives

The user of `Describe` depends on two crates and imports from both. The Book describes the alternative: "We could instead have the hello_macro crate use hello_macro_derive as a dependency and re-export the procedural macro code." serde does this: its `derive` feature makes `serde::Serialize` both the trait and the derive.

```console runnable
$ cd ../hello_macro
$ cargo add hello_macro_derive --path ../hello_macro_derive
      Adding hello_macro_derive (local) to dependencies
$ cat src/lib.rs
pub use hello_macro_derive::{Describe, HelloMacro};

pub trait HelloMacro {
    fn hello_macro();
}

pub trait Describe {
    /// The value's type and fields: `Order { id: 7, item: crepe }`.
    fn describe(&self) -> String;
}
$ cd ../pancakes
$ cargo remove hello_macro_derive
    Removing hello_macro_derive from dependencies
$ sed -i '/^use hello_macro_derive/d' src/main.rs
$ head -4 src/main.rs
use hello_macro::{Describe, HelloMacro};

#[derive(HelloMacro)]
struct Pancakes;
$ cargo run -q
warning: field `note` is never read
  --> pancakes/src/main.rs:11:5
   |
 7 | struct Order {
   |        ----- field in this struct
...
11 |     note: String,
   |     ^^^^
   |
   = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

Hello, Macro! My name is Pancakes!
Order { id: 7, item: crepe }
Meters { 0: 2.5 }
Pair { left: 1, right: 2 }
$ cargo tree
pancakes v0.1.0 (/home/learner/lab/hello/pancakes)
└── hello_macro v0.1.0 (/home/learner/lab/hello/hello_macro)
    └── hello_macro_derive v0.1.0 (proc-macro) (/home/learner/lab/hello/hello_macro_derive)
        ├── proc-macro2 v1.0.107
        │   └── unicode-ident v1.0.27
        ├── quote v1.0.47
        │   └── proc-macro2 v1.0.107 (*)
        └── syn v3.0.9
            ├── proc-macro2 v1.0.107 (*)
            ├── quote v1.0.47 (*)
            └── unicode-ident v1.0.27
```

- `hello_macro` depends on `hello_macro_derive` and re-exports its two derives, with `pub use`. No cycle: the derive crate never depends on `hello_macro`; only the code it writes names it.
- `pancakes` drops its dependency on `hello_macro_derive`, and `use hello_macro::{Describe, HelloMacro};` imports four items: two traits and two derive macros, each pair under one name.
- The program runs as before.
- `cargo tree` marks `hello_macro_derive` as `(proc-macro)`, with `proc-macro2`, `quote` and `syn` under it. Those are compiled into the library rustc loads, and none of them is in the `pancakes` program.

The Book keeps the crates apart for another reason: "the way we’ve structured the project makes it possible for programmers to use hello_macro even if they don’t want the derive functionality." A cargo feature, as serde's, gives both: the re-export only when the user turns it on.

## Only on types

A derive is never called on anything else:

```console runnable
$ cat src/main.rs
use hello_macro::Describe;

#[derive(Describe)]
fn pancakes() {}

fn main() {}
$ cargo build -q
error[E0774]: `derive` may only be applied to `struct`s, `enum`s and `union`s
 --> pancakes/src/main.rs:3:1
  |
3 | #[derive(Describe)]
  | ^^^^^^^^^^^^^^^^^^^ not applicable here
4 | fn pancakes() {}
  | ---------------- not a `struct`, `enum` or `union`

warning: unused import: `hello_macro::Describe`
 --> pancakes/src/main.rs:1:5
  |
1 | use hello_macro::Describe;
  |     ^^^^^^^^^^^^^^^^^^^^^
  |
  = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0774`.
error: could not compile `pancakes` (bin "pancakes") due to 1 previous error; 1 warning emitted
```

E0774, `derive` may only be applied to `struct`s, `enum`s and `union`s, comes from rustc before any derive runs. That's why `Data` has three variants and no more: a derive only ever gets a struct, an enum or a union.

## Check yourself

```quiz
id: output
question: "`#[derive(HelloMacro)]` is on `struct Pancakes;`, and the derive returns an `impl`. What does the compiler do with it?"
options:
  - text: "Adds the impl after the struct, in the same module; the struct stays as written"
    correct: true
  - text: "Replaces the struct with the impl"
    why: "The Reference: \"These items are appended following the input item within the same module or block.\" `cargo expand` showed `struct Pancakes;` and then the impl."
  - text: "Puts the impl inside the derive's crate, `hello_macro_derive`"
    why: "The derive's crate only runs in the compiler. The impl is compiled with `pancakes`, where the derive was used."
explain: "A derive adds items. It can't change or remove the item it's on."
```

```quiz
id: namespaces
question: "`pancakes` has `use hello_macro::HelloMacro;` and `use hello_macro_derive::HelloMacro;`. Why don't the two imports clash?"
options:
  - text: "One is a trait and the other a macro, and they live in different namespaces"
    correct: true
  - text: "The second import replaces the first"
    why: "Both are used: without the trait's import, the generated `impl HelloMacro for Pancakes` failed with E0404."
  - text: "Because both crates are in the same workspace"
    why: "The workspace has nothing to do with names. A type and a function can share a name the same way."
explain: "rustc even says it, when one is missing: \"a derive macro named `HelloMacro` exists in another namespace\"."
```

```quiz
id: full-path
question: "Why does the derive write `impl ::hello_macro::HelloMacro for #name` rather than `impl HelloMacro for #name`?"
options:
  - text: "The generated code is compiled where the derive is used, so a bare `HelloMacro` only works if the user imported the trait"
    correct: true
  - text: "`quote!` can't write a name without a path"
    why: "It wrote `impl HelloMacro for Pancakes` in the Book's version, and that compiled whenever the trait was imported."
  - text: "The leading `::` makes the trait public"
    why: "`::` starts a path at the crates: `::hello_macro` is the crate, never a module of the user's with that name."
explain: "Tokens from `quote!` have the call site's span, so their names resolve as if the user had written them there."
```

```quiz
id: extra-traits
question: "`eprintln!(\"{ast:#?}\")` on a `DeriveInput` fails to compile in a crate with `syn = \"3.0.9\"` and no features listed. What's missing?"
options:
  - text: "syn's `extra-traits` feature, which gives the syntax tree its `Debug`"
    correct: true
  - text: "syn's `full` feature"
    why: "`full` adds the syntax of functions, expressions and the rest. `DeriveInput` is in the default `derive` feature; its `Debug` isn't."
  - text: "A `#[derive(Debug)]` on the struct being derived"
    why: "The `Debug` needed is the one for syn's `DeriveInput`, not for the user's type."
explain: "`cargo add syn --features extra-traits` turned it on, and the `+ extra-traits` line showed it."
```

```quiz
id: ty-generics
question: "For `struct Plate<'a, T: Clone, const N: usize> where T: Default`, what does `#ty_generics` from `split_for_impl()` write?"
options:
  - text: "`<'a, T, N>`"
    correct: true
  - text: "`<'a, T: Clone, const N: usize>`"
    why: "That's `#impl_generics`, which goes after `impl` and declares the parameters with their bounds."
  - text: "`where T: Default`"
    why: "That's `#where_clause`."
explain: "`cargo expand` showed `impl<'a, T: Clone, const N: usize> ::hello_macro::HelloMacro for Plate<'a, T, N>`, then the `where` clause."
```

```quiz
id: usize-index
question: "A derive writes `self.#i` for a tuple struct's fields, with `i` a `usize` from `enumerate()`. What happens?"
options:
  - text: "The build fails: quote writes `0usize`, and `self.0usize` isn't a valid tuple index"
    correct: true
  - text: "It works: quote writes `self.0`"
    why: "\"suffixes on a tuple index are invalid\", with \"invalid suffix `usize`\": quote writes an integer with its type."
  - text: "The derive panics"
    why: "The derive ran fine; its output didn't compile."
explain: "`syn::Index::from(i)` writes `0`, and `Fields::members()` gives an `Index` for each tuple field."
```

```quiz
id: bounds
question: "`#[derive(Describe)]` on `struct Pair<T> { left: T, right: T }` fails with `T` doesn't implement `std::fmt::Display`. What does the lesson's fix do?"
options:
  - text: "Adds `::std::fmt::Display` to each type parameter's bounds in the impl, so the impl is `impl<T: ::std::fmt::Display>`"
    correct: true
  - text: "Adds the bound to the struct, `struct Pair<T: Display>`"
    why: "A derive can't change the struct, and that bound would make every `Pair` need `Display`. With the bound on the impl, any `Pair` exists, and only `describe` needs it."
  - text: "Removes the generics from the impl"
    why: "Without them the impl is for `Pair`, which E0107 rejects: `missing generics for struct`."
explain: "It's what the standard derives do: `#[derive(Clone)]` on `Pair<T>` gives `impl<T: Clone> Clone for Pair<T>`."
```

```quiz
id: helper
question: "What does `attributes(describe)` in `#[proc_macro_derive(Describe, attributes(describe))]` do?"
options:
  - text: "It lets `#[describe(...)]` be written on the item and its fields wherever `Describe` is derived; the derive has to read it itself"
    correct: true
  - text: "It makes the compiler skip fields marked `#[describe(skip)]`"
    why: "The attributes are inert: the compiler does nothing with them. `skipped` in the derive reads them."
  - text: "It makes `describe` a second derive"
    why: "It's a helper attribute, `#[describe(...)]`, not a derive."
explain: "Without it: \"cannot find attribute `describe` in this scope\"."
```

```quiz
id: cascade
question: "After `error: unknown describe option`, the build also reports E0599, no method `describe` for `Order`. Why?"
options:
  - text: "When the derive returns an error, its output is only the `compile_error!`, so there's no impl"
    correct: true
  - text: "`#[describe(hide)]` removed the method"
    why: "Nothing removes methods. The derive returned the error instead of the impl."
  - text: "The two errors are independent mistakes in `main.rs`"
    why: "Fixing `hide` to `skip` fixed both."
explain: "Read the first error: the rest are often its consequences."
```

```command
id: add-syn-quote
question: In the derive crate's folder, add `syn` and `quote` as dependencies, in one command.
accept: [cargo add syn quote]
pattern: '^cargo add (syn quote|quote syn)$'
placeholder: cargo add …
```

```command
id: add-extra-traits
question: Turn on syn's `extra-traits` feature, so the syntax tree has `Debug`.
accept: [cargo add syn --features extra-traits]
pattern: '^cargo add syn (--features[ =]|-F ?)(extra-traits|"extra-traits"|''extra-traits'')$|^cargo add (--features[ =]|-F ?)(extra-traits|"extra-traits"|''extra-traits'') syn$'
placeholder: cargo add …
```

## Practice

```task
id: field-names
title: Every kind of struct
goal: |
  `~/lab/field-names` is a proc-macro crate with a derive, `FieldNames`, that gives a struct an associated function listing its fields' names: for `struct Point { x: i32, y: i32 }`, `Point::field_names()` is `["x", "y"]`. It only works for named fields, on a struct without generics.

  Make it work for every struct:

  - named fields as before, and a tuple struct's fields by number: `struct Rgb(u8, u8, u8)` gives `["0", "1", "2"]`;
  - a unit struct, `struct Marker;`, gives an empty list;
  - a generic struct, with lifetimes, bounds, const parameters and a `where` clause, gets the function too: for `Wrapper<'a, T: Clone, const N: usize> where T: Default`, `Wrapper::<u8, 2>::field_names()` lists its fields.

  The function stays an associated function of the struct itself, `pub fn field_names() -> &'static [&'static str]`, with no trait.
hints:
  - "`data.fields.members()` gives each field's name, or its index for a tuple field, and `stringify!(#member)` makes it a string in the generated code."
  - "`field.ident.as_ref().unwrap()` panics on a tuple field, whose `ident` is `None`: that's the `proc-macro derive panicked`."
  - "An inherent impl takes the generics as a trait impl does: `impl #impl_generics #name #ty_generics #where_clause`, from `ast.generics.split_for_impl()`."
folder: /home/learner/lab/field-names
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/field-names/Cargo.toml ]; then
    macros /home/learner/lab/field-names 'syn = "3"
  quote = "1"'
    cat > /home/learner/lab/field-names/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::{Data, DeriveInput, parse_macro_input};

  /// Gives the struct an associated function, `field_names()`, that returns its fields' names in
  /// order: `["x", "y"]` for `struct Point { x: i32, y: i32 }`, `["0", "1"]` for a tuple struct.
  #[proc_macro_derive(FieldNames)]
  pub fn derive_field_names(input: TokenStream) -> TokenStream {
      let ast = parse_macro_input!(input as DeriveInput);
      let name = &ast.ident;
      let Data::Struct(data) = &ast.data else {
          panic!("FieldNames only works on structs");
      };
      let names = data
          .fields
          .iter()
          .map(|field| field.ident.as_ref().unwrap().to_string());
      quote! {
          impl #name {
              pub fn field_names() -> &'static [&'static str] {
                  &[#(#names),*]
              }
          }
      }
      .into()
  }
  RS
  fi
checks:
  - name: Named, tuple and unit structs list their fields
    run: |
      sy-test /home/learner/lab/field-names <<'RS'
      use field_names::FieldNames;

      #[derive(FieldNames)]
      struct Point {
          x: i32,
          y: i32,
      }

      #[derive(FieldNames)]
      struct Rgb(u8, u8, u8);

      #[derive(FieldNames)]
      struct Marker;

      #[test]
      fn named() {
          assert_eq!(Point::field_names(), ["x", "y"]);
      }

      #[test]
      fn numbered() {
          assert_eq!(Rgb::field_names(), ["0", "1", "2"]);
      }

      #[test]
      fn unit() {
          assert!(Marker::field_names().is_empty());
      }
      RS
    expect: ok
    timeout: 120
  - name: A generic struct lists its fields
    run: |
      sy-test /home/learner/lab/field-names <<'RS'
      use field_names::FieldNames;

      #[derive(FieldNames)]
      struct Wrapper<'a, T: Clone, const N: usize>
      where
          T: Default,
      {
          items: [&'a T; N],
          count: usize,
      }

      #[derive(FieldNames)]
      struct Pair<A, B>(A, B);

      #[test]
      fn generic() {
          assert_eq!(Wrapper::<u8, 2>::field_names(), ["items", "count"]);
          assert_eq!(Pair::<String, f64>::field_names(), ["0", "1"]);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/field-names
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/field-names
  cat > src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::{Data, DeriveInput, parse_macro_input};

  /// Gives the struct an associated function, `field_names()`, that returns its fields' names in
  /// order: `["x", "y"]` for `struct Point { x: i32, y: i32 }`, `["0", "1"]` for a tuple struct.
  #[proc_macro_derive(FieldNames)]
  pub fn derive_field_names(input: TokenStream) -> TokenStream {
      let ast = parse_macro_input!(input as DeriveInput);
      let name = &ast.ident;
      let Data::Struct(data) = &ast.data else {
          panic!("FieldNames only works on structs");
      };
      let members = data.fields.members();
      let (impl_generics, ty_generics, where_clause) = ast.generics.split_for_impl();
      quote! {
          impl #impl_generics #name #ty_generics #where_clause {
              pub fn field_names() -> &'static [&'static str] {
                  &[#(stringify!(#members)),*]
              }
          }
      }
      .into()
  }
  RS
  cargo build
```

```task
id: total
title: Bounds and an error
goal: |
  `~/lab/total` has a derive, `Total`, that gives a struct a method, `total(&self) -> f64`, the sum of its fields as `f64`s: `Reading(1.5, 2).total()` is `3.5` for `struct Reading(f32, u8)`. It works when every field has a concrete type, but not on a generic struct, and on an enum it panics.

  Make it:

  - work on generic structs, for any field types that convert into `f64`: for `struct Pair<T> { a: T, b: T }`, `Pair { a: 1u8, b: 2u8 }.total()` is `3.0`, and `Pair { a: 0.5f32, b: 0.25f32 }.total()` is `0.75`; a struct can mix concrete and generic fields;
  - reject an enum with the compile error `Total only works on structs`, as the error itself, not a panic.
hints:
  - "`f64::from(self.a)` needs `f64: From<T>`, and reads `self.a` out of `&self`, which needs `T: Copy`. Every parameter needs both, or `Copy` and `Into<f64>` if the code calls `::std::convert::Into::<f64>::into(self.a)` instead."
  - "Copy the generics, and push the bounds onto each `GenericParam::Type`: `param.bounds.push(parse_quote!(::std::marker::Copy));`. Then `split_for_impl()` the copy."
  - "For the enum: `syn::Error::new(name.span(), \"Total only works on structs\")`, then `.to_compile_error().into()` is what the derive returns."
folder: /home/learner/lab/total
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/total/Cargo.toml ]; then
    macros /home/learner/lab/total 'syn = "3"
  quote = "1"'
    cat > /home/learner/lab/total/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::{Data, DeriveInput, parse_macro_input};

  /// Gives the struct a method, `total(&self) -> f64`, the sum of its fields, each converted into an
  /// `f64`: `Pair { a: 1u8, b: 2u8 }.total()` is `3.0`.
  #[proc_macro_derive(Total)]
  pub fn derive_total(input: TokenStream) -> TokenStream {
      let ast = parse_macro_input!(input as DeriveInput);
      let name = &ast.ident;
      let Data::Struct(data) = &ast.data else {
          panic!("Total only works on structs");
      };
      let members = data.fields.members();
      let (impl_generics, ty_generics, where_clause) = ast.generics.split_for_impl();
      quote! {
          impl #impl_generics #name #ty_generics #where_clause {
              pub fn total(&self) -> f64 {
                  0.0 #(+ f64::from(self.#members))*
              }
          }
      }
      .into()
  }
  RS
  fi
checks:
  - name: total() sums concrete and generic fields
    run: |
      sy-test /home/learner/lab/total <<'RS'
      use total::Total;

      #[derive(Total)]
      struct Reading(f32, u8);

      #[derive(Total)]
      struct Pair<T> {
          a: T,
          b: T,
      }

      #[derive(Total)]
      struct Mixed<A, B> {
          count: u32,
          left: A,
          right: B,
      }

      #[test]
      fn concrete() {
          assert_eq!(Reading(1.5, 2).total(), 3.5);
      }

      #[test]
      fn generic() {
          assert_eq!(Pair { a: 1u8, b: 2u8 }.total(), 3.0);
          assert_eq!(Pair { a: 0.5f32, b: 0.25f32 }.total(), 0.75);
          assert_eq!(Mixed { count: 10, left: 1i32, right: 0.5f32 }.total(), 11.5);
      }
      RS
    expect: ok
    timeout: 120
  - name: An enum is the error, with its message
    run: |
      sy-test /home/learner/lab/total <<'RS' | grep -o -m 1 'error: Total.*'
      use total::Total;

      #[derive(Total)]
      enum Level {
          Low,
          High,
      }
      RS
    expect: "error: Total only works on structs"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/total
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/total
  cat > src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::{Data, DeriveInput, GenericParam, parse_macro_input, parse_quote};

  /// Gives the struct a method, `total(&self) -> f64`, the sum of its fields, each converted into an
  /// `f64`: `Pair { a: 1u8, b: 2u8 }.total()` is `3.0`.
  #[proc_macro_derive(Total)]
  pub fn derive_total(input: TokenStream) -> TokenStream {
      let ast = parse_macro_input!(input as DeriveInput);
      let name = &ast.ident;
      let Data::Struct(data) = &ast.data else {
          let error = syn::Error::new(name.span(), "Total only works on structs");
          return error.to_compile_error().into();
      };
      let members = data.fields.members();
      let mut generics = ast.generics.clone();
      for param in &mut generics.params {
          if let GenericParam::Type(param) = param {
              param.bounds.push(parse_quote!(::std::marker::Copy));
              param.bounds.push(parse_quote!(::std::convert::Into<f64>));
          }
      }
      let (impl_generics, ty_generics, where_clause) = generics.split_for_impl();
      quote! {
          impl #impl_generics #name #ty_generics #where_clause {
              pub fn total(&self) -> f64 {
                  0.0 #(+ ::std::convert::Into::<f64>::into(self.#members))*
              }
          }
      }
      .into()
  }
  RS
  cargo build
```

```task
id: getters
title: Options per field
goal: |
  `~/lab/getters` has a derive, `Getters`, that gives a struct with named fields a getter per field, named after it, returning a reference: `fn name(&self) -> &String`. Fields need settings, written as a helper attribute, `#[getter(...)]`, which nothing declares or reads yet.

  Add the helper attribute, with two options:

  - `#[getter(skip)]`: the field gets no getter;
  - `#[getter(copy)]`: the getter returns the field by value, `fn balance(&self) -> u64`, rather than a reference;
  - a field without the attribute gets its reference getter, as before;
  - any other option is the compile error `unknown getter option`.
hints:
  - "Declare the attribute in the derive's own: `#[proc_macro_derive(Getters, attributes(getter))]`. Until then, `#[getter(...)]` is `cannot find attribute `getter` in this scope`."
  - "Per field, loop over `field.attrs`, keep those where `attr.path().is_ident(\"getter\")`, and call `attr.parse_nested_meta(|meta| { … })`: `meta.path.is_ident(\"skip\")`, `meta.path.is_ident(\"copy\")`, else `Err(meta.error(\"unknown getter option\"))`."
  - "`parse_nested_meta` returns a `syn::Result`. Inside the derive, `match` it, and return `error.to_compile_error().into()` for an `Err`."
folder: /home/learner/lab/getters
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/getters/Cargo.toml ]; then
    macros /home/learner/lab/getters 'proc-macro2 = "1"
  quote = "1"
  syn = "3"'
    cat > /home/learner/lab/getters/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::{Data, DataStruct, DeriveInput, Fields, parse_macro_input};

  /// Gives the struct, which must have named fields, a getter per field, named after it, that
  /// returns a reference to it: `fn name(&self) -> &String`.
  #[proc_macro_derive(Getters)]
  pub fn derive_getters(input: TokenStream) -> TokenStream {
      let ast = parse_macro_input!(input as DeriveInput);
      let name = &ast.ident;
      let Data::Struct(DataStruct {
          fields: Fields::Named(fields),
          ..
      }) = &ast.data
      else {
          let error = syn::Error::new(name.span(), "Getters needs a struct with named fields");
          return error.to_compile_error().into();
      };
      let getters = fields.named.iter().map(|field| {
          let ident = &field.ident;
          let ty = &field.ty;
          quote! {
              pub fn #ident(&self) -> &#ty {
                  &self.#ident
              }
          }
      });
      let (impl_generics, ty_generics, where_clause) = ast.generics.split_for_impl();
      quote! {
          impl #impl_generics #name #ty_generics #where_clause {
              #(#getters)*
          }
      }
      .into()
  }
  RS
  fi
checks:
  - name: skip and copy work, and other fields get references
    run: |
      sy-test /home/learner/lab/getters <<'RS'
      use getters::Getters;

      #[derive(Getters)]
      struct Account {
          name: String,
          #[getter(copy)]
          balance: u64,
          #[getter(skip)]
          note: String,
      }

      // the test's own `note`, which a generated getter would clash with
      impl Account {
          fn note(&self) -> usize {
              self.note.len()
          }
      }

      #[test]
      fn getters() {
          let account = Account {
              name: String::from("ada"),
              balance: 30,
              note: String::from("vip"),
          };
          let name: &String = account.name();
          assert_eq!(name, "ada");
          let balance: u64 = account.balance();
          assert_eq!(balance, 30);
          assert_eq!(account.note(), 3);
      }
      RS
    expect: ok
    timeout: 120
  - name: An unknown option is the error, with its message
    run: |
      sy-test /home/learner/lab/getters <<'RS' | grep -o -m 1 'error: unknown getter.*'
      use getters::Getters;

      #[derive(Getters)]
      struct Account {
          #[getter(hide)]
          name: String,
      }
      RS
    expect: "error: unknown getter option"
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
  use syn::{Data, DataStruct, DeriveInput, Field, Fields, parse_macro_input};

  /// Gives the struct, which must have named fields, a getter per field, named after it, that
  /// returns a reference to it: `fn name(&self) -> &String`. `#[getter(skip)]` on a field leaves
  /// it out, and `#[getter(copy)]` makes its getter return it by value.
  #[proc_macro_derive(Getters, attributes(getter))]
  pub fn derive_getters(input: TokenStream) -> TokenStream {
      let ast = parse_macro_input!(input as DeriveInput);
      let name = &ast.ident;
      let Data::Struct(DataStruct {
          fields: Fields::Named(fields),
          ..
      }) = &ast.data
      else {
          let error = syn::Error::new(name.span(), "Getters needs a struct with named fields");
          return error.to_compile_error().into();
      };
      let mut getters = Vec::new();
      for field in &fields.named {
          let (skip, copy) = match options(field) {
              Ok(options) => options,
              Err(error) => return error.to_compile_error().into(),
          };
          if skip {
              continue;
          }
          let ident = &field.ident;
          let ty = &field.ty;
          getters.push(if copy {
              quote! {
                  pub fn #ident(&self) -> #ty {
                      self.#ident
                  }
              }
          } else {
              quote! {
                  pub fn #ident(&self) -> &#ty {
                      &self.#ident
                  }
              }
          });
      }
      let (impl_generics, ty_generics, where_clause) = ast.generics.split_for_impl();
      quote! {
          impl #impl_generics #name #ty_generics #where_clause {
              #(#getters)*
          }
      }
      .into()
  }

  /// The field's `#[getter(...)]` options: whether to skip it, and whether to return it by value.
  fn options(field: &Field) -> syn::Result<(bool, bool)> {
      let (mut skip, mut copy) = (false, false);
      for attr in &field.attrs {
          if attr.path().is_ident("getter") {
              attr.parse_nested_meta(|meta| {
                  if meta.path.is_ident("skip") {
                      skip = true;
                  } else if meta.path.is_ident("copy") {
                      copy = true;
                  } else {
                      return Err(meta.error("unknown getter option"));
                  }
                  Ok(())
              })?;
          }
      }
      Ok((skip, copy))
  }
  RS
  cargo build
```
