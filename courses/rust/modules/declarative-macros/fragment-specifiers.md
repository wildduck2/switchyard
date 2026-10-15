---
id: fragment-specifiers
title: "Fragment specifiers"
summary: "A metavariable's fragment specifier says what it matches: an expression, a type, a pattern, an identifier, a single token tree. This lesson, in `~/lab/fragments`, prints what each of the fifteen captures with `stringify!`, and the errors when the input doesn't fit. Then the rules behind them: a captured fragment is opaque to the next macro, except `tt`, `ident` and `lifetime`; only some tokens may follow an `expr`, a `ty` or a `pat`; `pat` takes `|` and `pat_param` doesn't; the 2024 edition's `expr` takes `_` and `const` blocks; and the matcher never backtracks or looks ahead."
minutes: 45
objectives:
  - "Capture input with each fragment specifier, `block`, `expr`, `expr_2021`, `ident`, `item`, `lifetime`, `literal`, `meta`, `pat`, `pat_param`, `path`, `stmt`, `tt`, `ty` and `vis`, and print what it took with `stringify!`"
  - "Forward a fragment to another macro, and use `tt`, `ident` or `lifetime` when that macro matches literal tokens"
  - "Follow each fragment with a token the follow-set rules allow, and read the error when one isn't"
  - "Choose between `pat` and `pat_param`, and between `expr` and `expr_2021`"
  - "Order rules so that no fragment starts parsing input it can't finish, and avoid local ambiguity"
sources:
  - title: "The Rust Reference, Macros By Example"
    url: https://doc.rust-lang.org/reference/macros-by-example.html
  - title: "The Little Book of Rust Macros, Fragment Specifiers"
    url: https://lukaswirth.dev/tlborm/decl-macros/minutiae/fragment-specifiers.html
  - title: "The Little Book of Rust Macros, Metavariables and Expansion Redux"
    url: https://lukaswirth.dev/tlborm/decl-macros/minutiae/metavar-and-expansion.html
  - title: "std, Macro std::stringify"
    url: https://doc.rust-lang.org/std/macro.stringify.html
resources:
  - title: "The Rust Reference, Follow-set Ambiguity Formal Specification"
    url: https://doc.rust-lang.org/reference/macro-ambiguity.html
    kind: reference
    note: "The FIRST and FOLLOW sets behind the follow-set rules, defined precisely."
  - title: "The Rust Reference, Tokens"
    url: https://doc.rust-lang.org/reference/tokens.html
    kind: reference
    note: "What a single token is, for `tt`: identifiers, literals, lifetimes and punctuation such as `..=` and `=>`."
  - title: "The Rust Edition Guide, Macro Fragment Specifiers"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/macro-fragment-specifiers.html
    kind: guide
    note: "Why the 2024 edition's `expr` matches `const` blocks and `_`, and what `cargo fix` does about it."
---

## Fifteen kinds of fragment

A metavariable is written `$name:specifier`. The Reference: "In the matcher, $ name : fragment-specifier matches a Rust syntax fragment of the kind specified and binds it to the metavariable $name." macro-basics used three specifiers, `expr`, `ident` and `ty`. There are fifteen:

| Specifier | Matches |
|---|---|
| `block` | a block, `{ … }` |
| `expr` | an expression |
| `expr_2021` | an expression, except `_` and `const { … }` |
| `ident` | an identifier or a keyword, but not `_` |
| `item` | an item: a function, a struct, an `impl`, a `use` |
| `lifetime` | a lifetime, `'a` |
| `literal` | a literal, with an optional `-` in front |
| `meta` | the inside of an attribute, `derive(Debug)` |
| `pat` | a pattern, `|` alternatives included |
| `pat_param` | a pattern without a top-level `|` |
| `path` | a path, in the form a type is written: `std::collections::HashMap<K, V>` |
| `stmt` | a statement, without its `;` |
| `tt` | one token tree: a single token, or a group in `()`, `[]` or `{}` |
| `ty` | a type |
| `vis` | a visibility, `pub` or `pub(crate)`, or nothing |

The Reference's own words, for the less obvious ones: "ident: an IDENTIFIER_OR_KEYWORD except _, RAW_IDENTIFIER, or $crate", "literal: matches -?LiteralExpression", "meta: an Attr, the contents of an attribute", "stmt: a Statement without the trailing semicolon (except for item statements that require semicolons)", "tt: a TokenTree (a single token or tokens in matching delimiters (), [], or {})", "vis: a possibly empty Visibility qualifier".

A matcher can also hold literal tokens, as macro-basics' `(ok) => …` did, and repetitions, `$( … ),*`, which are the next lesson's.

## Each specifier, printed

A new project, `~/lab/fragments`:

```console runnable
$ cargo new fragments
    Creating binary (application) `fragments` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

`show!` has a rule for each specifier but two, `pat_param` and `expr_2021`, which come later. Each rule starts with a literal token, the specifier's name, so the call says which rule it wants. The transcriber prints the name and what the metavariable captured, made into a string by `stringify!`:

```console runnable
$ cat src/main.rs
macro_rules! show {
    (block $x:block) => {
        println!("block     {}", stringify!($x))
    };
    (expr $x:expr) => {
        println!("expr      {}", stringify!($x))
    };
    (ident $x:ident) => {
        println!("ident     {}", stringify!($x))
    };
    (item $x:item) => {
        println!("item      {}", stringify!($x))
    };
    (lifetime $x:lifetime) => {
        println!("lifetime  {}", stringify!($x))
    };
    (literal $x:literal) => {
        println!("literal   {}", stringify!($x))
    };
    (meta $x:meta) => {
        println!("meta      {}", stringify!($x))
    };
    (pat $x:pat) => {
        println!("pat       {}", stringify!($x))
    };
    (path $x:path) => {
        println!("path      {}", stringify!($x))
    };
    (stmt $x:stmt) => {
        println!("stmt      {}", stringify!($x))
    };
    (tt $x:tt) => {
        println!("tt        {}", stringify!($x))
    };
    (ty $x:ty) => {
        println!("ty        {}", stringify!($x))
    };
    (vis $x:vis) => {
        println!("vis       [{}]", stringify!($x))
    };
}

fn main() {
    show!(block { let x = 1; x + 1 });
    show!(expr 1 + 2 * 3);
    show!(expr if true { "yes" } else { "no" });
    show!(ident counter);
    show!(ident async);
    show!(ident r#type);
    show!(item struct Point { x: i32, y: i32 });
    show!(lifetime 'a);
    show!(lifetime 'static);
    show!(literal -42);
    show!(literal "hi");
    show!(literal true);
    show!(meta derive(Debug, Clone));
    show!(meta path = "a.txt");
    show!(pat Some(1..=9) | None);
    show!(path std::collections::HashMap<String, i32>);
    show!(stmt let x = 5);
    show!(tt [1, 2, 3]);
    show!(tt +);
    show!(ty Vec<(i32, &'static str)>);
    show!(ty fn(u8) -> bool);
    show!(vis pub(crate));
}
$ cargo run
   Compiling fragments v0.1.0 (/home/learner/lab/fragments)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/fragments`
block     { let x = 1; x + 1 }
expr      1 + 2 * 3
expr      if true { "yes" } else { "no" }
ident     counter
ident     async
ident     r#type
item      struct Point { x: i32, y: i32 }
lifetime  'a
lifetime  'static
literal   -42
literal   "hi"
literal   true
meta      derive(Debug, Clone)
meta      path = "a.txt"
pat       Some(1..=9) | None
path      std::collections::HashMap<String, i32>
stmt      let x = 5
tt        [1, 2, 3]
tt        +
ty        Vec<(i32, &'static str)>
ty        fn(u8) -> bool
vis       [pub(crate)]
```

- `stringify!`, from std: "This macro will yield an expression of type &'static str which is the stringification of all the tokens passed to the macro." It turns code into the text of that code, without evaluating it, which is what's wanted here: what each fragment took, not its value. Its docs warn: "Note that the expanded results of the input tokens may change in the future. You should be careful if you rely on the output." For printing, that's fine; for a test that compares the text, less so.
- Rules are tried in order. For `show!(expr 1 + 2 * 3)`, the first rule wants the token `block` and finds `expr`: it fails at once, and the second rule is tried. `block`, `expr` and the other names in front are plain identifiers here, compared as written, not keywords.
- `block     { let x = 1; x + 1 }`: the braces are part of the block.
- `expr      1 + 2 * 3`: the whole expression, as one fragment. An `if … else …` is an expression too, and `expr` takes it whole.
- `ident     counter`, `ident     async` and `ident     r#type`: an identifier, a keyword, `async`, and a raw identifier, `r#type`, the way to use a keyword as a name. All three are `ident`s.
- `item      struct Point { x: i32, y: i32 }`: a whole definition, from `struct` to the closing brace.
- `lifetime  'a` and `lifetime  'static`: the `'` and the name, one token.
- `literal   -42`: a literal may have a `-` in front, "-?LiteralExpression". `"hi"` is a string literal, and `true` is a literal too, as `false` is.
- `meta      derive(Debug, Clone)` and `meta      path = "a.txt"`: what goes inside `#[…]`, without the `#[` and `]`. A path, alone or followed by a group in parentheses or by `=` and a value.
- `pat       Some(1..=9) | None`: the whole pattern, both alternatives.
- `path      std::collections::HashMap<String, i32>`: a path with generic arguments, as a type is written.
- `stmt      let x = 5`: no `;`. The statement ends where the input does.
- `tt        [1, 2, 3]`: one token tree. A group in brackets, parentheses or braces is one tree, whatever is inside, so `tt` took all of `[1, 2, 3]`. `tt        +`: a single token is one tree too.
- `ty        Vec<(i32, &'static str)>` and `ty        fn(u8) -> bool`: a generic type, and a function pointer type.
- `vis       [pub(crate)]`: the brackets are the `println!`'s, there to show where the visibility starts and ends, since it can be empty.

## Input that doesn't fit

`main` replaced with calls whose input doesn't fit the specifier, the macro unchanged:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    show!(ident _);
    show!(literal x);
    show!(block if true { 1 } else { 2 });
    show!(tt 1 + 2);
    show!(vis);
}
$ cargo build
   Compiling fragments v0.1.0 (/home/learner/lab/fragments)
error: no rules expected reserved identifier `_`
  --> src/main.rs:44:17
   |
 1 | macro_rules! show {
   | ----------------- when calling this macro
...
44 |     show!(ident _);
   |                 ^ no rules expected this token in macro call
   |
note: while trying to match meta-variable `$x:ident`
  --> src/main.rs:8:12
   |
 8 |     (ident $x:ident) => {
   |            ^^^^^^^^

error: no rules expected `x`
  --> src/main.rs:45:19
   |
 1 | macro_rules! show {
   | ----------------- when calling this macro
...
45 |     show!(literal x);
   |                   ^ no rules expected this token in macro call
   |
note: while trying to match meta-variable `$x:literal`
  --> src/main.rs:17:14
   |
17 |     (literal $x:literal) => {
   |              ^^^^^^^^^^

error: no rules expected keyword `if`
  --> src/main.rs:46:17
   |
 1 | macro_rules! show {
   | ----------------- when calling this macro
...
46 |     show!(block if true { 1 } else { 2 });
   |                 ^^ no rules expected this token in macro call
   |
note: while trying to match meta-variable `$x:block`
  --> src/main.rs:2:12
   |
 2 |     (block $x:block) => {
   |            ^^^^^^^^

error: no rules expected `+`
  --> src/main.rs:47:16
   |
 1 | macro_rules! show {
   | ----------------- when calling this macro
...
47 |     show!(tt 1 + 2);
   |                ^ no rules expected this token in macro call
   |
note: while trying to match meta-variable `$x:tt`
  --> src/main.rs:32:9
   |
32 |     (tt $x:tt) => {
   |         ^^^^^

error: unexpected end of macro invocation
  --> src/main.rs:48:14
   |
 1 | macro_rules! show {
   | ----------------- when calling this macro
...
48 |     show!(vis);
   |              ^ missing tokens in macro arguments
   |
note: while trying to match meta-variable `$x:vis`
  --> src/main.rs:38:10
   |
38 |     (vis $x:vis) => {
   |          ^^^^^^

error: could not compile `fragments` (bin "fragments") due to 5 previous errors
```

- `show!(ident _)`: "no rules expected reserved identifier `_`". `_` looks like an identifier, but `ident` doesn't take it: "IDENTIFIER_OR_KEYWORD except _". The note says where the match went wrong: "while trying to match meta-variable `$x:ident`", the `ident` rule, at line 8, the one that got furthest. The other rules failed at their first token.
- `show!(literal x)`: "no rules expected `x`". `x` is an identifier, the name of a variable maybe, not a literal: `literal` takes the value written out, `42`, `"hi"`, `true`, and nothing that would have to be looked up.
- `show!(block if true { 1 } else { 2 })`: "no rules expected keyword `if`". An `if` is an expression, but a block starts with `{`.
- `show!(tt 1 + 2)`: "no rules expected `+`", pointing at the `+`. `tt` took one token tree, `1`; the rule ends there, and `+ 2` is left over. A rule must use up the whole input.
- `show!(vis)`: "unexpected end of macro invocation", "missing tokens in macro arguments". `vis` can match nothing, but the rule still needs input left to match it against. The Little Book of Rust Macros: "If it is being matched against no left over tokens the entire macro matching fails."
- None of the five has an error code: they're errors in matching, before any code was written. "could not compile … due to 5 previous errors": every call was checked, not just the first.

## A captured fragment is opaque

A fragment captured by one macro can be passed to another. `rgb!` matches the literal tokens `red` and `blue`. `by_expr!` captures its input as an `expr` and passes it on; `by_tt!` captures it as a `tt`:

```console runnable
$ cat src/main.rs
macro_rules! rgb {
    (red) => {
        (255, 0, 0)
    };
    (blue) => {
        (0, 0, 255)
    };
}

macro_rules! by_expr {
    ($name:expr) => {
        rgb!($name)
    };
}

macro_rules! by_tt {
    ($name:tt) => {
        rgb!($name)
    };
}

fn main() {
    println!("{:?}", by_tt!(red));
    println!("{:?}", by_expr!(red));
}
$ cargo build
   Compiling fragments v0.1.0 (/home/learner/lab/fragments)
error: no rules expected `expr` metavariable
  --> src/main.rs:12:14
   |
 1 | macro_rules! rgb {
   | ---------------- when calling this macro
...
12 |         rgb!($name)
   |              ^^^^^ no rules expected this token in macro call
...
24 |     println!("{:?}", by_expr!(red));
   |                      ------------- in this macro invocation
   |
note: while trying to match `red`
  --> src/main.rs:2:6
   |
 2 |     (red) => {
   |      ^^^
   = note: captured metavariables except for `:tt`, `:ident` and `:lifetime` cannot be compared to other tokens
   = note: see <https://doc.rust-lang.org/nightly/reference/macros-by-example.html#forwarding-a-matched-fragment> for more information
   = help: try using `:tt` instead in the macro definition
   = note: this error originates in the macro `by_expr` (in Nightly builds, run with -Z macro-backtrace for more info)

error: could not compile `fragments` (bin "fragments") due to 1 previous error
```

- "no rules expected `expr` metavariable", at `rgb!($name)`, line 12. `rgb!` didn't see the token `red`: it saw an `expr` fragment, already parsed, and `(red)` wants the token. The Reference: "When forwarding a matched fragment to another macro-by-example, matchers in the second macro will see an opaque AST of the fragment type. The second macro can't use literal tokens to match the fragments in the matcher, only a fragment specifier of the same type. The ident, lifetime, and tt fragment types are an exception, and can be matched by literal tokens." AST is the abstract syntax tree, the parsed form of the code.
- "while trying to match `red`": the literal token in `rgb!`'s first rule.
- "captured metavariables except for `:tt`, `:ident` and `:lifetime` cannot be compared to other tokens": the rule, in one line. "help: try using `:tt` instead in the macro definition": the fix.
- "this error originates in the macro `by_expr`": the bad call, `rgb!($name)`, is in `by_expr!`'s transcriber; `by_expr!(red)` at line 24 is where it was used, "in this macro invocation".
- `by_tt!(red)` on line 23 is fine, and has no error.

`main` with `by_tt!` only, and `by_expr!` deleted:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{:?}", by_tt!(red));
    println!("{:?}", by_tt!(blue));
}
$ cargo run -q
(255, 0, 0)
(0, 0, 255)
```

- `(255, 0, 0)` and `(0, 0, 255)`: `$name:tt` passed the token `red`, then `blue`, as it was, and `rgb!` matched it. `$name:ident` would work as well.

The same thing from another side. `what_is!` sorts its input by shape; `as_expr!` captures an expression and passes it to `what_is!`:

```console runnable
$ cat src/main.rs
macro_rules! what_is {
    ($a:tt + $b:tt) => {
        "an addition"
    };
    (($i:ident)) => {
        "an identifier in parentheses"
    };
    ($($other:tt)*) => {
        "something else"
    };
}

macro_rules! as_expr {
    ($e:expr) => {
        what_is!($e)
    };
}

fn main() {
    println!("{}", what_is!(3 + 6));
    println!("{}", what_is!((caravan)));
    println!("{}", as_expr!(3 + 6));
    println!("{}", as_expr!((caravan)));
}
$ cargo run -q
an addition
an identifier in parentheses
something else
something else
```

- `$($other:tt)*` in the last rule is a repetition: any number of token trees, so it matches anything. The next lesson is about repetitions.
- `what_is!(3 + 6)`: "an addition". The tokens `3`, `+`, `6` fit `$a:tt + $b:tt`.
- `what_is!((caravan))`: "an identifier in parentheses". The group `(caravan)` fits `(($i:ident))`: the outer parentheses in the matcher are its delimiters, the inner pair are tokens to match.
- `as_expr!(3 + 6)` and `as_expr!((caravan))`: "something else", twice. What reached `what_is!` was one opaque `expr`, not the tokens: it doesn't fit `$a:tt + $b:tt`, which wants a `+` after the first tree, nor `(($i:ident))`, which wants parentheses. Only the catch-all takes it. The Little Book: "By parsing the input into an AST node, the substituted result becomes un-destructible; i.e. you cannot examine the contents or match against it ever again." And: "substitution is not token-based, despite very much looking like it."

So capture with `tt` or `ident` when the input is going to be matched again by literal tokens, and with `expr`, `ty` and the others when it's going to be used as code.

## What may follow a fragment

Four macros whose matchers put something after an `expr`, a `pat` and a `ty`:

```console runnable
$ cat src/main.rs
macro_rules! two_exprs {
    ($a:expr $b:expr) => {};
}

macro_rules! range_of {
    ($lo:expr .. $hi:expr) => {};
}

macro_rules! either {
    ($p:pat | $q:pat) => {};
}

macro_rules! typed {
    ($t:ty $name:ident) => {};
}

fn main() {}
$ cargo build
   Compiling fragments v0.1.0 (/home/learner/lab/fragments)
error: `$a:expr` is followed by `$b:expr`, which is not allowed for `expr` fragments
 --> src/main.rs:2:14
  |
2 |     ($a:expr $b:expr) => {};
  |              ^^^^^^^ not allowed after `expr` fragments
  |
  = note: allowed there are: `=>`, `,` or `;`

error: `$lo:expr` is followed by `..`, which is not allowed for `expr` fragments
 --> src/main.rs:6:15
  |
6 |     ($lo:expr .. $hi:expr) => {};
  |               ^^ not allowed after `expr` fragments
  |
  = note: allowed there are: `=>`, `,` or `;`

error: `$p:pat` is followed by `|`, which is not allowed for `pat` fragments
  --> src/main.rs:10:13
   |
10 |     ($p:pat | $q:pat) => {};
   |      ------ ^ not allowed after `pat` fragments
   |      |
   |      help: try a `pat_param` fragment specifier instead: `$p:pat_param`
   |
   = note: allowed there are: `=>`, `,`, `=`, `if`, `if let` or `in`

error: `$t:ty` is followed by `$name:ident`, which is not allowed for `ty` fragments
  --> src/main.rs:14:12
   |
14 |     ($t:ty $name:ident) => {};
   |            ^^^^^^^^^^^ not allowed after `ty` fragments
   |
   = note: allowed there are: `{`, `[`, `=>`, `,`, `>`, `=`, `:`, `;`, `|`, `as` or `where`

warning: unused macro definition: `two_exprs`
 --> src/main.rs:1:14
  |
1 | macro_rules! two_exprs {
  |              ^^^^^^^^^
  |
  = note: `#[warn(unused_macros)]` (part of `#[warn(unused)]`) on by default

warning: unused macro definition: `range_of`
 --> src/main.rs:5:14
  |
5 | macro_rules! range_of {
  |              ^^^^^^^^

warning: unused macro definition: `either`
 --> src/main.rs:9:14
  |
9 | macro_rules! either {
  |              ^^^^^^

warning: unused macro definition: `typed`
  --> src/main.rs:13:14
   |
13 | macro_rules! typed {
   |              ^^^^^

warning: `fragments` (bin "fragments") generated 4 warnings
error: could not compile `fragments` (bin "fragments") due to 4 previous errors; 4 warnings emitted
```

- Four errors, and no macro was called: `main` is empty. The rules are checked when the macro is defined. The four warnings, "unused macro definition", are about the same fact: nothing calls them.
- "`$a:expr` is followed by `$b:expr`, which is not allowed for `expr` fragments", "allowed there are: `=>`, `,` or `;`". After an expression, only those three tokens may come.
- "`$lo:expr` is followed by `..`": the same rule. `..` isn't one of the three.
- "`$p:pat` is followed by `|`, which is not allowed for `pat` fragments". `pat` takes `|` itself, as part of an or-pattern, so `|` can't come after it. The help: "try a `pat_param` fragment specifier instead". The list for `pat`: "`=>`, `,`, `=`, `if`, `if let` or `in`".
- "`$t:ty` is followed by `$name:ident`": after a type, "`{`, `[`, `=>`, `,`, `>`, `=`, `:`, `;`, `|`, `as` or `where`", and an identifier isn't one of them.

Why: the Reference, "The parser used by the macro system is reasonably powerful, but it is limited in order to prevent ambiguity in current or future versions of the language." Its example: "a macro matcher like $i:expr [ , ] could in theory be accepted in Rust today, since [,] cannot be part of a legal expression and therefore the parse would always be unambiguous. However, because [ can start trailing expressions, [ is not a character which can safely be ruled out as coming after an expression. If [,] were accepted in a later version of Rust, this matcher would become ambiguous or would misparse, breaking working code." If new syntax made `a b` an expression one day, `$a:expr $b:expr` would change meaning; so only the tokens that will always end an expression may follow one.

The rules, from the Reference:

- "expr and stmt may only be followed by one of: =>, ,, or ;."
- "pat_param may only be followed by one of: =>, ,, =, |, if, or in."
- "pat may only be followed by one of: =>, ,, =, if, or in."
- "path and ty may only be followed by one of: =>, ,, =, |, ;, :, >, >>, [, {, as, where, or a macro variable of block fragment specifier."
- "vis may only be followed by one of: ,, an identifier other than a non-raw priv, any token that can begin a type, or a metavariable with a ident, ty, or path fragment specifier."
- "All other fragment specifiers have no restrictions." `ident`, `tt`, `literal`, `lifetime`, `block`, `item` and `meta` can be followed by anything: `$name:ident $t:ty` is fine where `$t:ty $name:ident` wasn't.

A metavariable at the end of the matcher has nothing after it, and needs no rule. To put a range in a call, `lo .. hi`, capture the bound before `..` as a `tt` or a `literal`; to put two expressions side by side, put a `,` or a `;` between them.

Two macros whose matchers keep the rules:

```console runnable
$ cat src/main.rs
macro_rules! assign {
    ($name:ident : $t:ty = $value:expr) => {
        let $name: $t = $value;
        println!("{}: {} = {:?}", stringify!($name), stringify!($t), $name);
    };
}

macro_rules! check {
    ($value:expr => $p:pat if $cond:expr) => {
        println!(
            "{} => {}: {}",
            stringify!($value),
            stringify!($p if $cond),
            matches!($value, $p if $cond)
        )
    };
}

fn main() {
    assign!(port: u16 = 8080);
    assign!(names: Vec<&str> = vec!["a", "b"]);
    check!(Some(7) => Some(n) if n > 5);
    check!(Some(2) => Some(n) if n > 5);
}
$ cargo run -q
port: u16 = 8080
names: Vec<&str> = ["a", "b"]
Some(7) => Some(n) if n > 5: true
Some(2) => Some(n) if n > 5: false
```

- `assign!(port: u16 = 8080)`: `$name:ident` is followed by `:`, which is fine, as anything is after an `ident`; `$t:ty` by `=`, allowed after a type; `$value:expr` is last. The call reads like the `let` it writes: `let port: u16 = 8080;`.
- `port: u16 = 8080` and `names: Vec<&str> = ["a", "b"]`: `stringify!` gave the name and the type as written; `{:?}` gave the value. `Vec<&str>` is one `ty`, with its `<` and `>`.
- `check!(Some(7) => Some(n) if n > 5)`: `$value:expr` followed by `=>`, and `$p:pat` by `if`, both allowed. The transcriber passes the pieces to `matches!`, std's macro that tells whether a value matches a pattern, `true` or `false`; it takes a guard after the pattern too.
- `Some(7) => Some(n) if n > 5: true` and `Some(2) => Some(n) if n > 5: false`: the pattern binds `n`, and the guard tests it. The `n` in the pattern and the `n` in the guard are the same variable because both came from the call; hygiene-and-scoping explains why that matters.
- `stringify!($p if $cond)` printed `Some(n) if n > 5`: a transcriber can mix metavariables and tokens anywhere, `stringify!`'s input included.

## `pat` and `pat_param`

```console runnable
$ cat src/main.rs
macro_rules! whole {
    ($p:pat) => {
        stringify!($p)
    };
}

macro_rules! split {
    ($first:pat_param | $($rest:pat_param)|+) => {
        concat!("first ", stringify!($first), ", then ", stringify!($($rest)|+))
    };
}

fn main() {
    println!("{}", whole!(1 | 2 | 3));
    println!("{}", split!(1 | 2 | 3));
}
$ cargo run -q
1 | 2 | 3
first 1, then 2 | 3
```

- `whole!(1 | 2 | 3)` printed `1 | 2 | 3`: `pat` took the whole or-pattern. The Reference: "Starting with the 2021 edition, pat fragment-specifiers match top-level or-patterns (that is, they accept Pattern)."
- `split!(1 | 2 | 3)` printed `first 1, then 2 | 3`. `pat_param` is "a PatternNoTopAlt", a pattern with no top-level `|`: `$first:pat_param` stopped before the first `|`. Then `$($rest:pat_param)|+` matched the rest, one or more patterns separated by `|`, which only works because `|` may follow a `pat_param`.
- `concat!`, from std: "Concatenates literals into a static string slice." At compile time, it joined four pieces: the two string literals, and the two `stringify!`s, the first pattern and the others.
- `|` inside a group is no problem for `pat`: `Some(1 | 2)` is one pattern either way. The difference is only at the top level.
- The name: `pat_param` is the kind of pattern a function parameter takes, where a top-level `|` isn't allowed. Before the 2021 edition, `pat` matched what `pat_param` does now; `pat_param` keeps that meaning for macros that need `|` after a pattern.

## `expr` in the 2024 edition

Two macros, the same but for the specifier: `expr` and `expr_2021`. Each has a catch-all rule after it:

```console runnable
$ cat src/main.rs
macro_rules! kind_2024 {
    ($e:expr) => {
        "expr"
    };
    ($($t:tt)*) => {
        "not an expr"
    };
}

macro_rules! kind_2021 {
    ($e:expr_2021) => {
        "expr_2021"
    };
    ($($t:tt)*) => {
        "not an expr_2021"
    };
}

fn main() {
    println!("_            {} / {}", kind_2024!(_), kind_2021!(_));
    println!(
        "const {{ 1 }}  {} / {}",
        kind_2024!(const { 1 }),
        kind_2021!(const { 1 })
    );
    println!("1 + 1        {} / {}", kind_2024!(1 + 1), kind_2021!(1 + 1));
}
$ cargo run -q
_            expr / not an expr_2021
const { 1 }  expr / not an expr_2021
1 + 1        expr / expr_2021
```

- `_` and `const { 1 }` are expressions to `expr`, and not to `expr_2021`: they went to the catch-all. `1 + 1` is an expression to both.
- `_` is the underscore expression, as in `_ = f();`, which throws a value away; `const { 1 }` is an inline const block, evaluated at compile time. The Reference: "Before the 2024 edition, expr fragment specifiers do not match UnderscoreExpression or ConstBlockExpression at the top level." And: "The expr_2021 fragment specifier exists to maintain backwards compatibility with editions before 2024."
- `cargo new` wrote `edition = "2024"` in `Cargo.toml`, so `expr` has the new meaning here.

Why the change waited for an edition, from the Edition Guide: in a macro with the rules `($e:expr)` then `(const $e:expr)`, "in the 2021 Edition, the macro will match the second rule. If earlier editions had changed expr to match the newly introduced const expressions, then it would match the first rule, which would be a breaking change." Moving a crate to 2024 with `cargo fix --edition` rewrites `expr` as `expr_2021`, to keep every macro as it was; "In most cases, you will likely want to keep the expr specifier instead, in order to support the new expressions."

## The matcher doesn't backtrack

`kind_2021!(_)` and `kind_2021!(const { 1 })` went to the catch-all, with no error: the matcher saw at the first token that no `expr_2021` starts there, and moved on to the next rule. But once a fragment has started, it must finish:

```console runnable
$ cat src/main.rs
macro_rules! dead_rule {
    ($e:expr) => {
        "an expression"
    };
    ($i:ident +) => {
        "an identifier and a plus"
    };
}

fn main() {
    let x = 1;
    println!("{}", dead_rule!(x));
    println!("{}", dead_rule!(x +));
}
$ cargo build
   Compiling fragments v0.1.0 (/home/learner/lab/fragments)
error: expected expression, found end of macro arguments
  --> src/main.rs:13:34
   |
 2 |     ($e:expr) => {
   |      ------- while parsing argument for this `expr` macro fragment
...
13 |     println!("{}", dead_rule!(x +));
   |                                  ^ expected expression

error: could not compile `fragments` (bin "fragments") due to 1 previous error
```

- `dead_rule!(x)` is fine: `x` is an expression.
- `dead_rule!(x +)`: "expected expression, found end of macro arguments", "while parsing argument for this `expr` macro fragment". `x` can start an expression, so the first rule's `$e:expr` started parsing; `x +` wants a right-hand side, and the input ended. That's an error, and the second rule, `($i:ident +)`, which would have fit, is never tried.
- The Little Book: "Once the parser begins consuming tokens for a metavariable, it cannot stop or backtrack." Its advice: "it is important in general that you write macro rules from most-specific to least-specific." With `($i:ident +)` first, both calls work.

It doesn't look ahead either:

```console runnable
$ cat src/main.rs
macro_rules! last_ident {
    ($($first:ident)* $last:ident) => {
        stringify!($last)
    };
}

fn main() {
    println!("{}", last_ident!(a b c));
}
$ cargo build
   Compiling fragments v0.1.0 (/home/learner/lab/fragments)
error: local ambiguity when calling macro `last_ident`: multiple parsing options: built-in NTs ident ('first') or ident ('last').
 --> src/main.rs:8:32
  |
8 |     println!("{}", last_ident!(a b c));
  |                                ^

error: could not compile `fragments` (bin "fragments") due to 1 previous error
```

- `$($first:ident)*` is a repetition of identifiers, and `$last:ident` one more. `a b c` could fit: `a` and `b` as `$first`, `c` as `$last`.
- "local ambiguity when calling macro `last_ident`: multiple parsing options: built-in NTs ident ('first') or ident ('last')." At `a`, the matcher can't tell whether it's another `$first` or the `$last` without looking at what comes after, and it doesn't. An NT, a nonterminal, is a fragment. The Reference: "When matching, no lookahead is performed; if the compiler cannot unambiguously determine how to parse the macro invocation one token at a time, then it is an error."
- The fix is a matcher that decides one token at a time: `($first:ident $($rest:ident)*)`, the single one first, or a separator the matcher can see.

## `meta`, `stmt` and doc comments

`meta` is usually written inside `#[…]`, so that the call looks like an attribute:

```console runnable
$ cat src/main.rs
macro_rules! attr {
    (#[$m:meta]) => {
        stringify!($m)
    };
}

fn main() {
    println!("{}", attr!(#[derive(Debug)]));
    println!("{}", attr!(#[cfg(test)]));
    println!(
        "{}",
        attr!(
            /// One line of docs.
        )
    );
}
$ cargo run -q
derive(Debug)
cfg(test)
doc = r" One line of docs."
```

- `derive(Debug)` and `cfg(test)`: what was inside the brackets.
- `doc = r" One line of docs."`: a doc comment matched `#[$m:meta]`. The Little Book: "Doc-Comments like /// ... and //! ... are actually syntax sugar for attributes! They desugar to #[doc="..."] and #![doc="..."] respectively, meaning you can match on them like with attributes!" The comment's text is a raw string, and keeps its leading space.

A macro that writes a statement twice:

```console runnable
$ cat src/main.rs
macro_rules! twice {
    ($s:stmt) => {
        $s
        $s
    };
}

fn main() {
    let mut v = Vec::new();
    twice!(v.push(v.len()));
    twice!(let n = v.len() * 10);
    println!("{v:?} {n}");
}
$ cargo run -q
warning: unused variable: `n`
  --> src/main.rs:11:16
   |
11 |     twice!(let n = v.len() * 10);
   |                ^ help: if this is intentional, prefix it with an underscore: `_n`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

[0, 1] 20
```

- `twice!(v.push(v.len()))` pushed `0`, then `1`: the statement ran twice, and `v.len()` was evaluated each time.
- `twice!(let n = v.len() * 10)` declared `n` twice. The second `let n` shadows the first, and the first `n` is never read: the warning "unused variable: `n`" is about it. Both `n`s point at the same place, the call.
- `[0, 1] 20`: `n` is `2 * 10`. The `n` declared in the macro is usable after it, in `main`: its name came from the call.

```console runnable
$ cargo expand main
    Checking fragments v0.1.0 (/home/learner/lab/fragments)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s

fn main() {
    let mut v = Vec::new();
    v.push(v.len());
    v.push(v.len());
    let n = v.len() * 10;
    let n = v.len() * 10;
    {
        ::std::io::_print(format_args!("{0:?} {1}\n", v, n));
    };
}
```

- Each statement is there twice, and each ends in `;`, though the transcriber had none and the `stmt` didn't capture one. The Little Book: "while the stmt fragment doesn't capture trailing semicolons, it still emits them when required".

## Picking a specifier

- A name you'll define, a struct, a function, a variable: `ident`.
- A value: `expr`. A type: `ty`. A pattern: `pat`, or `pat_param` when `|` comes after it.
- Something you'll pass to another macro that matches tokens, or something no specifier fits: `tt`.
- A literal, a number or a string, where an expression would be too much: `literal`. It can be followed by anything, where `expr` can't.
- Code the macro wraps whole: `block`, `item`, `stmt`.
- An attribute: `#[$m:meta]`. A visibility for an item the macro writes: `$v:vis`, which can be empty.

## Check yourself

```quiz
id: token-trees
question: "How many token trees is `foo(1, 2) + [3]`?"
options:
  - text: "Four: `foo`, `(1, 2)`, `+` and `[3]`"
    correct: true
  - text: "Nine, one per token"
    why: "A group in `()`, `[]` or `{}` is one tree, whatever is inside: `tt` took all of `[1, 2, 3]`."
  - text: "One: it's a single expression"
    why: "That's what an `expr` would take. `tt` takes one token or one group: `show!(tt 1 + 2)` left `+ 2` over."
explain: "Inside a group, the trees nest: `(1, 2)` holds `1`, `,` and `2`."
```

```quiz
id: ident-matches
question: "Which of `_`, `async` and `r#type` does `$x:ident` match?"
options:
  - text: "`async` and `r#type`, not `_`"
    correct: true
  - text: "None of them: they're all reserved"
    why: "`show!(ident async)` and `show!(ident r#type)` printed. `ident` takes keywords and raw identifiers."
  - text: "All three"
    why: "`show!(ident _)` failed: \"no rules expected reserved identifier `_`\"."
explain: "The Reference: \"an IDENTIFIER_OR_KEYWORD except _, RAW_IDENTIFIER, or $crate\"."
```

```quiz
id: forwarded
question: "`by_expr!($name:expr)` passes `$name` to `rgb!`, whose rule is `(red) => …`. Why does `by_expr!(red)` fail?"
options:
  - text: "`rgb!` gets an already parsed `expr`, which can't be compared with the token `red`; a `tt` or `ident` capture would pass the token"
    correct: true
  - text: "`red` isn't an expression"
    why: "It is, a path: `by_expr!` matched it. The error came from `rgb!`: \"no rules expected `expr` metavariable\"."
  - text: "Macros can't call other macros"
    why: "`by_tt!(red)` called `rgb!` and printed `(255, 0, 0)`."
explain: "\"captured metavariables except for `:tt`, `:ident` and `:lifetime` cannot be compared to other tokens\"."
```

```quiz
id: follow-set
question: "Which of these matchers is rejected when the macro is defined?"
options:
  - text: "`($lo:expr .. $hi:expr)`"
    correct: true
  - text: "`($a:expr; $b:expr)`"
    why: "`;` is one of the three tokens allowed after an `expr`: `=>`, `,` and `;`."
  - text: "`($name:ident $t:ty)`"
    why: "Anything may follow an `ident`. It's `$t:ty $name:ident` that's rejected."
explain: "Only tokens that will always end an expression may follow one, so new syntax can't change what a matcher means. `$lo:tt ..` would be fine."
```

```quiz
id: pat-or
question: "`($p:pat | $q:pat)` is rejected. Why, and what does rustc suggest?"
options:
  - text: "`pat` takes `|` itself, as part of an or-pattern, so `|` can't follow it; rustc suggests `pat_param`, which stops before a top-level `|`"
    correct: true
  - text: "`|` can't appear in a matcher"
    why: "It can, as a literal token, after a fragment that allows it: `$first:pat_param | …` worked."
  - text: "Two patterns can't be captured by one rule"
    why: "A rule can capture any number of metavariables. The error is about the `|`: \"not allowed after `pat` fragments\"."
explain: "`whole!(1 | 2 | 3)` showed `pat` taking all three alternatives."
```

```quiz
id: no-backtrack
question: "A macro has the rules `($e:expr) => …` then `($i:ident +) => …`. What does `m!(x +)` do?"
options:
  - text: "It fails to compile: `$e:expr` starts parsing `x +`, runs out of input, and the second rule is never tried"
    correct: true
  - text: "The first rule fails, and the second matches"
    why: "That's what you'd expect, but once a fragment has started, it must finish: \"expected expression, found end of macro arguments\"."
  - text: "The first rule matches `x`, and `+` is ignored"
    why: "A rule must use up the whole input; and here the error comes before that, inside the `expr`."
explain: "Put the specific rule first: `($i:ident +)`, then `($e:expr)`."
```

```quiz
id: edition-expr
question: "In a crate with `edition = \"2024\"`, which input does `$e:expr` match that `$e:expr_2021` doesn't?"
options:
  - text: "`_` and `const { 1 }`"
    correct: true
  - text: "`1 + 1`"
    why: "Both matched it: `1 + 1        expr / expr_2021`."
  - text: "Nothing: `expr_2021` is another name for `expr`"
    why: "`kind_2021!(_)` printed \"not an expr_2021\", where `kind_2024!(_)` printed \"expr\"."
explain: "`cargo fix --edition` rewrites `expr` as `expr_2021` so old macros keep their meaning; most can go back to `expr`."
```

```quiz
id: stmt-twice
question: "`twice!(let n = v.len() * 10)` writes `$s` twice. Why the warning \"unused variable: `n`\"?"
options:
  - text: "There are two `let n`s; the second shadows the first before anything reads it"
    correct: true
  - text: "Variables declared in a macro can't be used outside it"
    why: "`main` printed `n` after the call: `20`. The name came from the call."
  - text: "`stmt` drops the variable's value"
    why: "The expansion shows both statements whole: `let n = v.len() * 10;`, twice."
explain: "Each `$s` is a full statement, and the expansion gave each its `;`."
```

```command
id: fix-edition
question: Run the automatic migration to the next edition, which also rewrites each `expr` specifier as `expr_2021`.
accept: [cargo fix --edition]
pattern: '^cargo fix --edition$'
placeholder: cargo fix …
```

## Practice

```task
id: assert-matches
title: A pattern, not a token
goal: |
  `~/lab/assert-matches` is a library with `assert_matches!(value, pattern)`, which panics when the value doesn't match the pattern, and says so: `` assertion failed: `None` does not match `Some(_)` ``. It captures the pattern as a `tt`, so it only works for patterns of one token, `_` or `3`.

  Make it take any pattern, and a guard:

  - `assert_matches!(Some(3), Some(_))` and `assert_matches!(2, 1 | 2)` pass;
  - `assert_matches!(None::<i32>, Some(_))` panics with `` assertion failed: `None` does not match `Some(_)` ``;
  - `assert_matches!(Some(3), Some(n) if n > 2)` passes, and `assert_matches!(Some(1), Some(n) if n > 2)` panics with `` assertion failed: `Some(1)` does not match `Some(n) if n > 2` ``.

  Keep the message as it is: the value with `{:?}`, then the pattern, and the guard if there is one, with `stringify!`.
hints:
  - "`Some(_)` is two token trees, `Some` and `(_)`: `$p:tt` takes `Some` and leaves the rest. `$p:pat` takes a whole pattern, `|` included."
  - "The guard needs a second rule, `($e:expr, $p:pat if $guard:expr)`: `if` may follow a `pat`. In its `match`, the arm is `$p if $guard => {}`."
  - "`stringify!($p if $guard)` gives `Some(n) if n > 2`."
folder: /home/learner/lab/assert-matches
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/assert-matches/Cargo.toml ]; then
    pkg /home/learner/lab/assert-matches
    cat > /home/learner/lab/assert-matches/src/lib.rs <<'RS'
  /// Panics unless `$e` matches the pattern `$p`, naming both.
  #[macro_export]
  macro_rules! assert_matches {
      ($e:expr, $p:tt) => {
          match $e {
              $p => {}
              other => panic!(
                  "assertion failed: `{:?}` does not match `{}`",
                  other,
                  stringify!($p)
              ),
          }
      };
  }
  RS
  fi
checks:
  - name: Any pattern matches, and a mismatch panics with the message
    run: |
      sy-test /home/learner/lab/assert-matches <<'RS'
      use assert_matches::assert_matches;

      #[test]
      fn matches() {
          assert_matches!(Some(3), Some(_));
          assert_matches!(2, 1 | 2);
          assert_matches!(Ok::<u8, ()>(7), Ok(1..=9));
      }

      #[test]
      #[should_panic(expected = "assertion failed: `None` does not match `Some(_)`")]
      fn mismatch() {
          assert_matches!(None::<i32>, Some(_));
      }

      #[test]
      fn guard() {
          assert_matches!(Some(3), Some(n) if n > 2);
      }

      #[test]
      #[should_panic(expected = "assertion failed: `Some(1)` does not match `Some(n) if n > 2`")]
      fn guard_fails() {
          assert_matches!(Some(1), Some(n) if n > 2);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/assert-matches
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/assert-matches
  cat > src/lib.rs <<'RS'
  /// Panics unless `$e` matches the pattern `$p`, and the guard if there is one, naming both.
  #[macro_export]
  macro_rules! assert_matches {
      ($e:expr, $p:pat) => {
          match $e {
              $p => {}
              other => panic!(
                  "assertion failed: `{:?}` does not match `{}`",
                  other,
                  stringify!($p)
              ),
          }
      };
      ($e:expr, $p:pat if $guard:expr) => {
          match $e {
              $p if $guard => {}
              other => panic!(
                  "assertion failed: `{:?}` does not match `{}`",
                  other,
                  stringify!($p if $guard)
              ),
          }
      };
  }
  RS
  cargo build
```

```task
id: clamp-range
title: What may follow
goal: |
  `~/lab/clamp` is meant to have `clamp!(x, lo ..= hi)`, which gives `x` if it's in `lo ..= hi`, else the nearer bound: `clamp!(15, 0 ..= 10)` is 10. The crate doesn't compile.

  Make it compile, with the call written the same way:

  - `clamp!(15, 0 ..= 10)` is 10, `clamp!(-3, 0 ..= 10)` is 0, and `clamp!(1.5, 0.0 ..= 1.0)` is 1.0;
  - the low bound can be a number, a variable, or an expression in parentheses: `clamp!(1, low ..= 9)`, `clamp!(5, (2 * 10) ..= 30)`;
  - the high bound can be any expression: `clamp!(99, 0 ..= 10 * 5)` is 50.

  Don't change what the macro computes.
hints:
  - "Read the error: `$lo:expr` is followed by `..=`, and only `=>`, `,` and `;` may follow an `expr`."
  - "Any token may follow a `tt`. A number, a name, and a group in parentheses are each one token tree."
  - "`$hi` is last in the matcher, with nothing after it: it can stay an `expr`."
folder: /home/learner/lab/clamp
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/clamp/Cargo.toml ]; then
    pkg /home/learner/lab/clamp
    cat > /home/learner/lab/clamp/src/lib.rs <<'RS'
  /// `$x` if it's in `$lo ..= $hi`, else the bound nearer to it. Each is evaluated once.
  #[macro_export]
  macro_rules! clamp {
      ($x:expr, $lo:expr ..= $hi:expr) => {{
          let (x, lo, hi) = ($x, $lo, $hi);
          if x < lo {
              lo
          } else if x > hi {
              hi
          } else {
              x
          }
      }};
  }
  RS
  fi
checks:
  - name: clamp! compiles, and clamps
    run: |
      sy-test /home/learner/lab/clamp <<'RS'
      use clamp::clamp;

      #[test]
      fn numbers() {
          assert_eq!(clamp!(15, 0 ..= 10), 10);
          assert_eq!(clamp!(-3, 0 ..= 10), 0);
          assert_eq!(clamp!(4, 0 ..= 10), 4);
          assert_eq!(clamp!(1.5, 0.0 ..= 1.0), 1.0);
      }

      #[test]
      fn bounds() {
          let low = 2;
          assert_eq!(clamp!(1, low ..= 9), 2);
          assert_eq!(clamp!(5, (2 * 10) ..= 30), 20);
          assert_eq!(clamp!(99, 0 ..= 10 * 5), 50);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/clamp
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/clamp
  sed -i 's/(\$x:expr, \$lo:expr ..= \$hi:expr)/($x:expr, $lo:tt ..= $hi:expr)/' src/lib.rs
  cargo build
```

```task
id: forward-color
title: Pass the token on
goal: |
  `~/lab/colors` has two macros. `rgb!(red)` gives a colour this crate knows by name, as a `(u8, u8, u8)`. `hex!` writes a colour as `#rrggbb`: `hex!(255, 128, 0)` is `"#ff8000"`, and that works. `hex!(red)` is meant to look the name up with `rgb!` and give `"#ff0000"`, and it doesn't compile.

  Fix `hex!`, so that:

  - `hex!(red)` is `"#ff0000"`, `hex!(green)` `"#008000"` and `hex!(white)` `"#ffffff"`;
  - `hex!(255, 128, 0)` is still `"#ff8000"`, and `hex!(level, level, level)`, with `level` a `u8` variable, still works.

  Don't change `rgb!`. The tests import both macros, `use colors::{hex, rgb};`: `hex!`'s expansion calls `rgb!`, by name, where `hex!` is called.
hints:
  - "The error is at `rgb!($name)`: \"no rules expected `expr` metavariable\". `rgb!` got an opaque expression, not the token `red`."
  - "Capture the name with a specifier that passes the token on as it is: `tt` or `ident`."
folder: /home/learner/lab/colors
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/colors/Cargo.toml ]; then
    pkg /home/learner/lab/colors
    cat > /home/learner/lab/colors/src/lib.rs <<'RS'
  /// The red, green and blue of a colour this crate knows by name.
  #[macro_export]
  macro_rules! rgb {
      (red) => {
          (255u8, 0u8, 0u8)
      };
      (green) => {
          (0u8, 128u8, 0u8)
      };
      (blue) => {
          (0u8, 0u8, 255u8)
      };
      (white) => {
          (255u8, 255u8, 255u8)
      };
  }

  /// A colour as `#rrggbb`: three numbers, or a name `rgb!` knows.
  #[macro_export]
  macro_rules! hex {
      ($r:expr, $g:expr, $b:expr) => {
          format!("#{:02x}{:02x}{:02x}", $r, $g, $b)
      };
      ($name:expr) => {{
          let (r, g, b) = rgb!($name);
          hex!(r, g, b)
      }};
  }
  RS
  fi
checks:
  - name: hex! takes a name or three numbers
    run: |
      sy-test /home/learner/lab/colors <<'RS'
      use colors::{hex, rgb};

      #[test]
      fn names() {
          assert_eq!(hex!(red), "#ff0000");
          assert_eq!(hex!(green), "#008000");
          assert_eq!(hex!(white), "#ffffff");
          assert_eq!(rgb!(blue), (0, 0, 255));
      }

      #[test]
      fn numbers() {
          assert_eq!(hex!(255, 128, 0), "#ff8000");
          let level = 16u8;
          assert_eq!(hex!(level, level, level), "#101010");
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/colors
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/colors
  sed -i 's/(\$name:expr) => {{/($name:tt) => {{/' src/lib.rs
  cargo build
```
