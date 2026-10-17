---
id: errors-and-spans
title: "Errors and spans"
summary: "A parse error that says `stops at byte 14` is a parse error nobody can use. This lesson turns a byte offset into the thing a compiler shows you: the line it is on, carets under the exact characters, a label saying what was expected and a note saying what to do — first drawn by hand, with the two bugs that drawing it by hand always has, and then with `annotate-snippets`, the crate that draws rustc's own diagnostics."
minutes: 50
objectives:
  - "Say why an error carries a span rather than a position"
  - "Draw the input with carets under the part that is wrong"
  - "Place the carets by characters rather than bytes, and know what breaks when you do not"
  - "Turn a byte offset into a line number and a column in a multi-line input"
  - "Render a diagnostic with `annotate-snippets`, the way rustc renders one"
  - "Give every mistake in a parser a message, a span, a label and, where there is one, a note"
sources:
  - title: "annotate-snippets, the crate page"
    url: https://docs.rs/annotate-snippets/0.12.16/annotate_snippets/
  - title: "annotate-snippets, Struct Snippet"
    url: https://docs.rs/annotate-snippets/0.12.16/annotate_snippets/struct.Snippet.html
  - title: "annotate-snippets, Struct Renderer"
    url: https://docs.rs/annotate-snippets/0.12.16/annotate_snippets/renderer/struct.Renderer.html
  - title: "std, str::char_indices"
    url: https://doc.rust-lang.org/std/primitive.str.html#method.char_indices
  - title: "std, Range"
    url: https://doc.rust-lang.org/std/ops/struct.Range.html
resources:
  - title: "The rustc dev guide, emitting diagnostics"
    url: https://rustc-dev-guide.rust-lang.org/diagnostics.html
    kind: guide
    note: "The rules the compiler holds itself to for error text: what belongs in the title, in the label and in the note, and what never belongs in any of them."
  - title: "miette, the crate page"
    url: https://docs.rs/miette/7.6.0/miette/
    kind: docs
    note: "The other way to do this: a diagnostic trait for error types, with the renderer attached to the error rather than called by hand."
  - title: "ariadne, the crate page"
    url: https://docs.rs/ariadne/0.5.1/ariadne/
    kind: docs
    note: "A third renderer, with multi-file reports and a taste for colour; worth a look for the pictures alone."
---

## A number is not a message

The combinator parser in the last lesson ended with three failures that all said the same thing: it stopped at byte 7, at byte 14, at byte 14. The hand-written parser in the first lesson did better — it said a field needs an operator after it, and gave a number — but a number is still a thing the reader has to count out on their fingers.

What a compiler shows instead has four parts, and they are worth naming because a parser has to produce all four:

- the **message**: what is wrong, in a sentence, with no jargon from inside the parser in it
- the **span**: the part of the input it is about, as a range of bytes — not a position, a range, because `this string never ends` is about a string and not about a quote
- the **label**: what that underlined part should have been
- the **note**: what to do instead, when there is something useful to say

The first lesson's parser already had two of them. This lesson builds the other two and draws all four.

```console runnable
$ cargo new diag
    Creating binary (application) `diag` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add annotate-snippets
    Updating crates.io index
      Adding annotate-snippets v0.12.16 to dependencies
             Features:
             + std
             - simd
             - testing-colors
    Updating crates.io index
     Locking 4 packages to highest Rust 1.99.0 compatible versions
$ cargo tree --depth 1
diag v0.1.0 (/home/learner/lab/diag)
└── annotate-snippets v0.12.16
```

`annotate-snippets` is the crate that renders the Rust compiler's diagnostics — the one that draws the arrows and the carets you have been reading since the first lesson of this course. Before using it, though, it is worth drawing one by hand, because the drawing is ten lines and the two ways of getting it wrong are the point.

## Carets under the input

```console runnable
$ cat src/main.rs
//! diag: a mistake, drawn under the input it is in.
use std::ops::Range;

/// The input, and a row of carets under the part that is wrong.
fn caret(input: &str, span: Range<usize>, message: &str) -> String {
    let mut out = String::new();
    out.push_str(input);
    out.push('\n');
    out.push_str(&" ".repeat(span.start));
    out.push_str(&"^".repeat(span.end - span.start));
    out.push(' ');
    out.push_str(message);
    out
}

fn main() {
    let input = "level = error and bytes > 5x0";
    println!("{}", caret(input, 27..29, "and was expected here"));
    println!("{}", caret(input, 18..23, "the field this compares"));
    println!("{}", caret(input, 0..13, "this comparison is complete"));
}
$ cargo run -q
level = error and bytes > 5x0
                           ^^ and was expected here
level = error and bytes > 5x0
                  ^^^^^ the field this compares
level = error and bytes > 5x0
^^^^^^^^^^^^^ this comparison is complete
```

A string of spaces as long as the start of the span, then a caret per byte of it. That is the entire idea, and for ASCII input on one line it is also entirely correct.

Notice what the span bought: the third call underlines a whole comparison, and the first underlines two characters rather than pointing between them. An error that could only say `at 27` can only ever draw one caret, and `^` under the `x` of `5x0` says less than `^^` under `x0`.

## The first way it goes wrong

```console runnable
$ cat src/main.rs
//! diag: the same carets, under a line with wider characters in it.
use std::ops::Range;

/// Carets placed by counting bytes.
fn by_bytes(input: &str, span: Range<usize>) -> String {
    format!(
        "{input}\n{}{}",
        " ".repeat(span.start),
        "^".repeat(span.end - span.start)
    )
}

/// Carets placed by counting characters.
fn by_chars(input: &str, span: Range<usize>) -> String {
    let before = input[..span.start].chars().count();
    let wide = input[span].chars().count();
    format!("{input}\n{}{}", " ".repeat(before), "^".repeat(wide))
}

fn main() {
    let input = "msg = \"le café\" and bytes > 5x0";
    println!("the x is byte {}", input.find('x').unwrap());
    println!("{}", by_bytes(input, 30..32));
    println!("{}", by_chars(input, 30..32));
}
$ cargo run -q
the x is byte 30
msg = "le café" and bytes > 5x0
                              ^^
msg = "le café" and bytes > 5x0
                             ^^
```

The caret is one column to the right, and the reason is the `é`: it is one character and two bytes, so the span — which counts bytes, because that is what slicing a `&str` needs — is a byte ahead of the column, which counts characters.

Both numbers are right about different things. The fix is to keep the span in bytes and convert when drawing: `input[..span.start].chars().count()` is how many characters to skip, and the characters in the span itself are how many carets to draw. Any input with an accent, an emoji or a name in another script finds this bug immediately, and the test for it is a single line in a test file.

There is a third number this lesson does not chase. A character is not a column either: an emoji is two columns wide in most terminals and a combining accent is none. The crate at the end of this lesson knows about that; code written by hand almost never does.

## A span in a file

A filter typed on the command line is one line. A filter read out of a configuration file is not:

```console runnable
$ cat src/main.rs
//! diag: a byte offset, turned into a line and a column.
use std::ops::Range;

/// The line the offset is on, counting from 1, and where the line starts.
fn line_at(input: &str, at: usize) -> (usize, usize) {
    let mut number = 1;
    let mut start = 0;
    for (i, c) in input.char_indices() {
        if i >= at {
            break;
        }
        if c == '\n' {
            number += 1;
            start = i + 1;
        }
    }
    (number, start)
}

/// The mistake, drawn under the one line it is on.
fn report(input: &str, span: Range<usize>, message: &str) -> String {
    let (number, start) = line_at(input, span.start);
    let end = input[start..].find('\n').map_or(input.len(), |i| start + i);
    let line = &input[start..end];
    let column = input[start..span.start].chars().count();
    format!(
        "filter:{number}:{}: {message}\n{number} | {line}\n{} | {}{}",
        column + 1,
        " ".repeat(number.to_string().len()),
        " ".repeat(column),
        "^".repeat(input[span].chars().count())
    )
}

fn main() {
    let input = "level = error\n  and bytes > 5x0\n  and service = api";
    println!(
        "{}",
        report(input, 29..31, "a comparison can only be followed by and")
    );
}
$ cargo run -q
filter:2:16: a comparison can only be followed by and
2 |   and bytes > 5x0
  |                ^^
```

`line_at` walks the input once, counting newlines up to the offset, and gives back the line number and where that line starts — which is everything needed to cut the line out and place the caret in it. The `filter:2:16` on the front is the format every compiler and every editor understands: open the file, go to the line, go to the column.

That is about thirty lines to do what every diagnostic needs. It also still has the column bug fixed above, has no colour, does not handle a span that covers two lines, and does not know what to do when the line is four hundred characters long. All four of those are solved problems.

## The way rustc draws it

```console runnable
$ cat src/main.rs
//! diag: the same mistake, rendered the way the compiler renders one.
use annotate_snippets::{AnnotationKind, Level, Renderer, Snippet};

fn main() {
    let input = "level = error\n  and bytes > 5x0\n  and service = api";
    let report = &[Level::ERROR
        .primary_title("a comparison can only be followed by and")
        .element(
            Snippet::source(input).path("filter").annotation(
                AnnotationKind::Primary
                    .span(29..31)
                    .label("and was expected here"),
            ),
        )
        .element(
            Level::HELP.message("two comparisons are joined by and: level = error and bytes > 5"),
        )];
    println!("{}", Renderer::plain().render(report));
}
$ cargo run -q
error: a comparison can only be followed by and
 --> filter:2:16
  |
2 |   and bytes > 5x0
  |                ^^ and was expected here
  |
  = help: two comparisons are joined by and: level = error and bytes > 5
```

Same input, same span, no drawing code. `Snippet::source` holds the input, `AnnotationKind::Primary.span(..)` is the underlined range with its label, `Level::ERROR.primary_title(..)` is the message, and `Level::HELP.message(..)` is the note at the bottom. The renderer finds the line, counts the columns, draws the gutter and lays it out.

`Renderer::plain()` is the one to test against: it produces exactly those characters with no escape codes in them, so a check can compare the whole block. `Renderer::styled()` is the same output in colour, which is what a program should use when its output is a terminal.

The parts of the diagnostic map one to one onto the four things listed at the top of this lesson, which is not a coincidence: the crate's shape is the compiler's idea of what an error is.

## Every mistake, with its span

Here is the filter parser once more — the lexer and the recursive-descent parser from the first lesson, cut down to the part that finds mistakes — with every error carrying all four parts:

```console runnable
$ cat src/main.rs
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
            out.push(Token {
                tok: Tok::Op(c),
                span: at..at + 1,
            });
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
            out.push(Token {
                tok: Tok::Text(text),
                span: at..at + end + 2,
            });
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
            out.push(Token {
                tok: Tok::Num(value),
                span: at..at + n,
            });
            at += n;
        } else if word_char(c) {
            let n: usize = rest
                .chars()
                .take_while(|&c| word_char(c))
                .map(char::len_utf8)
                .sum();
            out.push(Token {
                tok: Tok::Word(rest[..n].to_string()),
                span: at..at + n,
            });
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
        let Some(Token {
            tok: Tok::Word(field),
            ..
        }) = self.bump()
        else {
            return Err(Mistake {
                message: "a comparison starts with a field name".to_string(),
                span,
                label: "a field name was expected here".to_string(),
                help: None,
            });
        };
        let span = self.here();
        let Some(Token {
            tok: Tok::Op(_), ..
        }) = self.bump()
        else {
            return Err(Mistake {
                message: format!("{field} needs an operator after it"),
                span,
                label: "one of =, > or < was expected here".to_string(),
                help: None,
            });
        };
        let span = self.here();
        match self.bump() {
            Some(Token {
                tok: Tok::Word(_) | Tok::Text(_) | Tok::Num(_),
                ..
            }) => Ok(()),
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
    let mut p = Parser {
        input,
        tokens,
        pos: 0,
    };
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
$ cargo run -q -- "level = error and bytes > 500"
2 comparisons, all of them understood
$ cargo run -q -- 'level = error and bytes > 5x0'
error: a comparison can only be followed by and
 --> filter:1:28
  |
1 | level = error and bytes > 5x0
  |                            ^^ and was expected here
$ cargo run -q -- 'level == error'
error: a comparison ends with a value
 --> filter:1:8
  |
1 | level == error
  |        ^ a word, a number or a quoted string was expected here
$ cargo run -q -- 'msg = "the disk'
error: this string never ends
 --> filter:1:7
  |
1 | msg = "the disk
  |       ^ the quote that opens it is here
$ cargo run -q -- 'level error'
error: level needs an operator after it
 --> filter:1:7
  |
1 | level error
  |       ^^^^^ one of =, > or < was expected here
$ cargo run -q -- 'bytes > 99999999999999999999'
error: this number is too big
 --> filter:1:9
  |
1 | bytes > 99999999999999999999
  |         ^^^^^^^^^^^^^^^^^^^^ the largest a filter can hold is 9223372036854775807
$ cargo run -q -- 'level ='
error: a comparison ends with a value
 --> filter:1:7
  |
1 | level =
  |       ^ a word, a number or a quoted string was expected here
```

`Mistake` is the whole of it: a message, a range, a label and an optional note. The lexer fills one in for a character that cannot start anything, for a number too big to hold and for a string that is never closed; the parser fills one in for a missing field name, a missing operator and a missing value, and `here` gives each of them a span to point at — the next token's, or the last character of the input when there is no next token.

Read the three runs at the end. `level error` names the field and underlines the word that should have been an operator. `bytes > 99999999999999999999` underlines all twenty digits. `level =` has nothing left to point at, so it points at the `=` and says what should have followed it. None of them say `Tag`, `Eof` or `byte 14`.

What is still missing is in the first run: the parser stops at the first mistake. A compiler reports all of them, by recovering — skipping to the next token it recognises and carrying on, so that what comes back is a list of mistakes rather than one. Returning a list where [[error-handling]] returned a single error is most of that work, and it is what the exam at the end of this module asks for.

```quiz
id: why-a-span
question: "Why does the error carry a range rather than a single offset?"
options:
  - text: "Because a mistake is about a piece of the input — a word, a number, a whole string — and underlining it says more than pointing at its first byte"
    correct: true
  - text: "Because a single offset cannot be converted to a line and column"
    correct: false
  - text: "Because `annotate-snippets` cannot render a single position"
    correct: false
  - text: "Because ranges are cheaper to compare than offsets"
    correct: false
explain: "A range is what lets the diagnostic underline twenty digits, or a string from its opening quote to the end of the input. The offset is still in there — it is the start of the range."
```

```quiz
id: bytes-or-chars
question: "A span is `30..32` and the input before it contains an `é`. How many spaces go in front of the carets?"
options:
  - text: "`input[..30].chars().count()`, which is 29 — the span counts bytes and the drawing counts characters"
    correct: true
  - text: "30, the start of the span, because a space is one byte"
    correct: false
  - text: "`input[..30].len()`, which is the same as the start of the span"
    correct: false
  - text: "Either: the two are the same as long as the input is valid UTF-8"
    correct: false
explain: "Spans are byte offsets because slicing a `&str` takes byte offsets. Drawing is in characters. Every character above U+007F makes the two disagree, which is why this bug survives until somebody types an accent."
```

```quiz
id: what-a-label-says
question: "A parser underlines the word `error` in `level error`. What belongs in the label?"
options:
  - text: "What was expected there — one of =, > or <"
    correct: true
  - text: "The name of the parser function that failed"
    correct: false
  - text: "The token kind the lexer produced, as the parser's enum spells it"
    correct: false
  - text: "Nothing: the message at the top already said it"
    correct: false
explain: "The reader of a parse error knows what they typed and not how the parser is built. `Word`, `Tag` and `cmp` are facts about your code; `one of =, > or < was expected here` is a fact about their filter."
```

```quiz
id: renderer-plain-for-tests
question: "A test wants to compare a whole rendered diagnostic against the text it expects. Which renderer, and why?"
options:
  - text: "`Renderer::plain()`: it produces exactly those characters with no escape codes in them, so the comparison is against what is written in the test"
    correct: true
  - text: "`Renderer::styled()`, with the colours stripped afterwards by the test"
    correct: false
  - text: "Either: the renderer only decides the colour, and the characters are the same"
    correct: false
  - text: "Neither — a diagnostic is compared by its parts, never as a block of text"
    correct: false
explain: "The styled one is the same output with escape codes for a terminal. Keeping the two apart is what makes the drawing testable at all."
```

```quiz
id: line-at
question: "A filter comes from a configuration file rather than a command line, and a span is a byte offset into the whole file. What does `line_at` have to give back for the caret to be drawn?"
options:
  - text: "The line number and where that line starts — the number for the heading, the start so the line can be cut out and the caret placed inside it"
    correct: true
  - text: "The line number alone, since the caret counts from the span"
    correct: false
  - text: "The text of the line, with the span already converted to a column"
    correct: false
  - text: "The number of lines in the file, so the line numbers can be padded"
    correct: false
explain: "One walk over the input counting newlines gives both. Everything a one-line drawing did then works unchanged, with the offsets measured from the start of the line instead of the start of the input."
```

```quiz
id: stops-at-the-first-mistake
question: "The parser with spans reports one mistake and stops. What does a compiler do instead, and what does that need?"
options:
  - text: "Reports all of them, by recovering: skipping to the next token it recognises and carrying on, so one run gives a list of mistakes rather than the first"
    correct: true
  - text: "Reports all of them, by running the parse once per mistake"
    correct: false
  - text: "The same: a compiler also stops at the first parse error"
    correct: false
  - text: "Reports all of them, by parsing each line independently"
    correct: false
explain: "Recovery is why a compiler can show five errors from one file. It costs a decision per rule about where it is safe to resume, which is why a small language is often happier stopping."
```

```task
id: a-help-line
title: "A note at the bottom"
goal: |
  `level == error` gets the right message — a comparison ends with a value — and no advice. Add a note for the case the parser can recognise: when the thing in the value's place is an operator, the filter almost certainly has one `=` too many.

  - When a comparison's value turns out to be an operator, the diagnostic gains a `help:` line that mentions that operator.
  - When the value is missing for any other reason, including when the input simply ends, there is no `help:` line.
  - Everything else about the diagnostic stays as it was.
hints:
  - "`Mistake` already has the field; the arm that builds this error passes `None` for it."
  - "The arm cannot see which token it rejected, because the match is on `self.bump()` directly. Put the token in a variable first, then match on it twice: once for the three kinds that are values, once for the note."
  - "`Level::HELP.message(..)` is already wired up in `report`: a `Some(..)` in `help` is all it takes."
folder: /home/learner/lab/diag
setup: |
  @include shared/lib.sh
  diag_pkg 'is an operator' 'at..input.len()'
checks:
  - name: the note is there, and only where it belongs
    run: |
      @include shared/lib.sh
      fresh_diag || exit 0
      $b 'level == error' | grep -c '= help:'
      $b 'level =' | grep -c '= help:'
      $b 'level error' | grep -c '= help:'
    expect: |
      1
      0
      0
    timeout: 300
  - name: the note is the last line, and the message is unchanged
    run: |
      @include shared/lib.sh
      fresh_diag || exit 0
      $b 'level == error' | head -1
      $b 'level == error' | tail -1
    match: "error: a comparison ends with a value\n  = help: .+"
    timeout: 300
solution: |
  cd /home/learner/lab/diag
  cat > src/main.rs <<'RS'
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
          let next = self.bump();
          match next {
              Some(Token { tok: Tok::Word(_) | Tok::Text(_) | Tok::Num(_), .. }) => Ok(()),
              other => Err(Mistake {
                  message: "a comparison ends with a value".to_string(),
                  span,
                  label: "a word, a number or a quoted string was expected here".to_string(),
                  help: match other {
                      Some(Token { tok: Tok::Op(c), .. }) => {
                          Some(format!("{c} is an operator, and a comparison has room for one"))
                      }
                      _ => None,
                  },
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
  cargo build -q
```

```task
id: the-whole-string
title: "Underline the whole string"
goal: |
  A string that is never closed underlines its opening quote, which is one caret under a mistake that is fifteen characters long. Underline the string instead: from the quote that opens it to the end of the input.

  - `msg = "the disk` underlines from the quote to the last character of the input.
  - A filter whose strings are all closed is unaffected.
  - The message stays the same.
hints:
  - "The span is built in the lexer, in the arm that fails to find a closing quote."
  - "The string runs from where the lexer is now to the end of the input, and both of those numbers are already in scope."
folder: /home/learner/lab/diag
setup: |
  @include shared/lib.sh
  diag_pkg 'is an operator' 'at..input.len()'
checks:
  - name: the carets cover the string
    run: |
      @include shared/lib.sh
      fresh_diag || exit 0
      $b 'msg = "the disk' | grep -o '\^\+'
      $b 'level = error and msg = "x' | grep -o '\^\+'
    expect: |
      ^^^^^^^^^
      ^^
    timeout: 300
  - name: a closed string is still a value
    run: |
      @include shared/lib.sh
      fresh_diag || exit 0
      $b 'msg = "the disk is full"'
      $b 'msg = "the disk' | head -1
    expect: |
      one comparison, understood
      error: this string never ends
    timeout: 300
solution: |
  cd /home/learner/lab/diag
  cat > src/main.rs <<'RS'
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
                      span: at..input.len(),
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
  cargo build -q
```
