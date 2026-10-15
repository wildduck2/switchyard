---
id: compile-times
title: "Compile times"
summary: "A Rust program's build time goes mostly to its dependencies, to the code generated for debug info, and to linking. This lesson builds a small CLI on five popular crates, measures where the build's time goes with `cargo build --timings`, and then shortens it four ways: turning off dependency features the program doesn't use, generating less debug info, running `cargo check` instead of a build while editing, and linking with `lld`."
minutes: 40
objectives:
  - "Measure a build with `cargo build --timings`, and read which units take longest and how much of each is code generation"
  - "List a project's dependencies and their enabled features with `cargo tree`, and find out why a crate is in the build with `cargo tree -i`"
  - "Turn off default features a program doesn't need with `default-features = false`, and check what that changes"
  - "Cut debug info in the `dev` profile, for the project and for its dependencies separately, and keep a profile with full debug info for debugging"
  - "Use `cargo check` for quick feedback while editing, and explain why it's faster than `cargo build`"
  - "Link with `lld` instead of the system linker, and confirm which linker made a binary"
sources:
  - title: "The Rust Performance Book: Compile Times"
    url: https://nnethercote.github.io/perf-book/compile-times.html
  - title: "The Rust Performance Book: Build Configuration, Minimizing Compile Times"
    url: https://nnethercote.github.io/perf-book/build-configuration.html#minimizing-compile-times
  - title: "The Cargo Book: Reporting build timings"
    url: https://doc.rust-lang.org/cargo/reference/timings.html
  - title: "The Cargo Book: Optimizing Build Performance"
    url: https://doc.rust-lang.org/cargo/guide/build-performance.html
  - title: "The Cargo Book: Profiles"
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
  - title: "The rustc book: Codegen options, link-self-contained and linker-features"
    url: https://doc.rust-lang.org/rustc/codegen-options/index.html#link-self-contained
  - title: "Rust release notes: 1.90.0"
    url: https://github.com/rust-lang/rust/blob/master/RELEASES.md#version-1900-2025-09-18
resources:
  - title: "Tips for Faster Rust Compile Times"
    url: https://corrode.dev/blog/tips-for-faster-rust-compile-times/
    kind: article
    note: "The Performance Book's pointer for more: a long, regularly updated list of ways to build faster, from caching in CI to splitting crates."
  - title: "cargo-llvm-lines"
    url: https://github.com/dtolnay/cargo-llvm-lines
    kind: tool
    note: "Counts the LLVM IR each function generates, with every copy of a generic function added up: the way to find the generic code that makes a crate slow to compile."
  - title: "mold"
    url: https://github.com/rui314/mold
    kind: tool
    note: "Another fast linker for Linux, often faster than `lld`. It's set up the same way, with `-fuse-ld=mold`."
  - title: "Rust 1.90.0: LLD is now the default linker on x86_64 Linux"
    url: https://blog.rust-lang.org/2025/09/01/rust-lld-on-1.90.0-stable/
    kind: article
    note: "Why the Rust project made the switch, with measurements of the link times it saved."
---
## Waiting for the compiler

The rest of this module was about how fast a program runs. This lesson is about how fast it builds, which decides how long you wait every time you change a line. The Rust Performance Book has a chapter on it, and the Cargo Book a guide, "Optimizing Build Performance", which starts with a warning that applies to every change in this lesson: "be sure to measure these changes against the workflows you actually care about". It names three such workflows:

- "Compiler feedback as you develop (cargo check after making a code change)"
- "Test feedback as you develop (cargo test after making a code change)"
- "CI builds"

A clean build, from nothing, is what CI pays and what you pay after `cargo clean` or a toolchain update. A rebuild after a small change is what you pay all day. They have different costs, and this lesson measures both.

## A small CLI on popular crates

`~/lab/loglines` filters a log file of JSON lines by a regular expression, the way many small tools are written: on a handful of well-known crates.

```console runnable
$ cargo new -q loglines
$ cargo add -q clap --features derive && cargo add -q serde --features derive && cargo add -q serde_json regex chrono
$ sed -n '/dependencies/,$p' Cargo.toml
[dependencies]
chrono = "0.4.45"
clap = { version = "4.6.7", features = ["derive"] }
regex = "1.13.1"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
$ cat src/main.rs
//! Loglines: the entries of a JSON-lines log whose message matches a pattern, with their time.

use chrono::{DateTime, Utc};
use clap::Parser;
use regex::Regex;
use serde::Deserialize;
use std::error::Error;
use std::fs::File;
use std::io::{BufRead, BufReader};

/// Command-line arguments.
#[derive(Parser)]
#[command(about = "Shows the log entries whose message matches a pattern")]
struct Args {
    /// The regular expression to match messages against.
    pattern: String,
    /// The JSON-lines log file.
    file: String,
    /// Show at most this many entries.
    #[arg(short, long, default_value_t = 10)]
    limit: usize,
}

/// One log entry: a line like `{"ts": 1767225600, "level": "warn", "msg": "..."}`.
#[derive(Deserialize)]
struct Entry {
    ts: i64,
    level: String,
    msg: String,
}

fn main() -> Result<(), Box<dyn Error>> {
    let args = Args::parse();
    let pattern = Regex::new(&args.pattern)?;
    let reader = BufReader::new(File::open(&args.file)?);
    let mut shown = 0;
    for line in reader.lines() {
        let entry: Entry = serde_json::from_str(&line?)?;
        if !pattern.is_match(&entry.msg) {
            continue;
        }
        let time: DateTime<Utc> = DateTime::from_timestamp(entry.ts, 0).ok_or("bad timestamp")?;
        println!(
            "{} {:5} {}",
            time.format("%Y-%m-%d %H:%M:%S"),
            entry.level,
            entry.msg
        );
        shown += 1;
        if shown == args.limit {
            break;
        }
    }
    Ok(())
}
$ cat gen.py
# gen.py: writes app.log, 1,000 JSON log entries, 37 seconds apart from the start of 2026
import json

with open('app.log', 'w') as f:
    for i in range(1000):
        level = ['info', 'warn', 'error'][i % 7 % 3]
        msg = ['user logged in', 'disk usage at %d%%' % (60 + i % 40),
               'request timed out after %d ms' % (100 * (i % 30)), 'cache miss for key k%d' % i][i % 4]
        f.write(json.dumps({'ts': 1767225600 + 37 * i, 'level': level, 'msg': msg}) + '\n')
$ python3 gen.py && wc -l app.log && head -n 2 app.log
1000 app.log
{"ts": 1767225600, "level": "info", "msg": "user logged in"}
{"ts": 1767225637, "level": "warn", "msg": "disk usage at 61%"}
```

- `cargo add` adds each dependency to `Cargo.toml` at its newest version. `--features derive` turns on the `derive` feature of `clap` and `serde`, which provides `#[derive(Parser)]` and `#[derive(Deserialize)]`.
  - `clap` parses command-line arguments, and generates `--help` from the struct's doc comments.
  - `serde` and `serde_json` turn each line of JSON into an `Entry`. [[cli-and-io]] uses both in depth.
  - `regex` matches the pattern against each message.
  - `chrono` turns the Unix timestamp `ts` into a date and time, and formats it.
- `Args` is the command line: a pattern, a file, and `--limit`, 10 by default. `Args::parse()` reads it, and exits with an error message if it's wrong.
- `main` reads the file line by line, skips the entries whose `msg` doesn't match, and prints the rest with their time, up to the limit. `DateTime::from_timestamp` returns `None` for a timestamp out of range, and `ok_or` turns that into an error.
- `gen.py` writes `app.log`: 1,000 entries, 37 seconds apart from midnight on 1 January 2026, whose messages cycle through four kinds. `json.dumps` writes each one as a line of JSON.
- `cargo fetch -q` downloads the crates first, so the build times below don't include downloading.

## A clean build

```console runnable
$ cargo build 2>&1 | tail -n 4
   Compiling regex v1.13.1
   Compiling clap v4.6.7
   Compiling loglines v0.1.0 (/home/learner/lab/loglines)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 5.93s
$ cargo build 2>&1 | tail -n 1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ target/debug/loglines 'timed out' app.log --limit 3
2026-01-01 00:01:14 error request timed out after 200 ms
2026-01-01 00:03:42 info  request timed out after 600 ms
2026-01-01 00:06:10 info  request timed out after 1000 ms
$ target/debug/loglines --help
Shows the log entries whose message matches a pattern

Usage: loglines [OPTIONS] <PATTERN> <FILE>

Arguments:
  <PATTERN>  The regular expression to match messages against
  <FILE>     The JSON-lines log file

Options:
  -l, --limit <LIMIT>  Show at most this many entries [default: 10]
  -h, --help           Print help
$ target/debug/loglines --limt 3 'timed out' app.log
error: unexpected argument '--limt' found

  tip: a similar argument exists: '--limit'

Usage: loglines --limit <LIMIT> <PATTERN> <FILE>

For more information, try '--help'.
```

- The first `cargo build` compiles every dependency and then `loglines`. `tail -n 4` keeps the last lines: `Compiling` is printed as each crate starts, and `Finished` gives the profile, `dev`, its settings, `[unoptimized + debuginfo]`, and the time: 5.9 seconds.
- The second `cargo build` has nothing to do, so it takes 0.01 seconds: Cargo checks that nothing changed, and stops.
- `loglines 'timed out' app.log --limit 3` prints the first three entries about timeouts, with their dates. `{:5}` pads the level to 5 characters, so the messages line up.
- `--help` is all generated by `clap` from the doc comments: the about line, the usage, the arguments and the options.
- A mistyped option, `--limt`, is an error, and `clap` adds a tip: `a similar argument exists: '--limit'`. The usage line below it shows the right spelling in place.

## What the build contains

Five dependencies in `Cargo.toml` are more crates in the build, because each has dependencies of its own. `cargo tree` shows them:

```console runnable
$ cargo tree --depth 1
loglines v0.1.0 (/home/learner/lab/loglines)
├── chrono v0.4.45
├── clap v4.6.7
├── regex v1.13.1
├── serde v1.0.229
└── serde_json v1.0.154
$ cargo tree --prefix none -e normal | sed 's/ (\*)$//' | sort -u | wc -l
32
$ cargo tree -e normal -i syn
error: specification `syn` is ambiguous
help: re-run this command with one of the following specifications
  syn@2.0.119
  syn@3.0.9
$ cargo tree -e normal -i syn@3
syn v3.0.9
├── clap_derive v4.6.7 (proc-macro)
│   └── clap v4.6.7
│       └── loglines v0.1.0 (/home/learner/lab/loglines)
└── serde_derive v1.0.229 (proc-macro)
    └── serde v1.0.229
        └── loglines v0.1.0 (/home/learner/lab/loglines)
$ cargo tree -e normal -i syn@2 --target all | head -n 6
syn v2.0.119
├── windows-implement v0.60.2 (proc-macro)
│   └── windows-core v0.62.2
│       └── iana-time-zone v0.1.65
│           └── chrono v0.4.45
│               └── loglines v0.1.0 (/home/learner/lab/loglines)
```

- `cargo tree --depth 1` shows only the direct dependencies, the five from `Cargo.toml`.
- `--prefix none` prints one package per line, without the tree's lines, and `-e normal` keeps only normal dependencies, the ones compiled into the program, not build or dev dependencies. A package used in several places is printed with `(*)` after it each time after the first; `sed` cuts that off, so `sort -u` counts each package once. 32 packages, `loglines` included.
- `cargo tree -i syn` asks for the inverted tree: what depends on `syn`? `-i` takes a package, and there are two `syn`s in `Cargo.lock`, versions 2 and 3, so Cargo asks which.
- `syn@3` is the one compiled here. `syn` parses Rust source code, and procedural macros use it to read the code they're given. Both `clap_derive` and `serde_derive` are procedural macros, `(proc-macro)`, so `syn` is in the build for the two `derive` features.
- `syn@2` turns up only with `--target all`, which includes the dependencies of every platform: `chrono` depends on `iana-time-zone`, which on Windows depends on `windows-core` and through it on `syn` 2. Cargo puts every platform's dependencies in `Cargo.lock`, but only compiles the ones for the platform it's building for, so `syn` 2 is never compiled here.

[[procedural-macros]] covered how `syn` is used to write a derive macro.

## Where the time goes

The Performance Book: "Cargo has a feature that lets you visualize compilation of your program." `--timings` makes the build write a report:

```console runnable
$ cargo clean -q && cargo build --timings 2>&1 | tail -n 2
      Timing report saved to /home/learner/lab/loglines/target/cargo-timings/cargo-timing-20261015T191457314Z-33eccf81eecf53f6.html
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 5.66s
$ ls target/cargo-timings
cargo-timing-20261015T191457314Z-33eccf81eecf53f6.html
cargo-timing.html
$ grep -o -E '<td>(Total units|Max concurrency|Total time):</td><td>[^<]*' target/cargo-timings/cargo-timing.html | sed 's/<[^>]*>//g'
Total units:47
Max concurrency:3 (jobs=2 ncpu=2)
Total time:5.7s
$ cat units.py
# units.py: the slowest units of the last `cargo build --timings`, from the data its HTML report
# draws its charts from: each unit's time in seconds, and the part of it spent in codegen
import json, re

html = open('target/cargo-timings/cargo-timing.html').read()
units = json.loads(re.search(r'const UNIT_DATA = (\[.*?\]);\n', html, re.S).group(1))
print('%-16s %-9s %7s %8s' % ('unit', 'version', 'seconds', 'codegen'))
for u in sorted(units, key=lambda u: -u['duration'])[:10]:
    codegen = dict(u['sections'] or []).get('codegen')
    share = '%.2f' % (codegen['end'] - codegen['start']) if codegen else '-'
    print('%-16s %-9s %7.2f %8s' % (u['name'], u['version'], u['duration'], share))
print('%d units, %.1f seconds in all' % (len(units), sum(u['duration'] for u in units)))
$ python3 units.py
unit             version   seconds  codegen
clap_builder     4.6.7        1.30     0.70
regex-automata   0.4.18       1.24     0.61
syn              3.0.9        1.01     0.37
regex-syntax     0.8.11       0.96     0.45
serde_derive     1.0.229      0.93        -
serde_core       1.0.229      0.60     0.03
aho-corasick     1.1.5        0.57     0.32
clap_derive      4.6.7        0.55        -
chrono           0.4.45       0.49     0.21
loglines         0.1.0        0.49        -
47 units, 10.7 seconds in all
```

- `cargo clean -q` deletes `target`, so the build starts from nothing again, and `cargo build --timings` prints where it saved the report. The Cargo Book: "This writes an HTML report in target/cargo-timings/cargo-timing.html. This also writes a copy of the report to the same directory with a timestamp in the filename, if you want to look at older runs." `ls` shows both.
- The report is a page for a browser. Its first table describes the build, and `grep` and `sed` pull three rows out of it:
  - `Total units: 47`. "A “unit” is a single compiler invocation": one per crate, and two per build script, a crate's `build.rs`, which is compiled, and then run before the crate itself. Several crates here have one, `serde` and `proc-macro2` among them, so there are more units than the 32 packages. The Cargo Book calls those units "custom build", and the report draws them in orange.
  - `Max concurrency: 3 (jobs=2 ncpu=2)`. Cargo found 2 CPUs, `ncpu=2`, and so allowed 2 jobs at once, its default being one per CPU: the sandbox may use the time of 2 CPUs, and Cargo noticed. Yet up to 3 units were running at the same moment. The Cargo Book: "In some cases, build pipelining allows units to start when their dependencies are performing code generation." A crate that depends on another only needs its metadata, the description of its types and functions, which is ready before its machine code is.
  - `Total time: 5.7s`, the build from start to finish.
- The report's charts are drawn from data in the page itself, a JavaScript array named `UNIT_DATA` with an entry per unit. `units.py` finds it with a regular expression, reads it with `json.loads`, and prints the ten longest units, with the time each spent in code generation, its `codegen` section, when the report has one.
- The longest units are `clap_builder`, the library behind `clap`, `regex-automata` and `regex-syntax`, the engine and the parser behind `regex`, and `syn` with the two derive macros, `serde_derive` and `clap_derive`, which need it. `loglines` itself takes 0.49 seconds.
- About half the time of most crates is codegen: turning the compiled code into machine code. The Cargo Book: "The “codegen” times are highlighted in a lavender color." The derive macros and `loglines` show `-`: the report doesn't split those up.
- The 47 units add up to 10.7 seconds, and the build took 5.7: two at a time, with some waiting for their dependencies to finish.

In the browser, the report draws each unit as a bar on a timeline, with lines to the units that were waiting for it. The Cargo Book lists what to look for in it:

- "Look for slow dependencies."
- "Check if they have features that you may wish to consider disabling."
- "Consider trying to remove the dependency completely."
- "Look for a crate being built multiple times with different versions. Try to remove the older versions from the dependency graph."
- "Split large crates into smaller pieces."
- "If there are a large number of crates bottlenecked on a single crate, focus your attention on improving that one crate to improve parallelism."

## The release build

```console runnable
$ cargo build --release 2>&1 | tail -n 1
    Finished `release` profile [optimized] target(s) in 10.87s
$ ls -l target/debug/loglines target/release/loglines | awk '{print $5, $9}'
32857856 target/debug/loglines
3436216 target/release/loglines
```

- The `release` profile optimizes, so it builds every crate again, and takes 10.9 seconds, nearly twice as long.
- The `dev` binary is 32,857,856 bytes and the `release` binary 3,436,216: most of the `dev` binary is debug info, which `release` leaves out.

## Features

A crate's features turn parts of it on and off, and most crates turn some on by default. `cargo tree` prints the features each package is built with when given a format:

```console runnable
$ cargo tree -f '{p} {f}' --depth 1
loglines v0.1.0 (/home/learner/lab/loglines) 
├── chrono v0.4.45 alloc,clock,default,iana-time-zone,js-sys,now,oldtime,std,wasm-bindgen,wasmbind,winapi,windows-link
├── clap v4.6.7 color,default,derive,error-context,help,std,suggestions,usage
├── regex v1.13.1 default,perf,perf-backtrack,perf-cache,perf-dfa,perf-inline,perf-literal,perf-onepass,std,unicode,unicode-age,unicode-bool,unicode-case,unicode-gencat,unicode-perl,unicode-script,unicode-segment
├── serde v1.0.229 default,derive,serde_derive,std
└── serde_json v1.0.154 default,std
$ target/debug/loglines 'timed out' app.log > before.txt; target/debug/loglines --help > help-before.txt; cargo tree --prefix none -e normal | sed 's/ (\*)$//' | sort -u > crates-before.txt
$ cargo add -q chrono --no-default-features --features alloc && cargo add -q regex --no-default-features --features std && cargo add -q clap --no-default-features --features std,derive,help,usage,error-context
$ sed -n '/dependencies/,$p' Cargo.toml
[dependencies]
chrono = { version = "0.4.45", default-features = false, features = ["alloc"] }
clap = { version = "4.6.7", features = ["derive", "error-context", "help", "std", "usage"], default-features = false }
regex = { version = "1.13.1", default-features = false, features = ["std"] }
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
$ cargo tree -f '{p} {f}' --depth 1
loglines v0.1.0 (/home/learner/lab/loglines) 
├── chrono v0.4.45 alloc
├── clap v4.6.7 derive,error-context,help,std,usage
├── regex v1.13.1 std
├── serde v1.0.229 default,derive,serde_derive,std
└── serde_json v1.0.154 default,std
$ cargo tree --prefix none -e normal | sed 's/ (\*)$//' | sort -u > crates-after.txt; wc -l < crates-after.txt; comm -23 crates-before.txt crates-after.txt
23
aho-corasick v1.1.5
anstream v1.0.0
anstyle-parse v1.0.0
anstyle-query v1.1.5
colorchoice v1.0.5
iana-time-zone v0.1.65
is_terminal_polyfill v1.70.2
strsim v0.11.1
utf8parse v0.2.2
```

- `-f '{p} {f}'` prints each package, `{p}`, followed by its enabled features, `{f}`.
- `chrono` has `default` on, and with it `clock`, which reads the system's time zone through `iana-time-zone`, plus support for `wasm-bindgen` and `winapi`, used only on WebAssembly and Windows. `loglines` only formats a timestamp in UTC.
- `clap` has `color`, for colored help and errors, and `suggestions`, for "did you mean" hints, on top of what parsing needs.
- `regex` has `perf`, a set of optimizations for matching fast, and `unicode`, the Unicode tables behind classes like `\p{Greek}`, and behind `\w`, `\d` and `\s`, which match beyond ASCII by default.

Before changing anything, the first command saves the program's output, its help and its list of crates, to compare against.

`cargo add --no-default-features` sets `default-features = false` for a dependency, and `--features` lists the ones to keep:

- `chrono` keeps only `alloc`, which `format` needs to build its output.
- `regex` keeps only `std`. Without `perf` it matches more slowly, which won't show on 1,000 lines. Without `unicode`, a pattern that needs the tables no longer compiles, as the next section shows.
- `clap` keeps `std`, `derive`, `help`, `usage` and `error-context`, the ones that make the help text and the error messages, and loses `color` and `suggestions`.

`cargo tree` confirms each package's features. Now 23 packages are left, and `comm -23` lists the 9 that are gone: lines only in the first file. `aho-corasick` came with `regex`'s `perf`, `iana-time-zone` with `chrono`'s `clock`, `strsim` with `clap`'s `suggestions`, and the other six with `color`.

## What the trim saved, and cost

```console runnable
$ cargo clean -q && cargo build 2>&1 | tail -n 1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 4.81s
$ cargo build --release 2>&1 | tail -n 1
    Finished `release` profile [optimized] target(s) in 8.58s
$ target/debug/loglines 'timed out' app.log | cmp - before.txt && target/debug/loglines --help | cmp - help-before.txt && echo same
same
$ target/debug/loglines --limt 3 'timed out' app.log
error: unexpected argument '--limt' found

  tip: to pass '--limt' as a value, use '-- --limt'

Usage: loglines [OPTIONS] <PATTERN> <FILE>

For more information, try '--help'.
$ target/debug/loglines '\w+ out' app.log --limit 1
Error: Syntax(
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
regex parse error:
    \w+ out
    ^^
error: Unicode-aware Perl class not found (make sure the unicode-perl feature is enabled)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
)
$ target/debug/loglines '(?-u)\w+ out' app.log --limit 1
2026-01-01 00:01:14 error request timed out after 200 ms
```

- The clean `dev` build went from 5.9 to 4.8 seconds, and the `release` build from 10.9 to 8.6.
- `cmp - before.txt` compares the new output, from stdin, `-`, with the saved one, and prints nothing if they're the same. Both the output and the help are unchanged, so `echo` runs.
- One cost: the mistyped `--limt` no longer gets `a similar argument exists: '--limit'`. That was `suggestions`, and with it went `strsim`, which measures how alike two words are. Now `clap` only explains how to pass `--limt` as a value, after `--`.
- Another: `\w+ out` is now an error when `Regex::new` compiles it, `Unicode-aware Perl class not found`, and `?` returns it from `main`, which prints it with `Debug`, hence `Syntax(`. A user's pattern that worked yesterday fails today. `(?-u)` at the start turns off Unicode mode for the pattern, so `\w` means only the ASCII letters, digits and `_`, which need no tables, and the pattern works again.

Whether a hint or a pattern is worth its crates is for each program to decide; neither change showed up in the output that was compared. The Cargo Book warns about exactly this: "features may also be used for desired behavior or performance changes which may not always be obvious from compiling or testing."

## Less debug info

The `dev` profile builds with full debug info, `debug = true`, so that a debugger can show every variable. That's a lot of data for the compiler to generate and the linker to copy:

```console runnable
$ du -sh target/debug && ls -l target/debug/loglines | awk '{print $5}'
179M	target/debug
25385280
$ touch src/main.rs && cargo build -v 2>&1 | grep -o -E -- '--crate-name loglines|-C debuginfo=[^ ]+|-C strip=[^ ]+'
--crate-name loglines
-C debuginfo=2
$ printf '\n[profile.dev]\ndebug = "line-tables-only"\n\n[profile.dev.package."*"]\ndebug = false\n\n[profile.debugging]\ninherits = "dev"\ndebug = true\n' >> Cargo.toml && sed -n '/profile.dev/,$p' Cargo.toml
[profile.dev]
debug = "line-tables-only"

[profile.dev.package."*"]
debug = false

[profile.debugging]
inherits = "dev"
debug = true
$ cargo clean -q && cargo build -v 2>&1 | grep -E 'Running .*--crate-name (regex|loglines) ' | grep -o -E -- '--crate-name [a-z_]+|-C debuginfo=[^ ]+|-C strip=[^ ]+'
--crate-name regex
-C strip=debuginfo
--crate-name loglines
-C debuginfo=line-tables-only
$ cargo clean -q && cargo build 2>&1 | tail -n 1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 3.98s
$ du -sh target/debug && ls -l target/debug/loglines | awk '{print $5}'
95M	target/debug
10013680
$ cargo build --profile debugging -v 2>&1 | grep -E 'Running .*--crate-name loglines ' | grep -o -E -- '-C debuginfo=[^ ]+' && ls target
-C debuginfo=2
CACHEDIR.TAG
debug
debugging
```

- `du -sh target/debug` measures what the trimmed `dev` build left on disk: 179 MB, and a 25,385,280-byte binary.
- `cargo build -v` prints the full command for each `rustc` it runs. After `touch`, only `loglines` is rebuilt, and its command has `-C debuginfo=2`: full debug info.
- The Cargo Book's "Optimizing Build Performance" recommends three profile settings, which `printf` adds to `Cargo.toml`:
  - `[profile.dev]` with `debug = "line-tables-only"`: the project's own code gets only the tables that map machine code back to source lines, which is what a panic's backtrace needs to show file and line numbers.
  - `[profile.dev.package."*"]` with `debug = false`: the settings in this section apply to every dependency, and not to the project's own packages. Dependencies get no debug info at all.
  - `[profile.debugging]`, a new profile that `inherits = "dev"` and sets `debug = true` again, for when you do want a debugger: `cargo build --profile debugging`.
- After a clean build with `-v`, the two commands show the result: `regex` is built with `-C strip=debuginfo`, which Cargo adds when a package gets no debug info, and `loglines` with `-C debuginfo=line-tables-only`.
- The clean build went from 4.8 to 4.0 seconds, `target/debug` from 179 MB to 95 MB, and the binary from 25 MB to 10 MB.
- `--profile debugging` builds `loglines` with `-C debuginfo=2` again, into a directory of its own, `target/debugging`, so switching between the two profiles never rebuilds either.

The Cargo Book lists what it costs: "Requires a full rebuild to have a high-quality debugger experience". And because `debugging` inherits `dev`'s `package."*"` setting too, dependencies still have no debug info in it, so a debugger can't step into them.

## Check instead of build

The edit-compile loop is mostly rebuilds of your own crate. `cargo check` runs the compiler only as far as finding errors: it type-checks and borrow-checks, but generates no machine code and links nothing:

```console runnable
$ cargo check -q
$ sed -i 's/Show at most this many entries./Show at most this many matching entries./' src/main.rs && cargo check 2>&1 | tail -n 1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
$ cargo build 2>&1 | tail -n 1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.25s
$ sed -i 's/Show at most this many matching entries./Show at most this many entries./' src/main.rs && cargo build 2>&1 | tail -n 1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.25s
```

- The first `cargo check -q` checks every dependency once: `check` keeps its results apart from `build`'s, in the same `target/debug`.
- `sed -i` changes the doc comment of `--limit`, a change `clap` would show in the help. `cargo check` takes 0.03 seconds to check `loglines` again.
- `cargo build` after the same change takes 0.25 seconds: the codegen and the link that `check` skips. Changing it back costs another 0.25.

Editors run `cargo check`, or `cargo clippy`, on every save for the same reason: rust-analyzer does it by default. Run `cargo build` or `cargo test` when you need to run something.

## A faster linker

The Performance Book: "A big part of compile time is actually linking time, particularly when rebuilding a program after a small change." The Rust 1.90 release notes: "Use `lld` by default on `x86_64-unknown-linux-gnu`". The sandbox is an `aarch64` machine, which isn't that target:

```console runnable
$ readelf -p .comment target/debug/loglines

String dump of section '.comment':
  [     0]  GCC: (Ubuntu 15.2.0-16ubuntu1) 15.2.0
  [    26]  rustc version 1.99.0 (b940084d7 2026-09-28)
  [    52]  clang version 23.1.0git

$ ls $(rustc --print sysroot)/lib/rustlib/aarch64-unknown-linux-gnu/bin/gcc-ld
ld.lld
ld64.lld
lld-link
wasm-ld
$ mkdir -p .cargo && printf '[target.aarch64-unknown-linux-gnu]\nrustflags = ["-C", "link-arg=-fuse-ld=lld", "-C", "link-arg=-B%s/lib/rustlib/aarch64-unknown-linux-gnu/bin/gcc-ld"]\n' "$(rustc --print sysroot)" > .cargo/config.toml && cat .cargo/config.toml
[target.aarch64-unknown-linux-gnu]
rustflags = ["-C", "link-arg=-fuse-ld=lld", "-C", "link-arg=-B/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/bin/gcc-ld"]
$ cargo build 2>&1 | tail -n 1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 3.59s
$ readelf -p .comment target/debug/loglines

String dump of section '.comment':
  [     1]  rustc version 1.99.0 (b940084d7 2026-09-28)
  [    2d]  clang version 23.1.0git
  [    45]  GCC: (Ubuntu 15.2.0-16ubuntu1) 15.2.0
  [    6b]  Linker: LLD 23.1.1 (/checkout/src/llvm-project/llvm 1b9c0d5ff9bbe7634aead059efe6b11a7eeba145)

$ for i in 1 2 3; do touch src/main.rs; cargo build 2>&1 | tail -n 1; done
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
$ mv .cargo/config.toml /var/tmp/lld.toml && cargo build -q && for i in 1 2 3; do touch src/main.rs; cargo build 2>&1 | tail -n 1; done
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.23s
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.21s
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.22s
$ mv /var/tmp/lld.toml .cargo/config.toml && cargo build -q && target/debug/loglines 'timed out' app.log | cmp - before.txt && echo same
same
```

- `readelf -p .comment` prints the `.comment` section of the binary, where each tool that made it can leave a note. Here GCC, rustc and clang left notes, but there's no `Linker:` line: `cc` linked it with the system's GNU linker, `ld`.
- Rust ships `lld` itself, as `rust-lld`. The `gcc-ld` directory in the toolchain has a wrapper named `ld.lld` that runs it.
- `.cargo/config.toml` sets options for Cargo in this project. `[target.aarch64-unknown-linux-gnu]` applies to builds for this machine's target, and `rustflags` adds two arguments to every `rustc` command:
  - `-C link-arg=-fuse-ld=lld` tells `cc` to link with a linker named `ld.lld` instead of `ld`.
  - `-C link-arg=-B...` tells `cc` to look for programs in the `gcc-ld` directory first, where it finds the wrapper. The rustc book says x86_64 Linux does the same: "rustc will try to use the self-contained linker by passing a -B /path/to/sysroot/ link argument to the driver to find rust-lld in the sysroot".
  - `$(rustc --print sysroot)` was filled in when the file was written, so the file holds the full path.
  - rustc has flags of its own for this, `-C linker-features=+lld` and `-C link-self-contained=+linker`, but the rustc book says they're stable "only on the x86_64-unknown-linux-gnu target", where they're already the default. Elsewhere, the two link arguments do the same by hand.
  - Without the `-B`, `cc` looks for `ld.lld` among the system's programs, finds none, and the link fails: `collect2: fatal error: cannot find 'ld'`.
- Changing `rustflags` rebuilds everything, since every crate's command changed, which takes 3.6 seconds here.
- Now `.comment` has `Linker: LLD 23.1.1`.
- Three rebuilds after `touch` take 0.07 to 0.08 seconds each.
- Moving the config away, and building once to get back to the system linker, gives 0.21 to 0.23 seconds for the same rebuilds: with `lld`, the whole rebuild is about three times faster.
- With the config back, the output is still the same.

The Performance Book: "Unlike the other options in this chapter, there are no trade-offs to choosing another linker. As long as the linker works correctly for your program, which is likely to be true unless you are doing unusual things, an alternative linker can be dramatically faster without any downsides." On x86_64 Linux, Rust 1.90 and later already use `lld`, so there's nothing to set up there.

## The whole way

| Step | Clean `dev` build | Rebuild after a change |
|---|---|---|
| Start | 5.9 s | |
| Fewer features | 4.8 s | |
| Less debug info | 4.0 s | 0.25 s |
| `cargo check` | | 0.03 s |
| `lld` | | 0.07 s |

Each saving is small in seconds on a program this size, and grows with the program: a project with 300 dependencies pays the same price per crate, and a large binary takes much longer to link.

## Other causes

The Performance Book's Compile Times chapter covers two causes inside the code itself, which need tools from outside this sandbox, or a nightly compiler, to measure:

- Macros. "Some macros generate a lot of code. That code then takes time to compile." `cargo expand`, which the tooling module used, shows what a macro expands to.
- Generic functions. Each set of types a generic function is used with gets its own copy compiled, "instantiated dozens or even hundreds of times in large programs." `cargo llvm-lines` counts how much LLVM IR each function generates. The fix the book shows, from `std::fs::read`, moves the code that doesn't depend on the type parameter into an inner, non-generic function, so that it's compiled once. [[generics-and-traits]] covered monomorphization, which is why each use makes a copy.

## Summary

- Measure first. `cargo build --timings` writes an HTML report of every unit's time and how they overlapped, and the Cargo Book lists what to look for in it.
- `cargo tree` lists what's in the build, `-f '{p} {f}'` adds each package's features, and `-i` shows why a package is there.
- `default-features = false` with only the features you use builds fewer crates and less code. Compare the program's output and behavior before and after, since a feature can change behavior that no test covers.
- In the `dev` profile, `debug = "line-tables-only"` for your code and `debug = false` for dependencies make builds faster and `target` smaller. Keep a profile that inherits `dev` with `debug = true`, for debugging.
- `cargo check` gives the compiler's errors without codegen or linking, in a fraction of the time of a build.
- Link with `lld`, or `mold`, where the platform's linker is slow. Rust already does on x86_64 Linux. `readelf -p .comment` says which linker made a binary.
## Check yourself

```quiz
id: timings-report
question: "`cargo build --timings` reported `Total time: 5.7s`, and the 47 units added up to 10.7 seconds. How can the units take longer than the build?"
options:
  - text: "Units run at the same time: Cargo allowed 2 jobs, and pipelining let a crate start while a dependency was still generating code"
    correct: true
  - text: "The report counts each unit twice, once for checking and once for codegen"
    why: "Each unit has one duration. Codegen is a section inside it, shown in lavender, not a second unit."
  - text: "Cargo includes the time spent downloading crates"
    why: "`cargo fetch` had downloaded them before the build. The units are compiler invocations, and build scripts being run."
explain: "`Max concurrency: 3 (jobs=2 ncpu=2)`: up to 3 units were in progress at once. Units that overlap count their time in full, so their sum is longer than the build."
```

```quiz
id: tree-invert
question: "`cargo tree -e normal -i syn@2 --target all` showed `syn` 2 under `windows-implement`, `windows-core`, `iana-time-zone` and `chrono`. Why was `syn` 2 never compiled on the sandbox?"
options:
  - text: "That chain is a Windows-only dependency: Cargo lists every platform's dependencies in `Cargo.lock`, but only compiles the ones for the target it builds for"
    correct: true
  - text: "Cargo compiles only the newest version of a crate, so `syn` 3 replaced it"
    why: "Cargo does compile two versions of a crate when both are needed. `syn` 2 was just not needed on Linux."
  - text: "`--target all` makes up dependencies for platforms that don't exist"
    why: "They're real dependencies, of the Windows build. Without `--target all`, `cargo tree` shows only this machine's target, where `syn` 2 isn't there."
explain: "Without `@2`, `cargo tree -i syn` stopped at `specification syn is ambiguous`, since `Cargo.lock` has both. `syn` 3 is the one compiled here, for `clap_derive` and `serde_derive`."
```

```quiz
id: feature-cost
question: "`regex` was trimmed to `default-features = false, features = [\"std\"]`, and the lesson's output stayed the same. What did a user lose?"
options:
  - text: "Patterns that use Unicode classes: `\\w+ out` became an error, `Unicode-aware Perl class not found`"
    correct: true
  - text: "Nothing: features only change how fast a crate compiles"
    why: "Features turn code on and off. Without `unicode`, `regex` has no tables for `\\w`, and the pattern can't be compiled."
  - text: "Case-insensitive matching with `(?i)`"
    why: "Not tested here, and not the loss the lesson found. The lost behavior was the Perl classes `\\w`, `\\d` and `\\s` in Unicode mode."
explain: "`(?-u)\\w+ out` works, because `\\w` then means only the ASCII letters, digits and `_`. The Cargo Book's warning: features can change behavior in ways \"which may not always be obvious from compiling or testing.\""
```

```quiz
id: package-star
question: "What does `[profile.dev.package.\"*\"]` with `debug = false` change?"
options:
  - text: "Every dependency is built without debug info, and the project's own packages keep the setting from `[profile.dev]`"
    correct: true
  - text: "Every package, the project included, is built without debug info"
    why: "`\"*\"` matches packages that aren't members of the workspace. `loglines` was still built with `-C debuginfo=line-tables-only`."
  - text: "It removes debug info from the finished binary after linking"
    why: "It changes how each dependency is compiled: `regex` got `-C strip=debuginfo` and no `-C debuginfo` at all."
explain: "With both settings, the clean build went from 4.8 to 4.0 seconds, `target/debug` from 179 MB to 95 MB, and the binary from 25 MB to 10 MB."
```

```quiz
id: debugging-profile
question: "After the change, how do you get full debug info back, for a session in a debugger?"
options:
  - text: "`cargo build --profile debugging`, a custom profile that `inherits = \"dev\"` and sets `debug = true`"
    correct: true
  - text: "`cargo build --release`"
    why: "`release` optimizes and leaves debug info out by default. Optimized code is also harder to follow in a debugger."
  - text: "Delete the settings from `Cargo.toml` while debugging, and add them back after"
    why: "That works, but every switch rebuilds everything into the same `target/debug`. A profile of its own builds into `target/debugging`, so both stay built."
explain: "`--profile debugging` built `loglines` with `-C debuginfo=2`. It inherits the `package.\"*\"` setting too, so dependencies still have none: the Cargo Book's trade-off is a full rebuild for \"a high-quality debugger experience\"."
```

```quiz
id: check-vs-build
question: "After the same one-line edit, `cargo check` took 0.03 seconds and `cargo build` 0.25. What does `check` skip?"
options:
  - text: "Generating machine code and linking: it stops once the code is type-checked and borrow-checked"
    correct: true
  - text: "The borrow checker"
    why: "`cargo check` reports every error `cargo build` would, borrow errors included. It skips what comes after: codegen and the link."
  - text: "Checking the dependencies"
    why: "It checks them once, as the first `cargo check -q` did. After that, both commands only recompile `loglines`."
explain: "That's why editors run `cargo check` or `cargo clippy` on every save. Build when you need a binary to run or test."
```

```quiz
id: linker
question: "On the aarch64 sandbox, which `rustflags` made Cargo link with `lld`?"
options:
  - text: "`-C link-arg=-fuse-ld=lld` and `-C link-arg=-B<sysroot>/lib/rustlib/aarch64-unknown-linux-gnu/bin/gcc-ld`"
    correct: true
  - text: "`-C link-arg=-fuse-ld=lld` alone"
    why: "`cc` then looks for an `ld.lld` among the system's programs, and there's none: `collect2: fatal error: cannot find 'ld'`. The `-B` points it at Rust's own wrapper."
  - text: "None: Rust 1.90 and later link with `lld` on every Linux target"
    why: "Only on `x86_64-unknown-linux-gnu`. On aarch64, `.comment` had no `Linker:` line until the config was added."
explain: "`readelf -p .comment` then showed `Linker: LLD 23.1.1`, and a rebuild after `touch` took 0.07 to 0.08 seconds instead of 0.21 to 0.23."
```
## Practice

```task
id: trim
title: Trim a dice roller's dependencies
goal: |
  `~/lab/dice` rolls dice with a seeded random number generator, and prints how often each total came up, as JSON. It has four dependencies, `clap`, `rand`, `serde` and `serde_json`, and its build has 35 crates. Turn off the features it doesn't use, until the build has at most 20:

  - `dice` behaves exactly as before: the same JSON for the same arguments, the same `--help`, and the same error message for a bad value, like `--rolls lots`.
  - `cargo tree --prefix none -e normal | sed 's/ (\*)$//' | sort -u | wc -l` prints 20 or less.
hints:
  - "`cargo tree -f '{p} {f}' --depth 1` lists the features each dependency is built with. For each one, look for what in `src/main.rs` needs it. Save the output of `dice --help`, `dice --rolls lots` and a roll or two first, to compare with `cmp`."
  - "`clap` needs `std` and `derive`, and the features that write the help and the error messages: `help`, `usage` and `error-context`, as in the lesson. `SmallRng` and `SeedableRng` need none of `rand`'s default features."
  - "`serde_json`'s `preserve_order` keeps the keys of a `serde_json::Map` in the order they were added. `dice` never builds one: it serializes a struct, whose fields always come out in order, and a `BTreeMap`, which is sorted. `cargo add` only adds features, so delete `preserve_order` from `Cargo.toml` by hand."
folder: /home/learner/lab/dice
setup: |
  if [ ! -e /home/learner/lab/dice/Cargo.toml ]; then
    mkdir -p /home/learner/lab/dice/src
    cd /home/learner/lab/dice
    printf '[package]\nname = "dice"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nclap = { version = "4.6.7", features = ["derive"] }\nrand = "0.10.3"\nserde = { version = "1.0.229", features = ["derive"] }\nserde_json = { version = "1.0.154", features = ["preserve_order"] }\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! Dice: rolls dice with a seeded generator, and prints how often each total came up, as JSON.

  use clap::Parser;
  use rand::rngs::SmallRng;
  use rand::{RngExt, SeedableRng};
  use serde::Serialize;
  use std::collections::BTreeMap;

  /// Command-line arguments.
  #[derive(Parser)]
  #[command(about = "Rolls dice and counts how often each total comes up")]
  struct Args {
      /// How many dice to roll at a time.
      #[arg(short, long, default_value_t = 2)]
      dice: u32,
      /// How many times to roll them.
      #[arg(short, long, default_value_t = 1000)]
      rolls: u32,
      /// The seed for the random numbers: the same seed gives the same rolls.
      #[arg(short, long, default_value_t = 1)]
      seed: u64,
  }

  /// What the rolls came to.
  #[derive(Serialize)]
  struct Summary {
      dice: u32,
      rolls: u32,
      mean: f64,
      /// How many times each total came up.
      counts: BTreeMap<u32, u32>,
  }

  fn main() {
      let args = Args::parse();
      let mut rng = SmallRng::seed_from_u64(args.seed);
      let mut counts = BTreeMap::new();
      let mut sum = 0u64;
      for _ in 0..args.rolls {
          let total: u32 = (0..args.dice).map(|_| rng.random_range(1..=6)).sum();
          *counts.entry(total).or_insert(0) += 1;
          sum += u64::from(total);
      }
      let summary = Summary {
          dice: args.dice,
          rolls: args.rolls,
          mean: sum as f64 / f64::from(args.rolls),
          counts,
      };
      let json = serde_json::to_string_pretty(&summary).expect("a summary is always valid JSON");
      println!("{json}");
  }
  RS
  fi
checks:
  - name: dice behaves the same
    run: |
      rm -rf /var/tmp/dice-probe && mkdir -p /var/tmp/dice-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/dice /var/tmp/dice-probe/
      cd /var/tmp/dice-probe/dice
      log=$(cargo build --offline -q --target-dir /var/tmp/dice-target 2>&1) || { echo "dice doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      D=/var/tmp/dice-target/debug/dice
      bad=""
      [ "$($D --seed 7 --rolls 1000 2>&1 | md5sum | cut -c1-32)" = "e6b672e17ef7b8fec615def1691d8497" ] || bad="$bad --seed 7 --rolls 1000;"
      [ "$($D -d 3 -r 500 -s 42 2>&1 | md5sum | cut -c1-32)" = "54c02eec9f2c7d7616b7abc5b5ba4755" ] || bad="$bad -d 3 -r 500 -s 42;"
      [ "$($D --help 2>&1 | md5sum | cut -c1-32)" = "7eb61a33beafc767732fe0370dab3ffc" ] || bad="$bad --help;"
      [ "$($D --rolls lots 2>&1 | md5sum | cut -c1-32)" = "68ced90d0f8ad0ba463a45dc31aae17c" ] || bad="$bad --rolls lots;"
      if [ -z "$bad" ]; then echo "dice: same"; else echo "dice: different output for:$bad"; fi
    expect: "dice: same"
    timeout: 300
  - name: The build has at most 20 crates
    run: |
      rm -rf /var/tmp/dice-probe && mkdir -p /var/tmp/dice-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/dice /var/tmp/dice-probe/
      cd /var/tmp/dice-probe/dice
      tree=$(cargo tree --offline --prefix none -e normal 2>&1) || { echo "cargo tree fails: $(printf '%s\n' "$tree" | grep -m 1 -E '^error')"; exit 0; }
      n=$(printf '%s\n' "$tree" | sed 's/ (\*)$//' | sort -u | wc -l)
      if [ "$n" -le 20 ]; then echo "crates: 20 or fewer"; else echo "crates: $n"; fi
    expect: "crates: 20 or fewer"
    timeout: 120
solution: |
  cd /home/learner/lab/dice
  D=target/debug/dice
  cargo build -q && { $D --seed 7; $D --help; $D --rolls lots 2>&1; } > before.txt
  cargo tree -f '{p} {f}' --depth 1
  cargo add clap --no-default-features --features std,derive,help,usage,error-context
  cargo add rand --no-default-features
  sed -i 's/^serde_json = .*/serde_json = "1.0.154"/' Cargo.toml
  cargo build -q && { $D --seed 7; $D --help; $D --rolls lots 2>&1; } | cmp - before.txt && echo same
  cargo tree --prefix none -e normal | sed 's/ (\*)$//' | sort -u | wc -l
```

```task
id: devloop
title: Set up a fast edit-compile loop
goal: |
  `~/lab/tally` counts the lines of a file that match a regular expression: `tally PATTERN FILE`. You're about to spend a day changing it, so set it up for fast rebuilds, the way the lesson did for `loglines`:

  - `cargo build` gives `tally`'s own code only line tables for debug info, and its dependencies none.
  - `cargo build --profile debugging` gives `tally` full debug info.
  - Builds link with `lld`: `readelf -p .comment` on the binary shows `Linker: LLD`.
  - `tally` still prints the same counts.
hints:
  - "`cargo build -v` prints the `rustc` command for each crate it compiles; look for `-C debuginfo=` in the ones for `tally` and for `regex`. `cargo clean` first, or only `tally` is compiled again."
  - "Three sections in `Cargo.toml`: `[profile.dev]` for the project, `[profile.dev.package.\"*\"]` for every dependency, and `[profile.debugging]`, which `inherits` from `dev`."
  - "In `.cargo/config.toml`, `rustflags` for `[target.aarch64-unknown-linux-gnu]`: `link-arg=-fuse-ld=lld`, and `link-arg=-B` with the toolchain's `gcc-ld` directory, under `rustc --print sysroot`. Without the `-B`, `cc` finds no `ld.lld` and the link fails with `collect2: fatal error: cannot find 'ld'`."
folder: /home/learner/lab/tally
setup: |
  if [ ! -e /home/learner/lab/tally/Cargo.toml ]; then
    mkdir -p /home/learner/lab/tally/src
    cd /home/learner/lab/tally
    printf '[package]\nname = "tally"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nregex = "1.13.1"\n' > Cargo.toml
    python3 - <<'PY'
  paths = ['/', '/login', '/cart', '/search', '/api/items', '/api/orders']
  with open('access.log', 'w') as f:
      for i in range(5000):
          status = 500 if i % 97 == 0 else 404 if i % 13 == 0 else 200
          f.write('%s %s %d %dms\n' % ('POST' if i % 5 == 0 else 'GET', paths[i * 7 % 6], status, 3 + i * 31 % 400))
  PY
    cat > src/main.rs <<'RS'
  //! Tally: counts the lines of a file that match a regular expression.

  use regex::Regex;
  use std::env;
  use std::error::Error;
  use std::fs;

  fn main() -> Result<(), Box<dyn Error>> {
      let args: Vec<String> = env::args().collect();
      let [_, pattern, file] = &args[..] else {
          return Err("usage: tally PATTERN FILE".into());
      };
      let re = Regex::new(pattern)?;
      let text = fs::read_to_string(file)?;
      let matching = text.lines().filter(|line| re.is_match(line)).count();
      println!("{matching} of {} lines match", text.lines().count());
      Ok(())
  }
  RS
  fi
checks:
  - name: "dev: line tables for tally, no debug info for dependencies"
    run: |
      rm -rf /var/tmp/tally-probe /var/tmp/tally-dev && mkdir -p /var/tmp/tally-probe
      rsync -a --exclude target --exclude .git --exclude access.log /home/learner/lab/tally /var/tmp/tally-probe/
      cd /var/tmp/tally-probe/tally
      out=$(cargo build --offline -v --target-dir /var/tmp/tally-dev 2>&1) || { echo "tally doesn't build: $(printf '%s\n' "$out" | grep -m 1 -E '^error|fatal error')"; exit 0; }
      t=$(printf '%s\n' "$out" | grep -E 'Running .*--crate-name tally ' | grep -o -E -- '-C debuginfo=[^ ]+' | head -n 1)
      r=$(printf '%s\n' "$out" | grep -E 'Running .*--crate-name regex ' | grep -o -E -- '-C debuginfo=[^ ]+' | head -n 1)
      if [ "$t" = "-C debuginfo=line-tables-only" ] && [ -z "$r" ]; then echo "tally: line tables; regex: no debug info"; else echo "tally: ${t:-no debug info}; regex: ${r:-no debug info}"; fi
    expect: "tally: line tables; regex: no debug info"
    timeout: 300
  - name: "--profile debugging: full debug info for tally"
    run: |
      rm -rf /var/tmp/tally-probe /var/tmp/tally-dbg && mkdir -p /var/tmp/tally-probe
      rsync -a --exclude target --exclude .git --exclude access.log /home/learner/lab/tally /var/tmp/tally-probe/
      cd /var/tmp/tally-probe/tally
      out=$(cargo build --offline -v --profile debugging --target-dir /var/tmp/tally-dbg 2>&1) || { echo "cargo build --profile debugging fails: $(printf '%s\n' "$out" | grep -m 1 -E '^error|fatal error')"; exit 0; }
      t=$(printf '%s\n' "$out" | grep -E 'Running .*--crate-name tally ' | grep -o -E -- '-C debuginfo=[^ ]+' | head -n 1)
      if [ "$t" = "-C debuginfo=2" ]; then echo "debugging: full debug info"; else echo "debugging: tally gets ${t:-no debug info}"; fi
    expect: "debugging: full debug info"
    timeout: 300
  - name: It links with lld
    run: |
      rm -rf /var/tmp/tally-probe && mkdir -p /var/tmp/tally-probe
      rsync -a --exclude target --exclude .git --exclude access.log /home/learner/lab/tally /var/tmp/tally-probe/
      cd /var/tmp/tally-probe/tally
      log=$(cargo build --offline -q --target-dir /var/tmp/tally-dev 2>&1) || { echo "tally doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error|fatal error')"; exit 0; }
      if readelf -p .comment /var/tmp/tally-dev/debug/tally 2>/dev/null | grep -q 'Linker: LLD'; then echo "linker: LLD"; else echo "linker: not LLD, no Linker: line in .comment"; fi
    expect: "linker: LLD"
    timeout: 300
  - name: The counts are the same
    run: |
      rm -rf /var/tmp/tally-probe && mkdir -p /var/tmp/tally-probe
      rsync -a --exclude target --exclude .git --exclude access.log /home/learner/lab/tally /var/tmp/tally-probe/
      cd /var/tmp/tally-probe/tally
      log=$(cargo build --offline -q --target-dir /var/tmp/tally-dev 2>&1) || { echo "tally doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error|fatal error')"; exit 0; }
      T=/var/tmp/tally-dev/debug/tally
      L=/home/learner/lab/tally/access.log
      sum=$({ $T ' 5[0-9][0-9] ' $L; $T '^POST /api/' $L; $T '[0-9]{3}ms$' $L; } 2>&1 | md5sum | cut -c1-32)
      if [ "$sum" = "9978a7d944f8214815f780e521604928" ]; then echo "counts: same"; else echo "counts: different: $($T ' 5[0-9][0-9] ' $L 2>&1 | head -n 1 | cut -c1-100)"; fi
    expect: "counts: same"
    timeout: 300
solution: |
  cd /home/learner/lab/tally
  printf '\n[profile.dev]\ndebug = "line-tables-only"\n\n[profile.dev.package."*"]\ndebug = false\n\n[profile.debugging]\ninherits = "dev"\ndebug = true\n' >> Cargo.toml
  mkdir -p .cargo
  printf '[target.aarch64-unknown-linux-gnu]\nrustflags = ["-C", "link-arg=-fuse-ld=lld", "-C", "link-arg=-B%s/lib/rustlib/aarch64-unknown-linux-gnu/bin/gcc-ld"]\n' "$(rustc --print sysroot)" > .cargo/config.toml
  cargo clean -q && cargo build -v 2>&1 | grep -E 'Running .*--crate-name (tally|regex) ' | grep -o -E -- '--crate-name [a-z_]+|-C debuginfo=[^ ]+|-C strip=[^ ]+'
  cargo build -v --profile debugging 2>&1 | grep -E 'Running .*--crate-name tally ' | grep -o -E -- '-C debuginfo=[^ ]+'
  readelf -p .comment target/debug/tally | grep Linker
  target/debug/tally ' 5[0-9][0-9] ' access.log
```
