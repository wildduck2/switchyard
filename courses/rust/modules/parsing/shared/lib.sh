# filter_pkg MARK...: ~/lab/filter as the first lesson leaves it — the lexer, the parser, the
# evaluator and the command line — unless the learner's own work is already in it, which any one
# of the MARKs in src/main.rs says
filter_pkg() {
  p=/home/learner/lab/filter
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "filter"
version = "0.1.0"
edition = "2024"

[dependencies]
TOML
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && {
      chown -R learner:learner "$p"
      return
    }
  done
  cat > "$p/src/main.rs" <<'RS'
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
  chown -R learner:learner "$p"
}

# fresh_filter: builds ~/lab/filter and sets b to its program; when it does not build, prints the
# first error and returns 1
fresh_filter() {
  [ -f /home/learner/lab/filter/Cargo.toml ] || { echo "there is no ~/lab/filter/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/filter && cargo build -q 2>/var/cache/sy-grade/filter.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/filter.err
    return 1
  }
  b=/home/learner/lab/filter/target/debug/filter
}

# logline_pkg MARK...: ~/lab/logline as the regex lesson leaves it — the two patterns, the field
# map and the command line — unless the learner's own work is already in it, which any one of the
# MARKs in src/main.rs says
logline_pkg() {
  p=/home/learner/lab/logline
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "logline"
version = "0.1.0"
edition = "2024"

[dependencies]
regex = "1.13.1"
TOML
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && {
      chown -R learner:learner "$p"
      return
    }
  done
  cat > "$p/src/main.rs" <<'RS'
//! logline: one line of a text log, turned into the fields logq filters on.
use regex::Regex;
use std::collections::BTreeMap;
use std::sync::LazyLock;

/// The fixed shape of a line: a timestamp, a level, a service, and the message.
static LINE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?x)
        ^(?<ts>\S+)
        \s+(?<level>[A-Za-z]+)
        \s+(?<service>\S+)
        \s+(?<msg>.*)$",
    )
    .unwrap()
});

/// A key=value pair inside the message.
static PAIR: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?<key>[a-z_][a-z0-9_]*)=(?<value>\S+)").unwrap());

/// Every field of one line, or nothing if it is not a line.
fn fields(line: &str) -> Option<BTreeMap<String, String>> {
    let c = LINE.captures(line)?;
    let mut out = BTreeMap::new();
    out.insert("ts".to_string(), c["ts"].to_string());
    out.insert("level".to_string(), c["level"].to_lowercase());
    out.insert("service".to_string(), c["service"].to_string());
    let msg = c.name("msg").unwrap().as_str();
    for p in PAIR.captures_iter(msg) {
        out.insert(p["key"].to_string(), p["value"].to_string());
    }
    out.insert(
        "msg".to_string(),
        PAIR.replace_all(msg, "").trim().to_string(),
    );
    Some(out)
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let line = args.join(" ");
    match fields(&line) {
        Some(f) => {
            for (name, value) in &f {
                println!("{name}={value}");
            }
        }
        None => println!("that is not a log line"),
    }
}
RS
  chown -R learner:learner "$p"
}

# fresh_logline: builds ~/lab/logline and sets b to its program; when it does not build, prints
# the first error and returns 1
fresh_logline() {
  [ -f /home/learner/lab/logline/Cargo.toml ] || { echo "there is no ~/lab/logline/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/logline && cargo build -q 2>/var/cache/sy-grade/logline.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/logline.err
    return 1
  }
  b=/home/learner/lab/logline/target/debug/logline
}

# nomq_pkg MARK...: ~/lab/nomq as the nom lesson leaves it — the filter language, built out of
# combinators — unless the learner's own work is already in it, which any one of the MARKs in
# src/main.rs says
nomq_pkg() {
  p=/home/learner/lab/nomq
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "nomq"
version = "0.1.0"
edition = "2024"

[dependencies]
nom = "8.0.0"
TOML
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && {
      chown -R learner:learner "$p"
      return
    }
  done
  cat > "$p/src/main.rs" <<'RS'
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
RS
  chown -R learner:learner "$p"
}

# fresh_nomq: builds ~/lab/nomq and sets b to its program; when it does not build, prints the
# first error and returns 1
fresh_nomq() {
  [ -f /home/learner/lab/nomq/Cargo.toml ] || { echo "there is no ~/lab/nomq/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/nomq && cargo build -q 2>/var/cache/sy-grade/nomq.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/nomq.err
    return 1
  }
  b=/home/learner/lab/nomq/target/debug/nomq
}

# diag_pkg MARK...: ~/lab/diag as the diagnostics lesson leaves it — the parser whose every
# mistake carries a span, a label and a note — unless the learner's own work is already in it,
# which any one of the MARKs in src/main.rs says
diag_pkg() {
  p=/home/learner/lab/diag
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "diag"
version = "0.1.0"
edition = "2024"

[dependencies]
annotate-snippets = "0.12.16"
TOML
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && {
      chown -R learner:learner "$p"
      return
    }
  done
  cat > "$p/src/main.rs" <<'RS'
//! diag: the filter language again, with every mistake carrying a span.
use annotate_snippets::{AnnotationKind, Level, Renderer, Snippet};
use std::ops::Range;

/// What went wrong, the part of the input it is about, and what to do instead.
#[derive(Debug)]
struct Mistake {
    message: String,
    span: Range<usize>,
    label: String,
    help: Option<String>,
}

/// One piece of a filter expression.
#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Word(String),
    Text(String),
    Num(i64),
    Op(char),
}

/// A token, and where in the input it was written.
#[derive(Debug, Clone)]
struct Token {
    tok: Tok,
    span: Range<usize>,
}

/// Whether the character can appear in a field name or a bare word.
fn word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_' || c == '.' || c == '-'
}

/// Cut the input into tokens, each one knowing where it came from.
fn lex(input: &str) -> Result<Vec<Token>, Mistake> {
    let mut out = Vec::new();
    let mut at = 0;
    while at < input.len() {
        let rest = &input[at..];
        let c = rest.chars().next().unwrap();
        if c.is_whitespace() {
            at += c.len_utf8();
        } else if c == '=' || c == '>' || c == '<' {
            out.push(Token { tok: Tok::Op(c), span: at..at + 1 });
            at += 1;
        } else if c == '"' {
            let Some(end) = rest[1..].find('"') else {
                return Err(Mistake {
                    message: "this string never ends".to_string(),
                    span: at..at + 1,
                    label: "the quote that opens it is here".to_string(),
                    help: None,
                });
            };
            let text = rest[1..1 + end].to_string();
            out.push(Token { tok: Tok::Text(text), span: at..at + end + 2 });
            at += end + 2;
        } else if c.is_ascii_digit() {
            let n = rest.chars().take_while(char::is_ascii_digit).count();
            let Ok(value) = rest[..n].parse::<i64>() else {
                return Err(Mistake {
                    message: "this number is too big".to_string(),
                    span: at..at + n,
                    label: "the largest a filter can hold is 9223372036854775807".to_string(),
                    help: None,
                });
            };
            out.push(Token { tok: Tok::Num(value), span: at..at + n });
            at += n;
        } else if word_char(c) {
            let n: usize = rest
                .chars()
                .take_while(|&c| word_char(c))
                .map(char::len_utf8)
                .sum();
            out.push(Token { tok: Tok::Word(rest[..n].to_string()), span: at..at + n });
            at += n;
        } else {
            return Err(Mistake {
                message: format!("nothing in a filter starts with {c}"),
                span: at..at + c.len_utf8(),
                label: "this character has no meaning here".to_string(),
                help: None,
            });
        }
    }
    Ok(out)
}

/// The tokens, and how far through them the parser is.
struct Parser<'a> {
    input: &'a str,
    tokens: Vec<Token>,
    pos: usize,
}

impl Parser<'_> {
    /// The token the parser is looking at.
    fn peek(&self) -> Option<&Token> {
        self.tokens.get(self.pos)
    }

    /// The token the parser is looking at, and a step forward.
    fn bump(&mut self) -> Option<Token> {
        let t = self.tokens.get(self.pos).cloned();
        if t.is_some() {
            self.pos += 1;
        }
        t
    }

    /// The span to point at: the next token, or the last character of the input.
    fn here(&self) -> Range<usize> {
        match self.peek() {
            Some(t) => t.span.clone(),
            None => {
                let end = self.input.len();
                end.saturating_sub(1)..end
            }
        }
    }

    /// comparison ("and" comparison)*, with nothing left over.
    fn expr(&mut self) -> Result<usize, Mistake> {
        let mut parts = 1;
        self.cmp()?;
        while matches!(self.peek(), Some(Token { tok: Tok::Word(w), .. }) if w == "and") {
            self.bump();
            self.cmp()?;
            parts += 1;
        }
        if let Some(t) = self.peek() {
            return Err(Mistake {
                message: "a comparison can only be followed by and".to_string(),
                span: t.span.clone(),
                label: "and was expected here".to_string(),
                help: None,
            });
        }
        Ok(parts)
    }

    /// field op value.
    fn cmp(&mut self) -> Result<(), Mistake> {
        let span = self.here();
        let Some(Token { tok: Tok::Word(field), .. }) = self.bump() else {
            return Err(Mistake {
                message: "a comparison starts with a field name".to_string(),
                span,
                label: "a field name was expected here".to_string(),
                help: None,
            });
        };
        let span = self.here();
        let Some(Token { tok: Tok::Op(_), .. }) = self.bump() else {
            return Err(Mistake {
                message: format!("{field} needs an operator after it"),
                span,
                label: "one of =, > or < was expected here".to_string(),
                help: None,
            });
        };
        let span = self.here();
        match self.bump() {
            Some(Token { tok: Tok::Word(_) | Tok::Text(_) | Tok::Num(_), .. }) => Ok(()),
            _ => Err(Mistake {
                message: "a comparison ends with a value".to_string(),
                span,
                label: "a word, a number or a quoted string was expected here".to_string(),
                help: None,
            }),
        }
    }
}

/// The whole input, lexed and parsed, counting the comparisons in it.
fn parse(input: &str) -> Result<usize, Mistake> {
    let tokens = lex(input)?;
    let mut p = Parser { input, tokens, pos: 0 };
    p.expr()
}

/// The mistake, drawn under the filter it is in.
fn report(input: &str, m: &Mistake) -> String {
    let mut group = Level::ERROR.primary_title(&m.message).element(
        Snippet::source(input)
            .path("filter")
            .annotation(AnnotationKind::Primary.span(m.span.clone()).label(&m.label)),
    );
    if let Some(help) = &m.help {
        group = group.element(Level::HELP.message(help));
    }
    Renderer::plain().render(&[group])
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let input = args.join(" ");
    match parse(&input) {
        Ok(1) => println!("one comparison, understood"),
        Ok(n) => println!("{n} comparisons, all of them understood"),
        Err(m) => println!("{}", report(&input, &m)),
    }
}
RS
  chown -R learner:learner "$p"
}

# fresh_diag: builds ~/lab/diag and sets b to its program; when it does not build, prints the
# first error and returns 1
fresh_diag() {
  [ -f /home/learner/lab/diag/Cargo.toml ] || { echo "there is no ~/lab/diag/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/diag && cargo build -q 2>/var/cache/sy-grade/diag.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/diag.err
    return 1
  }
  b=/home/learner/lab/diag/target/debug/diag
}

# prec_pkg MARK...: ~/lab/prec as the precedence lesson leaves it — or, brackets and the tree
# that shows where they bind — unless the learner's own work is already in it, which any one of
# the MARKs in src/main.rs says
prec_pkg() {
  p=/home/learner/lab/prec
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "prec"
version = "0.1.0"
edition = "2024"

[dependencies]
TOML
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && {
      chown -R learner:learner "$p"
      return
    }
  done
  cat > "$p/src/main.rs" <<'RS'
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
  chown -R learner:learner "$p"
}

# fresh_prec: builds ~/lab/prec and sets b to its program; when it does not build, prints the
# first error and returns 1
fresh_prec() {
  [ -f /home/learner/lab/prec/Cargo.toml ] || { echo "there is no ~/lab/prec/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/prec && cargo build -q 2>/var/cache/sy-grade/prec.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/prec.err
    return 1
  }
  b=/home/learner/lab/prec/target/debug/prec
}

# peg_pkg MARK...: ~/lab/peg as the grammar lesson leaves it — the grammar file and the walk that
# turns its pairs into a tree — unless the learner's own work is already in one of those two
# files, which any one of the MARKs says
peg_pkg() {
  p=/home/learner/lab/peg
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "peg"
version = "0.1.0"
edition = "2024"

[dependencies]
pest = "2.9.4"
pest_derive = "2.9.4"
TOML
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" "$p/src/filter.pest" 2>/dev/null && {
      chown -R learner:learner "$p"
      return
    }
  done
  cat > "$p/src/filter.pest" <<'PEST'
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
PEST
  cat > "$p/src/main.rs" <<'RS'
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
RS
  chown -R learner:learner "$p"
}

# fresh_peg: builds ~/lab/peg and sets b to its program; when it does not build, prints the first
# error and returns 1
fresh_peg() {
  [ -f /home/learner/lab/peg/Cargo.toml ] || { echo "there is no ~/lab/peg/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/peg && cargo build -q 2>/var/cache/sy-grade/peg.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/peg.err
    return 1
  }
  b=/home/learner/lab/peg/target/debug/peg
}
