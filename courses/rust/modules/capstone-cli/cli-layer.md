---
id: cli-layer
title: "The CLI layer"
summary: "The library does the spec's work; this lesson gives it a command line. clap's derive turns the spec's options into a struct, with a value parser for `--level` and for `FIELD=VALUE`, a `ValueEnum` for `-f` that `LOGQ_FORMAT` can set, and `--help` and `--version` written from the doc comments. Then `main` reads each FILE, or standard input, a line at a time, reports the lines that aren't records, and runs every one of the spec's examples as a real command."
minutes: 50
objectives:
  - "Turn a spec's options into a `Parser` struct, with the names, value names and help the spec asks for"
  - "Parse a value clap doesn't know with `value_parser`, and let its error become clap's message"
  - "Take a choice with `ValueEnum`, give it a default, and let an environment variable set it"
  - "Read each named file or standard input a line at a time, and report a bad line without stopping"
  - "Run a spec's examples as commands, and compare them line for line"
sources:
  - title: "Crate clap: Derive Reference"
    url: https://docs.rs/clap/latest/clap/_derive/index.html
  - title: "Crate clap: Tutorial, Validation"
    url: https://docs.rs/clap/latest/clap/_tutorial/chapter_2/index.html
  - title: "Crate clap: ValueEnum"
    url: https://docs.rs/clap/latest/clap/trait.ValueEnum.html
  - title: "Command Line Applications in Rust: Parsing command line arguments"
    url: https://rust-cli.github.io/book/tutorial/cli-args.html
  - title: "std::io::BufRead"
    url: https://doc.rust-lang.org/std/io/trait.BufRead.html
---
## The layer the spec describes as options

The library keeps and prints records; nothing yet turns `-l warn` into a `Filter`, or reads a file. That's this lesson: the part of the spec written as options, `FILE`s and `--help`.

It's a thin layer on purpose. Everything it does is turn text into the library's types, feed it lines, and write out what comes back. Lesson 2's tests are the ones that say the filtering is right; this lesson's checks say the command line reaches it.

## clap

```console runnable
$ cargo add clap -F derive,env
    Updating crates.io index
      Adding clap v4.6.7 to dependencies
             Features:
             + color
             + derive
             + env
             + error-context
             + help
             + std
             + suggestions
             + usage
             - cargo
             - debug
             - deprecated
             - string
             - unicode
             - unstable-derive-ui-tests
             - unstable-doc
             - unstable-ext
             - unstable-markdown
             - unstable-styles
             - unstable-v5
             - wrap_help
    Updating crates.io index
     Locking 17 packages to highest Rust 1.99.0 compatible versions
      Adding anstream v1.0.0
      Adding anstyle v1.0.14
      Adding anstyle-parse v1.0.0
      Adding anstyle-query v1.1.5
      Adding anstyle-wincon v3.0.11
      Adding clap v4.6.7
      Adding clap_builder v4.6.7
      Adding clap_derive v4.6.7
      Adding clap_lex v1.1.1
      Adding colorchoice v1.0.5
      Adding heck v0.5.0
      Adding is_terminal_polyfill v1.70.2
      Adding once_cell_polyfill v1.70.2
      Adding strsim v0.11.1
      Adding utf8parse v0.2.2
      Adding windows-link v0.2.1
      Adding windows-sys v0.61.2
$ sed -n '/dependencies/,$p' Cargo.toml
[dependencies]
clap = { version = "4.6.7", features = ["derive", "env"] }
serde_json = "1.0.152"
```

- `clap` parses the arguments, as [[cli-and-io]] used it. `derive` is the feature for `#[derive(Parser)]`, and `env` is the one that lets an option fall back to an environment variable, which the spec asks for with `LOGQ_FORMAT`.
- `anstream`, `anstyle` and `colorchoice` are how clap colours its messages, and `strsim` is what it uses to suggest a near miss for an unknown option.

## The arguments

Each option in the spec becomes a field:

```console runnable
$ cat src/main.rs
//! The `logq` command: it parses the arguments, reads the files, and prints what the library keeps.

use clap::{Parser, ValueEnum};
use logq::{
    filter::Filter,
    format::Format,
    record::{Level, UnknownLevel},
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

fn main() {
    let args = Args::parse();
    println!("{args:?}");
    println!("{:?}", args.filter());
}
$ cargo run -q -- -l warn -w path=/api/items -w status=200 --since 2026-10-16T08:00:00Z -f json a.jsonl b.jsonl
Args { files: ["a.jsonl", "b.jsonl"], level: Some(Warn), wheres: [("path", "/api/items"), ("status", "200")], since: Some("2026-10-16T08:00:00Z"), until: None, format: Json }
Filter { level: Some(Warn), wheres: [("path", "/api/items"), ("status", "200")], since: Some("2026-10-16T08:00:00Z"), until: None }
$ cargo run -q -- --help
Filters and prints the records in JSON lines log files

Usage: logq [OPTIONS] [FILE]...

Arguments:
  [FILE]...
          The logs to read, or `-` for standard input

Options:
  -l, --level <LEVEL>
          Keep the records at this level or above

  -w, --where <FIELD=VALUE>
          Keep the records whose FIELD is VALUE, as many times as needed

      --since <TS>
          Keep the records at this time or later

      --until <TS>
          Keep the records before this time

  -f, --format <FORMAT>
          How to print the records that are kept

          Possible values:
          - text:  `TS LEVEL MSG` and the other fields
          - json:  Each record's line as it was read
          - count: How many records were kept
          
          [env: LOGQ_FORMAT=]
          [default: text]

  -h, --help
          Print help (see a summary with '-h')

  -V, --version
          Print version
$ cargo run -q -- --version
logq 0.1.0
```

- `#[command(version, about)]` turns on `--version`, from `Cargo.toml`'s `version`, and `--about`'s text comes from the struct's own doc comment, which is the spec's first line.
- `files: Vec<String>` is the positional `FILE...`, with `value_name = "FILE"` so the usage line says `[FILE]...`. The spec's `-` is just a name, handled when the files are read.
- `short, long` on `level` gives `-l` and `--level`. `wheres` is named `where` on the command line with `long = "where"`, because `where` is a Rust keyword and can't be a field's name. A `Vec` field is an option that can be given more than once, and clap collects the values in order.
- `value_parser = level` points at a function that turns one value into a `Level`. Any function from `&str` to a `Result` whose error implements `Display` can be a value parser, so `UnknownLevel` from lesson 1 does the work: clap puts its message into its own.
- `condition` parses `FIELD=VALUE` with `split_once('=')`, and has its own messages for a value with no `=` and for one with nothing before it. Its `Ok` is the `(String, String)` pair the library's `wheres` holds.
- `Form` is `Format` again, with `#[derive(ValueEnum)]`, which clap needs to list the possible values and parse them. It's a separate enum so the library doesn't depend on clap: `From<Form> for Format` converts. `default_value_t` uses its `Default`, `Text`, and `env = "LOGQ_FORMAT"` is the fallback the spec names.
- `filter` builds the library's `Filter` from the parsed fields: the one place the CLI's types meet the library's.
- `main` prints both for now, so the parsing can be seen before anything reads a file. The `Args` and the `Filter` have the same options in them, the `-w`s in the order they were given.
- `--help` is the spec's option list, each line from a doc comment. clap wrote the usage line, the `Possible values` for `-f` from `Form`'s comments, and added `-h` and `-V`. The spec says `--help` lists every option with a line on what it does, and the comments are that text: one place, used by both the reader of the code and the user of the tool.
- `--version` prints `logq 0.1.0`, the package's name and version.

## What clap rejects

The spec says a usage error is reported with status 2, and clap does that:

```console runnable
$ cargo run -q -- -l fatal x.jsonl; echo status $?
error: invalid value 'fatal' for '--level <LEVEL>': unknown level "fatal": expected trace, debug, info, warn or error

For more information, try '--help'.
status 2
$ cargo run -q -- -w path x.jsonl; echo status $?
error: invalid value 'path' for '--where <FIELD=VALUE>': expected FIELD=VALUE, with an =, not "path"

For more information, try '--help'.
status 2
$ cargo run -q -- -w =7 x.jsonl; echo status $?
error: invalid value '=7' for '--where <FIELD=VALUE>': no field before the =

For more information, try '--help'.
status 2
$ cargo run -q -- -f table x.jsonl; echo status $?
error: invalid value 'table' for '--format <FORMAT>'
  [possible values: text, json, count]

For more information, try '--help'.
status 2
$ cargo run -q -- --nope x.jsonl; echo status $?
error: unexpected argument '--nope' found

  tip: to pass '--nope' as a value, use '-- --nope'

Usage: logq [OPTIONS] [FILE]...

For more information, try '--help'.
status 2
```

- An unknown level is `invalid value 'fatal' for '--level <LEVEL>'`, and then `UnknownLevel`'s own message, listing the five. The value parser's error became the detail of clap's.
- `-w path` and `-w =7` are `condition`'s two messages, in the same shape.
- An unknown `-f` value makes clap list the three it knows, as `[possible values: text, json, count]`.
- An unknown option is reported with the usage line and `--help`, and `--nope` gets the same treatment.
- Each one exits with 2, which is clap's default for a usage error, and the status the spec wants.

## The environment

```console runnable
$ LOGQ_FORMAT=count cargo run -q -- x.jsonl | head -n 1
Args { files: ["x.jsonl"], level: None, wheres: [], since: None, until: None, format: Count }
$ LOGQ_FORMAT=count cargo run -q -- -f json x.jsonl | head -n 1
Args { files: ["x.jsonl"], level: None, wheres: [], since: None, until: None, format: Json }
$ LOGQ_FORMAT=table cargo run -q -- x.jsonl; echo status $?
error: invalid value 'table' for '--format <FORMAT>'
  [possible values: text, json, count]

For more information, try '--help'.
status 2
```

- `LOGQ_FORMAT=count` sets the default, so `-f` can be left out: the spec's fallback.
- With both, the flag wins: clap reads the environment only when the option isn't given.
- A bad value in the environment is rejected the same way as a bad one on the command line, with status 2. The message names `--format`, since that's the option it fills.

## Reading the lines

Now `main` does the spec's reading: each FILE in order, a line at a time, standard input for `-` or for no FILE at all.

```console runnable
$ sed -n '/^fn run(/,/^}$/p' src/main.rs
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
$ sed -n '/^fn main(/,/^}$/p' src/main.rs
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
```

- `run` takes anything that implements `BufRead`, so one function handles a file and standard input. `lines()` yields each line without its newline, and `enumerate` numbers them from 0, which is why the message adds 1: the spec counts lines from 1.
- A line that's empty or only spaces is skipped, as the spec says.
- A record the filter keeps is counted and, if the format has a line for it, written. `Ok(_)` is a record that doesn't match: nothing happens. An `Err` is reported as `logq: NAME:LINE: MESSAGE`, with `ParseError`'s message from lesson 2, and the loop goes on to the next line, which is the spec's rule.
- `writeln!` to a locked standard output returns an `io::Error` instead of panicking the way `println!` would, which is what lesson 4 needs for the closed pipe. `main` returning `io::Result<()>` is enough for now.
- `io::stdout().lock()` is locked once, outside the loop over the files, so every write goes through the same buffer.
- The files are the ones given, or `-` when there are none. For each: standard input for `-`, or `File::open`, whose error is reported as `logq: NAME: MESSAGE` with the `io::Error`'s own message, and the next file is still read.
- The count is printed at the end, for `count`, over every file: one number, as the spec says.

## The spec's examples, as commands

```console runnable
$ cargo run -q --manifest-path ../logq/Cargo.toml -- app.jsonl
2026-10-16T08:00:01Z INFO  server started port=8080
2026-10-16T08:00:05Z DEBUG cache warmed entries=512
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
2026-10-16T08:02:31Z INFO  request done path=/api/items status=200
2026-10-16T08:03:00Z TRACE tick
$ cargo run -q --manifest-path ../logq/Cargo.toml -- -l warn app.jsonl
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
$ cargo run -q --manifest-path ../logq/Cargo.toml -- -w path=/api/items -f json app.jsonl
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
{"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
$ cargo run -q --manifest-path ../logq/Cargo.toml -- --since 2026-10-16T08:01:00Z --until 2026-10-16T08:02:31Z -f count app.jsonl
2
$ cat app.jsonl | cargo run -q --manifest-path ../logq/Cargo.toml -- -l error
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
$ cargo run -q --manifest-path ../logq/Cargo.toml -- -f count app.jsonl missing.jsonl
logq: missing.jsonl: No such file or directory (os error 2)
6
```

- `--manifest-path ../logq/Cargo.toml` runs the binary while the working directory is the one with the log, so `app.jsonl` is a plain name, as the spec writes it.
- Four examples, line for line what the spec says, and the same output lesson 2's example program gave from the library alone.
- The fifth pipes the log in, with no FILE: standard input, filtered to `error`.
- The last reads a file that isn't there: the message is the spec's, and `app.jsonl`'s 6 records are still counted. What isn't right yet is the status, which should be 2. That's lesson 4.

## Lines that aren't records

```console runnable
$ printf 'not json\n\n{"ts":"2026-10-16T08:00:00Z","level":"info","msg":"kept"}\n[1]\n' > /var/tmp/mixed.jsonl && cargo run -q --manifest-path ../logq/Cargo.toml -- /var/tmp/mixed.jsonl
logq: /var/tmp/mixed.jsonl:1: expected ident at line 1 column 2
2026-10-16T08:00:00Z INFO  kept
logq: /var/tmp/mixed.jsonl:4: not a JSON object
```

- Line 1 isn't JSON: serde_json's message, with the file and the line number. Line 2 is empty and skipped. Line 3 is a record, and printed. Line 4 is JSON but not an object.
- The good line came out between the two errors, because the errors go to standard error and the records to standard output: a shell shows them interleaved, and `logq file > out` keeps them apart.
- `cargo clippy --all-targets -- -D warnings` is still clean.

Every option in the spec now works, and the output matches. What's left is what happens when things go wrong: the exit codes, which lesson 4 maps one by one.

## Check yourself

```quiz
id: where-field-name
question: "Why is the field called `wheres`, with `#[arg(long = \"where\")]`?"
options:
  - text: "`where` is a Rust keyword, so it can't be a field's name, and `long` gives the option the name the spec uses"
    correct: true
  - text: "clap turns a plural field into a repeatable option"
    why: "What makes it repeatable is the `Vec` type. The name is only about the keyword."
  - text: "Both names are needed: `wheres` for short form and `where` for long"
    why: "`short` gives `-w`. A field's name sets the long option's name by default, which is why this one has to be given."
explain: "`r#where` would also work as a field name, and reads worse everywhere the field is used."
```

```quiz
id: value-parser
question: "`logq -l fatal` prints `invalid value 'fatal' for '--level <LEVEL>': unknown level \"fatal\": …`. Where does the second half come from?"
options:
  - text: "`UnknownLevel`'s `Display`, returned by the `value_parser` function, which clap puts inside its own message"
    correct: true
  - text: "clap, which knows the five levels from the `Level` enum"
    why: "clap never sees `Level`'s variants: it only knows the function, and the error it returned."
  - text: "`Level::from_str`, which clap calls because `Level` implements `FromStr`"
    why: "clap doesn't use `FromStr` by itself here; the `value_parser` function is what calls `parse`. The message is the error's."
explain: "Any function from `&str` to a `Result` with a `Display` error can be a value parser, so a library's error type does the explaining."
```

```quiz
id: separate-enum
question: "Why is there a `Form` enum in `main.rs` as well as the library's `Format`?"
options:
  - text: "`ValueEnum` is clap's trait, and deriving it on the library's enum would make the library depend on clap"
    correct: true
  - text: "`Format` has no `Default`, which clap needs"
    why: "`Format` does have one, from lesson 2: `Text`. The dependency is the reason."
  - text: "clap can't parse an enum that lives in another module"
    why: "It can. Keeping clap out of the library is a choice about dependencies, not a limit."
explain: "`From<Form> for Format` is the one place they meet, and the library stays usable by code that has no CLI."
```

```quiz
id: env-precedence
question: "With `LOGQ_FORMAT=count` set, what does `logq -f json app.jsonl` print?"
options:
  - text: "Each kept record's line, as JSON: a given option wins over the environment"
    correct: true
  - text: "The number of records, since the environment is read first"
    why: "clap reads the environment only when the option wasn't given on the command line."
  - text: "An error about two formats"
    why: "There's no conflict: the environment is a default, not another way of giving the option."
explain: "The order is the command line, then the environment, then `default_value_t`."
```

```quiz
id: bufread-generic
question: "Why does `run` take `lines: impl BufRead` instead of a `File`?"
options:
  - text: "So one function reads a named file and standard input, which are different types but both `BufRead`"
    correct: true
  - text: "Because a `File` can't be read a line at a time"
    why: "It can, wrapped in a `BufReader`, which is what `main` does. The reason is to handle standard input with the same code."
  - text: "To make the function faster"
    why: "It's the same code either way, compiled for each type it's used with. What it buys is one function instead of two."
explain: "`io::stdin().lock()` implements `BufRead` already; a `File` gets there with a `BufReader`."
```

```quiz
id: bad-line-continues
question: "A file's second line isn't JSON. What does `logq` do?"
options:
  - text: "It writes `logq: FILE:2: …` on standard error and goes on to the third line"
    correct: true
  - text: "It stops reading that file, and goes on to the next one"
    why: "The spec says the line is skipped and the rest are still read. Only a file that can't be opened at all ends that file."
  - text: "It stops with an error, since the file isn't a valid log"
    why: "That would lose the records after it. A log being written to can have a half-written last line."
explain: "The number comes from `enumerate` plus 1, because the spec counts lines from 1."
```

## Your turn

```task
id: cli-main
title: The command line
goal: |
  `~/lab/logq` has the finished library — `Level`, `Record::parse`, `Filter::matches` and `render` — and `src/main.rs` only prints the version. Add clap and write the binary the spec describes:

  - Every option in the spec: `-l/--level`, `-w/--where FIELD=VALUE` as many times as given, `--since`, `--until`, `-f/--format` with the three values, `LOGQ_FORMAT` as its default, and the `FILE`s.
  - A bad `--level` or a `--where` without an `=` is a usage error, with the library's own message inside clap's.
  - Each FILE in order, a line at a time, standard input for `-` or for no FILE; a blank line skipped, a line that isn't a record reported as `logq: NAME:LINE: MESSAGE` with the rest still read, a file that won't open reported as `logq: NAME: MESSAGE`.
  - `text`, `json` and `count` print what the spec says, the count over every file at the end.

  `cargo clippy --all-targets -- -D warnings` stays clean. The exit codes are lesson 4's work, so `main` can return `io::Result<()>`.
hints:
  - "`cargo add clap -F derive,env`, then `#[derive(Parser)]` with `#[command(version, about)]`: `version` gives `--version`, and the struct's own doc comment is what `--help` says the tool does."
  - "`where` is a keyword, so the field is `wheres`, with `#[arg(short, long = \"where\", value_name = \"FIELD=VALUE\", value_parser = condition)]`. A `Vec` field is an option that can be given again and again."
  - "A value parser is any function from `&str` to a `Result` whose error implements `Display`, so `fn level(value: &str) -> Result<Level, UnknownLevel> { value.parse() }` is the whole of `--level`."
  - "Derive `ValueEnum` on a `Form` enum in `main.rs` and write `From<Form> for Format`, so the library doesn't depend on clap. `#[arg(short, long, value_enum, default_value_t, env = \"LOGQ_FORMAT\")]` is the rest of `-f`."
  - "One function that takes `lines: impl BufRead` reads a file and standard input both: `io::stdin().lock()` is already a `BufRead`, and a `File` becomes one with `BufReader::new`."
  - "`for (number, line) in lines.lines().enumerate()` numbers from 0, so the message says `number + 1`."
folder: /home/learner/lab/logq
setup: |
  @include shared/logq.sh
  logq_spec
  logq_lib
checks:
  - name: the spec's level example prints the two serious records
    run: sy-run /home/learner/lab/logq -l warn /home/learner/lab/logq-spec/app.jsonl
    expect: |
      2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
      2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
  - name: a where condition with the json format prints the lines as they were read
    run: sy-run /home/learner/lab/logq -w path=/api/items -f json /home/learner/lab/logq-spec/app.jsonl
    expect: |
      {"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
      {"ts":"2026-10-16T08:02:31Z","level":"info","msg":"request done","path":"/api/items","status":200}
  - name: a time range with the count format prints one number
    run: sy-run /home/learner/lab/logq --since 2026-10-16T08:01:00Z --until 2026-10-16T08:02:31Z -f count /home/learner/lab/logq-spec/app.jsonl
    expect: "2"
  - name: standard input is read, and LOGQ_FORMAT is the format's default
    run: |
      cat /home/learner/lab/logq-spec/app.jsonl | sy-run /home/learner/lab/logq -l error
      LOGQ_FORMAT=count sy-run /home/learner/lab/logq /home/learner/lab/logq-spec/app.jsonl
    expect: |
      2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
      6
  - name: a line that is not a record is skipped and the rest are still read
    run: |
      printf 'not json\n\n{"ts":"2026-10-16T08:00:00Z","level":"info","msg":"kept"}\n[1]\n' > /var/tmp/mixed.jsonl
      sy-run /home/learner/lab/logq /var/tmp/mixed.jsonl
    expect: "2026-10-16T08:00:00Z INFO  kept"
  - name: the version and the five options the spec lists
    run: |
      sy-run /home/learner/lab/logq --version
      sy-run /home/learner/lab/logq --help | grep -c -E '^ +(-l, --level <LEVEL>|-w, --where <FIELD=VALUE>|--since <TS>|--until <TS>|-f, --format <FORMAT>)$'
    expect: |
      logq 0.1.0
      5
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/logq
    expect: ok
solution: |
  cd /home/learner/lab/logq
  cargo add clap -F derive,env
  cat > src/main.rs <<'RS'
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
  cargo fmt
  cargo clippy --all-targets -- -D warnings
```
