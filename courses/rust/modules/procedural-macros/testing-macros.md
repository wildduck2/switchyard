---
id: testing-macros
title: "Testing macros"
summary: "A procedural macro is a function from tokens to tokens, and it can be tested at three levels. This lesson tests lesson 5's `#[derive(Describe)]`: with unit tests that call its expansion function on input made by `parse_quote!`, which work because `proc_macro2` types exist outside a macro, with integration tests that derive it on real structs and call the code it wrote, and with trybuild, which compiles programs that must fail and compares the compiler's errors, spans and all, with `.stderr` files. It shows which bugs each level catches and which it can't, how `TRYBUILD=overwrite` and `git diff` keep the expected errors up to date, and trybuild's pass tests."
minutes: 45
objectives:
  - "Explain why a unit test can't call a `#[proc_macro_derive]` function, and test the `proc_macro2` function behind it instead"
  - "Build a unit test's input with `parse_quote!`, and check the output as text against a `quote!`, or parsed back into a syntax tree with `syn::parse2`"
  - "Test a macro's errors in a unit test, every one of a combined `syn::Error`"
  - "Test the code a derive writes with integration tests that use it"
  - "Write trybuild compile-fail tests whose `.stderr` files pin down each error's message and span, and update them with `TRYBUILD=overwrite`"
  - "Add trybuild pass tests, and tell which bugs each kind of test can catch"
sources:
  - title: "trybuild"
    url: https://docs.rs/trybuild/latest/trybuild/
  - title: "syn, Macro parse_quote"
    url: https://docs.rs/syn/latest/syn/macro.parse_quote.html
  - title: "syn, Function parse2"
    url: https://docs.rs/syn/latest/syn/fn.parse2.html
  - title: "syn, Struct Error"
    url: https://docs.rs/syn/latest/syn/struct.Error.html
  - title: "proc_macro2"
    url: https://docs.rs/proc-macro2/latest/proc_macro2/
  - title: "The Cargo Book, Cargo Targets"
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html
resources:
  - title: "The proc-macro workshop"
    url: https://github.com/dtolnay/proc-macro-workshop
    kind: lab
    note: "trybuild was written for it. Each project's `tests/progress.rs` lists its test cases with `t.pass` and `t.compile_fail`, and you enable them one at a time as your macro grows."
  - title: "cargo-expand"
    url: https://github.com/dtolnay/cargo-expand
    kind: tool
    note: "The `cargo expand` subcommand this course uses. `cargo expand --test NAME` prints an integration test after expansion, with what every derive in it wrote."
---

## Three ways to test a macro

A procedural macro runs inside the compiler, so a test can't simply call it and look at what it returns. There are three ways to test one, and each catches bugs the others can't:

- **Unit tests** call the function that does the work, from tokens to tokens, and check its output: the code it wrote, or its errors.
- **Integration tests** use the macro on real code, in `tests/`, and test what the code it wrote does.
- **UI tests** compile programs that must fail, and compare the compiler's errors, with where they point, against files that hold the expected output. The crate for this is trybuild.

This lesson tests lesson 5's `#[derive(Describe)]` all three ways.

## The crate

`~/lab/describe` is a proc-macro crate on its own this time, with no program beside it: its tests will use it.

```console runnable
$ cd ~/lab
$ cargo new -q --lib describe
$ cd describe
$ cargo add -q syn --features full
$ cargo add -q quote proc-macro2
$ cat Cargo.toml
[package]
name = "describe"
version = "0.1.0"
edition = "2024"

[dependencies]
proc-macro2 = "1.0.107"
quote = "1.0.47"
syn = { version = "3.0.9", features = ["full"] }

[lib]
proc-macro = true
$ cat src/lib.rs
use proc_macro::TokenStream;
use quote::{quote, quote_spanned};
use syn::spanned::Spanned;
use syn::{Data, DeriveInput, Field, Fields, parse_macro_input};

/// `#[derive(Describe)]` on a struct with named fields gives it a method, `describe`, that writes
/// the struct's name, then each field's name and value, the value with its `Display` impl. A field
/// with `#[describe(skip)]` is left out.
#[proc_macro_derive(Describe, attributes(describe))]
pub fn derive_describe(input: TokenStream) -> TokenStream {
    let input = parse_macro_input!(input as DeriveInput);
    expand(&input)
        .unwrap_or_else(syn::Error::into_compile_error)
        .into()
}

/// The `impl` with `describe`, or the reason there can't be one.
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
        return Err(syn::Error::new_spanned(&input.generics, message));
    }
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
    let name = &input.ident;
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
    quote_spanned!(name.span()=> ::std::format!("{}: {}", ::std::stringify!(#name), self.#name))
}

/// Whether a field has `#[describe(skip)]`.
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
$ cargo build -q
```

- `src/lib.rs` is the derive as lesson 5 left it: errors at the enum keyword, the fields and the generics, `quote_spanned!` for each field's part, and `#[describe(skip)]` with every bad option reported.
- `derive_describe` is the macro, and `expand` does the work. The split matters now: `derive_describe` takes and returns `proc_macro::TokenStream`, and `expand` takes a syn `DeriveInput` and returns `proc_macro2::TokenStream`.

## A test can't call the macro

The obvious test makes the macro's input from a string, calls `derive_describe`, and looks at what it returns:

```console runnable
$ sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn derives_from_a_test() {
        let input: TokenStream = "struct Point { x: i32 }".parse().unwrap();
        let output = derive_describe(input);
        assert!(output.to_string().contains("fn describe"));
    }
}
$ cargo test -q

running 1 test
tests::derives_from_a_test --- FAILED

failures:

---- tests::derives_from_a_test stdout ----

thread 'tests::derives_from_a_test' (679036) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/proc_macro/src/bridge/client.rs:200:32:
procedural macro API is used outside of a procedural macro
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::derives_from_a_test

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- It compiles, and panics as it runs: "procedural macro API is used outside of a procedural macro".
- The panic is in `proc_macro`'s `bridge` module. `proc_macro`'s types work through the compiler that's running the macro, and a test has none: `cargo test` runs the test as an ordinary program.

`proc_macro2`'s documentation gives this as one of its two reasons to exist: "Make procedural macros unit testable. As a consequence of being specific to procedural macros, nothing that uses proc_macro can be executed from a unit test. In order for helper libraries or components of a macro to be testable in isolation, they must be implemented using proc_macro2." And: "Types from proc_macro are entirely specific to procedural macros and cannot ever exist in code outside of a procedural macro. Meanwhile proc_macro2 types may exist anywhere including non-macro code."

So a macro keeps its `proc_macro` function thin, a parse, a call and a conversion, and tests the `proc_macro2` function behind it. `expand` is that function.

## parse_quote!

`expand` takes a `DeriveInput`, and syn's `parse_quote!` makes one from Rust written in the test:

```console runnable
$ sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;
    use syn::parse_quote;

    #[test]
    fn describes_each_field() {
        let input: DeriveInput = parse_quote! {
            struct Point {
                x: i32,
                y: i32,
            }
        };
        let output = expand(&input).unwrap();
        println!("{output}");
    }
}
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo test -q -- --nocapture

running 1 test
impl Point { pub fn describe (& self) -> :: std :: string :: String { let parts : :: std :: vec :: Vec < :: std :: string :: String > = :: std :: vec ! [:: std :: format ! ("{}: {}" , :: std :: stringify ! (x) , self . x) , :: std :: format ! ("{}: {}" , :: std :: stringify ! (y) , self . y)] ; :: std :: format ! ("{} {{ {} }}" , :: std :: stringify ! (Point) , parts . join (", ")) } }
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `parse_quote!` is, in syn's words, a "Quasi-quotation macro that accepts input like the quote! macro but uses type inference to figure out a return type for those tokens." `let input: DeriveInput` is what tells it to parse a `DeriveInput`.
- `expand(&input).unwrap()` is the `impl` the derive writes for `Point`, as a `proc_macro2::TokenStream`.
- The first `cargo test -q` passed, with nothing to see: the test asserts nothing yet, and the test harness captures what a passing test prints.
- `-- --nocapture` passes `--nocapture` to the test harness rather than to Cargo, and the test's output is shown. It's the expansion of `#[derive(Describe)]` on `Point`, on one line.
- A `TokenStream` prints with a space between most tokens: `& self`, `:: std :: string :: String`, `stringify ! (x)`. It's for reading and comparing, not for looking good.
- Each run's `running 0 tests` is the crate's doc tests, of which there are none. There are no integration tests yet.

When the tokens aren't what the type needs, `parse_quote!` panics:

```console runnable
$ grep -B1 -A6 'fn parse_quote_panics' src/lib.rs
    #[test]
    fn parse_quote_panics() {
        let input: DeriveInput = parse_quote! {
            let x = 1;
        };
        println!("{}", input.ident);
    }
}
$ cargo test -q parse_quote_panics

running 1 test
tests::parse_quote_panics --- FAILED

failures:

---- tests::parse_quote_panics stdout ----

thread 'tests::parse_quote_panics' (679228) panicked at src/lib.rs:107:34:
expected one of: `struct`, `enum`, `union`
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::parse_quote_panics

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 1 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `let x = 1;` isn't a struct, an enum or a union, so syn's parser of a `DeriveInput` fails, with the message it would give in a macro.
- syn says so: "Panics if the tokens fail to parse as the expected syntax tree type. The caller is responsible for ensuring that the input tokens are syntactically valid." In a test, a panic is a failed test with the reason, which is what you want.

## Comparing with quote!

To check the output, the test can build the output it expects with `quote!` and compare the two as text:

```console runnable
$ sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;
    use syn::parse_quote;

    #[test]
    fn describes_each_field() {
        let input: DeriveInput = parse_quote! {
            struct Point {
                x: i32,
                y: i32,
            }
        };
        let expected = quote! {
            impl Point {
                pub fn describe(&self) -> ::std::string::String {
                    let parts: ::std::vec::Vec<::std::string::String> = ::std::vec![
                        ::std::format!("{}: {}", ::std::stringify!(x), self.x),
                        ::std::format!("{}: {}", ::std::stringify!(y), self.y)
                    ];
                    ::std::format!("{} {{ {} }}", ::std::stringify!(Point), parts.join(", "))
                }
            }
        };
        let output = expand(&input).unwrap();
        assert_eq!(output.to_string(), expected.to_string());
    }
}
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `expected` is what `expand` should write for `Point`, as a `quote!`. Both print the same way, so the strings are equal when the tokens are.
- The spacing inside the `quote!` doesn't matter, only the tokens: `vec![` on one line and its parts on the next compares equal to the output's single line.
- The test pins down the whole expansion, and any change to it is a failure.

Any change, including one that makes no difference:

```console runnable
$ sed -i 's/#(#parts),\*/#(#parts,)*/' src/lib.rs
$ grep -n 'vec!\[#' src/lib.rs
57:                let parts: ::std::vec::Vec<::std::string::String> = ::std::vec![#(#parts,)*];
$ cargo test -q

running 1 test
tests::describes_each_field --- FAILED

failures:

---- tests::describes_each_field stdout ----

thread 'tests::describes_each_field' (679471) panicked at src/lib.rs:113:9:
assertion `left == right` failed
  left: "impl Point { pub fn describe (& self) -> :: std :: string :: String { let parts : :: std :: vec :: Vec < :: std :: string :: String > = :: std :: vec ! [:: std :: format ! (\"{}: {}\" , :: std :: stringify ! (x) , self . x) , :: std :: format ! (\"{}: {}\" , :: std :: stringify ! (y) , self . y) ,] ; :: std :: format ! (\"{} {{ {} }}\" , :: std :: stringify ! (Point) , parts . join (\", \")) } }"
 right: "impl Point { pub fn describe (& self) -> :: std :: string :: String { let parts : :: std :: vec :: Vec < :: std :: string :: String > = :: std :: vec ! [:: std :: format ! (\"{}: {}\" , :: std :: stringify ! (x) , self . x) , :: std :: format ! (\"{}: {}\" , :: std :: stringify ! (y) , self . y)] ; :: std :: format ! (\"{} {{ {} }}\" , :: std :: stringify ! (Point) , parts . join (\", \")) } }"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::describes_each_field

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
$ sed -i 's/#(#parts,)\*/#(#parts),*/' src/lib.rs
```

- `#(#parts,)*` puts the comma inside the repetition, so the last part gets one too: `vec![a, b,]`. A trailing comma in `vec!` changes nothing, and the macro works as before.
- The test fails anyway. `left` is the output and `right` the expected, and the only difference is `self . y) ,]` against `self . y)]`.

A test of the whole text is right for a small expansion whose every token matters. For a larger one it fails on each change, and it's easy to update without reading.

## Checking the parts

A test can check only what matters, parsing the output back into a syntax tree. syn's `parse2` does that: "Parse a proc-macro2 token stream into the chosen syntax tree node." The tests change:

```console runnable
$ sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;
    use syn::{ImplItem, ItemImpl, parse_quote};

    /// The struct `expand` is tested on: two fields, one of them skipped.
    fn post() -> DeriveInput {
        parse_quote! {
            struct Post {
                title: String,
                #[describe(skip)]
                tags: Vec<String>,
            }
        }
    }

    #[test]
    fn writes_one_method_named_describe() {
        let output = expand(&post()).unwrap();
        let item: ItemImpl = syn::parse2(output).unwrap();
        assert_eq!(item.items.len(), 1);
        let ImplItem::Fn(method) = &item.items[0] else {
            panic!("the impl holds something other than a method");
        };
        assert_eq!(method.sig.ident, "describe");
    }

    #[test]
    fn leaves_out_skipped_fields() {
        let output = expand(&post()).unwrap().to_string();
        assert!(output.contains("title"));
        assert!(!output.contains("tags"));
    }
}
$ cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `post()` builds the input both tests use, a `Post` with a skipped field. Its return type, `DeriveInput`, is in the function's signature, so `parse_quote!` needs no annotation.
- `syn::parse2(output)` parses the output as an `ItemImpl`, an `impl` block. If the derive wrote something else, the `unwrap()` panics with the parse error. And `parse2` checks that nothing is left over: "This function enforces that the input is fully parsed. If there are any unparsed tokens at the end of the stream, an error is returned."
- `item.items` is the list of what's inside the `impl`. `let ... else` takes the first one apart as an `ImplItem::Fn`, a method.
- `assert_eq!(method.sig.ident, "describe")` compares an `Ident` with a string: `Ident` can be compared with any type that's an `AsRef<str>`.
- `leaves_out_skipped_fields` checks one thing about the text: that `tags` isn't in it, anywhere. That test doesn't care how `describe` is written, and will pass whatever the output looks like, as long as the field is left out.

## Testing the errors

An `Err` from `expand` is a `syn::Error`, and its `to_string()` is its message. Two tests are added:

```console runnable
$ sed -n '/fn rejects_enums/,$p' src/lib.rs
    fn rejects_enums() {
        let input: DeriveInput = parse_quote! {
            enum Shape {
                Circle,
            }
        };
        let error = expand(&input).unwrap_err();
        assert_eq!(error.to_string(), "Describe needs a struct, not an enum");
    }

    #[test]
    fn reports_every_bad_option() {
        let input: DeriveInput = parse_quote! {
            struct Post {
                #[describe(hide)]
                title: String,
                #[describe(skp)]
                likes: u32,
            }
        };
        let error = expand(&input).unwrap_err();
        println!("{error}");
        let messages: Vec<String> = error.into_iter().map(|error| error.to_string()).collect();
        assert_eq!(messages, ["expected `skip`", "expected `skip`"]);
    }
}
$ cargo test -q

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo test -q reports_every -- --nocapture

running 1 test
expected `skip`
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.00s
```

- `rejects_enums` takes the error out with `unwrap_err()`, which panics if `expand` returned `Ok`, and compares its message.
- `reports_every_bad_option` has two bad options, so the error is two errors combined. syn's `combine`: "Add another error message to self such that when to_compile_error() is called, both errors will be emitted together."
- `println!("{error}")` printed ``expected `skip` `` once. A combined error's `to_string()` is the first message only.
- `error.into_iter()` gives each of the combined errors, one by one: `syn::Error` implements `IntoIterator` with `Item = Error`. Their messages are collected into a `Vec<String>`, which can be compared with an array of `&str`.

These tests check each error's message. They can't check where it points: the input came from `parse_quote!` in a test, not from a file the compiler is reading, and an error's place in a file is what a user sees. trybuild tests that.

## Integration tests

A unit test checks the tokens the derive writes. Whether those tokens are code that compiles and does the right thing is a question for the compiler: integration tests in `tests/` use the derive on real structs. The Cargo Book: "Files located under the tests directory are integration tests. When you run cargo test, Cargo will compile each of these files as a separate crate, and execute them."

```console runnable
$ mkdir tests
$ cat tests/describe.rs
use describe::Describe;

#[derive(Describe)]
struct Point {
    x: i32,
    y: i32,
}

#[derive(Describe)]
struct Post {
    title: String,
    #[describe(skip)]
    tags: Vec<String>,
    likes: u32,
}

#[test]
fn describes_a_point() {
    let point = Point { x: 1, y: -2 };
    assert_eq!(point.describe(), "Point { x: 1, y: -2 }");
}

#[test]
fn leaves_out_skipped_fields() {
    let post = Post {
        title: "Testing".to_string(),
        tags: vec!["rust".to_string()],
        likes: 3,
    };
    assert_eq!(post.describe(), "Post { title: Testing, likes: 3 }");
    assert_eq!(post.tags.len(), 1);
}
$ cargo test -q --test describe

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `use describe::Describe;` imports the derive from the crate, as a user would. A proc-macro crate can't use its own macros: they're compiled into it, and run by the compiler when another crate is built. An integration test is another crate.
- Each `#[derive(Describe)]` runs as the test file is compiled, and the tests call the `describe` it wrote.
- `--test describe` runs this file's tests only. The name is the file's, without `.rs`.
- `assert_eq!(post.tags.len(), 1)` reads `tags`, the field `describe` skips. Without it, the compiler would warn that the field is never read.

## trybuild

Errors are what the compiler shows a user: a message, a file, a line, a column and a caret. trybuild's documentation: "Trybuild is a test harness for invoking rustc on a set of test cases and asserting that any resulting error messages are the ones intended." It's a dev-dependency, and a test of its own:

```console runnable
$ cargo add -q --dev trybuild
$ sed -n '/dev-dependencies/,$p' Cargo.toml
[dev-dependencies]
trybuild = "1.0.122"
$ cat tests/ui.rs
#[test]
fn ui() {
    let t = trybuild::TestCases::new();
    t.compile_fail("tests/ui/*.rs");
}
$ mkdir tests/ui
$ cat tests/ui/enum.rs
use describe::Describe;

#[derive(Describe)]
enum Shape {
    Circle,
    Square,
}

fn main() {}
$ cat tests/ui/bad-options.rs
use describe::Describe;

#[derive(Describe)]
struct Post {
    #[describe(hide)]
    title: String,
    #[describe(skp)]
    likes: u32,
}

fn main() {}
$ cat tests/ui/not-display.rs
use describe::Describe;

#[derive(Describe)]
struct Post {
    title: String,
    tags: Vec<String>,
}

fn main() {}
$ cargo test -q --test ui

running 1 test
   Compiling proc-macro2 v1.0.107
   Compiling quote v1.0.47
   Compiling unicode-ident v1.0.27
   Compiling syn v3.0.9
   Compiling describe v0.1.0 (/home/learner/lab/describe)
    Checking describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.62s


test tests/ui/bad-options.rs ... wip

NOTE: writing the following output to `wip/bad-options.stderr`.
Move this file to `tests/ui/bad-options.stderr` to accept it as correct.
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error: expected `skip`
 --> tests/ui/bad-options.rs:5:16
  |
5 |     #[describe(hide)]
  |                ^^^^

error: expected `skip`
 --> tests/ui/bad-options.rs:7:16
  |
7 |     #[describe(skp)]
  |                ^^^
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈

test tests/ui/enum.rs ... wip

NOTE: writing the following output to `wip/enum.stderr`.
Move this file to `tests/ui/enum.stderr` to accept it as correct.
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error: Describe needs a struct, not an enum
 --> tests/ui/enum.rs:4:1
  |
4 | enum Shape {
  | ^^^^
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈

test tests/ui/not-display.rs ... wip

NOTE: writing the following output to `wip/not-display.stderr`.
Move this file to `tests/ui/not-display.stderr` to accept it as correct.
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error[E0277]: `Vec<String>` doesn't implement `std::fmt::Display`
 --> tests/ui/not-display.rs:6:5
  |
6 |     tags: Vec<String>,
  |     ^^^^ `Vec<String>` cannot be formatted with the default formatter
  |
  = help: the trait `std::fmt::Display` is not implemented for `Vec<String>`
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈



ui --- FAILED

failures:

---- ui stdout ----

thread 'ui' (680249) panicked at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/trybuild-1.0.122/src/run.rs:106:13:
successfully created new stderr files for 3 test cases
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    ui

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 2.26s

error: test failed, to rerun pass `--test ui`
$ ls wip
bad-options.stderr
enum.stderr
not-display.stderr
```

- `cargo add --dev trybuild` puts trybuild under `[dev-dependencies]`: it's built for tests, not for users of the crate.
- `tests/ui.rs` is an integration test with one test, `ui`. `TestCases::new()` makes the list of cases, and `compile_fail("tests/ui/*.rs")` adds every file that matches the glob as a case that must fail to compile.
- Each case is a whole program, with a `fn main() {}`, which uses the derive the way a user could get wrong: on an enum, with two bad options, and on a field whose type has no `Display`.
- `tests/ui/` isn't a test target of its own: Cargo makes one from each `.rs` file directly in `tests/`, and from a folder in `tests/` only if it has a `main.rs`.

The first run failed, as it must:

- trybuild made a crate of its own in `target/tests/trybuild/describe`, named `describe-tests`, and checked each case in it. "Checking", not "Compiling": a case that must fail only needs `cargo check`.
- Each case printed `wip` and the compiler's output for it. The docs: "if a test case is being run as compile_fail but a corresponding *.stderr file does not exist, the test runner will save the actual compiler output with the right filename into a directory called wip within the directory containing Cargo.toml."
- The test panicked with "successfully created new stderr files for 3 test cases", and `ls wip` shows them.

That output is what this lesson's derive should give, so it can be accepted.

## Accepting the output

Moving the files from `wip/` to `tests/ui/` accepts them. trybuild has a shorter way: "Alternatively, run cargo test with the environment variable TRYBUILD=overwrite to skip the wip directory and write all compiler output directly in place."

```console runnable
$ TRYBUILD=overwrite cargo test -q --test ui

running 1 test
    Checking describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s


test tests/ui/bad-options.rs ... wip

NOTE: writing the following output to `tests/ui/bad-options.stderr`.
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error: expected `skip`
 --> tests/ui/bad-options.rs:5:16
  |
5 |     #[describe(hide)]
  |                ^^^^

error: expected `skip`
 --> tests/ui/bad-options.rs:7:16
  |
7 |     #[describe(skp)]
  |                ^^^
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈

test tests/ui/enum.rs ... wip

NOTE: writing the following output to `tests/ui/enum.stderr`.
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error: Describe needs a struct, not an enum
 --> tests/ui/enum.rs:4:1
  |
4 | enum Shape {
  | ^^^^
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈

test tests/ui/not-display.rs ... wip

NOTE: writing the following output to `tests/ui/not-display.stderr`.
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error[E0277]: `Vec<String>` doesn't implement `std::fmt::Display`
 --> tests/ui/not-display.rs:6:5
  |
6 |     tags: Vec<String>,
  |     ^^^^ `Vec<String>` cannot be formatted with the default formatter
  |
  = help: the trait `std::fmt::Display` is not implemented for `Vec<String>`
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈



.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.07s

$ ls tests/ui
bad-options.rs
bad-options.stderr
enum.rs
enum.stderr
not-display.rs
not-display.stderr
$ rm -r wip
$ cat tests/ui/enum.stderr
error: Describe needs a struct, not an enum
 --> tests/ui/enum.rs:4:1
  |
4 | enum Shape {
  | ^^^^
$ cat tests/ui/bad-options.stderr
error: expected `skip`
 --> tests/ui/bad-options.rs:5:16
  |
5 |     #[describe(hide)]
  |                ^^^^

error: expected `skip`
 --> tests/ui/bad-options.rs:7:16
  |
7 |     #[describe(skp)]
  |                ^^^
$ cat tests/ui/not-display.stderr
error[E0277]: `Vec<String>` doesn't implement `std::fmt::Display`
 --> tests/ui/not-display.rs:6:5
  |
6 |     tags: Vec<String>,
  |     ^^^^ `Vec<String>` cannot be formatted with the default formatter
  |
  = help: the trait `std::fmt::Display` is not implemented for `Vec<String>`
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead
$ cargo test -q --test ui

running 1 test
    Checking describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s


test tests/ui/bad-options.rs ... ok
test tests/ui/enum.rs ... ok
test tests/ui/not-display.rs ... ok


.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.07s
```

- With `TRYBUILD=overwrite`, each case's output was written next to it, to `tests/ui/NAME.stderr`, and the test passed.
- `rm -r wip` removes the first run's files, which aren't needed now.
- Each `.stderr` file is what a user would see, with the path relative to the crate: `tests/ui/enum.rs:4:1`. The `-->` line and the caret are part of what's compared, so a test pins down where each error points, not only its message.
- `bad-options.stderr` has both errors, at `hide` and `skp`.
- `not-display.stderr` isn't the derive's error. It's rustc's E0277, in the code the derive wrote, at `tags`, because `part` uses `quote_spanned!`. A UI test can check errors the compiler finds after the macro has run, as well as the macro's own.
- The last run checked each case against its file: three `ok`s.

## What only trybuild sees

Lesson 5 moved the enum error from the derive to the `enum` keyword. Suppose a change moves it back, by putting the call site's span in the error:

```console runnable
$ sed -i 's/syn::Error::new(data.enum_token.span, message)/syn::Error::new(proc_macro2::Span::call_site(), message)/' src/lib.rs
$ cargo test -q
warning: unused variable: `data`
  --> src/lib.rs:21:20
   |
21 |         Data::Enum(data) => {
   |                    ^^^^ help: if this is intentional, prefix it with an underscore: `_data`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default


running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
   Compiling describe v0.1.0 (/home/learner/lab/describe)
warning: unused variable: `data`
  --> /home/learner/lab/describe/src/lib.rs:21:20
   |
21 |         Data::Enum(data) => {
   |                    ^^^^ help: if this is intentional, prefix it with an underscore: `_data`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `describe` (lib) generated 1 warning (run `cargo fix --lib -p describe` to apply 1 suggestion)
    Checking describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.20s


test tests/ui/bad-options.rs ... ok
test tests/ui/enum.rs ... mismatch

EXPECTED:
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error: Describe needs a struct, not an enum
 --> tests/ui/enum.rs:4:1
  |
4 | enum Shape {
  | ^^^^
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈

ACTUAL OUTPUT:
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error: Describe needs a struct, not an enum
 --> tests/ui/enum.rs:3:10
  |
3 | #[derive(Describe)]
  |          ^^^^^^^^
  |
  = note: this error originates in the derive macro `Describe` (in Nightly builds, run with -Z macro-backtrace for more info)
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
note: If the actual output is the correct output you can bless it by rerunning
      your test with the environment variable TRYBUILD=overwrite

test tests/ui/not-display.rs ... ok


ui --- FAILED

failures:

---- ui stdout ----

thread 'ui' (680768) panicked at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/trybuild-1.0.122/src/run.rs:103:13:
1 of 3 tests failed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    ui

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.26s

error: test failed, to rerun pass `--test ui`
$ sed -i 's/syn::Error::new(proc_macro2::Span::call_site(), message)/syn::Error::new(data.enum_token.span, message)/' src/lib.rs
```

- The four unit tests passed: the message is the same, and they can't see where it points.
- The two integration tests passed: a struct's `describe` didn't change.
- The UI test failed. `enum.rs` is a `mismatch`, and trybuild shows both outputs: `EXPECTED` points at `enum`, line 4, column 1, and `ACTUAL OUTPUT` at `Describe` in the derive, line 3, column 10.
- rustc's warning, `unused variable: data`, came twice: once as the crate built for the tests, and once as trybuild built it again for its cases. The enum's `data` was only used for its `enum_token`.

The `sed` at the end puts the span back.

## Changing a message

When a message changes on purpose, the `.stderr` files have to change with it, and trybuild advises a way to check the new files: "You’ll want to check git diff afterward to be sure the compiler’s output is what you had in mind." `cargo new` made the crate a git repository, and `git add` puts the files as they are now in git's index, which `git diff` compares with:

```console runnable
$ git add tests
$ sed -n '/Data::Enum(data)/,/^        }/p' src/lib.rs
        Data::Enum(data) => {
            let message = format!("Describe needs a struct, and `{}` is an enum", input.ident);
            return Err(syn::Error::new(data.enum_token.span, message));
        }
$ cargo test -q

running 4 tests
tests::rejects_enums --- FAILED
...
failures:

---- tests::rejects_enums stdout ----

thread 'tests::rejects_enums' (681021) panicked at src/lib.rs:130:9:
assertion `left == right` failed
  left: "Describe needs a struct, and `Shape` is an enum"
 right: "Describe needs a struct, not an enum"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::rejects_enums

test result: FAILED. 3 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
$ TRYBUILD=overwrite cargo test -q --test ui

running 1 test
   Compiling describe v0.1.0 (/home/learner/lab/describe)
    Checking describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.21s


test tests/ui/bad-options.rs ... ok
test tests/ui/enum.rs ... wip

NOTE: writing the following output to `tests/ui/enum.stderr`.
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈
error: Describe needs a struct, and `Shape` is an enum
 --> tests/ui/enum.rs:4:1
  |
4 | enum Shape {
  | ^^^^
┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈┈

test tests/ui/not-display.rs ... ok


.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.27s

$ git diff tests/ui
diff --git a/tests/ui/enum.stderr b/tests/ui/enum.stderr
index 17987f6..c55e76c 100644
--- a/tests/ui/enum.stderr
+++ b/tests/ui/enum.stderr
@@ -1,4 +1,4 @@
-error: Describe needs a struct, not an enum
+error: Describe needs a struct, and `Shape` is an enum
  --> tests/ui/enum.rs:4:1
   |
 4 | enum Shape {
$ sed -n '/let error = expand(&input).unwrap_err();/,/^        );/p' src/lib.rs | head -5
        let error = expand(&input).unwrap_err();
        assert_eq!(
            error.to_string(),
            "Describe needs a struct, and `Shape` is an enum"
        );
$ cargo test -q

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
   Compiling describe v0.1.0 (/home/learner/lab/describe)
    Checking describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.21s


test tests/ui/bad-options.rs ... ok
test tests/ui/enum.rs ... ok
test tests/ui/not-display.rs ... ok


.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.28s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- The enum's message names the enum now, with `format!` and `input.ident`.
- `cargo test -q` failed in the unit tests: `rejects_enums` compares the old message. Cargo stops at the first test target that fails, so the integration and UI tests didn't run. Cargo's documentation: "Use --no-fail-fast to run as many tests as possible without stopping at the first failure."
- `TRYBUILD=overwrite cargo test -q --test ui` wrote the new output. `enum.rs ... wip` is the case whose file changed, and the other two are still `ok`.
- `git diff tests/ui` shows the one line that changed, and nothing else: the same place, the new message. That's the check trybuild asks for.
- The unit test gets the new message too, with the `assert_eq!` over four lines, the way rustfmt lays out a call whose arguments are this long.
- `cargo test -q` passes, with four groups of results: the unit tests, the integration tests, the UI test and the doc tests.

## Pass tests

trybuild can also run programs that must compile, and run without a panic. The docs: "Pass tests are considered to succeed if they compile successfully and have a main function that does not panic when the compiled binary is executed."

```console runnable
$ mkdir tests/pass
$ cat tests/pass/post.rs
use describe::Describe;

#[derive(Describe)]
struct Post {
    title: String,
    #[describe(skip)]
    tags: Vec<String>,
}

fn main() {
    let post = Post {
        title: "Testing".to_string(),
        tags: Vec::new(),
    };
    assert_eq!(post.describe(), "Post { title: Testing }");
    assert!(post.tags.is_empty());
}
$ cat tests/ui.rs
#[test]
fn ui() {
    let t = trybuild::TestCases::new();
    t.compile_fail("tests/ui/*.rs");
    t.pass("tests/pass/*.rs");
}
$ cargo test -q --test ui

running 1 test
   Compiling unicode-ident v1.0.27
   Compiling proc-macro2 v1.0.107
   Compiling quote v1.0.47
   Compiling syn v3.0.9
   Compiling describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.18s


test tests/ui/bad-options.rs [should fail to compile] ... ok
test tests/ui/enum.rs [should fail to compile] ... ok
test tests/ui/not-display.rs [should fail to compile] ... ok
test tests/pass/post.rs [should pass] ... ok


.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 2.54s
```

- `tests/pass/post.rs` is a program that uses the derive and checks what `describe` returns with `assert_eq!`. If it panics, the case fails.
- `t.pass("tests/pass/*.rs")` adds it to the same `TestCases`. With cases of both kinds, trybuild says what each one is expected to do: `[should fail to compile]` or `[should pass]`.
- `Compiling describe-tests` this time, not `Checking`: a pass case is built and run, not only checked.

trybuild's documentation says what pass tests are for: "Ordinarily you would just have Cargo run such tests directly, but being able to combine modes like this could be useful for workshops in which participants work through test cases enabling one at a time." For a crate's own tests, integration tests like `tests/describe.rs` do the same job, and each failure is a test of its own.

## A case that compiles

A case in `compile_fail` that compiles is a failure too. The docs: "A compile_fail test that fails to fail to compile is also a failure." To see it, the pass case is copied into `tests/ui/`:

```console runnable
$ cp tests/pass/post.rs tests/ui/post.rs
$ cargo test -q --test ui

running 1 test
   Compiling describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s


test tests/ui/bad-options.rs [should fail to compile] ... ok
test tests/ui/enum.rs [should fail to compile] ... ok
test tests/ui/not-display.rs [should fail to compile] ... ok
test tests/ui/post.rs [should fail to compile] ... error
Expected test case to fail to compile, but it succeeded.

test tests/pass/post.rs [should pass] ... ok


ui --- FAILED

failures:

---- ui stdout ----

thread 'ui' (681558) panicked at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/trybuild-1.0.122/src/run.rs:103:13:
1 of 5 tests failed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    ui

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.40s

error: test failed, to rerun pass `--test ui`
$ rm tests/ui/post.rs
```

- `tests/ui/post.rs` matches the `compile_fail` glob, compiles, and is an `error`: "Expected test case to fail to compile, but it succeeded."
- The same file in `tests/pass/` is `ok`.

This is the failure you'd see when a macro stops rejecting what it should: an error that went missing.

## The whole suite

```console runnable
$ cargo test -q

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
   Compiling describe-tests v0.0.0 (/home/learner/lab/describe/target/tests/trybuild/describe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s


test tests/ui/bad-options.rs [should fail to compile] ... ok
test tests/ui/enum.rs [should fail to compile] ... ok
test tests/ui/not-display.rs [should fail to compile] ... ok
test tests/pass/post.rs [should pass] ... ok


.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.24s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ find tests -type f | sort
tests/describe.rs
tests/pass/post.rs
tests/ui.rs
tests/ui/bad-options.rs
tests/ui/bad-options.stderr
tests/ui/enum.rs
tests/ui/enum.stderr
tests/ui/not-display.rs
tests/ui/not-display.stderr
```

- Four groups of results: the four unit tests in `src/lib.rs`, the two integration tests in `tests/describe.rs`, the one `ui` test in `tests/ui.rs` with its four trybuild cases, and the doc tests, of which there are none.
- `tests/` holds two test targets, `describe.rs` and `ui.rs`, and the cases and expected outputs trybuild reads.

## Seeing an expansion

`cargo expand` prints a target after macro expansion, and `--test NAME` picks an integration test:

```console runnable
$ cargo expand -q --test describe | sed -n '/^impl Point/,/^}/p'

impl Point {
    pub fn describe(&self) -> ::std::string::String {
        let parts: ::std::vec::Vec<::std::string::String> = ::alloc::boxed::box_assume_init_into_vec_unsafe(
            ::alloc::intrinsics::write_box_via_move(
                ::alloc::boxed::Box::new_uninit(),
                [
                    ::alloc::__export::must_use({
                        ::alloc::fmt::format(format_args!("{0}: {1}", "x", self.x))
                    }),
                    ::alloc::__export::must_use({
                        ::alloc::fmt::format(format_args!("{0}: {1}", "y", self.y))
                    }),
                ],
            ),
        );
        ::alloc::__export::must_use({
            ::alloc::fmt::format(
                format_args!("{0} {{ {1} }}", "Point", parts.join(", ")),
            )
        })
    }
}
```

- This is the `impl` that `#[derive(Describe)]` wrote for `Point` in `tests/describe.rs`.
- `cargo expand` expands every macro, so `vec!` and `format!` are expanded as well, into the standard library's internals: `::alloc::fmt::format(format_args!(...))`. `stringify!(x)` is the literal `"x"`.
- It's for reading, when a test fails and the code the derive wrote is the question. The `to_string()` that `--nocapture` printed shows the derive's own output, before the other macros in it are expanded.

## Which test catches what

The bugs this lesson planted, and what caught them:

- A change to the tokens that changes nothing, `#(#parts,)*`: only a unit test that compares the whole text, and that's a false alarm.
- A skipped field that's described: a unit test that looks for the field's name, and an integration test that calls `describe`.
- A wrong message: the unit tests that compare messages, and the UI tests.
- An error that points at the wrong place: the UI tests only.
- Code that doesn't compile or does the wrong thing: integration tests, and trybuild's pass tests.

trybuild's advice on what's worth a UI test: "A common use would be for testing specific targeted error messages emitted by a procedural macro." And on what isn't: "As a negative example, please don’t write compile-fail tests simply calling all of your public APIs with arguments of the wrong type; there would be no benefit." A case like `not-display.rs` pins down rustc's own wording as well, its help and its note, so a new version of Rust can change it. The docs list that as one reason such a test fails: "the compiler’s output can change because our crate or one of our dependencies broke something, or as a consequence of changes in the Rust compiler."

## Check yourself

```quiz
id: proc-macro-api
question: "A unit test makes a `proc_macro::TokenStream` from a string with `parse()` and passes it to `derive_describe`. What happens?"
options:
  - text: "It compiles, and panics as it runs: \"procedural macro API is used outside of a procedural macro\""
    correct: true
  - text: "It doesn't compile: `proc_macro` can't be used in a test"
    why: "It compiled. `proc_macro`'s types work through the compiler that's running a macro, and that's checked as the test runs."
  - text: "`derive_describe` returns an empty `TokenStream`"
    why: "The `parse()` panicked before `derive_describe` was called."
explain: "proc_macro2: \"nothing that uses proc_macro can be executed from a unit test\"."
```

```quiz
id: thin-macro
question: "Why does Describe do its work in `expand`, on `proc_macro2` types, and keep `derive_describe` to a parse, a call and a conversion?"
options:
  - text: "So that the work can be called from unit tests, where `proc_macro2` types can exist and `proc_macro`'s can't"
    correct: true
  - text: "The compiler only accepts a `#[proc_macro_derive]` function that's that short"
    why: "Any function with the right signature works. The split is for the tests."
  - text: "`proc_macro2` makes the expansion faster"
    why: "Inside a macro, `proc_macro2` wraps `proc_macro`. Its documentation gives two reasons for it, and one is \"Make procedural macros unit testable\"."
explain: "The `proc_macro` function stays too small to need tests of its own."
```

```quiz
id: parse-quote
question: "In `let input: DeriveInput = parse_quote! { struct Point { x: i32 } };`, what makes `parse_quote!` parse a `DeriveInput`?"
options:
  - text: "The type the result must have, found by type inference: here the `let`'s annotation"
    correct: true
  - text: "The `struct` keyword at the start of the tokens"
    why: "With `let input: syn::ItemStruct`, the same tokens parse as an `ItemStruct`. syn: it \"uses type inference to figure out a return type for those tokens.\""
  - text: "`parse_quote!` always returns a `DeriveInput`"
    why: "It returns any syntax tree node that implements `Parse`. `post()` returned one with no annotation: the function's return type was enough."
explain: "When the tokens don't parse as that type, `parse_quote!` panics, as it did on `let x = 1;`."
```

```quiz
id: trailing-comma
question: "`#(#parts),*` became `#(#parts,)*`, and the test comparing the whole output with a `quote!` failed. Was the macro broken?"
options:
  - text: "No. `vec![a, b,]` is the same vector, but the tokens differ by a comma, and that test compares tokens"
    correct: true
  - text: "Yes: `vec!` rejects a trailing comma"
    why: "It accepts one. The integration tests would have caught a `vec!` that didn't compile."
  - text: "Yes: the last field is left out"
    why: "Both parts were in the output: `self . y) ,]` against `self . y)]`."
explain: "A test of the whole text pins down how the code is written, so it fails on changes that don't matter too."
```

```quiz
id: parse2
question: "`syn::parse2::<ItemImpl>(output)` is given an `impl` block followed by a `fn`. What does it return?"
options:
  - text: "An error, since tokens are left after the `impl`"
    correct: true
  - text: "The `impl`, ignoring the rest"
    why: "syn: \"This function enforces that the input is fully parsed. If there are any unparsed tokens at the end of the stream, an error is returned.\""
  - text: "An `ItemImpl` holding both"
    why: "An `ItemImpl` is one `impl` block, and a `fn` after it isn't part of it."
explain: "That makes `parse2` a check that the output is one `impl`, and nothing else."
```

```quiz
id: combined
question: "A combined `syn::Error` holds two errors, and `println!(\"{error}\")` printed one message. How does a test check both?"
options:
  - text: "With `error.into_iter()`, which gives each of the combined errors"
    correct: true
  - text: "With `{error:#}`, which prints all of them"
    why: "Its `to_string()` was the first message only. `syn::Error` implements `IntoIterator` with `Item = Error`, for this."
  - text: "It can't: only `to_compile_error()` sees them"
    why: "`into_iter()` collected both into `[\"expected `skip`\", \"expected `skip`\"]`."
explain: "Each error's own `to_string()` is its message."
```

```quiz
id: span-regression
question: "The enum's error was moved to `Span::call_site()`. Which of Describe's tests failed?"
options:
  - text: "Only the UI test: `enum.rs` was a mismatch at line 3, column 10"
    correct: true
  - text: "The unit test of the enum's error, and the UI test"
    why: "The unit test compares the message, which didn't change. It can't see where an error points."
  - text: "None: the message was the same"
    why: "A `.stderr` file holds the `-->` line and the caret too, and those changed."
explain: "Where an error points is only tested by compiling a program, as trybuild does."
```

```quiz
id: wip
question: "A `compile_fail` case has no `.stderr` file. What does a plain `cargo test` do?"
options:
  - text: "It writes the compiler's output to `wip/NAME.stderr`, and the test fails"
    correct: true
  - text: "It writes `tests/ui/NAME.stderr`, and the test passes"
    why: "That's `TRYBUILD=overwrite`. Without it, the output goes to `wip/`, for you to move once you've read it."
  - text: "The case passes, as long as it fails to compile"
    why: "The test panicked: \"successfully created new stderr files for 3 test cases\"."
explain: "trybuild: \"handwriting them is not recommended\"."
```

```quiz
id: pass
question: "When does a trybuild case added with `t.pass(...)` succeed?"
options:
  - text: "When it compiles, and its `main` runs without a panic"
    correct: true
  - text: "When it compiles"
    why: "trybuild runs it too: \"have a main function that does not panic when the compiled binary is executed.\""
  - text: "When its output matches a `.stdout` file"
    why: "Pass cases have no expected output. An `assert_eq!` in `main` is how `post.rs` checks what `describe` returns."
explain: "The same case copied into `tests/ui/` was an error: \"Expected test case to fail to compile, but it succeeded.\""
```

```quiz
id: own-macro
question: "Why are Describe's integration tests in `tests/`, rather than in a `#[cfg(test)]` module in `src/lib.rs`?"
options:
  - text: "A proc-macro crate can't use its own macros: they run when another crate is compiled, and each file in `tests/` is one"
    correct: true
  - text: "A `#[cfg(test)]` module can't use `#[derive]`"
    why: "It can use any derive from another crate. It's `Describe`, compiled into this crate, that it can't use."
  - text: "Integration tests run faster"
    why: "Each one is a separate crate, compiled and linked on its own, which is slower if anything."
explain: "The Cargo Book: Cargo \"will compile each of these files as a separate crate, and execute them.\""
```

```command
id: overwrite
question: "The derive's messages changed on purpose. Run the UI test, `tests/ui.rs`, and only it, so that trybuild writes the compiler's new output to the `.stderr` files."
accept: [TRYBUILD=overwrite cargo test --test ui]
pattern: '^TRYBUILD=overwrite cargo test( -q)? --test ui$'
placeholder: TRYBUILD=…
```

```command
id: nocapture
question: "Run the crate's tests, showing what they print even when they pass."
accept: [cargo test -- --nocapture]
pattern: '^cargo test( -q)? -- --nocapture$'
placeholder: cargo test …
```

## Practice

```task
id: unit
title: Unit tests for an expansion
goal: |
  `~/lab/fieldnames` has a derive, `FieldNames`, that gives a struct an associated function, `field_names`, returning the names of its fields in order. `#[field_names(rename = "NAME")]` lists a field under another name, and `#[field_names(skip)]` leaves it out. It works, and it has no tests.

  Write unit tests of `expand` in a `#[cfg(test)] mod tests` at the end of `src/lib.rs`, with their input made by `parse_quote!`, so that they pin down what the derive does:

  - the names, in order, renamed and skipped as the attributes say, for a struct with generics too;
  - the errors' messages: an enum is `FieldNames needs a struct, not an enum`, and a tuple struct `FieldNames needs named fields`;
  - every option that isn't `skip` or `rename` is reported, each one ``expected `skip` or `rename` ``.

  The checks plant one bug at a time in the code above `#[cfg(test)]`, and your tests must fail on each one, and pass on the macro as it is. Don't change the macro.
hints:
  - "`expand(&input).unwrap().to_string()` is the output as text. Compare it with the `to_string()` of a `quote!` of what it should be: `quote!` in a test can interpolate a slice of `&str` with `#(#names),*`, as string literals."
  - "A test of an error takes `expand(&input).unwrap_err()`. Its `to_string()` is the first message only: `into_iter()` gives every error that was combined into it."
  - "The output of a struct with generics starts `impl<T> Wrapper<T>`, and the type's bounds stay in the `<...>` after `impl`, as `split_for_impl` writes them."
folder: /home/learner/lab/fieldnames
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/fieldnames/Cargo.toml ]; then
    macros /home/learner/lab/fieldnames 'proc-macro2 = "1"
  quote = "1"
  syn = "3"'
    cat > /home/learner/lab/fieldnames/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::quote;
  use syn::spanned::Spanned;
  use syn::{Data, DeriveInput, Field, Fields, LitStr, parse_macro_input};

  /// `#[derive(FieldNames)]` gives a struct with named fields an associated function, `field_names`,
  /// that returns the names of its fields, in order. `#[field_names(rename = "NAME")]` lists a field
  /// under another name, and `#[field_names(skip)]` leaves it out.
  #[proc_macro_derive(FieldNames, attributes(field_names))]
  pub fn derive_field_names(input: TokenStream) -> TokenStream {
      let input = parse_macro_input!(input as DeriveInput);
      expand(&input)
          .unwrap_or_else(syn::Error::into_compile_error)
          .into()
  }

  /// The `impl` with `field_names`, or the reason there can't be one.
  fn expand(input: &DeriveInput) -> syn::Result<proc_macro2::TokenStream> {
      let data = match &input.data {
          Data::Struct(data) => data,
          Data::Enum(data) => {
              let message = "FieldNames needs a struct, not an enum";
              return Err(syn::Error::new(data.enum_token.span, message));
          }
          Data::Union(data) => {
              let message = "FieldNames needs a struct, not a union";
              return Err(syn::Error::new(data.union_token.span, message));
          }
      };
      let Fields::Named(fields) = &data.fields else {
          let message = "FieldNames needs named fields";
          return Err(syn::Error::new(data.fields.span(), message));
      };
      let mut names = Vec::new();
      let mut errors: Option<syn::Error> = None;
      for field in &fields.named {
          match listed_name(field) {
              Ok(Some(name)) => names.push(name),
              Ok(None) => {}
              Err(error) => match &mut errors {
                  Some(first) => first.combine(error),
                  None => errors = Some(error),
              },
          }
      }
      if let Some(errors) = errors {
          return Err(errors);
      }
      let ident = &input.ident;
      let (impl_generics, ty_generics, where_clause) = input.generics.split_for_impl();
      Ok(quote! {
          impl #impl_generics #ident #ty_generics #where_clause {
              pub fn field_names() -> &'static [&'static str] {
                  &[#(#names),*]
              }
          }
      })
  }

  /// The name `field_names` lists for a field: its `rename`, else its own name, or `None` for a
  /// field with `skip`.
  fn listed_name(field: &Field) -> syn::Result<Option<String>> {
      let mut skip = false;
      let mut rename: Option<LitStr> = None;
      for attr in &field.attrs {
          if attr.path().is_ident("field_names") {
              attr.parse_nested_meta(|meta| {
                  if meta.path.is_ident("skip") {
                      skip = true;
                      Ok(())
                  } else if meta.path.is_ident("rename") {
                      rename = Some(meta.value()?.parse()?);
                      Ok(())
                  } else {
                      Err(meta.error("expected `skip` or `rename`"))
                  }
              })?;
          }
      }
      if skip {
          return Ok(None);
      }
      match rename {
          Some(rename) => Ok(Some(rename.value())),
          None => Ok(field.ident.as_ref().map(|ident| ident.to_string())),
      }
  }
  RS
  fi
checks:
  - name: The tests pass on the macro as it is
    run: |
      cd /home/learner/lab/fieldnames || exit 1
      w=/var/cache/sy-grade/macros-fieldnames
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target --exclude /.git ./ $w/copy/ && cd $w/copy || exit 1
      if out=$(CARGO_NET_OFFLINE=true CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib 2>&1); then
        if printf '%s\n' "$out" | grep -q -E '^test result: ok\. [1-9]'; then echo ok; else echo "src/lib.rs has no tests"; fi
      else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|left:|right:|^test result' | head -20; fi
    expect: ok
    timeout: 180
  - name: The tests call expand on input from parse_quote!
    run: |
      cd /home/learner/lab/fieldnames || exit 1
      tests=$(sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs)
      if [ -z "$tests" ]; then echo "src/lib.rs has no #[cfg(test)] module"
      elif ! printf '%s\n' "$tests" | grep -q 'parse_quote!'; then echo "The tests don't use parse_quote!"
      elif ! printf '%s\n' "$tests" | grep -q 'expand('; then echo "The tests don't call expand"
      else echo ok; fi
    expect: ok
  - name: The tests catch each bug
    run: |
      cd /home/learner/lab/fieldnames || exit 1
      w=/var/cache/sy-grade/macros-fieldnames
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target --exclude /.git ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_NET_OFFLINE=true CARGO_TARGET_DIR=$w/target cargo test --offline -q --lib >/dev/null 2>&1; }
      t || { echo "The tests fail on the macro as it is"; exit 0; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The macro has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      a skipped field is listed
      s/^    if skip {$/    if !skip \&\& skip {/
      rename is ignored
      s/Some(rename) => Ok(Some(rename.value())),/Some(_) => Ok(field.ident.as_ref().map(|ident| ident.to_string())),/
      the names come in reverse order
      s/for field in &fields.named {/for field in fields.named.iter().rev() {/
      an enum gets an empty list
      s/return Err(syn::Error::new(data.enum_token.span, message));/return Ok(proc_macro2::TokenStream::new());/
      a tuple struct's error says it needs a struct
      s/let message = "FieldNames needs named fields";/let message = "FieldNames needs a struct";/
      only the first bad option is reported
      s/Some(first) => first.combine(error),/Some(_) => {}/
      the impl leaves out the struct's generics
      s/impl #impl_generics #ident #ty_generics #where_clause {/impl #ident {/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/fieldnames
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/fieldnames
  cat >> src/lib.rs <<'RS'

  #[cfg(test)]
  mod tests {
      use super::*;
      use syn::parse_quote;

      /// Asserts that `expand` gives `Post` a `field_names` that returns `names`.
      fn assert_names(input: DeriveInput, names: &[&str]) {
          let expected = quote! {
              impl Post {
                  pub fn field_names() -> &'static [&'static str] {
                      &[#(#names),*]
                  }
              }
          };
          assert_eq!(expand(&input).unwrap().to_string(), expected.to_string());
      }

      /// The messages of every error `expand` gives `input`.
      fn messages(input: DeriveInput) -> Vec<String> {
          let error = expand(&input).unwrap_err();
          error.into_iter().map(|error| error.to_string()).collect()
      }

      #[test]
      fn lists_the_fields_in_order() {
          let input = parse_quote! {
              struct Post {
                  title: String,
                  likes: u32,
                  draft: bool,
              }
          };
          assert_names(input, &["title", "likes", "draft"]);
      }

      #[test]
      fn renames_and_skips() {
          let input = parse_quote! {
              struct Post {
                  #[field_names(rename = "headline")]
                  title: String,
                  #[field_names(skip)]
                  likes: u32,
                  draft: bool,
              }
          };
          assert_names(input, &["headline", "draft"]);
      }

      #[test]
      fn keeps_the_generics() {
          let input: DeriveInput = parse_quote! {
              struct Wrapper<T: Clone> {
                  inner: T,
              }
          };
          let expected = quote! {
              impl<T: Clone> Wrapper<T> {
                  pub fn field_names() -> &'static [&'static str] {
                      &["inner"]
                  }
              }
          };
          assert_eq!(expand(&input).unwrap().to_string(), expected.to_string());
      }

      #[test]
      fn rejects_enums_and_tuple_structs() {
          let input = parse_quote! {
              enum Shape {
                  Circle,
              }
          };
          assert_eq!(messages(input), ["FieldNames needs a struct, not an enum"]);
          let input = parse_quote! {
              struct Pair(i32, i32);
          };
          assert_eq!(messages(input), ["FieldNames needs named fields"]);
      }

      #[test]
      fn reports_every_bad_option() {
          let input = parse_quote! {
              struct Post {
                  #[field_names(hide)]
                  title: String,
                  #[field_names(skip, renam = "count")]
                  likes: u32,
              }
          };
          let expected = "expected `skip` or `rename`";
          assert_eq!(messages(input), [expected, expected]);
      }
  }
  RS
```

```task
id: ui
title: UI tests for a derive's errors
goal: |
  `~/lab/constructor` has a derive, `Constructor`, that gives a struct an associated function, `new`, taking a value for each field in order. A field with `#[new(default)]` takes none: `new` sets it to `Default::default()`. Each of its errors points at the tokens at fault:

  - on an enum, `Constructor needs a struct, not an enum` at the `enum` keyword; on a tuple struct, `Constructor needs named fields` at its parenthesized fields;
  - an option that isn't `default` is ``expected `default` `` at its name, and every such option in a struct is reported;
  - `#[new(default)]` on a field whose type has no `Default` is the compiler's E0277, at the field's type.

  Add trybuild as a dev-dependency, and write UI tests that pin down each of these errors: its message and where it points. The checks plant one bug at a time in `src/lib.rs`, and your tests must fail on each one, and pass on the macro as it is. Don't change the macro.
hints:
  - "`cargo add --dev trybuild`, then a test file in `tests/`, such as `tests/ui.rs`, with `trybuild::TestCases::new().compile_fail(\"tests/ui/*.rs\")`."
  - "Each case is a program that should fail to compile, with a `fn main() {}`. A single case can hold several errors, but one per file makes a failure easier to read."
  - "Don't write the `.stderr` files by hand: run `TRYBUILD=overwrite cargo test`, and read each file it writes before you accept it."
folder: /home/learner/lab/constructor
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/constructor/Cargo.toml ]; then
    macros /home/learner/lab/constructor 'proc-macro2 = "1"
  quote = "1"
  syn = "3"'
    cat > /home/learner/lab/constructor/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use quote::{quote, quote_spanned};
  use syn::spanned::Spanned;
  use syn::{Data, DeriveInput, Field, Fields, parse_macro_input};

  /// `#[derive(Constructor)]` gives a struct with named fields an associated function, `new`, that
  /// takes a value for each field, in order. A field with `#[new(default)]` takes none: `new` sets it
  /// to its type's `Default`.
  #[proc_macro_derive(Constructor, attributes(new))]
  pub fn derive_constructor(input: TokenStream) -> TokenStream {
      let input = parse_macro_input!(input as DeriveInput);
      expand(&input)
          .unwrap_or_else(syn::Error::into_compile_error)
          .into()
  }

  /// The `impl` with `new`, or the reason there can't be one.
  fn expand(input: &DeriveInput) -> syn::Result<proc_macro2::TokenStream> {
      let data = match &input.data {
          Data::Struct(data) => data,
          Data::Enum(data) => {
              let message = "Constructor needs a struct, not an enum";
              return Err(syn::Error::new(data.enum_token.span, message));
          }
          Data::Union(data) => {
              let message = "Constructor needs a struct, not a union";
              return Err(syn::Error::new(data.union_token.span, message));
          }
      };
      let Fields::Named(fields) = &data.fields else {
          let message = "Constructor needs named fields";
          return Err(syn::Error::new(data.fields.span(), message));
      };
      let mut params = Vec::new();
      let mut values = Vec::new();
      let mut errors: Option<syn::Error> = None;
      for field in &fields.named {
          let name = &field.ident;
          let ty = &field.ty;
          match defaulted(field) {
              Ok(true) => {
                  let value = quote_spanned!(ty.span()=> ::std::default::Default::default());
                  values.push(quote!(#name: #value));
              }
              Ok(false) => {
                  params.push(quote!(#name: #ty));
                  values.push(quote!(#name));
              }
              Err(error) => match &mut errors {
                  Some(first) => first.combine(error),
                  None => errors = Some(error),
              },
          }
      }
      if let Some(errors) = errors {
          return Err(errors);
      }
      let ident = &input.ident;
      let (impl_generics, ty_generics, where_clause) = input.generics.split_for_impl();
      Ok(quote! {
          impl #impl_generics #ident #ty_generics #where_clause {
              pub fn new(#(#params),*) -> Self {
                  Self { #(#values),* }
              }
          }
      })
  }

  /// Whether a field has `#[new(default)]`.
  fn defaulted(field: &Field) -> syn::Result<bool> {
      let mut default = false;
      for attr in &field.attrs {
          if attr.path().is_ident("new") {
              attr.parse_nested_meta(|meta| {
                  if meta.path.is_ident("default") {
                      default = true;
                      Ok(())
                  } else {
                      Err(meta.error("expected `default`"))
                  }
              })?;
          }
      }
      Ok(default)
  }
  RS
  fi
checks:
  - name: trybuild is a dev-dependency
    run: |
      cd /home/learner/lab/constructor || exit 1
      if sed -n '/^\[dev-dependencies\]/,/^\[/p' Cargo.toml | grep -q -E '^trybuild *='; then echo ok
      else echo "Cargo.toml has no trybuild under [dev-dependencies]"; fi
    expect: ok
  - name: The tests pass on the macro as it is
    run: |
      cd /home/learner/lab/constructor || exit 1
      w=/var/cache/sy-grade/macros-constructor
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target --exclude /.git --exclude /wip ./ $w/copy/ && cd $w/copy || exit 1
      if out=$(CARGO_NET_OFFLINE=true CARGO_TARGET_DIR=$w/target cargo test --offline -q 2>&1); then
        if printf '%s\n' "$out" | grep -q -E '^test tests/.*\.rs .*\.\.\. ok$'; then echo ok; else echo "No trybuild case ran"; fi
      else printf '%s\n' "$out" | grep -E '^(error|test tests/)|^ *--> |^NOTE|mismatch|panicked at' | head -20; fi
    expect: ok
    timeout: 300
  - name: The UI tests catch each bug
    run: |
      cd /home/learner/lab/constructor || exit 1
      w=/var/cache/sy-grade/macros-constructor
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target --exclude /.git --exclude /wip ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_NET_OFFLINE=true CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the macro as it is"; exit 0; }
      missed=0
      while read -r bug && read -r edit; do
        sed "$edit" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The macro has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      the enum's error points at the derive
      s/syn::Error::new(data.enum_token.span, message)/syn::Error::new(proc_macro2::Span::call_site(), message)/
      the tuple struct's error points at the derive
      s/syn::Error::new(data.fields.span(), message)/syn::Error::new(proc_macro2::Span::call_site(), message)/
      the enum's error says something else
      s/"Constructor needs a struct, not an enum"/"Constructor needs a struct"/
      an unknown option's error points at the derive
      s/Err(meta.error("expected `default`"))/Err(syn::Error::new(proc_macro2::Span::call_site(), "expected `default`"))/
      only the first unknown option is reported
      s/Some(first) => first.combine(error),/Some(_) => {}/
      a type without Default is an error at the derive
      s/let value = quote_spanned!(ty.span()=> ::std::default::Default::default());/let value = quote!(::std::default::Default::default());/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/constructor
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/constructor
  cargo add -q --offline --dev trybuild
  mkdir -p tests/ui
  cat > tests/ui.rs <<'RS'
  #[test]
  fn ui() {
      let t = trybuild::TestCases::new();
      t.compile_fail("tests/ui/*.rs");
  }
  RS
  cat > tests/ui/enum.rs <<'RS'
  use constructor::Constructor;

  #[derive(Constructor)]
  enum Shape {
      Circle,
  }

  fn main() {}
  RS
  cat > tests/ui/tuple.rs <<'RS'
  use constructor::Constructor;

  #[derive(Constructor)]
  struct Pair(i32, i32);

  fn main() {}
  RS
  cat > tests/ui/unknown-options.rs <<'RS'
  use constructor::Constructor;

  #[derive(Constructor)]
  struct Post {
      #[new(skip)]
      title: String,
      #[new(defalt)]
      likes: u32,
  }

  fn main() {}
  RS
  cat > tests/ui/no-default.rs <<'RS'
  use constructor::Constructor;

  struct Color;

  #[derive(Constructor)]
  struct Post {
      title: String,
      #[new(default)]
      color: Color,
  }

  fn main() {}
  RS
  TRYBUILD=overwrite cargo test -q --offline --test ui
  rm -rf wip
```

```task
id: largest
title: Tests for a function-like macro
goal: |
  `~/lab/largest` has a function-like macro, `largest!`, that's the largest of its values: `largest!(3, 9, 4)` is `9`. It takes one value or more, separated by commas, with a trailing comma allowed, and evaluates each value once, in order. The block it expands to has local variables named `largest` and `value`, with mixed-site hygiene, so a caller's own `largest` and `value` can't be captured. `largest!()` is an error: `largest! needs at least one value`.

  Write tests for it: integration tests in `tests/` for what the macro returns and how it evaluates its values, and a trybuild UI test, with trybuild added as a dev-dependency, for the empty call. The checks plant one bug at a time in `src/lib.rs`, and your tests must fail on each one, and pass on the macro as it is. Don't change the macro.
hints:
  - "A closure that counts its calls tells you how many times each value was evaluated: `let mut calls = 0; let mut next = |n| { calls += 1; n };`, then `largest!(next(1), next(3))`, then `calls`."
  - "To catch a value that's captured, call the macro with an argument that names a variable of the caller's called `largest` or `value`, whose value the macro's own variable of that name doesn't have."
  - "The empty call's case is a program with `largest!()` in `main`, in `tests/ui/`, with the `.stderr` that `TRYBUILD=overwrite cargo test` writes."
folder: /home/learner/lab/largest
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/largest/Cargo.toml ]; then
    macros /home/learner/lab/largest 'proc-macro2 = "1"
  quote = "1"
  syn = "3"'
    cat > /home/learner/lab/largest/src/lib.rs <<'RS'
  use proc_macro::TokenStream;
  use proc_macro2::Span;
  use quote::quote_spanned;
  use syn::parse::Parser;
  use syn::punctuated::Punctuated;
  use syn::{Expr, Token};

  /// `largest!(A, B, ...)` is the largest of its values, each evaluated once, in order. The values
  /// have one type, which implements `PartialOrd`. A trailing comma is allowed.
  #[proc_macro]
  pub fn largest(input: TokenStream) -> TokenStream {
      expand(input.into())
          .unwrap_or_else(syn::Error::into_compile_error)
          .into()
  }

  /// The block that finds the largest value, or the reason there can't be one.
  fn expand(input: proc_macro2::TokenStream) -> syn::Result<proc_macro2::TokenStream> {
      let values = Punctuated::<Expr, Token![,]>::parse_terminated.parse2(input)?;
      let mut values = values.into_iter();
      let Some(first) = values.next() else {
          let message = "largest! needs at least one value";
          return Err(syn::Error::new(Span::call_site(), message));
      };
      let rest: Vec<Expr> = values.collect();
      Ok(quote_spanned! {Span::mixed_site()=>
          {
              let mut largest = #first;
              #(
                  let value = #rest;
                  if value > largest {
                      largest = value;
                  }
              )*
              largest
          }
      })
  }
  RS
  fi
checks:
  - name: trybuild is a dev-dependency
    run: |
      cd /home/learner/lab/largest || exit 1
      if sed -n '/^\[dev-dependencies\]/,/^\[/p' Cargo.toml | grep -q -E '^trybuild *='; then echo ok
      else echo "Cargo.toml has no trybuild under [dev-dependencies]"; fi
    expect: ok
  - name: The tests pass on the macro as it is
    run: |
      cd /home/learner/lab/largest || exit 1
      w=/var/cache/sy-grade/macros-largest
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target --exclude /.git --exclude /wip ./ $w/copy/ && cd $w/copy || exit 1
      if out=$(CARGO_NET_OFFLINE=true CARGO_TARGET_DIR=$w/target cargo test --offline -q 2>&1); then
        if ! printf '%s\n' "$out" | grep -q -E '^test result: ok\. [1-9]'; then echo "There are no tests"
        elif ! printf '%s\n' "$out" | grep -q -E '^test tests/.*\.rs .*\.\.\. ok$'; then echo "No trybuild case ran"
        else echo ok; fi
      else printf '%s\n' "$out" | grep -E '^(error|---- |test tests/)|^ *--> |panicked at|left:|right:|mismatch' | head -20; fi
    expect: ok
    timeout: 300
  - name: The tests catch each bug
    run: |
      cd /home/learner/lab/largest || exit 1
      w=/var/cache/sy-grade/macros-largest
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target --exclude /.git --exclude /wip ./ $w/copy/ && cd $w/copy || exit 1
      cp src/lib.rs $w/lib.rs
      t() { CARGO_NET_OFFLINE=true CARGO_TARGET_DIR=$w/target cargo test --offline -q >/dev/null 2>&1; }
      t || { echo "The tests fail on the macro as it is"; exit 0; }
      missed=0
      while read -r bug && read -r edit; do
        sed "$edit" $w/lib.rs > src/lib.rs
        if cmp -s src/lib.rs $w/lib.rs; then echo "The macro has changed, so this bug can't be planted: $bug"; missed=1
        elif t; then echo "The tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      it's the smallest value
      s/if value > largest {/if value < largest {/
      each value after the first is evaluated twice
      s/if value > largest {/if #rest > largest {/
      a single value is an error
      s/let rest: Vec<Expr> = values.collect();/let rest: Vec<Expr> = values.collect();\n    if rest.is_empty() {\n        return Err(syn::Error::new(Span::call_site(), "largest! needs two values"));\n    }/
      a trailing comma is an error
      s/let mut values = values.into_iter();/if values.trailing_punct() {\n        return Err(syn::Error::new(Span::call_site(), "no trailing comma"));\n    }\n    let mut values = values.into_iter();/
      the caller's largest and value are captured
      s/quote_spanned! {Span::mixed_site()=>/quote_spanned! {Span::call_site()=>/
      the empty call's error says something else
      s/"largest! needs at least one value"/"largest! needs values"/
      BUGS
      cp $w/lib.rs src/lib.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/largest
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/largest
  cargo add -q --offline --dev trybuild
  mkdir -p tests/ui
  cat > tests/largest.rs <<'RS'
  use largest::largest;

  #[test]
  fn finds_the_largest() {
      assert_eq!(largest!(3, 9, 4), 9);
      assert_eq!(largest!(-1.5, -0.5), -0.5);
      assert_eq!(largest!("pear", "apple", "plum"), "plum");
  }

  #[test]
  fn takes_one_value_and_a_trailing_comma() {
      assert_eq!(largest!(7), 7);
      assert_eq!(largest!(1, 2,), 2);
  }

  #[test]
  fn evaluates_each_value_once_in_order() {
      let mut seen = Vec::new();
      let mut next = |n: i32| {
          seen.push(n);
          n
      };
      assert_eq!(largest!(next(2), next(8), next(5)), 8);
      assert_eq!(seen, [2, 8, 5]);
  }

  #[test]
  fn uses_the_callers_names() {
      let largest = 100;
      let value = 50;
      assert_eq!(largest!(1, largest), 100);
      assert_eq!(largest!(value, 2), 50);
      assert_eq!(largest!(1, value), 50);
  }
  RS
  cat > tests/ui.rs <<'RS'
  #[test]
  fn ui() {
      let t = trybuild::TestCases::new();
      t.compile_fail("tests/ui/*.rs");
  }
  RS
  cat > tests/ui/empty.rs <<'RS'
  use largest::largest;

  fn main() {
      let _ = largest!();
  }
  RS
  TRYBUILD=overwrite cargo test -q --offline --test ui
  rm -rf wip
```
