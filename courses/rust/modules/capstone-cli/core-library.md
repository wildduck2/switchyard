---
id: core-library
title: "The core library"
summary: "The spec's work happens in the library: a line becomes a `Record` or an error that says what's wrong with it, a `Filter` says whether to keep a record, and `render` turns a record into the line to print. This lesson writes all three test-first, with serde_json for the parsing, and ends by running the spec's four examples through the library alone, before there's any command-line layer at all."
minutes: 55
objectives:
  - "Turn each promise in a spec into a test, and watch it fail before writing the code"
  - "Parse untyped JSON with `serde_json::Value`, and reject what isn't a record with an error that says why"
  - "Write an error enum with `Display` and `Error`, with `source` for the errors it wraps"
  - "Keep a record's other fields as sorted text, so filtering and printing agree"
  - "Check the library against the spec's examples with an example program, before the CLI exists"
sources:
  - title: "Crate serde_json: Value"
    url: https://docs.rs/serde_json/latest/serde_json/enum.Value.html
  - title: "Crate serde_json: Parsing untyped JSON"
    url: https://docs.rs/serde_json/latest/serde_json/#operating-on-untyped-json-values
  - title: "std::error::Error"
    url: https://doc.rust-lang.org/std/error/trait.Error.html
  - title: "std::collections::BTreeMap"
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html
  - title: "Rust API Guidelines: Interoperability"
    url: https://rust-lang.github.io/api-guidelines/interoperability.html
  - title: "The Cargo Book: Examples"
    url: https://doc.rust-lang.org/cargo/reference/cargo-targets.html#examples
---
## The spec, as tests

Lesson 1 ended with the project's skeleton, the four modules, and `Level`. The spec's work is the three things the library does: read a line as a record, decide whether to keep a record, and turn a record into a line to print. This lesson writes them in that order, and each one the same way: the spec's promises as tests first, the failing run, then the code.

The tests are where the spec stops being prose. A record has ts, level and msg is a sentence; `assert_eq!(record.msg, "slow request")` is a thing that can fail.

## serde_json

The library needs to read JSON:

```console runnable
$ cargo add serde_json
    Updating crates.io index
      Adding serde_json v1.0.154 to dependencies
             Features:
             + std
             - alloc
             - arbitrary_precision
             - float_roundtrip
             - indexmap
             - preserve_order
             - raw_value
             - unbounded_depth
    Updating crates.io index
     Locking 11 packages to highest Rust 1.99.0 compatible versions
      Adding itoa v1.0.18
      Adding memchr v2.8.3
      Adding proc-macro2 v1.0.107
      Adding quote v1.0.47
      Adding serde v1.0.229
      Adding serde_core v1.0.229
      Adding serde_derive v1.0.229
      Adding serde_json v1.0.154
      Adding syn v3.0.9
      Adding unicode-ident v1.0.27
      Adding zmij v1.0.23
$ sed -n '/dependencies/,$p' Cargo.toml
[dependencies]
serde_json = "1.0.154"
```

- `serde_json` reads and writes JSON, as [[cli-and-io]] used it. It brings `serde` with it, and `itoa`, `memchr` and `ryu`, which write numbers and search bytes quickly.
- The spec says a record can have any other fields, of any JSON type, so there's no struct to derive `Deserialize` for. `serde_json::Value`, the enum that holds any JSON value, is what this needs.

## The record

`Record` holds what the spec names: `ts`, `level` and `msg`, the other fields, and the line itself, which the `json` format prints back. `ParseError` says why a line isn't a record. Both, with the tests, and the two functions still `todo!`:

```console runnable
$ cat src/record.rs
//! One log record: its time, level, message and other fields.

use std::{collections::BTreeMap, error::Error, fmt, str::FromStr};

/// How serious a record is, from `Trace`, the least, to `Error`, the most
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Level {
    Trace,
    Debug,
    Info,
    Warn,
    Error,
}

/// The error for a level that isn't one of the five
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnknownLevel(pub String);

impl fmt::Display for UnknownLevel {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "unknown level {:?}: expected trace, debug, info, warn or error",
            self.0
        )
    }
}

impl Error for UnknownLevel {}

impl FromStr for Level {
    type Err = UnknownLevel;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s {
            "trace" => Ok(Level::Trace),
            "debug" => Ok(Level::Debug),
            "info" => Ok(Level::Info),
            "warn" => Ok(Level::Warn),
            "error" => Ok(Level::Error),
            other => Err(UnknownLevel(other.to_string())),
        }
    }
}

impl fmt::Display for Level {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.pad(match self {
            Level::Trace => "TRACE",
            Level::Debug => "DEBUG",
            Level::Info => "INFO",
            Level::Warn => "WARN",
            Level::Error => "ERROR",
        })
    }
}

/// One record from a log: the three fields every record has, the rest as text, and the line it was read from
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Record {
    pub ts: String,
    pub level: Level,
    pub msg: String,
    pub fields: BTreeMap<String, String>,
    pub line: String,
}

/// Why a line isn't a record
#[derive(Debug)]
pub enum ParseError {
    /// The line isn't JSON at all
    NotJson(serde_json::Error),
    /// The line is JSON, but not an object
    NotObject,
    /// One of `ts`, `level` and `msg` isn't there
    Missing(&'static str),
    /// One of them is there, but isn't a string
    NotAString(&'static str),
    /// `level` is a string, but not one of the five
    BadLevel(UnknownLevel),
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ParseError::NotJson(e) => write!(f, "{e}"),
            ParseError::NotObject => write!(f, "not a JSON object"),
            ParseError::Missing(field) => write!(f, "no {field} field"),
            ParseError::NotAString(field) => write!(f, "{field} is not a string"),
            ParseError::BadLevel(e) => write!(f, "{e}"),
        }
    }
}

impl Error for ParseError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            ParseError::NotJson(e) => Some(e),
            ParseError::BadLevel(e) => Some(e),
            _ => None,
        }
    }
}

impl Record {
    /// The record that `line` holds
    pub fn parse(line: &str) -> Result<Record, ParseError> {
        todo!("parse one line")
    }
}

/// `value` as `--where` compares it and `text` prints it: a string without its quotes, anything else as JSON
fn as_text(value: &serde_json::Value) -> String {
    todo!("write {value} as text")
}

#[cfg(test)]
mod tests {
    use super::{Level, UnknownLevel};

    #[test]
    fn parses_each_level() {
        assert_eq!("trace".parse(), Ok(Level::Trace));
        assert_eq!("warn".parse(), Ok(Level::Warn));
        assert_eq!("error".parse(), Ok(Level::Error));
    }

    #[test]
    fn rejects_other_words() {
        assert_eq!(
            "WARN".parse::<Level>(),
            Err(UnknownLevel("WARN".to_string()))
        );
        assert_eq!(
            "fatal".parse::<Level>(),
            Err(UnknownLevel("fatal".to_string()))
        );
    }

    #[test]
    fn orders_by_severity() {
        assert!(Level::Trace < Level::Debug);
        assert!(Level::Warn > Level::Info);
        assert_eq!(Level::Error.max(Level::Debug), Level::Error);
    }

    #[test]
    fn displays_in_capitals_and_pads() {
        assert_eq!(Level::Info.to_string(), "INFO");
        assert_eq!(format!("{:5}|", Level::Warn), "WARN |");
    }
}

#[cfg(test)]
mod parse_tests {
    use super::{Level, ParseError, Record};

    const LINE: &str = r#"{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}"#;

    #[test]
    fn parses_a_record() {
        let record = Record::parse(LINE).unwrap();
        assert_eq!(record.ts, "2026-10-16T08:01:12Z");
        assert_eq!(record.level, Level::Warn);
        assert_eq!(record.msg, "slow request");
        assert_eq!(record.line, LINE);
    }

    #[test]
    fn keeps_the_other_fields_as_text_in_order() {
        let record = Record::parse(LINE).unwrap();
        let pairs: Vec<_> = record
            .fields
            .iter()
            .map(|(k, v)| format!("{k}={v}"))
            .collect();
        assert_eq!(pairs, ["ms=1840", "path=/api/items"]);
    }

    #[test]
    fn writes_every_json_type_as_text() {
        let line = r#"{"ts":"2026-10-16T08:00:00Z","level":"info","msg":"m","n":1.5,"ok":true,"gone":null}"#;
        let pairs: Vec<_> = Record::parse(line)
            .unwrap()
            .fields
            .iter()
            .map(|(k, v)| format!("{k}={v}"))
            .collect();
        assert_eq!(pairs, ["gone=null", "n=1.5", "ok=true"]);
    }

    #[test]
    fn rejects_what_is_not_a_record() {
        assert!(matches!(
            Record::parse("not json"),
            Err(ParseError::NotJson(_))
        ));
        assert!(matches!(
            Record::parse("[1, 2]"),
            Err(ParseError::NotObject)
        ));
        let no_msg = r#"{"ts":"2026-10-16T08:00:00Z","level":"info"}"#;
        assert!(matches!(
            Record::parse(no_msg),
            Err(ParseError::Missing("msg"))
        ));
        let bad_level = r#"{"ts":"2026-10-16T08:00:00Z","level":"FATAL","msg":"m"}"#;
        assert!(matches!(
            Record::parse(bad_level),
            Err(ParseError::BadLevel(_))
        ));
        let ts_number = r#"{"ts":1,"level":"info","msg":"m"}"#;
        assert!(matches!(
            Record::parse(ts_number),
            Err(ParseError::NotAString("ts"))
        ));
    }

    #[test]
    fn says_what_is_wrong() {
        let messages: Vec<String> = ["not json", "[1, 2]", r#"{"ts":"t","level":"info"}"#]
            .iter()
            .map(|line| Record::parse(line).unwrap_err().to_string())
            .collect();
        assert_eq!(
            messages,
            [
                "expected ident at line 1 column 2",
                "not a JSON object",
                "no msg field",
            ]
        );
    }
}
$ cargo test -q --lib 2>&1 | grep -E 'not yet|^test result|^running' | sort -u
not yet implemented: parse one line
running 9 tests
test result: FAILED. 4 passed; 5 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ sed -n '/pub fn parse/,/^    }$/p' src/record.rs
    pub fn parse(line: &str) -> Result<Record, ParseError> {
        let value: serde_json::Value = serde_json::from_str(line).map_err(ParseError::NotJson)?;
        let serde_json::Value::Object(object) = value else {
            return Err(ParseError::NotObject);
        };
        let string = |name: &'static str| match object.get(name) {
            None => Err(ParseError::Missing(name)),
            Some(serde_json::Value::String(s)) => Ok(s.clone()),
            Some(_) => Err(ParseError::NotAString(name)),
        };
        let (ts, level, msg) = (string("ts")?, string("level")?, string("msg")?);
        let level = level.parse().map_err(ParseError::BadLevel)?;
        let fields = object
            .iter()
            .filter(|(name, _)| !matches!(name.as_str(), "ts" | "level" | "msg"))
            .map(|(name, value)| (name.clone(), as_text(value)))
            .collect();
        Ok(Record {
            ts,
            level,
            msg,
            fields,
            line: line.to_string(),
        })
    }
$ sed -n '/^fn as_text/,/^}$/p' src/record.rs
fn as_text(value: &serde_json::Value) -> String {
    match value {
        serde_json::Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}
$ cargo test -q --lib 2>&1 | grep -E '^(running|test result)'
running 9 tests
test result: ok. 9 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `fields` is a `BTreeMap<String, String>`, a map that keeps its keys in order. The spec says the `text` format prints the other fields sorted by name, and a `BTreeMap` is sorted whenever it's read, so nothing has to sort later. The values are text, already written the way `--where` compares them and `text` prints them, so the filter and the format can't disagree about what a field's value is.
- `line` is the line as it was read, which is what the spec's `json` format prints: the record's own text, not JSON written back out, which could differ in its spacing or the order of its keys.
- `ParseError` is an enum with a variant for each way a line can fail, and each carries what's needed for the message: the serde_json error, the name of the field that's missing or isn't a string, or the `UnknownLevel` from lesson 1. `Missing(&'static str)` holds a name that's in the program's text, so it needs no `String`.
- `Display` writes the message, and `Error` makes it an error like any other. `source` returns the error inside, for the two variants that wrap one, which is how a caller can walk down a chain of errors. The API Guidelines ask for both: "Error types are meaningful and well-behaved".
- `as_text` is the one place that decides how a JSON value becomes text, so the filter and the format share it.
- The tests are the spec's: the three fields and the line; the other fields as sorted text; every JSON type written as text; each way a line can fail; and the messages. `matches!` checks a variant without comparing what it carries, which is what `NotJson` needs, since a serde_json error isn't `PartialEq`.
- The failing run is 9 tests, 5 failed: the four `Level` tests from lesson 1 still pass, and every test that calls `Record::parse` panics in the `todo!`.

Then the two functions:

- `serde_json::from_str` into a `Value`, and `map_err(ParseError::NotJson)` makes its error ours. A variant that holds one value is also a function that makes it, so the name alone can be passed to `map_err`.
- `let Value::Object(object) = value else { … }`: a `let … else` takes the object out, or leaves through the `else`, which the spec's "not an object" case needs.
- `string` is a closure that gets one of the three fields and says which of the three things went wrong: it isn't there, it isn't a string, or here it is. Each call ends in `?`, so the first failure is the error.
- The other fields are everything but those three, each with `as_text`, collected into the `BTreeMap`.
- `as_text` is the spec's rule: a string without its quotes, and anything else as JSON writes it, which `Value`'s own `to_string` does, so a number keeps the form it was written in, `1.5` and `1840`.
- All 9 pass.

The one test worth reading twice is `says_what_is_wrong`: the first message is serde_json's own, `expected ident at line 1 column 2`. `not json` starts with `n`, so serde_json began to read `null` and found `o`. That message is the library's, not ours, and the test pins it: if a later version words it differently, the test says so, and lesson 4 is where it reaches the user.

## The filter

```console runnable
$ cat src/filter.rs
//! Which records to keep: a level, `FIELD=VALUE` conditions and a time range.

use crate::record::{Level, Record};

/// The conditions a record has to meet, each left out by default
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Filter {
    /// The least serious level to keep
    pub level: Option<Level>,
    /// Each field that has to have a given value, as text
    pub wheres: Vec<(String, String)>,
    /// The earliest `ts` to keep, itself included
    pub since: Option<String>,
    /// The `ts` to stop before
    pub until: Option<String>,
}

impl Filter {
    /// Whether `record` meets every condition
    pub fn matches(&self, record: &Record) -> bool {
        todo!("check {record:?}")
    }
}

#[cfg(test)]
mod tests {
    use super::Filter;
    use crate::record::{Level, Record};

    fn record(ts: &str, level: &str, fields: &str) -> Record {
        let line = format!(r#"{{"ts":"{ts}","level":"{level}","msg":"m"{fields}}}"#);
        Record::parse(&line).unwrap()
    }

    #[test]
    fn an_empty_filter_keeps_everything() {
        assert!(Filter::default().matches(&record("2026-10-16T08:00:00Z", "trace", "")));
    }

    #[test]
    fn level_keeps_that_level_and_above() {
        let filter = Filter {
            level: Some(Level::Warn),
            ..Filter::default()
        };
        let kept: Vec<bool> = ["trace", "info", "warn", "error"]
            .iter()
            .map(|level| filter.matches(&record("2026-10-16T08:00:00Z", level, "")))
            .collect();
        assert_eq!(kept, [false, false, true, true]);
    }

    #[test]
    fn every_where_has_to_hold() {
        let filter = Filter {
            wheres: vec![
                ("path".into(), "/api/items".into()),
                ("status".into(), "200".into()),
            ],
            ..Filter::default()
        };
        assert!(filter.matches(&record(
            "2026-10-16T08:00:00Z",
            "info",
            r#","path":"/api/items","status":200"#
        )));
        assert!(!filter.matches(&record(
            "2026-10-16T08:00:00Z",
            "info",
            r#","path":"/api/items","status":500"#
        )));
        assert!(!filter.matches(&record(
            "2026-10-16T08:00:00Z",
            "info",
            r#","path":"/api/items""#
        )));
    }

    #[test]
    fn since_includes_and_until_excludes() {
        let filter = Filter {
            since: Some("2026-10-16T08:01:00Z".into()),
            until: Some("2026-10-16T08:03:00Z".into()),
            ..Filter::default()
        };
        let kept: Vec<bool> = ["08:00:59", "08:01:00", "08:02:59", "08:03:00"]
            .iter()
            .map(|time| filter.matches(&record(&format!("2026-10-16T{time}Z"), "info", "")))
            .collect();
        assert_eq!(kept, [false, true, true, false]);
    }
}
$ cargo test -q --lib 2>&1 | grep -E 'not yet|^(running|test result)' | sort -u
not yet implemented: check Record { ts: "2026-10-16T08:00:00Z", level: Info, msg: "m", fields: {"path": "/api/items", "status": "200"}, line: "{\"ts\":\"2026-10-16T08:00:00Z\",\"level\":\"info\",\"msg\":\"m\",\"path\":\"/api/items\",\"status\":200}" }
not yet implemented: check Record { ts: "2026-10-16T08:00:00Z", level: Trace, msg: "m", fields: {}, line: "{\"ts\":\"2026-10-16T08:00:00Z\",\"level\":\"trace\",\"msg\":\"m\"}" }
not yet implemented: check Record { ts: "2026-10-16T08:00:59Z", level: Info, msg: "m", fields: {}, line: "{\"ts\":\"2026-10-16T08:00:59Z\",\"level\":\"info\",\"msg\":\"m\"}" }
running 13 tests
test result: FAILED. 9 passed; 4 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ sed -n '/pub fn matches/,/^    }$/p' src/filter.rs
    pub fn matches(&self, record: &Record) -> bool {
        self.level.is_none_or(|least| record.level >= least)
            && self.since.as_ref().is_none_or(|since| record.ts >= *since)
            && self.until.as_ref().is_none_or(|until| record.ts < *until)
            && self
                .wheres
                .iter()
                .all(|(field, value)| record.fields.get(field) == Some(value))
    }
$ cargo test -q --lib 2>&1 | grep -E '^(running|test result)'
running 13 tests
test result: ok. 13 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `Filter` has a field for each option, each an `Option` or an empty `Vec`, so `Filter::default()` is "keep everything", which the first test checks. `#[derive(Default)]` gives that.
- The tests are the spec's four rules: nothing set keeps everything; `level` keeps that level and the ones above it; every `--where` has to hold, and a missing field doesn't match; and `since` includes its own time while `until` stops before it. Each one checks a list of cases at once, so a failure says which case broke.
- `record` builds a record from pieces, through `Record::parse`: the tests use the real parser, so the fields are the same text the real thing will compare.
- 13 tests now, 4 failed.
- `matches` is one expression of four conditions. `is_none_or` on an `Option` is true when it's `None`, so an option that wasn't given keeps the record. `>=` on `Level` is the order the derive gave it, and `>=` and `<` on the timestamps are string comparisons, which the spec says are enough for UTC times written this way.
- `all` on the `wheres` is "every one holds": `fields.get(field)` is `Some(value)` only if the field is there and its text is equal, which is also the spec's rule that a missing field never matches.

## The format

```console runnable
$ cat src/format.rs
//! How to print the records that are kept: as text, as JSON, or as a count.

use crate::record::Record;

/// The three forms `-f` takes
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub enum Format {
    /// `TS LEVEL MSG` and the other fields, sorted by name
    #[default]
    Text,
    /// The record's line as it was read
    Json,
    /// Nothing for each record: only how many there were
    Count,
}

/// The line to print for `record`, or `None` for a format that prints nothing per record
pub fn render(record: &Record, format: Format) -> Option<String> {
    todo!("render {record:?} as {format:?}")
}

#[cfg(test)]
mod tests {
    use super::{Format, render};
    use crate::record::Record;

    const LINE: &str = r#"{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}"#;

    #[test]
    fn text_has_the_level_padded_and_the_fields_sorted() {
        let record = Record::parse(LINE).unwrap();
        assert_eq!(
            render(&record, Format::Text).unwrap(),
            "2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items"
        );
    }

    #[test]
    fn text_without_other_fields_ends_at_the_message() {
        let record =
            Record::parse(r#"{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}"#).unwrap();
        assert_eq!(
            render(&record, Format::Text).unwrap(),
            "2026-10-16T08:03:00Z TRACE tick"
        );
    }

    #[test]
    fn json_is_the_line_as_it_was_read() {
        let record = Record::parse(LINE).unwrap();
        assert_eq!(render(&record, Format::Json).unwrap(), LINE);
    }

    #[test]
    fn count_prints_nothing_for_a_record() {
        let record = Record::parse(LINE).unwrap();
        assert_eq!(render(&record, Format::Count), None);
    }
}
$ cargo test -q --lib 2>&1 | grep -E 'not yet|^(running|test result)' | sort -u
not yet implemented: render Record { ts: "2026-10-16T08:01:12Z", level: Warn, msg: "slow request", fields: {"ms": "1840", "path": "/api/items"}, line: "{\"ts\":\"2026-10-16T08:01:12Z\",\"level\":\"warn\",\"msg\":\"slow request\",\"path\":\"/api/items\",\"ms\":1840}" } as Count
not yet implemented: render Record { ts: "2026-10-16T08:01:12Z", level: Warn, msg: "slow request", fields: {"ms": "1840", "path": "/api/items"}, line: "{\"ts\":\"2026-10-16T08:01:12Z\",\"level\":\"warn\",\"msg\":\"slow request\",\"path\":\"/api/items\",\"ms\":1840}" } as Json
not yet implemented: render Record { ts: "2026-10-16T08:01:12Z", level: Warn, msg: "slow request", fields: {"ms": "1840", "path": "/api/items"}, line: "{\"ts\":\"2026-10-16T08:01:12Z\",\"level\":\"warn\",\"msg\":\"slow request\",\"path\":\"/api/items\",\"ms\":1840}" } as Text
not yet implemented: render Record { ts: "2026-10-16T08:03:00Z", level: Trace, msg: "tick", fields: {}, line: "{\"ts\":\"2026-10-16T08:03:00Z\",\"level\":\"trace\",\"msg\":\"tick\"}" } as Text
running 17 tests
test result: FAILED. 13 passed; 4 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ sed -n '/^pub fn render/,/^}$/p' src/format.rs
pub fn render(record: &Record, format: Format) -> Option<String> {
    match format {
        Format::Text => {
            let mut line = format!("{} {:5} {}", record.ts, record.level, record.msg);
            for (field, value) in &record.fields {
                line.push_str(&format!(" {field}={value}"));
            }
            Some(line)
        }
        Format::Json => Some(record.line.clone()),
        Format::Count => None,
    }
}
$ cargo test -q --lib 2>&1 | grep -E '^(running|test result)'
running 17 tests
test result: ok. 17 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `Format` is the three forms `-f` takes, with `#[default]` on `Text`, the spec's default. `Copy` makes it easy to pass.
- `render` returns an `Option<String>`: a line to print, or `None` for `count`, which prints nothing per record. That keeps the counting where it belongs, in the caller that knows how many there were.
- The tests are the spec's output rules: the padded level and the sorted fields; a record with no other fields, which ends at the message with no trailing space; `json` giving the line back exactly; and `count` giving `None`.
- 17 tests, 4 failed, then all 17 pass.
- `{:5}` on the level is the padding that `Level`'s `Display` handles with `f.pad`, from lesson 1, which is why that test was there before anything printed a record.

## The spec's examples, without a CLI

There's no command-line layer yet, and no `logq` to run. An example program can still run the spec's examples, by building each `Filter` by hand:

```console runnable
$ cat examples/spec.rs
//! Runs the spec's examples over its sample log, with the library alone.

use logq::{
    filter::Filter,
    format::{Format, render},
    record::{Level, Record},
};
use std::fs;

fn main() {
    let text = fs::read_to_string("/home/learner/lab/logq-spec/app.jsonl").unwrap();
    let records: Vec<Record> = text
        .lines()
        .map(|line| Record::parse(line).unwrap())
        .collect();
    let examples = [
        ("logq app.jsonl", Filter::default(), Format::Text),
        (
            "logq -l warn app.jsonl",
            Filter {
                level: Some(Level::Warn),
                ..Filter::default()
            },
            Format::Text,
        ),
        (
            "logq -w path=/api/items -f json app.jsonl",
            Filter {
                wheres: vec![("path".into(), "/api/items".into())],
                ..Filter::default()
            },
            Format::Json,
        ),
        (
            "logq --since 2026-10-16T08:01:00Z --until 2026-10-16T08:02:31Z -f count app.jsonl",
            Filter {
                since: Some("2026-10-16T08:01:00Z".into()),
                until: Some("2026-10-16T08:02:31Z".into()),
                ..Filter::default()
            },
            Format::Count,
        ),
    ];
    for (command, filter, format) in examples {
        println!("$ {command}");
        let kept = records.iter().filter(|record| filter.matches(record));
        let mut count = 0;
        for record in kept {
            count += 1;
            if let Some(line) = render(record, format) {
                println!("{line}");
            }
        }
        if format == Format::Count {
            println!("{count}");
        }
    }
}
$ cargo run -q --example spec
$ logq app.jsonl
2026-10-16T08:00:01Z INFO  server started port=8080
2026-10-16T08:00:05Z DEBUG cache warmed entries=512
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
2026-10-16T08:02:31Z INFO  request done path=/api/items status=200
2026-10-16T08:03:00Z TRACE tick
$ logq -l warn app.jsonl
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
$ logq -w path=/api/items -f json app.jsonl
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
{"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
$ logq --since 2026-10-16T08:01:00Z --until 2026-10-16T08:02:31Z -f count app.jsonl
2
```

- `examples/spec.rs` is a Cargo example: a program in `examples/` that's built with `cargo run --example spec` and links against the library, like any other user of it. It isn't part of what's published or installed.
- It reads the spec's sample log, parses every line, and for each example prints the command the spec shows, then what the library gives: the records the filter keeps, each rendered, and the count for `count`.
- The output is the spec's four examples, line for line. The filtering, the formatting, the sorted fields, the padded levels and the count are all done, and tested, before a single argument has been parsed.
- `cargo clippy --all-targets -- -D warnings` is clean, the examples and tests included.

What's left for the CLI is the part the spec describes as options and errors: turning `-l warn` into `Filter { level: Some(Level::Warn), … }`, reading files and standard input a line at a time, and the messages and exit codes. That's lessons 3 and 4.

## Check yourself

```quiz
id: why-value
question: "Why does `Record::parse` use `serde_json::Value` instead of a struct that derives `Deserialize`?"
options:
  - text: "A record can have any other fields, of any JSON type, which a struct's fields can't name ahead of time"
    correct: true
  - text: "`Deserialize` can't be derived for a struct with a `BTreeMap`"
    why: "It can. The problem is the three known fields plus anything else, which `Value` holds without naming it."
  - text: "`Value` is faster than a derived `Deserialize`"
    why: "A derived one is usually faster, since it builds the struct directly. The reason here is that the shape isn't known."
explain: "`#[serde(flatten)]` into a map is another way; this one keeps the three fields and the rest in one pass over the object."
```

```quiz
id: btreemap
question: "Why are the other fields kept in a `BTreeMap<String, String>` rather than a `HashMap`?"
options:
  - text: "A `BTreeMap` is sorted by key whenever it's read, which is the order the `text` format has to print the fields in"
    correct: true
  - text: "A `HashMap` can't hold `String` values"
    why: "It can. The difference is the order: a `HashMap`'s iteration order isn't the keys' order, and differs between runs."
  - text: "`--where` needs a `BTreeMap` to look a field up"
    why: "Both look a key up; a `HashMap` is usually quicker at it. The sorted output is what decides it."
explain: "The values are the fields' text, so `--where` and `text` can't disagree about what a value is."
```

```quiz
id: line-kept
question: "Why does `Record` keep `line`, the line it was read from, when it already has the parsed fields?"
options:
  - text: "The spec's `json` format prints the record's line as it was read, which writing the parsed value back out wouldn't match"
    correct: true
  - text: "To parse it again later, more cheaply"
    why: "Nothing parses it twice. It's kept to be printed back exactly."
  - text: "So errors can quote the line"
    why: "The errors in lesson 4 name the file and line number, not the text. `json` is what needs the line itself."
explain: "Written back out, the spacing and the order of the keys could differ from the file."
```

```quiz
id: none_or
question: "In `matches`, what does `self.level.is_none_or(|least| record.level >= least)` do?"
options:
  - text: "It's true when `--level` wasn't given, and otherwise when the record's level is at least that one"
    correct: true
  - text: "It's true only when `--level` was given and matches"
    why: "That's `is_some_and`. With it, a filter with no level would keep nothing, and the spec says an option left out keeps everything."
  - text: "It panics when `--level` wasn't given"
    why: "`is_none_or` is made for exactly this: no `unwrap`, no panic."
explain: "Each of the four conditions is written the same way, so a `Filter::default()` keeps every record."
```

```quiz
id: render-none
question: "Why does `render` return `Option<String>`, with `None` for `count`?"
options:
  - text: "`count` prints nothing for a single record, so the caller, which knows how many were kept, prints the one line"
    correct: true
  - text: "Because a record can fail to render"
    why: "Nothing here fails: `text` and `json` always produce a line. `None` means there's no line for this record, not an error."
  - text: "So the caller can skip records that don't match"
    why: "Matching is the filter's job, and it happens before `render` is called."
explain: "`Result` would say something went wrong. `Option` says there's nothing to print."
```

```quiz
id: example-target
question: "What is `examples/spec.rs`, run with `cargo run --example spec`, for here?"
options:
  - text: "A program that uses the library the way any other crate would, to check the spec's examples before the CLI exists"
    correct: true
  - text: "A test that `cargo test` runs"
    why: "`cargo test` builds the examples, to check they compile, but doesn't run them. This one is run on purpose."
  - text: "The binary that gets installed as `logq`"
    why: "That's `src/main.rs`. An example isn't published or installed."
explain: "It also proves the library's API is usable from outside, not only from its own tests."
```

## Practice

```task
id: core-three
title: The library's three jobs
goal: |
  `~/lab/logq` has `Level` from lesson 1, `serde_json` added, and the tests for everything this lesson wrote. Four functions are still `todo!`. Make the tests pass, without changing them:

  - `Record::parse(line)` gives a `Record` with `ts`, `level`, `msg`, the other fields as sorted text, and the line it was read from, or a `ParseError` saying which of the spec's five ways the line is wrong.
  - `as_text(value)` is a string without its quotes, and any other JSON value as JSON writes it.
  - `Filter::matches(record)` is true when every condition that was given holds, so `Filter::default()` keeps everything.
  - `render(record, format)` gives the `text` line, the record's own line for `json`, and `None` for `count`.

  `cargo clippy --all-targets -- -D warnings` stays clean.
hints:
  - "`serde_json::from_str::<serde_json::Value>(line)`, then `let serde_json::Value::Object(object) = value else { … }` to get the object or leave."
  - "A closure that takes a field's name can return `Missing`, `NotAString` or the string, so the three fields are read the same way, each with `?`."
  - "`Value`'s own `to_string` writes a number, `true`, `false` or `null` the way JSON does."
  - "`Option::is_none_or` is true when the option is `None`: a condition that wasn't given keeps the record. `Iterator::all` is \"every one holds\"."
  - "`format!(\"{} {:5} {}\", …)` pads the level, since `Level`'s `Display` uses `f.pad`."
folder: /home/learner/lab/logq
setup: |
  if [ ! -e /home/learner/lab/logq/Cargo.toml ]; then
    mkdir -p /home/learner/lab/logq/src /home/learner/lab/logq-spec
    cd /home/learner/lab/logq-spec
    cat > app.jsonl <<'J'
  {"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
  {"ts":"2026-10-16T08:00:05Z","level":"debug","msg":"cache warmed","entries":512}
  {"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
  {"ts":"2026-10-16T08:02:30Z","level":"error","msg":"request failed","path":"/api/orders","status":500}
  {"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
  {"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}
  J
    cd /home/learner/lab/logq
    printf '[package]\nname = "logq"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nserde_json = "1.0.152"\n' > Cargo.toml
    printf '//! logq: filters and prints the records in JSON lines log files.\n//!\n//! The library does the work, and `src/main.rs` only parses arguments and reports errors.\n\npub mod filter;\npub mod format;\npub mod record;\n' > src/lib.rs
    printf '//! The `logq` command.\n\nfn main() {\n    println!("logq {}", env!("CARGO_PKG_VERSION"));\n}\n' > src/main.rs
    cat > src/record.rs <<'RS'
  //! One log record: its time, level, message and other fields.

  use std::{collections::BTreeMap, error::Error, fmt, str::FromStr};

  /// How serious a record is, from `Trace`, the least, to `Error`, the most
  #[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
  pub enum Level {
      Trace,
      Debug,
      Info,
      Warn,
      Error,
  }

  /// The error for a level that isn't one of the five
  #[derive(Debug, Clone, PartialEq, Eq)]
  pub struct UnknownLevel(pub String);

  impl fmt::Display for UnknownLevel {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          write!(f, "unknown level {:?}: expected trace, debug, info, warn or error", self.0)
      }
  }

  impl Error for UnknownLevel {}

  impl FromStr for Level {
      type Err = UnknownLevel;

      fn from_str(s: &str) -> Result<Self, Self::Err> {
          match s {
              "trace" => Ok(Level::Trace),
              "debug" => Ok(Level::Debug),
              "info" => Ok(Level::Info),
              "warn" => Ok(Level::Warn),
              "error" => Ok(Level::Error),
              other => Err(UnknownLevel(other.to_string())),
          }
      }
  }

  impl fmt::Display for Level {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          f.pad(match self {
              Level::Trace => "TRACE",
              Level::Debug => "DEBUG",
              Level::Info => "INFO",
              Level::Warn => "WARN",
              Level::Error => "ERROR",
          })
      }
  }

  /// One record from a log: the three fields every record has, the rest as text, and the line it was read from
  #[derive(Debug, Clone, PartialEq, Eq)]
  pub struct Record {
      pub ts: String,
      pub level: Level,
      pub msg: String,
      pub fields: BTreeMap<String, String>,
      pub line: String,
  }

  /// Why a line isn't a record
  #[derive(Debug)]
  pub enum ParseError {
      /// The line isn't JSON at all
      NotJson(serde_json::Error),
      /// The line is JSON, but not an object
      NotObject,
      /// One of `ts`, `level` and `msg` isn't there
      Missing(&'static str),
      /// One of them is there, but isn't a string
      NotAString(&'static str),
      /// `level` is a string, but not one of the five
      BadLevel(UnknownLevel),
  }

  impl fmt::Display for ParseError {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          match self {
              ParseError::NotJson(e) => write!(f, "{e}"),
              ParseError::NotObject => write!(f, "not a JSON object"),
              ParseError::Missing(field) => write!(f, "no {field} field"),
              ParseError::NotAString(field) => write!(f, "{field} is not a string"),
              ParseError::BadLevel(e) => write!(f, "{e}"),
          }
      }
  }

  impl Error for ParseError {
      fn source(&self) -> Option<&(dyn Error + 'static)> {
          match self {
              ParseError::NotJson(e) => Some(e),
              ParseError::BadLevel(e) => Some(e),
              _ => None,
          }
      }
  }

  impl Record {
      /// The record that `line` holds
      pub fn parse(line: &str) -> Result<Record, ParseError> {
          todo!("parse one line")
      }
  }

  /// `value` as `--where` compares it and `text` prints it: a string without its quotes, anything else as JSON
  fn as_text(value: &serde_json::Value) -> String {
      todo!("write {value} as text")
  }

  #[cfg(test)]
  mod tests {
      use super::{Level, UnknownLevel};

      #[test]
      fn parses_each_level() {
          assert_eq!("trace".parse(), Ok(Level::Trace));
          assert_eq!("warn".parse(), Ok(Level::Warn));
          assert_eq!("error".parse(), Ok(Level::Error));
      }

      #[test]
      fn rejects_other_words() {
          assert_eq!("WARN".parse::<Level>(), Err(UnknownLevel("WARN".to_string())));
          assert_eq!("fatal".parse::<Level>(), Err(UnknownLevel("fatal".to_string())));
      }

      #[test]
      fn orders_by_severity() {
          assert!(Level::Trace < Level::Debug);
          assert!(Level::Warn > Level::Info);
          assert_eq!(Level::Error.max(Level::Debug), Level::Error);
      }

      #[test]
      fn displays_in_capitals_and_pads() {
          assert_eq!(Level::Info.to_string(), "INFO");
          assert_eq!(format!("{:5}|", Level::Warn), "WARN |");
      }
  }

  #[cfg(test)]
  mod parse_tests {
      use super::{Level, ParseError, Record};

      const LINE: &str = r#"{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}"#;

      #[test]
      fn parses_a_record() {
          let record = Record::parse(LINE).unwrap();
          assert_eq!(record.ts, "2026-10-16T08:01:12Z");
          assert_eq!(record.level, Level::Warn);
          assert_eq!(record.msg, "slow request");
          assert_eq!(record.line, LINE);
      }

      #[test]
      fn keeps_the_other_fields_as_text_in_order() {
          let record = Record::parse(LINE).unwrap();
          let pairs: Vec<_> = record.fields.iter().map(|(k, v)| format!("{k}={v}")).collect();
          assert_eq!(pairs, ["ms=1840", "path=/api/items"]);
      }

      #[test]
      fn writes_every_json_type_as_text() {
          let line = r#"{"ts":"2026-10-16T08:00:00Z","level":"info","msg":"m","n":1.5,"ok":true,"gone":null}"#;
          let pairs: Vec<_> = Record::parse(line)
              .unwrap()
              .fields
              .iter()
              .map(|(k, v)| format!("{k}={v}"))
              .collect();
          assert_eq!(pairs, ["gone=null", "n=1.5", "ok=true"]);
      }

      #[test]
      fn rejects_what_is_not_a_record() {
          assert!(matches!(Record::parse("not json"), Err(ParseError::NotJson(_))));
          assert!(matches!(Record::parse("[1, 2]"), Err(ParseError::NotObject)));
          let no_msg = r#"{"ts":"2026-10-16T08:00:00Z","level":"info"}"#;
          assert!(matches!(Record::parse(no_msg), Err(ParseError::Missing("msg"))));
          let bad_level = r#"{"ts":"2026-10-16T08:00:00Z","level":"FATAL","msg":"m"}"#;
          assert!(matches!(Record::parse(bad_level), Err(ParseError::BadLevel(_))));
          let ts_number = r#"{"ts":1,"level":"info","msg":"m"}"#;
          assert!(matches!(Record::parse(ts_number), Err(ParseError::NotAString("ts"))));
      }

      #[test]
      fn says_what_is_wrong() {
          let messages: Vec<String> = ["not json", "[1, 2]", r#"{"ts":"t","level":"info"}"#]
              .iter()
              .map(|line| Record::parse(line).unwrap_err().to_string())
              .collect();
          assert_eq!(
              messages,
              [
                  "expected ident at line 1 column 2",
                  "not a JSON object",
                  "no msg field",
              ]
          );
      }
  }
  RS
    cat > src/filter.rs <<'RS'
  //! Which records to keep: a level, `FIELD=VALUE` conditions and a time range.

  use crate::record::{Level, Record};

  /// The conditions a record has to meet, each left out by default
  #[derive(Debug, Default, Clone, PartialEq, Eq)]
  pub struct Filter {
      /// The least serious level to keep
      pub level: Option<Level>,
      /// Each field that has to have a given value, as text
      pub wheres: Vec<(String, String)>,
      /// The earliest `ts` to keep, itself included
      pub since: Option<String>,
      /// The `ts` to stop before
      pub until: Option<String>,
  }

  impl Filter {
      /// Whether `record` meets every condition
      pub fn matches(&self, record: &Record) -> bool {
          todo!("check {record:?}")
      }
  }

  #[cfg(test)]
  mod tests {
      use super::Filter;
      use crate::record::{Level, Record};

      fn record(ts: &str, level: &str, fields: &str) -> Record {
          let line = format!(r#"{{"ts":"{ts}","level":"{level}","msg":"m"{fields}}}"#);
          Record::parse(&line).unwrap()
      }

      #[test]
      fn an_empty_filter_keeps_everything() {
          assert!(Filter::default().matches(&record("2026-10-16T08:00:00Z", "trace", "")));
      }

      #[test]
      fn level_keeps_that_level_and_above() {
          let filter = Filter { level: Some(Level::Warn), ..Filter::default() };
          let kept: Vec<bool> = ["trace", "info", "warn", "error"]
              .iter()
              .map(|level| filter.matches(&record("2026-10-16T08:00:00Z", level, "")))
              .collect();
          assert_eq!(kept, [false, false, true, true]);
      }

      #[test]
      fn every_where_has_to_hold() {
          let filter = Filter {
              wheres: vec![("path".into(), "/api/items".into()), ("status".into(), "200".into())],
              ..Filter::default()
          };
          assert!(filter.matches(&record("2026-10-16T08:00:00Z", "info", r#","path":"/api/items","status":200"#)));
          assert!(!filter.matches(&record("2026-10-16T08:00:00Z", "info", r#","path":"/api/items","status":500"#)));
          assert!(!filter.matches(&record("2026-10-16T08:00:00Z", "info", r#","path":"/api/items""#)));
      }

      #[test]
      fn since_includes_and_until_excludes() {
          let filter = Filter {
              since: Some("2026-10-16T08:01:00Z".into()),
              until: Some("2026-10-16T08:03:00Z".into()),
              ..Filter::default()
          };
          let kept: Vec<bool> = ["08:00:59", "08:01:00", "08:02:59", "08:03:00"]
              .iter()
              .map(|time| filter.matches(&record(&format!("2026-10-16T{time}Z"), "info", "")))
              .collect();
          assert_eq!(kept, [false, true, true, false]);
      }
  }
  RS
    cat > src/format.rs <<'RS'
  //! How to print the records that are kept: as text, as JSON, or as a count.

  use crate::record::Record;

  /// The three forms `-f` takes
  #[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
  pub enum Format {
      /// `TS LEVEL MSG` and the other fields, sorted by name
      #[default]
      Text,
      /// The record's line as it was read
      Json,
      /// Nothing for each record: only how many there were
      Count,
  }

  /// The line to print for `record`, or `None` for a format that prints nothing per record
  pub fn render(record: &Record, format: Format) -> Option<String> {
      todo!("render {record:?} as {format:?}")
  }

  #[cfg(test)]
  mod tests {
      use super::{Format, render};
      use crate::record::Record;

      const LINE: &str = r#"{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}"#;

      #[test]
      fn text_has_the_level_padded_and_the_fields_sorted() {
          let record = Record::parse(LINE).unwrap();
          assert_eq!(
              render(&record, Format::Text).unwrap(),
              "2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items"
          );
      }

      #[test]
      fn text_without_other_fields_ends_at_the_message() {
          let record = Record::parse(r#"{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}"#).unwrap();
          assert_eq!(render(&record, Format::Text).unwrap(), "2026-10-16T08:03:00Z TRACE tick");
      }

      #[test]
      fn json_is_the_line_as_it_was_read() {
          let record = Record::parse(LINE).unwrap();
          assert_eq!(render(&record, Format::Json).unwrap(), LINE);
      }

      #[test]
      fn count_prints_nothing_for_a_record() {
          let record = Record::parse(LINE).unwrap();
          assert_eq!(render(&record, Format::Count), None);
      }
  }
  RS
  fi
checks:
  - name: "The tests are as they were, and all 17 pass"
    run: |
      cd /home/learner/lab/logq || exit 0
      grep -q 'assert_eq!(pairs, \["gone=null", "n=1.5", "ok=true"\])' src/format.rs src/record.rs && grep -q 'assert_eq!(kept, \[false, true, true, false\])' src/filter.rs && echo "tests unchanged" || echo "a test was changed"
      cargo test -q --offline --lib > /var/tmp/core.out 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/core.out)"
      grep -q -E '^test result: ok\. 17 passed' /var/tmp/core.out && echo "17 tests" || echo "not 17 tests: $(grep -m 1 '^test result' /var/tmp/core.out)"
    expect: "tests unchanged\ntests pass\n17 tests"
    timeout: 240
  - name: "The library gives the spec's examples"
    run: |
      rm -rf /var/tmp/core-probe && mkdir -p /var/tmp/core-probe/examples
      cp -R /home/learner/lab/logq/Cargo.toml /home/learner/lab/logq/src /var/tmp/core-probe/ 2>/dev/null
      cat > /var/tmp/core-probe/examples/spec.rs <<'RS'
      use logq::{filter::Filter, format::{Format, render}, record::{Level, Record}};
      use std::fs;
      fn main() {
          let text = fs::read_to_string("/home/learner/lab/logq-spec/app.jsonl").unwrap();
          let records: Vec<Record> = text.lines().map(|l| Record::parse(l).unwrap()).collect();
          let examples = [
              (Filter::default(), Format::Text),
              (Filter { level: Some(Level::Warn), ..Filter::default() }, Format::Text),
              (Filter { wheres: vec![("path".into(), "/api/items".into())], ..Filter::default() }, Format::Json),
              (Filter { since: Some("2026-10-16T08:01:00Z".into()), until: Some("2026-10-16T08:02:31Z".into()), ..Filter::default() }, Format::Count),
          ];
          for (filter, format) in examples {
              let mut count = 0;
              for record in records.iter().filter(|r| filter.matches(r)) {
                  count += 1;
                  if let Some(line) = render(record, format) { println!("{line}"); }
              }
              if format == Format::Count { println!("{count}"); }
          }
      }
      RS
      cd /var/tmp/core-probe && cargo run -q --offline --example spec --target-dir /var/tmp/core-target 2>/var/tmp/core.err || echo "the library can't be used: $(grep -m 1 -E '^error' /var/tmp/core.err)"
    expect: "2026-10-16T08:00:01Z INFO  server started port=8080\n2026-10-16T08:00:05Z DEBUG cache warmed entries=512\n2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items\n2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500\n2026-10-16T08:02:31Z INFO  request done path=/api/items status=200\n2026-10-16T08:03:00Z TRACE tick\n2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items\n2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500\n{\"ts\":\"2026-10-16T08:01:12Z\",\"level\":\"warn\",\"msg\":\"slow request\",\"path\":\"/api/items\",\"ms\":1840}\n{\"ts\":\"2026-10-16T08:02:31Z\",\"level\":\"info\",\"msg\":\"request done\",\"path\":\"/api/items\",\"status\":200}\n2"
    timeout: 240
  - name: "Each bad line says what's wrong with it"
    run: |
      cd /var/tmp/core-probe 2>/dev/null || { echo "no probe crate"; exit 0; }
      cat > examples/bad.rs <<'RS'
      use logq::record::Record;
      fn main() {
          let lines = [
              "{]",
              "42",
              r#"{"level":"info","msg":"m"}"#,
              r#"{"ts":"2026-10-16T08:00:00Z","msg":"m"}"#,
              r#"{"ts":"2026-10-16T08:00:00Z","level":"info","msg":7}"#,
              r#"{"ts":"2026-10-16T08:00:00Z","level":"fatal","msg":"m"}"#,
          ];
          for line in lines {
              println!("{}", Record::parse(line).unwrap_err());
          }
      }
      RS
      cargo run -q --offline --example bad --target-dir /var/tmp/core-target 2>/var/tmp/core.err || echo "the errors can't be printed: $(grep -m 1 -E '^error' /var/tmp/core.err)"
    expect: "key must be a string at line 1 column 2\nnot a JSON object\nno ts field\nno level field\nmsg is not a string\nunknown level \"fatal\": expected trace, debug, info, warn or error"
    timeout: 240
  - name: "Clippy is clean, with warnings as errors"
    run: |
      cd /home/learner/lab/logq || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/core.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/core.clippy)"
    expect: "clippy clean"
    timeout: 240
solution: |
  cd /home/learner/lab/logq
  python3 - <<'PY'
  p = "src/record.rs"; t = open(p).read()
  t = t.replace('''    pub fn parse(line: &str) -> Result<Record, ParseError> {
          todo!("parse one line")
      }''', '''    pub fn parse(line: &str) -> Result<Record, ParseError> {
          let value: serde_json::Value = serde_json::from_str(line).map_err(ParseError::NotJson)?;
          let serde_json::Value::Object(object) = value else {
              return Err(ParseError::NotObject);
          };
          let string = |name: &'static str| match object.get(name) {
              None => Err(ParseError::Missing(name)),
              Some(serde_json::Value::String(s)) => Ok(s.clone()),
              Some(_) => Err(ParseError::NotAString(name)),
          };
          let (ts, level, msg) = (string("ts")?, string("level")?, string("msg")?);
          let level = level.parse().map_err(ParseError::BadLevel)?;
          let fields = object
              .iter()
              .filter(|(name, _)| !matches!(name.as_str(), "ts" | "level" | "msg"))
              .map(|(name, value)| (name.clone(), as_text(value)))
              .collect();
          Ok(Record { ts, level, msg, fields, line: line.to_string() })
      }''')
  t = t.replace('''fn as_text(value: &serde_json::Value) -> String {
      todo!("write {value} as text")
  }''', '''fn as_text(value: &serde_json::Value) -> String {
      match value {
          serde_json::Value::String(s) => s.clone(),
          other => other.to_string(),
      }
  }''')
  open(p, "w").write(t)
  p = "src/filter.rs"; t = open(p).read()
  t = t.replace('''        todo!("check {record:?}")''', '''        self.level.is_none_or(|least| record.level >= least)
              && self.since.as_ref().is_none_or(|since| record.ts >= *since)
              && self.until.as_ref().is_none_or(|until| record.ts < *until)
              && self
                  .wheres
                  .iter()
                  .all(|(field, value)| record.fields.get(field) == Some(value))''')
  open(p, "w").write(t)
  p = "src/format.rs"; t = open(p).read()
  t = t.replace('''    todo!("render {record:?} as {format:?}")''', '''    match format {
          Format::Text => {
              let mut line = format!("{} {:5} {}", record.ts, record.level, record.msg);
              for (field, value) in &record.fields {
                  line.push_str(&format!(" {field}={value}"));
              }
              Some(line)
          }
          Format::Json => Some(record.line.clone()),
          Format::Count => None,
      }''')
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```
