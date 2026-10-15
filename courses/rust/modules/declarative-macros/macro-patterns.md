---
id: macro-patterns
title: "Macro patterns"
summary: "Some macros can't be written with one rule and a repetition: they need to call themselves. This lesson, in `~/lab/patterns`, shows the patterns those macros use: internal rules, which fold a helper macro into the macro that uses it; push-down accumulation, which builds the output a piece at a time and writes it out at the end; and a TT muncher, which reads its input a token at a time: an `rpn!` that evaluates Reverse Polish notation. `trace_macros!` shows each step. Then, in `~/lab/deep`, the limit on how deep those calls can go, whose crate it belongs to, and how to stay inside it."
minutes: 45
objectives:
  - "Fold a helper macro into the macro that uses it with internal rules, `@name`, and put them before the rules that match anything"
  - "Build output a piece at a time with push-down accumulation, when each step alone wouldn't be complete syntax"
  - "Write a TT muncher that reads its input a token tree at a time, and follow its steps with `trace_macros!`"
  - "Turn a muncher's dead ends into `compile_error!` messages, and know that a fragment's parser can't back out of a rule once it starts"
  - "Know that the recursion limit, 128 by default, is the calling crate's, and keep a macro's nesting under it"
sources:
  - title: "The Little Book of Rust Macros, Internal Rules"
    url: https://lukaswirth.dev/tlborm/decl-macros/patterns/internal-rules.html
  - title: "The Little Book of Rust Macros, Push-down Accumulation"
    url: https://lukaswirth.dev/tlborm/decl-macros/patterns/push-down-acc.html
  - title: "The Little Book of Rust Macros, Incremental TT Munchers"
    url: https://lukaswirth.dev/tlborm/decl-macros/patterns/tt-muncher.html
  - title: "The Little Book of Rust Macros, Debugging"
    url: https://lukaswirth.dev/tlborm/decl-macros/minutiae/debugging.html
  - title: "The Rust Reference, Limits, The recursion_limit attribute"
    url: https://doc.rust-lang.org/reference/attributes/limits.html#the-recursion_limit-attribute
  - title: "The Little Book of Rust Macros, Metavariables and Expansion Redux"
    url: https://lukaswirth.dev/tlborm/decl-macros/minutiae/metavar-and-expansion.html
resources:
  - title: "The Little Book of Rust Macros, Callbacks"
    url: https://lukaswirth.dev/tlborm/decl-macros/patterns/callbacks.html
    kind: guide
    note: "A macro's arguments aren't expanded before it matches them; passing the name of the next macro to call is how macros hand each other results."
  - title: "The Little Book of Rust Macros, Counting"
    url: https://lukaswirth.dev/tlborm/decl-macros/building-blocks/counting.html
    kind: guide
    note: "More ways to count token trees, some of them with nesting that grows with the logarithm of the count."
  - title: "std, Macro trace_macros"
    url: https://doc.rust-lang.org/std/macro.trace_macros.html
    kind: reference
    note: "The nightly-only macro this lesson uses to watch expansions."
---
## Internal rules

The repetition lesson counted token trees with two macros: `count!`, and a helper, `unit!`, that turns any tree into `()`. A new project, `~/lab/patterns`, starts from them:

```console runnable
$ cargo new patterns
    Creating binary (application) `patterns` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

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

fn main() {
    println!("{}", count!(a b c d e));
}
$ cargo run -q
5
```

- `5`: one `()` per tree, `a` to `e`, and the length of the slice.
- `unit!` is only there for `count!`, and it's still a macro of its own, in scope for the rest of the crate, and it would have to be exported along with `count!` for other crates.

The Little Book: "Internal rules can be used to unify multiple macro_rules! macros into one, or to make it easier to read and write TT Munchers by explicitly naming what rule you wish to call in a macro." An internal rule is a rule whose matcher starts with a marker, a token the macro's real input won't start with, and the macro calls itself with that marker:

```console runnable
$ cat src/main.rs
macro_rules! count {
    (@unit $t:tt) => {
        ()
    };
    ($($t:tt)*) => {
        <[()]>::len(&[$(count!(@unit $t)),*])
    };
}

fn main() {
    println!("{}", count!(a b c d e));
    println!("{}", count!());
}
$ cargo run -q
5
0
```

- `(@unit $t:tt)`: `unit!`'s rule, with `@unit` in front. It matches only input that starts with `@unit`.
- `count!(@unit $t)`, in the second rule: where it called `unit!($t)`, `count!` now calls itself, with the marker.
- `5` and `0`, as before; `count!()` is an empty slice.

```console runnable
$ cargo expand -q main

fn main() {
    {
        ::std::io::_print(format_args!("{0}\n", <[()]>::len(&[(), (), (), (), ()])));
    };
    {
        ::std::io::_print(format_args!("{0}\n", <[()]>::len(&[])));
    };
}
```

- `<[()]>::len(&[(), (), (), (), ()])`: every `count!(@unit …)` became `()`, and no `count!` is left. `&[]` for the empty call.

Why `@`: "as of Rust 1.2, the @ token is not used in prefix position; as such, it cannot conflict with anything". Elsewhere in Rust, `@` sits between a name and a pattern, as in `n @ 1..=9`: "Its only current purpose is for binding names to patterns." Nothing requires it: "Other symbols or unique prefixes may be used as desired, but use of @ has started to become widespread, so using it may aid readers in understanding your macro."

An internal rule is still a rule, and anyone can call it:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{:?}", count!(@unit x));
    println!("{:?}", count!(x @unit));
}
$ cargo run -q
()
3
```

- `()`: `count!(@unit x)`, written in `main`, matched the internal rule. Nothing makes a rule private. The marker only makes a clash unlikely, so the input a macro documents shouldn't start with one.
- `3`: `count!(x @unit)` counts three trees, `x`, `@` and `unit`. `@unit` is two tokens, and it picks the internal rule only at the start of the input.

Rules are tried in order. With the rule that takes anything first:

```console runnable
$ cat src/main.rs
macro_rules! count {
    ($($t:tt)*) => {
        <[()]>::len(&[$(count!(@unit $t)),*])
    };
    (@unit $t:tt) => {
        ()
    };
}

fn main() {
    println!("{}", count!(a b c));
}
$ cargo build
   Compiling patterns v0.1.0 (/home/learner/lab/patterns)
error: recursion limit reached while expanding `count!`
  --> src/main.rs:3:25
   |
 3 |         <[()]>::len(&[$(count!(@unit $t)),*])
   |                         ^^^^^^^^^^^^^^^^
...
11 |     println!("{}", count!(a b c));
   |                    ------------- in this macro invocation
   |
   = help: consider increasing the recursion limit by adding a `#![recursion_limit = "256"]` attribute to your crate (`patterns`)
   = note: this error originates in the macro `count` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `patterns` (bin "patterns") due to 1 previous error
```

- "recursion limit reached while expanding `count!`", at the `count!(@unit $t)` in the first rule.
- The first rule, `($($t:tt)*)`, matches every input, `@unit a` too. So `count!(@unit a)` counts `@`, `unit` and `a`, with three more calls of `count!(@unit …)`, which do the same: the expansion never ends, and the compiler stops it at the limit.
- The help offers a limit of 256. No limit is enough for an expansion that never ends: the fix is the order. The Little Book: "internal rules will often come before any “bare” rules, to avoid issues with macro_rules! incorrectly attempting to parse an internal invocation as something it cannot possibly be, such as an expression."

There's a price, though a small one: "One downside of internal rules is that they can hurt compile times. Only one macro rule can match any (valid) macro invocation, but the compiler must try to match all rules in order." Every call of the public form fails to match each internal rule first.

## Push-down accumulation

An array of three `String`s, written the short way:

```console runnable
$ cat src/main.rs
fn main() {
    let names = [String::from("hi"); 3];
    println!("{names:?}");
}
$ cargo build
   Compiling patterns v0.1.0 (/home/learner/lab/patterns)
error[E0277]: the trait bound `String: Copy` is not satisfied
 --> src/main.rs:2:18
  |
2 |     let names = [String::from("hi"); 3];
  |                  ^^^^^^^^^^^^^^^^^^ the trait `Copy` is not implemented for `String`
  |
  = note: the `Copy` trait is required because this value will be copied for each element of the array
  = help: consider using `core::array::from_fn` to initialize the array
  = help: see https://doc.rust-lang.org/stable/std/array/fn.from_fn.html for more information

For more information about this error, try `rustc --explain E0277`.
error: could not compile `patterns` (bin "patterns") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html), "the trait bound `String: Copy` is not satisfied": `[x; 3]` copies one value into each element, and a `String` can't be copied, only cloned.
- The help is the right tool here: `std::array::from_fn(|_| String::from("hi"))` calls a closure per element. A macro can do it another way, by writing the elements out, and the way it has to do it is a pattern of its own.

A first try: each step writes one `e.clone()`, a comma, and a call for the rest:

```console runnable
$ cat src/main.rs
macro_rules! array_of {
    (@ 3, $e:ident) => { $e.clone(), array_of!(@ 2, $e) };
    (@ 2, $e:ident) => { $e.clone(), array_of!(@ 1, $e) };
    (@ 1, $e:ident) => { $e.clone() };
    ($e:expr; $n:tt) => {{
        let e = $e;
        [array_of!(@ $n, e)]
    }};
}

fn main() {
    let names: [String; 3] = array_of![String::from("hi"); 3];
    println!("{names:?}");
}
$ cargo build
   Compiling patterns v0.1.0 (/home/learner/lab/patterns)
error: macro expansion ignores `,` and any tokens following
 --> src/main.rs:2:36
  |
2 |     (@ 3, $e:ident) => { $e.clone(), array_of!(@ 2, $e) };
  |                                    ^
...
7 |         [array_of!(@ $n, e)]
  |          ------------------ caused by the macro expansion here
  |
  = note: the usage of `array_of!` is likely invalid in expression context
help: you might be missing a semicolon here
  |
7 |         [array_of!(@ $n, e);]
  |                            +

error[E0308]: mismatched types
  --> src/main.rs:7:9
   |
 7 |         [array_of!(@ $n, e)]
   |         ^^^^^^^^^^^^^^^^^^^^ expected an array with a size of 3, found one with a size of 1
...
12 |     let names: [String; 3] = array_of![String::from("hi"); 3];
   |                              -------------------------------- in this macro invocation
   |
   = note: expected array `[String; 3]`
              found array `[String; 1]`
   = note: this error originates in the macro `array_of` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0308`.
error: could not compile `patterns` (bin "patterns") due to 2 previous errors
```

- "macro expansion ignores `,` and any tokens following", at the comma after `$e.clone()`. The call `array_of!(@ 3, e)` is inside an array, where an expression goes, so its expansion has to be one expression. `e.clone(), array_of!(@ 2, e)` is an expression followed by more tokens, and those were dropped.
- [E0308](https://doc.rust-lang.org/error_codes/E0308.html): what's left is `[e.clone()]`, "expected an array with a size of 3, found one with a size of 1".
- The Little Book: "All syntax extensions in Rust must result in a complete, supported syntax element (such as an expression, item, etc.). This means that it is impossible to have a syntax extension expand to a partial construct."

So the pieces can't be written out as they're made. They're carried along instead, as tokens in the next call, and written out at the end, when they're complete:

```console runnable
$ cat src/main.rs
macro_rules! array_of {
    (@ 0, $e:ident -> [$($body:tt)*]) => {
        [$($body)*]
    };
    (@ 1, $e:ident -> [$($body:tt)*]) => {
        array_of!(@ 0, $e -> [$($body)* $e.clone(),])
    };
    (@ 2, $e:ident -> [$($body:tt)*]) => {
        array_of!(@ 1, $e -> [$($body)* $e.clone(),])
    };
    (@ 3, $e:ident -> [$($body:tt)*]) => {
        array_of!(@ 2, $e -> [$($body)* $e.clone(),])
    };
    ($e:expr; $n:tt) => {{
        let e = $e;
        array_of!(@ $n, e -> [])
    }};
}

fn main() {
    let names: [String; 3] = array_of![String::from("hi"); 3];
    println!("{names:?}");
    let lists: [Vec<u8>; 2] = array_of![vec![1, 2]; 2];
    println!("{lists:?}");
}
$ cargo run -q
["hi", "hi", "hi"]
[[1, 2], [1, 2]]
```

- `-> [$($body:tt)*]`: the output so far. `$($body:tt)*` takes any tokens without parsing them, so `e.clone(), e.clone(),`, which isn't a complete anything, can be passed along. "The only critical part of the above formulation is the use of $($body:tt)* to preserve the output without triggering parsing. The use of ($input) -> ($output) is simply a convention adopted to help clarify the behavior of such macros."
- `(@ 3, …)`: adds `$e.clone(),` to the output and calls the rule for 2, which does the same and calls the rule for 1, then 0. Each call is complete: a macro call.
- `(@ 0, …)`: no more to add, and the output becomes an array, `[$($body)*]`, with a trailing comma, which arrays allow.
- `$n:tt`: the `3` in the call, passed on as a token, so `(@ 3, …)`'s literal `3` matches it. That works for `tt`: "The ident, lifetime, and tt fragment types are an exception, and can be matched by literal tokens."
- `["hi", "hi", "hi"]`, and `[[1, 2], [1, 2]]`: any type with `clone`.

```console runnable
$ cargo expand -q main | head -n 6

fn main() {
    let names: [String; 3] = {
        let e = String::from("hi");
        [e.clone(), e.clone(), e.clone()]
    };
```

- `let e = String::from("hi");`, then `[e.clone(), e.clone(), e.clone()]`: the expression is evaluated once and cloned three times.
- `e` was passed down as `$e:ident`, and an identifier keeps its syntax context, the macro's, so the `e` in the output is the `let e` of the first rule.

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let names: [String; 4] = array_of![String::from("hi"); 4];
    println!("{names:?}");
}
$ cargo build
   Compiling patterns v0.1.0 (/home/learner/lab/patterns)
error: no rules expected `4`
  --> src/main.rs:21:60
   |
 1 | macro_rules! array_of {
   | --------------------- when calling this macro
...
21 |     let names: [String; 4] = array_of![String::from("hi"); 4];
   |                                                            ^ no rules expected this token in macro call
   |
note: while trying to match `0`
  --> src/main.rs:2:8
   |
 2 |     (@ 0, $e:ident -> [$($body:tt)*]) => {
   |        ^

error: could not compile `patterns` (bin "patterns") due to 1 previous error
```

- "no rules expected `4`", "while trying to match `0`": there's a rule per number, and none for 4. A number in a macro's input is a token, not a value: a macro can't subtract one from it. The rules are the arithmetic.

Like internal rules, this has a cost: "Push-down accumulation is inherently quadratic." Each step matches all of the output so far, one more piece each time. "Finally, make sure you put the accumulator at the end of rules, rather than the beginning. That way, if a rule fails, the compiler won't have had to match the (potentially long) accumulator before hitting the part of the rule that fails to match."

## TT munchers

"A TT muncher is a recursive macro_rules! macro that works by incrementally processing its input one step at a time. At each step, it matches and removes (munches) some sequence of tokens from the start of its input, generates some intermediate output, then recurses on the input tail."

`rpn!` evaluates Reverse Polish notation, where the numbers come first and the operator after them: `2 3 +` is `2 + 3`, and `2 3 + 4 *` is `(2 + 3) * 4`. It reads the input a token at a time, with a stack: a number goes on top of the stack; an operator takes the top two numbers off and puts the result on. The stack is an accumulator, pushed down from call to call:

```console runnable
$ cat src/main.rs
macro_rules! rpn {
    // an operator: take two numbers off the stack, put the result on
    (@ [+ $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*) => {
        rpn!(@ [$($rest)*] ($a + $b) $(, $stack)*)
    };
    (@ [- $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*) => {
        rpn!(@ [$($rest)*] ($a - $b) $(, $stack)*)
    };
    (@ [* $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*) => {
        rpn!(@ [$($rest)*] ($a * $b) $(, $stack)*)
    };
    (@ [/ $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*) => {
        rpn!(@ [$($rest)*] ($a / $b) $(, $stack)*)
    };
    // a number: put it on the stack
    (@ [$n:literal $($rest:tt)*] $($stack:expr),*) => {
        rpn!(@ [$($rest)*] $n $(, $stack)*)
    };
    // no input left, and one number on the stack: the result
    (@ [] $result:expr) => {
        $result
    };
    ($($input:tt)*) => {
        rpn!(@ [$($input)*])
    };
}

fn main() {
    println!("{}", rpn!(2 3 + 4 *));
    println!("{}", rpn!(10 2 3 * -));
    println!("{}", rpn!(1.5 2.0 /));
}
$ cargo run -q
20
4
0.75
```

- The last rule takes the call, `rpn!(2 3 + 4 *)`, and calls `rpn!(@ [2 3 + 4 *])`: the input in brackets, and after it the stack, empty.
- The input has to be in brackets: `$($rest:tt)*` takes every token there is, so nothing could come after it to match the stack. The brackets end it, and keep the accumulator at the end of the rules, as advised.
- `(@ [+ $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*)`: the input starts with `+`, and the stack has at least two numbers. The top of the stack is the first, `$b`, the right operand, since it went on last. The next call has the rest of the input, and `($a + $b)` on top of the rest of the stack.
- `(@ [$n:literal $($rest:tt)*] $($stack:expr),*)`: the input starts with a number, which goes on top of the stack: `$n $(, $stack)*`.
- `(@ [] $result:expr)`: no input left, and exactly one number: the result.
- `20`, `(2 + 3) * 4`; `4`, `10 - 2 * 3`; and `0.75`: any literal goes on the stack, and `1.5 2.0 /` divides floats.

```console runnable
$ cargo expand -q main

fn main() {
    {
        ::std::io::_print(format_args!("{0}\n", ((2 + 3) * 4)));
    };
    {
        ::std::io::_print(format_args!("{0}\n", (10 - (2 * 3))));
    };
    {
        ::std::io::_print(format_args!("{0}\n", (1.5 / 2.0)));
    };
}
```

- `((2 + 3) * 4)` and `(10 - (2 * 3))`: the parentheses each operator rule writes.

### Watching it with `trace_macros!`

`trace_macros!(true)` makes the compiler print every expansion of a `macro_rules!` macro, until `trace_macros!(false)`. It's nightly-only, behind `#![feature(trace_macros)]`:

```console runnable
$ sed -n '1p;/^fn main/,$p' src/main.rs
#![feature(trace_macros)]
fn main() {
    trace_macros!(true);
    let x = rpn!(2 3 + 4 *);
    trace_macros!(false);
    println!("{x}");
}
$ cargo +nightly run -q
note: trace_macro
  --> src/main.rs:32:13
   |
32 |     let x = rpn!(2 3 + 4 *);
   |             ^^^^^^^^^^^^^^^
   |
   = note: expanding `rpn! { 2 3 + 4 * }`
   = note: to `rpn! (@ [2 3 + 4 *])`
   = note: expanding `rpn! { @ [2 3 + 4 *] }`
   = note: to `rpn! (@ [3 + 4 *] 2)`
   = note: expanding `rpn! { @ [3 + 4 *] 2 }`
   = note: to `rpn! (@ [+ 4 *] 3, 2)`
   = note: expanding `rpn! { @ [+ 4 *] 3, 2 }`
   = note: to `rpn! (@ [4 *] (2 + 3))`
   = note: expanding `rpn! { @ [4 *] (2 + 3) }`
   = note: to `rpn! (@ [*] 4, (2 + 3))`
   = note: expanding `rpn! { @ [*] 4, (2 + 3) }`
   = note: to `rpn! (@ [] ((2 + 3) * 4))`
   = note: expanding `rpn! { @ [] ((2 + 3) * 4) }`
   = note: to `((2 + 3) * 4)`

20
```

- `#![feature(trace_macros)]`, the first line of the file; the build is `cargo +nightly`, which accepts it.
- `note: trace_macro`, at the call, then a pair of notes per expansion: "expanding" with the input, and "to" with what it became. Notes, not errors: the program built and printed `20`.
- `@ [3 + 4 *] 2`, then `@ [+ 4 *] 3, 2`: each step takes one token off the front of the input, and the stack grows behind the brackets, top first.
- `@ [4 *] (2 + 3)`: the `+` took `3` and `2` off and put `(2 + 3)` on.
- Seven expansions for five tokens: the entry, one per token, and the end.

The Little Book: "This is particularly invaluable when debugging deeply recursive macro_rules! macros. You can also enable this from the command-line by adding -Z trace-macros to the compiler command line."

### Dead ends

`1 +` has an operator with one number:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{}", rpn!(1 +));
}
$ cargo build
   Compiling patterns v0.1.0 (/home/learner/lab/patterns)
error: recursion limit reached while expanding `rpn!`
  --> src/main.rs:24:9
   |
24 |         rpn!(@ [$($input)*])
   |         ^^^^^^^^^^^^^^^^^^^^
...
29 |     println!("{}", rpn!(1 +));
   |                    --------- in this macro invocation
   |
   = help: consider increasing the recursion limit by adding a `#![recursion_limit = "256"]` attribute to your crate (`patterns`)
   = note: this error originates in the macro `rpn` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `patterns` (bin "patterns") due to 1 previous error
```

- "recursion limit reached while expanding `rpn!`", at the last rule's call.
- After `1`, the input is `@ [+] 1`. The `+` rule needs two numbers, the number rule a number, the end rule an empty input, and the only rule left is the last, which takes anything: it wraps the whole thing again, `rpn!(@ [@ [+] 1])`, which only the last rule matches too, and so on, forever. The same mistake as the catch-all before `@unit`, made by input instead.

The fix is a rule for every input that starts with `@` and matched nothing else, before the last one, and an error message for it, with `compile_error!`:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{}", rpn!(1 +));
    println!("{}", rpn!(1 2));
    println!("{}", rpn!(5 -));
}
$ cargo build
   Compiling patterns v0.1.0 (/home/learner/lab/patterns)
error: rpn!: cannot go on from [+] 1
  --> src/main.rs:25:9
   |
25 |         compile_error!(concat!("rpn!: cannot go on from ", stringify!($($rest)*)))
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
...
33 |     println!("{}", rpn!(1 +));
   |                    --------- in this macro invocation
   |
   = note: this error originates in the macro `rpn` (in Nightly builds, run with -Z macro-backtrace for more info)

error: rpn!: cannot go on from [] 2, 1
  --> src/main.rs:25:9
   |
25 |         compile_error!(concat!("rpn!: cannot go on from ", stringify!($($rest)*)))
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
...
34 |     println!("{}", rpn!(1 2));
   |                    --------- in this macro invocation
   |
   = note: this error originates in the macro `rpn` (in Nightly builds, run with -Z macro-backtrace for more info)

error: unexpected token: `]`
  --> src/main.rs:17:26
   |
16 |     (@ [$n:literal $($rest:tt)*] $($stack:expr),*) => {
   |         ---------- while parsing argument for this `literal` macro fragment
17 |         rpn!(@ [$($rest)*] $n $(, $stack)*)
   |                          ^
...
35 |     println!("{}", rpn!(5 -));
   |                    --------- in this macro invocation
   |
   = note: this error originates in the macro `rpn` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `patterns` (bin "patterns") due to 3 previous errors
```

- "rpn!: cannot go on from [+] 1": the message, with the rest of the input and the stack, from `stringify!`.
- "rpn!: cannot go on from [] 2, 1": no input left, and two numbers, with nothing to combine them.
- "unexpected token: `]`", "while parsing argument for this `literal` macro fragment", for `5 -`. The `-` rule needed two numbers; then the number rule was tried, whose `literal` fragment takes an optional `-` in front of a literal: "literal: matches -?LiteralExpression". Its parser started on the `-`, as if for `-5`, and found the `]`.
- And that's an error, not a reason to try the next rule. "Once the parser begins consuming tokens for a metavariable, it cannot stop or backtrack." And, rather than trying the next rule: "Instead, the parser will panic and abort the entire compilation, citing a syntax error."

So a `-` with fewer than two numbers needs a rule of its own, before the number rule gets to it:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{}", rpn!(1 +));
    println!("{}", rpn!(1 2));
    println!("{}", rpn!(5 -));
}
$ cargo build
   Compiling patterns v0.1.0 (/home/learner/lab/patterns)
error: rpn!: cannot go on from [+] 1
  --> src/main.rs:29:9
   |
29 |         compile_error!(concat!("rpn!: cannot go on from ", stringify!($($rest)*)))
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
...
37 |     println!("{}", rpn!(1 +));
   |                    --------- in this macro invocation
   |
   = note: this error originates in the macro `rpn` (in Nightly builds, run with -Z macro-backtrace for more info)

error: rpn!: cannot go on from [] 2, 1
  --> src/main.rs:29:9
   |
29 |         compile_error!(concat!("rpn!: cannot go on from ", stringify!($($rest)*)))
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
...
38 |     println!("{}", rpn!(1 2));
   |                    --------- in this macro invocation
   |
   = note: this error originates in the macro `rpn` (in Nightly builds, run with -Z macro-backtrace for more info)

error: rpn!: - needs two numbers on the stack
  --> src/main.rs:17:9
   |
17 |         compile_error!("rpn!: - needs two numbers on the stack")
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
...
39 |     println!("{}", rpn!(5 -));
   |                    --------- in this macro invocation
   |
   = note: this error originates in the macro `rpn` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `patterns` (bin "patterns") due to 3 previous errors
```

- The third message is the macro's own now: "rpn!: - needs two numbers on the stack".
- `$($stack:expr)?`: zero numbers or one.
- The rule settles what `-` means. It's always an operator, so a negative number can't be written `-5` in `rpn!`'s input: it's `0 5 -`.

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{}", rpn!(2 3 + 4 *));
    println!("{}", rpn!(0 5 -));
    println!("{}", rpn!(7));
}
$ cargo run -q
20
-5
7
```

- `20`, `-5`, `7`: a single number is the result as it is.

The whole macro, in its final order: operators, the `-` with too few numbers, numbers, the end, the dead ends, and the entry:

```console runnable
$ sed -n '/^macro_rules/,/^}/p' src/main.rs
macro_rules! rpn {
    // an operator: take two numbers off the stack, put the result on
    (@ [+ $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*) => {
        rpn!(@ [$($rest)*] ($a + $b) $(, $stack)*)
    };
    (@ [- $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*) => {
        rpn!(@ [$($rest)*] ($a - $b) $(, $stack)*)
    };
    (@ [* $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*) => {
        rpn!(@ [$($rest)*] ($a * $b) $(, $stack)*)
    };
    (@ [/ $($rest:tt)*] $b:expr, $a:expr $(, $stack:expr)*) => {
        rpn!(@ [$($rest)*] ($a / $b) $(, $stack)*)
    };
    // a - with fewer than two numbers: an error, before the literal fragment takes it for a sign
    (@ [- $($rest:tt)*] $($stack:expr)?) => {
        compile_error!("rpn!: - needs two numbers on the stack")
    };
    // a number: put it on the stack
    (@ [$n:literal $($rest:tt)*] $($stack:expr),*) => {
        rpn!(@ [$($rest)*] $n $(, $stack)*)
    };
    // no input left, and one number on the stack: the result
    (@ [] $result:expr) => {
        $result
    };
    // anything else that starts with @: an error, not the entry point again
    (@ $($rest:tt)*) => {
        compile_error!(concat!("rpn!: cannot go on from ", stringify!($($rest)*)))
    };
    ($($input:tt)*) => {
        rpn!(@ [$($input)*])
    };
}
```

Munchers cost compile time too. "TT munchers are inherently quadratic": each step matches all of the input that's left. And "if you can write a macro using normal repetition via * or +, that should be preferred to a TT muncher." `rpn!` can't be written with repetition, since what each token does depends on the tokens before it; a list where each item is handled alone can.

## The recursion limit

The Reference: "The recursion_limit attribute may be applied at the crate level to set the maximum depth for potentially infinitely-recursive compile-time operations like macro expansion or auto-dereference." And: "The default in rustc is 128."

Depth is nesting: a macro call in the expansion of a macro call in the expansion of another. `rpn!(2 3 + 4 *)` was seven deep. The recursive `count!` from the repetition lesson is one call deeper per token tree. In a library, `~/lab/deep`:

```console runnable
$ cargo new --lib deep
    Creating library `deep` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
/// The number of token trees it's given, by recursion: one nested call per tree.
#[macro_export]
macro_rules! count {
    () => {
        0usize
    };
    ($head:tt $($tail:tt)*) => {
        1usize + $crate::count!($($tail)*)
    };
}
```

- `1usize + $crate::count!($($tail)*)`: one tree taken off, and a call for the rest. `$crate::`, so it works from other crates.

An example, `examples/long.rs`, is a program of its own that uses the library as another crate would, run with `cargo run --example long`. It counts 200 trees:

```console runnable
$ cat examples/long.rs
use deep::count;

fn main() {
    let n = count!(
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
        x x x x x x x x x x x x x x x x x x x x
    );
    println!("{n}");
}
$ cargo run -q --example long
error: recursion limit reached while expanding `$crate::count!`
  --> examples/long.rs:4:13
   |
 4 |       let n = count!(
   |  _____________^
 5 | |         x x x x x x x x x x x x x x x x x x x x
 6 | |         x x x x x x x x x x x x x x x x x x x x
 7 | |         x x x x x x x x x x x x x x x x x x x x
...  |
14 | |         x x x x x x x x x x x x x x x x x x x x
15 | |     );
   | |_____^
   |
   = help: consider increasing the recursion limit by adding a `#![recursion_limit = "256"]` attribute to your crate (`long`)
   = note: this error originates in the macro `$crate::count` which comes from the expansion of the macro `count` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `deep` (example "long") due to 1 previous error
```

- "recursion limit reached while expanding `$crate::count!`": 200 trees are 201 nested calls, over 128.
- The help names the crate to put the attribute in, "attribute to your crate (`long`)": the example's crate, not `deep`.

In the library, then:

```console runnable
$ head -n 3 src/lib.rs
#![recursion_limit = "256"]

/// The number of token trees it's given, by recursion: one nested call per tree.
$ cargo run -q --example long
error: recursion limit reached while expanding `$crate::count!`
  --> examples/long.rs:4:13
   |
 4 |       let n = count!(
   |  _____________^
 5 | |         x x x x x x x x x x x x x x x x x x x x
 6 | |         x x x x x x x x x x x x x x x x x x x x
 7 | |         x x x x x x x x x x x x x x x x x x x x
...  |
14 | |         x x x x x x x x x x x x x x x x x x x x
15 | |     );
   | |_____^
   |
   = help: consider increasing the recursion limit by adding a `#![recursion_limit = "256"]` attribute to your crate (`long`)
   = note: this error originates in the macro `$crate::count` which comes from the expansion of the macro `count` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `deep` (example "long") due to 1 previous error
```

- The same error. The macro is expanded in the crate that calls it, `long`, and it's that crate's limit that counts. A library can't raise the limit for its callers.

In the caller:

```console runnable
$ head -n 4 examples/long.rs
#![recursion_limit = "256"]

use deep::count;

$ cargo run -q --example long
200
```

- `200`. Every crate that counts 129 trees or more would need the same line.

The fix that belongs in the library is less nesting. The slice count, with its helper as an internal rule:

```console runnable
$ cat src/lib.rs
/// The number of token trees it's given, as the length of a slice of one `()` per tree: no
/// nesting.
#[macro_export]
macro_rules! count {
    (@unit $t:tt) => {
        ()
    };
    ($($t:tt)*) => {
        <[()]>::len(&[$($crate::count!(@unit $t)),*])
    };
}
$ head -n 1 examples/long.rs
use deep::count;
$ cargo run -q --example long
200
```

- `$($crate::count!(@unit $t)),*`: 200 calls, side by side in one array, each one level below the first call: two deep, whatever the count.
- `200`, with the example back to the default limit: `head -n 1` shows its first line, `use deep::count;`, with no attribute above it.

"The default value of the recursion_limit attribute is a good sanity check; if you have to exceed it, you might be heading for trouble."

## Check yourself

```quiz
id: catch-all-first
question: "`count!` has the rules `($($t:tt)*) => { … count!(@unit $t) … };` then `(@unit $t:tt) => { () };`. What does `count!(a b c)` do?"
options:
  - text: "It fails with \"recursion limit reached\": the first rule matches `@unit a` too, and every expansion calls `count!` again"
    correct: true
  - text: "It counts 3: the `@unit` rule matches its calls more closely"
    why: "Rules are tried in order, and the first that matches is used. `($($t:tt)*)` matches any input."
  - text: "It fails: two rules match `@unit a`"
    why: "There's no such error. The first rule took it, and each expansion had three more calls of `count!`."
explain: "Internal rules go before the rules that match anything."
```

```quiz
id: private-rule
question: "Can code outside the macro call `count!(@unit x)`?"
options:
  - text: "Yes: it matches the internal rule and gives `()`"
    correct: true
  - text: "No: rules that start with `@` are private to the macro"
    why: "Nothing makes a rule private: `count!(@unit x)` in `main` printed `()`."
  - text: "No: `@` isn't allowed at the start of a macro's input"
    why: "Any tokens are allowed in a call. `@` is a convention, chosen because nothing else starts with it."
explain: "The marker makes a clash unlikely, not impossible."
```

```quiz
id: partial
question: "Why can't a rule expand to `$e.clone(), array_of!(@ 2, $e)`, to build an array's elements one call at a time?"
options:
  - text: "A macro call has to expand to complete syntax, and an expression followed by `,` and more tokens isn't one"
    correct: true
  - text: "A macro can't call itself in its transcriber"
    why: "It can: every rule of the working `array_of!` does."
  - text: "`e.clone()` can't be used in a macro"
    why: "The push-down version wrote `e.clone()` three times. What failed was the comma and what followed it: \"macro expansion ignores `,` and any tokens following\"."
explain: "\"it is impossible to have a syntax extension expand to a partial construct.\""
```

```quiz
id: accumulator
question: "In `array_of!`, why is the output so far matched as `[$($body:tt)*]`, and not as expressions?"
options:
  - text: "Token trees aren't parsed, so output that isn't complete syntax yet, like `e.clone(), e.clone(),`, can be passed along"
    correct: true
  - text: "`tt` is faster than `expr`"
    why: "The point isn't speed: the accumulated output can be anything, finished or not, and `tt` takes it as it is."
  - text: "Brackets can only hold `tt`"
    why: "A matcher can put any fragment inside brackets: `rpn!` has `[$n:literal $($rest:tt)*]`."
explain: "\"The only critical part of the above formulation is the use of $($body:tt)* to preserve the output without triggering parsing.\""
```

```quiz
id: brackets
question: "Why does `rpn!` carry its input in brackets, `(@ [$($rest:tt)*] $($stack:expr),*)`?"
options:
  - text: "`$($rest:tt)*` takes every token there is; without the brackets, nothing could come after it to match the stack"
    correct: true
  - text: "Brackets make the input an array"
    why: "They're delimiters in the call, not code; the input inside is never compiled."
  - text: "Macro input must be in brackets after an `@`"
    why: "`count!(@unit $t)` has none. The brackets are there to end the repetition of `tt`s."
explain: "They also keep the accumulator, the stack, at the end of the rules, where a failed match doesn't have to go through it first."
```

```quiz
id: no-backtrack
question: "`rpn!(5 -)` failed with \"unexpected token: `]`\", not with the error rule's message. Why?"
options:
  - text: "The number rule's `literal` fragment takes a `-` as a sign; its parser started on the `-`, and a fragment's parser that fails stops the compilation"
    correct: true
  - text: "The error rule was after the number rule"
    why: "It was, but it was never reached: the failure in the number rule ended the matching."
  - text: "`-` isn't a token macros can match"
    why: "The `-` operator rule matches it. It needed two numbers, and the stack had one."
explain: "\"Once the parser begins consuming tokens for a metavariable, it cannot stop or backtrack.\" A rule for `-` before the number rule fixed it."
```

```quiz
id: trace
question: "What does `trace_macros!(true)` need, and what does it print?"
options:
  - text: "A nightly compiler and `#![feature(trace_macros)]`; a note per expansion of a `macro_rules!` macro, with its input and what it became"
    correct: true
  - text: "Nothing special; it prints the program after all expansion, like `cargo expand`"
    why: "It's nightly-only, and it prints each step: `rpn!` showed seven expansions, one per call."
  - text: "A nightly compiler; it fails the build with an error per expansion"
    why: "They're notes: the program built and printed `20`."
explain: "`-Z trace-macros` does the same from the command line."
```

```quiz
id: whose-limit
question: "A library's `count!` recurses once per token tree, and a crate that uses it counts 200 trees. Where does `#![recursion_limit = \"256\"]` have to go?"
options:
  - text: "In the crate that calls `count!`: the macro is expanded there, and that crate's limit applies"
    correct: true
  - text: "In the library that defines `count!`"
    why: "The lesson tried that: the same error, and the help still named `long`."
  - text: "In `Cargo.toml`"
    why: "It's a crate attribute, at the top of the crate root: `examples/long.rs` there."
explain: "A library can't raise it for its callers, so a macro meant for others should keep its nesting low."
```

```quiz
id: flat
question: "Why does the slice version of `count!` handle 200 trees under the default limit?"
options:
  - text: "Its 200 calls of `count!(@unit …)` are side by side in one array, each one level below the first call: two deep, whatever the count"
    correct: true
  - text: "Internal rules don't count towards the limit"
    why: "They're calls like any other. The recursive `count!` would have failed with an internal rule too."
  - text: "`<[()]>::len` runs at run time, after expansion"
    why: "`len` does run later, but the limit is about expansion: what matters is how deep the calls nest."
explain: "Depth is nesting, not the number of calls."
```

```command
id: run-example
question: Run the example in `examples/long.rs` of the package you're in.
accept: [cargo run --example long]
pattern: '^cargo run( -q| --quiet)? --example long$'
placeholder: cargo run …
```

## Practice

```task
id: reverse
title: A tuple, backwards
goal: |
  `~/lab/reverse` has `reverse!`, which is meant to make a tuple of its arguments in reverse order. It makes them in the order given: `reverse!(1, "two", 3.0)` is `(1, "two", 3.0)`.

  Make it reverse them, so that, from another crate:

  - `reverse!(1, "two", 3.0)` is `(3.0, "two", 1)`, `reverse!(1)` is `(1,)`, and `reverse!()` is `()`;
  - a trailing comma works: `reverse!('a', 'b',)` is `('b', 'a')`;
  - it works called by its path, without a `use`: `reverse::reverse!(1, 2)` is `(2, 1)`.
hints:
  - "A repetition writes its items in the order they came. To reverse them, take them one at a time, and put each in front of the ones already taken: push-down accumulation, with the output so far passed along in the call."
  - "Two internal rules: `(@ [$first:expr $(, $rest:expr)*] -> [$($out:expr),*])` calls the macro again with `$rest` and `[$first $(, $out)*]`; `(@ [] -> [$($out:expr),*])` writes the tuple, `($($out,)*)`. The public rule, last, starts it with `-> []`."
  - "A call to `reverse!` inside its own expansion is looked up where the macro is called. `$crate::reverse!` finds it from a crate that didn't import it."
folder: /home/learner/lab/reverse
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/reverse/Cargo.toml ]; then
    pkg /home/learner/lab/reverse
    cat > /home/learner/lab/reverse/src/lib.rs <<'RS'
  /// A tuple of its arguments in reverse order: `reverse!(1, "two", 3.0)` is `(3.0, "two", 1)`.
  #[macro_export]
  macro_rules! reverse {
      ($($x:expr),* $(,)?) => {
          ($($x,)*)
      };
  }
  RS
  fi
checks:
  - name: reverse! reverses, called by a use or by its path
    run: |
      sy-test /home/learner/lab/reverse <<'RS'
      mod imported {
          use reverse::reverse;

          #[test]
          fn reversed() {
              assert_eq!(reverse!(1, "two", 3.0), (3.0, "two", 1));
              assert_eq!(reverse!(1), (1,));
              assert_eq!(reverse!(), ());
              assert_eq!(reverse!('a', 'b',), ('b', 'a'));
              assert_eq!(reverse!(1, 2, 3, 4, 5), (5, 4, 3, 2, 1));
          }
      }

      #[test]
      fn by_path() {
          assert_eq!(reverse::reverse!(1, 2), (2, 1));
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/reverse
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/reverse
  cat > src/lib.rs <<'RS'
  /// A tuple of its arguments in reverse order: `reverse!(1, "two", 3.0)` is `(3.0, "two", 1)`.
  #[macro_export]
  macro_rules! reverse {
      // no input left: the output, as a tuple
      (@ [] -> [$($out:expr),*]) => {
          ($($out,)*)
      };
      // the first argument goes in front of the output so far
      (@ [$first:expr $(, $rest:expr)*] -> [$($out:expr),*]) => {
          $crate::reverse!(@ [$($rest),*] -> [$first $(, $out)*])
      };
      ($($x:expr),* $(,)?) => {
          $crate::reverse!(@ [$($x),*] -> [])
      };
  }
  RS
  cargo build
```

```task
id: settings
title: Flags among the settings
goal: |
  `~/lab/settings` has `settings!`, which makes a list of `(name, value)` pairs from settings written `name = value;`: `settings! { port = 8080; }` is `vec![("port", "8080".to_string())]`. A name on its own, `verbose;`, is meant to be a flag, the pair `("verbose", "true")`, but the macro doesn't accept one.

  Make it accept both forms, mixed in any order, so that:

  - `settings! { port = 8080; verbose; host = "localhost"; }` is the three pairs `("port", "8080")`, `("verbose", "true")`, `("host", "localhost")`, in that order, each value a `String`;
  - the last `;` is optional: `settings! { debug; color }` is two flags;
  - a value can be any expression: `settings! { retries = 1 + 2 }` gives `"3"`;
  - `settings! {}` is an empty list.
hints:
  - "A repetition matches one form per item. `$(= $value:expr)?` makes the value part optional; then something has to choose `\"true\"` when it's missing."
  - "Internal rules can choose: `(@value) => { \"true\".to_string() };` and `(@value $value:expr) => { $value.to_string() };`, called as `$crate::settings!(@value $($value)?)`."
  - "Or a TT muncher: one rule per form, each taking one item off the front of the input and pushing its pair onto the output, `-> [$($pairs:tt)*]`."
folder: /home/learner/lab/settings
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/settings/Cargo.toml ]; then
    pkg /home/learner/lab/settings
    cat > /home/learner/lab/settings/src/lib.rs <<'RS'
  /// Settings as `(name, value)` pairs, in the order given: `port = 8080;` is `("port", "8080")`, and
  /// a name on its own, `verbose;`, is meant to be a flag, `("verbose", "true")`.
  #[macro_export]
  macro_rules! settings {
      ($($name:ident = $value:expr);* $(;)?) => {
          vec![$((stringify!($name), $value.to_string())),*]
      };
  }
  RS
  fi
checks:
  - name: Settings and flags, in any order
    run: |
      sy-test /home/learner/lab/settings <<'RS'
      use settings::settings;

      #[test]
      fn mixed() {
          let s = settings! { port = 8080; verbose; host = "localhost"; };
          assert_eq!(
              s,
              [
                  ("port", "8080".to_string()),
                  ("verbose", "true".to_string()),
                  ("host", "localhost".to_string()),
              ]
          );
      }

      #[test]
      fn flags_without_the_last_semicolon() {
          let s = settings! { debug; color };
          assert_eq!(s, [("debug", "true".to_string()), ("color", "true".to_string())]);
      }

      #[test]
      fn values() {
          let s = settings! { retries = 1 + 2 };
          assert_eq!(s, [("retries", "3".to_string())]);
      }

      #[test]
      fn empty() {
          let s: Vec<(&str, String)> = settings! {};
          assert!(s.is_empty());
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/settings
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/settings
  cat > src/lib.rs <<'RS'
  /// Settings as `(name, value)` pairs, in the order given: `port = 8080;` is `("port", "8080")`, and
  /// a name on its own, `verbose;`, is a flag, `("verbose", "true")`.
  #[macro_export]
  macro_rules! settings {
      // the value of a setting, or "true" for a flag
      (@value) => {
          "true".to_string()
      };
      (@value $value:expr) => {
          $value.to_string()
      };
      ($($name:ident $(= $value:expr)?);* $(;)?) => {
          vec![$((stringify!($name), $crate::settings!(@value $($value)?))),*]
      };
  }
  RS
  cargo build
```

```task
id: flat-max
title: A max! for long lists
goal: |
  `~/lab/maximum` has `max!`, which gives the largest of its arguments: `max!(3, 9, 4)` is 9. It's recursive, one nested call per argument, and a crate that calls it with 300 arguments fails: "recursion limit reached while expanding `$crate::max!`".

  Make it work for any number of arguments, in crates that keep the default limit, so that:

  - `max!(3, 9, 4)` is 9, `max!(7)` is 7, `max!(1.5, -2.0, 0.5,)` is 1.5, and `max!("pear", "apple")` is `"pear"`;
  - each argument is evaluated once, in order;
  - a call with 300 arguments compiles, and gives the largest.
hints:
  - "The limit is the calling crate's. A `#![recursion_limit]` in `~/lab/maximum` doesn't change it."
  - "No recursion: keep the largest so far in a variable, and compare each argument with it, in a repetition. `let mut max = $x;` then `$( let x = $rest; if x > max { max = x; } )*`, in a block whose value is `max`."
folder: /home/learner/lab/maximum
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/maximum/Cargo.toml ]; then
    pkg /home/learner/lab/maximum
    cat > /home/learner/lab/maximum/src/lib.rs <<'RS'
  /// The largest of its arguments, which can be of any one type with `PartialOrd`: `max!(3, 9, 4)`
  /// is 9. Each argument is evaluated once, in order.
  #[macro_export]
  macro_rules! max {
      ($x:expr $(,)?) => {
          $x
      };
      ($x:expr, $($rest:expr),+ $(,)?) => {{
          let a = $x;
          let b = $crate::max!($($rest),+);
          if a > b { a } else { b }
      }};
  }
  RS
  fi
checks:
  - name: max! gives the largest, of a few arguments or 300
    run: |
      sy-test /home/learner/lab/maximum <<'RS'
      use maximum::max;

      #[test]
      fn few() {
          assert_eq!(max!(3, 9, 4), 9);
          assert_eq!(max!(7), 7);
          assert_eq!(max!(1.5, -2.0, 0.5,), 1.5);
          assert_eq!(max!("pear", "apple"), "pear");
      }

      #[test]
      fn once_in_order() {
          let mut seen = Vec::new();
          let mut next = |n: i32| {
              seen.push(n);
              n
          };
          assert_eq!(max!(next(2), next(5), next(1)), 5);
          assert_eq!(seen, [2, 5, 1]);
      }

      #[test]
      fn many() {
          let n = max!(
              0, 7, 14, 21, 28, 35, 42, 49, 56, 63, 70, 77, 84, 91, 98,
              105, 112, 119, 126, 133, 140, 147, 154, 161, 168, 175, 182, 189, 196, 203,
              210, 217, 224, 231, 238, 245, 252, 259, 266, 273, 280, 287, 294, 1, 8,
              15, 22, 29, 36, 43, 50, 57, 64, 71, 78, 85, 92, 99, 106, 113,
              120, 127, 134, 141, 148, 155, 162, 169, 176, 183, 190, 197, 204, 211, 218,
              225, 232, 239, 246, 253, 260, 267, 274, 281, 288, 295, 2, 9, 16, 23,
              30, 37, 44, 51, 58, 65, 72, 79, 86, 93, 100, 107, 114, 121, 128,
              135, 142, 149, 156, 163, 170, 177, 184, 191, 198, 205, 212, 219, 226, 233,
              240, 247, 254, 261, 268, 275, 282, 289, 296, 3, 10, 17, 24, 31, 38,
              45, 52, 59, 66, 73, 80, 87, 94, 101, 108, 115, 122, 129, 136, 143,
              150, 157, 164, 171, 178, 185, 192, 199, 206, 213, 220, 227, 234, 241, 248,
              255, 262, 269, 276, 283, 290, 297, 4, 11, 18, 25, 32, 39, 46, 53,
              60, 67, 74, 81, 88, 95, 102, 109, 116, 123, 130, 137, 144, 151, 158,
              165, 172, 179, 186, 193, 200, 207, 214, 221, 228, 235, 242, 249, 256, 263,
              270, 277, 284, 291, 298, 5, 12, 19, 26, 33, 40, 47, 54, 61, 68,
              75, 82, 89, 96, 103, 110, 117, 124, 131, 138, 145, 152, 159, 166, 173,
              180, 187, 194, 201, 208, 215, 222, 229, 236, 243, 250, 257, 264, 271, 278,
              285, 292, 299, 6, 13, 20, 27, 34, 41, 48, 55, 62, 69, 76, 83,
              90, 97, 104, 111, 118, 125, 132, 139, 146, 153, 160, 167, 174, 181, 188,
              195, 202, 209, 216, 223, 230, 237, 244, 251, 258, 265, 272, 279, 286, 293,
          );
          assert_eq!(n, 299);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/maximum
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/maximum
  cat > src/lib.rs <<'RS'
  /// The largest of its arguments, which can be of any one type with `PartialOrd`: `max!(3, 9, 4)`
  /// is 9. Each argument is evaluated once, in order.
  #[macro_export]
  macro_rules! max {
      ($x:expr $(, $rest:expr)* $(,)?) => {{
          let mut max = $x;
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
