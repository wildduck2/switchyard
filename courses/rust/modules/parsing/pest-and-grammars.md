---
id: pest-and-grammars
title: "pest and grammars"
summary: "The last way to write a parser is not to write one: put the grammar in a file, and let a macro generate the parser at build time. `pest` reads a PEG grammar, checks it while the crate compiles, and gives back a tree of pairs with spans — along with the error messages the fourth lesson of this module built by hand. This lesson writes the filter language as eleven lines of grammar, walks the result into the same tree the last lesson produced, and is honest about what the grammar costs."
minutes: 50
objectives:
  - "Write a PEG grammar in a `.pest` file and generate a parser from it with `pest_derive`"
  - "Read a parse as `Pair`s: the rule, the text and the span of every node"
  - "Use the rule names pest knows — `WHITESPACE`, `COMMENT`, `SOI`, `EOI` — and the modifiers `_`, `@` and `$`"
  - "Walk the pairs into your own tree, which is where the work moved to"
  - "Say why a PEG's ordered choice means a grammar is never ambiguous, and what it costs"
  - "Recognise what pest refuses at build time, including left recursion"
sources:
  - title: "pest, the book"
    url: https://pest.rs/book/
  - title: "pest, the grammar syntax"
    url: https://pest.rs/book/grammars/syntax.html
  - title: "pest, built-in rules"
    url: https://pest.rs/book/grammars/built-ins.html
  - title: "pest, the crate page"
    url: https://docs.rs/pest/2.9.4/pest/
  - title: "pest, Struct pest::iterators::Pair"
    url: https://docs.rs/pest/2.9.4/pest/iterators/struct.Pair.html
  - title: "pest, Struct pest::pratt_parser::PrattParser"
    url: https://docs.rs/pest/2.9.4/pest/pratt_parser/struct.PrattParser.html
resources:
  - title: "Bryan Ford, Parsing Expression Grammars"
    url: https://bford.info/pub/lang/peg.pdf
    kind: spec
    note: "The paper PEGs come from, and the clearest statement of what ordered choice buys and what it takes away."
  - title: "pest, the editor and grammar debugger"
    url: https://pest.rs/#editor
    kind: tool
    note: "Paste a grammar and an input, see the pairs: the fastest way to find out why a rule does not match."
  - title: "lalrpop, the book"
    url: https://lalrpop.github.io/lalrpop/
    kind: book
    note: "The other kind of generator: an LR parser from a grammar with actions in it, which does allow left recursion and reports conflicts instead."
---

## A file instead of a function

Four parsers into this module, the shape of the work is clear: whatever the tool, somebody writes down the grammar, and then somebody writes code that follows it. A parser generator removes the second step. The grammar goes in a file, a derive macro of the kind [[procedural-macros]] builds reads that file while the crate compiles, and the parser is generated from it.

`pest` is the one most Rust projects reach for. Its grammars are PEGs — parsing expression grammars — which are the same ordered-choice idea as nom's `alt` two lessons ago: each rule is a sequence of things to match, alternatives are tried left to right, and the first that matches wins. There is no separate lexer, no ambiguity to resolve, and no table to understand.

```console runnable
$ cargo new peg
    Creating binary (application) `peg` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add pest pest_derive
    Updating crates.io index
      Adding pest v2.9.4 to dependencies
             Features:
             + memchr
             + std
             - const_prec_climber
             - miette-error
             - pretty-print
      Adding pest_derive v2.9.4 to dependencies
             Features:
             + std
             - grammar-extras
    Updating crates.io index
     Locking 19 packages to highest Rust 1.99.0 compatible versions
      Adding psm v0.1.24 (available: v0.1.32)
$ cargo tree --depth 1
peg v0.1.0 (/home/learner/lab/peg)
├── pest v2.9.4
└── pest_derive v2.9.4 (proc-macro)
```

Two crates: `pest` is the runtime, `pest_derive` the macro that reads the grammar at build time. The grammar file is an input to compilation, so a mistake in it is a compile error in the crate — which is most of the point.

## Eleven lines

```console runnable
$ cat src/filter.pest
// Whitespace between tokens, skipped everywhere by a rule with this name.
WHITESPACE = _{ " " | "\t" }

// A field name and a value are atomic: no whitespace is allowed inside them.
field = @{ (ASCII_ALPHANUMERIC | "_" | ".")+ }
op    =  { "=" | ">" | "<" }
value = @{ (ASCII_ALPHANUMERIC | "_" | "." | "-")+ }

cmp      = { field ~ op ~ value }
primary  = { cmp | "(" ~ or_expr ~ ")" }
and_expr = { primary ~ ("and" ~ primary)* }
or_expr  = { and_expr ~ ("or" ~ and_expr)* }
filter   = { SOI ~ or_expr ~ EOI }
$ cat src/main.rs
//! peg: the grammar file, and the parser it generates.
use pest::Parser;
use pest_derive::Parser;

#[derive(Parser)]
#[grammar = "filter.pest"]
struct Filter;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let input = args.join(" ");
    match Filter::parse(Rule::filter, &input) {
        Ok(tree) => println!("{tree:#?}"),
        Err(e) => println!("{e}"),
    }
}
$ cargo run -q -- "level = error"
[
    Pair {
        rule: filter,
        span: Span {
            str: "level = error",
            range: 0..13,
        },
        inner: [
            Pair {
                rule: or_expr,
                span: Span {
                    str: "level = error",
                    range: 0..13,
                },
                inner: [
                    Pair {
                        rule: and_expr,
                        span: Span {
                            str: "level = error",
                            range: 0..13,
                        },
                        inner: [
                            Pair {
                                rule: primary,
                                span: Span {
                                    str: "level = error",
                                    range: 0..13,
                                },
                                inner: [
                                    Pair {
                                        rule: cmp,
                                        span: Span {
                                            str: "level = error",
                                            range: 0..13,
                                        },
                                        inner: [
                                            Pair {
                                                rule: field,
                                                span: Span {
                                                    str: "level",
                                                    range: 0..5,
                                                },
                                                inner: [],
                                            },
                                            Pair {
                                                rule: op,
                                                span: Span {
                                                    str: "=",
                                                    range: 6..7,
                                                },
                                                inner: [],
                                            },
                                            Pair {
                                                rule: value,
                                                span: Span {
                                                    str: "error",
                                                    range: 8..13,
                                                },
                                                inner: [],
                                            },
                                        ],
                                    },
                                ],
                            },
                        ],
                    },
                ],
            },
            Pair {
                rule: EOI,
                span: Span {
                    str: "",
                    range: 13..13,
                },
                inner: [],
            },
        ],
    },
]
```

Read the grammar first. `~` is "and then", `|` is "or else", `*` and `+` are repetition, and a quoted string is a literal. `WHITESPACE` is a rule name pest knows: when it exists, it is skipped between every two parts of every non-atomic rule, which is why no other rule mentions spaces. `SOI` and `EOI` are the start and end of input, and `filter` demands both, which is pest's version of `all_consuming`.

The two levels of precedence are the two rules `and_expr` and `or_expr`, written exactly as the last lesson's two functions were, and for the same reason. The grammar file is the parser now, so the precedence lives there.

Then read the dump. A parse is a tree of `Pair`s, and each pair carries the rule that matched, the text it matched and the byte range it came from. Those are the spans of the fourth lesson, handed over for nothing: `pair.as_span().start()` is a number you did not have to count.

The derive generates a `Rule` enum with one variant per rule in the file — `Rule::filter`, `Rule::cmp`, `Rule::field` — which is how the code below says what it is looking at.

## The errors, for free

```console runnable
$ cargo run -q -- "level error"
 --> 1:7
  |
1 | level error
  |       ^---
  |
  = expected op
$ cargo run -q -- "level = error and bytes >"
 --> 1:26
  |
1 | level = error and bytes >
  |                          ^---
  |
  = expected value
$ cargo run -q -- "level = error and ( bytes > 500"
 --> 1:19
  |
1 | level = error and ( bytes > 500
  |                   ^---
  |
  = expected field
$ cargo run -q -- "level = error OOPS"
 --> 1:15
  |
1 | level = error OOPS
  |               ^---
  |
  = expected EOI
```

That is the diagnostic this module built by hand two lessons ago: the line, the column, a caret and what was expected, from a crate that has never seen your language. `expected op`, `expected value`, `expected field`, `expected EOI` — the rule names you chose are the vocabulary the error speaks, which is a good reason to name rules after what a person would call them rather than after how the grammar is built.

## The rules pest knows

```console runnable
$ cat src/bits.pest
// Two rule names pest knows: what to skip between tokens, and what a comment is.
WHITESPACE = _{ " " }
COMMENT    = _{ "#" ~ ANY* }

// @ makes a rule atomic: the parts have to touch, with no whitespace between them.
tight = @{ ASCII_ALPHA+ ~ "." ~ ASCII_ALPHA+ }
loose =  { ASCII_ALPHA+ ~ "." ~ ASCII_ALPHA+ }

word = { ASCII_ALPHA+ }
num  = { ASCII_DIGIT+ }
line = { SOI ~ (num | word)* ~ EOI }
$ cat src/main.rs
//! peg: the rule names pest knows, and what the modifiers do.
use pest::Parser;
use pest_derive::Parser;

#[derive(Parser)]
#[grammar = "bits.pest"]
struct Bits;

fn main() {
    let line = Bits::parse(Rule::line, "the 42 answer # and a comment").unwrap();
    for pair in line.into_iter().next().unwrap().into_inner() {
        println!("{:?} {:?}", pair.as_rule(), pair.as_str());
    }
    for input in ["service.name", "service . name"] {
        let tight = Bits::parse(Rule::tight, input).is_ok();
        let loose = Bits::parse(Rule::loose, input).is_ok();
        println!("{input:<16} tight {tight:<5} loose {loose}");
    }
}
$ cargo run -q
word "the"
num "42"
word "answer"
EOI ""
service.name     tight true  loose true
service . name   tight false loose true
```

Four things worth keeping:

- `WHITESPACE` and `COMMENT` are skipped between the parts of every non-atomic rule. Writing a comment syntax is one line, and nothing else in the grammar changes.
- `_` before the braces makes a rule **silent**: it matches, and it produces no pair. That is why no whitespace and no comment appears in the output.
- `@` makes a rule **atomic**: no whitespace is skipped inside it and no inner pairs are produced. `tight` and `loose` differ in one character and disagree about `service . name`, which is exactly what a field name should refuse.
- `$` makes a rule **compound-atomic**: no whitespace inside, but the inner pairs are kept — what a quoted string wants, so that the text inside the quotes comes back as its own pair.

`EOI` appears in the output as a pair of its own, which is a small surprise the first time a walk hits it.

## What pest will not accept

The grammar is checked when the crate is built, and the check is not only for syntax:

```console runnable
$ grep or_expr src/filter.pest
primary  = { cmp | "(" ~ or_expr ~ ")" }
or_expr  = { or_expr ~ "or" ~ and_expr | and_expr }
filter   = { SOI ~ or_expr ~ EOI }
$ cargo build 2>&1 | head -18
   Compiling peg v0.1.0 (/home/learner/lab/peg)
error: proc-macro derive panicked
 --> src/main.rs:8:10
  |
8 | #[derive(Parser)]
  |          ^^^^^^
  |
  = help: message: grammar error
          
            --> 12:14
             |
          12 | or_expr  = { or_expr ~ "or" ~ and_expr | and_expr }
             |              ^-----^
             |
             = rule or_expr is left-recursive (or_expr -> or_expr); pest::pratt_parser might be useful in this case

error[E0425]: cannot find type `Rule` in this scope
  --> src/main.rs:34:21
```

The rule that overflowed the stack in the last lesson does not even compile here: pest names it, points at it, and suggests the tool for the job. A generator refusing a grammar at build time is the difference between a bug you find in a minute and one you find when a user types something.

## Walking the pairs

```console runnable
$ cat src/main.rs
//! peg: the filter language, parsed by a grammar file and walked into a tree.
use pest::Parser;
use pest::iterators::Pair;
use pest_derive::Parser;
use std::collections::BTreeMap;

/// The parser the grammar file generates, and the Rule enum that comes with it.
#[derive(Parser)]
#[grammar = "filter.pest"]
struct Filter;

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

/// One pair from the parse, as a node of the tree.
fn build(pair: Pair<Rule>) -> Expr {
    match pair.as_rule() {
        Rule::or_expr => {
            let mut inner = pair.into_inner();
            let mut left = build(inner.next().unwrap());
            for next in inner {
                left = Expr::Or(Box::new(left), Box::new(build(next)));
            }
            left
        }
        Rule::and_expr => {
            let mut inner = pair.into_inner();
            let mut left = build(inner.next().unwrap());
            for next in inner {
                left = Expr::And(Box::new(left), Box::new(build(next)));
            }
            left
        }
        Rule::primary => build(pair.into_inner().next().unwrap()),
        Rule::cmp => {
            let mut inner = pair.into_inner();
            Expr::Cmp {
                field: inner.next().unwrap().as_str().to_string(),
                op: inner.next().unwrap().as_str().to_string(),
                value: inner.next().unwrap().as_str().to_string(),
            }
        }
        other => unreachable!("the grammar cannot produce {other:?} here"),
    }
}

/// The whole input, parsed by the grammar and turned into a tree.
fn parse(input: &str) -> Result<Expr, String> {
    let mut tree = Filter::parse(Rule::filter, input).map_err(|e| e.to_string())?;
    let filter = tree.next().unwrap();
    let top = filter.into_inner().next().unwrap();
    Ok(build(top))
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
        println!("usage: peg EXPR [FIELD=VALUE...]");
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
$ cargo run -q -- "level = error or level = warn and bytes > 500"
(or level=error (and level=warn bytes>500))
$ cargo run -q -- "( level = error or level = warn ) and bytes > 500"
(and (or level=error level=warn) bytes>500)
$ cargo run -q -- "level = error or level = warn and bytes > 500" level=error bytes=100
keep
$ cargo run -q -- "( level = error or level = warn ) and bytes > 500" level=error bytes=100
drop
$ cargo run -q -- "level = error and bytes >"
 --> 1:26
  |
1 | level = error and bytes >
  |                          ^---
  |
  = expected value
```

The grammar replaced the lexer and the parser. What it did not replace is the walk: `build` takes the pairs apart and makes the same `Expr` the last lesson's parser made, and the loops in `or_expr` and `and_expr` do the same left-associative folding by hand. That is the honest trade of a parser generator — the grammar shrinks to eleven lines and the tree-building stays exactly as long as it was.

The last run is the same unfinished filter as always, and the answer comes from pest rather than from this program.

## What it costs

Ordered choice is why a PEG is never ambiguous: `a | b` means try `a`, and only if it fails try `b`, so there is always exactly one parse. It is also the trap. A rule that lists `"<" | "<="` will never match `<=`, because `<` matched first and the parser moved on; the longer alternative has to come first, the same rule as nom's `alt`.

Three more things to know before choosing a generator:

- The keyword problem is yours either way. In this grammar, `and_expr` reads the literal `and`, and nothing stops `field` from matching the start of a field called `android` before the repetition gets there; a real grammar pins keywords down with a boundary rule.
- The error messages are in the grammar's vocabulary, and a rule called `p1` produces `expected p1`. Naming is the user interface.
- A PEG backtracks, and a grammar with alternatives that share long prefixes can do a lot of it. `pest` has an optimiser and most grammars are fine, but it is not the linear-time guarantee the regex lesson had.

What you get for all that is a grammar anyone can read, checked at build time, in a file that is not Rust. For a configuration language, a query language or a data format with a written specification, it is usually the right answer; for a language with a hundred special cases in it, every compiler in the world still has a hand-written parser, for the reasons the first four lessons of this module showed.

```quiz
id: where-precedence-lives-in-pest
question: "In a pest grammar, where is it written that `and` binds tighter than `or`?"
options:
  - text: "In the rules: `or_expr` is written in terms of `and_expr`, so `and` is further in"
    correct: true
  - text: "In a precedence annotation on each operator rule"
    correct: false
  - text: "In the order the rules appear in the file"
    correct: false
  - text: "Nowhere: pest applies the usual precedence of boolean operators"
    correct: false
explain: "A grammar file is the grammar, and precedence is a property of the grammar's shape, exactly as it was in the hand-written parser. The order rules appear in the file does not matter; which rule mentions which does."
```

```quiz
id: what-a-modifier-does
question: "A rule is written `@{ ... }`. What changes?"
options:
  - text: "No whitespace is skipped inside it, and it produces no inner pairs — it matches as one piece of text"
    correct: true
  - text: "It is skipped entirely, like `WHITESPACE`"
    correct: false
  - text: "It may not appear more than once in the input"
    correct: false
  - text: "It is matched before every other rule"
    correct: false
explain: "Atomic is what a token wants: `service . name` is not a field name, and a field name has no parts worth seeing separately. `$` is the same without the second half, for when the inner pairs are the point."
```

```quiz
id: peg-ordered-choice
question: 'A grammar has `op = { "<" | "<=" }`. What happens to the input `bytes <= 500`?'
options:
  - text: "`op` matches `<`, and the parse fails afterwards on the `=` that is left"
    correct: true
  - text: "`op` matches `<=`, because a PEG prefers the longest alternative"
    correct: false
  - text: "The grammar is rejected at build time as ambiguous"
    correct: false
  - text: "`op` matches `<=`, because alternatives are tried longest first"
    correct: false
explain: "Ordered choice takes the first alternative that matches, never the longest. The prefix has to come second — the same ordering rule as nom's `alt`, and the same bug when it is forgotten."
```

```quiz
id: silent-rules
question: "The grammar has a `WHITESPACE` rule and no whitespace appears anywhere in the dumped pairs. What did that?"
options:
  - text: "The underscore before its braces, which makes a rule silent: it matches, and it produces no pair"
    correct: true
  - text: "The `WHITESPACE` name, which pest never reports"
    correct: false
  - text: "The atomic marker, which suppresses inner pairs"
    correct: false
  - text: "The walk, which skips pairs it does not recognise"
    correct: false
explain: "Silent is about the output, atomic is about what happens inside the rule. Both are one character in front of the braces, and they answer different questions."
```

```quiz
id: grammar-is-a-build-input
question: "A rule in the grammar file is left recursive. When do you find out?"
options:
  - text: "When the crate is built: the grammar is an input to compilation, so pest names the rule, points at it and suggests the tool for the job"
    correct: true
  - text: "At run time, as a stack overflow on the first input that reaches the rule"
    correct: false
  - text: "Never: a PEG accepts left recursion by backtracking"
    correct: false
  - text: "At run time, as a parse error naming the rule"
    correct: false
explain: "The rule that overflowed the stack in the lesson before this one does not even compile here. A generator refusing a grammar at build time is one of the real arguments for using one."
```

```quiz
id: error-vocabulary
question: "A grammar names a rule `p1` and a user mistypes their filter. What do they read?"
options:
  - text: "Expected p1 — the messages come out in the grammar's own vocabulary, which makes the names of the rules part of the user interface"
    correct: true
  - text: "A message naming the characters that were expected, since pest does not use rule names"
    correct: false
  - text: "Nothing useful: a generated parser cannot say what it wanted"
    correct: false
  - text: "Whatever the walk says, because the walk produces the errors"
    correct: false
explain: "Renaming `p1` to `op` costs one line and changes every message about it. It is the cheapest improvement available in a generated parser and the easiest one to forget."
```

```task
id: not-in-the-grammar
title: "not, in the grammar"
goal: |
  Add `not` to the filter language again, this time as a rule. `not level = info` keeps the records whose level is anything else.

  - `not` binds tighter than `and`, which binds tighter than `or`.
  - `not` can be written in front of a bracket, and in front of another `not`.
  - The tree prints it as `(not X)`, and `eval` answers the opposite of what is inside it.
  - Everything that parsed before parses the same way.
hints:
  - "A level in the grammar is a rule: a new rule between `and_expr` and `primary`, with `and_expr` written in terms of it."
  - "Give the keyword a rule of its own, so that a pair turns up in the walk for each `not` that was written."
  - "In `build`, the new rule's children are the `not`s and then the thing they apply to; wrap it once per `not`."
  - "`use std::ops::Not;` gives `bool` a `.not()` method for the `eval` arm."
folder: /home/learner/lab/peg
setup: |
  @include shared/lib.sh
  peg_pkg 'not_op' 'Rule::string'
checks:
  - name: the trees say where not binds
    run: |
      @include shared/lib.sh
      fresh_peg || exit 0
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
      fresh_peg || exit 0
      $b 'not level = info' level=error
      $b 'not level = info' level=info
      $b 'level = error or level = warn and bytes > 500'
    expect: |
      keep
      drop
      (or level=error (and level=warn bytes>500))
    timeout: 300
solution: |
  cd /home/learner/lab/peg
  cat > src/filter.pest <<'PEST'
  // Whitespace between tokens, skipped everywhere by a rule with this name.
  WHITESPACE = _{ " " | "\t" }

  // A field name and a value are atomic: no whitespace is allowed inside them.
  field = @{ (ASCII_ALPHANUMERIC | "_" | ".")+ }
  op    =  { "=" | ">" | "<" }
  value = @{ (ASCII_ALPHANUMERIC | "_" | "." | "-")+ }

  cmp      = { field ~ op ~ value }
  primary  = { cmp | "(" ~ or_expr ~ ")" }
  not_op   = { "not" }
  not_expr = { not_op* ~ primary }
  and_expr = { not_expr ~ ("and" ~ not_expr)* }
  or_expr  = { and_expr ~ ("or" ~ and_expr)* }
  filter   = { SOI ~ or_expr ~ EOI }
  PEST
  cat > src/main.rs <<'RS'
  //! peg: the filter language, parsed by a grammar file and walked into a tree.
  use pest::Parser;
  use pest::iterators::Pair;
  use pest_derive::Parser;
  use std::collections::BTreeMap;
  use std::ops::Not;

  /// The parser the grammar file generates, and the Rule enum that comes with it.
  #[derive(Parser)]
  #[grammar = "filter.pest"]
  struct Filter;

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

  /// One pair from the parse, as a node of the tree.
  fn build(pair: Pair<Rule>) -> Expr {
      match pair.as_rule() {
          Rule::or_expr => {
              let mut inner = pair.into_inner();
              let mut left = build(inner.next().unwrap());
              for next in inner {
                  left = Expr::Or(Box::new(left), Box::new(build(next)));
              }
              left
          }
          Rule::and_expr => {
              let mut inner = pair.into_inner();
              let mut left = build(inner.next().unwrap());
              for next in inner {
                  left = Expr::And(Box::new(left), Box::new(build(next)));
              }
              left
          }
          Rule::not_expr => {
              let mut nots = 0;
              let mut node = None;
              for part in pair.into_inner() {
                  match part.as_rule() {
                      Rule::not_op => nots += 1,
                      _ => node = Some(build(part)),
                  }
              }
              let mut e = node.unwrap();
              for _ in 0..nots {
                  e = Expr::Not(Box::new(e));
              }
              e
          }
          Rule::primary => build(pair.into_inner().next().unwrap()),
          Rule::cmp => {
              let mut inner = pair.into_inner();
              Expr::Cmp {
                  field: inner.next().unwrap().as_str().to_string(),
                  op: inner.next().unwrap().as_str().to_string(),
                  value: inner.next().unwrap().as_str().to_string(),
              }
          }
          other => unreachable!("the grammar cannot produce {other:?} here"),
      }
  }

  /// The whole input, parsed by the grammar and turned into a tree.
  fn parse(input: &str) -> Result<Expr, String> {
      let mut tree = Filter::parse(Rule::filter, input).map_err(|e| e.to_string())?;
      let filter = tree.next().unwrap();
      let top = filter.into_inner().next().unwrap();
      Ok(build(top))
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
          println!("usage: peg EXPR [FIELD=VALUE...]");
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
id: quoted-values
title: "Strings, back at last"
goal: |
  The language lost its quoted strings when the lexer became five lines of `replace`. The grammar is where they come back: teach `cmp` that a value may be a quoted string, and that the quotes are not part of it.

  - `msg = "the disk is full"` is a comparison whose value is the three words, spaces and all.
  - The quotes belong to the grammar: the tree prints `msg=the disk is full`, with no quotes in it.
  - An unquoted value still works exactly as it did.
hints:
  - "A quoted string is one piece of input with parts worth seeing, which is what `$` is for: no whitespace skipping inside, but the inner pair is kept."
  - "Give the text between the quotes its own rule, built from the characters it may contain — a space among them."
  - "`cmp` takes a string or a plain value, in that order, and `build` asks the pair which rule it is before taking its text."
folder: /home/learner/lab/peg
setup: |
  @include shared/lib.sh
  peg_pkg 'not_op' 'Rule::string'
checks:
  - name: a value with spaces in it
    run: |
      @include shared/lib.sh
      fresh_peg || exit 0
      $b 'msg = "the disk is full"'
      $b 'msg = "the disk is full"' msg='the disk is full'
      $b 'msg = "the disk"' msg='the disk is full'
    expect: |
      msg=the disk is full
      keep
      drop
    timeout: 300
  - name: the language as it was
    run: |
      @include shared/lib.sh
      fresh_peg || exit 0
      $b 'level = error or level = warn and bytes > 500'
      $b 'level = error' level=error
    expect: |
      (or level=error (and level=warn bytes>500))
      keep
    timeout: 300
solution: |
  cd /home/learner/lab/peg
  cat > src/filter.pest <<'PEST'
  // Whitespace between tokens, skipped everywhere by a rule with this name.
  WHITESPACE = _{ " " | "\t" }

  // A field name and a value are atomic: no whitespace is allowed inside them.
  field = @{ (ASCII_ALPHANUMERIC | "_" | ".")+ }
  op    =  { "=" | ">" | "<" }
  value = @{ (ASCII_ALPHANUMERIC | "_" | "." | "-")+ }

  string   = ${ "\"" ~ inner ~ "\"" }
  inner    = @{ (ASCII_ALPHANUMERIC | " " | "_" | "." | "-" | "/" | ":")* }

  cmp      = { field ~ op ~ (string | value) }
  primary  = { cmp | "(" ~ or_expr ~ ")" }
  and_expr = { primary ~ ("and" ~ primary)* }
  or_expr  = { and_expr ~ ("or" ~ and_expr)* }
  filter   = { SOI ~ or_expr ~ EOI }
  PEST
  cat > src/main.rs <<'RS'
  //! peg: the filter language, parsed by a grammar file and walked into a tree.
  use pest::Parser;
  use pest::iterators::Pair;
  use pest_derive::Parser;
  use std::collections::BTreeMap;

  /// The parser the grammar file generates, and the Rule enum that comes with it.
  #[derive(Parser)]
  #[grammar = "filter.pest"]
  struct Filter;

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

  /// One pair from the parse, as a node of the tree.
  fn build(pair: Pair<Rule>) -> Expr {
      match pair.as_rule() {
          Rule::or_expr => {
              let mut inner = pair.into_inner();
              let mut left = build(inner.next().unwrap());
              for next in inner {
                  left = Expr::Or(Box::new(left), Box::new(build(next)));
              }
              left
          }
          Rule::and_expr => {
              let mut inner = pair.into_inner();
              let mut left = build(inner.next().unwrap());
              for next in inner {
                  left = Expr::And(Box::new(left), Box::new(build(next)));
              }
              left
          }
          Rule::primary => build(pair.into_inner().next().unwrap()),
          Rule::cmp => {
              let mut inner = pair.into_inner();
              let field = inner.next().unwrap().as_str().to_string();
              let op = inner.next().unwrap().as_str().to_string();
              let third = inner.next().unwrap();
              let value = match third.as_rule() {
                  // the quotes belong to the grammar, and the text inside them to the filter
                  Rule::string => third.into_inner().next().unwrap().as_str().to_string(),
                  _ => third.as_str().to_string(),
              };
              Expr::Cmp { field, op, value }
          }
          other => unreachable!("the grammar cannot produce {other:?} here"),
      }
  }

  /// The whole input, parsed by the grammar and turned into a tree.
  fn parse(input: &str) -> Result<Expr, String> {
      let mut tree = Filter::parse(Rule::filter, input).map_err(|e| e.to_string())?;
      let filter = tree.next().unwrap();
      let top = filter.into_inner().next().unwrap();
      Ok(build(top))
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
          println!("usage: peg EXPR [FIELD=VALUE...]");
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
