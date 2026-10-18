---
id: repetition
title: "Repetition"
summary: "`$( … ),*` matches a list, and writes code for each item in it. This lesson, in `~/lab/repeats`, builds a `my_vec!`, a `sum!` and a `map!`, with the three operators, `*`, `+` and `?`, and separators that differ between the matcher and the transcriber. Then the transcriber's rules, and the errors when they're broken: metavariables that repeat together must repeat as often, one that repeats must be used inside a repetition, and a repetition needs a metavariable to drive it. Then nesting, and counting: by recursion, by the length of a slice, and with the nightly `${count(…)}`."
minutes: 40
objectives:
  - "Match and write lists with `$( … ) sep op`, using `*`, `+` and `?`, with a separator or none"
  - "Accept an optional trailing comma with `$(,)?`"
  - "Write a different separator in the transcriber than the matcher took, and repeat several metavariables together"
  - "Read the transcriber's errors: a metavariable still repeating, a repetition without one, and two that repeat a different number of times"
  - "Nest repetitions, and use an outer metavariable inside an inner repetition"
  - "Count a repetition, with a recursive macro or a slice's length, and know what `${count(…)}` and `${index()}` do on nightly"
sources:
  - title: "The Rust Reference, Macros By Example, Repetitions"
    url: https://doc.rust-lang.org/reference/macros-by-example.html#repetitions
  - title: "The Little Book of Rust Macros, A Methodical Introduction"
    url: https://lukaswirth.dev/tlborm/decl-macros/macros-methodical.html
  - title: "The Little Book of Rust Macros, Counting"
    url: https://lukaswirth.dev/tlborm/decl-macros/building-blocks/counting.html
  - title: "std, Macro std::vec"
    url: https://doc.rust-lang.org/std/macro.vec.html
resources:
  - title: "The Rust Programming Language, Declarative Macros for General Metaprogramming"
    url: https://doc.rust-lang.org/book/ch20-05-macros.html#declarative-macros-for-general-metaprogramming
    kind: guide
    note: "The Book's simplified `vec!`, a repetition taken apart piece by piece."
  - title: "Tracking issue for macro_metavar_expr"
    url: https://github.com/rust-lang/rust/issues/83527
    kind: reference
    note: "Where `${count(…)}`, `${index()}` and the other metavariable expressions stand on their way to stable."
---

## A list in, code for each item out

`vec![1, 2, 3]` takes any number of expressions. A matcher says "any number of these" with a repetition. The Reference: "In both the matcher and transcriber, repetitions are indicated by placing the tokens to be repeated inside $(…), followed by a repetition operator, optionally with a separator token between."

The three operators:

- `*`: "any number of repetitions", none included.
- `+`: "any number but at least one".
- `?`: "an optional fragment with zero or one occurrence".

The separator goes between the `)` and the operator: in `$($x:expr),*`, it's `,`. "The separator token can be any token other than a delimiter or one of the repetition operators, but ; and , are the most common." So `+` can't separate, since it's an operator.

A new project, `~/lab/repeats`:

```console runnable
$ cargo new repeats
    Creating binary (application) `repeats` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

A `vec!` of your own:

```console runnable
$ cat src/main.rs
macro_rules! my_vec {
    ($($x:expr),*) => {{
        let mut v = Vec::new();
        $(v.push($x);)*
        v
    }};
}

fn main() {
    let empty: Vec<i32> = my_vec![];
    println!("{:?}", empty);
    println!("{:?}", my_vec![1, 2, 3]);
    println!("{:?}", my_vec!["a"]);
}
$ cargo run -q
warning: variable does not need to be mutable
  --> src/main.rs:3:13
   |
 3 |         let mut v = Vec::new();
   |             ----^
   |             |
   |             help: remove this `mut`
...
10 |     let empty: Vec<i32> = my_vec![];
   |                           --------- in this macro invocation
   |
   = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default
   = note: this warning originates in the macro `my_vec` (in Nightly builds, run with -Z macro-backtrace for more info)

[]
[1, 2, 3]
["a"]
```

- `($($x:expr),*)`: any number of expressions, separated by commas. Each is bound to `$x`. "Metavariables are matched to every repetition of their corresponding fragment."
- `$(v.push($x);)*` in the transcriber writes `v.push(…);` once for each `$x`, in order. There's no separator here: the `;` is inside the parentheses, part of what's repeated. "The repeated fragment both matches and transcribes to the specified number of the fragment, separated by the separator token."
- `[]`, `[1, 2, 3]` and `["a"]`: zero, three and one items. The element type is inferred from the pushes; for `my_vec![]` there are none, so `empty` has a type written out, `Vec<i32>`.
- The warning, "variable does not need to be mutable", points at `let mut v` in the macro, and at `my_vec![]`, "in this macro invocation". With no items, the code is `let mut v = Vec::new(); v`, and nothing changes `v`. A lint looks at the code each call became, so a macro can be fine for one call and warned about for another. std's `vec!` has a rule of its own for the empty case, `() => { ... }`; `map!`, below, uses `#[allow(unused_mut)]`.

```console runnable
$ cargo expand -q main

fn main() {
    let empty: Vec<i32> = {
        let mut v = Vec::new();
        v
    };
    {
        ::std::io::_print(format_args!("{0:?}\n", empty));
    };
    {
        ::std::io::_print(
            format_args!(
                "{0:?}\n",
                {
                    let mut v = Vec::new();
                    v.push(1);
                    v.push(2);
                    v.push(3);
                    v
                },
            ),
        );
    };
    {
        ::std::io::_print(
            format_args!(
                "{0:?}\n",
                {
                    let mut v = Vec::new();
                    v.push("a");
                    v
                },
            ),
        );
    };
}
```

- Each call became a block: `my_vec![1, 2, 3]` has three `push`es, `my_vec!["a"]` one, `my_vec![]` none.

A comma after the last item:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let empty: Vec<i32> = my_vec![];
    println!("{:?}", empty);
    println!("{:?}", my_vec![1, 2, 3]);
    println!("{:?}", my_vec!["a"]);
    println!("{:?}", my_vec![4, 5, 6,]);
}
$ cargo build
   Compiling repeats v0.1.0 (/home/learner/lab/repeats)
error: unexpected end of macro invocation
  --> src/main.rs:14:38
   |
 1 | macro_rules! my_vec {
   | ------------------- when calling this macro
...
14 |     println!("{:?}", my_vec![4, 5, 6,]);
   |                                      ^ missing tokens in macro arguments
   |
note: while trying to match meta-variable `$x:expr`
  --> src/main.rs:2:8
   |
 2 |     ($($x:expr),*) => {{
   |        ^^^^^^^

error: could not compile `repeats` (bin "repeats") due to 1 previous error
```

- "unexpected end of macro invocation", at the `]` after `6,`. After a `,`, the repetition expects another `$x:expr`, "while trying to match meta-variable `$x:expr`", and the input ends.

`$(,)?` after the repetition takes an optional comma: a repetition of a single `,` token, zero or one time:

```console runnable
$ sed -n '/^macro_rules/,/^}/p' src/main.rs
macro_rules! my_vec {
    ($($x:expr),* $(,)?) => {{
        let mut v = Vec::new();
        $(v.push($x);)*
        v
    }};
}
$ cargo run -q
warning: variable does not need to be mutable
  --> src/main.rs:3:13
   |
 3 |         let mut v = Vec::new();
   |             ----^
   |             |
   |             help: remove this `mut`
...
10 |     let empty: Vec<i32> = my_vec![];
   |                           --------- in this macro invocation
   |
   = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default
   = note: this warning originates in the macro `my_vec` (in Nightly builds, run with -Z macro-backtrace for more info)

[]
[1, 2, 3]
["a"]
[4, 5, 6]
```

- `[4, 5, 6]`: the trailing comma is accepted, and the earlier calls, without one, still work. The same warning as before, from `my_vec![]`.
- std's `vec!` is written the same way: `($($x:expr),+ $(,)?) => { ... };`.

The matcher, the bindings it makes and the code the transcriber writes, with each part of the repetition named:

```diagram macro-repetition
One call matched by a repetition, the binding of $x for each item, and the three pushes written for them.
```

## `+`, at least one

```console runnable
$ cat src/main.rs
macro_rules! sum {
    ($($x:expr),+ $(,)?) => {
        0 $(+ $x)+
    };
}

fn main() {
    println!("{}", sum!(7));
    println!("{}", sum!(1, 2, 3, 4));
    println!("{}", sum!(10, 20,));
}
$ cargo run -q
7
10
30
```

- `($($x:expr),+ $(,)?)`: one or more expressions, and an optional trailing comma.
- `0 $(+ $x)+` in the transcriber: the `+` inside the parentheses is a token to write, the `+` after them the operator. `+` can't be the separator, so each item carries its own `+`, and the sum starts from `0`.
- `7`, `10` and `30`: `sum!(7)`, `sum!(1, 2, 3, 4)` and `sum!(10, 20,)`.

```console runnable
$ cargo expand -q main

fn main() {
    {
        ::std::io::_print(format_args!("{0}\n", 0 + 7));
    };
    {
        ::std::io::_print(format_args!("{0}\n", 0 + 1 + 2 + 3 + 4));
    };
    {
        ::std::io::_print(format_args!("{0}\n", 0 + 10 + 20));
    };
}
```

- `0 + 7`, `0 + 1 + 2 + 3 + 4` and `0 + 10 + 20`: one `+ $x` for each item.

`sum!()`, with nothing:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{}", sum!(7));
    println!("{}", sum!(1, 2, 3, 4));
    println!("{}", sum!(10, 20,));
    println!("{}", sum!());
}
$ cargo build
   Compiling repeats v0.1.0 (/home/learner/lab/repeats)
error: unexpected end of macro invocation
  --> src/main.rs:11:20
   |
 1 | macro_rules! sum {
   | ---------------- when calling this macro
...
11 |     println!("{}", sum!());
   |                    ^^^^^^ missing tokens in macro arguments
   |
note: while trying to match meta-variable `$x:expr`
  --> src/main.rs:2:8
   |
 2 |     ($($x:expr),+ $(,)?) => {
   |        ^^^^^^^

error: could not compile `repeats` (bin "repeats") due to 1 previous error
```

- "unexpected end of macro invocation", "while trying to match meta-variable `$x:expr`": `+` needs at least one. With `*`, `sum!()` would be `0`.

## A separator of its own in the transcriber

The transcriber's separator doesn't have to be the matcher's:

```console runnable
$ cat src/main.rs
macro_rules! reset {
    ($($var:ident),+) => {
        $($var = 0);+
    };
}

fn main() {
    let (mut a, mut b, mut c) = (1, 2, 3);
    println!("{a} {b} {c}");
    reset!(a, b);
    println!("{a} {b} {c}");
    reset!(c);
    println!("{a} {b} {c}");
}
$ cargo run -q
1 2 3
0 0 3
0 0 0
```

- The matcher takes identifiers separated by `,`: `reset!(a, b)`.
- `$($var = 0);+` writes `a = 0; b = 0`: the same items, separated by `;`. The Reference: "=> { $( $i );* } is correct and replaces a comma-separated list of identifiers with a semicolon-separated list."
- `1 2 3`, then `0 0 3`, then `0 0 0`. The assignments change the caller's variables: `a` and `b` are names from the call, so `a = 0` is about the `a` in `main`.
- The call is a statement, `reset!(a, b);`, and the `;` after it ends the last assignment, which the `;` separator didn't.

```console runnable
$ cargo expand -q main

fn main() {
    let (mut a, mut b, mut c) = (1, 2, 3);
    {
        ::std::io::_print(format_args!("{0} {1} {2}\n", a, b, c));
    };
    a = 0;
    b = 0;
    {
        ::std::io::_print(format_args!("{0} {1} {2}\n", a, b, c));
    };
    c = 0;
    {
        ::std::io::_print(format_args!("{0} {1} {2}\n", a, b, c));
    };
}
```

- `a = 0;` and `b = 0;`, then later `c = 0;`.

## Several metavariables in one repetition

```console runnable
$ cat src/main.rs
use std::collections::BTreeMap;

macro_rules! map {
    ($($k:expr => $v:expr),* $(,)?) => {{
        #[allow(unused_mut)]
        let mut m = BTreeMap::new();
        $(m.insert($k, $v);)*
        m
    }};
}

fn main() {
    let ports = map! {
        "http" => 80,
        "https" => 443,
        "ssh" => 22,
    };
    println!("{ports:?}");
    let empty: BTreeMap<&str, i32> = map! {};
    println!("{empty:?}");
}
$ cargo run -q
{"http": 80, "https": 443, "ssh": 22}
{}
```

- `$($k:expr => $v:expr),*`: each item is a key, `=>` and a value. `=>` may follow an `expr`, so the matcher is allowed.
- `$(m.insert($k, $v);)*`: `$k` and `$v` are used in the same repetition, and the first key goes with the first value, and so on.
- `{"http": 80, "https": 443, "ssh": 22}`: a `BTreeMap` keeps its keys sorted, so the order is the same on every run. `{}`: the empty map, whose type was written out.
- `map! { … }`, with braces: the call reads like a block of entries. Any delimiters would do.
- `#[allow(unused_mut)]` on the `let`: no warning for `map! {}`, as there was for `my_vec![]`.

Two repetitions, used together in the transcriber:

```console runnable
$ cat src/main.rs
macro_rules! pairs {
    ($($a:expr),* ; $($b:expr),*) => {
        [$(($a, $b)),*]
    };
}

fn main() {
    println!("{:?}", pairs!(1, 2, 3; "one", "two", "three"));
}
$ cargo run -q
[(1, "one"), (2, "two"), (3, "three")]
```

- `($($a:expr),* ; $($b:expr),*)`: two lists, separated by `;`. `$a` and `$b` are in different repetitions in the matcher, and in one, `$(($a, $b)),*`, in the transcriber.
- `[(1, "one"), (2, "two"), (3, "three")]`: the first `$a` with the first `$b`, and so on.

With three numbers and two names:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{:?}", pairs!(1, 2, 3; "one", "two"));
}
$ cargo build
   Compiling repeats v0.1.0 (/home/learner/lab/repeats)
error: meta-variable `a` repeats 3 times, but `b` repeats 2 times
 --> src/main.rs:3:11
  |
3 |         [$(($a, $b)),*]
  |           ^^^^^^^^^^

error: could not compile `repeats` (bin "repeats") due to 1 previous error
```

- "meta-variable `a` repeats 3 times, but `b` repeats 2 times", pointing at the repetition in the transcriber. The Reference: "If multiple metavariables appear in the same repetition, they must be bound to the same number of fragments." The error comes from the call: the macro is fine, `pairs!(1, 2, 3; "one", "two", "three")` worked.

## The transcriber's rules

Two macros that break the other two:

```console runnable
$ cat src/main.rs
macro_rules! first {
    ($($x:expr),*) => {
        $x
    };
}

macro_rules! hellos {
    ($($x:expr),*) => {
        [$("hello"),*]
    };
}

fn main() {
    println!("{}", first!(1, 2, 3));
    println!("{:?}", hellos!(1, 2, 3));
}
$ cargo build
   Compiling repeats v0.1.0 (/home/learner/lab/repeats)
error: variable `x` is still repeating at this depth
 --> src/main.rs:3:9
  |
3 |         $x
  |         ^^

error: attempted to repeat an expression containing no syntax variables matched as repeating at this depth
 --> src/main.rs:9:11
  |
9 |         [$("hello"),*]
  |           ^^^^^^^^^

error: could not compile `repeats` (bin "repeats") due to 2 previous errors
```

- "variable `x` is still repeating at this depth": `first!` uses `$x` outside any repetition, and `$x` is a list. Which one? The macro doesn't pick: "A metavariable must appear in exactly the same number, kind, and nesting order of repetitions in the transcriber as it did in the matcher."
- "attempted to repeat an expression containing no syntax variables matched as repeating at this depth": `$("hello"),*` has no metavariable in it, so nothing says how many times to repeat it. "Each repetition in the transcriber must contain at least one metavariable to decide how many times to expand it."
- Like the count mismatch, both are found when the macro is called: the transcriber is checked as it's used. The matcher is checked when the macro is defined, as the follow-set rules were.

## Nesting

A repetition can hold another. `records!` takes struct definitions, each a name and a list of fields:

```console runnable
$ cat src/main.rs
macro_rules! records {
    ($($name:ident { $($field:ident: $ty:ty),* $(,)? })*) => {
        $(
            #[derive(Debug, Default)]
            struct $name {
                $($field: $ty),*
            }

            impl $name {
                fn fields() -> &'static [&'static str] {
                    &[$(stringify!($field)),*]
                }
            }
        )*

        const ALL_FIELDS: &[&str] = &[$($(concat!(stringify!($name), ".", stringify!($field)),)*)*];
    };
}

records! {
    Point { x: i32, y: i32 }
    Size { width: u32, height: u32, unit: String }
}

fn main() {
    println!("{:?}", Point::fields());
    println!("{:?}", Size::fields());
    println!("{:?}", Point::default());
    let p = Point { x: 3, y: -1 };
    let s = Size {
        width: 3,
        height: 4,
        unit: "cm".into(),
    };
    println!("{} {} {}", p.x + p.y, s.width * s.height, s.unit);
    println!("{ALL_FIELDS:?}");
}
$ cargo run -q
["x", "y"]
["width", "height", "unit"]
Point { x: 0, y: 0 }
2 12 cm
["Point.x", "Point.y", "Size.width", "Size.height", "Size.unit"]
```

- The matcher, `$($name:ident { $($field:ident: $ty:ty),* $(,)? })*`: an outer repetition over structs, with no separator, and an inner one over the fields of each, separated by commas. `$name` repeats once per struct; `$field` and `$ty` once per field, per struct.
- The transcriber's outer `$( … )*` writes a struct and an `impl` for each `$name`. Inside, `$($field: $ty),*` writes that struct's fields, and `&[$(stringify!($field)),*]` their names.
- `["x", "y"]` and `["width", "height", "unit"]`: each struct's `fields()`.
- `Point { x: 0, y: 0 }`: the derived `Default` and `Debug`. `2 12 cm`: the fields are ordinary fields, `p.x + p.y` and `s.width * s.height`.
- `ALL_FIELDS`: two repetitions nested, `$($( … ,)*)*`, with `$name` used inside the inner one. The inner repetition runs as many times as `$field` does, and `$name`, from the outer one, is the same each time, so each field is named with its struct: `"Point.x"`. Each item ends in `,`, inside the repetition, rather than with a separator: a struct with no fields would add nothing, where a separator between the outer items would leave a stray `,`.
- `concat!` joined the three literals, at compile time.

```console runnable
$ cargo expand -q | sed -n '/^const ALL_FIELDS/,/;$/p'
const ALL_FIELDS: &[&str] = &[
    "Point.x",
    "Point.y",
    "Size.width",
    "Size.height",
    "Size.unit",
];
```

- `ALL_FIELDS`, after expansion: five string literals. Nothing is left to do at run time.

## `?`, an optional piece

```console runnable
$ cat src/main.rs
macro_rules! var {
    ($name:ident $(: $t:ty)? = $e:expr) => {
        let $name $(: $t)? = $e;
    };
}

fn main() {
    var!(a = 5);
    var!(b: u8 = 5);
    var!(c: f64 = 5.0);
    println!("{a} {b} {c}");
}
$ cargo run -q
5 5 5
```

- `($name:ident $(: $t:ty)? = $e:expr)`: a name, an optional `: type`, then `=` and an expression. The call reads like the `let` it writes.
- `$(: $t)?` in the transcriber writes `: u8` when the call had a type, and nothing when it didn't.
- `5 5 5`: `a`, `b` and `c`. The integer `a` is an `i32`, the default; `b` is a `u8`, and `c` an `f64`, which `{}` prints as `5`.

```console runnable
$ cargo expand -q main

fn main() {
    let a = 5;
    let b: u8 = 5;
    let c: f64 = 5.0;
    {
        ::std::io::_print(format_args!("{0} {1} {2}\n", a, b, c));
    };
}
```

- `let a = 5;`, `let b: u8 = 5;` and `let c: f64 = 5.0;`: the type where there was one.

`?` takes no separator: "Since ? represents at most one occurrence, it cannot be used with a separator." With one:

```console runnable
$ cat src/main.rs
macro_rules! maybe {
    ($($x:expr),?) => {};
}

fn main() {}
$ cargo build
   Compiling repeats v0.1.0 (/home/learner/lab/repeats)
error: the `?` macro repetition operator does not take a separator
 --> src/main.rs:2:16
  |
2 |     ($($x:expr),?) => {};
  |                ^

warning: unused macro definition: `maybe`
 --> src/main.rs:1:14
  |
1 | macro_rules! maybe {
  |              ^^^^^
  |
  = note: `#[warn(unused_macros)]` (part of `#[warn(unused)]`) on by default

warning: `repeats` (bin "repeats") generated 1 warning
error: could not compile `repeats` (bin "repeats") due to 1 previous error; 1 warning emitted
```

- "the `?` macro repetition operator does not take a separator", at the `,`. The warning, "unused macro definition", is because nothing calls `maybe!`.

## Counting

A macro sometimes needs the number of items: the length of an array type, `[&str; 3]`, has to be written as a constant. There's no operator for it on stable Rust. The Little Book: "Counting things in a macro is a surprisingly tricky task."

By recursion: the count of nothing is `0`, and the count of a list is `1` plus the count of the rest:

```console runnable
$ cat src/main.rs
macro_rules! count {
    () => { 0usize };
    ($head:tt $($tail:tt)*) => { 1usize + count!($($tail)*) };
}

macro_rules! names {
    ($($n:ident),* $(,)?) => {
        const NAMES: [&str; count!($($n)*)] = [$(stringify!($n)),*];
    };
}

names!(alpha, beta, gamma);

fn main() {
    println!("{}", count!());
    println!("{}", count!(a b c d));
    println!("{}", count!(x(1, 2, 3)[y]));
    println!("{} {:?}", NAMES.len(), NAMES);
}
$ cargo run -q
0
4
3
3 ["alpha", "beta", "gamma"]
```

- `count!` has two rules. `()` matches empty input and gives `0usize`. `($head:tt $($tail:tt)*)` takes the first token tree as `$head`, the rest as `$tail`, and gives `1usize + count!($($tail)*)`: the macro calls itself, with one tree fewer, until none is left.
- `$head` isn't used in the transcriber. That's allowed: "Metavariables can be transcribed more than once or not at all." It's there to take one tree off.
- `0` and `4`: `count!()` and `count!(a b c d)`.
- `3`: `count!(x(1, 2, 3)[y])`. rustfmt joined the three, which were written with spaces, `x (1, 2, 3) [y]`, as if they were a call and an index; they're still three token trees, `x`, `(1, 2, 3)` and `[y]`. `count!` counts trees, not tokens and not expressions.
- `names!` passes its identifiers to `count!` as trees, `count!($($n)*)`, for the array's length: `NAMES` is a `[&str; 3]`. `3 ["alpha", "beta", "gamma"]`.
- `usize`: The Little Book uses typed literals because of how inference used to cope with many untyped ones; and a `usize` is what an array length needs.

```console runnable
$ cargo expand -q | grep -n -E "NAMES|usize"
6:const NAMES: [&str; 1usize + (1usize + (1usize + 0usize))] = ["alpha", "beta", "gamma"];
9:        ::std::io::_print(format_args!("{0}\n", 0usize));
13:            format_args!("{0}\n", 1usize + (1usize + (1usize + (1usize + 0usize)))),
17:        ::std::io::_print(format_args!("{0}\n", 1usize + (1usize + (1usize + 0usize))));
20:        ::std::io::_print(format_args!("{0} {1:?}\n", NAMES.len(), NAMES));
```

- `1usize + (1usize + (1usize + 0usize))`: one level of parentheses per item, an expression the compiler has to parse, as deep as the list is long.
- Each `count!` call inside is a macro call, expanded in turn: a list of a thousand items is a thousand nested calls. The Little Book: "This works, but will trivially exceed the recursion limit." macro-patterns covers the limit.

By the length of a slice: write one `()` per item into an array, and ask its length:

```console runnable
$ cat src/main.rs
macro_rules! unit {
    ($t:tt) => {
        ()
    };
}

macro_rules! count {
    ($($t:tt)*) => {
        <[()]>::len(&[$(unit!($t)),*])
    };
}

const N: usize = count!(a b c d e);

fn main() {
    let words = [""; N];
    println!("{N} {}", words.len());
    println!("{}", count!());
}
$ cargo run -q
5 5
0
```

- `unit!($t)` ignores its input and gives `()`. `<[()]>::len(&[(), (), (), (), ()])` is the length of a slice of five units.
- `<[()]>::len` is the slice method `len`, called by its path; the reference to the array, `&[(), …]`, is turned into a slice. It's a `const fn`, so `count!` works for a constant, `const N: usize`, and `[""; N]` is an array of five.
- `5 5`: `N`, and `words.len()`. `0`: `count!()`, an empty slice.
- No recursion: one macro call per item, not nested. "This has been tested to work up to 10,000 tokens, and can probably go much higher." And `()` takes no space, so the array costs nothing.

### `${count(…)}` and `${index()}`, on nightly

A transcriber can ask for the count directly with a metavariable expression. The Little Book: "Metavariable expressions provide transcribers with information about metavariables that are otherwise not easily obtainable." They aren't stable:

```console runnable
$ cat src/main.rs
macro_rules! numbered {
    ($($x:ident),*) => {
        let total = ${count($x)};
        $(println!("{} of {}: {}", ${index()} + 1, total, stringify!($x));)*
    };
}

fn main() {
    numbered!(red, green, blue);
}
$ cargo build
   Compiling repeats v0.1.0 (/home/learner/lab/repeats)
error[E0658]: meta-variable expressions are unstable
 --> src/main.rs:3:22
  |
3 |         let total = ${count($x)};
  |                      ^^^^^^^^^^^
  |
  = note: see issue #83527 <https://github.com/rust-lang/rust/issues/83527> for more information

error[E0658]: meta-variable expressions are unstable
 --> src/main.rs:4:37
  |
4 |         $(println!("{} of {}: {}", ${index()} + 1, total, stringify!($x));)*
  |                                     ^^^^^^^^^
  |
  = note: see issue #83527 <https://github.com/rust-lang/rust/issues/83527> for more information

For more information about this error, try `rustc --explain E0658`.
error: could not compile `repeats` (bin "repeats") due to 2 previous errors
```

- [E0658](https://doc.rust-lang.org/error_codes/E0658.html), "meta-variable expressions are unstable", for `${count($x)}` and for `${index()}`. Issue #83527 tracks them.
- `${count($x)}` is outside the repetition: inside it, `$x` is one item, and there's nothing to count.

With the feature turned on, on the nightly toolchain:

```console runnable
$ head -3 src/main.rs
#![feature(macro_metavar_expr)]

macro_rules! numbered {
$ cargo +nightly run -q
1 of 3: red
2 of 3: green
3 of 3: blue
```

- `#![feature(macro_metavar_expr)]`, at the top of `main.rs`, turns the unstable feature on. Only a nightly compiler accepts a `#![feature]`; `cargo +nightly` picks it for this one command.
- `1 of 3: red` to `3 of 3: blue`: `${index()}` is the item's position, from `0`, and `${count($x)}` the number of `$x`s, `3`.
- The others: "${len()}: The number of times the inner-most repetition will repeat for", "${ignore(ident)}: Binds $ident for repetition, while expanding to nothing", and "$$: Expands to a single $". On stable, count with a slice, as above.

## Check yourself

```quiz
id: operators
question: "Which matcher takes `f!()`, `f!(1)` and `f!(1, 2,)`, and nothing that isn't expressions separated by commas?"
options:
  - text: "`($($x:expr),* $(,)?)`"
    correct: true
  - text: "`($($x:expr),+ $(,)?)`"
    why: "`+` needs at least one: `sum!()` failed with \"unexpected end of macro invocation\"."
  - text: "`($($x:expr),*)`"
    why: "No trailing comma: `my_vec![4, 5, 6,]` failed until `$(,)?` was added."
explain: "`*` is any number, none included; `$(,)?` an optional comma at the end."
```

```quiz
id: plus-separator
question: "Why is `sum!`'s transcriber `0 $(+ $x)+` and not `$($x)++`?"
options:
  - text: "`+` is a repetition operator, so it can't be a separator; each item writes its own `+`, after a `0`"
    correct: true
  - text: "Separators aren't allowed in a transcriber"
    why: "They are: `reset!` wrote `$($var = 0);+`, with `;` between the items."
  - text: "`$x` must come after a token"
    why: "`$(v.push($x);)*` starts with a token, but `[$(($a, $b)),*]` shows a repetition can start anywhere."
explain: "\"The separator token can be any token other than a delimiter or one of the repetition operators\"."
```

```quiz
id: transcriber-separator
question: "The matcher is `($($var:ident),+)` and the transcriber `$($var = 0);+`. What does `reset!(a, b, c)` become?"
options:
  - text: "`a = 0; b = 0; c = 0`"
    correct: true
  - text: "`a = 0, b = 0, c = 0`"
    why: "The transcriber's separator is its own: `;`, not the matcher's `,`."
  - text: "An error: the separators must match"
    why: "The Reference calls this one \"correct\": it \"replaces a comma-separated list of identifiers with a semicolon-separated list\"."
explain: "The `;` after the call, `reset!(a, b, c);`, ends the last assignment."
```

```quiz
id: repeat-counts
question: "`pairs!(1, 2, 3; \"one\", \"two\")` uses `$(($a, $b)),*`. What happens?"
options:
  - text: "An error: \"meta-variable `a` repeats 3 times, but `b` repeats 2 times\""
    correct: true
  - text: "Two pairs; the `3` is dropped"
    why: "Metavariables in one repetition \"must be bound to the same number of fragments\"; nothing is dropped."
  - text: "Three pairs, the last with an empty string"
    why: "There's no default for a missing item. The call doesn't compile."
explain: "The error is the call's: with three names, the same macro worked."
```

```quiz
id: still-repeating
question: "`($($x:expr),*) => { $x }`. What does `first!(1, 2, 3)` give?"
options:
  - text: "An error: \"variable `x` is still repeating at this depth\""
    correct: true
  - text: "`1`, the first item"
    why: "Nothing picks the first. `$x` is a list, and it's used outside a repetition."
  - text: "`3`, the last item"
    why: "Nothing picks the last either. A repeating metavariable must be used inside as many repetitions as it was matched in."
explain: "A recursive rule, `($first:expr $(, $rest:expr)*)`, names the first item on its own."
```

```quiz
id: nested-outer
question: "In `records!`, `$name` is matched in the outer repetition and used inside the inner one, `$($(concat!(stringify!($name), …),)*)*`. Why does that work?"
options:
  - text: "`$field` drives the inner repetition, and `$name`, from the outer one, stays the same for each of its fields"
    correct: true
  - text: "Every metavariable can be used at any depth"
    why: "Not deeper with nothing to drive it: `$(\"hello\"),*` failed, with no metavariable to say how many times."
  - text: "`stringify!` turns `$name` into a literal, which can be repeated"
    why: "The repetition is decided before `stringify!` runs: it's `$field`, repeating, that decides it."
explain: "The output named each field with its own struct: `\"Point.x\"`, then `\"Size.width\"`."
```

```quiz
id: count-trees
question: "`count!` is `() => {0usize}; ($head:tt $($tail:tt)*) => {1usize + count!($($tail)*)}`. What is `count!(x (1, 2, 3) [y])`?"
options:
  - text: "3: `x`, `(1, 2, 3)` and `[y]` are three token trees"
    correct: true
  - text: "7, one per token outside the groups and one per item inside"
    why: "A group is one tree, whatever is inside. The program printed `3`."
  - text: "1: it's one expression, a call and an index"
    why: "That's how rustfmt read it. `$($tail:tt)*` takes trees, not expressions."
explain: "Each call takes one tree off with `$head`, until `()` gives `0usize`."
```

```quiz
id: count-stable
question: "On stable Rust, how do you get a repetition's length as a constant, for an array type?"
options:
  - text: "A counting macro: recursion, or `<[()]>::len(&[$(unit!($t)),*])`"
    correct: true
  - text: "`${count($x)}`"
    why: "It's unstable: E0658, \"meta-variable expressions are unstable\" on 1.99.0; it worked with `#![feature(macro_metavar_expr)]` on nightly."
  - text: "`$x.len()`"
    why: "`$x` is the list's items, not a value with a length, and outside a repetition it's \"still repeating\"."
explain: "`<[()]>::len` is a `const fn`, so the count works for `const N: usize`."
```

```command
id: run-nightly
question: Run the crate in the current folder, quietly, with the nightly toolchain instead of the default.
accept: [cargo +nightly run -q]
pattern: '^cargo \+nightly run( -q| --quiet)?$'
placeholder: cargo …
```

## Practice

```task
id: map-literal
title: A map literal
goal: |
  `~/lab/map-literal` is a library with `btree!`, which builds a `BTreeMap` from `key => value`. It takes exactly one entry: `btree! { "a" => 1 }`.

  Make it take any number of entries, with an optional comma after the last:

  - `btree! {}` is an empty map;
  - `btree! { "a" => 1 }` has one entry, and `btree! { "b" => 2, "a" => 1 + 1, "c" => 3, }` three, the last with a comma after it;
  - a key given twice keeps the last value, as `insert` does.

  The transcriber names the map type by its full path, `::std::collections::BTreeMap`, so callers don't need to import it. Keep that.
hints:
  - "Wrap the entry in a repetition, `$($k:expr => $v:expr),*`, and the `insert` too, `$(m.insert($k, $v);)*`."
  - "`$(,)?` after the repetition takes the optional comma at the end."
  - "With no entries, `m` is never changed after `let mut m`, and rustc warns that it doesn't need to be mutable. `#[allow(unused_mut)]` on the `let` says that's expected."
folder: /home/learner/lab/map-literal
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/map-literal/Cargo.toml ]; then
    pkg /home/learner/lab/map-literal
    cat > /home/learner/lab/map-literal/src/lib.rs <<'RS'
  /// A `BTreeMap` with the given entries, each written `key => value`.
  #[macro_export]
  macro_rules! btree {
      ($k:expr => $v:expr) => {{
          let mut m = ::std::collections::BTreeMap::new();
          m.insert($k, $v);
          m
      }};
  }
  RS
  fi
checks:
  - name: btree! takes any number of entries, and a trailing comma
    run: |
      sy-test /home/learner/lab/map-literal <<'RS'
      use map_literal::btree;
      use std::collections::BTreeMap;

      #[test]
      fn empty() {
          let m: BTreeMap<&str, i32> = btree! {};
          assert!(m.is_empty());
      }

      #[test]
      fn entries() {
          let one = btree! { "a" => 1 };
          assert_eq!(one, BTreeMap::from([("a", 1)]));
          let three = btree! { "b" => 2, "a" => 1 + 1, "c" => 3, };
          assert_eq!(three, BTreeMap::from([("a", 2), ("b", 2), ("c", 3)]));
      }

      #[test]
      fn last_value_wins() {
          let m = btree! { 1 => "first", 2 => "two", 1 => "again" };
          assert_eq!(m.len(), 2);
          assert_eq!(m[&1], "again");
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/map-literal
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/map-literal
  cat > src/lib.rs <<'RS'
  /// A `BTreeMap` with the given entries, each written `key => value`, with an optional comma
  /// after the last.
  #[macro_export]
  macro_rules! btree {
      ($($k:expr => $v:expr),* $(,)?) => {{
          #[allow(unused_mut)]
          let mut m = ::std::collections::BTreeMap::new();
          $(m.insert($k, $v);)*
          m
      }};
  }
  RS
  cargo build
```

```task
id: max-of
title: One or more
goal: |
  `~/lab/max-of` has `max!(a, b)`, the larger of two values, each evaluated once. It takes exactly two.

  Make it take one or more:

  - `max!(3)` is 3, `max!(3, 9, 4)` is 9, and `max!(2.5, -1.0, 2.25)` is 2.5;
  - each argument is still evaluated exactly once: with a `next()` that counts its calls, `max!(next(), next(), next())` calls it three times;
  - `max!()` doesn't compile; no test checks that, but a matcher that needs one argument gives it for free.

  It works for any type that `>` compares, numbers or not.
hints:
  - "Name the first argument on its own, and repeat the rest: `($first:expr $(, $rest:expr)*)`. The first is always there, so `max!()` matches nothing."
  - "Keep the largest so far in a variable, `let mut max = $first;`, and for each of the rest, `$( … )*`, evaluate it into a variable and compare."
  - "Write `$rest` once in the repetition: `if $rest > max { max = $rest; }` evaluates it twice."
folder: /home/learner/lab/max-of
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/max-of/Cargo.toml ]; then
    pkg /home/learner/lab/max-of
    cat > /home/learner/lab/max-of/src/lib.rs <<'RS'
  /// The larger of `$a` and `$b`, each evaluated once.
  #[macro_export]
  macro_rules! max {
      ($a:expr, $b:expr) => {{
          let (a, b) = ($a, $b);
          if a > b { a } else { b }
      }};
  }
  RS
  fi
checks:
  - name: max! takes one or more values, and evaluates each once
    run: |
      sy-test /home/learner/lab/max-of <<'RS'
      use max_of::max;

      #[test]
      fn values() {
          assert_eq!(max!(3), 3);
          assert_eq!(max!(3, 9, 4), 9);
          assert_eq!(max!(9, 3), 9);
          assert_eq!(max!(2.5, -1.0, 2.25), 2.5);
          assert_eq!(max!("pear", "apple", "plum"), "plum");
      }

      #[test]
      fn evaluates_once() {
          let mut calls = 0;
          let mut next = || {
              calls += 1;
              calls * 10
          };
          assert_eq!(max!(next(), next(), next()), 30);
          assert_eq!(calls, 3);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/max-of
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/max-of
  cat > src/lib.rs <<'RS'
  /// The largest of one or more values, each evaluated once.
  #[macro_export]
  macro_rules! max {
      ($first:expr $(, $rest:expr)*) => {{
          let mut max = $first;
          $(
              let x = $rest;
              if x > max {
                  max = x;
              }
          )*
          max
      }};
  }
  RS
  cargo build
```

```task
id: enum-all
title: Every variant, counted
goal: |
  `~/lab/enum-all` has an enum, `Color`, written out by hand with two extras: `Color::ALL`, an array of every variant, of type `[Color; 3]`, and `name()`, which gives a variant's name as a `&'static str`. A second enum is wanted, `Direction`, with `North`, `East`, `South` and `West`, the same way.

  Write a macro, `named_enum!`, and define both enums with it:

  - `Color` has `Red`, `Green` and `Blue`, and `Direction` `North`, `East`, `South` and `West`, in that order, with the same derives as `Color` has now;
  - `Color::ALL` is a `[Color; 3]` and `Direction::ALL` a `[Direction; 4]`, each listing the variants in order;
  - `Direction::West.name()` is `"West"`;
  - `enum` is written once in `src/lib.rs`, in the macro.

  The macro needs no `#[macro_export]`; the enums are `pub`.
hints:
  - "The matcher: a name, then the variants in braces, `($name:ident { $($variant:ident),+ $(,)? })`. Calls go where items go. Write them with braces, `named_enum! { Color { Red, Green, Blue } }`: no `;` is needed, and rustfmt leaves the call as written, where with parentheses it would lay the input out as a struct literal, a field per line."
  - "`$name` can be used inside the repetition over `$variant`: `[$($name::$variant),+]` is the array, and `$($name::$variant => stringify!($variant)),+` the arms of `name()`'s `match`."
  - "The array's length must be a constant. Count the variants with a counting macro, recursive or with a slice's length, defined before `named_enum!` in the file."
folder: /home/learner/lab/enum-all
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/enum-all/Cargo.toml ]; then
    pkg /home/learner/lab/enum-all
    cat > /home/learner/lab/enum-all/src/lib.rs <<'RS'
  /// The colours.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub enum Color {
      Red,
      Green,
      Blue,
  }

  impl Color {
      /// Every variant, in order.
      pub const ALL: [Color; 3] = [Color::Red, Color::Green, Color::Blue];

      /// The variant's name.
      pub fn name(self) -> &'static str {
          match self {
              Color::Red => "Red",
              Color::Green => "Green",
              Color::Blue => "Blue",
          }
      }
  }
  RS
  fi
checks:
  - name: Color and Direction, with ALL and name()
    run: |
      sy-test /home/learner/lab/enum-all <<'RS'
      use enum_all::{Color, Direction};

      #[test]
      fn all() {
          let colors: [Color; 3] = Color::ALL;
          assert_eq!(colors, [Color::Red, Color::Green, Color::Blue]);
          let directions: [Direction; 4] = Direction::ALL;
          assert_eq!(
              directions,
              [Direction::North, Direction::East, Direction::South, Direction::West]
          );
      }

      #[test]
      fn names() {
          assert_eq!(Color::Green.name(), "Green");
          assert_eq!(Direction::West.name(), "West");
          let names: Vec<&str> = Direction::ALL.iter().map(|d| d.name()).collect();
          assert_eq!(names, ["North", "East", "South", "West"]);
          assert_eq!(format!("{:?}", Color::Blue), "Blue");
      }
      RS
    expect: ok
    timeout: 120
  - name: enum is written once, in the macro
    run: grep -c -E '^\s*(pub )?enum ' /home/learner/lab/enum-all/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/enum-all
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/enum-all
  cat > src/lib.rs <<'RS'
  /// `()`, whatever it's given: one for each token tree `count!` counts.
  macro_rules! unit {
      ($t:tt) => {
          ()
      };
  }

  /// The number of token trees it's given, as a `usize` constant.
  macro_rules! count {
      ($($t:tt)*) => {
          <[()]>::len(&[$(unit!($t)),*])
      };
  }

  /// Defines `$name`, an enum with the given variants, with `ALL`, every variant in order, and
  /// `name()`, the variant's name.
  macro_rules! named_enum {
      ($name:ident { $($variant:ident),+ $(,)? }) => {
          #[derive(Debug, Clone, Copy, PartialEq, Eq)]
          pub enum $name {
              $($variant),+
          }

          impl $name {
              /// Every variant, in order.
              pub const ALL: [$name; count!($($variant)+)] = [$($name::$variant),+];

              /// The variant's name.
              pub fn name(self) -> &'static str {
                  match self {
                      $($name::$variant => stringify!($variant)),+
                  }
              }
          }
      };
  }

  named_enum! { Color { Red, Green, Blue } }
  named_enum! { Direction { North, East, South, West } }
  RS
  cargo build
```
