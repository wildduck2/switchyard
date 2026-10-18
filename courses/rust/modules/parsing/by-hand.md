---
id: by-hand
title: "By hand"
summary: "A parser is the part of a program that turns text somebody typed into a structure the rest of the program can act on. This lesson writes one twice over for the filter language of `logq` — a lexer that cuts the input into tokens and remembers where each one came from, and a recursive-descent parser that builds a tree out of them — with nothing but the standard library. By the end `filter` parses `level = error and bytes > 500`, says which record it keeps, and names the exact byte where a mistake begins."
minutes: 55
objectives:
  - "Walk a string by byte offset with `char_indices`, and say why a position is a byte and not a character"
  - "Write a lexer that turns an input into a `Vec<Token>`, each token carrying the span it covers"
  - "Return a lexing failure as a `Result` with the position of the first thing that was not a token"
  - "Write a recursive-descent parser over those tokens, with `peek` and `bump` as its whole interface"
  - "Build an AST of your own enums, and keep the span that each node came from"
  - "Evaluate the tree against one record, and tell a parse failure from a record that simply does not match"
sources:
  - title: "std, str::char_indices"
    url: https://doc.rust-lang.org/std/primitive.str.html#method.char_indices
  - title: "std, str::find"
    url: https://doc.rust-lang.org/std/primitive.str.html#method.find
  - title: "std, str::split_once"
    url: https://doc.rust-lang.org/std/primitive.str.html#method.split_once
  - title: "std, str::parse"
    url: https://doc.rust-lang.org/std/primitive.str.html#method.parse
  - title: "std, char::len_utf8"
    url: https://doc.rust-lang.org/std/primitive.char.html#method.len_utf8
  - title: "std, Iterator::take_while"
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.take_while
  - title: "std, macro matches"
    url: https://doc.rust-lang.org/std/macro.matches.html
  - title: "The Rust Reference, let statements"
    url: https://doc.rust-lang.org/reference/statements.html#let-statements
  - title: "std, BTreeMap"
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html
resources:
  - title: "Crafting Interpreters, Scanning"
    url: https://craftinginterpreters.com/scanning.html
    kind: book
    note: "A whole chapter on the loop this lesson's `lex` is, written for a bigger language; the vocabulary is the one everybody uses."
  - title: "Crafting Interpreters, Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
    kind: book
    note: "Recursive descent from nothing, including the precedence this lesson leaves for later."
  - title: "std, primitive str"
    url: https://doc.rust-lang.org/std/primitive.str.html
    kind: docs
    note: "Everything a lexer does to a string is a method on this page; read `is_char_boundary` and `get` next to the slicing this lesson does."
---

## Text somebody typed

The tool `[[capstone-cli]]` built takes a filter on the command line: `-w level=error`, as many times as you like, every one of them having to hold. Each value is split on the first `=` and that is the whole of it — a field name on the left, the text it has to equal on the right. It is enough for most of what a person wants, and it runs out the moment they want something it cannot say: this level or that one, a number over a limit, a message containing a word.

What they want to write is a sentence:

```text
level = error and bytes > 500
```

Which is text somebody typed, and that is the problem. The rest of a program wants a structure: a thing it can walk, holding a field name here and a number there, which it can run against a record and get a yes or a no. Getting from one to the other is parsing, and this module does it four ways — by hand here, with regular expressions, with nom's combinators, and from a grammar file with pest. Doing it by hand first is worth the hour: every library after this one is automating the two steps you are about to write, and the vocabulary they use is the vocabulary of these two functions.

The two steps are a lexer and a parser. The lexer reads characters and produces tokens: the smallest pieces that mean something on their own, each one knowing where it came from. The parser reads tokens and produces a tree, where the shape of the tree is the meaning of the sentence. Neither step knows anything about the other's job, which is why each is small enough to read.

The language of this module, in full, is this:

```text
expression  := or
or          := and ("or" and)*
and         := not ("and" not)*
not         := "not" not | primary
primary     := "(" expression ")" | comparison
comparison  := field operator value
operator    := "=" | "!=" | ">" | "<" | ">=" | "<=" | "contains"
field       := word ("." word)*
value       := word | number | string
```

This lesson builds the bottom half of it — a comparison, and comparisons joined by `and`. `or`, `not`, parentheses and the precedence between them are the fifth lesson, where they belong, because they are the part that needs recursion written carefully rather than written twice.

## Where everything is

Before any of it, one thing about strings. A position in a Rust string is a byte offset, not a character count, and the two are the same number only until somebody types a word with an accent in it:

```console runnable
$ cat src/main.rs
//! filter: the input, one character at a time, and where each one is.
fn main() {
    let input = "level = error";
    for (i, c) in input.char_indices() {
        print!("{i}:{c} ");
    }
    println!();
    let other = "service = café";
    for (i, c) in other.char_indices() {
        print!("{i}:{c} ");
    }
    println!();
    println!(
        "{} bytes, {} characters",
        other.len(),
        other.chars().count()
    );
    println!("the value is {:?}", &other[10..]);
}
$ cargo run -q
0:l 1:e 2:v 3:e 4:l 5:  6:= 7:  8:e 9:r 10:r 11:o 12:r 
0:s 1:e 2:r 3:v 4:i 5:c 6:e 7:  8:= 9:  10:c 11:a 12:f 13:é 
15 bytes, 14 characters
the value is "café"
```

`char_indices` walks the characters and hands back each one with the byte offset it starts at. In `level = error` every character is one byte, so the offsets count up by one. In `service = café` they count up by one until the `é`, which is two bytes, and the string is 15 bytes long while being 14 characters long.

That is why every position in this lesson is a byte offset. Slicing wants bytes — `&other[10..]` is the value `café`, and it works because 10 is an offset `char_indices` gave us. A character count would have been wrong by one by the end of the string, and `&other[..]` with an offset in the middle of the `é` would not be wrong, it would panic. Positions from `char_indices`, positions from `find`, and the `len()` of a string are all the same kind of number, and that kind is bytes.

Here is the whole lesson in one picture: the string, the tokens cut out of it, and the tree built from the tokens, with every piece holding on to the bytes it came from.

```diagram bytes-to-tree
One filter through both passes: the bytes, the tokens cut out of them, and the tree, with every piece keeping the range it came from.
```

## Tokens

A token is a piece of the input that means something on its own: a word, a number, a quoted string, an operator. The lexer's whole job is to turn the input into a list of them, and to say where each one was:

```console runnable
$ cat src/main.rs
//! filter: a line of the filter language, cut into tokens.

/// Where a piece of the input came from, as byte offsets into it.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Span {
    start: usize,
    end: usize,
}

/// One piece of a filter expression.
#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Word(String),
    Text(String),
    Num(i64),
    Eq,
    Gt,
    Lt,
}

/// A token, and where it was.
#[derive(Debug, Clone, PartialEq)]
struct Token {
    tok: Tok,
    span: Span,
}

/// What the input was not, and where it stopped being it.
#[derive(Debug, PartialEq)]
struct LexError {
    message: String,
    at: usize,
}

/// The characters a bare word is made of.
fn word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_' || c == '.'
}

/// Every token in the input, or the first thing that was not one.
fn lex(input: &str) -> Result<Vec<Token>, LexError> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < input.len() {
        let rest = &input[i..];
        let c = rest.chars().next().unwrap();
        if c.is_whitespace() {
            i += c.len_utf8();
        } else if c == '=' || c == '>' || c == '<' {
            let tok = match c {
                '=' => Tok::Eq,
                '>' => Tok::Gt,
                _ => Tok::Lt,
            };
            out.push(Token {
                tok,
                span: Span {
                    start: i,
                    end: i + 1,
                },
            });
            i += 1;
        } else if c == '"' {
            let Some(len) = rest[1..].find('"') else {
                return Err(LexError {
                    message: "this string never ends".to_string(),
                    at: i,
                });
            };
            let end = i + len + 2;
            out.push(Token {
                tok: Tok::Text(rest[1..len + 1].to_string()),
                span: Span { start: i, end },
            });
            i = end;
        } else if c.is_ascii_digit() {
            let len = rest.chars().take_while(|c| c.is_ascii_digit()).count();
            let Ok(n) = rest[..len].parse::<i64>() else {
                return Err(LexError {
                    message: "this number is too big".to_string(),
                    at: i,
                });
            };
            out.push(Token {
                tok: Tok::Num(n),
                span: Span {
                    start: i,
                    end: i + len,
                },
            });
            i += len;
        } else if word_char(c) {
            let len: usize = rest
                .chars()
                .take_while(|c| word_char(*c))
                .map(|c| c.len_utf8())
                .sum();
            out.push(Token {
                tok: Tok::Word(rest[..len].to_string()),
                span: Span {
                    start: i,
                    end: i + len,
                },
            });
            i += len;
        } else {
            return Err(LexError {
                message: format!("nothing in a filter starts with {c}"),
                at: i,
            });
        }
    }
    Ok(out)
}

fn main() {
    let input: Vec<String> = std::env::args().skip(1).collect();
    let input = input.join(" ");
    match lex(&input) {
        Ok(tokens) => {
            for t in &tokens {
                println!("{:>2}..{:<3} {:?}", t.span.start, t.span.end, t.tok);
            }
        }
        Err(e) => println!("{} at {}", e.message, e.at),
    }
}
$ cargo run -q -- 'level = error'
 0..5   Word("level")
 6..7   Eq
 8..13  Word("error")
$ cargo run -q -- 'bytes > 500 and msg = "the disk is full"'
 0..5   Word("bytes")
 6..7   Gt
 8..11  Num(500)
12..15  Word("and")
16..19  Word("msg")
20..21  Eq
22..40  Text("the disk is full")
$ cargo run -q -- 'service.name = api'
 0..12  Word("service.name")
13..14  Eq
15..18  Word("api")
```

There is a lot in that file, so take it a piece at a time.

`Span` is two byte offsets: where a piece of the input starts, and where it ends. It derives `Copy`, because it is two `usize`s and passing it around by value is what you want. Nothing in the language needs a span yet — that is the fourth lesson, where a span becomes an error message with a caret under the mistake — but a lexer that does not record spans is a lexer you have to write again when you do need them, so it records them from the start.

`Tok` is what the piece was: a bare `Word` like `level`, a quoted `Text`, a `Num`, or one of the three operators. `Token` is a `Tok` with its `Span`. Keeping them as two types is a small thing that pays: everywhere the parser matches on what a token is, it matches on `tok` and the span comes along untouched.

`lex` is one loop over the input with one cursor, `i`, which is a byte offset. Each turn of the loop looks at `rest`, the input from `i` onwards, takes its first character, and decides what to do by what that character is:

- Whitespace is skipped, and `i` moves on by `c.len_utf8()` rather than by 1, because a Unicode space can be more than one byte.
- `=`, `>` and `<` are one byte each, so the token's span is `i` to `i + 1`.
- A `"` starts a string, and the string ends at the next `"`. `rest[1..].find('"')` is the offset of the closing quote counted from after the opening one, which is also the length of the text between them. The token's text is `rest[1..len + 1]` and its span runs to `i + len + 2` — the two being the two quotes, which are part of the token even though they are not part of its text. No closing quote is a failure, and the position reported is the opening quote: the mistake is the string, not the end of the input.
- A digit starts a number. `take_while` counts the digits, `parse` turns them into an `i64`, and a number too big for an `i64` is a failure with a message of its own. Lexing a number is the first place a lexer can fail on input that looks perfectly reasonable.
- A word character — a letter, a digit, `_` or `.` — starts a word. The `.` is in there so that `service.name` is one token rather than three, which is what the grammar's `field := word ("." word)*` means in practice.
- Anything else is a failure, and the message names the character.

Three things worth noticing about the shape of it. The function returns `Result<Vec<Token>, LexError>`, so the caller gets either every token or the first problem, never a half-lexed list. Nothing in it allocates until it has to: the words and strings are copied into `String`s, which keeps the tokens independent of the input, and a lexer that wanted to avoid even that would hold `&'a str` slices and carry the input's lifetime through every token. And `lex` knows nothing about the language's grammar — `error and bytes` is three tokens whether or not `and` is allowed there. Deciding what is allowed is the parser's job.

## When the input is not the language

Each of the three failures above produces a message and a position:

```console runnable
$ cargo run -q -- 'level = error;'
nothing in a filter starts with ; at 13
$ cargo run -q -- 'msg = "unfinished'
this string never ends at 6
$ cargo run -q -- 'bytes > 99999999999999999999'
this number is too big at 8
```

A semicolon is not in the language, and the message names it and says where. The unterminated string reports the quote that opened it, at offset 6, rather than the end of the input — when the mistake is a missing closing quote, pointing at the end tells the person nothing they did not know. The oversized number is lexed as a number and then refused by `parse`, which is a reminder that a lexer is not only pattern-matching: it builds values, and building a value can fail.

What none of these are is a panic. The lexer slices the input a great deal, and slicing is one of the few things in safe Rust that can bring a program down — `&input[i..]` where `i` is in the middle of a character panics with a byte index message. Every offset here comes from either `char_indices`, `find`, or arithmetic on a character's own `len_utf8`, so every one of them is a character boundary. That is not an accident, and it is the first thing to check in a lexer that panics on somebody's name.

## A tree instead of a list

The tokens are a flat list, and the language is not flat. What the parser produces instead is this:

```console runnable
$ cat src/main.rs
//! filter: tokens, and the tree they make.

/// Where a piece of the input came from, as byte offsets into it.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Span {
    start: usize,
    end: usize,
}

/// One piece of a filter expression.
#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Word(String),
    Text(String),
    Num(i64),
    Eq,
    Gt,
    Lt,
}

/// A token, and where it was.
#[derive(Debug, Clone, PartialEq)]
struct Token {
    tok: Tok,
    span: Span,
}

/// What the input was not, and where it stopped being it.
#[derive(Debug, PartialEq)]
struct LexError {
    message: String,
    at: usize,
}

/// How a comparison compares.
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

/// What a filter says.
#[derive(Debug, PartialEq)]
enum Expr {
    Cmp { field: String, op: Op, value: Value },
    And(Vec<Expr>),
}

/// What the tokens were not, and where.
#[derive(Debug, PartialEq)]
struct ParseError {
    message: String,
    at: usize,
}

/// The characters a bare word is made of.
fn word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_' || c == '.'
}

/// Every token in the input, or the first thing that was not one.
fn lex(input: &str) -> Result<Vec<Token>, LexError> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < input.len() {
        let rest = &input[i..];
        let c = rest.chars().next().unwrap();
        if c.is_whitespace() {
            i += c.len_utf8();
        } else if c == '=' || c == '>' || c == '<' {
            let tok = match c {
                '=' => Tok::Eq,
                '>' => Tok::Gt,
                _ => Tok::Lt,
            };
            out.push(Token {
                tok,
                span: Span {
                    start: i,
                    end: i + 1,
                },
            });
            i += 1;
        } else if c == '"' {
            let Some(len) = rest[1..].find('"') else {
                return Err(LexError {
                    message: "this string never ends".to_string(),
                    at: i,
                });
            };
            let end = i + len + 2;
            out.push(Token {
                tok: Tok::Text(rest[1..len + 1].to_string()),
                span: Span { start: i, end },
            });
            i = end;
        } else if c.is_ascii_digit() {
            let len = rest.chars().take_while(|c| c.is_ascii_digit()).count();
            let Ok(n) = rest[..len].parse::<i64>() else {
                return Err(LexError {
                    message: "this number is too big".to_string(),
                    at: i,
                });
            };
            out.push(Token {
                tok: Tok::Num(n),
                span: Span {
                    start: i,
                    end: i + len,
                },
            });
            i += len;
        } else if word_char(c) {
            let len: usize = rest
                .chars()
                .take_while(|c| word_char(*c))
                .map(|c| c.len_utf8())
                .sum();
            out.push(Token {
                tok: Tok::Word(rest[..len].to_string()),
                span: Span {
                    start: i,
                    end: i + len,
                },
            });
            i += len;
        } else {
            return Err(LexError {
                message: format!("nothing in a filter starts with {c}"),
                at: i,
            });
        }
    }
    Ok(out)
}

/// The tokens of one input, and how far through them the parser is.
struct Parser<'a> {
    input: &'a str,
    tokens: Vec<Token>,
    pos: usize,
}

impl<'a> Parser<'a> {
    /// The token the parser is looking at.
    fn peek(&self) -> Option<&Token> {
        self.tokens.get(self.pos)
    }

    /// The token the parser is looking at, moving past it.
    fn bump(&mut self) -> Option<Token> {
        let t = self.tokens.get(self.pos).cloned();
        if t.is_some() {
            self.pos += 1;
        }
        t
    }

    /// Where the next token starts, or the end of the input.
    fn at(&self) -> usize {
        match self.peek() {
            Some(t) => t.span.start,
            None => self.input.len(),
        }
    }

    /// The input a span covers.
    fn text(&self, span: Span) -> &str {
        &self.input[span.start..span.end]
    }

    /// Whether the token ahead is the word and.
    fn at_and(&self) -> bool {
        matches!(self.peek(), Some(Token { tok: Tok::Word(w), .. }) if w == "and")
    }

    /// comparison ("and" comparison)*, with nothing left over
    fn expr(&mut self) -> Result<Expr, ParseError> {
        let mut parts = Vec::new();
        parts.push(self.cmp()?);
        while self.at_and() {
            self.bump();
            parts.push(self.cmp()?);
        }
        if let Some(t) = self.peek() {
            return Err(ParseError {
                message: format!("{} is not and", self.text(t.span)),
                at: t.span.start,
            });
        }
        if parts.len() == 1 {
            Ok(parts.remove(0))
        } else {
            Ok(Expr::And(parts))
        }
    }

    /// field op value
    fn cmp(&mut self) -> Result<Expr, ParseError> {
        let at = self.at();
        let Some(Token {
            tok: Tok::Word(field),
            ..
        }) = self.bump()
        else {
            return Err(ParseError {
                message: "a comparison starts with a field name".to_string(),
                at,
            });
        };
        let at = self.at();
        let op = match self.bump() {
            Some(Token { tok: Tok::Eq, .. }) => Op::Eq,
            Some(Token { tok: Tok::Gt, .. }) => Op::Gt,
            Some(Token { tok: Tok::Lt, .. }) => Op::Lt,
            _ => {
                return Err(ParseError {
                    message: format!("{field} needs =, > or < after it"),
                    at,
                });
            }
        };
        let at = self.at();
        let value = match self.bump() {
            Some(Token {
                tok: Tok::Text(s), ..
            }) => Value::Text(s),
            Some(Token {
                tok: Tok::Word(w), ..
            }) => Value::Text(w),
            Some(Token {
                tok: Tok::Num(n), ..
            }) => Value::Num(n),
            _ => {
                return Err(ParseError {
                    message: "a comparison ends with a value".to_string(),
                    at,
                });
            }
        };
        Ok(Expr::Cmp { field, op, value })
    }
}

/// The whole input, lexed and parsed.
fn parse(input: &str) -> Result<Expr, ParseError> {
    let tokens = lex(input).map_err(|e| ParseError {
        message: e.message,
        at: e.at,
    })?;
    let mut p = Parser {
        input,
        tokens,
        pos: 0,
    };
    p.expr()
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let input = args.join(" ");
    match parse(&input) {
        Ok(expr) => println!("{expr:?}"),
        Err(e) => println!("{} at {}", e.message, e.at),
    }
}
$ cargo run -q -- 'level = error'
Cmp { field: "level", op: Eq, value: Text("error") }
$ cargo run -q -- 'level = error and bytes > 500'
And([Cmp { field: "level", op: Eq, value: Text("error") }, Cmp { field: "bytes", op: Gt, value: Num(500) }])
```

The three types above `Parser` are the tree — an abstract syntax tree, which is the usual name for it, abstract because it keeps what the sentence means and drops how it was written. `Op` is which comparison. `Value` is what the right-hand side was, text or a number, which is where the lexer's `Text` and `Num` end up. `Expr` is a comparison or a list of expressions joined by `and`, and because `Expr::And` holds a `Vec<Expr>` it is a recursive type: the tree is as deep as the sentence is nested.

`Parser` is the tokens, the input they came from, and a position in the list. Those three fields and four short methods are the whole machine:

- `peek` is the token the parser is looking at, borrowed, without moving.
- `bump` is the same token, cloned and owned, moving past it. Owned, because the parser takes the `String` out of a `Word` and puts it in the tree, which it cannot do through a borrow.
- `at` is where the next token starts, or the end of the input when there are no tokens left. Every error the parser produces uses it, which is what makes `level = ` point at the end of the input rather than nowhere.
- `text` is the input a span covers. It is the reason `Parser` holds the input at all, and it turns a span back into the characters the person typed, which is what an error message wants to quote.

`expr` is the grammar's `comparison ("and" comparison)*`, written as a loop: parse a comparison, then while the next token is the word `and`, move past it and parse another. `at_and` is that condition as its own method — `matches!` with a guard, which reads as what it is and avoids borrowing `self` while the loop body wants it mutably. When the loop stops and there is still a token left, that token is the error: nothing else in this language may follow a comparison.

`cmp` is `field operator value`, and its three steps are three `bump`s with a different complaint for each. `let Some(Token { tok: Tok::Word(field), .. }) = self.bump() else { … }` is a let-else over a nested pattern: it takes the field name out of the token when the token is a word, and when it is anything else — a number, an operator, nothing at all — the `else` branch returns the error. Reading that one line is most of what you need to write a parser like this: a pattern that describes the token you want, a position captured before the `bump`, and a message that says what was expected rather than what was found.

The collapse at the end of `expr` is a small design decision worth naming. One comparison parses to that comparison, not to an `And` of one, so `level = error` and `level = error and bytes > 500` produce the two shapes you would draw on paper. A parser that always produced `And(vec)` would be easier to write and harder to read the output of.

## The mistakes a parser has to name

The parser's error messages are its interface for everybody who types the language wrong, which is everybody:

```console runnable
$ cargo run -q -- 'level'
level needs =, > or < after it at 5
$ cargo run -q -- 'level ='
a comparison ends with a value at 7
$ cargo run -q -- '= error'
a comparison starts with a field name at 0
$ cargo run -q -- 'level == error'
a comparison ends with a value at 7
$ cargo run -q -- 'level = error or level = warn'
or is not and at 14
```

Five inputs, five different complaints. `level` alone runs out of tokens looking for an operator, and the position is 5 — the end of the input, which is where `at` falls back to. `level =` runs out looking for a value, at 7. `= error` never had a field name, and the position is 0, the token that was there instead. `level == error` lexed fine, as four tokens, and failed as a value, pointing at the second `=` at offset 7. `level = error or level = warn` is the one that matters most: it parsed a whole comparison, found a token that was not `and`, and named it at offset 14 — which is exactly the error a language without `or` should give, and exactly the error that will stop being an error in the fifth lesson.

The one thing missing is a caret under the offending byte, drawn from the span. That is the fourth lesson of this module, with the rest of what a good error does.

## Running it against a record

A tree the program cannot act on is a parlour trick. The record is a `BTreeMap<String, String>` — the shape `[[capstone-cli]]`'s `Record` keeps its fields in — and evaluating the filter against it is a walk of the tree:

```console runnable
$ cat src/main.rs
//! filter: the filter language of logq, parsed and run against one record.
use std::collections::BTreeMap;

/// Where a piece of the input came from, as byte offsets into it.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Span {
    start: usize,
    end: usize,
}

/// One piece of a filter expression.
#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Word(String),
    Text(String),
    Num(i64),
    Eq,
    Gt,
    Lt,
}

/// A token, and where it was.
#[derive(Debug, Clone, PartialEq)]
struct Token {
    tok: Tok,
    span: Span,
}

/// What the input was not, and where it stopped being it.
#[derive(Debug, PartialEq)]
struct LexError {
    message: String,
    at: usize,
}

/// How a comparison compares.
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

/// What a filter says.
#[derive(Debug, PartialEq)]
enum Expr {
    Cmp { field: String, op: Op, value: Value },
    And(Vec<Expr>),
}

/// What the tokens were not, and where.
#[derive(Debug, PartialEq)]
struct ParseError {
    message: String,
    at: usize,
}

/// The characters a bare word is made of.
fn word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_' || c == '.'
}

/// Every token in the input, or the first thing that was not one.
fn lex(input: &str) -> Result<Vec<Token>, LexError> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < input.len() {
        let rest = &input[i..];
        let c = rest.chars().next().unwrap();
        if c.is_whitespace() {
            i += c.len_utf8();
        } else if c == '=' || c == '>' || c == '<' {
            let tok = match c {
                '=' => Tok::Eq,
                '>' => Tok::Gt,
                _ => Tok::Lt,
            };
            out.push(Token {
                tok,
                span: Span {
                    start: i,
                    end: i + 1,
                },
            });
            i += 1;
        } else if c == '"' {
            let Some(len) = rest[1..].find('"') else {
                return Err(LexError {
                    message: "this string never ends".to_string(),
                    at: i,
                });
            };
            let end = i + len + 2;
            out.push(Token {
                tok: Tok::Text(rest[1..len + 1].to_string()),
                span: Span { start: i, end },
            });
            i = end;
        } else if c.is_ascii_digit() {
            let len = rest.chars().take_while(|c| c.is_ascii_digit()).count();
            let Ok(n) = rest[..len].parse::<i64>() else {
                return Err(LexError {
                    message: "this number is too big".to_string(),
                    at: i,
                });
            };
            out.push(Token {
                tok: Tok::Num(n),
                span: Span {
                    start: i,
                    end: i + len,
                },
            });
            i += len;
        } else if word_char(c) {
            let len: usize = rest
                .chars()
                .take_while(|c| word_char(*c))
                .map(|c| c.len_utf8())
                .sum();
            out.push(Token {
                tok: Tok::Word(rest[..len].to_string()),
                span: Span {
                    start: i,
                    end: i + len,
                },
            });
            i += len;
        } else {
            return Err(LexError {
                message: format!("nothing in a filter starts with {c}"),
                at: i,
            });
        }
    }
    Ok(out)
}

/// The tokens of one input, and how far through them the parser is.
struct Parser<'a> {
    input: &'a str,
    tokens: Vec<Token>,
    pos: usize,
}

impl<'a> Parser<'a> {
    /// The token the parser is looking at.
    fn peek(&self) -> Option<&Token> {
        self.tokens.get(self.pos)
    }

    /// The token the parser is looking at, moving past it.
    fn bump(&mut self) -> Option<Token> {
        let t = self.tokens.get(self.pos).cloned();
        if t.is_some() {
            self.pos += 1;
        }
        t
    }

    /// Where the next token starts, or the end of the input.
    fn at(&self) -> usize {
        match self.peek() {
            Some(t) => t.span.start,
            None => self.input.len(),
        }
    }

    /// The input a span covers.
    fn text(&self, span: Span) -> &str {
        &self.input[span.start..span.end]
    }

    /// Whether the token ahead is the word and.
    fn at_and(&self) -> bool {
        matches!(self.peek(), Some(Token { tok: Tok::Word(w), .. }) if w == "and")
    }

    /// comparison ("and" comparison)*, with nothing left over
    fn expr(&mut self) -> Result<Expr, ParseError> {
        let mut parts = Vec::new();
        parts.push(self.cmp()?);
        while self.at_and() {
            self.bump();
            parts.push(self.cmp()?);
        }
        if let Some(t) = self.peek() {
            return Err(ParseError {
                message: format!("{} is not and", self.text(t.span)),
                at: t.span.start,
            });
        }
        if parts.len() == 1 {
            Ok(parts.remove(0))
        } else {
            Ok(Expr::And(parts))
        }
    }

    /// field op value
    fn cmp(&mut self) -> Result<Expr, ParseError> {
        let at = self.at();
        let Some(Token {
            tok: Tok::Word(field),
            ..
        }) = self.bump()
        else {
            return Err(ParseError {
                message: "a comparison starts with a field name".to_string(),
                at,
            });
        };
        let at = self.at();
        let op = match self.bump() {
            Some(Token { tok: Tok::Eq, .. }) => Op::Eq,
            Some(Token { tok: Tok::Gt, .. }) => Op::Gt,
            Some(Token { tok: Tok::Lt, .. }) => Op::Lt,
            _ => {
                return Err(ParseError {
                    message: format!("{field} needs =, > or < after it"),
                    at,
                });
            }
        };
        let at = self.at();
        let value = match self.bump() {
            Some(Token {
                tok: Tok::Text(s), ..
            }) => Value::Text(s),
            Some(Token {
                tok: Tok::Word(w), ..
            }) => Value::Text(w),
            Some(Token {
                tok: Tok::Num(n), ..
            }) => Value::Num(n),
            _ => {
                return Err(ParseError {
                    message: "a comparison ends with a value".to_string(),
                    at,
                });
            }
        };
        Ok(Expr::Cmp { field, op, value })
    }
}

/// The whole input, lexed and parsed.
fn parse(input: &str) -> Result<Expr, ParseError> {
    let tokens = lex(input).map_err(|e| ParseError {
        message: e.message,
        at: e.at,
    })?;
    let mut p = Parser {
        input,
        tokens,
        pos: 0,
    };
    p.expr()
}

/// The text of a field, read as a number, if it is one.
fn number(s: &str) -> Option<i64> {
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
                (Op::Eq, Value::Num(n)) => number(have) == Some(*n),
                (Op::Gt, Value::Num(n)) => number(have).is_some_and(|h| h > *n),
                (Op::Lt, Value::Num(n)) => number(have).is_some_and(|h| h < *n),
                (Op::Gt, Value::Text(_)) => false,
                (Op::Lt, Value::Text(_)) => false,
            }
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some((source, pairs)) = args.split_first() else {
        println!("usage: filter EXPR FIELD=VALUE...");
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
        Err(e) => println!("{} at {}", e.message, e.at),
    }
}
$ cargo run -q -- 'level = error and bytes > 500' level=error bytes=900 msg=disk
keep
$ cargo run -q -- 'level = error and bytes > 500' level=error bytes=120 msg=disk
drop
$ cargo run -q -- 'service = api' level=error
drop
$ cargo run -q -- 'level = warn or level = error' level=error
or is not and at 13
$ cargo run -q -- 'msg = "the disk is full"' level=error msg='the disk is full'
keep
```

`eval` is four lines of structure and six of comparison. The structure: an `And` holds when every part of it holds, which `Iterator::all` says exactly, and which stops at the first part that does not. A comparison looks the field up, and a record that does not have the field at all does not match, whatever the comparison was — the rule `[[capstone-cli]]`'s spec already set.

The six comparisons are where a filter language earns its keep or does not. `=` against `Value::Text` is string equality. `=` against `Value::Num` reads the field's text as a number and compares numbers, so `bytes = 500` holds for the text `500` and not for `500.0`. `>` and `<` against a number are numeric, and a field whose text is not a number does not match. `>` and `<` against text are not in the language at all, and the honest thing to do is to say so in the code — two arms returning `false` with the pattern naming exactly which case they are — rather than to compare text alphabetically and leave a person wondering why `level > error` kept something.

The four runs under the program are the two answers and the two ways to get neither. `keep` and `drop` are the two answers. A missing field is `drop`. A sentence the language does not have is a parse error, and the program prints it instead of an answer, which is the right shape for something that will be a usage error in a real tool.

## Tests the parser keeps

A parser is the easiest part of a program to test, because it is a function from a string to a value:

```console runnable
$ tail -46 src/main.rs
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_comparison() {
        let expr = parse("level = error").unwrap();
        let want = Expr::Cmp {
            field: "level".to_string(),
            op: Op::Eq,
            value: Value::Text("error".to_string()),
        };
        assert_eq!(expr, want);
    }

    #[test]
    fn two_of_them() {
        let Ok(Expr::And(parts)) = parse("level = error and bytes > 500") else {
            panic!("that did not parse as an and");
        };
        assert_eq!(parts.len(), 2);
    }

    #[test]
    fn where_the_mistake_is() {
        assert_eq!(parse("level = error and bytes >").unwrap_err().at, 25);
        assert_eq!(parse("level == error").unwrap_err().at, 7);
        assert_eq!(parse("level = error;").unwrap_err().at, 13);
    }

    #[test]
    fn keeping_and_dropping() {
        let mut record = BTreeMap::new();
        record.insert("level".to_string(), "error".to_string());
        record.insert("bytes".to_string(), "900".to_string());
        let expr = parse("level = error and bytes > 500").unwrap();
        assert_eq!(eval(&expr, &record), true);
        let expr = parse("bytes < 500").unwrap();
        assert_eq!(eval(&expr, &record), false);
        let expr = parse("service = api").unwrap();
        assert_eq!(eval(&expr, &record), false);
    }
}
$ cargo test
   Compiling filter v0.1.0 (/home/learner/lab/filter)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.71s
     Running unittests src/main.rs (target/debug/deps/filter-d3cfc1f844adcfb4)

running 4 tests
test tests::keeping_and_dropping ... ok
test tests::two_of_them ... ok
test tests::one_comparison ... ok
test tests::where_the_mistake_is ... ok

test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Four tests, each one a different kind of claim. `one_comparison` pins the tree a simple sentence produces, which is the test that fails when you change the AST and forget what depended on it. `two_of_them` checks the shape of a joined sentence without writing the whole tree out, using a let-else with a `panic!` so a wrong shape fails with a sentence rather than with a pattern-match error. `where_the_mistake_is` is the interesting one: it pins the positions, which is the only way to keep an error message honest as the parser grows, and it is the test that catches the off-by-one you will introduce the day you add two-character operators. `keeping_and_dropping` is the evaluator, including the field that is not there.

What is not here is a test for every message's text. Pinning a message's exact wording makes it expensive to improve, and the position and the kind of failure are what a caller actually depends on.

## What this is, and what it is not

What you have written is a recursive-descent parser: one function per rule of the grammar, each calling the ones below it, the call stack doing the remembering. It is the parser most hand-written languages have, including rustc's, and it is about as far as you can get with no dependencies at all.

Two things it cannot do yet, and one it must never do. It cannot say `or`, `not` or parentheses, which is precedence and the fifth lesson. It cannot point at the mistake in the input, which is spans and the fourth. And a rule that starts by calling itself — `and := and "and" comparison`, say, which is how you would write the same thing left-associatively — calls itself forever, with the stack overflow as the only clue. Recursive descent cannot have left recursion, which is why the `and` rule above is a loop over the token rather than a call to itself, and why the fifth lesson is a lesson rather than a line.

The next lesson tries the same job with the regex crate, which is the tool most people reach for first, and finds out exactly how far it goes.

```quiz
id: why-a-position-is-a-byte
question: "A lexer records each token's position as a byte offset rather than a character count. What does that buy?"
options:
  - text: "The offsets can slice the input, which is what an error message and a span both need"
    correct: true
  - text: "Nothing in particular, byte offsets being the convention in Rust"
    correct: false
  - text: "It keeps the lexer from having to decode UTF-8 at all"
    correct: false
  - text: "It makes the positions the same as a terminal's columns"
    correct: false
explain: "`&input[a..b]` wants bytes, and so does `find`, `len` and `char_indices`. A character count has to be converted before it can be used for anything, and the conversion is a walk of the string. A column in a terminal is a third kind of number again, which is why a message that says line and column computes it at the point of printing."
```

```quiz
id: who-rejects-the-stray-token
question: "`level = error or level = warn` fails with a message about `or` at offset 14. Which half of the program produced it?"
options:
  - text: "The parser: the lexer happily made `or` a word, and nothing but `and` may follow a comparison"
    correct: true
  - text: "The lexer, because `or` is not one of the language's keywords"
    correct: false
  - text: "The evaluator, because no field is called `or`"
    correct: false
  - text: "`parse`, before either of them, by scanning for operators it knows"
    correct: false
explain: "A lexer knows what a token looks like, not where it is allowed. `or` lexes as a `Word` exactly like `level` does, and the complaint comes from the one place that knows what may follow a comparison — which is also why adding `or` to the language is a change to the parser and not to the lexer."
```

```quiz
id: left-recursion
question: "Why is the `and` rule written as a loop rather than as a rule that calls itself?"
options:
  - text: "A recursive-descent rule that begins by calling itself recurses forever, which is a stack overflow and no error message"
    correct: true
  - text: "A loop is faster, and the two are otherwise the same"
    correct: false
  - text: "The borrow checker refuses a method that calls itself through `&mut self`"
    correct: false
  - text: "Because `Expr::And` holds a `Vec`, which a recursive rule cannot build"
    correct: false
explain: "Left recursion is the one thing recursive descent cannot express: `and := and \"and\" comparison` consumes nothing before calling itself, so it never gets to a token. The loop is the standard rewrite, and it is also the one that produces a flat `Vec` instead of a tree leaning one way."
```

```quiz
id: unterminated-string-position
question: "The input is `msg = \"disk` and the string is never closed. The lexer reports offset 6. Why not the end of the input?"
options:
  - text: "Offset 6 is the quote that opened it, and when the mistake is a missing closing quote the useful place to point at is where the string began"
    correct: true
  - text: "Because the lexer stops at the first quote and never reads further"
    correct: false
  - text: "Because the end of the input has no offset the lexer can name"
    correct: false
  - text: "Because the span of a string token is always its opening quote"
    correct: false
explain: "An error's position is a choice, not a fact. The end of the input is where the lexer noticed; the opening quote is where the person has to go and type something."
```

```quiz
id: single-comparison-collapses
question: "`expr` parses one comparison and finds no `and` after it. What does it return?"
options:
  - text: "That comparison, not an `And` holding one element — so a simple sentence and a joined one produce the two shapes a reader would expect"
    correct: true
  - text: "An `And` with a single element, so that every tree has the same shape"
    correct: false
  - text: "An error, because `expr` requires at least one `and`"
    correct: false
  - text: "A comparison wrapped in `Some`, for the caller to unwrap"
    correct: false
explain: "It is a small design decision and worth naming, because the alternative — always wrapping — makes every consumer of the tree unwrap a node that carries nothing."
```

```quiz
id: missing-field-is-drop
question: "A filter asks about a field the record does not have. What does `eval` answer?"
options:
  - text: "False, so the record is dropped: an absent field satisfies no comparison, and that is a decision the evaluator makes rather than an error it raises"
    correct: true
  - text: "An error, since the filter named something that is not there"
    correct: false
  - text: "True, because an absent field cannot contradict the filter"
    correct: false
  - text: "It depends on the operator: `=` is false and `>` is an error"
    correct: false
explain: "Three outcomes, and it is worth keeping them apart: keep, drop, and a sentence the language does not have, which fails before any record is looked at."
```

```task
id: not-equal
title: "The operator that is not there"
goal: |
  `filter` has `=`, `>` and `<`. Add `!=` to all three parts of it — the lexer, the parser and the evaluator — so that `level != info` keeps a record whose level is anything else.

  - A `!=` in the input lexes as one token, two bytes wide.
  - `field != value` parses to a comparison with the new operator.
  - It holds when the field is there and its text is not the value, and a record without the field does not match, as with every other comparison.
  - A lone `!` is still not in the language, and still fails with the message it has now.
hints:
  - "`rest.starts_with(\"!=\")` is the test, and it has to come before the one-character operators so that the `=` of a `!=` is not lexed on its own."
  - "The span is `i` to `i + 2`, and the cursor moves on by 2."
  - "The new `Op` means a new arm in the parser's operator match and new arms in `eval` — the match on `(op, value)` is exhaustive, so the compiler will name what you have not written."
folder: /home/learner/lab/filter
setup: |
  @include shared/lib.sh
  filter_pkg Ne Contains
checks:
  - name: a record with another level is kept
    run: |
      @include shared/lib.sh
      fresh_filter || exit 0
      $b 'level != info' level=error
      $b 'level != info' level=info
      $b 'level != info and bytes > 500' level=error bytes=900
      $b 'level != info' bytes=900
    expect: |
      keep
      drop
      keep
      drop
    timeout: 300
  - name: one exclamation mark is still not a token
    run: |
      @include shared/lib.sh
      fresh_filter || exit 0
      $b 'level ! info' level=error
    expect: |
      nothing in a filter starts with ! at 6
    timeout: 300
solution: |
  cd /home/learner/lab/filter
  cat > src/main.rs <<'RS'
  //! filter: the filter language of logq, parsed and run against one record.
  use std::collections::BTreeMap;

  /// Where a piece of the input came from, as byte offsets into it.
  #[derive(Debug, Clone, Copy, PartialEq)]
  struct Span {
      start: usize,
      end: usize,
  }

  /// One piece of a filter expression.
  #[derive(Debug, Clone, PartialEq)]
  enum Tok {
      Word(String),
      Text(String),
      Num(i64),
      Eq,
      Ne,
      Gt,
      Lt,
  }

  /// A token, and where it was.
  #[derive(Debug, Clone, PartialEq)]
  struct Token {
      tok: Tok,
      span: Span,
  }

  /// What the input was not, and where it stopped being it.
  #[derive(Debug, PartialEq)]
  struct LexError {
      message: String,
      at: usize,
  }

  /// How a comparison compares.
  #[derive(Debug, Clone, Copy, PartialEq)]
  enum Op {
      Eq,
      Ne,
      Gt,
      Lt,
  }

  /// The right-hand side of a comparison.
  #[derive(Debug, Clone, PartialEq)]
  enum Value {
      Text(String),
      Num(i64),
  }

  /// What a filter says.
  #[derive(Debug, PartialEq)]
  enum Expr {
      Cmp { field: String, op: Op, value: Value },
      And(Vec<Expr>),
  }

  /// What the tokens were not, and where.
  #[derive(Debug, PartialEq)]
  struct ParseError {
      message: String,
      at: usize,
  }

  /// The characters a bare word is made of.
  fn word_char(c: char) -> bool {
      c.is_alphanumeric() || c == '_' || c == '.'
  }

  /// Every token in the input, or the first thing that was not one.
  fn lex(input: &str) -> Result<Vec<Token>, LexError> {
      let mut out = Vec::new();
      let mut i = 0;
      while i < input.len() {
          let rest = &input[i..];
          let c = rest.chars().next().unwrap();
          if c.is_whitespace() {
              i += c.len_utf8();
          } else if rest.starts_with("!=") {
              out.push(Token { tok: Tok::Ne, span: Span { start: i, end: i + 2 } });
              i += 2;
          } else if c == '=' || c == '>' || c == '<' {
              let tok = match c {
                  '=' => Tok::Eq,
                  '>' => Tok::Gt,
                  _ => Tok::Lt,
              };
              out.push(Token { tok, span: Span { start: i, end: i + 1 } });
              i += 1;
          } else if c == '"' {
              let Some(len) = rest[1..].find('"') else {
                  return Err(LexError { message: "this string never ends".to_string(), at: i });
              };
              let end = i + len + 2;
              out.push(Token { tok: Tok::Text(rest[1..len + 1].to_string()), span: Span { start: i, end } });
              i = end;
          } else if c.is_ascii_digit() {
              let len = rest.chars().take_while(|c| c.is_ascii_digit()).count();
              let Ok(n) = rest[..len].parse::<i64>() else {
                  return Err(LexError { message: "this number is too big".to_string(), at: i });
              };
              out.push(Token { tok: Tok::Num(n), span: Span { start: i, end: i + len } });
              i += len;
          } else if word_char(c) {
              let len: usize = rest.chars().take_while(|c| word_char(*c)).map(|c| c.len_utf8()).sum();
              out.push(Token { tok: Tok::Word(rest[..len].to_string()), span: Span { start: i, end: i + len } });
              i += len;
          } else {
              return Err(LexError { message: format!("nothing in a filter starts with {c}"), at: i });
          }
      }
      Ok(out)
  }

  /// The tokens of one input, and how far through them the parser is.
  struct Parser<'a> {
      input: &'a str,
      tokens: Vec<Token>,
      pos: usize,
  }

  impl<'a> Parser<'a> {
      /// The token the parser is looking at.
      fn peek(&self) -> Option<&Token> {
          self.tokens.get(self.pos)
      }

      /// The token the parser is looking at, moving past it.
      fn bump(&mut self) -> Option<Token> {
          let t = self.tokens.get(self.pos).cloned();
          if t.is_some() {
              self.pos += 1;
          }
          t
      }

      /// Where the next token starts, or the end of the input.
      fn at(&self) -> usize {
          match self.peek() {
              Some(t) => t.span.start,
              None => self.input.len(),
          }
      }

      /// The input a span covers.
      fn text(&self, span: Span) -> &str {
          &self.input[span.start..span.end]
      }

      /// Whether the token ahead is the word and.
      fn at_and(&self) -> bool {
          matches!(self.peek(), Some(Token { tok: Tok::Word(w), .. }) if w == "and")
      }

      /// comparison ("and" comparison)*, with nothing left over
      fn expr(&mut self) -> Result<Expr, ParseError> {
          let mut parts = Vec::new();
          parts.push(self.cmp()?);
          while self.at_and() {
              self.bump();
              parts.push(self.cmp()?);
          }
          if let Some(t) = self.peek() {
              return Err(ParseError {
                  message: format!("{} is not and", self.text(t.span)),
                  at: t.span.start,
              });
          }
          if parts.len() == 1 {
              Ok(parts.remove(0))
          } else {
              Ok(Expr::And(parts))
          }
      }

      /// field op value
      fn cmp(&mut self) -> Result<Expr, ParseError> {
          let at = self.at();
          let Some(Token { tok: Tok::Word(field), .. }) = self.bump() else {
              return Err(ParseError { message: "a comparison starts with a field name".to_string(), at });
          };
          let at = self.at();
          let op = match self.bump() {
              Some(Token { tok: Tok::Eq, .. }) => Op::Eq,
              Some(Token { tok: Tok::Ne, .. }) => Op::Ne,
              Some(Token { tok: Tok::Gt, .. }) => Op::Gt,
              Some(Token { tok: Tok::Lt, .. }) => Op::Lt,
              _ => return Err(ParseError { message: format!("{field} needs =, > or < after it"), at }),
          };
          let at = self.at();
          let value = match self.bump() {
              Some(Token { tok: Tok::Text(s), .. }) => Value::Text(s),
              Some(Token { tok: Tok::Word(w), .. }) => Value::Text(w),
              Some(Token { tok: Tok::Num(n), .. }) => Value::Num(n),
              _ => return Err(ParseError { message: "a comparison ends with a value".to_string(), at }),
          };
          Ok(Expr::Cmp { field, op, value })
      }
  }

  /// The whole input, lexed and parsed.
  fn parse(input: &str) -> Result<Expr, ParseError> {
      let tokens = lex(input).map_err(|e| ParseError { message: e.message, at: e.at })?;
      let mut p = Parser { input, tokens, pos: 0 };
      p.expr()
  }

  /// The text of a field, read as a number, if it is one.
  fn number(s: &str) -> Option<i64> {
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
                  (Op::Eq, Value::Num(n)) => number(have) == Some(*n),
                  (Op::Ne, Value::Text(s)) => have != s,
                  (Op::Ne, Value::Num(n)) => number(have) != Some(*n),
                  (Op::Gt, Value::Num(n)) => number(have).is_some_and(|h| h > *n),
                  (Op::Lt, Value::Num(n)) => number(have).is_some_and(|h| h < *n),
                  (Op::Gt, Value::Text(_)) => false,
                  (Op::Lt, Value::Text(_)) => false,
              }
          }
      }
  }

  fn main() {
      let args: Vec<String> = std::env::args().skip(1).collect();
      let Some((source, pairs)) = args.split_first() else {
          println!("usage: filter EXPR FIELD=VALUE...");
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
          Err(e) => println!("{} at {}", e.message, e.at),
      }
  }
  RS
  cargo build -q
```

```task
id: contains
title: "A word as an operator"
goal: |
  Add a `contains` operator, so that `msg contains disk` keeps the records whose `msg` has `disk` somewhere in it.

  - `msg contains disk` and `msg contains "the disk"` both parse.
  - It holds when the field's text contains the value's text, and a record without the field does not match.
  - A field may still be called `contains`: the word is an operator only where an operator belongs.
hints:
  - "The lexer needs no change at all — `contains` already lexes as a `Word`. It is the parser's operator match that has to accept one."
  - "A match arm with a guard is the shape: a `Word` token whose string is `contains`."
  - "`str::contains` is the evaluator's half, and the numeric arms of the match decide what `bytes contains 5` means."
folder: /home/learner/lab/filter
setup: |
  @include shared/lib.sh
  filter_pkg Ne Contains
checks:
  - name: a message is searched, and a field named contains still works
    run: |
      @include shared/lib.sh
      fresh_filter || exit 0
      $b 'msg contains disk' msg='the disk is full'
      $b 'msg contains cat' msg='the disk is full'
      $b 'msg contains "the disk"' msg='the disk is full'
      $b 'level = error and msg contains disk' level=error msg='the disk is full'
      $b 'msg contains disk' level=error
      $b 'contains = yes' contains=yes
    expect: |
      keep
      drop
      keep
      keep
      drop
      keep
    timeout: 300
solution: |
  cd /home/learner/lab/filter
  cat > src/main.rs <<'RS'
  //! filter: the filter language of logq, parsed and run against one record.
  use std::collections::BTreeMap;

  /// Where a piece of the input came from, as byte offsets into it.
  #[derive(Debug, Clone, Copy, PartialEq)]
  struct Span {
      start: usize,
      end: usize,
  }

  /// One piece of a filter expression.
  #[derive(Debug, Clone, PartialEq)]
  enum Tok {
      Word(String),
      Text(String),
      Num(i64),
      Eq,
      Gt,
      Lt,
  }

  /// A token, and where it was.
  #[derive(Debug, Clone, PartialEq)]
  struct Token {
      tok: Tok,
      span: Span,
  }

  /// What the input was not, and where it stopped being it.
  #[derive(Debug, PartialEq)]
  struct LexError {
      message: String,
      at: usize,
  }

  /// How a comparison compares.
  #[derive(Debug, Clone, Copy, PartialEq)]
  enum Op {
      Eq,
      Gt,
      Lt,
      Contains,
  }

  /// The right-hand side of a comparison.
  #[derive(Debug, Clone, PartialEq)]
  enum Value {
      Text(String),
      Num(i64),
  }

  /// What a filter says.
  #[derive(Debug, PartialEq)]
  enum Expr {
      Cmp { field: String, op: Op, value: Value },
      And(Vec<Expr>),
  }

  /// What the tokens were not, and where.
  #[derive(Debug, PartialEq)]
  struct ParseError {
      message: String,
      at: usize,
  }

  /// The characters a bare word is made of.
  fn word_char(c: char) -> bool {
      c.is_alphanumeric() || c == '_' || c == '.'
  }

  /// Every token in the input, or the first thing that was not one.
  fn lex(input: &str) -> Result<Vec<Token>, LexError> {
      let mut out = Vec::new();
      let mut i = 0;
      while i < input.len() {
          let rest = &input[i..];
          let c = rest.chars().next().unwrap();
          if c.is_whitespace() {
              i += c.len_utf8();
          } else if c == '=' || c == '>' || c == '<' {
              let tok = match c {
                  '=' => Tok::Eq,
                  '>' => Tok::Gt,
                  _ => Tok::Lt,
              };
              out.push(Token { tok, span: Span { start: i, end: i + 1 } });
              i += 1;
          } else if c == '"' {
              let Some(len) = rest[1..].find('"') else {
                  return Err(LexError { message: "this string never ends".to_string(), at: i });
              };
              let end = i + len + 2;
              out.push(Token { tok: Tok::Text(rest[1..len + 1].to_string()), span: Span { start: i, end } });
              i = end;
          } else if c.is_ascii_digit() {
              let len = rest.chars().take_while(|c| c.is_ascii_digit()).count();
              let Ok(n) = rest[..len].parse::<i64>() else {
                  return Err(LexError { message: "this number is too big".to_string(), at: i });
              };
              out.push(Token { tok: Tok::Num(n), span: Span { start: i, end: i + len } });
              i += len;
          } else if word_char(c) {
              let len: usize = rest.chars().take_while(|c| word_char(*c)).map(|c| c.len_utf8()).sum();
              out.push(Token { tok: Tok::Word(rest[..len].to_string()), span: Span { start: i, end: i + len } });
              i += len;
          } else {
              return Err(LexError { message: format!("nothing in a filter starts with {c}"), at: i });
          }
      }
      Ok(out)
  }

  /// The tokens of one input, and how far through them the parser is.
  struct Parser<'a> {
      input: &'a str,
      tokens: Vec<Token>,
      pos: usize,
  }

  impl<'a> Parser<'a> {
      /// The token the parser is looking at.
      fn peek(&self) -> Option<&Token> {
          self.tokens.get(self.pos)
      }

      /// The token the parser is looking at, moving past it.
      fn bump(&mut self) -> Option<Token> {
          let t = self.tokens.get(self.pos).cloned();
          if t.is_some() {
              self.pos += 1;
          }
          t
      }

      /// Where the next token starts, or the end of the input.
      fn at(&self) -> usize {
          match self.peek() {
              Some(t) => t.span.start,
              None => self.input.len(),
          }
      }

      /// The input a span covers.
      fn text(&self, span: Span) -> &str {
          &self.input[span.start..span.end]
      }

      /// Whether the token ahead is the word and.
      fn at_and(&self) -> bool {
          matches!(self.peek(), Some(Token { tok: Tok::Word(w), .. }) if w == "and")
      }

      /// comparison ("and" comparison)*, with nothing left over
      fn expr(&mut self) -> Result<Expr, ParseError> {
          let mut parts = Vec::new();
          parts.push(self.cmp()?);
          while self.at_and() {
              self.bump();
              parts.push(self.cmp()?);
          }
          if let Some(t) = self.peek() {
              return Err(ParseError {
                  message: format!("{} is not and", self.text(t.span)),
                  at: t.span.start,
              });
          }
          if parts.len() == 1 {
              Ok(parts.remove(0))
          } else {
              Ok(Expr::And(parts))
          }
      }

      /// field op value
      fn cmp(&mut self) -> Result<Expr, ParseError> {
          let at = self.at();
          let Some(Token { tok: Tok::Word(field), .. }) = self.bump() else {
              return Err(ParseError { message: "a comparison starts with a field name".to_string(), at });
          };
          let at = self.at();
          let op = match self.bump() {
              Some(Token { tok: Tok::Eq, .. }) => Op::Eq,
              Some(Token { tok: Tok::Gt, .. }) => Op::Gt,
              Some(Token { tok: Tok::Lt, .. }) => Op::Lt,
              Some(Token { tok: Tok::Word(w), .. }) if w == "contains" => Op::Contains,
              _ => return Err(ParseError { message: format!("{field} needs =, > or < after it"), at }),
          };
          let at = self.at();
          let value = match self.bump() {
              Some(Token { tok: Tok::Text(s), .. }) => Value::Text(s),
              Some(Token { tok: Tok::Word(w), .. }) => Value::Text(w),
              Some(Token { tok: Tok::Num(n), .. }) => Value::Num(n),
              _ => return Err(ParseError { message: "a comparison ends with a value".to_string(), at }),
          };
          Ok(Expr::Cmp { field, op, value })
      }
  }

  /// The whole input, lexed and parsed.
  fn parse(input: &str) -> Result<Expr, ParseError> {
      let tokens = lex(input).map_err(|e| ParseError { message: e.message, at: e.at })?;
      let mut p = Parser { input, tokens, pos: 0 };
      p.expr()
  }

  /// The text of a field, read as a number, if it is one.
  fn number(s: &str) -> Option<i64> {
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
                  (Op::Eq, Value::Num(n)) => number(have) == Some(*n),
                  (Op::Gt, Value::Num(n)) => number(have).is_some_and(|h| h > *n),
                  (Op::Lt, Value::Num(n)) => number(have).is_some_and(|h| h < *n),
                  (Op::Gt, Value::Text(_)) => false,
                  (Op::Lt, Value::Text(_)) => false,
                  (Op::Contains, Value::Text(s)) => have.contains(s),
                  (Op::Contains, Value::Num(n)) => have.contains(&n.to_string()),
              }
          }
      }
  }

  fn main() {
      let args: Vec<String> = std::env::args().skip(1).collect();
      let Some((source, pairs)) = args.split_first() else {
          println!("usage: filter EXPR FIELD=VALUE...");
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
          Err(e) => println!("{} at {}", e.message, e.at),
      }
  }
  RS
  cargo build -q
```
