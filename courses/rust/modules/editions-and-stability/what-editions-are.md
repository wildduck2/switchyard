---
id: what-editions-are
title: "What editions are"
summary: "Rust promises that code which compiles today keeps compiling, and still needs room to change: a new keyword breaks every program that used the word as a name. An edition is the way out. Each crate picks one in `Cargo.toml`, and the compiler reads the crate by that edition's rules. This lesson makes packages in two editions, sees what a keyword does to a 2015 library built as 2018, links that library into a 2024 program, calls a 2015 macro from 2024 code, and runs rustc with an edition and without one."
minutes: 35
objectives:
  - "Say what an edition is, and why changes that would break code wait for the next one"
  - "Pick a package's edition with `cargo new --edition` and the `edition` key, and know what a package without the key gets"
  - "Build a program from crates of different editions, and call a name that's a keyword in yours with `r#`"
  - "Explain why a macro from an older edition still works when called from a newer one"
  - "Give rustc an edition with `--edition`"
sources:
  - title: "The Rust Edition Guide: What are Editions?"
    url: https://doc.rust-lang.org/edition-guide/editions/index.html
  - title: "The Rust Edition Guide: Creating a new project"
    url: https://doc.rust-lang.org/edition-guide/editions/creating-a-new-project.html
  - title: "The Rust Programming Language, Appendix E: Editions"
    url: https://doc.rust-lang.org/book/appendix-05-editions.html
  - title: "The Cargo Book: The edition field"
    url: https://doc.rust-lang.org/cargo/reference/manifest.html#the-edition-field
  - title: "The Rust Edition Guide: Advanced migration strategies, Macro hygiene"
    url: https://doc.rust-lang.org/edition-guide/editions/advanced-migrations.html#macro-hygiene
  - title: "The rustc book: --edition"
    url: https://doc.rust-lang.org/rustc/command-line-arguments.html#--edition-specify-the-edition-to-use
resources:
  - title: "The Rust Reference: Keywords"
    url: https://doc.rust-lang.org/reference/keywords.html
    kind: reference
    note: "Every keyword, and the edition that made it one."
  - title: "The Rust Reference: Raw identifiers"
    url: https://doc.rust-lang.org/reference/identifiers.html#raw-identifiers
    kind: reference
    note: "`r#`, and the few keywords it can't make a name of."
  - title: "RFC 2052: Epochs"
    url: https://rust-lang.github.io/rfcs/2052-epochs.html
    kind: spec
    note: "The proposal for editions, under their first name, and the rules they follow."
---
## Stability, and room to change

Rust 1.0 came out in May 2015, with a promise the Edition Guide puts this way: "once a feature is released through stable, contributors will continue to support that feature for all future releases." Code that compiles on one Rust release compiles on the next.

Some changes can't keep that promise. The guide's example is a keyword: "early versions of Rust didn't feature the async and await keywords. If Rust had suddenly introduced these new keywords, some code would have broken: let async = 1; would no longer work."

Editions are how Rust makes such changes anyway: "When there are backwards-incompatible changes, they are pushed into the next edition. Since editions are opt-in, existing crates won't use the changes unless they explicitly migrate into the new edition." There are four, Rust 2015, 2018, 2021 and 2024, and the Book says how often they come: "Every three years or so, the Rust team produces a new Rust edition."

An edition isn't a different compiler, or a different Rust release. One compiler knows every edition up to its own release, and reads each crate by the rules of the edition that crate picked.

## Picking an edition

`~/lab/editions` starts empty. Two packages, and a third that `cargo new` turns down:

```console runnable
$ cargo new today
    Creating binary (application) `today` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat today/Cargo.toml
[package]
name = "today"
version = "0.1.0"
edition = "2024"

[dependencies]
$ cargo new --lib --edition 2015 legacy
    Creating library `legacy` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat legacy/Cargo.toml
[package]
name = "legacy"
version = "0.1.0"
edition = "2015"

[dependencies]
$ cargo new --edition 2019 later
error: invalid value '2019' for '--edition <YEAR>'
  [possible values: 2015, 2018, 2021, 2024]

  tip: a similar value exists: '2021'

For more information, try '--help'.
```

- `cargo new today` made a program, and its `Cargo.toml` has `edition = "2024"`. The guide: "When creating a new crate with Cargo, it will automatically select the newest stable edition." 2024 is the newest this Cargo knows.
- `cargo new --lib --edition 2015 legacy` picked one: a library, `--lib`, in Rust 2015. The only difference in its `Cargo.toml` is that line. The Cargo book: "The edition key is an optional key that affects which Rust Edition your package is compiled with. Setting the edition key in [package] will affect all targets/crates in the package, including test suites, benchmarks, binaries, examples, etc."
- `--edition 2019` is an error: there was no edition that year. `[possible values: 2015, 2018, 2021, 2024]` lists the four, and the `tip` offers the nearest one. Nothing was created.

## A keyword in a new edition

`legacy` gets two functions, written as Rust 2015 allowed:

```console runnable
$ cat src/lib.rs
use std::fmt::Display;

/// How many of `jobs` jobs run at once.
pub fn async(jobs: u32) -> u32 {
    jobs / 2 + 1
}

/// `item`, in brackets.
pub fn bracket(item: &Display) -> String {
    format!("[{}]", item)
}
$ cargo build
   Compiling legacy v0.1.0 (/home/learner/lab/editions/legacy)
warning: trait objects without an explicit `dyn` are deprecated
 --> src/lib.rs:9:23
  |
9 | pub fn bracket(item: &Display) -> String {
  |                       ^^^^^^^
  |
  = warning: this is accepted in the current edition (Rust 2015) but is a hard error in Rust 2021!
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/warnings-promoted-to-error.html>
  = note: `#[warn(bare_trait_objects)]` (part of `#[warn(rust_2021_compatibility)]`) on by default
help: if this is a dyn-compatible trait, use `dyn`
  |
9 | pub fn bracket(item: &dyn Display) -> String {
  |                       +++

warning: `legacy` (lib) generated 1 warning (run `cargo fix --lib -p legacy` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
$ grep edition Cargo.toml && cargo build
edition = "2018"
   Compiling legacy v0.1.0 (/home/learner/lab/editions/legacy)
error: expected identifier, found keyword `async`
 --> src/lib.rs:4:8
  |
4 | pub fn async(jobs: u32) -> u32 {
  |        ^^^^^ expected identifier, found keyword
  |
help: escape `async` to use it as an identifier
  |
4 | pub fn r#async(jobs: u32) -> u32 {
  |        ++

warning: trait objects without an explicit `dyn` are deprecated
 --> src/lib.rs:9:23
  |
9 | pub fn bracket(item: &Display) -> String {
  |                       ^^^^^^^
  |
  = warning: this is accepted in the current edition (Rust 2018) but is a hard error in Rust 2021!
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/warnings-promoted-to-error.html>
  = note: `#[warn(bare_trait_objects)]` (part of `#[warn(rust_2021_compatibility)]`) on by default
help: if this is a dyn-compatible trait, use `dyn`
  |
9 | pub fn bracket(item: &dyn Display) -> String {
  |                       +++

warning: `legacy` (lib) generated 1 warning
error: could not compile `legacy` (lib) due to 1 previous error; 1 warning emitted
```

- `pub fn async(jobs: u32)` is a function named `async`, which takes a number of jobs and says how many run at once, half of them and one more. In 2015, `async` isn't a keyword, and nothing stops it being a name.
- `pub fn bracket(item: &Display)` takes a trait object, a reference to anything that implements `Display`. 2015 wrote that type as the trait's name alone.
- The 2015 build works, with one warning. `trait objects without an explicit `dyn` are deprecated`: later editions write that type `&dyn Display`. `this is accepted in the current edition (Rust 2015) but is a hard error in Rust 2021!` says which edition the crate is in, and which one turns this into an error. `bare_trait_objects` is the lint, and `rust_2021_compatibility` the group of lints for code that Rust 2021 rejects. The `help` has the fix, with `+++` under what it adds.
- Then `sed` changes the edition to 2018, with no change to the code. `expected identifier, found keyword `async``: Rust 2018 made `async` a keyword, and a keyword can't be a function's name. That's the change the guide described, and why it waited for an edition: a 2015 crate with a function named `async` would have stopped compiling.
- The `help` says how to keep the name: `r#async`. That's a raw identifier: "A raw identifier is like a normal identifier, but prefixed by r#. (Note that the r# prefix is not included as part of the actual identifier.)" So `r#async` in 2018 names the same function that `async` named in 2015.
- The `dyn` warning is still a warning in 2018, and now says `(Rust 2018)`. It became an error in 2021.
- The last line, `could not compile`, is for the keyword. `sed` puts the edition back to 2015 afterwards.

## Crates of two editions in one program

`today` is 2024, and it uses the 2015 library:

```console runnable
$ cargo add --path ../legacy
      Adding legacy (local) to dependencies
     Locking 1 package to highest Rust 1.99.0 compatible version
$ cat src/main.rs
fn main() {
    let jobs = [7, 8, 9, 10];
    let at_once = legacy::r#async(jobs.len() as u32);
    println!("{at_once} of {} at once", jobs.len());
    for job in &jobs[..at_once as usize] {
        println!("{}", legacy::bracket(job));
    }
}
$ cargo run
   Compiling legacy v0.1.0 (/home/learner/lab/editions/legacy)
warning: trait objects without an explicit `dyn` are deprecated
 --> /home/learner/lab/editions/legacy/src/lib.rs:9:23
  |
9 | pub fn bracket(item: &Display) -> String {
  |                       ^^^^^^^
  |
  = warning: this is accepted in the current edition (Rust 2015) but is a hard error in Rust 2021!
  = note: for more information, see <https://doc.rust-lang.org/edition-guide/rust-2021/warnings-promoted-to-error.html>
  = note: `#[warn(bare_trait_objects)]` (part of `#[warn(rust_2021_compatibility)]`) on by default
help: if this is a dyn-compatible trait, use `dyn`
  |
9 | pub fn bracket(item: &dyn Display) -> String {
  |                       +++

warning: `legacy` (lib) generated 1 warning (run `cargo fix --lib -p legacy` to apply 1 suggestion)
   Compiling today v0.1.0 (/home/learner/lab/editions/today)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/today`
3 of 4 at once
[7]
[8]
[9]
$ cargo clean -q && cargo build -v 2>&1 | grep -o -E 'rustc --crate-name [a-z]+ --edition=[0-9]+'
rustc --crate-name legacy --edition=2015
rustc --crate-name today --edition=2024
```

- `cargo add --path ../legacy` adds `legacy` as a dependency, from its folder. A local package comes from a path, not a registry, hence `(local)`.
- In 2024, `async` is a keyword, so `today` has to call `legacy::r#async`. The function's name is `async`, so the raw identifier is how a newer edition names it.
- `cargo run` built `legacy` first, with its warning, then `today`. `3 of 4 at once`: four jobs, `4 / 2 + 1` of them at once, and the first three in brackets, by way of `bracket`, which takes `&i32` as a `&Display`.
- `cargo build -v` prints each `rustc` command in full, and `grep -o` keeps the start of each one: Cargo passed `--edition=2015` for `legacy` and `--edition=2024` for `today`. Each crate is compiled by its own edition's rules, and the two link together like any other crates. The Book: "All Rust compiler versions support any edition that existed prior to that compiler's release, and they can link crates of any supported editions together."
- That's the rule the guide calls the most important one: "crates in one edition must seamlessly interoperate with those compiled with other editions." A library doesn't have to move to a new edition when the programs that use it do, nor the other way round.

One compiler, two sets of rules, one program:

```diagram editions-in-one-build
Two packages of different editions in the same build, and the four editions there are.
```

## A package without the key

The `edition` key is optional. Without it:

```console runnable
$ cat Cargo.toml
[package]
name = "legacy"
version = "0.1.0"

[dependencies]
$ cargo build 2>&1 | grep -E '^(warning|error)'
warning: Cargo.toml: `package.edition` is unspecified, defaulting to `2015` while the latest is `2024`
warning: `legacy` (manifest) generated 1 warning
warning: trait objects without an explicit `dyn` are deprecated
warning: `legacy` (lib) generated 1 warning (run `cargo fix --lib -p legacy` to apply 1 suggestion)
$ cargo metadata --format-version 1 --no-deps | grep -o '"edition":"[0-9]*"'
"edition":"2015"
"edition":"2015"
$ grep edition Cargo.toml && grep -n dyn src/lib.rs
edition = "2015"
9:pub fn bracket(item: &dyn Display) -> String {
$ cargo build
   Compiling legacy v0.1.0 (/home/learner/lab/editions/legacy)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
```

- `legacy`'s `Cargo.toml` has no `edition` line now.
- `package.edition is unspecified, defaulting to 2015 while the latest is 2024`: Cargo says it, in a warning for the manifest. It's the 2015 edition, not the newest. The Cargo book: "If the edition field is not present in Cargo.toml, then the 2015 edition is assumed for backwards compatibility." A package from before editions existed had no key, and kept compiling as it always had.
- `cargo metadata` prints what Cargo knows about the package, as JSON, and `grep -o` picks out the editions: `2015` for the package, and again for its one target, the library.
- So a package without the key gets the oldest edition, and Cargo only warns when it builds that package itself: a crate built as someone else's dependency doesn't show its manifest warnings. The fix is to write the key: `edition = "2015"` here, to keep the 2015 rules without the warning.
- `sed` also made the change the `dyn` warning asked for, `&dyn Display`. The build has no warnings at all now. In 2015, `dyn` isn't a strict keyword, but it can be used this way. The Reference: "In the 2015 edition, dyn is a keyword when used in a type position followed by a path that does not start with :: or <, a lifetime, a question mark, a for keyword or an opening parenthesis." And: "Beginning in the 2018 edition, dyn has been promoted to a strict keyword."

## A 2015 macro in 2024 code

Macros carry code from one crate into another. `legacy` exports one that has a variable named `dyn`:

```console runnable
$ tail -n 9 ../legacy/src/lib.rs

/// How many of `$jobs` jobs run at once, by way of a variable named dyn.
#[macro_export]
macro_rules! at_once {
    ($jobs:expr) => {{
        let dyn = $crate::async($jobs);
        dyn
    }};
}
$ cat src/main.rs
fn main() {
    println!("{} of 6 at once", legacy::at_once!(6));
}
$ cargo run -q
4 of 6 at once
$ cat src/main.rs
fn main() {
    let dyn = legacy::at_once!(6);
    println!("{dyn} of 6 at once");
}
$ cargo run -q
error: expected identifier, found keyword `dyn`
 --> src/main.rs:2:9
  |
2 |     let dyn = legacy::at_once!(6);
  |         ^^^ expected identifier, found keyword
  |
help: escape `dyn` to use it as an identifier
  |
2 |     let r#dyn = legacy::at_once!(6);
  |         ++

error[E0425]: cannot find value `r#dyn` in this scope
 --> src/main.rs:3:16
  |
3 |     println!("{dyn} of 6 at once");
  |                ^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `today` (bin "today") due to 2 previous errors
```

- `at_once!` expands to a block that stores `$crate::async($jobs)` in a variable named `dyn`, and gives it back. `$crate` is the macro's own crate, `legacy`, wherever it's called from. In 2015, `dyn` alone, as a name, isn't a keyword, and `async` isn't one at all.
- `today`, a 2024 crate, calls it: `4 of 6 at once`. The expanded code is in `today`, and in 2024 both `dyn` and `async` are keywords, but it compiles. The guide: "Macros use a system called “edition hygiene” where the tokens within a macro are marked with which edition they come from." The `let dyn` and `$crate::async` tokens are from 2015, and the parser reads them as 2015.
- Then `today` writes `let dyn` itself. Those tokens are from 2024, and `dyn` is a keyword: `expected identifier, found keyword`. So the same text, `let dyn`, compiles in the macro and not in `main`. It's the edition of where the tokens were written that counts, not of where they end up.
- `cannot find value r#dyn in this scope` comes from the `println!`. The `let` failed, so there's no variable, and `{dyn}` in the format string names one. In 2024, the format macro reads that name as `r#dyn`: with `let r#dyn = 4;` above it, `{dyn}` would print 4.
- Edition hygiene is why a crate's macros keep working for users in any edition. The guide notes the other side: when `legacy` itself moves to a new edition, its macros' tokens are read by the new rules too.

## rustc on its own

Cargo passes `--edition` to rustc for every crate. rustc run by hand has an edition too:

```console runnable
$ cat kw.rs
fn main() {
    let async = 3;
    println!("async is {}", async);
}
$ rustc kw.rs && ./kw
async is 3
$ rustc --edition 2018 kw.rs
error: expected identifier, found keyword `async`
 --> kw.rs:2:9
  |
2 |     let async = 3;
  |         ^^^^^ expected identifier, found keyword
  |
help: escape `async` to use it as an identifier
  |
2 |     let r#async = 3;
  |         ++

error: expected one of `move`, `use`, `{`, `|`, or `||`, found `<eof>`
 --> kw.rs:3:29
  |
3 |     println!("async is {}", async);
  |                             ^^^^^ expected one of `move`, `use`, `{`, `|`, or `||`

error: aborting due to 2 previous errors

$ rustc --edition 2027 kw.rs
error: argument for `--edition` must be one of: <2015|2018|2021|2024|future>. (instead was `2027`)

$ rustc --edition future kw.rs
error: the crate requires edition future, but the latest edition supported by this Rust version is 2024

$ rustc --help | grep -A 3 -e '--edition'
        --edition <2015|2018|2021|2024|future>
                        Specify which edition of the compiler to use when
                        compiling code. The default is 2015 and the latest
                        stable edition is 2024.
```

- `kw.rs` has a variable named `async`. `rustc kw.rs` with no edition compiled it, and it ran: `async is 3`. The rustc book: the flag "takes a value of 2015, 2018,2021, or 2024. The default is 2015." That's the same fallback Cargo has, for the same reason: compiling a file the way it always compiled.
- `rustc --edition 2018 kw.rs` gives the keyword error again. The second error is the parser reading `async` in the `println!` as the start of an async block or closure: it wanted `move`, `use`, `{`, `|`, or `||` next, and the file ended instead. One bad name, two errors.
- `--edition 2027`: `must be one of: <2015|2018|2021|2024|future>`. `future` is the edition after the newest one, for testing changes that haven't got an edition yet.
- `--edition future` is a value rustc knows, but `the latest edition supported by this Rust version is 2024`. A stable compiler only builds in released editions.
- `rustc --help` says it as well: `The default is 2015 and the latest stable edition is 2024.`
- The default is why a new project should always say its edition, and why `cargo new` writes the newest one into every manifest it makes.

## Check yourself

```quiz
id: why-editions
question: "Rust 2018 made `async` a keyword. Why couldn't that wait for an ordinary release instead of an edition?"
options:
  - text: "Code that used `async` as a name would stop compiling, and stable Rust promises that code which compiles keeps compiling"
    correct: true
  - text: "A new keyword needs a new compiler, and editions are new compilers"
    why: "One compiler knows every edition up to its release. The 2015 library and the 2024 program were built by the same rustc, with a different `--edition` each."
  - text: "Keywords can only be added every three years"
    why: "Three years is how often editions come, not a rule about keywords. Any change that would break code waits for the next edition."
explain: "\"When there are backwards-incompatible changes, they are pushed into the next edition. Since editions are opt-in, existing crates won't use the changes unless they explicitly migrate into the new edition.\""
```

```quiz
id: no-edition-key
question: "A `Cargo.toml` has `[package]` with a name and a version, and no `edition` key. Which edition is the package built in?"
options:
  - text: "2015, with a warning from Cargo when it builds the package itself"
    correct: true
  - text: "2024, the newest one Cargo knows"
    why: "That's what `cargo new` writes into a new manifest. A manifest without the key gets the oldest edition: `defaulting to 2015 while the latest is 2024`."
  - text: "None: Cargo refuses to build it"
    why: "It builds. The key is optional, and the default keeps manifests from before editions working."
explain: "\"If the edition field is not present in Cargo.toml, then the 2015 edition is assumed for backwards compatibility.\""
```

```quiz
id: mixed-editions
question: "`today` is a Rust 2024 program, and its dependency `legacy` is a Rust 2015 library. What does Cargo do?"
options:
  - text: "Compiles `legacy` with `--edition=2015` and `today` with `--edition=2024`, and links them"
    correct: true
  - text: "Compiles both with `--edition=2024`, the program's edition"
    why: "Each crate is compiled with the edition in its own `Cargo.toml`. `cargo build -v` showed a different `--edition` for each one."
  - text: "Refuses, until `legacy` moves to 2024"
    why: "Crates of different editions link together. \"crates in one edition must seamlessly interoperate with those compiled with other editions.\""
explain: "A crate's edition is its own business. It decides how the compiler reads that crate's source, and nothing else."
```

```quiz
id: raw-call
question: "A 2015 library has `pub fn async(jobs: u32) -> u32`. How does a 2024 crate call it?"
options:
  - text: "`legacy::r#async(4)`: a raw identifier names the function, though `async` is a keyword in 2024"
    correct: true
  - text: "It can't: the function has to be renamed first"
    why: "The function is fine in its own crate, and the name is still `async`. `r#` lets a crate of any edition say that name."
  - text: "`legacy::async(4)`, since the function comes from a 2015 crate"
    why: "These tokens are in the 2024 crate, and are read by its rules. `async` there is a keyword, and can't be a path segment."
explain: "\"A raw identifier is like a normal identifier, but prefixed by r#. (Note that the r# prefix is not included as part of the actual identifier.)\""
```

```quiz
id: macro-hygiene
question: "A 2015 crate exports a macro that expands to `let dyn = 1;`. A 2024 crate calls it, and it compiles. Why?"
options:
  - text: "Each token remembers the edition of the crate it was written in, and the macro's tokens are read as 2015, where `dyn` can be a name"
    correct: true
  - text: "Macros are expanded before keywords are checked"
    why: "The expanded code is parsed like any other code. `let dyn` written in the 2024 crate itself failed."
  - text: "The 2024 crate is compiled as 2015 when it uses a 2015 crate's macro"
    why: "It's still 2024: `let dyn` in its own `main` was an error, in the same build as the macro that worked."
explain: "\"Macros use a system called “edition hygiene” where the tokens within a macro are marked with which edition they come from.\""
```

```quiz
id: dyn-in-2015
question: "A 2015 crate has both `fn show(item: &dyn Display)` and a variable named `dyn`. Does it compile?"
options:
  - text: "Yes: in 2015, `dyn` is only a keyword in a type, before a trait's path"
    correct: true
  - text: "No: `dyn` is a keyword in every edition"
    why: "It became a strict keyword in 2018. In 2015 it's a weak one: \"dyn is a keyword when used in a type position followed by a path\"."
  - text: "No: `dyn Trait` needs Rust 2018 or later"
    why: "2015 accepts it. The `dyn` warning's own fix, `&dyn Display`, built in the 2015 `legacy` with no warnings."
explain: "\"Beginning in the 2018 edition, dyn has been promoted to a strict keyword.\" Before that, its meaning depended on where it was."
```

```quiz
id: warning-edition
question: "A 2015 crate gets: \"this is accepted in the current edition (Rust 2015) but is a hard error in Rust 2021!\" What happens to it on next year's compiler?"
options:
  - text: "It still compiles, with the warning: it's only an error for a crate in Rust 2021 or later"
    correct: true
  - text: "It fails, once the compiler is new enough"
    why: "The error belongs to the edition, not to the compiler. A 2015 crate is read by 2015's rules on every compiler."
  - text: "The compiler moves it to 2021 and reports the error"
    why: "A crate's edition only changes when its `Cargo.toml` changes. Nothing moves it for you."
explain: "The warning is there for the day the crate moves on. `rust_2021_compatibility` is the lint group for what 2021 would reject."
```

```quiz
id: rustc-default
question: "`kw.rs` has `let async = 3;`. Which command compiles it?"
options:
  - text: "`rustc kw.rs`: with no `--edition`, rustc reads it as 2015"
    correct: true
  - text: "`rustc --edition 2024 kw.rs`"
    why: "In 2024 `async` is a keyword: `expected identifier, found keyword`."
  - text: "Neither: rustc uses the newest edition when none is given"
    why: "`rustc --help`: \"The default is 2015 and the latest stable edition is 2024.\""
explain: "rustc's default is 2015, like Cargo's for a manifest without the key, for the same reason: old code keeps compiling."
```

```command
id: new-2018-lib
question: "In `~/lab`, make a library package named `relay`, in Rust 2018, with `cargo new`."
accept: [cargo new --lib --edition 2018 relay]
pattern: '^cargo new(?=.* --lib( |$))(?=.* --edition(=| )2018( |$))(?=.* relay( |$))( (--lib|--edition(=| )2018|relay)){3}$'
placeholder: cargo new …
```

## Practice

```task
id: stamps
title: An edition for each crate
goal: |
  `~/lab/stamps` is a library that prices the stamp for a parcel, with the help of `postage`, an older library in `stamps/postage`:

      pub fn stamp(grams: u32, budget: u32) -> Option<String>

  `stamp(450, 100)` is `Some("90 c")`: a parcel of 450 grams costs 90 cents, which fits a budget of 100. Over the budget, or over the 2000 grams `postage` takes, it's `None`.

  Neither `Cargo.toml` has an `edition` key, and `stamps` doesn't build. Give each package the edition its code is written for, in its `Cargo.toml`: `stamps` the newest one, and `postage` the one it needs, written out, so neither is left to the default. Don't change any `.rs` file.
hints:
  - "`cargo build` in `~/lab/stamps` says what `stamps` needs: `let chains are only allowed in Rust 2024 or later`."
  - "`postage` has a function named `try`, and takes `&Display` as a trait object. Which editions accept both?"
  - "Cargo shows the `edition is unspecified` warning for the package you build, and not for a path dependency inside it, so `postage` has no warning to remind you."
folder: /home/learner/lab/stamps
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/stamps/Cargo.toml ]; then
    pkg /home/learner/lab/stamps
    printf 'postage = { path = "postage" }\n' >> /home/learner/lab/stamps/Cargo.toml
    pkg /home/learner/lab/stamps/postage
    cat > /home/learner/lab/stamps/postage/src/lib.rs <<'RS'
  use std::fmt::Display;

  /// Tries to price a parcel of `grams`: the postage in cents, or None over 2000 g.
  pub fn try(grams: u32) -> Option<u32> {
      if grams > 2000 {
          None
      } else {
          Some(50 + grams / 100 * 10)
      }
  }

  /// `amount` cents, as a label.
  pub fn label(amount: &Display) -> String {
      format!("{} c", amount)
  }
  RS
    cat > /home/learner/lab/stamps/src/lib.rs <<'RS'
  //! Stamps for parcels.

  /// The stamp for a parcel of `grams`, if it can be sent for at most `budget` cents.
  pub fn stamp(grams: u32, budget: u32) -> Option<String> {
      if let Some(cents) = postage::r#try(grams)
          && cents <= budget
      {
          Some(postage::label(&cents))
      } else {
          None
      }
  }
  RS
  fi
checks:
  - name: stamp prices parcels
    run: |
      sy-test /home/learner/lab/stamps <<'RS'
      use stamps::stamp;

      #[test]
      fn in_budget() {
          assert_eq!(stamp(450, 100).as_deref(), Some("90 c"));
          assert_eq!(stamp(0, 50).as_deref(), Some("50 c"));
          assert_eq!(stamp(2000, 250).as_deref(), Some("250 c"));
      }

      #[test]
      fn over_budget_or_too_heavy() {
          assert_eq!(stamp(450, 89), None);
          assert_eq!(stamp(2001, 1000), None);
      }
      RS
    expect: ok
    timeout: 180
  - name: stamps is in Rust 2024, and postage says Rust 2015
    run: |
      cd /home/learner/lab/stamps
      key='^[[:space:]]*edition[[:space:]]*=[[:space:]]*["'\'']'
      echo "stamps=$(grep -c -E "${key}2024[\"']" Cargo.toml) postage=$(grep -c -E "${key}2015[\"']" postage/Cargo.toml)"
    expect: "stamps=1 postage=1"
  - name: The code is as it was
    run: |
      cd /home/learner/lab/stamps
      echo "chain=$(grep -c '&& cents <= budget' src/lib.rs) try=$(grep -c 'pub fn try(' postage/src/lib.rs) display=$(grep -c 'amount: &Display' postage/src/lib.rs)"
    expect: "chain=1 try=1 display=1"
solution: |
  cd /home/learner/lab/stamps
  sed -i 's/^version = "0.1.0"$/version = "0.1.0"\nedition = "2024"/' Cargo.toml
  sed -i 's/^version = "0.1.0"$/version = "0.1.0"\nedition = "2015"/' postage/Cargo.toml
  cargo build
```

```task
id: rolls
title: A name that became a keyword
goal: |
  `~/lab/rolls` is a Rust 2024 library over `dice`, a Rust 2021 library in `rolls/dice`. A `dice::Die` rolls the same numbers for the same seed:

      impl Die {
          pub fn new(seed: u32) -> Die
          pub fn gen(&mut self) -> u8
      }

  `gen` is the next roll, 1 to 6. Write the two functions in `src/lib.rs`:

  - `rolls(seed: u32, count: usize) -> Vec<u8>`, the first `count` rolls of a die made with `Die::new(seed)`, in order;
  - `gen(seed: u32) -> u8`, the first roll of a die made with `Die::new(seed)`. Older versions of `rolls` had it, and the programs that use it still call it by that name.

  Keep `rolls` in Rust 2024, and leave `dice` as it is.
hints:
  - "`die.gen()` in `rolls` is `expected identifier, found reserved keyword gen`: Rust 2024 reserved `gen`, and Rust 2021, where `dice` is, didn't."
  - "`r#gen` is the name `gen`, in any edition: `die.r#gen()` calls the method, and `pub fn r#gen(seed: u32) -> u8` defines a function named `gen`."
folder: /home/learner/lab/rolls
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/rolls/Cargo.toml ]; then
    pkg /home/learner/lab/rolls 2024
    printf 'dice = { path = "dice" }\n' >> /home/learner/lab/rolls/Cargo.toml
    pkg /home/learner/lab/rolls/dice 2021
    cat > /home/learner/lab/rolls/dice/src/lib.rs <<'RS'
  //! A die that rolls the same numbers for the same seed.

  /// A six-sided die.
  pub struct Die {
      state: u32,
  }

  impl Die {
      /// A die whose rolls follow from `seed`.
      pub fn new(seed: u32) -> Die {
          Die { state: seed }
      }

      /// The next roll, 1 to 6.
      pub fn gen(&mut self) -> u8 {
          self.state = self.state.wrapping_mul(1_103_515_245).wrapping_add(12_345);
          (self.state >> 16) as u8 % 6 + 1
      }
  }
  RS
    cat > /home/learner/lab/rolls/src/lib.rs <<'RS'
  //! Rolls of a die from dice.
  RS
  fi
checks:
  - name: rolls and gen give the die's rolls
    run: |
      sy-test /home/learner/lab/rolls <<'RS'
      use dice::Die;

      #[test]
      fn rolls_in_order() {
          for seed in [0, 7, 2024] {
              let mut die = Die::new(seed);
              let expected: Vec<u8> = (0..12).map(|_| die.r#gen()).collect();
              assert_eq!(rolls::rolls(seed, 12), expected, "seed {seed}");
          }
          assert!(rolls::rolls(7, 0).is_empty());
          assert!(rolls::rolls(7, 100).iter().all(|r| (1..=6).contains(r)));
      }

      #[test]
      fn gen_is_the_first_roll() {
          for seed in [0, 7, 2024] {
              assert_eq!(rolls::r#gen(seed), Die::new(seed).r#gen(), "seed {seed}");
          }
      }
      RS
    expect: ok
    timeout: 180
  - name: rolls is in Rust 2024, and dice is as it was
    run: |
      cd /home/learner/lab/rolls
      ed=$(cargo metadata -q --format-version 1 --no-deps | grep -o '"edition":"[0-9]*"' | sort -u | tr -d '"')
      echo "rolls $ed, dice $(grep -c '^edition = "2021"$' dice/Cargo.toml) $(grep -c 'pub fn gen(&mut self) -> u8' dice/src/lib.rs)"
    expect: "rolls edition:2024, dice 1 1"
    timeout: 60
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/rolls
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/rolls
  cat > src/lib.rs <<'RS'
  //! Rolls of a die from dice.

  use dice::Die;

  /// The first `count` rolls of a die made with `Die::new(seed)`, in order.
  pub fn rolls(seed: u32, count: usize) -> Vec<u8> {
      let mut die = Die::new(seed);
      (0..count).map(|_| die.r#gen()).collect()
  }

  /// The first roll of a die made with `Die::new(seed)`.
  pub fn r#gen(seed: u32) -> u8 {
      Die::new(seed).r#gen()
  }
  RS
  cargo build
```
