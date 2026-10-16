# The logq project as each lesson of this module leaves it, for the next lesson's setup and checks.
# logq_spec writes the spec's sample log, logq_lib the library of lesson 2, logq_cli the CLI of lesson 3,
# logq_codes the binary of lesson 4, with the failures, the statuses and the closed pipe, and logq_docs
# the whole of lesson 5: the tests that run the command, the documented items and the README.
# Each one writes its files over whatever is there, so a task's prepare is a reset to where that task starts.
L=/home/learner/lab/logq

logq_spec() {
  mkdir -p /home/learner/lab/logq-spec
  cat > /home/learner/lab/logq-spec/app.jsonl <<'J'
{"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
{"ts":"2026-10-16T08:00:05Z","level":"debug","msg":"cache warmed","entries":512}
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
{"ts":"2026-10-16T08:02:30Z","level":"error","msg":"request failed","path":"/api/orders","status":500}
{"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}
J
}

logq_lib() {
  mkdir -p $L/src
  printf '[package]\nname = "logq"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nserde_json = "1.0.152"\n' > $L/Cargo.toml
  printf '//! logq: filters and prints the records in JSON lines log files.\n//!\n//! The library does the work, and `src/main.rs` only parses arguments and reports errors.\n\npub mod filter;\npub mod format;\npub mod record;\n' > $L/src/lib.rs
  printf '//! The `logq` command.\n\nfn main() {\n    println!("logq {}", env!("CARGO_PKG_VERSION"));\n}\n' > $L/src/main.rs
  cat > $L/src/record.rs <<'RS'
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
}

/// `value` as `--where` compares it and `text` prints it: a string without its quotes, anything else as JSON
fn as_text(value: &serde_json::Value) -> String {
    match value {
        serde_json::Value::String(s) => s.clone(),
        other => other.to_string(),
    }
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
RS
  cat > $L/src/filter.rs <<'RS'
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
        self.level.is_none_or(|least| record.level >= least)
            && self.since.as_ref().is_none_or(|since| record.ts >= *since)
            && self.until.as_ref().is_none_or(|until| record.ts < *until)
            && self
                .wheres
                .iter()
                .all(|(field, value)| record.fields.get(field) == Some(value))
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
RS
  cat > $L/src/format.rs <<'RS'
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
RS
}

logq_cli() {
  printf '[package]\nname = "logq"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nclap = { version = "4.6.7", features = ["derive", "env"] }\nserde_json = "1.0.152"\n' > $L/Cargo.toml
  cat > $L/src/main.rs <<'RS'
//! The `logq` command: it parses the arguments, reads the files, and prints what the library keeps.

use clap::{Parser, ValueEnum};
use logq::{
    filter::Filter,
    format::{Format, render},
    record::{Level, Record, UnknownLevel},
};
use std::{
    fs::File,
    io::{self, BufRead, BufReader, Write},
};

/// Filters and prints the records in JSON lines log files
#[derive(Debug, Parser)]
#[command(version, about)]
struct Args {
    /// The logs to read, or `-` for standard input
    #[arg(value_name = "FILE")]
    files: Vec<String>,

    /// Keep the records at this level or above
    #[arg(short, long, value_name = "LEVEL", value_parser = level)]
    level: Option<Level>,

    /// Keep the records whose FIELD is VALUE, as many times as needed
    #[arg(short, long = "where", value_name = "FIELD=VALUE", value_parser = condition)]
    wheres: Vec<(String, String)>,

    /// Keep the records at this time or later
    #[arg(long, value_name = "TS")]
    since: Option<String>,

    /// Keep the records before this time
    #[arg(long, value_name = "TS")]
    until: Option<String>,

    /// How to print the records that are kept
    #[arg(short, long, value_enum, default_value_t, env = "LOGQ_FORMAT")]
    format: Form,
}

/// `Format`, as clap takes it from the command line
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, ValueEnum)]
enum Form {
    /// `TS LEVEL MSG` and the other fields
    #[default]
    Text,
    /// Each record's line as it was read
    Json,
    /// How many records were kept
    Count,
}

impl From<Form> for Format {
    fn from(form: Form) -> Format {
        match form {
            Form::Text => Format::Text,
            Form::Json => Format::Json,
            Form::Count => Format::Count,
        }
    }
}

/// One `--level` value
fn level(value: &str) -> Result<Level, UnknownLevel> {
    value.parse()
}

/// One `--where` value, `FIELD=VALUE`
fn condition(value: &str) -> Result<(String, String), String> {
    match value.split_once('=') {
        Some(("", _)) => Err("no field before the =".to_string()),
        Some((field, wanted)) => Ok((field.to_string(), wanted.to_string())),
        None => Err(format!("expected FIELD=VALUE, with an =, not {value:?}")),
    }
}

impl Args {
    /// The filter these arguments ask for
    fn filter(&self) -> Filter {
        Filter {
            level: self.level,
            wheres: self.wheres.clone(),
            since: self.since.clone(),
            until: self.until.clone(),
        }
    }
}

/// Reads `lines`, printing the records that `filter` keeps in `format`, and counts them
fn run(
    lines: impl BufRead,
    name: &str,
    filter: &Filter,
    format: Format,
    out: &mut impl Write,
) -> io::Result<usize> {
    let mut kept = 0;
    for (number, line) in lines.lines().enumerate() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        match Record::parse(&line) {
            Ok(record) if filter.matches(&record) => {
                kept += 1;
                if let Some(text) = render(&record, format) {
                    writeln!(out, "{text}")?;
                }
            }
            Ok(_) => {}
            Err(e) => eprintln!("logq: {name}:{}: {e}", number + 1),
        }
    }
    Ok(kept)
}

fn main() -> io::Result<()> {
    let args = Args::parse();
    let (filter, format) = (args.filter(), args.format.into());
    let mut out = io::stdout().lock();
    let mut kept = 0;
    let files = if args.files.is_empty() {
        vec!["-".to_string()]
    } else {
        args.files.clone()
    };
    for name in files {
        kept += if name == "-" {
            run(io::stdin().lock(), "-", &filter, format, &mut out)?
        } else {
            match File::open(&name) {
                Ok(file) => run(BufReader::new(file), &name, &filter, format, &mut out)?,
                Err(e) => {
                    eprintln!("logq: {name}: {e}");
                    0
                }
            }
        };
    }
    if format == Format::Count {
        writeln!(out, "{kept}")?;
    }
    Ok(())
}
RS
}

logq_codes() {
  cat > $L/src/main.rs <<'RS'
//! The `logq` command: it parses the arguments, reads the files, and prints what the library keeps.

use clap::{Parser, ValueEnum};
use logq::{
    filter::Filter,
    format::{Format, render},
    record::{Level, ParseError, Record, UnknownLevel},
};
use std::{
    error::Error,
    fmt,
    fs::File,
    io::{self, BufRead, BufReader, Write},
    process::ExitCode,
};

/// Filters and prints the records in JSON lines log files
#[derive(Debug, Parser)]
#[command(version, about)]
struct Args {
    /// The logs to read, or `-` for standard input
    #[arg(value_name = "FILE")]
    files: Vec<String>,

    /// Keep the records at this level or above
    #[arg(short, long, value_name = "LEVEL", value_parser = level)]
    level: Option<Level>,

    /// Keep the records whose FIELD is VALUE, as many times as needed
    #[arg(short, long = "where", value_name = "FIELD=VALUE", value_parser = condition)]
    wheres: Vec<(String, String)>,

    /// Keep the records at this time or later
    #[arg(long, value_name = "TS")]
    since: Option<String>,

    /// Keep the records before this time
    #[arg(long, value_name = "TS")]
    until: Option<String>,

    /// How to print the records that are kept
    #[arg(short, long, value_enum, default_value_t, env = "LOGQ_FORMAT")]
    format: Form,
}

/// `Format`, as clap takes it from the command line
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, ValueEnum)]
enum Form {
    /// `TS LEVEL MSG` and the other fields
    #[default]
    Text,
    /// Each record's line as it was read
    Json,
    /// How many records were kept
    Count,
}

impl From<Form> for Format {
    fn from(form: Form) -> Format {
        match form {
            Form::Text => Format::Text,
            Form::Json => Format::Json,
            Form::Count => Format::Count,
        }
    }
}

/// Something the spec says to report: any of these makes the exit status 2
#[derive(Debug)]
enum Failure {
    /// A FILE that couldn't be opened or read
    File(String, io::Error),
    /// A line that isn't a record: the FILE, the line's number from 1, and why
    Line(String, usize, ParseError),
    /// Writing the output failed, for a reason other than a closed pipe
    Output(io::Error),
}

impl fmt::Display for Failure {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Failure::File(name, e) => write!(f, "{name}: {e}"),
            Failure::Line(name, number, e) => write!(f, "{name}:{number}: {e}"),
            Failure::Output(e) => write!(f, "standard output: {e}"),
        }
    }
}

impl Error for Failure {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Failure::File(_, e) | Failure::Output(e) => Some(e),
            Failure::Line(_, _, e) => Some(e),
        }
    }
}

/// One `--level` value
fn level(value: &str) -> Result<Level, UnknownLevel> {
    value.parse()
}

/// One `--where` value, `FIELD=VALUE`
fn condition(value: &str) -> Result<(String, String), String> {
    match value.split_once('=') {
        Some(("", _)) => Err("no field before the =".to_string()),
        Some((field, wanted)) => Ok((field.to_string(), wanted.to_string())),
        None => Err(format!("expected FIELD=VALUE, with an =, not {value:?}")),
    }
}

impl Args {
    /// The filter these arguments ask for
    fn filter(&self) -> Filter {
        Filter {
            level: self.level,
            wheres: self.wheres.clone(),
            since: self.since.clone(),
            until: self.until.clone(),
        }
    }
}

/// The run as it goes: where the records are printed, how many were kept, and what went wrong
#[derive(Debug)]
struct Run<W> {
    out: W,
    kept: usize,
    failed: bool,
}

impl<W: Write> Run<W> {
    /// A run that has read nothing yet and prints to `out`
    fn new(out: W) -> Run<W> {
        Run {
            out,
            kept: 0,
            failed: false,
        }
    }

    /// Reports `failure` the way the spec writes it, and remembers that something went wrong
    fn failure(&mut self, failure: Failure) {
        eprintln!("logq: {failure}");
        self.failed = true;
    }

    /// Reads `lines` from the FILE named `name`, printing the records `filter` keeps in `format`
    fn read(
        &mut self,
        lines: impl BufRead,
        name: &str,
        filter: &Filter,
        format: Format,
    ) -> io::Result<()> {
        for (number, line) in lines.lines().enumerate() {
            let line = line?;
            if line.trim().is_empty() {
                continue;
            }
            match Record::parse(&line) {
                Ok(record) if filter.matches(&record) => {
                    self.kept += 1;
                    if let Some(text) = render(&record, format) {
                        writeln!(self.out, "{text}")?;
                    }
                }
                Ok(_) => {}
                Err(e) => self.failure(Failure::Line(name.to_string(), number + 1, e)),
            }
        }
        Ok(())
    }

    /// Prints how many records were kept, which is all the `count` format prints
    fn count(&mut self) -> io::Result<()> {
        let kept = self.kept;
        writeln!(self.out, "{kept}")
    }

    /// The spec's status: 2 if anything went wrong, 1 if nothing was kept, 0 otherwise
    fn code(&self) -> ExitCode {
        match self {
            Run { failed: true, .. } => ExitCode::from(2),
            Run { kept: 0, .. } => ExitCode::from(1),
            _ => ExitCode::SUCCESS,
        }
    }
}

fn main() -> ExitCode {
    let args = Args::parse();
    let (filter, format) = (args.filter(), args.format.into());
    let mut run = Run::new(io::stdout().lock());
    let files = if args.files.is_empty() {
        vec!["-".to_string()]
    } else {
        args.files.clone()
    };
    for name in files {
        let read = if name == "-" {
            run.read(io::stdin().lock(), "-", &filter, format)
        } else {
            match File::open(&name) {
                Ok(file) => run.read(BufReader::new(file), &name, &filter, format),
                Err(e) => {
                    run.failure(Failure::File(name.clone(), e));
                    Ok(())
                }
            }
        };
        match read {
            Ok(()) => {}
            // the spec: a closed pipe ends the run quietly, whatever is left to read
            Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return ExitCode::SUCCESS,
            Err(e) => run.failure(Failure::File(name.clone(), e)),
        }
    }
    if format == Format::Count {
        match run.count() {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return ExitCode::SUCCESS,
            Err(e) => run.failure(Failure::Output(e)),
        }
    }
    run.code()
}
RS
}

logq_docs() {
  mkdir -p $L/tests
  cat > $L/src/record.rs <<'RS'
//! One log record: its time, level, message and other fields.

use std::{collections::BTreeMap, error::Error, fmt, str::FromStr};

/// How serious a record is, from `Trace`, the least, to `Error`, the most
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Level {
    /// The least serious: what a program says to itself
    Trace,
    /// What someone looking into a problem wants
    Debug,
    /// What happened, in the ordinary course of things
    Info,
    /// Something that may become a problem
    Warn,
    /// Something that went wrong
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
    /// When the record was written, as the log wrote it
    pub ts: String,
    /// How serious it is
    pub level: Level,
    /// Its message
    pub msg: String,
    /// Every other field, as text, in order by name
    pub fields: BTreeMap<String, String>,
    /// The line it was read from, which is what the `json` format prints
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
    ///
    /// ```
    /// use logq::record::{Level, Record};
    ///
    /// let line = r#"{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","ms":1840}"#;
    /// let record = Record::parse(line).unwrap();
    ///
    /// assert_eq!(record.level, Level::Warn);
    /// assert_eq!(record.msg, "slow request");
    /// assert_eq!(record.fields["ms"], "1840");
    /// ```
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
}

/// `value` as `--where` compares it and `text` prints it: a string without its quotes, anything else as JSON
fn as_text(value: &serde_json::Value) -> String {
    match value {
        serde_json::Value::String(s) => s.clone(),
        other => other.to_string(),
    }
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
RS
  cat > $L/src/filter.rs <<'RS'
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
    ///
    /// ```
    /// use logq::{
    ///     filter::Filter,
    ///     record::{Level, Record},
    /// };
    ///
    /// let line = r#"{"ts":"2026-10-16T08:02:30Z","level":"error","msg":"failed","status":500}"#;
    /// let record = Record::parse(line).unwrap();
    ///
    /// let serious = Filter { level: Some(Level::Warn), ..Filter::default() };
    /// assert!(serious.matches(&record));
    ///
    /// let ok = Filter { wheres: vec![("status".to_string(), "200".to_string())], ..Filter::default() };
    /// assert!(!ok.matches(&record));
    /// ```
    pub fn matches(&self, record: &Record) -> bool {
        self.level.is_none_or(|least| record.level >= least)
            && self.since.as_ref().is_none_or(|since| record.ts >= *since)
            && self.until.as_ref().is_none_or(|until| record.ts < *until)
            && self
                .wheres
                .iter()
                .all(|(field, value)| record.fields.get(field) == Some(value))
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
RS
  cat > $L/src/lib.rs <<'RS'
//! logq: filters and prints the records in JSON lines log files.
//!
//! The library does the work, and `src/main.rs` only parses arguments and reports errors.
//!
//! The README is the rest of this page, so the tool has one description and not two:
#![doc = include_str!("../README.md")]
#![warn(missing_docs)]

pub mod filter;
pub mod format;
pub mod record;
RS
  cat > $L/src/main.rs <<'RS'
//! The `logq` command: it parses the arguments, reads the files, and prints what the library keeps.

use clap::{Parser, ValueEnum};
use logq::{
    filter::Filter,
    format::{Format, render},
    record::{Level, ParseError, Record, UnknownLevel},
};
use std::{
    error::Error,
    fmt,
    fs::File,
    io::{self, BufRead, BufReader, Write},
    process::ExitCode,
};

/// Filters and prints the records in JSON lines log files
#[derive(Debug, Parser)]
#[command(version, about)]
struct Args {
    /// The logs to read, or `-` for standard input
    #[arg(value_name = "FILE")]
    files: Vec<String>,

    /// Keep the records at this level or above
    #[arg(short, long, value_name = "LEVEL", value_parser = level)]
    level: Option<Level>,

    /// Keep the records whose FIELD is VALUE, as many times as needed
    #[arg(short, long = "where", value_name = "FIELD=VALUE", value_parser = condition)]
    wheres: Vec<(String, String)>,

    /// Keep the records at this time or later
    #[arg(long, value_name = "TS")]
    since: Option<String>,

    /// Keep the records before this time
    #[arg(long, value_name = "TS")]
    until: Option<String>,

    /// How to print the records that are kept
    #[arg(short, long, value_enum, default_value_t, env = "LOGQ_FORMAT")]
    format: Form,
}

/// `Format`, as clap takes it from the command line
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, ValueEnum)]
enum Form {
    /// `TS LEVEL MSG` and the other fields
    #[default]
    Text,
    /// Each record's line as it was read
    Json,
    /// How many records were kept
    Count,
}

impl From<Form> for Format {
    fn from(form: Form) -> Format {
        match form {
            Form::Text => Format::Text,
            Form::Json => Format::Json,
            Form::Count => Format::Count,
        }
    }
}

/// Something the spec says to report: any of these makes the exit status 2
#[derive(Debug)]
enum Failure {
    /// A FILE that couldn't be opened or read
    File(String, io::Error),
    /// A line that isn't a record: the FILE, the line's number from 1, and why
    Line(String, usize, ParseError),
    /// Writing the output failed, for a reason other than a closed pipe
    Output(io::Error),
}

impl fmt::Display for Failure {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Failure::File(name, e) => write!(f, "{name}: {e}"),
            Failure::Line(name, number, e) => write!(f, "{name}:{number}: {e}"),
            Failure::Output(e) => write!(f, "standard output: {e}"),
        }
    }
}

impl Error for Failure {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        match self {
            Failure::File(_, e) | Failure::Output(e) => Some(e),
            Failure::Line(_, _, e) => Some(e),
        }
    }
}

/// One `--level` value
fn level(value: &str) -> Result<Level, UnknownLevel> {
    value.parse()
}

/// One `--where` value, `FIELD=VALUE`
fn condition(value: &str) -> Result<(String, String), String> {
    match value.split_once('=') {
        Some(("", _)) => Err("no field before the =".to_string()),
        Some((field, wanted)) => Ok((field.to_string(), wanted.to_string())),
        None => Err(format!("expected FIELD=VALUE, with an =, not {value:?}")),
    }
}

impl Args {
    /// The filter these arguments ask for
    fn filter(&self) -> Filter {
        Filter {
            level: self.level,
            wheres: self.wheres.clone(),
            since: self.since.clone(),
            until: self.until.clone(),
        }
    }
}

/// The run as it goes: where the records are printed, how many were kept, and what went wrong
#[derive(Debug)]
struct Run<W> {
    out: W,
    kept: usize,
    failed: bool,
}

impl<W: Write> Run<W> {
    /// A run that has read nothing yet and prints to `out`
    fn new(out: W) -> Run<W> {
        Run {
            out,
            kept: 0,
            failed: false,
        }
    }

    /// Reports `failure` the way the spec writes it, and remembers that something went wrong
    fn failure(&mut self, failure: Failure) {
        eprintln!("logq: {failure}");
        self.failed = true;
    }

    /// Reads `lines` from the FILE named `name`, printing the records `filter` keeps in `format`
    fn read(
        &mut self,
        lines: impl BufRead,
        name: &str,
        filter: &Filter,
        format: Format,
    ) -> io::Result<()> {
        for (number, line) in lines.lines().enumerate() {
            let line = line?;
            if line.trim().is_empty() {
                continue;
            }
            match Record::parse(&line) {
                Ok(record) if filter.matches(&record) => {
                    self.kept += 1;
                    if let Some(text) = render(&record, format) {
                        writeln!(self.out, "{text}")?;
                    }
                }
                Ok(_) => {}
                Err(e) => self.failure(Failure::Line(name.to_string(), number + 1, e)),
            }
        }
        Ok(())
    }

    /// Prints how many records were kept, which is all the `count` format prints
    fn count(&mut self) -> io::Result<()> {
        let kept = self.kept;
        writeln!(self.out, "{kept}")
    }

    /// The spec's status: 2 if anything went wrong, 1 if nothing was kept, 0 otherwise
    fn code(&self) -> ExitCode {
        match self {
            Run { failed: true, .. } => ExitCode::from(2),
            Run { kept: 0, .. } => ExitCode::from(1),
            _ => ExitCode::SUCCESS,
        }
    }
}

fn main() -> ExitCode {
    let args = Args::parse();
    let (filter, format) = (args.filter(), args.format.into());
    let mut run = Run::new(io::stdout().lock());
    let files = if args.files.is_empty() {
        vec!["-".to_string()]
    } else {
        args.files.clone()
    };
    for name in files {
        let read = if name == "-" {
            run.read(io::stdin().lock(), "-", &filter, format)
        } else {
            match File::open(&name) {
                Ok(file) => run.read(BufReader::new(file), &name, &filter, format),
                Err(e) => {
                    run.failure(Failure::File(name.clone(), e));
                    Ok(())
                }
            }
        };
        match read {
            Ok(()) => {}
            // the spec: a closed pipe ends the run quietly, whatever is left to read
            Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return ExitCode::SUCCESS,
            Err(e) => run.failure(Failure::File(name.clone(), e)),
        }
    }
    if format == Format::Count {
        match run.count() {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return ExitCode::SUCCESS,
            Err(e) => run.failure(Failure::Output(e)),
        }
    }
    run.code()
}

#[cfg(test)]
mod tests {
    use super::{Form, Run};
    use logq::{filter::Filter, format::Format, record::Level};

    /// Three lines: a record, a line that isn't one, and another record
    const LOG: &[u8] =
        br#"{"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
not json
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
"#;

    /// What a run over `LOG` printed, how many records it kept, and whether anything went wrong
    fn over_the_log(filter: Filter, format: Format) -> (String, usize, bool) {
        let mut run = Run::new(Vec::new());
        run.read(LOG, "log", &filter, format)
            .expect("a Vec never fails to take a write");
        (
            String::from_utf8(run.out).expect("the lines are text"),
            run.kept,
            run.failed,
        )
    }

    #[test]
    fn prints_the_records_it_keeps() {
        let (out, kept, failed) = over_the_log(
            Filter {
                level: Some(Level::Warn),
                ..Filter::default()
            },
            Format::Text,
        );
        assert_eq!(
            out,
            "2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items\n"
        );
        assert_eq!(kept, 1);
        assert!(failed, "the line that isn't a record is a failure");
    }

    #[test]
    fn counts_without_printing_anything() {
        let (out, kept, _) = over_the_log(Filter::default(), Format::Count);
        assert_eq!(out, "");
        assert_eq!(kept, 2);
    }

    #[test]
    fn a_form_becomes_the_librarys_format() {
        assert_eq!(Format::from(Form::Text), Format::Text);
        assert_eq!(Format::from(Form::Json), Format::Json);
        assert_eq!(Format::from(Form::Count), Format::Count);
    }
}
RS
  cat > $L/tests/cli.rs <<'RS'
//! The spec's examples, messages and exit codes, run as the command.

use std::{
    io::Write,
    process::{Command, Output, Stdio},
};

/// The log of the spec's examples
const LOG: &str = r#"{"ts":"2026-10-16T08:00:01Z","level":"info","msg":"server started","port":8080}
{"ts":"2026-10-16T08:00:05Z","level":"debug","msg":"cache warmed","entries":512}
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
{"ts":"2026-10-16T08:02:30Z","level":"error","msg":"request failed","path":"/api/orders","status":500}
{"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}
"#;

/// Runs the binary these tests were built with, with `args` and `input` on its standard input, and
/// `LOGQ_FORMAT` either set to `format` or not set at all
fn logq_env(format: Option<&str>, args: &[&str], input: &str) -> Output {
    let mut command = Command::new(env!("CARGO_BIN_EXE_logq"));
    command
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    match format {
        Some(value) => {
            command.env("LOGQ_FORMAT", value);
        }
        None => {
            command.env_remove("LOGQ_FORMAT");
        }
    }
    let mut child = command.spawn().expect("the binary should start");
    let mut stdin = child
        .stdin
        .take()
        .expect("its standard input should be a pipe");
    stdin
        .write_all(input.as_bytes())
        .expect("it should read its input");
    drop(stdin);
    child.wait_with_output().expect("it should finish")
}

/// The same, for the tests that don't care what `LOGQ_FORMAT` is
fn logq(args: &[&str], input: &str) -> Output {
    logq_env(None, args, input)
}

/// What the command printed
fn out(output: &Output) -> &str {
    std::str::from_utf8(&output.stdout).expect("its output should be text")
}

/// What the command reported
fn err(output: &Output) -> &str {
    std::str::from_utf8(&output.stderr).expect("its errors should be text")
}

/// The status the command exited with
fn code(output: &Output) -> Option<i32> {
    output.status.code()
}

#[test]
fn reads_standard_input_when_there_is_no_file() {
    let output = logq(&[], LOG);
    assert_eq!(out(&output).lines().count(), 6);
    assert_eq!(
        out(&output).lines().next(),
        Some("2026-10-16T08:00:01Z INFO  server started port=8080")
    );
    assert_eq!(code(&output), Some(0));
}

#[test]
fn level_keeps_that_level_and_above() {
    let output = logq(&["-l", "warn"], LOG);
    assert_eq!(
        out(&output),
        "2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items\n\
         2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500\n"
    );
    assert_eq!(code(&output), Some(0));
}

#[test]
fn where_keeps_the_records_whose_field_has_that_value() {
    let output = logq(&["-w", "path=/api/items", "-f", "json"], LOG);
    assert_eq!(out(&output).lines().count(), 2);
    assert!(
        out(&output)
            .lines()
            .all(|line| line.contains(r#""path":"/api/items""#))
    );
    assert_eq!(code(&output), Some(0));
}

#[test]
fn a_time_range_is_counted() {
    let range = [
        "--since",
        "2026-10-16T08:01:00Z",
        "--until",
        "2026-10-16T08:02:31Z",
    ];
    let output = logq(&[&range[..], &["-f", "count"]].concat(), LOG);
    assert_eq!(out(&output), "2\n");
    assert_eq!(code(&output), Some(0));
}

#[test]
fn keeping_nothing_is_one_and_says_nothing() {
    let output = logq(&["-l", "error", "--since", "2026-10-16T09:00:00Z"], LOG);
    assert_eq!(out(&output), "");
    assert_eq!(err(&output), "");
    assert_eq!(code(&output), Some(1));
}

#[test]
fn the_environment_is_the_default_and_the_option_wins() {
    let from_the_environment = logq_env(Some("count"), &[], LOG);
    assert_eq!(out(&from_the_environment), "6\n");
    let from_the_option = logq_env(Some("count"), &["-f", "text"], LOG);
    assert_eq!(out(&from_the_option).lines().count(), 6);
}

#[test]
fn a_named_file_is_read() {
    let path = std::env::temp_dir().join("logq-cli-a-named-file.jsonl");
    std::fs::write(&path, LOG).expect("the test's log should be written");
    let output = logq(&[path.to_str().expect("a path of text"), "-f", "count"], "");
    assert_eq!(out(&output), "6\n");
    assert_eq!(code(&output), Some(0));
    std::fs::remove_file(&path).expect("the test's log should be removed");
}

#[test]
fn a_file_that_is_not_there_is_two() {
    let output = logq(&["logq-no-such-file.jsonl"], "");
    assert_eq!(out(&output), "");
    assert!(
        err(&output).starts_with("logq: logq-no-such-file.jsonl: "),
        "{}",
        err(&output)
    );
    assert_eq!(code(&output), Some(2));
}

#[test]
fn a_line_that_is_not_a_record_is_reported_and_skipped() {
    let output = logq(&[], &format!("[1]\n{LOG}"));
    assert_eq!(out(&output).lines().count(), 6);
    assert_eq!(err(&output), "logq: -:1: not a JSON object\n");
    assert_eq!(code(&output), Some(2));
}

#[test]
fn the_version_is_the_specs_and_a_usage_error_is_two() {
    let version = logq(&["--version"], "");
    assert_eq!(out(&version), "logq 0.1.0\n");
    assert_eq!(code(&version), Some(0));
    let usage = logq(&["-l", "fatal"], "");
    assert!(err(&usage).contains("unknown level"), "{}", err(&usage));
    assert_eq!(code(&usage), Some(2));
}
RS
  cat > $L/README.md <<'RS'
# logq

`logq` filters and prints the records in a JSON lines log: one JSON object to a line, each with a
timestamp, a level and a message, and any other fields it likes.

## Usage

```console
$ logq -l warn app.jsonl
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
```

With no FILE, or with `-`, it reads standard input. Several FILEs are read in order.

## Options

- `-l, --level LEVEL` keeps the records at LEVEL or above, out of `trace`, `debug`, `info`, `warn` and `error`.
- `-w, --where FIELD=VALUE` keeps the records whose FIELD is VALUE. Given more than once, every one has to hold.
- `--since TS` keeps the records at TS or later, `--until TS` the ones before TS.
- `-f, --format text|json|count` prints a line for each record, the JSON it was read from, or how many were kept. `LOGQ_FORMAT` sets the default.

## Exit codes

- `0`: at least one record was kept.
- `1`: nothing was kept.
- `2`: something went wrong — a usage error, a FILE that couldn't be read, or a line that isn't a record. An error wins over a match.

## The library

The command is a thin layer over the library, which parses a line, filters the record and renders it:

```rust
use logq::{
    filter::Filter,
    format::{Format, render},
    record::Record,
};

let line = r#"{"ts":"2026-10-16T08:03:00Z","level":"trace","msg":"tick"}"#;
let record = Record::parse(line).unwrap();

assert!(Filter::default().matches(&record));
assert_eq!(render(&record, Format::Text).unwrap(), "2026-10-16T08:03:00Z TRACE tick");
```
RS
}
