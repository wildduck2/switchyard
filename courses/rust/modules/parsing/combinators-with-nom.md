---
id: combinators-with-nom
title: "Combinators with nom"
summary: "A combinator parser is the hand-written one from the first lesson, cut into functions small enough to name and then glued back together. `nom` provides the small ones — a literal, a run of digits, a field name — and the glue: one after another, one of several, as many as there are, nothing left over. This lesson rebuilds the whole filter language that way, in a third of the code, and shows what the glue costs: an error that knows where it stopped and almost nothing else."
minutes: 55
objectives:
  - "Read `IResult` and say what the two halves of a successful parse are"
  - "Build the small parsers: `tag`, `take_while1`, `digit1`, `map_res`"
  - "Glue them with a tuple, `separated_pair`, `delimited`, `alt` and `separated_list1`"
  - "Handle whitespace in one place instead of everywhere"
  - "Order the branches of an `alt` so the greedy one does not win"
  - "Demand the whole input with `all_consuming`, and turn what is left into a byte offset"
  - "Rebuild the filter language of the first lesson out of combinators"
sources:
  - title: "nom, the crate page"
    url: https://docs.rs/nom/8.0.0/nom/
  - title: "nom, Trait nom::Parser"
    url: https://docs.rs/nom/8.0.0/nom/trait.Parser.html
  - title: "nom, Type Alias nom::IResult"
    url: https://docs.rs/nom/8.0.0/nom/type.IResult.html
  - title: "nom, Module nom::branch"
    url: https://docs.rs/nom/8.0.0/nom/branch/index.html
  - title: "nom, Module nom::multi"
    url: https://docs.rs/nom/8.0.0/nom/multi/index.html
  - title: "nom, Module nom::combinator"
    url: https://docs.rs/nom/8.0.0/nom/combinator/index.html
  - title: "nom, Enum nom::Err"
    url: https://docs.rs/nom/8.0.0/nom/enum.Err.html
resources:
  - title: "nom, the list of parsers and combinators"
    url: https://github.com/rust-bakery/nom/blob/main/doc/choosing_a_combinator.md
    kind: reference
    note: "The table to keep open while writing one of these: every combinator in the crate, grouped by what it is for."
  - title: "nom, upgrading to version 8"
    url: https://github.com/rust-bakery/nom/blob/main/doc/upgrading_to_nom_8.md
    kind: guide
    note: "Why the examples on the internet call a parser as a function and this lesson calls `.parse(..)` on it: in version 8 a parser is a trait, not a closure."
  - title: "winnow, the crate page"
    url: https://docs.rs/winnow/0.7.13/winnow/
    kind: docs
    note: "A fork of nom with a different taste in error handling and a tutorial worth reading even if you stay with nom."
---

## Small parsers, glued together

The parser in this module's first lesson was one struct with a cursor in it and a method per rule. A combinator parser is the same grammar with the cursor taken out: every rule becomes a function that takes the input, eats the part it understands, and hands back what it did not touch. Nothing holds state, so the rules can be built out of each other — which is what a combinator is, a function that takes parsers and gives back a parser.

`nom` is the oldest and most used of these libraries in Rust. It provides the leaves, the glue, and a trait that ties them together.

```console runnable
$ cargo new nomq
    Creating binary (application) `nomq` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add nom
    Updating crates.io index
      Adding nom v8.0.0 to dependencies
             Features:
             + alloc
             + std
             - docsrs
    Updating crates.io index
     Locking 2 packages to highest Rust 1.99.0 compatible versions
$ cargo tree --depth 1
nomq v0.1.0 (/home/learner/lab/nomq)
└── nom v8.0.0
```

One dependency and no build script. The crate is small, and most of what it exports is functions three lines long.

## What a parser is here

```console runnable
$ cat src/main.rs
//! nomq: the smallest parser there is.
use nom::IResult;
use nom::Parser;
use nom::bytes::complete::tag;

/// The word "level", and nothing else.
fn level(input: &str) -> IResult<&str, &str> {
    tag("level").parse(input)
}

fn main() {
    println!("{:?}", level("level = error"));
    println!("{:?}", level("bytes > 500"));
}
$ cargo run -q
Ok((" = error", "level"))
Err(Error(Error { input: "bytes > 500", code: Tag }))
```

That type is the whole idea. `IResult<&str, &str>` is `Result<(&str, &str), nom::Err<Error<&str>>>`: on success a pair of what is left and what was taken, in that order, and on failure an error holding the input the parser choked on. The rest comes first because it is what the next parser gets.

`tag` is the literal: the parser that matches exactly those characters. In nom 8 every parser is a value implementing the `Parser` trait, and running it is `.parse(input)` — the version-7 examples all over the internet call the parser as a function, which no longer compiles.

Notice what failure did not do: it did not say where. The error carries the input from the point it stopped, and `Tag` names the combinator that refused. Keep that in mind; it comes back at the end of this lesson, and it is why the lesson after this one is about nothing else.

## The leaves

Two more, and the vocabulary for the filter language is nearly complete:

```console runnable
$ cat src/main.rs
//! nomq: a field name, and a number.
use nom::IResult;
use nom::Parser;
use nom::bytes::complete::take_while1;
use nom::character::complete::digit1;
use nom::combinator::map_res;

/// A field name: letters, digits, underscores and dots.
fn field(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
}

/// A whole number the machine can hold.
fn number(input: &str) -> IResult<&str, i64> {
    map_res(digit1, |s: &str| s.parse::<i64>()).parse(input)
}

fn main() {
    println!("{:?}", field("service.name = api"));
    println!("{:?}", field("= api"));
    println!("{:?}", number("500 and more"));
    println!("{:?}", number("99999999999999999999"));
}
$ cargo run -q
Ok((" = api", "service.name"))
Err(Error(Error { input: "= api", code: TakeWhile1 }))
Ok((" and more", 500))
Err(Error(Error { input: "99999999999999999999", code: MapRes }))
```

`take_while1` takes characters as long as the test holds, and fails if it takes none — the `1` is the minimum, and `take_while0`'s equivalent `take_while` succeeds on nothing at all, which inside a loop is how a combinator parser hangs.

`digit1` is the same thing for digits, and `map_res` runs a function that can fail over whatever the inner parser took: `parse::<i64>` on twenty digits returns an error, and `map_res` turns that into a parse failure with the code `MapRes` rather than a panic. A number too big for the machine is a parse error, exactly as it was in the hand-written lexer.

## One after another

A sequence is a tuple:

```console runnable
$ cat src/main.rs
//! nomq: parsers in a row.
use nom::IResult;
use nom::Parser;
use nom::bytes::complete::{tag, take_while1};
use nom::character::complete::char;
use nom::sequence::{delimited, separated_pair};

fn field(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
}

/// field, the separator, value: all three.
fn three(input: &str) -> IResult<&str, (&str, &str, &str)> {
    (field, tag(" = "), field).parse(input)
}

/// field and value, the separator thrown away.
fn two(input: &str) -> IResult<&str, (&str, &str)> {
    separated_pair(field, tag(" = "), field).parse(input)
}

/// What is between the quotes.
fn quoted(input: &str) -> IResult<&str, &str> {
    delimited(char('"'), take_while1(|c| c != '"'), char('"')).parse(input)
}

fn main() {
    println!("{:?}", three("level = error"));
    println!("{:?}", two("level = error"));
    println!("{:?}", two("level == error"));
    println!("{:?}", quoted("\"the disk is full\" and more"));
}
$ cargo run -q
Ok(("", ("level", " = ", "error")))
Ok(("", ("level", "error")))
Err(Error(Error { input: " == error", code: Tag }))
Ok((" and more", "the disk is full"))
```

A tuple of parsers is itself a parser, and it gives back a tuple of what each one took. Most of the time the separators are noise, which is what `separated_pair` is for: three parsers in, the first and the third out. `delimited` is the same shape for something with a bracket on each side — here a quoted string, where `take_while1` eats everything that is not a quote.

And a sequence fails the moment one of its parts does, leaving the input where the whole sequence started. That is the behaviour that makes `alt` possible: a branch that fails costs nothing.

## Whitespace, in one place

The sequences above only work because the spaces were written into the pattern. Real input is spaced however the person felt:

```console runnable
$ cat src/main.rs
//! nomq: whitespace, in one place.
use nom::IResult;
use nom::Parser;
use nom::bytes::complete::{tag, take_while1};
use nom::character::complete::multispace0;
use nom::sequence::delimited;

fn field(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
}

/// The same parser, with any whitespace around it eaten.
fn ws<'a, P>(inner: P) -> impl Parser<&'a str, Output = P::Output, Error = P::Error>
where
    P: Parser<&'a str>,
{
    delimited(multispace0, inner, multispace0)
}

/// field = value, however it is spaced.
fn two(input: &str) -> IResult<&str, (&str, &str)> {
    (ws(field), ws(tag("=")), ws(field))
        .map(|(f, _, v)| (f, v))
        .parse(input)
}

fn main() {
    println!("{:?}", two("level = error"));
    println!("{:?}", two("level=error"));
    println!("{:?}", two("   level    =    error   "));
}
$ cargo run -q
Ok(("", ("level", "error")))
Ok(("", ("level", "error")))
Ok(("", ("level", "error")))
```

`multispace0` matches any run of spaces, tabs and newlines, including none, so `delimited(multispace0, inner, multispace0)` is a parser that ignores the space around whatever it wraps. Written once as `ws`, it goes around every leaf in the grammar, and nothing else in the parser ever mentions whitespace again.

The generic signature is the only awkward line in this lesson: it says that for any parser over `&str`, `ws` gives back a parser over `&str` with the same output and the same error type. In return, `ws(field)`, `ws(op)` and `ws(tag("and"))` all work.

## One of several, in order

```console runnable
$ cat src/main.rs
//! nomq: one of several, in the order they are written.
use nom::IResult;
use nom::Parser;
use nom::branch::alt;
use nom::bytes::complete::take_while1;
use nom::character::complete::digit1;
use nom::combinator::{map, map_res};

#[derive(Debug)]
enum Value {
    Text(String),
    Num(i64),
}

fn word(input: &str) -> IResult<&str, Value> {
    map(
        take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.'),
        |s: &str| Value::Text(s.to_string()),
    )
    .parse(input)
}

fn number(input: &str) -> IResult<&str, Value> {
    map_res(digit1, |s: &str| s.parse::<i64>().map(Value::Num)).parse(input)
}

/// A number if it is one, a word otherwise.
fn right(input: &str) -> IResult<&str, Value> {
    alt((number, word)).parse(input)
}

/// The same two, the wrong way round.
fn wrong(input: &str) -> IResult<&str, Value> {
    alt((word, number)).parse(input)
}

/// What a parser made of its input.
fn describe(r: IResult<&str, Value>) -> String {
    match r {
        Ok((_, Value::Num(n))) => format!("the number {n}"),
        Ok((_, Value::Text(s))) => format!("the text {s}"),
        Err(_) => "nothing at all".to_string(),
    }
}

fn main() {
    println!("number first, 500:   {}", describe(right("500")));
    println!("number first, error: {}", describe(right("error")));
    println!("word first, 500:     {}", describe(wrong("500")));
    println!("word first, error:   {}", describe(wrong("error")));
}
$ cargo run -q
number first, 500:   the number 500
number first, error: the text error
word first, 500:     the text 500
word first, error:   the text error
```

`alt` tries the branches left to right and keeps the first that succeeds. That is the whole of it, and it is also the whole of the trap: a field name is letters and digits, so the word parser matches `500` perfectly well. With the word first, no number is ever a number.

The rule that falls out of it: inside an `alt`, the more specific branch goes first — the quoted string before the number, the number before the bare word, the two-character operator before the one-character one. A parser that reads strangely is very often an `alt` in the wrong order.

## As many as there are

```console runnable
$ cat src/main.rs
//! nomq: as many as there are.
use nom::IResult;
use nom::Parser;
use nom::bytes::complete::{tag, take_while1};
use nom::character::complete::multispace0;
use nom::multi::separated_list1;
use nom::sequence::delimited;

fn ws<'a, P>(inner: P) -> impl Parser<&'a str, Output = P::Output, Error = P::Error>
where
    P: Parser<&'a str>,
{
    delimited(multispace0, inner, multispace0)
}

fn field(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
}

/// One field name or more, joined by "and".
fn names(input: &str) -> IResult<&str, Vec<&str>> {
    separated_list1(ws(tag("and")), ws(field)).parse(input)
}

fn main() {
    println!("{:?}", names("level"));
    println!("{:?}", names("level and bytes and service"));
    println!("{:?}", names("level and"));
    println!("{:?}", names("and level"));
}
$ cargo run -q
Ok(("", ["level"]))
Ok(("", ["level", "bytes", "service"]))
Ok(("and", ["level"]))
Ok(("level", ["and"]))
```

`separated_list1` runs an item parser, then a separator, and keeps going for as long as both match, giving back a `Vec`. The `1` means at least one item, and `many0`, `many1`, `separated_list0` and `fold_many0` in the same module are the variations.

The third and fourth lines are the two things to understand about it. A trailing separator is not an error: the list simply ends before it, and `and` is left in the input for whoever comes next — which is what makes `all_consuming` in the next section necessary rather than decorative. And in the last line the item parser ate the separator, because a field name and the word `and` are the same shape; in the real grammar the keyword has to be ruled out of the field name, or parsed before it.

## Nothing left over

```console runnable
$ cat src/main.rs
//! nomq: and nothing left over.
use nom::IResult;
use nom::Parser;
use nom::bytes::complete::{tag, take_while1};
use nom::combinator::all_consuming;
use nom::sequence::separated_pair;

fn field(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
}

fn two(input: &str) -> IResult<&str, (&str, &str)> {
    separated_pair(field, tag(" = "), field).parse(input)
}

fn whole(input: &str) -> IResult<&str, (&str, &str)> {
    all_consuming(two).parse(input)
}

fn main() {
    println!("{:?}", two("level = error OOPS"));
    println!("{:?}", whole("level = error OOPS"));
    println!("{:?}", whole("level = error"));
}
$ cargo run -q
Ok((" OOPS", ("level", "error")))
Err(Error(Error { input: " OOPS", code: Eof }))
Ok(("", ("level", "error")))
```

A nom parser succeeding means it understood a prefix. `all_consuming` is the combinator that says this is the end: it runs the inner parser and then demands that nothing is left, failing with `Eof` when something is. Every top-level parse wants it, and leaving it out is the single most common way one of these parsers quietly accepts half its input.

## Where it stopped

The error has no position in it, but it has the input it stopped on, and that is the same thing:

```console runnable
$ cat src/main.rs
//! nomq: where the parser gave up.
use nom::IResult;
use nom::Parser;
use nom::bytes::complete::{tag, take_while1};
use nom::combinator::all_consuming;
use nom::sequence::separated_pair;

fn field(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
}

fn whole(input: &str) -> IResult<&str, (&str, &str)> {
    all_consuming(separated_pair(field, tag(" = "), field)).parse(input)
}

/// How far into the input the parser got before it stopped.
fn at(input: &str, rest: &str) -> usize {
    input.len() - rest.len()
}

fn main() {
    for line in [
        "level = error",
        "level == error",
        "level = error OOPS",
        "= error",
    ] {
        match whole(line) {
            Ok((_, (f, v))) => println!("{line:<20} field {f} value {v}"),
            Err(nom::Err::Error(e) | nom::Err::Failure(e)) => {
                println!(
                    "{line:<20} stops at byte {} ({:?})",
                    at(line, e.input),
                    e.code
                )
            }
            Err(nom::Err::Incomplete(_)) => println!("{line:<20} not finished"),
        }
    }
}
$ cargo run -q
level = error        field level value error
level == error       stops at byte 5 (Tag)
level = error OOPS   stops at byte 13 (Eof)
= error              stops at byte 0 (TakeWhile1)
```

`input.len() - rest.len()` is the byte offset, because the remaining input is a slice of the original. It is the span of the first lesson, reconstructed by subtraction.

What the error cannot tell you is what was expected. `Tag` means some literal did not match, not which one; `Eof` means something was left over, not what should have been there. That is the price of the whole approach: the parser is assembled out of anonymous pieces, so there is nobody to ask. The next lesson is about getting the message back, and it is the reason a hand-written parser is still a reasonable choice for a language people type by hand.

## The language, again

```console runnable
$ cat src/main.rs
//! nomq: the filter language of logq, built out of nom's combinators.
use nom::branch::alt;
use nom::bytes::complete::{tag, take_while1};
use nom::character::complete::{char, digit1, multispace0};
use nom::combinator::{all_consuming, map, map_res, value};
use nom::multi::separated_list1;
use nom::sequence::delimited;
use nom::{IResult, Parser};
use std::collections::BTreeMap;

/// How two things are compared.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Op {
    Eq,
    Gt,
    Lt,
}

/// The right-hand side of a comparison.
#[derive(Debug, Clone, PartialEq)]
enum Value {
    Text(String),
    Num(i64),
}

/// A filter: one comparison, or several that all have to hold.
#[derive(Debug, Clone, PartialEq)]
enum Expr {
    Cmp { field: String, op: Op, value: Value },
    And(Vec<Expr>),
}

/// The same parser, with any whitespace around it eaten.
fn ws<'a, P>(inner: P) -> impl Parser<&'a str, Output = P::Output, Error = P::Error>
where
    P: Parser<&'a str>,
{
    delimited(multispace0, inner, multispace0)
}

/// A field name: letters, digits, underscores and dots.
fn field(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
}

/// One of the three operators.
fn op(input: &str) -> IResult<&str, Op> {
    alt((
        value(Op::Eq, char('=')),
        value(Op::Gt, char('>')),
        value(Op::Lt, char('<')),
    ))
    .parse(input)
}

/// A quoted string, a number, or a bare word, in that order.
fn rhs(input: &str) -> IResult<&str, Value> {
    alt((
        map(
            delimited(char('"'), take_while1(|c| c != '"'), char('"')),
            |s: &str| Value::Text(s.to_string()),
        ),
        map_res(digit1, |s: &str| s.parse::<i64>().map(Value::Num)),
        map(field, |s: &str| Value::Text(s.to_string())),
    ))
    .parse(input)
}

/// field op value.
fn cmp(input: &str) -> IResult<&str, Expr> {
    (ws(field), ws(op), ws(rhs))
        .map(|(f, o, v)| Expr::Cmp {
            field: f.to_string(),
            op: o,
            value: v,
        })
        .parse(input)
}

/// One comparison or more, joined by "and".
fn expr(input: &str) -> IResult<&str, Expr> {
    separated_list1(ws(tag("and")), cmp)
        .map(|mut parts: Vec<Expr>| {
            if parts.len() == 1 {
                parts.remove(0)
            } else {
                Expr::And(parts)
            }
        })
        .parse(input)
}

/// The whole input, with nothing left over, or how far the parser got.
fn parse(input: &str) -> Result<Expr, usize> {
    match all_consuming(ws(expr)).parse(input) {
        Ok((_, e)) => Ok(e),
        Err(nom::Err::Error(e) | nom::Err::Failure(e)) => Err(input.len() - e.input.len()),
        Err(nom::Err::Incomplete(_)) => Err(input.len()),
    }
}

/// The text of a field, read as a number, if it is one.
fn as_number(s: &str) -> Option<i64> {
    s.parse().ok()
}

/// Whether the record satisfies the filter.
fn eval(expr: &Expr, record: &BTreeMap<String, String>) -> bool {
    match expr {
        Expr::And(parts) => parts.iter().all(|p| eval(p, record)),
        Expr::Cmp { field, op, value } => {
            let Some(have) = record.get(field) else {
                return false;
            };
            match (op, value) {
                (Op::Eq, Value::Text(s)) => have == s,
                (Op::Eq, Value::Num(n)) => as_number(have) == Some(*n),
                (Op::Gt, Value::Num(n)) => as_number(have).is_some_and(|h| h > *n),
                (Op::Lt, Value::Num(n)) => as_number(have).is_some_and(|h| h < *n),
                (Op::Gt, Value::Text(_)) => false,
                (Op::Lt, Value::Text(_)) => false,
            }
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some((source, pairs)) = args.split_first() else {
        println!("usage: nomq EXPR FIELD=VALUE...");
        return;
    };
    let mut record = BTreeMap::new();
    for pair in pairs {
        if let Some((name, value)) = pair.split_once('=') {
            record.insert(name.to_string(), value.to_string());
        }
    }
    match parse(source) {
        Ok(expr) => {
            let kept = if eval(&expr, &record) { "keep" } else { "drop" };
            println!("{kept}");
        }
        Err(at) => println!("the filter stops making sense at byte {at}"),
    }
}
$ cargo run -q -- "level = error" level=error bytes=900
keep
$ cargo run -q -- "level = error and bytes > 500" level=error bytes=900
keep
$ cargo run -q -- "level = error and bytes > 500" level=error bytes=100
drop
$ cargo run -q -- "msg = \"the disk is full\"" msg="the disk is full"
keep
$ cargo run -q -- "level == error" level=error
the filter stops making sense at byte 7
$ cargo run -q -- "level = error and" level=error
the filter stops making sense at byte 14
$ cargo run -q -- "level = error OOPS" level=error
the filter stops making sense at byte 14
```

That is the same grammar as the first lesson — the same operators, the same quoted strings, the same `and`, the same output — in about a hundred and forty lines against two hundred and fifty, and with no cursor, no token list and no index arithmetic anywhere in it. `rhs` holds the `alt` ordering that matters, `cmp` is a tuple, `expr` is a `separated_list1`, and `parse` is `all_consuming(ws(expr))` with the offset computed by subtraction.

What it gives up is in the last three runs. `level == error` stops at byte 7, `level = error and` at byte 14, `level = error OOPS` at byte 14, and not one of them says what was wanted there. The hand-written parser said that a comparison ends with a value, and named the field that needed an operator after it. Getting that back out of a combinator parser is work, and it is the next lesson.

```quiz
id: what-is-in-iresult
question: "A parser returns `Ok((rest, value))`. What is `rest`?"
options:
  - text: "The part of the input the parser did not consume, which the next parser receives"
    correct: true
  - text: "The part of the input the parser matched"
    correct: false
  - text: "The input from the beginning, so the parser can be run again"
    correct: false
  - text: "Whatever is left after the whole grammar has run"
    correct: false
explain: "A nom parser eats a prefix and hands back the tail, which is how parsers chain without a cursor. It also means a successful top-level parse can still have input left over, and only `all_consuming` makes that an error."
```

```quiz
id: alt-order
question: "`alt((word, number))` is given `500`. What comes back?"
options:
  - text: "The text `500`, because `word` matches digits too and `alt` keeps the first branch that succeeds"
    correct: true
  - text: "The number 500, because `alt` prefers the branch that matches the most"
    correct: false
  - text: "An error, because two branches match"
    correct: false
  - text: "The number 500, because `number` is more specific"
    correct: false
explain: "`alt` is ordered, not greedy: it tries the branches left to right and stops at the first success. The branch that can match the other's input goes last."
```

```quiz
id: why-all-consuming
question: "Why does nearly every top-level nom parser end in `all_consuming`?"
options:
  - text: "Without it a parse that understood only a prefix of the input succeeds, and the rest is silently dropped"
    correct: true
  - text: "Without it the parser leaks the input slice"
    correct: false
  - text: "It is what makes the error carry a position"
    correct: false
  - text: "It makes the parser run in one pass instead of two"
    correct: false
explain: "Success in nom means a prefix was understood. `all_consuming` adds the demand that nothing is left, which is the difference between parsing a filter and parsing the first half of one."
```

```quiz
id: offset-by-subtraction
question: "A nom error carries no position. How does the program report where the parse stopped?"
options:
  - text: "`input.len() - rest.len()`: the remaining input is a slice of the original, so the difference in lengths is the byte offset"
    correct: true
  - text: "By counting the newlines in the input before the error"
    correct: false
  - text: "By re-running the parse with a position-tracking input type, which is the only way"
    correct: false
  - text: "The error does carry one, under `Error::offset`"
    correct: false
explain: "It is the span of this module's first lesson, reconstructed by subtraction. What the error still cannot tell you is what was expected there."
```

```quiz
id: sequence-rewinds
question: "A tuple of three parsers is given input where the second one fails. Where is the input left?"
options:
  - text: "Where the whole sequence started — which is what makes `alt` work at all, because a branch that fails costs nothing"
    correct: true
  - text: "After the first parser, which succeeded"
    correct: false
  - text: "At the point the second parser gave up"
    correct: false
  - text: "At the end of the input, since the sequence cannot continue"
    correct: false
explain: "Each parser takes the input and gives back what is left, so a failing sequence simply never produces a new remainder. The caller still holds the one it passed in."
```

```quiz
id: take-while1-minimum
question: "What does the `1` in `take_while1` mean, and what goes wrong without it?"
options:
  - text: "At least one character: the version with no minimum succeeds on nothing at all, and inside a loop that is a parser that makes no progress and never ends"
    correct: true
  - text: "At most one character, so it takes a single byte when the test holds"
    correct: false
  - text: "One attempt, with no retry if the test fails"
    correct: false
  - text: "Nothing in particular: it is the name of the first of several variants"
    correct: false
explain: "The same `1` is in `many1`, `digit1` and `separated_list1`. A combinator that can succeed without consuming anything is the thing to check when a nom parser hangs."
```

```task
id: in-a-list
title: "One of these"
goal: |
  Add a second shape of comparison to `nomq`: `level in (error, warn)`, which holds when the field equals any of the values listed.

  - A list has at least one value in it, the values are separated by commas, and spacing is as free as everywhere else in the language.
  - The values are the ones the language already has: quoted strings, numbers and bare words.
  - `level in ()` is not a filter, and gives the same message as any other mistake.
  - Everything that parsed before still parses, and `and` still joins comparisons of either shape.
hints:
  - "This is a new variant of `Expr` — a field and a `Vec<Value>` — not a new operator, because an operator here is one character."
  - "`delimited` for the parentheses, `separated_list1` for the values, and the comma as the separator."
  - "`cmp` becomes an `alt` of the two shapes, and the rest of the parser does not change."
  - "In `eval`, the list holds when any of its values matches the field, which is `any` against the same comparison `Op::Eq` already does."
folder: /home/learner/lab/nomq
setup: |
  @include shared/lib.sh
  nomq_pkg in_list recognize
checks:
  - name: a value in the list and one outside it
    run: |
      @include shared/lib.sh
      fresh_nomq || exit 0
      $b 'level in (error, warn)' level=error
      $b 'level in (error, warn)' level=info
      $b 'bytes in (500, 900)' bytes=900
    expect: |
      keep
      drop
      keep
    timeout: 300
  - name: joined with and, and an empty list
    run: |
      @include shared/lib.sh
      fresh_nomq || exit 0
      $b 'level in (error, warn) and bytes > 500' level=warn bytes=900
      $b 'level in (error, warn) and bytes > 500' level=warn bytes=100
      $b 'level = error' level=error
      $b 'level in ()' level=error
    expect: |
      keep
      drop
      keep
      the filter stops making sense at byte 6
    timeout: 300
solution: |
  cd /home/learner/lab/nomq
  cat > src/main.rs <<'RS'
  //! nomq: the filter language of logq, built out of nom's combinators.
  use nom::branch::alt;
  use nom::bytes::complete::{tag, take_while1};
  use nom::character::complete::{char, digit1, multispace0};
  use nom::combinator::{all_consuming, map, map_res, value};
  use nom::multi::separated_list1;
  use nom::sequence::delimited;
  use nom::{IResult, Parser};
  use std::collections::BTreeMap;

  /// How two things are compared.
  #[derive(Debug, Clone, Copy, PartialEq)]
  enum Op {
      Eq,
      Gt,
      Lt,
  }

  /// The right-hand side of a comparison.
  #[derive(Debug, Clone, PartialEq)]
  enum Value {
      Text(String),
      Num(i64),
  }

  /// A filter: one comparison, or several that all have to hold.
  #[derive(Debug, Clone, PartialEq)]
  enum Expr {
      Cmp { field: String, op: Op, value: Value },
      In { field: String, values: Vec<Value> },
      And(Vec<Expr>),
  }

  /// The same parser, with any whitespace around it eaten.
  fn ws<'a, P>(inner: P) -> impl Parser<&'a str, Output = P::Output, Error = P::Error>
  where
      P: Parser<&'a str>,
  {
      delimited(multispace0, inner, multispace0)
  }

  /// A field name: letters, digits, underscores and dots.
  fn field(input: &str) -> IResult<&str, &str> {
      take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
  }

  /// One of the three operators.
  fn op(input: &str) -> IResult<&str, Op> {
      alt((
          value(Op::Eq, char('=')),
          value(Op::Gt, char('>')),
          value(Op::Lt, char('<')),
      ))
      .parse(input)
  }

  /// A quoted string, a number, or a bare word, in that order.
  fn rhs(input: &str) -> IResult<&str, Value> {
      alt((
          map(
              delimited(char('"'), take_while1(|c| c != '"'), char('"')),
              |s: &str| Value::Text(s.to_string()),
          ),
          map_res(digit1, |s: &str| s.parse::<i64>().map(Value::Num)),
          map(field, |s: &str| Value::Text(s.to_string())),
      ))
      .parse(input)
  }

  /// field op value.
  fn compare(input: &str) -> IResult<&str, Expr> {
      (ws(field), ws(op), ws(rhs))
          .map(|(f, o, v)| Expr::Cmp {
              field: f.to_string(),
              op: o,
              value: v,
          })
          .parse(input)
  }

  /// field in (value, value, ...).
  fn in_list(input: &str) -> IResult<&str, Expr> {
      (
          ws(field),
          ws(tag("in")),
          delimited(
              ws(char('(')),
              separated_list1(ws(char(',')), ws(rhs)),
              ws(char(')')),
          ),
      )
          .map(|(f, _, values)| Expr::In {
              field: f.to_string(),
              values,
          })
          .parse(input)
  }

  /// Either shape of comparison, the longer one tried first.
  fn cmp(input: &str) -> IResult<&str, Expr> {
      alt((in_list, compare)).parse(input)
  }

  /// One comparison or more, joined by "and".
  fn expr(input: &str) -> IResult<&str, Expr> {
      separated_list1(ws(tag("and")), cmp)
          .map(|mut parts: Vec<Expr>| {
              if parts.len() == 1 {
                  parts.remove(0)
              } else {
                  Expr::And(parts)
              }
          })
          .parse(input)
  }

  /// The whole input, with nothing left over, or how far the parser got.
  fn parse(input: &str) -> Result<Expr, usize> {
      match all_consuming(ws(expr)).parse(input) {
          Ok((_, e)) => Ok(e),
          Err(nom::Err::Error(e) | nom::Err::Failure(e)) => Err(input.len() - e.input.len()),
          Err(nom::Err::Incomplete(_)) => Err(input.len()),
      }
  }

  /// The text of a field, read as a number, if it is one.
  fn as_number(s: &str) -> Option<i64> {
      s.parse().ok()
  }

  /// Whether the record satisfies the filter.
  fn eval(expr: &Expr, record: &BTreeMap<String, String>) -> bool {
      match expr {
          Expr::And(parts) => parts.iter().all(|p| eval(p, record)),
          Expr::In { field, values } => {
              let Some(have) = record.get(field) else {
                  return false;
              };
              values.iter().any(|v| match v {
                  Value::Text(s) => have == s,
                  Value::Num(n) => as_number(have) == Some(*n),
              })
          }
          Expr::Cmp { field, op, value } => {
              let Some(have) = record.get(field) else {
                  return false;
              };
              match (op, value) {
                  (Op::Eq, Value::Text(s)) => have == s,
                  (Op::Eq, Value::Num(n)) => as_number(have) == Some(*n),
                  (Op::Gt, Value::Num(n)) => as_number(have).is_some_and(|h| h > *n),
                  (Op::Lt, Value::Num(n)) => as_number(have).is_some_and(|h| h < *n),
                  (Op::Gt, Value::Text(_)) => false,
                  (Op::Lt, Value::Text(_)) => false,
              }
          }
      }
  }

  fn main() {
      let args: Vec<String> = std::env::args().skip(1).collect();
      let Some((source, pairs)) = args.split_first() else {
          println!("usage: nomq EXPR FIELD=VALUE...");
          return;
      };
      let mut record = BTreeMap::new();
      for pair in pairs {
          if let Some((name, value)) = pair.split_once('=') {
              record.insert(name.to_string(), value.to_string());
          }
      }
      match parse(source) {
          Ok(expr) => {
              let kept = if eval(&expr, &record) { "keep" } else { "drop" };
              println!("{kept}");
          }
          Err(at) => println!("the filter stops making sense at byte {at}"),
      }
  }
  RS
  cargo build -q
```

```task
id: negative-numbers
title: "Below zero"
goal: |
  `bytes > -5` does not parse, because the number parser is `digit1` and a minus sign is not a digit. Teach it about negative numbers.

  - A number may have one minus sign in front of it.
  - A number without one still parses, and a bare word is still a bare word.
  - Nothing else about the grammar changes.
hints:
  - "`opt(..)` is a parser that succeeds whether or not its inner parser matched."
  - "A sequence gives back a tuple of its parts, and `recognize` throws that tuple away and gives back the text the whole sequence covered — which is what `parse::<i64>` wants."
  - "The pieces go together as `recognize((opt(char('-')), digit1))`, with `map_res` around it as before."
folder: /home/learner/lab/nomq
setup: |
  @include shared/lib.sh
  nomq_pkg in_list recognize
checks:
  - name: a negative number on either side of the comparison
    run: |
      @include shared/lib.sh
      fresh_nomq || exit 0
      $b 'bytes > -5' bytes=0
      $b 'bytes > -5' bytes=-10
      $b 'offset = -1' offset=-1
    expect: |
      keep
      drop
      keep
    timeout: 300
  - name: the rest of the language is as it was
    run: |
      @include shared/lib.sh
      fresh_nomq || exit 0
      $b 'bytes > 500' bytes=900
      $b 'level = error' level=error
    expect: |
      keep
      keep
    timeout: 300
solution: |
  cd /home/learner/lab/nomq
  cat > src/main.rs <<'RS'
  //! nomq: the filter language of logq, built out of nom's combinators.
  use nom::branch::alt;
  use nom::bytes::complete::{tag, take_while1};
  use nom::character::complete::{char, digit1, multispace0};
  use nom::combinator::{all_consuming, map, map_res, opt, recognize, value};
  use nom::multi::separated_list1;
  use nom::sequence::delimited;
  use nom::{IResult, Parser};
  use std::collections::BTreeMap;

  /// How two things are compared.
  #[derive(Debug, Clone, Copy, PartialEq)]
  enum Op {
      Eq,
      Gt,
      Lt,
  }

  /// The right-hand side of a comparison.
  #[derive(Debug, Clone, PartialEq)]
  enum Value {
      Text(String),
      Num(i64),
  }

  /// A filter: one comparison, or several that all have to hold.
  #[derive(Debug, Clone, PartialEq)]
  enum Expr {
      Cmp { field: String, op: Op, value: Value },
      And(Vec<Expr>),
  }

  /// The same parser, with any whitespace around it eaten.
  fn ws<'a, P>(inner: P) -> impl Parser<&'a str, Output = P::Output, Error = P::Error>
  where
      P: Parser<&'a str>,
  {
      delimited(multispace0, inner, multispace0)
  }

  /// A field name: letters, digits, underscores and dots.
  fn field(input: &str) -> IResult<&str, &str> {
      take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.').parse(input)
  }

  /// One of the three operators.
  fn op(input: &str) -> IResult<&str, Op> {
      alt((
          value(Op::Eq, char('=')),
          value(Op::Gt, char('>')),
          value(Op::Lt, char('<')),
      ))
      .parse(input)
  }

  /// A whole number, with a minus in front of it or without.
  fn number(input: &str) -> IResult<&str, Value> {
      map_res(recognize((opt(char('-')), digit1)), |s: &str| {
          s.parse::<i64>().map(Value::Num)
      })
      .parse(input)
  }

  /// A quoted string, a number, or a bare word, in that order.
  fn rhs(input: &str) -> IResult<&str, Value> {
      alt((
          map(
              delimited(char('"'), take_while1(|c| c != '"'), char('"')),
              |s: &str| Value::Text(s.to_string()),
          ),
          number,
          map(field, |s: &str| Value::Text(s.to_string())),
      ))
      .parse(input)
  }

  /// field op value.
  fn cmp(input: &str) -> IResult<&str, Expr> {
      (ws(field), ws(op), ws(rhs))
          .map(|(f, o, v)| Expr::Cmp {
              field: f.to_string(),
              op: o,
              value: v,
          })
          .parse(input)
  }

  /// One comparison or more, joined by "and".
  fn expr(input: &str) -> IResult<&str, Expr> {
      separated_list1(ws(tag("and")), cmp)
          .map(|mut parts: Vec<Expr>| {
              if parts.len() == 1 {
                  parts.remove(0)
              } else {
                  Expr::And(parts)
              }
          })
          .parse(input)
  }

  /// The whole input, with nothing left over, or how far the parser got.
  fn parse(input: &str) -> Result<Expr, usize> {
      match all_consuming(ws(expr)).parse(input) {
          Ok((_, e)) => Ok(e),
          Err(nom::Err::Error(e) | nom::Err::Failure(e)) => Err(input.len() - e.input.len()),
          Err(nom::Err::Incomplete(_)) => Err(input.len()),
      }
  }

  /// The text of a field, read as a number, if it is one.
  fn as_number(s: &str) -> Option<i64> {
      s.parse().ok()
  }

  /// Whether the record satisfies the filter.
  fn eval(expr: &Expr, record: &BTreeMap<String, String>) -> bool {
      match expr {
          Expr::And(parts) => parts.iter().all(|p| eval(p, record)),
          Expr::Cmp { field, op, value } => {
              let Some(have) = record.get(field) else {
                  return false;
              };
              match (op, value) {
                  (Op::Eq, Value::Text(s)) => have == s,
                  (Op::Eq, Value::Num(n)) => as_number(have) == Some(*n),
                  (Op::Gt, Value::Num(n)) => as_number(have).is_some_and(|h| h > *n),
                  (Op::Lt, Value::Num(n)) => as_number(have).is_some_and(|h| h < *n),
                  (Op::Gt, Value::Text(_)) => false,
                  (Op::Lt, Value::Text(_)) => false,
              }
          }
      }
  }

  fn main() {
      let args: Vec<String> = std::env::args().skip(1).collect();
      let Some((source, pairs)) = args.split_first() else {
          println!("usage: nomq EXPR FIELD=VALUE...");
          return;
      };
      let mut record = BTreeMap::new();
      for pair in pairs {
          if let Some((name, value)) = pair.split_once('=') {
              record.insert(name.to_string(), value.to_string());
          }
      }
      match parse(source) {
          Ok(expr) => {
              let kept = if eval(&expr, &record) { "keep" } else { "drop" };
              println!("{kept}");
          }
          Err(at) => println!("the filter stops making sense at byte {at}"),
      }
  }
  RS
  cargo build -q
```
