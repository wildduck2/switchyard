---
id: hygiene-and-scoping
title: "Hygiene and scoping"
summary: "A macro's own local variables can't clash with the caller's, and the caller's can't be reached by the macro, unless their names come from the call: that's hygiene, and this lesson, in `~/lab/hygiene`, shows where it applies, to local variables and labels, and where it doesn't, to functions and other items. Then where a macro can be used: after its definition in the file, in `~/lab/order`, inside modules and across files, with `#[macro_use]` and `pub(crate) use`. Then, in `~/lab/shapes`, other crates: `#[macro_export]`, `$crate`, and helper functions a macro calls."
minutes: 45
objectives:
  - "Explain mixed-site hygiene: local variables and labels resolve where the macro is defined, other names where it's called"
  - "Let a caller name a variable or label the macro defines, by taking it as an `ident` or a `lifetime`"
  - "Use a macro after its definition, in child modules and files, and outside its module with `#[macro_use]` or a `pub(crate) use` re-export"
  - "Export a macro with `#[macro_export]`, and know it lands at the crate root"
  - "Refer to the macro's own crate with `$crate`, for functions, types and helper macros, and keep what it refers to public"
sources:
  - title: "The Rust Reference, Macros By Example, Scoping, Exporting, and Importing"
    url: https://doc.rust-lang.org/reference/macros-by-example.html#scoping-exporting-and-importing
  - title: "The Rust Reference, Macros By Example, Hygiene"
    url: https://doc.rust-lang.org/reference/macros-by-example.html#hygiene
  - title: "The Little Book of Rust Macros, Hygiene"
    url: https://lukaswirth.dev/tlborm/decl-macros/minutiae/hygiene.html
  - title: "The Little Book of Rust Macros, Scoping"
    url: https://lukaswirth.dev/tlborm/decl-macros/minutiae/scoping.html
  - title: "The Little Book of Rust Macros, Import and Export"
    url: https://lukaswirth.dev/tlborm/decl-macros/minutiae/import-export.html
resources:
  - title: "The Rust Reference, Names, Scopes"
    url: https://doc.rust-lang.org/reference/names/scopes.html
    kind: reference
    note: "How every kind of name is scoped, macros among them, and the textual scope that only macros have."
  - title: "The Rust Reference, Procedural Macros, Hygiene"
    url: https://doc.rust-lang.org/reference/procedural-macros.html#procedural-macro-hygiene
    kind: reference
    note: "Procedural macros are unhygienic by default; the next module writes some."
---

## Two kinds of name

A macro writes code that's compiled where it's called. So a name in that code could mean what it means where the macro was written, or what it means where it was called. Rust picks per kind of name. The Reference: "Macros by example have mixed-site hygiene. This means that loop labels, block labels, and local variables are looked up at the macro definition site while other symbols are looked up at the macro invocation site."

- Local variables and labels: the macro's own stay its own, and the caller's are out of reach, unless the name was given in the call.
- Everything else, functions, types, modules, other macros: looked up where the macro is called, as if the caller had written the code.

The Little Book: "macro_rules! macros in Rust are partially hygienic, also called mixed hygiene. Specifically, they are hygienic when it comes to local variables, labels and $crate, but nothing else."

## Local variables

A new project, `~/lab/hygiene`:

```console runnable
$ cargo new hygiene
    Creating binary (application) `hygiene` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

`using_a!` defines `a`, and evaluates the expression it's given, which uses `a`:

```console runnable
$ cat src/main.rs
macro_rules! using_a {
    ($e:expr) => {{
        let a = 42;
        $e
    }};
}

fn main() {
    let four = using_a!(a / 10);
    println!("{four}");
}
$ cargo build
   Compiling hygiene v0.1.0 (/home/learner/lab/hygiene)
error[E0425]: cannot find value `a` in this scope
 --> src/main.rs:9:25
  |
9 |     let four = using_a!(a / 10);
  |                         ^ not found in this scope
  |
help: an identifier with the same name is defined here, but is not accessible due to macro hygiene
 --> src/main.rs:3:13
  |
3 |         let a = 42;
  |             ^
...
9 |     let four = using_a!(a / 10);
  |                ---------------- in this macro invocation
  = note: this error originates in the macro `using_a` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0425`.
error: could not compile `hygiene` (bin "hygiene") due to 1 previous error
```

- [E0425](https://doc.rust-lang.org/error_codes/E0425.html), "cannot find value `a` in this scope", pointing at the `a` in the call, `a / 10`. The macro's `let a = 42;` is right before `$e` in the expansion, and still doesn't count.
- The help says why: "an identifier with the same name is defined here, but is not accessible due to macro hygiene", at the macro's `let a`.

How: "Hygiene works by attaching an invisible \"syntax context\" value to all identifiers. When two identifiers are compared, both the identifiers' textual names and syntax contexts must be identical for the two to be considered equal." And: "Each macro_rules! macro expansion is given a new, unique syntax context for its contents." The `a` in `let a = 42` is written by the macro and has the macro's context; the `a` in `a / 10` came from the call and has the caller's. Same text, two names.

"tokens that were substituted into the expanded output retain their original syntax context". So when the caller supplies the name too, both `a`s are the caller's:

```console runnable
$ cat src/main.rs
macro_rules! using_a {
    ($a:ident, $e:expr) => {{
        let $a = 42;
        $e
    }};
}

fn main() {
    let four = using_a!(a, a / 10);
    println!("{four}");
}
$ cargo run -q
4
```

- `($a:ident, $e:expr)`: the variable's name is part of the call. `let $a = 42;` declares the caller's `a`, and `a / 10` finds it: `4`.

The other direction protects the caller. `double!` uses a variable of its own, `tmp`, and is given an expression that uses the caller's `tmp`:

```console runnable
$ cat src/main.rs
macro_rules! double {
    ($e:expr) => {{
        let tmp = 2;
        $e * tmp
    }};
}

fn main() {
    let tmp = 10;
    println!("{}", double!(tmp));
    println!("{}", double!(tmp + 1));
}
$ cargo run -q
20
22
```

- `20` and `22`: `tmp * 2` and `(tmp + 1) * 2`, with the caller's `tmp`, 10. Without hygiene, the macro's `let tmp = 2` would have shadowed it, and `double!(tmp)` would be `2 * 2`.

```console runnable
$ cargo expand -q main

fn main() {
    let tmp = 10;
    {
        ::std::io::_print(
            format_args!(
                "{0}\n",
                {
                    let tmp = 2;
                    tmp * tmp
                },
            ),
        );
    };
    {
        ::std::io::_print(
            format_args!(
                "{0}\n",
                {
                    let tmp = 2;
                    (tmp + 1) * tmp
                },
            ),
        );
    };
}
```

- `let tmp = 2; tmp * tmp`, which as text would be `4`; the program printed `20`. The expansion is printed as text, and text has no syntax contexts: the two `tmp`s look the same and aren't. Another reason `cargo expand`'s output isn't always code that compiles, or that compiles to the same thing.

## Everything else, from the call site

`report!` calls a function, `describe`, that it doesn't define:

```console runnable
$ cat src/main.rs
macro_rules! report {
    ($e:expr) => {
        println!("{} is {}", stringify!($e), describe($e))
    };
}

fn describe(n: i32) -> &'static str {
    if n % 2 == 0 { "even" } else { "odd" }
}

fn main() {
    report!(3 + 4);
    {
        fn describe(n: i32) -> &'static str {
            if n > 5 { "big" } else { "small" }
        }
        report!(3 + 4);
    }
}
$ cargo run -q
3 + 4 is odd
3 + 4 is big
```

- `3 + 4 is odd`: the first call is in `main`, where `describe` is the function at the top, which tells odd from even.
- `3 + 4 is big`: the second is in a block that defines its own `describe`, and that's the one the expansion called. A function name is looked up where the macro is called, as if `describe($e)` had been written there.
- The Reference's example says the same: in a macro, `func()` "Uses `func` from the invocation site."

The same for types, modules and macros. That's convenient for `println!`-style macros, which call whatever the caller has; and it's a trap for a macro meant for other crates, whose callers don't have the macro's helpers in scope. `$crate`, below, fixes that.

Hygiene also separates two calls of the same macro:

```console runnable
$ cat src/main.rs
macro_rules! m {
    (define) => {
        let x = 1;
    };
    (refer) => {
        println!("{x}");
    };
}

fn main() {
    m!(define);
    m!(refer);
}
$ cargo build
   Compiling hygiene v0.1.0 (/home/learner/lab/hygiene)
error[E0425]: cannot find value `x` in this scope
  --> src/main.rs:6:20
   |
 6 |         println!("{x}");
   |                    ^ not found in this scope
...
12 |     m!(refer);
   |     --------- in this macro invocation
   |
help: an identifier with the same name is defined here, but is not accessible due to macro hygiene
  --> src/main.rs:3:13
   |
 3 |         let x = 1;
   |             ^
...
11 |     m!(define);
   |     ---------- in this macro invocation
   = note: this error originates in the macro `m` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0425`.
error: could not compile `hygiene` (bin "hygiene") due to 1 previous error
```

- `m!(define)` declares `x`, and `m!(refer)`, the next statement, can't see it: E0425 again, with the same help. Each expansion has its own syntax context. The Reference: "Labels and local variables defined in macro expansion are not shared between invocations, so this code doesn't compile".

## Labels

`stop!` breaks out of a loop by its label:

```console runnable
$ cat src/main.rs
macro_rules! stop {
    () => {
        break 'outer
    };
}

fn main() {
    'outer: for i in 0..3 {
        for j in 0..3 {
            if i * j == 2 {
                println!("stopping at {i} {j}");
                stop!();
            }
        }
    }
}
$ cargo build
   Compiling hygiene v0.1.0 (/home/learner/lab/hygiene)
error[E0426]: use of undeclared label `'outer`
  --> src/main.rs:3:15
   |
 3 |         break 'outer
   |               ^^^^^^ undeclared label `'outer`
...
12 |                 stop!();
   |                 ------- in this macro invocation
   |
   = note: this error originates in the macro `stop` (in Nightly builds, run with -Z macro-backtrace for more info)

warning: unused label
 --> src/main.rs:8:5
  |
8 |     'outer: for i in 0..3 {
  |     ^^^^^^
  |
  = note: `#[warn(unused_labels)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0426`.
warning: `hygiene` (bin "hygiene") generated 1 warning
error: could not compile `hygiene` (bin "hygiene") due to 1 previous error; 1 warning emitted
```

- [E0426](https://doc.rust-lang.org/error_codes/E0426.html), "use of undeclared label `'outer`", at the macro's `break 'outer`. The label `'outer` in `main` is the caller's; the one in the macro has the macro's context.
- "unused label": from the compiler's side, nothing breaks to `main`'s `'outer`.

The label passed in, as a `lifetime`:

```console runnable
$ cat src/main.rs
macro_rules! stop {
    ($label:lifetime) => {
        break $label
    };
}

fn main() {
    'outer: for i in 0..3 {
        for j in 0..3 {
            if i * j == 2 {
                println!("stopping at {i} {j}");
                stop!('outer);
            }
        }
    }
    println!("done");
}
$ cargo run -q
stopping at 1 2
done
```

- `stop!('outer)`, with `($label:lifetime) => { break $label }`: the label is the caller's, and the `break` finds it.
- `stopping at 1 2`, then `done`: `1 * 2 == 2`, and the `break` left both loops.

## Items are not hygienic

```console runnable
$ cat src/main.rs
macro_rules! make_answer {
    () => {
        fn answer() -> i32 {
            42
        }

        struct Answer;
    };
}

make_answer!();

fn main() {
    let _ = Answer;
    println!("{}", answer());
}
$ cargo run -q
42
```

- `make_answer!()` defines a function, `answer`, and a struct, `Answer`, and `main` uses both by name: `42`. Items a macro writes are ordinary items, visible to everyone, as if the caller had written them, which is how macro-basics' `newtype!` defined its structs.
- `let _ = Answer;` makes a value of the unit struct and drops it, so that nothing is unused.

## Textual scope: after the definition

The second half is about where a macro can be called at all. A function can be called from anywhere in its module, above its definition or below; a `macro_rules!` macro can't. The Reference: "For historical reasons, the scoping of macros by example does not work entirely like items. Macros have two forms of scope: textual scope, and path-based scope."

```console runnable
$ cargo new order
    Creating binary (application) `order` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", early!());
}

macro_rules! early {
    () => {
        "defined after main"
    };
}
$ cargo build
   Compiling order v0.1.0 (/home/learner/lab/order)
error: cannot find macro `early` in this scope
 --> src/main.rs:2:20
  |
2 |     println!("{}", early!());
  |                    ^^^^^ consider moving the definition of `early` before this call
  |
note: a macro with the same name exists, but it appears later
 --> src/main.rs:5:14
  |
5 | macro_rules! early {
  |              ^^^^^

warning: unused macro definition: `early`
 --> src/main.rs:5:14
  |
5 | macro_rules! early {
  |              ^^^^^
  |
  = note: `#[warn(unused_macros)]` (part of `#[warn(unused)]`) on by default

warning: `order` (bin "order") generated 1 warning
error: could not compile `order` (bin "order") due to 1 previous error; 1 warning emitted
```

- "cannot find macro `early` in this scope", with "consider moving the definition of `early` before this call", and "a macro with the same name exists, but it appears later". "When macro_rules! is used to define a macro, the macro enters the scope after the definition".
- "unused macro definition": the call above doesn't count as a use.

A macro defined in a module:

```console runnable
$ cat src/main.rs
mod shapes {
    macro_rules! square {
        ($x:expr) => {
            $x * $x
        };
    }

    pub fn area(side: u32) -> u32 {
        square!(side)
    }
}

fn main() {
    println!("{}", shapes::area(4));
    println!("{}", square!(5));
}
$ cargo build
   Compiling order v0.1.0 (/home/learner/lab/order)
error: cannot find macro `square` in this scope
  --> src/main.rs:15:20
   |
15 |     println!("{}", square!(5));
   |                    ^^^^^^
   |
   = help: have you added the `#[macro_use]` on the module/import?

error: could not compile `order` (bin "order") due to 1 previous error
```

- `shapes::area(4)`, in the module, uses `square!` and is fine. `square!(5)` in `main`, after the module, isn't: "cannot find macro `square` in this scope". The textual scope ends with the module, "up until its surrounding scope, typically a module, is closed". The help names a fix: "have you added the `#[macro_use]` on the module/import?"

```console runnable
$ head -3 src/main.rs
#[macro_use]
mod shapes {
    macro_rules! square {
$ cargo run -q
16
25
```

- `#[macro_use]` on `mod shapes` keeps its macros in scope after the module: `16` and `25`. "When macro_use is used on a module, the module's macro scope extends beyond the module's lexical scope."

Order holds across files too. `banner!` is defined in `main.rs`, and used in `src/report.rs`, the module `report`:

```console runnable
$ cat src/main.rs
macro_rules! banner {
    ($s:expr) => {
        println!("== {} ==", $s)
    };
}

mod report;

fn main() {
    banner!("main");
    report::print();
}
$ cat src/report.rs
pub fn print() {
    banner!("report");
}
$ cargo run -q
== main ==
== report ==
```

- `mod report;` comes after the macro, so `report.rs` is in its scope: "This can enter child modules and even span across multiple files". The Little Book: "unlike everything else in the language, function-like macros will remain visible in sub-modules."

`mod report;` moved above the macro:

```console runnable
$ cat src/main.rs
mod report;

macro_rules! banner {
    ($s:expr) => {
        println!("== {} ==", $s)
    };
}

fn main() {
    banner!("main");
    report::print();
}
$ cargo build
   Compiling order v0.1.0 (/home/learner/lab/order)
error: cannot find macro `banner` in this scope
 --> src/report.rs:2:5
  |
2 |     banner!("report");
  |     ^^^^^^
  |
  = help: have you added the `#[macro_use]` on the module/import?

error: could not compile `order` (bin "order") due to 1 previous error
```

- "cannot find macro `banner` in this scope", in `report.rs`: the module is read where `mod report;` is, before the macro is defined. In a crate that defines macros for its own modules, the macros go first, or in a module declared first, with `#[macro_use]`.

## Path-based scope: `pub(crate) use`

The other way: a macro re-exported with `use` gets a path, like a function:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{:?}", util::twice!(7));
    println!("{:?}", crate::util::twice!("hi"));
}

mod util {
    macro_rules! twice {
        ($e:expr) => {
            ($e, $e)
        };
    }

    pub(crate) use twice;
}
$ cargo run -q
(7, 7)
("hi", "hi")
```

- `pub(crate) use twice;`, in `util`, right after the macro: "Macros can be re-exported to give them path-based scope from a module other than the crate root."
- `util::twice!(7)` and `crate::util::twice!("hi")` call it by path, from `main`, which comes before the module in the file. Path-based scope is the one items have, and order doesn't matter in it: `(7, 7)` and `("hi", "hi")`.
- `pub(crate)`, not `pub`: "Macros have an implicit visibility of pub(crate)." A `pub use` would be an error: the Reference's example marks `pub use private_m;` as one, since such a macro is public only within its crate. To reach other crates, the macro needs `#[macro_export]`.
- A call by path skips textual scope: "If the macro's name is qualified with a path, then it is only looked up in path-based scoping." A plain `twice!` call is looked up in textual scope first, then by path, which here would find nothing, without a `use util::twice;`.

## Other crates: `#[macro_export]`

A new package, `~/lab/shapes`, with a library, `src/lib.rs`, and a binary, `src/main.rs`. Cargo builds them as two crates, and `main.rs` uses the library as `shapes`, the way another crate would:

```console runnable
$ cargo new shapes
    Creating binary (application) `shapes` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/lib.rs
/// The area of a `w` by `h` rectangle.
pub fn area(w: u32, h: u32) -> u32 {
    w * h
}

macro_rules! rect_area {
    ($w:expr, $h:expr) => {
        area($w, $h)
    };
}
$ cat src/main.rs
fn main() {
    println!("{}", shapes::rect_area!(3, 4));
}
$ cargo build
   Compiling shapes v0.1.0 (/home/learner/lab/shapes)
warning: unused macro definition: `rect_area`
 --> src/lib.rs:6:14
  |
6 | macro_rules! rect_area {
  |              ^^^^^^^^^
  |
  = note: `#[warn(unused_macros)]` (part of `#[warn(unused)]`) on by default

warning: `shapes` (lib) generated 1 warning
error[E0433]: cannot find `rect_area` in `shapes`
 --> src/main.rs:2:28
  |
2 |     println!("{}", shapes::rect_area!(3, 4));
  |                            ^^^^^^^^^ could not find `rect_area` in `shapes`

For more information about this error, try `rustc --explain E0433`.
error: could not compile `shapes` (bin "shapes") due to 1 previous error
```

- [E0433](https://doc.rust-lang.org/error_codes/E0433.html), "cannot find `rect_area` in `shapes`": without `#[macro_export]`, a macro has no path, and nothing outside its crate can name it. "By default, macros only have textual scope and cannot be resolved by path."
- "unused macro definition", from the library: nothing in it calls `rect_area!`.

`#[macro_export]` added:

```console runnable
$ sed -n '/macro_export/,$p' src/lib.rs
#[macro_export]
macro_rules! rect_area {
    ($w:expr, $h:expr) => {
        area($w, $h)
    };
}
$ cargo build
   Compiling shapes v0.1.0 (/home/learner/lab/shapes)
error[E0425]: cannot find function `area` in this scope
 --> src/main.rs:2:20
  |
2 |     println!("{}", shapes::rect_area!(3, 4));
  |                    ^^^^^^^^^^^^^^^^^^^^^^^^ not found in this scope
  |
  = note: this error originates in the macro `shapes::rect_area` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0425`.
error: could not compile `shapes` (bin "shapes") due to 1 previous error
```

- E0425, "cannot find function `area` in this scope", pointing at the call in `main.rs`. The macro was found this time, and its code, `area($w, $h)`, was compiled in `main.rs`, where `area` isn't in scope. A function name is looked up at the call site, and the call site is another crate.
- "this error originates in the macro `shapes::rect_area`": the macro by its path.
- The caller could `use shapes::area;`. A macro shouldn't need that.

## `$crate`

"A special case is the $crate metavariable. It refers to the crate defining the macro, and can be used at the start of the path to look up items or macros which are not in scope at the invocation site.":

```console runnable
$ sed -n '/macro_export/,$p' src/lib.rs
#[macro_export]
macro_rules! rect_area {
    ($w:expr, $h:expr) => {
        $crate::area($w, $h)
    };
}
$ cargo run -q
12
```

- `$crate::area($w, $h)`: the `area` in the macro's crate, whoever calls it. `12`.

```console runnable
$ cargo expand -q --bin shapes

#![feature(prelude_import)]
extern crate std;
#[prelude_import]
use std::prelude::rust_2024::*;
fn main() {
    {
        ::std::io::_print(format_args!("{0}\n", ::shapes::area(3, 4)));
    };
}
```

- `::shapes::area(3, 4)`: in another crate, `$crate` became `::shapes`, an absolute path to the library. The Little Book: "This will always expand to an absolute path prefix to the containing crate". Called in the library itself, it means the library too. And a caller that renames the library in its `Cargo.toml` is fine: `$crate` doesn't depend on the name the caller uses. "Because crates can be renamed, there is a special substitution variable available: $crate."

Macros the macro calls need it too. `square_area!` calls `rect_area!`, and the binary imports only `square_area`:

```console runnable
$ tail -n 6 src/lib.rs
#[macro_export]
macro_rules! square_area {
    ($s:expr) => {
        rect_area!($s, $s)
    };
}
$ cat src/main.rs
use shapes::square_area;

fn main() {
    println!("{}", square_area!(5));
}
$ cargo build
   Compiling shapes v0.1.0 (/home/learner/lab/shapes)
error: cannot find macro `rect_area` in this scope
 --> src/main.rs:4:20
  |
4 |     println!("{}", square_area!(5));
  |                    ^^^^^^^^^^^^^^^
  |
  = note: this error originates in the macro `square_area` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `shapes` (bin "shapes") due to 1 previous error
```

- "cannot find macro `rect_area` in this scope": `rect_area!` in the expansion is looked up in `main.rs`, which only imported `square_area`.

```console runnable
$ tail -n 6 src/lib.rs
#[macro_export]
macro_rules! square_area {
    ($s:expr) => {
        $crate::rect_area!($s, $s)
    };
}
$ cargo run -q
25
```

- `$crate::rect_area!($s, $s)`: the macro by its path in the library, and `25`. `#[macro_export]` put `rect_area` at the library's root, so `$crate::rect_area!` names it.

## `$crate` and privacy

A macro that calls a private function of its crate:

```console runnable
$ sed -n '/^fn scale/,$p' src/lib.rs
fn scale() -> u32 {
    10
}

#[macro_export]
macro_rules! scaled {
    ($e:expr) => {
        $e * $crate::scale()
    };
}
$ cat src/main.rs
fn main() {
    println!("{}", shapes::scaled!(4));
}
$ cargo build
   Compiling shapes v0.1.0 (/home/learner/lab/shapes)
warning: function `scale` is never used
  --> src/lib.rs:20:4
   |
20 | fn scale() -> u32 {
   |    ^^^^^
   |
   = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `shapes` (lib) generated 1 warning
error[E0603]: function `scale` is private
  --> src/main.rs:2:20
   |
 2 |     println!("{}", shapes::scaled!(4));
   |                    ^^^^^^^^^^^^^^^^^^ private function
   |
note: the function `scale` is defined here
  --> src/lib.rs:20:1
   |
20 | fn scale() -> u32 {
   | ^^^^^^^^^^^^^^^^^
   = note: this error originates in the macro `shapes::scaled` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0603`.
error: could not compile `shapes` (bin "shapes") due to 1 previous error
```

- [E0603](https://doc.rust-lang.org/error_codes/E0603.html), "function `scale` is private", pointing at the call in `main.rs`. `$crate` finds the function, and doesn't open it up: "its use has no effect on visibility. An item or macro referred to must still be visible from the invocation site."
- "function `scale` is never used", from the library: the only use is in code the macro writes elsewhere, and the library's own build doesn't see it.

The usual way out is a public function that isn't part of the documented API:

```console runnable
$ sed -n '/^#\[doc(hidden)\]/,$p' src/lib.rs
#[doc(hidden)]
pub fn __scale() -> u32 {
    10
}

#[macro_export]
macro_rules! scaled {
    ($e:expr) => {
        $e * $crate::__scale()
    };
}
$ cargo run -q
40
```

- `#[doc(hidden)]` leaves `__scale` out of the crate's documentation, and `pub` makes it reachable. The leading `__` is a convention that tells readers it's for the macro, not for them. `40`, `4 * 10`.

## `#[macro_export]` puts the macro at the root

`circle_area!` is defined in `pub mod circles`, with `#[macro_export]`:

```console runnable
$ tail -n 9 src/lib.rs

pub mod circles {
    #[macro_export]
    macro_rules! circle_area {
        ($r:expr) => {
            3.14159 * $r * $r
        };
    }
}
$ cat src/main.rs
fn main() {
    println!("{}", shapes::circle_area!(2.0));
    println!("{}", shapes::circles::circle_area!(2.0));
}
$ cargo build
   Compiling shapes v0.1.0 (/home/learner/lab/shapes)
error[E0433]: cannot find `circle_area` in `circles`
 --> src/main.rs:3:37
  |
3 |     println!("{}", shapes::circles::circle_area!(2.0));
  |                                     ^^^^^^^^^^^ could not find `circle_area` in `circles`

For more information about this error, try `rustc --explain E0433`.
error: could not compile `shapes` (bin "shapes") due to 1 previous error
```

- E0433, "could not find `circle_area` in `circles`", for `shapes::circles::circle_area!`. The first line, `shapes::circle_area!`, compiled. "The macro_export attribute exports the macro from the crate and makes it available in the root of the crate for path-based resolution." Where the macro was written doesn't matter: every exported macro is at the root.
- That's why `$crate::rect_area!` worked: every exported macro is `$crate::name!`.
- Callers write `use shapes::circle_area;`, or `shapes::circle_area!(…)` with the path. Older code uses `#[macro_use] extern crate shapes;`, from before the 2018 edition, which imports every exported macro.

The Little Book's advice, for names that aren't macros, from any crate the macro uses, std included: "It is recommended that you always use absolute paths to non-macro names, to avoid conflicts, including names in the standard library." `::std::collections::BTreeMap` in a transcriber can't be confused with a `BTreeMap` the caller defined.

## Check yourself

```quiz
id: mixed-site
question: "Which names in a `macro_rules!` transcriber are looked up where the macro is defined, not where it's called?"
options:
  - text: "Local variables and labels"
    correct: true
  - text: "Every name: macros are hygienic"
    why: "`report!` called the `describe` defined in the caller's block: `3 + 4 is big`."
  - text: "Functions and types"
    why: "Those come from the call site: that's why `rect_area!` needed `$crate::area` in another crate."
explain: "\"loop labels, block labels, and local variables are looked up at the macro definition site while other symbols are looked up at the macro invocation site.\""
```

```quiz
id: using-a
question: "`using_a!` is `($e:expr) => {{ let a = 42; $e }}`. Why does `using_a!(a / 10)` fail with E0425?"
options:
  - text: "The `a` in the call has the caller's syntax context, and the macro's `let a` has the macro's: they're different names"
    correct: true
  - text: "`$e` is evaluated before the `let`"
    why: "The expansion has `let a = 42;` first. The names differ, not the order."
  - text: "Macros can't declare variables"
    why: "They can; `using_a!(a, a / 10)`, with the name passed in, declared the caller's `a` and printed `4`."
explain: "Pass the name as `$a:ident` and write `let $a = 42;`."
```

```quiz
id: expand-tmp
question: "`double!(tmp)` printed `20`, but `cargo expand` shows `let tmp = 2; tmp * tmp`. Which is right?"
options:
  - text: "The program: the expansion is printed as text, which drops the syntax contexts that keep the two `tmp`s apart"
    correct: true
  - text: "The expansion: the program has a bug"
    why: "`20` is `10 * 2`, the caller's `tmp` times the macro's. That's what hygiene promises."
  - text: "Neither: it depends on the optimisation level"
    why: "Name resolution happens before any optimisation; the build was a plain debug build."
explain: "\"There should be no expectation that the expanded code can be compiled successfully, nor that if it compiles then it behaves the same as the original code.\""
```

```quiz
id: text-order
question: "`main.rs` has `mod report;`, then `macro_rules! banner`, then `fn main`. `report.rs` calls `banner!`. What happens?"
options:
  - text: "\"cannot find macro `banner` in this scope\", in `report.rs`: the module comes before the definition"
    correct: true
  - text: "It works: the module is in the same crate"
    why: "Textual scope follows the order of the source, across files: with `mod report;` after the macro, it worked."
  - text: "It works, because `banner!` is used after `main` starts"
    why: "Calls inside functions don't change it: what counts is where the call is in the source, and `report.rs` is read at `mod report;`."
explain: "Define macros before the modules that use them, or put them in a module declared first, with `#[macro_use]`."
```

```quiz
id: reexport
question: "How does `util::twice!(7)` work from `main`, when `twice!` is defined later in the file, in `mod util`?"
options:
  - text: "`pub(crate) use twice;` in `util` gives the macro a path, and path-based scope doesn't depend on order"
    correct: true
  - text: "Macros defined in modules are always visible to the whole crate"
    why: "`square!`, in `mod shapes` without a re-export or `#[macro_use]`, wasn't visible in `main`."
  - text: "`#[macro_export]`"
    why: "There's none on `twice!`. `#[macro_export]` would put it at the crate root, for other crates."
explain: "A macro has \"an implicit visibility of pub(crate)\", so the re-export can be `pub(crate)` and no wider."
```

```quiz
id: export-root
question: "`#[macro_export] macro_rules! circle_area` is defined inside `pub mod circles` of the crate `shapes`. How do other crates call it?"
options:
  - text: "`shapes::circle_area!(…)`: exported macros are at the crate root"
    correct: true
  - text: "`shapes::circles::circle_area!(…)`"
    why: "That failed: \"could not find `circle_area` in `circles`\"."
  - text: "Only with `#[macro_use] extern crate shapes;`"
    why: "That still works, but a path or a `use shapes::circle_area;` is enough."
explain: "\"The macro_export attribute exports the macro from the crate and makes it available in the root of the crate for path-based resolution.\""
```

```quiz
id: dollar-crate
question: "An exported macro calls `area($w, $h)`, a public function of its crate. A caller in another crate gets E0425. What's the fix in the macro?"
options:
  - text: "`$crate::area($w, $h)`"
    correct: true
  - text: "`crate::area($w, $h)`"
    why: "`crate` in code written at the call site means the caller's crate. `$crate` means the macro's, and became `::shapes`."
  - text: "`self::area($w, $h)`"
    why: "`self` is the module the code ends up in, the caller's."
explain: "Helper macros need it too: `$crate::rect_area!($s, $s)`."
```

```quiz
id: private
question: "A macro calls `$crate::scale()`, and `scale` is a private function. What happens in another crate?"
options:
  - text: "E0603, \"function `scale` is private\": `$crate` doesn't change visibility"
    correct: true
  - text: "It works: `$crate` gives the macro its crate's access"
    why: "\"its use has no effect on visibility. An item or macro referred to must still be visible from the invocation site.\""
  - text: "It works, but only in release builds"
    why: "Privacy is checked the same way in every build."
explain: "Make the helper `pub`, and `#[doc(hidden)]` to keep it out of the documentation: `__scale` printed `40`."
```

## Practice

```task
id: each-index
title: Let the caller name it
goal: |
  `~/lab/each-index` has `each!(item in list => { body })`, which runs the body for each item of a list, with the item bound to the name the call gives. The body is meant to be able to use the item's position too, as `index`; it can't, and every call that uses `index` fails with "cannot find value `index` in this scope".

  Change `each!` so that the call names the position as well, before the item:

  - `each!(i, word in ["a", "b", "c"] => { … })` runs the body three times, with `i` 0, 1, 2 and `word` "a", "b", "c";
  - any names work: `each!(n, x in vec![10usize, 20] => { … })`;
  - the body can use the caller's variables, as it does now: a `Vec` declared before the call can be pushed to.
hints:
  - "The `index` in the body comes from the call, and the macro's `index` from the macro: hygiene keeps them apart. A name the macro declares and the caller uses has to come from the call."
  - "Add a metavariable for it, `($index:ident, $item:ident in $list:expr => $body:block)`, and use it where the macro declares the position: `for ($index, $item) in …`."
folder: /home/learner/lab/each-index
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/each-index/Cargo.toml ]; then
    pkg /home/learner/lab/each-index
    cat > /home/learner/lab/each-index/src/lib.rs <<'RS'
  /// Runs `$body` for each item of `$list`, with `$item` bound to the item and `index` to its
  /// position, from 0.
  #[macro_export]
  macro_rules! each {
      ($item:ident in $list:expr => $body:block) => {
          for (index, $item) in $list.into_iter().enumerate() $body
      };
  }
  RS
  fi
checks:
  - name: The call names the position and the item
    run: |
      sy-test /home/learner/lab/each-index <<'RS'
      use each_index::each;

      #[test]
      fn names_both() {
          let mut seen = Vec::new();
          each!(i, word in ["a", "b", "c"] => {
              seen.push(format!("{i}:{word}"));
          });
          assert_eq!(seen, ["0:a", "1:b", "2:c"]);
      }

      #[test]
      fn any_names() {
          let mut total = 0;
          each!(n, x in vec![10usize, 20] => {
              total += n * x;
          });
          assert_eq!(total, 20);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/each-index
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/each-index
  cat > src/lib.rs <<'RS'
  /// Runs `$body` for each item of `$list`, with `$item` bound to the item and `$index` to its
  /// position, from 0.
  #[macro_export]
  macro_rules! each {
      ($index:ident, $item:ident in $list:expr => $body:block) => {
          for ($index, $item) in $list.into_iter().enumerate() $body
      };
  }
  RS
  cargo build
```

```task
id: crate-paths
title: Paths that work from anywhere
goal: |
  `~/lab/lengths` is a library with a type, `Meters`, and two exported macros: `meters!(3.5)` makes a `Meters`, and `km!(2.0)` makes one from kilometres, by calling `meters!`. Inside the library both work. From another crate that imports only the macro it calls, neither does: `use lengths::meters;` then `meters!(3.5)` can't find `Meters`, and `use lengths::km;` then `km!(2.0)` can't find `meters!`.

  Fix the macros, so that from another crate:

  - with only `use lengths::meters;`, `meters!(3.5).value()` is 3.5;
  - with only `use lengths::km;`, `km!(2.0).value()` is 2000.0.

  Don't change `Meters`.
hints:
  - "`Meters::new` and `meters!` in the expansions are looked up where the macro is called, in the caller's crate, which didn't import them."
  - "`$crate::` in front of a path means the macro's own crate, wherever it's called: `$crate::Meters::new($x)`, and `$crate::meters!(…)` for an exported macro, which is at the crate root."
folder: /home/learner/lab/lengths
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lengths/Cargo.toml ]; then
    pkg /home/learner/lab/lengths
    cat > /home/learner/lab/lengths/src/lib.rs <<'RS'
  /// A length in metres.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Meters(f64);

  impl Meters {
      pub fn new(value: f64) -> Self {
          Self(value)
      }

      pub fn value(self) -> f64 {
          self.0
      }
  }

  /// A `Meters` of `$x` metres.
  #[macro_export]
  macro_rules! meters {
      ($x:expr) => {
          Meters::new($x)
      };
  }

  /// A `Meters` of `$x` kilometres.
  #[macro_export]
  macro_rules! km {
      ($x:expr) => {
          meters!($x * 1000.0)
      };
  }
  RS
  fi
checks:
  - name: meters! and km! work with only themselves imported
    run: |
      sy-test /home/learner/lab/lengths <<'RS'
      mod only_meters {
          use lengths::meters;

          #[test]
          fn meters() {
              assert_eq!(meters!(3.5).value(), 3.5);
              assert_eq!(meters!(1.0 + 0.5).value(), 1.5);
          }
      }

      mod only_km {
          use lengths::km;

          #[test]
          fn km() {
              assert_eq!(km!(2.0).value(), 2000.0);
          }
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/lengths
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/lengths
  sed -i -e 's/^        Meters::new(\$x)$/        $crate::Meters::new($x)/' -e 's/^        meters!(\$x \* 1000.0)$/        $crate::meters!($x * 1000.0)/' src/lib.rs
  cargo build
```

```task
id: module-order
title: A macro for another module
goal: |
  `~/lab/receipt` is a library in three files. `src/format.rs` defines a macro, `dollars!(cents)`, which writes an amount of cents as `$12.34`. `src/report.rs` uses it in `total_line`, which the library exports. The library doesn't compile: "cannot find macro `dollars` in this scope", in `report.rs`.

  Make it compile, with the macro still defined in `src/format.rs`, so that:

  - `receipt::total_line(1234)` is `"total: $12.34"`, and `receipt::total_line(5)` is `"total: $0.05"`.
hints:
  - "A macro's textual scope ends with its module. `report.rs` is another module, and `format.rs`'s macros aren't in scope there."
  - "`#[macro_use]` on `mod format;`, in `src/lib.rs`, keeps them in scope after the module, for everything declared after it. `mod format;` is already first."
  - "Or give the macro a path: `pub(crate) use dollars;` in `format.rs`, after the macro, and `use crate::format::dollars;` in `report.rs`."
folder: /home/learner/lab/receipt
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/receipt/Cargo.toml ]; then
    pkg /home/learner/lab/receipt
    cat > /home/learner/lab/receipt/src/lib.rs <<'RS'
  mod format;
  mod report;

  pub use report::total_line;
  RS
    cat > /home/learner/lab/receipt/src/format.rs <<'RS'
  /// `$cents` cents as dollars and cents: `$12.34`.
  macro_rules! dollars {
      ($cents:expr) => {
          format!("${}.{:02}", $cents / 100, $cents % 100)
      };
  }
  RS
    cat > /home/learner/lab/receipt/src/report.rs <<'RS'
  /// The last line of a receipt.
  pub fn total_line(cents: u64) -> String {
      format!("total: {}", dollars!(cents))
  }
  RS
  fi
checks:
  - name: total_line formats the amount
    run: |
      sy-test /home/learner/lab/receipt <<'RS'
      #[test]
      fn totals() {
          assert_eq!(receipt::total_line(1234), "total: $12.34");
          assert_eq!(receipt::total_line(5), "total: $0.05");
          assert_eq!(receipt::total_line(100), "total: $1.00");
      }
      RS
    expect: ok
    timeout: 120
  - name: dollars! is still defined in format.rs
    run: grep -c 'macro_rules! dollars' /home/learner/lab/receipt/src/format.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/receipt
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/receipt
  sed -i 's/^mod format;$/#[macro_use]\nmod format;/' src/lib.rs
  cargo build
```
