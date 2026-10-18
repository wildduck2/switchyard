---
id: the-query-endpoint
title: "The query endpoint"
summary: "This is the lesson the whole capstone is for: the query language from the parsing module becomes the where parameter of the list endpoint. A filter is lexed, parsed into a tree, checked against the fields the service has, and turned into a WHERE clause with a question mark for every value — and sqlx makes the service say out loud that the clause it built is still only shape. A filter that is wrong comes back as a 400 with carets under the part that is wrong."
minutes: 65
objectives:
  - "Carry a parser's spans all the way to an HTTP body, so a 400 can point at the mistake"
  - "Turn a tree into a WHERE clause with one question mark per value, and the values in order"
  - "Say why the field list is a constant in the source and the values never are"
  - "Use `AssertSqlSafe` for a query built at runtime, and state the audit it stands for"
  - "Give an error variant two fields when one answer needs a message and a drawing"
  - "Show that a value full of quotes and semicolons is data, by trying it against a live service"
sources:
  - title: "sqlx, Struct sqlx::AssertSqlSafe"
    url: https://docs.rs/sqlx/0.9.0/sqlx/struct.AssertSqlSafe.html
  - title: "sqlx, Struct sqlx::query::QueryAs, method bind"
    url: https://docs.rs/sqlx/0.9.0/sqlx/query/struct.QueryAs.html#method.bind
  - title: "SQLite, Expressions: the LIKE operator"
    url: https://www.sqlite.org/lang_expr.html#like
  - title: "serde, Field attributes: rename"
    url: https://serde.rs/field-attrs.html#rename
  - title: "axum, Struct axum::extract::Query"
    url: https://docs.rs/axum/0.8.9/axum/extract/struct.Query.html
resources:
  - title: "OWASP, SQL Injection Prevention Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/SQL_Injection_Prevention_Cheat_Sheet.html
    kind: reference
    note: "The rule this lesson's design follows: values are bound, and anything that cannot be bound is chosen from a list you wrote."
  - title: "SQLite, Query Planning"
    url: https://www.sqlite.org/queryplanner.html
    kind: reference
    note: "What the index on level is for, once filters start arriving."
---

## One file for the language

The service can list events and read one by id. What it cannot do is answer a question, and the question people actually have — every error from the api service over five hundred bytes — is the one the [[parsing]] module built a language for.

That language arrives here as one file. The lexer and the parser are the ones that module ended with: tokens carrying spans, one function per precedence level, brackets handled by recursion with a depth limit. What is new is the last third of the file, where a tree becomes SQL, and the rule that holds the whole design together: a value never becomes text in a statement.

```console runnable
$ wc -l src/*.rs
   45 src/error.rs
  311 src/filter.rs
   81 src/http.rs
    8 src/lib.rs
   62 src/main.rs
   97 src/store.rs
  604 total
$ sed -n '1,72p' src/filter.rs
//! The filter language, and the SQL a filter turns into.
//!
//! The lexer and the parser are the ones the parsing module built: spans on every token, one
//! function per precedence level, and brackets. What is new is the last part of the file — a
//! filter becomes a WHERE clause with a question mark for every value, and the values to bind
//! into it, in the order they appear.

/// Where a piece of the filter came from, as byte offsets into it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Span {
    pub start: usize,
    pub end: usize,
}

/// One piece of a filter.
#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Word(String),
    Text(String),
    Num(i64),
    Eq,
    Gt,
    Lt,
    Open,
    Close,
}

/// A token, and where it was.
#[derive(Debug, Clone, PartialEq)]
struct Token {
    tok: Tok,
    span: Span,
}

/// What the filter was not, and the part of it that is wrong.
#[derive(Debug, Clone, PartialEq)]
pub struct Mistake {
    pub message: String,
    pub span: Span,
}

/// The right-hand side of a comparison: whatever a value is, it is bound, never pasted.
#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Text(String),
    Num(i64),
}

/// What a filter says.
#[derive(Debug, Clone, PartialEq)]
pub enum Expr {
    Cmp {
        field: String,
        op: &'static str,
        value: Value,
    },
    And(Box<Expr>, Box<Expr>),
    Or(Box<Expr>, Box<Expr>),
}

/// The columns a filter may name. A field is part of the statement and not a value bound into
/// it, so the only safe way to allow one is to have written it down here.
pub const FIELDS: [&str; 6] = ["id", "at", "level", "service", "message", "bytes"];

/// How deep the brackets of a filter may go. The parser recurses, and the filter comes from a
/// stranger.
const MAX_DEPTH: usize = 32;

/// The characters a bare word is made of.
fn word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_' || c == '.' || c == '-' || c == '/'
}
```

Six types and two constants, and the two constants are the security model.

`FIELDS` is the list of column names a filter may mention. A field name cannot be bound — there is no question mark that stands for a column — so the only way to let a stranger name one is to compare what they wrote against a list you wrote. Six strings, and a filter naming anything else is refused by name.

`MAX_DEPTH` is there because `primary` calls `or` calls `and` calls `primary`, and the input is a string from outside. Without a limit, a filter of a thousand open brackets is a thousand stack frames, and the service dies rather than answers. Thirty-two is far past what anybody types and far short of what breaks the stack.

`Value` is the type that keeps the rule. The right-hand side of a comparison is either text or a number, and in both cases it leaves the parser as a `Value` — never as a piece of SQL. `Expr::Cmp` holds the field as a `String`, the operator as a `&'static str` taken from a match on the token, and the value as a `Value`. Every one of those three is a different kind of thing, and the type says which.

## The lexer, with the spans kept

```console runnable
$ sed -n '/^\/\/\/ Every token in the filter/,/^}/p' src/filter.rs
/// Every token in the filter, or the first thing that was not one.
fn lex(input: &str) -> Result<Vec<Token>, Mistake> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < input.len() {
        let rest = &input[i..];
        let c = rest.chars().next().unwrap();
        if c.is_whitespace() {
            i += c.len_utf8();
        } else if c == '=' || c == '>' || c == '<' || c == '(' || c == ')' {
            let tok = match c {
                '=' => Tok::Eq,
                '>' => Tok::Gt,
                '<' => Tok::Lt,
                '(' => Tok::Open,
                _ => Tok::Close,
            };
            out.push(Token { tok, span: Span { start: i, end: i + 1 } });
            i += 1;
        } else if c == '"' {
            let Some(len) = rest[1..].find('"') else {
                return Err(Mistake {
                    message: "this string never ends".to_string(),
                    span: Span { start: i, end: input.len() },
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
                return Err(Mistake {
                    message: "this number is too big".to_string(),
                    span: Span { start: i, end: i + len },
                });
            };
            out.push(Token {
                tok: Tok::Num(n),
                span: Span { start: i, end: i + len },
            });
            i += len;
        } else if word_char(c) {
            let len: usize = rest
                .chars()
                .take_while(|c| word_char(*c))
                .map(char::len_utf8)
                .sum();
            out.push(Token {
                tok: Tok::Word(rest[..len].to_string()),
                span: Span { start: i, end: i + len },
            });
            i += len;
        } else {
            return Err(Mistake {
                message: format!("nothing in a filter starts with {c}"),
                span: Span { start: i, end: i + c.len_utf8() },
            });
        }
    }
    Ok(out)
}
```

Five kinds of thing come out of it: bare words, quoted text, numbers, the three comparison characters, and brackets. Every one carries a `Span`, which is the byte range it came from, and those ranges are what makes a useful error possible later — a parser that throws away positions can only say that something is wrong, never where.

Two details earn their place. `word_char` allows dots, dashes, slashes and underscores in a bare word, so `auth-api`, `/var/log/syslog` and `2026-10-17T06:03:40Z` can be written without quotes; a value with a space in it needs them. And the unterminated string gets its own message with the span of the quote that opened it, rather than being reported at the end of the input, because the mistake is where the quote is.

## The parser, one function per precedence level

```console runnable
$ sed -n '/^\/\/\/ The tokens of one filter/,/^}/p' src/filter.rs
/// The tokens of one filter, how far through them the parser is, and how deep it has gone.
struct Parser<'a> {
    input: &'a str,
    tokens: Vec<Token>,
    pos: usize,
    depth: usize,
}
$ sed -n '/^impl<.a> Parser/,/^}/p' src/filter.rs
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

    /// The span of the token ahead, or the empty one at the end of the filter.
    fn span(&self) -> Span {
        match self.peek() {
            Some(t) => t.span,
            None => Span { start: self.input.len(), end: self.input.len() },
        }
    }

    /// Whether the token ahead is this word.
    fn at_word(&self, want: &str) -> bool {
        matches!(self.peek(), Some(Token { tok: Tok::Word(w), .. }) if w == want)
    }

    /// and-expressions joined by or: the loosest level, so the outermost one.
    fn or(&mut self) -> Result<Expr, Mistake> {
        let mut left = self.and()?;
        while self.at_word("or") {
            self.bump();
            let right = self.and()?;
            left = Expr::Or(Box::new(left), Box::new(right));
        }
        Ok(left)
    }

    /// Comparisons joined by and: tighter than or, so further in.
    fn and(&mut self) -> Result<Expr, Mistake> {
        let mut left = self.primary()?;
        while self.at_word("and") {
            self.bump();
            let right = self.primary()?;
            left = Expr::And(Box::new(left), Box::new(right));
        }
        Ok(left)
    }

    /// A comparison, or a whole filter in brackets — which is where the recursion is.
    fn primary(&mut self) -> Result<Expr, Mistake> {
        match self.peek() {
            Some(Token { tok: Tok::Open, .. }) => {}
            _ => return self.cmp(),
        }
        let open = self.span();
        self.bump();
        self.depth += 1;
        if self.depth > MAX_DEPTH {
            return Err(Mistake {
                message: format!("a filter may not nest more than {MAX_DEPTH} brackets deep"),
                span: open,
            });
        }
        let inside = self.or()?;
        self.depth -= 1;
        match self.peek() {
            Some(Token { tok: Tok::Close, .. }) => {
                self.bump();
                Ok(inside)
            }
            _ => Err(Mistake {
                message: "this bracket is never closed".to_string(),
                span: open,
            }),
        }
    }

    /// field op value, with the field one this service has.
    fn cmp(&mut self) -> Result<Expr, Mistake> {
        let span = self.span();
        let Some(Token { tok: Tok::Word(field), span: named }) = self.bump() else {
            return Err(Mistake {
                message: "a comparison starts with a field name".to_string(),
                span,
            });
        };
        if FIELDS.iter().all(|f| *f != field) {
            return Err(Mistake {
                message: format!("no such field: {field}"),
                span: named,
            });
        }
        let span = self.span();
        let op = match self.bump() {
            Some(Token { tok: Tok::Eq, .. }) => "=",
            Some(Token { tok: Tok::Gt, .. }) => ">",
            Some(Token { tok: Tok::Lt, .. }) => "<",
            _ => {
                return Err(Mistake {
                    message: format!("{field} needs =, > or < after it"),
                    span,
                });
            }
        };
        let span = self.span();
        let value = match self.bump() {
            Some(Token { tok: Tok::Text(s), .. }) => Value::Text(s),
            Some(Token { tok: Tok::Word(w), .. }) => Value::Text(w),
            Some(Token { tok: Tok::Num(n), .. }) => Value::Num(n),
            _ => {
                return Err(Mistake {
                    message: "a comparison ends with a value".to_string(),
                    span,
                });
            }
        };
        Ok(Expr::Cmp { field, op, value })
    }
}
```

`or` loops over `and`, `and` loops over `primary`, and `primary` is either a bracket — recursing into `or` — or a comparison. That shape is what makes `level = error or level = warn and bytes > 500` mean what people expect: the `and` binds tighter because it is further down.

`cmp` is where the service's own rules go. The field is checked against `FIELDS` and refused by name if it is not there. The operator is one of three tokens. The value is a word, a quoted text or a number — and a bare word on the right becomes `Value::Text`, so `level = error` works without quotes while `message = "the disk is full"` needs them.

`parse` runs the lexer, runs `or`, and then insists that nothing is left over. That last check is worth its four lines: without it, `level = error nonsense` would parse the first comparison, stop, and quietly answer a question nobody asked.

## A tree is not SQL until the last moment

```console runnable
$ sed -n '/^\/\/\/ The whole filter, with nothing left over/,$p' src/filter.rs
/// The whole filter, with nothing left over.
pub fn parse(input: &str) -> Result<Expr, Mistake> {
    let tokens = lex(input)?;
    let mut p = Parser { input, tokens, pos: 0, depth: 0 };
    let e = p.or()?;
    match p.peek() {
        None => Ok(e),
        Some(t) => {
            let text = &input[t.span.start..t.span.end];
            Err(Mistake {
                message: format!("{text} can only come after and or or"),
                span: t.span,
            })
        }
    }
}

/// The filter with carets under the part that is wrong, the way a compiler draws it.
pub fn carets(input: &str, m: &Mistake) -> String {
    let before = input[..m.span.start].chars().count();
    let wide = input[m.span.start..m.span.end].chars().count().max(1);
    format!("{input}\n{}{}", " ".repeat(before), "^".repeat(wide))
}

/// The WHERE clause a filter becomes, and the values to bind into it, left to right.
pub fn to_sql(e: &Expr) -> (String, Vec<Value>) {
    let mut values = Vec::new();
    let sql = clause(e, &mut values);
    (sql, values)
}

/// One node of the clause, pushing its values as it goes.
fn clause(e: &Expr, values: &mut Vec<Value>) -> String {
    match e {
        Expr::Cmp { field, op, value } => {
            values.push(value.clone());
            format!("{field} {op} ?")
        }
        Expr::And(a, b) => format!("({} AND {})", clause(a, values), clause(b, values)),
        Expr::Or(a, b) => format!("({} OR {})", clause(a, values), clause(b, values)),
    }
}
```

`to_sql` walks the tree and returns two things: a string of SQL with a question mark everywhere a value goes, and the values themselves in the order the question marks appear. `clause` is four lines of recursion — a comparison pushes its value and writes `field op ?`, an `And` or an `Or` wraps its two sides in brackets — and the brackets it writes are not the ones the user typed. They are the tree's own shape, which is why the SQL cannot mean something different from the filter.

`carets` is the error drawing: the filter on one line and a run of carets under the span on the next, counted in characters rather than bytes so that a filter with an accented letter in it still lines up.

So `level = error and bytes > 700` becomes `(level = ? AND bytes > ?)` with two values beside it, and `message = "a quote ' and a semicolon ;"` becomes `message = ?` with one value that is exactly that text, quote and semicolon included. There is nowhere in this design for a value to turn into SQL, because the only path from a `Value` to the database is `bind`.

## Wiring it to the endpoint

```console runnable
$ sed -n '/^\/\/\/ What a list asks for/,/^}/p;/^\/\/\/ The newest events first, narrowed/,/^}/p' src/http.rs
/// What a list asks for: how many, and the filter they go through, if there is one. `where` is
/// a keyword in Rust, so the field is named for what it holds and renamed for the wire.
#[derive(Debug, Deserialize)]
pub struct ListQuery {
    #[serde(default = "twenty")]
    pub limit: i64,
    #[serde(rename = "where")]
    pub filter: Option<String>,
}
/// The newest events first, narrowed by the filter when the request carries one.
async fn list(
    State(app): State<App>,
    Query(q): Query<ListQuery>,
) -> Result<Json<Vec<Event>>, Error> {
    let Some(source) = q.filter.as_deref() else {
        return Ok(Json(store::list(&app.pool, q.limit).await?));
    };
    let expr = filter::parse(source).map_err(|m| Error::BadFilter {
        message: m.message.clone(),
        detail: filter::carets(source, &m),
    })?;
    let (clause, values) = filter::to_sql(&expr);
    Ok(Json(store::search(&app.pool, &clause, &values, q.limit).await?))
}
$ sed -n '/^\/\/\/ The newest events a filter keeps/,/^}/p' src/store.rs
/// The newest events a filter keeps, at most `limit` of them. The clause is the service's own
/// text, with a question mark everywhere a value goes; the values are bound, one at a time.
pub async fn search(
    pool: &SqlitePool,
    clause: &str,
    values: &[Value],
    limit: i64,
) -> Result<Vec<Event>, sqlx::Error> {
    let sql = format!("SELECT {COLUMNS} FROM event WHERE {clause} ORDER BY id DESC LIMIT ?");
    let mut q = sqlx::query_as::<_, Event>(AssertSqlSafe(sql));
    for v in values {
        q = match v {
            Value::Text(s) => q.bind(s.clone()),
            Value::Num(n) => q.bind(*n),
        };
    }
    q.bind(limit).fetch_all(pool).await
}
$ grep -n -A 4 'BadFilter' src/error.rs
15:    BadFilter { message: String, detail: String },
16-    /// The database said no, which is nobody's business but ours.
17-    Db(sqlx::Error),
18-}
19-
--
31:            Error::BadFilter { message, detail } => (
32-                StatusCode::BAD_REQUEST,
33-                json!({ "error": message, "detail": detail }),
34-            ),
35-            Error::Db(e) => {
$ cargo build 2>&1 | tail -2
   Compiling eventd v0.1.0 (/home/learner/lab/eventd)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 34.31s
```

Three changes, each small.

`ListQuery` grows a field. The parameter is called `where` on the wire, because that is what it is, and `where` is a keyword in Rust — so the field is named `filter` and `#[serde(rename = "where")]` maps one to the other. It is an `Option<String>`, and `None` is the plain list.

`list` branches on that option. With no filter it is the old path. With one, it parses, and `map_err` turns a `Mistake` into `Error::BadFilter`, carrying both the message and the drawing. Then `to_sql`, then `store::search`.

`search` is where sqlx has its say. The clause was built with `format!`, so it is a `String`, and a `String` is not `SqlSafeStr`. `AssertSqlSafe(sql)` is the way to say that an audit was done, and the audit is this: the only parts of that string that did not come from this file are the field names, and those came from `FIELDS`. Everything a stranger wrote is in `values`, and every one of them is bound by the loop underneath — `Value::Text` as text, `Value::Num` as a number — with the limit bound last, because it is the last question mark.

The error type grew a variant with two fields rather than one, because this answer has two things to say: what was wrong, and where. `BadFilter { message, detail }` becomes a 400 whose body has an `error` and a `detail`, and the match in `into_response` now produces a body rather than a message, since the variants no longer agree on what a body looks like.

## Asking it things

```console runnable
$ curl -s --get --data-urlencode 'where=level = error' http://127.0.0.1:3000/events; echo
[{"id":3,"at":"2026-10-17T06:05:00Z","level":"error","service":"db","message":"connection lost","bytes":640},{"id":1,"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}]
$ curl -s --get --data-urlencode 'where=level = error and bytes > 700' http://127.0.0.1:3000/events; echo
[{"id":1,"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}]
$ curl -s --get --data-urlencode 'where=service = db or bytes < 200' http://127.0.0.1:3000/events; echo
[{"id":3,"at":"2026-10-17T06:05:00Z","level":"error","service":"db","message":"connection lost","bytes":640},{"id":2,"at":"2026-10-17T06:04:10Z","level":"warn","service":"api","message":"slow answer","bytes":120}]
$ curl -s --get --data-urlencode 'where=(level = error or level = warn) and service = db' http://127.0.0.1:3000/events; echo
[{"id":3,"at":"2026-10-17T06:05:00Z","level":"error","service":"db","message":"connection lost","bytes":640}]
$ curl -s --get --data-urlencode 'where=message = "the disk is full"' http://127.0.0.1:3000/events; echo
[{"id":1,"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}]
$ curl -s --get --data-urlencode 'where=level = error and (bytes > 800 or service = db)' http://127.0.0.1:3000/events; echo
[{"id":3,"at":"2026-10-17T06:05:00Z","level":"error","service":"db","message":"connection lost","bytes":640},{"id":1,"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}]
```

Six filters, and the third is the one to read twice: `service = db or bytes < 200` keeps two events for different reasons, which is what an `OR` in a clause does, and both come back newest first because the ordering is the store's, not the filter's. The last one shows the brackets working — `error and (big or from the database)` keeps a 640-byte database error that neither half would have kept on its own.

A filter is a question about rows, not a query language with its own ordering, paging or columns. That line is worth holding: everything it can say ends up inside the `WHERE`, and nothing it can say reaches the `SELECT` or the `ORDER BY`.

## What a stranger cannot do

```console runnable
$ curl -s --get --data-urlencode "where=service = 'api' or 1=1" http://127.0.0.1:3000/events; echo
{"detail":"service = 'api' or 1=1\n          ^","error":"nothing in a filter starts with '"}
$ curl -s --get --data-urlencode "where=message = \"the disk is full\" or 1=1" http://127.0.0.1:3000/events; echo
{"detail":"message = \"the disk is full\" or 1=1\n                                ^","error":"a comparison starts with a field name"}
$ curl -s --get --data-urlencode "where=service = \"api\"; DROP TABLE event; --" http://127.0.0.1:3000/events; echo
{"detail":"service = \"api\"; DROP TABLE event; --\n               ^","error":"nothing in a filter starts with ;"}
$ sqlite3 events.db 'SELECT count(*) FROM event'
3
$ curl -s --get --data-urlencode "where=message = \"a quote ' and a semicolon ; in a value\"" http://127.0.0.1:3000/events; echo
[]
```

Three attempts, from the three directions people try.

The first uses a single quote, which is how a string is written in SQL. The lexer has no rule for that character at all, so the filter stops being a filter at the quote, and the caret is under it.

The second stays inside the language's own quoting and tries to add a condition after it. That parses as far as the comparison and then meets `or 1=1`, where `1` is not a field name — and because `parse` insists on the whole input, this is a 400 rather than a filter that half ran.

The third tries to end the statement and start another. The semicolon is not a character the lexer knows, so it never reaches the database; and the table still has its three rows afterwards, which is the only proof worth having.

The fourth line is the other half of the point. A value that is full of exactly the characters the first three tried — a quote and a semicolon, inside a quoted value — is accepted, searched for, and matches nothing, because by then it is a string being compared against a column. Data that looks like code is still data, as long as it never goes anywhere a parser for code will read it.

## When the filter is wrong

```console runnable
$ curl -s -i --get --data-urlencode 'where=level = ' http://127.0.0.1:3000/events; echo
HTTP/1.1 400 Bad Request
content-type: application/json
content-length: 73
date: Sat, 17 Oct 2026 09:41:55 GMT

{"detail":"level = \n        ^","error":"a comparison ends with a value"}
$ curl -s -i --get --data-urlencode 'where=levle = error' http://127.0.0.1:3000/events; echo
HTTP/1.1 400 Bad Request
content-type: application/json
content-length: 64
date: Sat, 17 Oct 2026 09:41:55 GMT

{"detail":"levle = error\n^^^^^","error":"no such field: levle"}
$ curl -s -i --get --data-urlencode 'where=level = error and' http://127.0.0.1:3000/events; echo
HTTP/1.1 400 Bad Request
content-type: application/json
content-length: 98
date: Sat, 17 Oct 2026 09:41:55 GMT

{"detail":"level = error and\n                 ^","error":"a comparison starts with a field name"}
$ curl -s -i --get --data-urlencode 'where=(level = error' http://127.0.0.1:3000/events; echo
HTTP/1.1 400 Bad Request
content-type: application/json
content-length: 69
date: Sat, 17 Oct 2026 09:41:55 GMT

{"detail":"(level = error\n^","error":"this bracket is never closed"}
$ curl -s -i --get --data-urlencode 'where=level == error' http://127.0.0.1:3000/events; echo
HTTP/1.1 400 Bad Request
content-type: application/json
content-length: 78
date: Sat, 17 Oct 2026 09:41:55 GMT

{"detail":"level == error\n       ^","error":"a comparison ends with a value"}
```

Five mistakes, five 400s, and every one of them names the thing and draws under it. A filter that stops after the equals sign is pointed at the end; a misspelled field gets carets under its whole width, because the span of a word is the word; a filter ending in `and` is pointed past the end at where the next comparison would have started; an unclosed bracket is pointed at the bracket that was opened, not at the end of the line where the trouble was noticed; and a doubled equals sign is pointed at the second one, which is where a value was expected.

That is the parsing module's work arriving where it was always going: the spans existed so that this line of JSON could exist, and a client that wants to show the user a caret has everything it needs in the `detail` field.

```quiz
id: a-name-checked-a-value-bound
question: "Why is the field name compared against `FIELDS` while the value is bound with a question mark?"
options:
  - text: "A column name cannot be a bound parameter, so the only safe way to accept one from outside is to match it against a list written in the source"
    correct: true
  - text: "Binding a column name would be slower than comparing it to a list"
    why: "Speed is not the issue; there is no placeholder for an identifier in SQL at all."
  - text: "`FIELDS` is only there to produce a nicer error message"
    why: "The message is a bonus. Without the list, a filter could name any column the table has, or any expression the database would accept."
  - text: "The values are checked against a list too, in `store::search`"
    why: "They are not, and they do not need to be: a bound value is never parsed as SQL."
explain: "Values have a safe path — `bind`. Names do not, so they get a list, and anything off the list is refused by name."
```

```quiz
id: what-assert-sql-safe-asserts
question: "`store::search` wraps its SQL in `AssertSqlSafe`. What is the programmer asserting?"
options:
  - text: "That everything in the built string is shape the service wrote — the columns, the table, the operators and the field names from `FIELDS` — and that every value from outside is in the bind list instead"
    correct: true
  - text: "That the string has been escaped with sqlx's escaping functions"
    why: "There is no escaping anywhere in this design, and that is the point: values are bound rather than escaped."
  - text: "That the query has been run before and worked"
    why: "It is about what the text is made of, not about whether it runs."
  - text: "That the clause came from a trusted user"
    why: "The clause came from a stranger's filter. What makes it safe is that the stranger's parts of it are all question marks."
explain: "The wrapper does not check anything. It is a signature on an audit, which is why the audit belongs in a comment next to it."
```

```quiz
id: a-value-that-looks-like-sql
question: "A filter arrives as `message = \"x'; DROP TABLE event; --\"`. What happens?"
options:
  - text: "It becomes `message = ?` with that whole text bound as one value, so the search matches nothing and the table is untouched"
    correct: true
  - text: "The lexer refuses it, because of the semicolon inside the quotes"
    why: "Inside a quoted value every character is part of the value. The semicolon is only a problem outside quotes, where the lexer has no rule for it."
  - text: "sqlx escapes the quote and runs the statement"
    why: "Nothing is escaped. The value is sent as a parameter, separately from the statement text."
  - text: "The table is dropped, which is why the `AssertSqlSafe` call is a mistake"
    why: "The capture in this lesson ends by counting the rows, and they are all still there."
explain: "The quote, the semicolon and the dashes are characters in a string being compared against a column — the database never reads them as SQL."
```

```quiz
id: the-tokens-that-are-left
question: "`parse` ends by checking that no tokens are left. What would the service do without that check?"
options:
  - text: "Answer a question nobody asked: `level = error nonsense` would quietly become `level = ?`, with the rest ignored"
    correct: true
  - text: "Loop forever on unbalanced input"
    why: "The loops in `or` and `and` stop as soon as they do not see their keyword; the parser would return, just too early."
  - text: "Produce invalid SQL and a 500 from the database"
    why: "The SQL would be perfectly valid. It would answer the wrong question."
  - text: "Overflow the stack, which is what `MAX_DEPTH` is for"
    why: "Depth is a different protection, and it covers brackets rather than leftovers."
explain: "Silently dropping part of a filter is worse than refusing it, because the answer looks right."
```

```quiz
id: max-depth
question: "`MAX_DEPTH` is a constant in the filter module. What is it defending against?"
options:
  - text: "A filter of a thousand open brackets: `primary` calls `or` calls `and` calls `primary`, and the string comes from outside, so without a limit the stack is a denial of service in one parameter"
    correct: true
  - text: "A filter that compares too many fields at once, which would make the SQL too long"
    correct: false
  - text: "A query that joins too many tables"
    correct: false
  - text: "A lexer loop that makes no progress on unusual input"
    correct: false
explain: "Depth is the recursive-descent parser's one structural weakness, and it only matters when somebody else chooses the input. A service is exactly that case."
```

```quiz
id: where-renamed
question: "The query parameter is `where` and the Rust field is `filter`. What makes the two line up?"
options:
  - text: "`#[serde(rename = \"where\")]`: the wire name is what the parameter should be called and `where` is a keyword in Rust, so the field takes another name and the attribute maps it"
    correct: true
  - text: "A raw identifier, `r#where`, which serde reads without the prefix"
    correct: false
  - text: "axum, which lowercases and strips keywords from parameter names"
    correct: false
  - text: "Nothing: the parameter is read by hand out of the query string"
    correct: false
explain: "The same attribute solved the opposite problem in the clients lesson, where the Rust name was the good one and the wire wanted something else. It is the seam between two naming conventions, used in both directions."
```

```task
id: a-contains-operator
title: An operator for part of a message
goal: |
  Every filter so far compares a whole value. Add `~`, which asks whether a field contains some text: `message ~ disk` keeps the events whose message has `disk` somewhere in it.

  - A new token for the character, a new operator in the comparison, and in the SQL a `LIKE ?`.
  - The wildcards belong in the bound value, not in the statement: the value for `message ~ disk` is the text with a percent sign at each end.
  - The other operators keep working, and a field followed by nothing it knows still says so.
hints:
  - "The lexer already handles single-character tokens in one arm; `~` joins `=`, `>` and `<` there."
  - "In `clause`, a match arm with a guard can take the new operator before the general one: `Expr::Cmp { field, op, value } if *op == \"~\" => …`."
  - "Build the pattern in a small function of its own, so the percent signs are in exactly one place."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
  eventd_filter
checks:
  - name: part of a message, alone and with another condition
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      seed_events
      ids 'message ~ disk'
      ids 'message ~ "lost" and level = error'
      ids 'message ~ nothing'
      ids 'message ~ s'
      stop_bin
    expect: |
      1
      3
      none
      3 2 1
    timeout: 300
  - name: the wildcards are in the value, and the old operators still work
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      seed_events
      ids 'level = error and bytes > 700'
      filter /events 'bytes ~'
      stop_bin
    expect: |
      1
      {"detail":"bytes ~\n       ^","error":"a comparison ends with a value"}
      400
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat > src/filter.rs <<'RS'
  //! The filter language, and the SQL a filter turns into.
  //!
  //! The lexer and the parser are the ones the parsing module built: spans on every token, one
  //! function per precedence level, and brackets. What is new is the last part of the file — a
  //! filter becomes a WHERE clause with a question mark for every value, and the values to bind
  //! into it, in the order they appear.

  /// Where a piece of the filter came from, as byte offsets into it.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Span {
      pub start: usize,
      pub end: usize,
  }

  /// One piece of a filter.
  #[derive(Debug, Clone, PartialEq)]
  enum Tok {
      Word(String),
      Text(String),
      Num(i64),
      Eq,
      Gt,
      Lt,
      Like,
      Open,
      Close,
  }

  /// A token, and where it was.
  #[derive(Debug, Clone, PartialEq)]
  struct Token {
      tok: Tok,
      span: Span,
  }

  /// What the filter was not, and the part of it that is wrong.
  #[derive(Debug, Clone, PartialEq)]
  pub struct Mistake {
      pub message: String,
      pub span: Span,
  }

  /// The right-hand side of a comparison: whatever a value is, it is bound, never pasted.
  #[derive(Debug, Clone, PartialEq)]
  pub enum Value {
      Text(String),
      Num(i64),
  }

  /// What a filter says.
  #[derive(Debug, Clone, PartialEq)]
  pub enum Expr {
      Cmp {
          field: String,
          op: &'static str,
          value: Value,
      },
      And(Box<Expr>, Box<Expr>),
      Or(Box<Expr>, Box<Expr>),
  }

  /// The columns a filter may name. A field is part of the statement and not a value bound into
  /// it, so the only safe way to allow one is to have written it down here.
  pub const FIELDS: [&str; 6] = ["id", "at", "level", "service", "message", "bytes"];

  /// How deep the brackets of a filter may go. The parser recurses, and the filter comes from a
  /// stranger.
  const MAX_DEPTH: usize = 32;

  /// The characters a bare word is made of.
  fn word_char(c: char) -> bool {
      c.is_alphanumeric() || c == '_' || c == '.' || c == '-' || c == '/'
  }

  /// Every token in the filter, or the first thing that was not one.
  fn lex(input: &str) -> Result<Vec<Token>, Mistake> {
      let mut out = Vec::new();
      let mut i = 0;
      while i < input.len() {
          let rest = &input[i..];
          let c = rest.chars().next().unwrap();
          if c.is_whitespace() {
              i += c.len_utf8();
          } else if c == '=' || c == '>' || c == '<' || c == '~' || c == '(' || c == ')' {
              let tok = match c {
                  '=' => Tok::Eq,
                  '>' => Tok::Gt,
                  '<' => Tok::Lt,
                  '~' => Tok::Like,
                  '(' => Tok::Open,
                  _ => Tok::Close,
              };
              out.push(Token { tok, span: Span { start: i, end: i + 1 } });
              i += 1;
          } else if c == '"' {
              let Some(len) = rest[1..].find('"') else {
                  return Err(Mistake {
                      message: "this string never ends".to_string(),
                      span: Span { start: i, end: input.len() },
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
                  return Err(Mistake {
                      message: "this number is too big".to_string(),
                      span: Span { start: i, end: i + len },
                  });
              };
              out.push(Token {
                  tok: Tok::Num(n),
                  span: Span { start: i, end: i + len },
              });
              i += len;
          } else if word_char(c) {
              let len: usize = rest
                  .chars()
                  .take_while(|c| word_char(*c))
                  .map(char::len_utf8)
                  .sum();
              out.push(Token {
                  tok: Tok::Word(rest[..len].to_string()),
                  span: Span { start: i, end: i + len },
              });
              i += len;
          } else {
              return Err(Mistake {
                  message: format!("nothing in a filter starts with {c}"),
                  span: Span { start: i, end: i + c.len_utf8() },
              });
          }
      }
      Ok(out)
  }

  /// The tokens of one filter, how far through them the parser is, and how deep it has gone.
  struct Parser<'a> {
      input: &'a str,
      tokens: Vec<Token>,
      pos: usize,
      depth: usize,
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

      /// The span of the token ahead, or the empty one at the end of the filter.
      fn span(&self) -> Span {
          match self.peek() {
              Some(t) => t.span,
              None => Span { start: self.input.len(), end: self.input.len() },
          }
      }

      /// Whether the token ahead is this word.
      fn at_word(&self, want: &str) -> bool {
          matches!(self.peek(), Some(Token { tok: Tok::Word(w), .. }) if w == want)
      }

      /// and-expressions joined by or: the loosest level, so the outermost one.
      fn or(&mut self) -> Result<Expr, Mistake> {
          let mut left = self.and()?;
          while self.at_word("or") {
              self.bump();
              let right = self.and()?;
              left = Expr::Or(Box::new(left), Box::new(right));
          }
          Ok(left)
      }

      /// Comparisons joined by and: tighter than or, so further in.
      fn and(&mut self) -> Result<Expr, Mistake> {
          let mut left = self.primary()?;
          while self.at_word("and") {
              self.bump();
              let right = self.primary()?;
              left = Expr::And(Box::new(left), Box::new(right));
          }
          Ok(left)
      }

      /// A comparison, or a whole filter in brackets — which is where the recursion is.
      fn primary(&mut self) -> Result<Expr, Mistake> {
          match self.peek() {
              Some(Token { tok: Tok::Open, .. }) => {}
              _ => return self.cmp(),
          }
          let open = self.span();
          self.bump();
          self.depth += 1;
          if self.depth > MAX_DEPTH {
              return Err(Mistake {
                  message: format!("a filter may not nest more than {MAX_DEPTH} brackets deep"),
                  span: open,
              });
          }
          let inside = self.or()?;
          self.depth -= 1;
          match self.peek() {
              Some(Token { tok: Tok::Close, .. }) => {
                  self.bump();
                  Ok(inside)
              }
              _ => Err(Mistake {
                  message: "this bracket is never closed".to_string(),
                  span: open,
              }),
          }
      }

      /// field op value, with the field one this service has.
      fn cmp(&mut self) -> Result<Expr, Mistake> {
          let span = self.span();
          let Some(Token { tok: Tok::Word(field), span: named }) = self.bump() else {
              return Err(Mistake {
                  message: "a comparison starts with a field name".to_string(),
                  span,
              });
          };
          if FIELDS.iter().all(|f| *f != field) {
              return Err(Mistake {
                  message: format!("no such field: {field}"),
                  span: named,
              });
          }
          let span = self.span();
          let op = match self.bump() {
              Some(Token { tok: Tok::Eq, .. }) => "=",
              Some(Token { tok: Tok::Gt, .. }) => ">",
              Some(Token { tok: Tok::Lt, .. }) => "<",
              Some(Token { tok: Tok::Like, .. }) => "~",
              _ => {
                  return Err(Mistake {
                      message: format!("{field} needs =, >, < or ~ after it"),
                      span,
                  });
              }
          };
          let span = self.span();
          let value = match self.bump() {
              Some(Token { tok: Tok::Text(s), .. }) => Value::Text(s),
              Some(Token { tok: Tok::Word(w), .. }) => Value::Text(w),
              Some(Token { tok: Tok::Num(n), .. }) => Value::Num(n),
              _ => {
                  return Err(Mistake {
                      message: "a comparison ends with a value".to_string(),
                      span,
                  });
              }
          };
          Ok(Expr::Cmp { field, op, value })
      }
  }

  /// The whole filter, with nothing left over.
  pub fn parse(input: &str) -> Result<Expr, Mistake> {
      let tokens = lex(input)?;
      let mut p = Parser { input, tokens, pos: 0, depth: 0 };
      let e = p.or()?;
      match p.peek() {
          None => Ok(e),
          Some(t) => {
              let text = &input[t.span.start..t.span.end];
              Err(Mistake {
                  message: format!("{text} can only come after and or or"),
                  span: t.span,
              })
          }
      }
  }

  /// The filter with carets under the part that is wrong, the way a compiler draws it.
  pub fn carets(input: &str, m: &Mistake) -> String {
      let before = input[..m.span.start].chars().count();
      let wide = input[m.span.start..m.span.end].chars().count().max(1);
      format!("{input}\n{}{}", " ".repeat(before), "^".repeat(wide))
  }

  /// The WHERE clause a filter becomes, and the values to bind into it, left to right.
  pub fn to_sql(e: &Expr) -> (String, Vec<Value>) {
      let mut values = Vec::new();
      let sql = clause(e, &mut values);
      (sql, values)
  }

  /// A value as the pattern LIKE wants: the wildcards go in the value, never in the statement.
  fn like(value: &Value) -> Value {
      match value {
          Value::Text(s) => Value::Text(format!("%{s}%")),
          Value::Num(n) => Value::Text(format!("%{n}%")),
      }
  }

  /// One node of the clause, pushing its values as it goes.
  fn clause(e: &Expr, values: &mut Vec<Value>) -> String {
      match e {
          Expr::Cmp { field, op, value } if *op == "~" => {
              values.push(like(value));
              format!("{field} LIKE ?")
          }
          Expr::Cmp { field, op, value } => {
              values.push(value.clone());
              format!("{field} {op} ?")
          }
          Expr::And(a, b) => format!("({} AND {})", clause(a, values), clause(b, values)),
          Expr::Or(a, b) => format!("({} OR {})", clause(a, values), clause(b, values)),
      }
  }
  RS
```

```task
id: how-many-would-that-be
title: How many would that be
goal: |
  A client that wants a number should not have to fetch the events to count them. Add `GET /events/count`, which takes the same `where` parameter and answers how many events the filter keeps — as JSON, in the shape `{"count":2}`.

  - The counting is the database's: one `SELECT count(*)` over the same clause and the same bound values, not a `search` followed by `len`.
  - With no `where` at all it counts everything.
  - A filter that is wrong is refused exactly as it is on the list endpoint, with the same body and the same 400.
hints:
  - "`store::count(pool, clause, values)` beside `search`, with `sqlx::query_scalar::<_, i64>` and the same bind loop."
  - "The handler is `list` with the ending changed; the filter parsing above it is the same four lines."
  - "A filter that matches everything is a short way to handle the absent parameter: `q.filter.as_deref().unwrap_or(\"id > 0\")`."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
  eventd_filter
checks:
  - name: with a filter, and without one
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      seed_events
      filter /events/count 'level = error'
      filter /events/count 'bytes > 100 and service = api'
      req GET /events/count
      stop_bin
    expect: |
      {"count":2}
      200
      {"count":2}
      200
      {"count":3}
      200
    timeout: 300
  - name: a filter that is wrong is refused the same way
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      seed_events
      filter /events/count 'levle = error'
      filter /events 'levle = error'
      stop_bin
    expect: |
      {"detail":"levle = error\n^^^^^","error":"no such field: levle"}
      400
      {"detail":"levle = error\n^^^^^","error":"no such field: levle"}
      400
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat > src/store.rs <<'RS'
  //! Everything that touches the database: the rows, the statements, and the pool they run on.
  use serde::{Deserialize, Serialize};
  use sqlx::sqlite::SqlitePoolOptions;
  use sqlx::{AssertSqlSafe, FromRow, SqlitePool};

  use crate::filter::Value;

  /// One row of `event`, the shape it leaves the service in.
  #[derive(Debug, Clone, FromRow, Serialize)]
  pub struct Event {
      pub id: i64,
      pub at: String,
      pub level: String,
      pub service: String,
      pub message: String,
      pub bytes: i64,
  }

  /// An event as it arrives. The time is the database's unless the sender has one of its own.
  #[derive(Debug, Deserialize)]
  pub struct NewEvent {
      pub level: String,
      pub service: String,
      pub message: String,
      #[serde(default)]
      pub bytes: i64,
      pub at: Option<String>,
  }

  /// The columns every query reads, in the order the struct wants them. A query built out of this
  /// is no longer a literal, which is the whole reason `AssertSqlSafe` appears below.
  const COLUMNS: &str = "id, at, level, service, message, bytes";

  /// Opens the database, making the file if it is not there, and brings the schema up to date.
  pub async fn open(url: &str) -> Result<SqlitePool, sqlx::Error> {
      let pool = SqlitePoolOptions::new()
          .max_connections(4)
          .connect(url)
          .await?;
      sqlx::migrate!().run(&pool).await?;
      Ok(pool)
  }

  /// Keeps one event, and gives back the id the insert produced.
  pub async fn insert(pool: &SqlitePool, new: &NewEvent) -> Result<i64, sqlx::Error> {
      let done = sqlx::query(
          "INSERT INTO event (at, level, service, message, bytes)
           VALUES (coalesce(?, datetime('now')), ?, ?, ?, ?)",
      )
      .bind(&new.at)
      .bind(&new.level)
      .bind(&new.service)
      .bind(&new.message)
      .bind(new.bytes)
      .execute(pool)
      .await?;
      Ok(done.last_insert_rowid())
  }

  /// The newest events first, at most `limit` of them.
  pub async fn list(pool: &SqlitePool, limit: i64) -> Result<Vec<Event>, sqlx::Error> {
      sqlx::query_as::<_, Event>(
          "SELECT id, at, level, service, message, bytes FROM event ORDER BY id DESC LIMIT ?",
      )
      .bind(limit)
      .fetch_all(pool)
      .await
  }

  /// One event by id, or nothing at all.
  pub async fn one(pool: &SqlitePool, id: i64) -> Result<Option<Event>, sqlx::Error> {
      sqlx::query_as::<_, Event>(
          "SELECT id, at, level, service, message, bytes FROM event WHERE id = ?",
      )
      .bind(id)
      .fetch_optional(pool)
      .await
  }

  /// The newest events a filter keeps, at most `limit` of them. The clause is the service's own
  /// text, with a question mark everywhere a value goes; the values are bound, one at a time.
  pub async fn search(
      pool: &SqlitePool,
      clause: &str,
      values: &[Value],
      limit: i64,
  ) -> Result<Vec<Event>, sqlx::Error> {
      let sql = format!("SELECT {COLUMNS} FROM event WHERE {clause} ORDER BY id DESC LIMIT ?");
      let mut q = sqlx::query_as::<_, Event>(AssertSqlSafe(sql));
      for v in values {
          q = match v {
              Value::Text(s) => q.bind(s.clone()),
              Value::Num(n) => q.bind(*n),
          };
      }
      q.bind(limit).fetch_all(pool).await
  }

  /// How many events a filter keeps, the same clause over the same values.
  pub async fn count(pool: &SqlitePool, clause: &str, values: &[Value]) -> Result<i64, sqlx::Error> {
      let mut q = sqlx::query_scalar::<_, i64>(AssertSqlSafe(format!(
          "SELECT count(*) FROM event WHERE {clause}"
      )));
      for v in values {
          q = match v {
              Value::Text(s) => q.bind(s.clone()),
              Value::Num(n) => q.bind(*n),
          };
      }
      q.fetch_one(pool).await
  }
  RS
  cat > src/http.rs <<'RS'
  //! The handlers, the state they share, and the router that reaches them.
  use axum::extract::{Path, Query, State};
  use axum::http::StatusCode;
  use axum::{Json, Router, routing::get};
  use serde::Deserialize;
  use serde_json::{Value, json};
  use sqlx::SqlitePool;

  use crate::error::Error;
  use crate::filter;
  use crate::store::{self, Event, NewEvent};

  /// Everything every handler is given. One field today, more later, and cloned per request.
  #[derive(Clone)]
  pub struct App {
      pub pool: SqlitePool,
  }

  /// Every route the service answers.
  pub fn router(pool: SqlitePool) -> Router {
      Router::new()
          .route("/health", get(health))
          .route("/events", get(list).post(create))
          .route("/events/count", get(count))
          .route("/events/{id}", get(one_event))
          .fallback(no_route)
          .with_state(App { pool })
  }

  /// What a list asks for: how many, and the filter they go through, if there is one. `where` is
  /// a keyword in Rust, so the field is named for what it holds and renamed for the wire.
  #[derive(Debug, Deserialize)]
  pub struct ListQuery {
      #[serde(default = "twenty")]
      pub limit: i64,
      #[serde(rename = "where")]
      pub filter: Option<String>,
  }

  fn twenty() -> i64 {
      20
  }

  /// Whether the service is up at all.
  async fn health() -> Json<Value> {
      Json(json!({ "status": "ok" }))
  }

  /// Keeps one event, and answers with the id it was given.
  async fn create(
      State(app): State<App>,
      Json(new): Json<NewEvent>,
  ) -> Result<(StatusCode, Json<Value>), Error> {
      let id = store::insert(&app.pool, &new).await?;
      Ok((StatusCode::CREATED, Json(json!({ "id": id }))))
  }

  /// The newest events first, narrowed by the filter when the request carries one.
  async fn list(
      State(app): State<App>,
      Query(q): Query<ListQuery>,
  ) -> Result<Json<Vec<Event>>, Error> {
      let Some(source) = q.filter.as_deref() else {
          return Ok(Json(store::list(&app.pool, q.limit).await?));
      };
      let expr = filter::parse(source).map_err(|m| Error::BadFilter {
          message: m.message.clone(),
          detail: filter::carets(source, &m),
      })?;
      let (clause, values) = filter::to_sql(&expr);
      Ok(Json(store::search(&app.pool, &clause, &values, q.limit).await?))
  }

  /// How many events the filter keeps, without sending any of them.
  async fn count(State(app): State<App>, Query(q): Query<ListQuery>) -> Result<Json<Value>, Error> {
      let source = q.filter.as_deref().unwrap_or("id > 0");
      let expr = filter::parse(source).map_err(|m| Error::BadFilter {
          message: m.message.clone(),
          detail: filter::carets(source, &m),
      })?;
      let (clause, values) = filter::to_sql(&expr);
      let n = store::count(&app.pool, &clause, &values).await?;
      Ok(Json(json!({ "count": n })))
  }

  /// One event by id, or a 404 that says so.
  async fn one_event(State(app): State<App>, Path(id): Path<i64>) -> Result<Json<Event>, Error> {
      store::one(&app.pool, id).await?.map(Json).ok_or(Error::NotFound)
  }

  /// Every path the router has no route for.
  async fn no_route() -> (StatusCode, Json<Value>) {
      (StatusCode::NOT_FOUND, Json(json!({ "error": "no such route" })))
  }
  RS
```
