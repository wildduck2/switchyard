---
id: precedence-and-recursion
title: "Precedence and recursion"
summary: "`level = error or level = warn and bytes > 500` has two readings, and the parser decides which one. This lesson adds `or` and brackets to the filter language and builds the tree that says what binds to what: a function per level of precedence, why the grammar as a book writes it recurses forever, what associativity is and where it comes from, the input that overflows the stack, and the same grammar again as a table of binding powers."
minutes: 55
objectives:
  - "Say what a precedence level is, and what a parser with only one of them produces"
  - "Write a function per level, and read the tree it gives back"
  - "Say where left and right associativity come from in a recursive-descent parser"
  - "Recognise left recursion, and know what it does when you run it"
  - "Know the input that overflows a recursive-descent parser's stack, and what a parser does about it"
  - "Write the same grammar as a Pratt parser: one function and a table of binding powers"
sources:
  - title: "The Rust reference, expression precedence"
    url: https://doc.rust-lang.org/reference/expressions.html#expression-precedence
  - title: "std, Box"
    url: https://doc.rust-lang.org/std/boxed/struct.Box.html
  - title: "The Rust reference, recursive types"
    url: https://doc.rust-lang.org/reference/types.html#recursive-types
  - title: "rustc, the unconditional_recursion lint"
    url: https://doc.rust-lang.org/rustc/lints/listing/warn-by-default.html#unconditional-recursion
resources:
  - title: "Matklad, Simple but Powerful Pratt Parsing"
    url: https://matklad.github.io/2020/04/13/simple-but-powerful-pratt-parsing.html
    kind: article
    note: "The clearest explanation of binding powers there is, by one of rust-analyzer's authors, in Rust."
  - title: "Crafting Interpreters, Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
    kind: book
    note: "The same layered grammar built one precedence level at a time, with the reasoning for each level written out."
  - title: "rustc, how deep recursion is handled"
    url: https://github.com/rust-lang/rust/blob/master/compiler/rustc_parse/src/parser/mod.rs
    kind: reference
    note: "The compiler's own parser, where the recursion limit and the token cursor live; worth a search for `recursion` to see what a production parser does about the last section of this lesson."
---

## Two readings of one filter

`level = error or level = warn and bytes > 500` can mean two things. Either it keeps every error, plus the big warnings — or it keeps the big errors and the big warnings. The words are the same; what differs is which operator takes its neighbours first, and that is entirely the parser's decision.

Everybody has an opinion about this one already: `and` binds tighter than `or`, the same way multiplication binds tighter than addition. That opinion is what the word precedence means, and a parser has to have it written into its shape, because there is nowhere else to put it.

```console runnable
$ cargo new prec
    Creating binary (application) `prec` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo run -q
Hello, world!
```

## One level, and what it gives

Here is the parser that has no opinion: comparisons joined by whatever operator comes next, left to right.

```console runnable
$ cat src/main.rs
//! prec: one level of grammar, and the tree it gives.

/// The input, cut into pieces: this lesson is about what happens after the lexer, so the lexer
/// is three lines and the language loses its quoted strings for the length of this file.
fn lex(input: &str) -> Vec<String> {
    let spaced = input
        .replace('(', " ( ")
        .replace(')', " ) ")
        .replace('=', " = ");
    spaced.split_whitespace().map(str::to_string).collect()
}

/// A filter, as a tree.
#[derive(Debug, Clone, PartialEq)]
enum Expr {
    Cmp(String, String),
    And(Box<Expr>, Box<Expr>),
    Or(Box<Expr>, Box<Expr>),
}

/// The tree, written out with its brackets showing.
fn show(e: &Expr) -> String {
    match e {
        Expr::Cmp(f, v) => format!("{f}={v}"),
        Expr::And(a, b) => format!("(and {} {})", show(a), show(b)),
        Expr::Or(a, b) => format!("(or {} {})", show(a), show(b)),
    }
}

/// Comparisons joined by and and or, left to right, with neither holding on harder.
fn parse(tokens: &[String]) -> Expr {
    let mut left = Expr::Cmp(tokens[0].clone(), tokens[2].clone());
    let mut i = 3;
    while i < tokens.len() {
        let right = Expr::Cmp(tokens[i + 1].clone(), tokens[i + 3].clone());
        left = match tokens[i].as_str() {
            "and" => Expr::And(Box::new(left), Box::new(right)),
            _ => Expr::Or(Box::new(left), Box::new(right)),
        };
        i += 4;
    }
    left
}

fn main() {
    for input in [
        "level = error and bytes = 900",
        "level = error or level = warn",
        "level = error or level = warn and bytes = 900",
    ] {
        println!("{input}");
        println!("  {}", show(&parse(&lex(input))));
    }
}
$ cargo run -q
level = error and bytes = 900
  (and level=error bytes=900)
level = error or level = warn
  (or level=error level=warn)
level = error or level = warn and bytes = 900
  (and (or level=error level=warn) bytes=900)
```

The first two are right because there is only one operator in them. The third is wrong: it read `or` first and then handed the result to `and`, giving `(and (or level=error level=warn) bytes=900)` — the big errors and the big warnings, which is not what anybody who wrote that line meant.

Note what the tree is made of. `Expr::And` holds two `Box<Expr>` rather than two `Expr`, because a type cannot contain itself: the size of an `Expr` would have to include the size of an `Expr`. `Box` makes that a pointer, which has a size, and [[smart-pointers]] is where that story is told in full.

## A function per level

The fix is not a special case. It is the shape of the parser:

```console runnable
$ cat src/main.rs
//! prec: a level of grammar per level of precedence.

fn lex(input: &str) -> Vec<String> {
    let spaced = input
        .replace('(', " ( ")
        .replace(')', " ) ")
        .replace('=', " = ");
    spaced.split_whitespace().map(str::to_string).collect()
}

#[derive(Debug, Clone, PartialEq)]
enum Expr {
    Cmp(String, String),
    And(Box<Expr>, Box<Expr>),
    Or(Box<Expr>, Box<Expr>),
}

fn show(e: &Expr) -> String {
    match e {
        Expr::Cmp(f, v) => format!("{f}={v}"),
        Expr::And(a, b) => format!("(and {} {})", show(a), show(b)),
        Expr::Or(a, b) => format!("(or {} {})", show(a), show(b)),
    }
}

/// The tokens, and how far through them the parser is.
struct P {
    t: Vec<String>,
    i: usize,
}

impl P {
    /// The token the parser is looking at, or an empty string past the end.
    fn peek(&self) -> &str {
        self.t.get(self.i).map_or("", String::as_str)
    }

    /// The token the parser is looking at, and a step forward.
    fn bump(&mut self) -> String {
        let s = self.peek().to_string();
        self.i += 1;
        s
    }

    /// and-expressions joined by or: the loosest level, so the outermost one.
    fn or(&mut self) -> Expr {
        let mut left = self.and();
        while self.peek() == "or" {
            self.bump();
            let right = self.and();
            left = Expr::Or(Box::new(left), Box::new(right));
        }
        left
    }

    /// comparisons joined by and: tighter than or, so further in.
    fn and(&mut self) -> Expr {
        let mut left = self.primary();
        while self.peek() == "and" {
            self.bump();
            let right = self.primary();
            left = Expr::And(Box::new(left), Box::new(right));
        }
        left
    }

    /// A comparison, or a whole expression in brackets.
    fn primary(&mut self) -> Expr {
        if self.peek() == "(" {
            self.bump();
            let inside = self.or();
            self.bump();
            return inside;
        }
        let field = self.bump();
        self.bump();
        let value = self.bump();
        Expr::Cmp(field, value)
    }
}

fn main() {
    for input in [
        "level = error or level = warn and bytes = 900",
        "level = error and bytes = 900 or level = warn",
        "( level = error or level = warn ) and bytes = 900",
        "level = error and level = warn and level = info",
        "level = error or level = warn or level = info",
    ] {
        let mut p = P {
            t: lex(input),
            i: 0,
        };
        println!("{input}");
        println!("  {}", show(&p.or()));
    }
}
$ cargo run -q
level = error or level = warn and bytes = 900
  (or level=error (and level=warn bytes=900))
level = error and bytes = 900 or level = warn
  (or (and level=error bytes=900) level=warn)
( level = error or level = warn ) and bytes = 900
  (and (or level=error level=warn) bytes=900)
level = error and level = warn and level = info
  (and (and level=error level=warn) level=info)
level = error or level = warn or level = info
  (or (or level=error level=warn) level=info)
```

`or` runs `and` and then looks for the word `or`; `and` runs `primary` and then looks for the word `and`; `primary` is a comparison, or a bracket with a whole expression inside it. Three functions, one per level of precedence, each one calling the level tighter than itself.

That is the whole technique, and every reading in the output follows from it. The looser operator is further out in the tree, because its function is further out in the call stack. The brackets escape the order entirely: `primary` starts again at the top, which is why `( level = error or level = warn ) and bytes = 900` gives the tree the one-level parser gave by accident.

The last two lines are associativity, and it is worth seeing where it comes from. `a and b and c` gives `(and (and a b) c)` — left associative — because the function loops: it keeps the tree it has built so far in `left` and hangs each new right-hand side off it. Writing the same rule as recursion on the right instead of a loop would give `(and a (and b c))`, which for `and` and `or` makes no difference to the answer, and for an operator like subtraction makes all the difference in the world.

## The grammar a book writes

A grammar book writes that `or` rule like this: an or-expression is an or-expression, the word `or`, and an and-expression. Written as a function, straight down:

```console runnable
$ cat src/main.rs
//! prec: the grammar written the way a book writes it.

struct P {
    t: Vec<String>,
    i: usize,
}

impl P {
    fn peek(&self) -> &str {
        self.t.get(self.i).map_or("", String::as_str)
    }

    fn bump(&mut self) -> String {
        let s = self.peek().to_string();
        self.i += 1;
        s
    }

    /// or := or "or" cmp | cmp, counting the comparisons it joined
    fn or(&mut self) -> usize {
        let left = self.or();
        if self.peek() == "or" {
            self.bump();
            self.cmp();
            return left + 1;
        }
        left
    }

    fn cmp(&mut self) -> usize {
        self.bump();
        1
    }
}

fn main() {
    let mut p = P {
        t: "a or b".split_whitespace().map(str::to_string).collect(),
        i: 0,
    };
    println!("{} comparisons", p.or());
}
$ cargo run -q; echo "exit $?"
warning: function cannot return without recursing
  --> src/main.rs:20:5
   |
20 |     fn or(&mut self) -> usize {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^ cannot return without recursing
21 |         let left = self.or();
   |                    --------- recursive call site
   |
   = help: a `loop` may express intention better if this is on purpose
   = note: `#[warn(unconditional_recursion)]` on by default


thread 'main' (246804) has overflowed its stack
fatal runtime error: stack overflow, aborting
Aborted
exit 134
```

The compiler sees it coming — `function cannot return without recursing`, a warning that exists for exactly this mistake — and running it does what the warning says: the first thing `or` does is call `or`, which calls `or`, until the stack runs out and the process is killed.

This is left recursion, and it is the one thing a recursive-descent parser cannot have. The rule is mechanical: a rule whose first step is itself has to be rewritten as a loop, which is what the layered parser above already is. `or := and ("or" and)*` is the same language as `or := or "or" and | and`, and it is the one that runs.

## Recursion has a floor

The layered parser is honest recursion rather than infinite recursion, but recursion has a limit anyway, and the input that finds it is easy to write:

```console runnable
$ cat src/main.rs
//! prec: brackets all the way down.

fn lex(input: &str) -> Vec<String> {
    let spaced = input
        .replace('(', " ( ")
        .replace(')', " ) ")
        .replace('=', " = ");
    spaced.split_whitespace().map(str::to_string).collect()
}

struct P {
    t: Vec<String>,
    i: usize,
}

impl P {
    fn peek(&self) -> &str {
        self.t.get(self.i).map_or("", String::as_str)
    }

    fn bump(&mut self) -> String {
        let s = self.peek().to_string();
        self.i += 1;
        s
    }

    /// A comparison, or a whole expression in brackets.
    fn primary(&mut self) -> usize {
        if self.peek() == "(" {
            self.bump();
            let inside = self.primary();
            self.bump();
            return inside + 1;
        }
        self.bump();
        self.bump();
        self.bump();
        0
    }
}

fn main() {
    for depth in [10usize, 1000, 100_000] {
        let input = format!("{}level = error{}", "(".repeat(depth), ")".repeat(depth));
        let mut p = P {
            t: lex(&input),
            i: 0,
        };
        println!("{depth} brackets deep: {} levels parsed", p.primary());
    }
}
$ cargo run -q; echo "exit $?"
10 brackets deep: 10 levels parsed
1000 brackets deep: 1000 levels parsed

thread 'main' (246861) has overflowed its stack
fatal runtime error: stack overflow, aborting
Aborted
exit 134
```

A thousand brackets is fine. A hundred thousand is a stack overflow — the same abort as before, from a parser with nothing wrong with it, because `primary` calls `or` calls `and` calls `primary` and each round is a few hundred bytes of stack.

For a filter typed by a person this will never happen. For a filter arriving over a network it is a denial of service in one line of input, which is why every real parser counts its depth and refuses past some limit: rustc has a recursion limit, serde_json has one, and the message they print is a sentence rather than a crash. That is this lesson's second task.

## The same thing as a table

A function per level is clear and it does not scale: an expression language with twelve levels is twelve functions, and adding a thirteenth in the middle means editing two of them. The alternative is to keep one function and put the levels in a table:

```console runnable
$ cat src/main.rs
//! prec: the two levels as a table instead of two functions.

fn lex(input: &str) -> Vec<String> {
    let spaced = input
        .replace('(', " ( ")
        .replace(')', " ) ")
        .replace('=', " = ");
    spaced.split_whitespace().map(str::to_string).collect()
}

#[derive(Debug, Clone, PartialEq)]
enum Expr {
    Cmp(String, String),
    Join(String, Box<Expr>, Box<Expr>),
}

fn show(e: &Expr) -> String {
    match e {
        Expr::Cmp(f, v) => format!("{f}={v}"),
        Expr::Join(op, a, b) => format!("({op} {} {})", show(a), show(b)),
    }
}

/// How tightly each operator holds on to what is beside it.
fn power(op: &str) -> Option<u8> {
    match op {
        "or" => Some(1),
        "and" => Some(2),
        _ => None,
    }
}

struct P {
    t: Vec<String>,
    i: usize,
}

impl P {
    fn peek(&self) -> &str {
        self.t.get(self.i).map_or("", String::as_str)
    }

    fn bump(&mut self) -> String {
        let s = self.peek().to_string();
        self.i += 1;
        s
    }

    /// Everything from here that holds on at least as tightly as min.
    fn expr(&mut self, min: u8) -> Expr {
        let mut left = self.primary();
        while let Some(p) = power(self.peek()) {
            if p < min {
                break;
            }
            let op = self.bump();
            let right = self.expr(p + 1);
            left = Expr::Join(op, Box::new(left), Box::new(right));
        }
        left
    }

    fn primary(&mut self) -> Expr {
        if self.peek() == "(" {
            self.bump();
            let inside = self.expr(0);
            self.bump();
            return inside;
        }
        let field = self.bump();
        self.bump();
        let value = self.bump();
        Expr::Cmp(field, value)
    }
}

fn main() {
    for input in [
        "level = error or level = warn and bytes = 900",
        "level = error and bytes = 900 or level = warn",
        "( level = error or level = warn ) and bytes = 900",
        "level = error or level = warn or level = info",
    ] {
        let mut p = P {
            t: lex(input),
            i: 0,
        };
        println!("{input}");
        println!("  {}", show(&p.expr(0)));
    }
}
$ cargo run -q
level = error or level = warn and bytes = 900
  (or level=error (and level=warn bytes=900))
level = error and bytes = 900 or level = warn
  (or (and level=error bytes=900) level=warn)
( level = error or level = warn ) and bytes = 900
  (and (or level=error level=warn) bytes=900)
level = error or level = warn or level = info
  (or (or level=error level=warn) level=info)
```

`power` says how tightly each operator holds on. `expr(min)` parses something, then keeps taking operators as long as they hold at least as tightly as `min`, and recurses with `p + 1` for the right-hand side — which is what makes it left associative, because an operator of the same power is refused on the way down and picked up by the loop instead. Recursing with `p` rather than `p + 1` makes the same parser right associative, and that single character is the whole of the difference.

This is Pratt parsing, and the trees it produces here are identical to the layered parser's. What it buys is the table: a new operator is a row, with no new function and no editing of the ones that already work. It is how rust-analyzer, rustc and most hand-written expression parsers do it.

## The program

```console runnable
$ cat src/main.rs
//! prec: the filter language with or and brackets in it, and a tree to prove where they bind.
use std::collections::BTreeMap;

/// The input, cut into pieces: this lesson is about what happens after the lexer, so the lexer
/// is five lines and the language loses its quoted strings for the length of this file.
fn lex(input: &str) -> Vec<String> {
    let spaced = input
        .replace('(', " ( ")
        .replace(')', " ) ")
        .replace('=', " = ")
        .replace('>', " > ")
        .replace('<', " < ");
    spaced.split_whitespace().map(str::to_string).collect()
}

/// A filter, as a tree.
#[derive(Debug, Clone, PartialEq)]
enum Expr {
    Cmp {
        field: String,
        op: String,
        value: String,
    },
    And(Box<Expr>, Box<Expr>),
    Or(Box<Expr>, Box<Expr>),
}

/// The tree, written out with its brackets showing.
fn show(e: &Expr) -> String {
    match e {
        Expr::Cmp { field, op, value } => format!("{field}{op}{value}"),
        Expr::And(a, b) => format!("(and {} {})", show(a), show(b)),
        Expr::Or(a, b) => format!("(or {} {})", show(a), show(b)),
    }
}

/// The tokens, and how far through them the parser is.
struct P {
    t: Vec<String>,
    i: usize,
}

impl P {
    /// The token the parser is looking at, or an empty string past the end.
    fn peek(&self) -> &str {
        self.t.get(self.i).map_or("", String::as_str)
    }

    /// The token the parser is looking at, and a step forward.
    fn bump(&mut self) -> String {
        let s = self.peek().to_string();
        self.i += 1;
        s
    }

    /// and-expressions joined by or: the loosest level, so the outermost one.
    fn or(&mut self) -> Result<Expr, String> {
        let mut left = self.and()?;
        while self.peek() == "or" {
            self.bump();
            let right = self.and()?;
            left = Expr::Or(Box::new(left), Box::new(right));
        }
        Ok(left)
    }

    /// comparisons joined by and: tighter than or, so further in.
    fn and(&mut self) -> Result<Expr, String> {
        let mut left = self.primary()?;
        while self.peek() == "and" {
            self.bump();
            let right = self.primary()?;
            left = Expr::And(Box::new(left), Box::new(right));
        }
        Ok(left)
    }

    /// A comparison, or a whole expression in brackets.
    fn primary(&mut self) -> Result<Expr, String> {
        if self.peek() == "(" {
            self.bump();
            let inside = self.or()?;
            if self.peek() == ")" {
                self.bump();
                return Ok(inside);
            }
            return Err("a ( is never closed".to_string());
        }
        self.cmp()
    }

    /// field op value.
    fn cmp(&mut self) -> Result<Expr, String> {
        let field = self.bump();
        if field.is_empty() {
            return Err("the filter ends where a comparison should start".to_string());
        }
        let op = self.bump();
        if op != "=" && op != ">" && op != "<" {
            return Err(format!("{field} needs =, > or < after it"));
        }
        let value = self.bump();
        if value.is_empty() {
            return Err("a comparison ends with a value".to_string());
        }
        Ok(Expr::Cmp { field, op, value })
    }
}

/// The whole input, with nothing left over.
fn parse(input: &str) -> Result<Expr, String> {
    let mut p = P {
        t: lex(input),
        i: 0,
    };
    let e = p.or()?;
    if p.peek().is_empty() {
        Ok(e)
    } else {
        Err(format!("{} is not and or or", p.peek()))
    }
}

/// The text of a field, read as a number, if it is one.
fn num(s: &str) -> Option<i64> {
    s.parse().ok()
}

/// Whether the record satisfies the filter.
fn eval(e: &Expr, record: &BTreeMap<String, String>) -> bool {
    match e {
        Expr::And(a, b) => eval(a, record) && eval(b, record),
        Expr::Or(a, b) => eval(a, record) || eval(b, record),
        Expr::Cmp { field, op, value } => {
            let Some(have) = record.get(field) else {
                return false;
            };
            match op.as_str() {
                "=" => have == value,
                ">" => num(have).zip(num(value)).is_some_and(|(h, v)| h > v),
                _ => num(have).zip(num(value)).is_some_and(|(h, v)| h < v),
            }
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some((source, pairs)) = args.split_first() else {
        println!("usage: prec EXPR [FIELD=VALUE...]");
        return;
    };
    let expr = match parse(source) {
        Ok(e) => e,
        Err(message) => {
            println!("{message}");
            return;
        }
    };
    if pairs.is_empty() {
        println!("{}", show(&expr));
        return;
    }
    let mut record = BTreeMap::new();
    for pair in pairs {
        if let Some((name, value)) = pair.split_once('=') {
            record.insert(name.to_string(), value.to_string());
        }
    }
    let kept = if eval(&expr, &record) { "keep" } else { "drop" };
    println!("{kept}");
}
$ cargo run -q -- "level = error and bytes > 500"
(and level=error bytes>500)
$ cargo run -q -- 'level = error or level = warn and bytes > 500'
(or level=error (and level=warn bytes>500))
$ cargo run -q -- '( level = error or level = warn ) and bytes > 500'
(and (or level=error level=warn) bytes>500)
$ cargo run -q -- 'level = error or level = warn and bytes > 500' level=error bytes=100
keep
$ cargo run -q -- '( level = error or level = warn ) and bytes > 500' level=error bytes=100
drop
$ cargo run -q -- 'level = error and ( bytes > 500'
a ( is never closed
$ cargo run -q -- 'level = error and'
the filter ends where a comparison should start
```

`or`, `and`, `primary` and `cmp`, the tree printed when no record is given, and `keep` or `drop` when one is. The two runs with a record are the two readings from the top of this lesson, told apart at last: with `level=error bytes=100`, the filter as written keeps the record and the bracketed version drops it.

```quiz
id: where-precedence-lives
question: "In a recursive-descent parser, where is it written that `and` binds tighter than `or`?"
options:
  - text: "In the call order: the function for `or` calls the function for `and`, so `and` is further in"
    correct: true
  - text: "In a precedence number attached to each token by the lexer"
    correct: false
  - text: "In the order the operators are tried inside a single `match`"
    correct: false
  - text: "Nowhere: the tree is flat and precedence is applied when it is evaluated"
    correct: false
explain: "The grammar's shape is the precedence table. A level that calls another level is looser than it, which is why adding a level means adding a function between two others — and why a parser with one level has no precedence at all."
```

```quiz
id: left-recursion
question: "`fn or(&mut self) { let left = self.or(); ... }` compiles with a warning. What does it do?"
options:
  - text: "Calls itself with the input untouched until the stack overflows and the process is killed"
    correct: true
  - text: "Loops until the input is exhausted, then returns"
    correct: false
  - text: "Returns an error, because the parser notices it is not making progress"
    correct: false
  - text: "Parses right-associatively instead of left-associatively"
    correct: false
explain: "Nothing was consumed before the recursive call, so every level sees the same input and makes the same call. The rule has to become a loop: an and-expression, then the word or and another one, for as long as there are more."
```

```quiz
id: deep-input
question: "A service parses filters that arrive over the network with a recursive-descent parser. What does it have to do about nesting?"
options:
  - text: "Count the depth and refuse past a limit, because deep enough input overflows the stack and kills the process"
    correct: true
  - text: "Nothing: Rust grows the stack when a recursive function needs more"
    correct: false
  - text: "Nothing: the parser returns an error when the input is too deep"
    correct: false
  - text: "Catch the overflow and carry on"
    correct: false
explain: "A stack overflow in Rust is an abort, not a panic: it cannot be caught, and the whole process goes down. The only defence is to count the levels on the way in."
```

```quiz
id: box-in-the-tree
question: "`Expr::And` holds two `Box<Expr>` rather than two `Expr`. What forces that?"
options:
  - text: "A type cannot contain itself: the size of an `Expr` would have to include the size of an `Expr`, and the box makes the field a pointer of known size"
    correct: true
  - text: "The borrow checker, which refuses a self-referential type"
    correct: false
  - text: "Nothing forces it: it is there so the tree can be moved cheaply"
    correct: false
  - text: "The need to share subtrees between branches"
    correct: false
explain: "Every tree in Rust meets this on its first node. The alternatives are the same idea with a different pointer — `Rc` when the subtree is shared, an index into a vector when the whole tree lives in one allocation."
```

```quiz
id: left-associativity-from-the-loop
question: "`a and b and c` parses to `(and (and a b) c)`. Where does that grouping come from?"
options:
  - text: "The loop: the function keeps the tree it has built so far and puts the next operand on the right of it, so the first pair ends up deepest"
    correct: true
  - text: "A rule in the grammar that declares `and` left associative"
    correct: false
  - text: "The order the tokens arrive in, which no parser can change"
    correct: false
  - text: "The `Box`, which forces the left-hand side to be built first"
    correct: false
explain: "A right-associative operator is the same function written with recursion on the right instead of a loop. Associativity is not a separate feature; it is which side the parser comes back to."
```

```quiz
id: pratt-table
question: "An expression language grows to twelve precedence levels. What does the Pratt shape give that a function per level does not?"
options:
  - text: "A table: each operator is a row saying how tightly it holds, so a new one is a row rather than a new function and an edit to two existing ones — and the trees are identical"
    correct: true
  - text: "Faster parsing, because there are fewer function calls"
    correct: false
  - text: "Protection from deep nesting, because there is only one recursive function"
    correct: false
  - text: "Support for left-recursive grammars, which the layered shape cannot have"
    correct: false
explain: "Both shapes produce the same trees for the same input. The choice is about how the parser is edited, and twelve levels is where the table starts paying."
```

```task
id: not
title: "not"
goal: |
  Add `not` to the filter language: `not level = info` keeps the records whose level is anything else.

  - `not` binds tighter than `and`, which binds tighter than `or`: `not level = info and bytes > 500` is the and of a not and a comparison.
  - `not` can be written in front of a bracket, and in front of another `not`.
  - The tree prints it as `(not X)`.
  - Everything that parsed before parses the same way, and the `keep` and `drop` answers for those filters do not change.
hints:
  - "A new variant of `Expr` holding one `Box<Expr>`, and a new arm in `show` and in `eval`."
  - "A new level goes between `and` and `primary`: `and` stops calling `primary` and calls the new one, which either eats a `not` and calls itself, or falls through to `primary`."
  - "`eval` needs the opposite of what the inner filter answered; `use std::ops::Not;` gives `bool` a `.not()` method, which reads well in a match arm."
folder: /home/learner/lab/prec
setup: |
  @include shared/lib.sh
  prec_pkg 'Expr::Not' 'self.depth'
checks:
  - name: the trees say where not binds
    run: |
      @include shared/lib.sh
      fresh_prec || exit 0
      $b 'not level = info'
      $b 'not level = info and bytes > 500'
      $b 'not ( level = info or level = debug )'
    expect: |
      (not level=info)
      (and (not level=info) bytes>500)
      (not (or level=info level=debug))
    timeout: 300
  - name: the answers, and the language as it was
    run: |
      @include shared/lib.sh
      fresh_prec || exit 0
      $b 'not level = info' level=error
      $b 'not level = info' level=info
      $b 'level = error or level = warn and bytes > 500'
    expect: |
      keep
      drop
      (or level=error (and level=warn bytes>500))
    timeout: 300
solution: |
  cd /home/learner/lab/prec
  cat > src/main.rs <<'RS'
  //! prec: the filter language with or and brackets in it, and a tree to prove where they bind.
  use std::collections::BTreeMap;
  use std::ops::Not;

  /// The input, cut into pieces: this lesson is about what happens after the lexer, so the lexer
  /// is five lines and the language loses its quoted strings for the length of this file.
  fn lex(input: &str) -> Vec<String> {
      let spaced = input
          .replace('(', " ( ")
          .replace(')', " ) ")
          .replace('=', " = ")
          .replace('>', " > ")
          .replace('<', " < ");
      spaced.split_whitespace().map(str::to_string).collect()
  }

  /// A filter, as a tree.
  #[derive(Debug, Clone, PartialEq)]
  enum Expr {
      Cmp {
          field: String,
          op: String,
          value: String,
      },
      Not(Box<Expr>),
      And(Box<Expr>, Box<Expr>),
      Or(Box<Expr>, Box<Expr>),
  }

  /// The tree, written out with its brackets showing.
  fn show(e: &Expr) -> String {
      match e {
          Expr::Cmp { field, op, value } => format!("{field}{op}{value}"),
          Expr::Not(a) => format!("(not {})", show(a)),
          Expr::And(a, b) => format!("(and {} {})", show(a), show(b)),
          Expr::Or(a, b) => format!("(or {} {})", show(a), show(b)),
      }
  }

  /// The tokens, and how far through them the parser is.
  struct P {
      t: Vec<String>,
      i: usize,
  }

  impl P {
      /// The token the parser is looking at, or an empty string past the end.
      fn peek(&self) -> &str {
          self.t.get(self.i).map_or("", String::as_str)
      }

      /// The token the parser is looking at, and a step forward.
      fn bump(&mut self) -> String {
          let s = self.peek().to_string();
          self.i += 1;
          s
      }

      /// and-expressions joined by or: the loosest level, so the outermost one.
      fn or(&mut self) -> Result<Expr, String> {
          let mut left = self.and()?;
          while self.peek() == "or" {
              self.bump();
              let right = self.and()?;
              left = Expr::Or(Box::new(left), Box::new(right));
          }
          Ok(left)
      }

      /// not-expressions joined by and: tighter than or, so further in.
      fn and(&mut self) -> Result<Expr, String> {
          let mut left = self.unary()?;
          while self.peek() == "and" {
              self.bump();
              let right = self.unary()?;
              left = Expr::And(Box::new(left), Box::new(right));
          }
          Ok(left)
      }

      /// not, as many times as it is written, in front of one thing: tighter than and.
      fn unary(&mut self) -> Result<Expr, String> {
          if self.peek() == "not" {
              self.bump();
              let inner = self.unary()?;
              return Ok(Expr::Not(Box::new(inner)));
          }
          self.primary()
      }

      /// A comparison, or a whole expression in brackets.
      fn primary(&mut self) -> Result<Expr, String> {
          if self.peek() == "(" {
              self.bump();
              let inside = self.or()?;
              if self.peek() == ")" {
                  self.bump();
                  return Ok(inside);
              }
              return Err("a ( is never closed".to_string());
          }
          self.cmp()
      }

      /// field op value.
      fn cmp(&mut self) -> Result<Expr, String> {
          let field = self.bump();
          if field.is_empty() {
              return Err("the filter ends where a comparison should start".to_string());
          }
          let op = self.bump();
          if op != "=" && op != ">" && op != "<" {
              return Err(format!("{field} needs =, > or < after it"));
          }
          let value = self.bump();
          if value.is_empty() {
              return Err("a comparison ends with a value".to_string());
          }
          Ok(Expr::Cmp { field, op, value })
      }
  }

  /// The whole input, with nothing left over.
  fn parse(input: &str) -> Result<Expr, String> {
      let mut p = P { t: lex(input), i: 0 };
      let e = p.or()?;
      if p.peek().is_empty() {
          Ok(e)
      } else {
          Err(format!("{} is not and or or", p.peek()))
      }
  }

  /// The text of a field, read as a number, if it is one.
  fn num(s: &str) -> Option<i64> {
      s.parse().ok()
  }

  /// Whether the record satisfies the filter.
  fn eval(e: &Expr, record: &BTreeMap<String, String>) -> bool {
      match e {
          Expr::Not(a) => eval(a, record).not(),
          Expr::And(a, b) => eval(a, record) && eval(b, record),
          Expr::Or(a, b) => eval(a, record) || eval(b, record),
          Expr::Cmp { field, op, value } => {
              let Some(have) = record.get(field) else {
                  return false;
              };
              match op.as_str() {
                  "=" => have == value,
                  ">" => num(have).zip(num(value)).is_some_and(|(h, v)| h > v),
                  _ => num(have).zip(num(value)).is_some_and(|(h, v)| h < v),
              }
          }
      }
  }

  fn main() {
      let args: Vec<String> = std::env::args().skip(1).collect();
      let Some((source, pairs)) = args.split_first() else {
          println!("usage: prec EXPR [FIELD=VALUE...]");
          return;
      };
      let expr = match parse(source) {
          Ok(e) => e,
          Err(message) => {
              println!("{message}");
              return;
          }
      };
      if pairs.is_empty() {
          println!("{}", show(&expr));
          return;
      }
      let mut record = BTreeMap::new();
      for pair in pairs {
          if let Some((name, value)) = pair.split_once('=') {
              record.insert(name.to_string(), value.to_string());
          }
      }
      let kept = if eval(&expr, &record) { "keep" } else { "drop" };
      println!("{kept}");
  }
  RS
  cargo build -q
```

```task
id: a-depth-limit
title: "A floor under the recursion"
goal: |
  Five thousand brackets kill `prec`. Count the depth instead, and refuse anything nested more than 64 brackets deep.

  - A filter nested deeper than 64 brackets prints `a filter cannot be nested more than 64 brackets deep` and nothing else, and the program exits normally.
  - A filter nested 64 brackets or fewer parses as it always did.
  - The counting happens as the parser goes in, not after the input has been read.
hints:
  - "The parser struct can hold the depth as well as the position."
  - "The only place the depth changes is the bracket arm of `primary`: one deeper on the way in, one shallower on the way out."
  - "The check happens immediately after the increase, so the error comes back before the next level of recursion starts."
folder: /home/learner/lab/prec
setup: |
  @include shared/lib.sh
  prec_pkg 'Expr::Not' 'self.depth'
checks:
  - name: five thousand brackets is a sentence, not a crash
    run: |
      @include shared/lib.sh
      fresh_prec || exit 0
      deep=$(awk 'BEGIN{for(i=0;i<5000;i++)printf "("; printf "level = error"; for(i=0;i<5000;i++)printf ")"}')
      $b "$deep"
      echo "exit $?"
    expect: |
      a filter cannot be nested more than 64 brackets deep
      exit 0
    timeout: 300
  - name: ordinary brackets still work
    run: |
      @include shared/lib.sh
      fresh_prec || exit 0
      $b '( ( level = error ) )'
      $b '( level = error or level = warn ) and bytes > 500'
      $b '( level = error or level = warn ) and bytes > 500' level=error bytes=100
    expect: |
      level=error
      (and (or level=error level=warn) bytes>500)
      drop
    timeout: 300
solution: |
  cd /home/learner/lab/prec
  cat > src/main.rs <<'RS'
  //! prec: the filter language with or and brackets in it, and a tree to prove where they bind.
  use std::collections::BTreeMap;

  /// The input, cut into pieces: this lesson is about what happens after the lexer, so the lexer
  /// is five lines and the language loses its quoted strings for the length of this file.
  fn lex(input: &str) -> Vec<String> {
      let spaced = input
          .replace('(', " ( ")
          .replace(')', " ) ")
          .replace('=', " = ")
          .replace('>', " > ")
          .replace('<', " < ");
      spaced.split_whitespace().map(str::to_string).collect()
  }

  /// A filter, as a tree.
  #[derive(Debug, Clone, PartialEq)]
  enum Expr {
      Cmp {
          field: String,
          op: String,
          value: String,
      },
      And(Box<Expr>, Box<Expr>),
      Or(Box<Expr>, Box<Expr>),
  }

  /// The tree, written out with its brackets showing.
  fn show(e: &Expr) -> String {
      match e {
          Expr::Cmp { field, op, value } => format!("{field}{op}{value}"),
          Expr::And(a, b) => format!("(and {} {})", show(a), show(b)),
          Expr::Or(a, b) => format!("(or {} {})", show(a), show(b)),
      }
  }

  /// The tokens, and how far through them the parser is.
  struct P {
      t: Vec<String>,
      i: usize,
      depth: usize,
  }

  impl P {
      /// The token the parser is looking at, or an empty string past the end.
      fn peek(&self) -> &str {
          self.t.get(self.i).map_or("", String::as_str)
      }

      /// The token the parser is looking at, and a step forward.
      fn bump(&mut self) -> String {
          let s = self.peek().to_string();
          self.i += 1;
          s
      }

      /// and-expressions joined by or: the loosest level, so the outermost one.
      fn or(&mut self) -> Result<Expr, String> {
          let mut left = self.and()?;
          while self.peek() == "or" {
              self.bump();
              let right = self.and()?;
              left = Expr::Or(Box::new(left), Box::new(right));
          }
          Ok(left)
      }

      /// comparisons joined by and: tighter than or, so further in.
      fn and(&mut self) -> Result<Expr, String> {
          let mut left = self.primary()?;
          while self.peek() == "and" {
              self.bump();
              let right = self.primary()?;
              left = Expr::And(Box::new(left), Box::new(right));
          }
          Ok(left)
      }

      /// A comparison, or a whole expression in brackets.
      fn primary(&mut self) -> Result<Expr, String> {
          if self.peek() == "(" {
              self.bump();
              self.depth += 1;
              if self.depth > 64 {
                  return Err("a filter cannot be nested more than 64 brackets deep".to_string());
              }
              let inside = self.or()?;
              self.depth -= 1;
              if self.peek() == ")" {
                  self.bump();
                  return Ok(inside);
              }
              return Err("a ( is never closed".to_string());
          }
          self.cmp()
      }

      /// field op value.
      fn cmp(&mut self) -> Result<Expr, String> {
          let field = self.bump();
          if field.is_empty() {
              return Err("the filter ends where a comparison should start".to_string());
          }
          let op = self.bump();
          if op != "=" && op != ">" && op != "<" {
              return Err(format!("{field} needs =, > or < after it"));
          }
          let value = self.bump();
          if value.is_empty() {
              return Err("a comparison ends with a value".to_string());
          }
          Ok(Expr::Cmp { field, op, value })
      }
  }

  /// The whole input, with nothing left over.
  fn parse(input: &str) -> Result<Expr, String> {
      let mut p = P {
          t: lex(input),
          i: 0,
          depth: 0,
      };
      let e = p.or()?;
      if p.peek().is_empty() {
          Ok(e)
      } else {
          Err(format!("{} is not and or or", p.peek()))
      }
  }

  /// The text of a field, read as a number, if it is one.
  fn num(s: &str) -> Option<i64> {
      s.parse().ok()
  }

  /// Whether the record satisfies the filter.
  fn eval(e: &Expr, record: &BTreeMap<String, String>) -> bool {
      match e {
          Expr::And(a, b) => eval(a, record) && eval(b, record),
          Expr::Or(a, b) => eval(a, record) || eval(b, record),
          Expr::Cmp { field, op, value } => {
              let Some(have) = record.get(field) else {
                  return false;
              };
              match op.as_str() {
                  "=" => have == value,
                  ">" => num(have).zip(num(value)).is_some_and(|(h, v)| h > v),
                  _ => num(have).zip(num(value)).is_some_and(|(h, v)| h < v),
              }
          }
      }
  }

  fn main() {
      let args: Vec<String> = std::env::args().skip(1).collect();
      let Some((source, pairs)) = args.split_first() else {
          println!("usage: prec EXPR [FIELD=VALUE...]");
          return;
      };
      let expr = match parse(source) {
          Ok(e) => e,
          Err(message) => {
              println!("{message}");
              return;
          }
      };
      if pairs.is_empty() {
          println!("{}", show(&expr));
          return;
      }
      let mut record = BTreeMap::new();
      for pair in pairs {
          if let Some((name, value)) = pair.split_once('=') {
              record.insert(name.to_string(), value.to_string());
          }
      }
      let kept = if eval(&expr, &record) { "keep" } else { "drop" };
      println!("{kept}");
  }
  RS
  cargo build -q
```
