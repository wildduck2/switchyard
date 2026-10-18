# exam_build NAME: builds ~/lab/NAME and sets b to its program; when it does not build, prints
# the first error and returns 1
exam_build() {
  [ -f /home/learner/lab/$1/Cargo.toml ] || { echo "there is no ~/lab/$1/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/$1 && cargo build -q 2>/var/cache/sy-grade/$1.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/$1.err
    return 1
  }
  b=/home/learner/lab/$1/target/debug/$1
}

# exam_lex_pkg MARK...: ~/lab/exam_lex as the exam hands it over — a lexer with no strings in it —
# unless the learner's own work is already there, which any one of the MARKs says
exam_lex_pkg() {
  p=/home/learner/lab/exam_lex
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "exam_lex"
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
//! exam_lex: the pieces of a record filter, and where each one came from.

/// The kinds of piece this language has.
#[derive(Debug, Clone, PartialEq)]
enum Kind {
    Word,
    Num,
    Eq,
    Comma,
}

/// A piece of the input, and the bytes it came from.
#[derive(Debug, Clone)]
struct Token {
    kind: Kind,
    text: String,
    start: usize,
    end: usize,
}

/// What went wrong, and the part of the input it is about.
#[derive(Debug)]
struct Mistake {
    message: String,
    start: usize,
    end: usize,
}

/// Whether the character can appear in a word.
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
        } else if c == '=' {
            out.push(Token { kind: Kind::Eq, text: "=".to_string(), start: at, end: at + 1 });
            at += 1;
        } else if c == ',' {
            out.push(Token { kind: Kind::Comma, text: ",".to_string(), start: at, end: at + 1 });
            at += 1;
        } else if c.is_ascii_digit() {
            let n = rest.chars().take_while(char::is_ascii_digit).count();
            out.push(Token { kind: Kind::Num, text: rest[..n].to_string(), start: at, end: at + n });
            at += n;
        } else if word_char(c) {
            let n: usize = rest.chars().take_while(|&c| word_char(c)).map(char::len_utf8).sum();
            out.push(Token { kind: Kind::Word, text: rest[..n].to_string(), start: at, end: at + n });
            at += n;
        } else {
            return Err(Mistake {
                message: format!("nothing in a filter starts with {c}"),
                start: at,
                end: at + c.len_utf8(),
            });
        }
    }
    Ok(out)
}

/// The input, with carets under the part that is wrong.
fn report(input: &str, m: &Mistake) -> String {
    let before = input[..m.start].chars().count();
    let wide = input[m.start..m.end].chars().count();
    format!("{input}\n{}{} {}", " ".repeat(before), "^".repeat(wide), m.message)
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let input = args.join(" ");
    match lex(&input) {
        Ok(tokens) => {
            for t in &tokens {
                println!("{:?} {}..{} {}", t.kind, t.start, t.end, t.text);
            }
        }
        Err(m) => println!("{}", report(&input, &m)),
    }
}
RS
  chown -R learner:learner "$p"
}

# exam_nom_pkg MARK...: ~/lab/exam_nom as the exam hands it over — one condition and no list —
# unless the learner's own work is already there
exam_nom_pkg() {
  p=/home/learner/lab/exam_nom
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "exam_nom"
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
//! exam_nom: a selector, parsed with nom.
use nom::IResult;
use nom::Parser;
use nom::branch::alt;
use nom::bytes::complete::take_while1;
use nom::character::complete::{char, multispace0};
use nom::sequence::delimited;

/// One condition of a selector.
#[derive(Debug, Clone, PartialEq)]
struct Cond {
    field: String,
    op: char,
    value: String,
}

/// The same parser, with any whitespace around it eaten.
fn ws<'a, P>(inner: P) -> impl Parser<&'a str, Output = P::Output, Error = P::Error>
where
    P: Parser<&'a str>,
{
    delimited(multispace0, inner, multispace0)
}

/// A field name or a value: letters, digits, and the punctuation a name is allowed.
fn word(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c.is_ascii_alphanumeric() || c == '_' || c == '.' || c == '-')
        .parse(input)
}

/// The three ways a condition compares.
fn op(input: &str) -> IResult<&str, char> {
    alt((char('='), char('>'), char('<'))).parse(input)
}

/// One condition: a field, an operator and a value.
fn cond(input: &str) -> IResult<&str, Cond> {
    (ws(word), ws(op), ws(word))
        .map(|(field, op, value)| Cond {
            field: field.to_string(),
            op,
            value: value.to_string(),
        })
        .parse(input)
}

/// The whole selector, or the byte the parser stopped at. One condition is as far as this gets.
fn selector(input: &str) -> Result<Vec<Cond>, usize> {
    match cond.parse(input) {
        Ok((_, c)) => Ok(Vec::from([c])),
        Err(_) => Err(0),
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let input = args.join(" ");
    match selector(&input) {
        Ok(conds) => {
            for c in &conds {
                println!("{} {} {}", c.field, c.op, c.value);
            }
        }
        Err(at) => println!("stops at byte {at}"),
    }
}
RS
  chown -R learner:learner "$p"
}

# exam_peg_pkg MARK...: ~/lab/exam_peg as the exam hands it over — a grammar that knows and and
# nothing else — unless the learner's own work is already in either file
exam_peg_pkg() {
  p=/home/learner/lab/exam_peg
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "exam_peg"
version = "0.1.0"
edition = "2024"

[dependencies]
pest = "2.9.4"
pest_derive = "2.9.4"
TOML
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" "$p/src/flags.pest" 2>/dev/null && {
      chown -R learner:learner "$p"
      return
    }
  done
  cat > "$p/src/flags.pest" <<'PEST'
// Whitespace between the words, skipped everywhere by a rule with this name.
WHITESPACE = _{ " " | "\t" }

// A flag name is atomic: no whitespace is allowed inside it.
name = @{ (ASCII_ALPHANUMERIC | "_")+ }

primary  = { name }
and_expr = { primary ~ ("and" ~ primary)* }
top      = { SOI ~ and_expr ~ EOI }
PEST
  cat > "$p/src/main.rs" <<'RS'
//! exam_peg: a filter over flags, parsed by a grammar file.
use pest::Parser;
use pest::iterators::Pair;
use pest_derive::Parser;

/// The parser the grammar file generates, and the Rule enum that comes with it.
#[derive(Parser)]
#[grammar = "flags.pest"]
struct Flags;

/// A filter, as a tree.
#[derive(Debug, Clone, PartialEq)]
enum Expr {
    Flag(String),
    And(Box<Expr>, Box<Expr>),
}

/// One pair of the parse, as a tree. Rules that hold one thing are walked through.
fn build(pair: Pair<Rule>) -> Expr {
    match pair.as_rule() {
        Rule::name => Expr::Flag(pair.as_str().to_string()),
        Rule::and_expr => {
            let mut inner = pair.into_inner().map(build);
            let first = inner.next().unwrap();
            inner.fold(first, |left, right| Expr::And(Box::new(left), Box::new(right)))
        }
        Rule::primary | Rule::top => build(pair.into_inner().next().unwrap()),
        other => unreachable!("{other:?} is not part of a filter"),
    }
}

/// The tree, written out with the operator first.
fn show(e: &Expr) -> String {
    match e {
        Expr::Flag(name) => name.clone(),
        Expr::And(l, r) => format!("(and {} {})", show(l), show(r)),
    }
}

/// Whether the filter holds, given the flags that are set.
fn eval(e: &Expr, set: &[String]) -> bool {
    match e {
        Expr::Flag(name) => set.iter().any(|f| f == name),
        Expr::And(l, r) => eval(l, set) && eval(r, set),
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [command, source, flags @ ..] = args.as_slice() else {
        println!("usage: exam_peg tree FILTER | exam_peg run FILTER FLAG...");
        return;
    };
    let parsed = match Flags::parse(Rule::top, source) {
        Ok(mut pairs) => build(pairs.next().unwrap()),
        Err(e) => {
            println!("{e}");
            return;
        }
    };
    match command.as_str() {
        "tree" => println!("{}", show(&parsed)),
        "run" => println!("{}", if eval(&parsed, flags) { "yes" } else { "no" }),
        other => println!("there is no {other} command"),
    }
}
RS
  chown -R learner:learner "$p"
}
