---
id: the-regex-crate
title: "The regex crate"
summary: "Regular expressions are the first tool most people reach for when text has to become data, and Rust's `regex` crate is an unusually good one: no backtracking, linear time on every input, and named captures that come back with their byte offsets. This lesson uses it to turn a line of a text log into the fields `logq` filters on — compiling each pattern once, matching many patterns in one pass, and escaping text somebody typed — and then shows the two sentences it cannot match, whatever you write."
minutes: 50
objectives:
  - "Add `regex` and read what `cargo add` says about its features"
  - "Capture by number, by name and in verbose mode, and take the byte offsets of a match"
  - "Walk every match in a line with `captures_iter`, and rewrite them with `replace_all`"
  - "Compile a pattern once with `LazyLock`, and measure what compiling in a loop costs"
  - "Say which two features this crate refuses, and what refusing them guarantees"
  - "Escape text somebody typed before it becomes part of a pattern"
  - "Say what a regular expression cannot match at all, and why that is a property of the language rather than of the crate"
sources:
  - title: "regex, the crate page"
    url: https://docs.rs/regex/1.13.1/regex/
  - title: "regex, Struct regex::Regex"
    url: https://docs.rs/regex/1.13.1/regex/struct.Regex.html
  - title: "regex, Struct regex::Captures"
    url: https://docs.rs/regex/1.13.1/regex/struct.Captures.html
  - title: "regex, Struct regex::RegexSet"
    url: https://docs.rs/regex/1.13.1/regex/struct.RegexSet.html
  - title: "regex, Function regex::escape"
    url: https://docs.rs/regex/1.13.1/regex/fn.escape.html
  - title: "regex, the syntax"
    url: https://docs.rs/regex/1.13.1/regex/#syntax
  - title: "std, LazyLock"
    url: https://doc.rust-lang.org/std/sync/struct.LazyLock.html
resources:
  - title: "regex, Performance"
    url: https://docs.rs/regex/1.13.1/regex/#performance
    kind: docs
    note: "What the crate guarantees and what it does not, including why one compiled `Regex` shared between threads is the right shape."
  - title: "Russ Cox, Regular Expression Matching Can Be Simple And Fast"
    url: https://swtch.com/~rsc/regexp/regexp1.html
    kind: article
    note: "Why the engine in this crate answers in microseconds where a backtracking one takes longer than the universe has existed."
  - title: "regex-lite, the crate page"
    url: https://docs.rs/regex-lite/0.1.9/regex_lite/
    kind: docs
    note: "The same API with a fraction of the compile time and none of the Unicode tables, for when a binary's size matters more than its speed."
---

## The tool everybody reaches for

The first lesson cut a line into tokens with a loop and a cursor. Most people, faced with the same job, reach for a regular expression instead, and for a great many jobs they are right to: a pattern is one line where a lexer is fifty, and pulling three fields out of a log line is exactly the kind of job a pattern is for.

Rust's `regex` crate is also an unusually good one, for a reason worth knowing before the first pattern: it is not a backtracking engine. The ones in Perl, Python, Java and JavaScript try an alternative, and if it fails, go back and try another, which makes some patterns take time that doubles with every character of input. This crate compiles the pattern into an automaton and runs it once over the input, so the time it takes is the length of the input times the size of the pattern, always. That guarantee is what you pay for with the two features at the end of this lesson, which it does not have.

```console runnable
$ cargo new logline
    Creating binary (application) `logline` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add regex
    Updating crates.io index
      Adding regex v1.13.1 to dependencies
             Features:
             + perf
             + perf-backtrack
             + perf-cache
             + perf-dfa
             + perf-inline
             + perf-literal
             + perf-onepass
             + std
             + unicode
             + unicode-age
             + unicode-bool
             + unicode-case
             + unicode-gencat
             + unicode-perl
             + unicode-script
             + unicode-segment
             - logging
             - pattern
             - perf-dfa-full
             - unstable
             - use_std
    Updating crates.io index
     Locking 5 packages to highest Rust 1.99.0 compatible versions
$ cat Cargo.toml
[package]
name = "logline"
version = "0.1.0"
edition = "2024"

[dependencies]
regex = "1.13.1"
$ cargo tree --depth 1
logline v0.1.0 (/home/learner/lab/logline)
└── regex v1.13.1
```

One dependency, and `cargo add` printing the feature flags it turned on. The `unicode-*` ones are the character tables that make `\w` mean a word character in any script rather than in ASCII, and the `perf-*` ones are the optimisations — the literal prefilters, the one-pass engine, the lazy DFA. They are on by default and they are most of the crate's compile time, which is what `regex-lite` in the resources is for.

## One pattern, two pieces

The `--where FIELD=VALUE` of `[[capstone-cli]]`, as a pattern:

```console runnable
$ cat src/main.rs
//! logline: the first regular expression, over the values of --where.
use regex::Regex;

fn main() {
    let re = Regex::new(r"^([A-Za-z_][A-Za-z0-9_.]*)=(.*)$").unwrap();
    for arg in ["level=error", "service.name=api", "=error", "level"] {
        match re.captures(arg) {
            Some(c) => println!("{arg:<17} field {:?} value {:?}", &c[1], &c[2]),
            None => println!("{arg:<17} not a condition"),
        }
    }
}
$ cargo run -q
level=error       field "level" value "error"
service.name=api  field "service.name" value "api"
=error            not a condition
level             not a condition
```

`Regex::new` compiles the pattern and gives back a `Result`, because a pattern is a little program and it can be wrong. `r"..."` is a raw string, which is how every pattern in Rust should be written: a `\S` inside an ordinary string would have to be `\\S`, and the day you forget is the day the pattern silently means something else.

`captures` runs the pattern and gives back `Option<Captures>` — the groups, or nothing when the pattern did not match. `&c[1]` and `&c[2]` are the two parenthesised groups, indexed from 1 because group 0 is the whole match. Indexing panics for a group that did not take part, which is why the groups that might not participate are read with `c.get(n)` instead.

Two things in that pattern are worth saying out loud. `^` and `$` anchor it to the ends of the string, and without them `=error` would match `=error` inside something larger. And `(.*)` is greedy: it takes everything to the end, which is what a value should be, so that `msg=the disk is full` is one field with spaces in it rather than a field and some rubbish.

## Names instead of numbers

Three groups is the limit of what anybody should count. The crate names them:

```console runnable
$ cat src/main.rs
//! logline: the parts of a log line, by name.
use regex::Regex;

fn main() {
    let line = "2026-10-17T06:03:40Z ERROR api the disk is full";
    let re = Regex::new(
        r"(?x)
        ^(?<ts>\S+)
        \s+(?<level>[A-Z]+)
        \s+(?<service>\S+)
        \s+(?<msg>.*)$",
    )
    .unwrap();
    let Some(c) = re.captures(line) else {
        println!("that is not a log line");
        return;
    };
    println!("ts      {}", &c["ts"]);
    println!("level   {}", &c["level"]);
    println!("service {}", &c["service"]);
    println!("msg     {}", &c["msg"]);
    let m = c.name("level").unwrap();
    println!("the level is bytes {}..{} of the line", m.start(), m.end());
}
$ cargo run -q
ts      2026-10-17T06:03:40Z
level   ERROR
service api
msg     the disk is full
the level is bytes 21..26 of the line
```

`(?<ts>...)` is a named group, and `&c["ts"]` reads it. `(?x)` at the front is verbose mode: whitespace in the pattern is ignored and `#` starts a comment, which is what makes a four-field pattern readable on four lines. It is the single most useful flag in the crate, and almost nobody uses it.

`c.name("level")` gives back a `Match` rather than a string, and a `Match` knows `start()` and `end()` — byte offsets into the line, the same kind of number the first lesson's spans were made of. That is the quiet thing a regex engine does for you: it reports where, not only whether, and an error message that wants to point at the input can use it.

## Everything that matches

A line's fixed shape is one match. The `key=value` pairs scattered through its message are many:

```console runnable
$ cat src/main.rs
//! logline: every key=value in a message, and where it is.
use regex::Regex;

fn main() {
    let msg = "the disk is full bytes=900 path=/var/log device=sda1";
    let re = Regex::new(r"(?<key>[a-z_]+)=(?<value>\S+)").unwrap();
    for c in re.captures_iter(msg) {
        let whole = c.get(0).unwrap();
        println!(
            "{:>2}..{:<2} {} is {}",
            whole.start(),
            whole.end(),
            &c["key"],
            &c["value"]
        );
    }
    println!("{} pairs", re.find_iter(msg).count());
    println!("without them: {:?}", re.replace_all(msg, "").trim());
}
$ cargo run -q
17..26 bytes is 900
27..40 path is /var/log
41..52 device is sda1
3 pairs
without them: "the disk is full"
```

`captures_iter` walks every non-overlapping match from left to right, and `c.get(0)` is the whole of each one, with the offsets to prove where it was. `find_iter` is the same walk when the groups do not matter, giving `Match`es rather than `Captures`, and it is faster for exactly that reason. `replace_all` rewrites every match — with the empty string here, which leaves the message with its pairs taken out, and that is how the program at the end of this lesson separates a message from the fields buried in it.

## Compile once

Compiling a pattern is the expensive part of using one, and it is the part people put inside the loop:

```console runnable
$ cat src/main.rs
//! logline: what compiling a pattern costs, and where to do it.
use regex::Regex;
use std::sync::LazyLock;
use std::time::Instant;

static PAIR: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[a-z_]+=\S+").unwrap());

fn main() {
    let msg = "bytes=900 path=/var/log device=sda1";
    let start = Instant::now();
    let mut n = 0;
    for _ in 0..10_000 {
        let re = Regex::new(r"[a-z_]+=\S+").unwrap();
        n += re.find_iter(msg).count();
    }
    println!("compiled every time: {n} matches in {:?}", start.elapsed());
    let start = Instant::now();
    let mut n = 0;
    for _ in 0..10_000 {
        n += PAIR.find_iter(msg).count();
    }
    println!("compiled once:       {n} matches in {:?}", start.elapsed());
}
$ cargo run -q
compiled every time: 30000 matches in 5.413770128s
compiled once:       30000 matches in 48.816375ms
```

Ten thousand lines, three pairs in each: five and a half seconds when the pattern is compiled every time, and a twentieth of a second when it is compiled once. The same matching work, a hundred times the cost, and nothing about the code looks wrong.

`LazyLock<Regex>` in a `static` is the fix, and since Rust 1.80 it is in the standard library, where it used to be `once_cell::sync::Lazy`. The closure runs the first time the static is touched, and every touch after that is a pointer. `Regex` is `Send` and `Sync`, so one of them in a static is shared by every thread without a lock, which is the shape a service wants.

## What this crate will not do

Two things that a pattern in another language can say, and one this one can:

```console runnable
$ cat src/main.rs
//! logline: two patterns this crate does not have, and one it does.
use regex::Regex;

fn main() {
    for pattern in [r"level(?= = error)", r"(\w+) \1", r"level|error"] {
        match Regex::new(pattern) {
            Ok(_) => println!("{pattern} compiles"),
            Err(e) => println!("{pattern}\n{e}"),
        }
    }
}
$ cargo run -q
level(?= = error)
regex parse error:
    level(?= = error)
         ^^^
error: look-around, including look-ahead and look-behind, is not supported
(\w+) \1
regex parse error:
    (\w+) \1
          ^^
error: backreferences are not supported
level|error compiles
```

Look-around — `(?=...)`, `(?!...)` and their backwards forms — and backreferences, where `\1` means whatever group 1 matched, are both refused at compile time with a message that names them. They are not missing because nobody got to them. They are the two features that make an engine backtrack, and an engine that backtracks is an engine whose worst case is exponential.

## And what that buys

The pattern below is the textbook example of that worst case, and this crate does not notice:

```console runnable
$ cat src/main.rs
//! logline: the pattern that eats a backtracking engine alive.
use regex::Regex;
use std::time::Instant;

fn main() {
    let re = Regex::new(r"^(a+)+b$").unwrap();
    let input = "a".repeat(40);
    let start = Instant::now();
    let found = re.is_match(&input);
    println!(
        "40 a's and no b: {found}, answered in {:?}",
        start.elapsed()
    );
}
$ cargo run -q
40 a's and no b: false, answered in 57.833µs
```

`^(a+)+b$` against forty `a`s and no `b` is the input that makes a backtracking engine try every way of splitting the `a`s between the two loops — more than a trillion of them — which in Python or Java is minutes to hours. Here it is microseconds, because the automaton does not care how the match could have been divided, only whether a path through it exists.

That is not an academic matter. A pattern from a configuration file, or a pattern built from something a user typed, is a place where somebody else chooses the input; the name for what happens next in a backtracking engine is a denial of service, and whole frameworks have been taken down by one. With this crate it is a pattern that takes a little longer to compile.

## Many patterns at once

When the question is which of several patterns a line matches, compiling them separately and trying each is the obvious way and the slow one:

```console runnable
$ cat src/main.rs
//! logline: many patterns against one line, in one pass.
use regex::RegexSet;

fn main() {
    let set = RegexSet::new([r"\bdisk\b", r"\bfull\b", r"[0-9]{3,}"]).unwrap();
    for line in ["the disk is full", "bytes=900", "all quiet"] {
        let which: Vec<usize> = set.matches(line).into_iter().collect();
        println!("{line:<18} matched by {which:?}");
    }
}
$ cargo run -q
the disk is full   matched by [0, 1]
bytes=900          matched by [2]
all quiet          matched by []
```

A `RegexSet` compiles them into one automaton and answers for all of them in a single pass over the line, giving back the indexes that matched. It cannot tell you where each one matched — for that you go back to the individual patterns — but for routing a line to a handler, or for counting how many lines mention a disk, one pass is the whole point.

## Text as a pattern

The moment a pattern contains something a person typed, it has the same shape of problem as SQL built with `format!`:

```console runnable
$ cat src/main.rs
//! logline: text somebody typed, used as a pattern.
use regex::Regex;

fn main() {
    let typed = "the disk (sda1) is full.";
    println!("{}", regex::escape(typed));
    let re = Regex::new(&format!("^{}$", regex::escape(typed))).unwrap();
    println!("{}", re.is_match(typed));
    println!("{}", re.is_match("the disk (sda2) is full?"));
}
$ cargo run -q
the disk \(sda1\) is full\.
true
false
```

`regex::escape` puts a backslash in front of everything that means something in a pattern, so the text matches itself and nothing else. Without it, a message containing `(sda1)` is a group, a `.` is any character, and a `*` after something is a repetition — or, if the user is unlucky rather than malicious, a pattern that does not compile at all and a program that panics on an `unwrap`.

## Where it stops

Everything above is the case for regular expressions. Here is the case against:

```console runnable
$ cat src/main.rs
//! logline: one pair of parentheses, and then two.
use regex::Regex;

fn main() {
    let re = Regex::new(r"^\(([^()]*)\)$").unwrap();
    for input in ["(level = error)", "((level = error) and (bytes > 500))"] {
        match re.captures(input) {
            Some(c) => println!("{input}\n  inside: {}", &c[1]),
            None => println!("{input}\n  no match"),
        }
    }
}
$ cargo run -q
(level = error)
  inside: level = error
((level = error) and (bytes > 500))
  no match
```

One pair of parentheses matches. Two do not, and no amount of work on that pattern will make them. Matching nested parentheses needs counting how many are open, and a regular expression has no memory to count with — that is what the word regular means, and it is a property of the language of patterns rather than a gap in this crate. The crate's own documentation says the same thing in one line: it does not support matching arbitrarily nested structures.

So the filter language of this module — `(level = error or level = warn) and bytes > 500` — is out of reach, and it is out of reach for every regular expression anybody will ever write. What regular expressions are for is the flat part of the job: a line's fixed shape, a field's `key=value`, a number inside a message. That is the job the program below does, and when the module needs a tree again, the next lesson builds one out of small parsers instead.

## The program

```console runnable
$ cat src/main.rs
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
$ cargo run -q -- '2026-10-17T06:03:40Z ERROR api the disk is full bytes=900 device=sda1'
bytes=900
device=sda1
level=error
msg=the disk is full
service=api
ts=2026-10-17T06:03:40Z
$ cargo run -q -- '2026-10-17T06:03:41Z WARN db slow query ms=1200'
level=warn
ms=1200
msg=slow query
service=db
ts=2026-10-17T06:03:41Z
$ cargo run -q -- 'nonsense'
that is not a log line
$ cargo run -q -- 'yesterday OOPS api path="/var/log/syslog 2" could not open'
level=oops
msg=2" could not open
path="/var/log/syslog
service=api
ts=yesterday
```

`LINE` and `PAIR` are the two patterns, each compiled once in a `static`. `fields` runs the first one and gives up when it does not match — a line that is not a line is `None` rather than a half-filled map. Then it reads the three fixed fields, lowercases the level so that `ERROR` and `error` are the same field value, walks the pairs in the message with `captures_iter`, and puts what is left after `replace_all` in as `msg`.

The last run is the lesson's honest ending. `yesterday` is not a timestamp and the pattern took it anyway, because `\S+` means any run of non-space characters and a timestamp is a run of non-space characters. And `path="/var/log/syslog 2"` came apart in the middle, because `\S+` stops at the space inside the quotes and nothing in `PAIR` knows a quote from any other character. Both are the normal way a regular expression is wrong: not a failure, an answer that is almost right. Both are this lesson's tasks.

```quiz
id: why-no-backreferences
question: "`regex` refuses look-around and backreferences. Why?"
options:
  - text: "They are the features that make an engine backtrack, and backtracking is what makes the worst case exponential"
    correct: true
  - text: "They are hard to implement in Rust without unsafe code"
    correct: false
  - text: "They are rarely used, so they were left out to keep compile times down"
    correct: false
  - text: "They are supported, but only in `RegexSet`"
    correct: false
explain: "The crate's promise is time proportional to the length of the input times the size of the pattern, on every input. A backreference asks the engine to remember what a group matched and try again when the guess was wrong, which is exactly the behaviour that promise rules out."
```

```quiz
id: compile-where
question: "A service matches the same pattern against every request. Where does `Regex::new` belong?"
options:
  - text: "In a `static LazyLock<Regex>`, compiled on first use and shared by every thread"
    correct: true
  - text: "At the top of the handler, so each request gets a fresh one"
    correct: false
  - text: "In the request struct, so the pattern can be built from the request"
    correct: false
  - text: "Anywhere: `Regex::new` caches compiled patterns internally"
    correct: false
explain: "Compiling is the expensive part — about a hundred times the cost of the matching in the measurement above — and nothing caches it for you. `Regex` is `Send` and `Sync`, so one compiled pattern in a static serves every thread with no lock at all."
```

```quiz
id: what-regex-cannot-match
question: "Which of these is beyond a regular expression, whatever the crate?"
options:
  - text: "Parentheses nested to any depth, because matching them needs counting"
    correct: true
  - text: "A line with a Unicode character in it"
    correct: false
  - text: "A pattern with more than nine capture groups"
    correct: false
  - text: "Text that is not valid UTF-8"
    correct: false
explain: "A regular expression has a fixed amount of memory — the state it is in — and arbitrary nesting needs as much memory as the input is deep. Unicode is fine, groups are not limited to nine, and `regex::bytes` matches input that is not UTF-8."
```

```quiz
id: regex-escape
question: "A pattern is built from text a person typed. What has to happen to that text first, and what is the analogy?"
options:
  - text: "`regex::escape`, which backslashes everything that means something in a pattern — the same shape of problem as SQL built with `format!` rather than bound parameters"
    correct: true
  - text: "Nothing: a pattern built from text can only ever match that text"
    correct: false
  - text: "It has to be wrapped in a group, so the operators inside it apply only to it"
    correct: false
  - text: "It has to be length-checked, which is all a pattern can be wrong about"
    correct: false
explain: "Without the escape, a message containing `(sda1)` is a group and a `.` is any character. With it, the text matches itself and nothing else."
```

```quiz
id: regex-set
question: "A program needs to know which of twelve patterns a line matches. What does `RegexSet` do that twelve compiled patterns do not?"
options:
  - text: "Answers for all of them in a single pass over the line, giving back the indexes that matched — and it cannot say where each one matched"
    correct: true
  - text: "Compiles faster, and matches at the same speed as twelve patterns tried in turn"
    correct: false
  - text: "Returns the captures of every pattern that matched, in one call"
    correct: false
  - text: "Tries the patterns in order and stops at the first that matches"
    correct: false
explain: "For the positions you go back to the individual pattern, which is cheap because the set has already told you which one to run."
```

```quiz
id: a-match-is-not-a-check
question: "The line pattern has `(?<ts>\\S+)` for the timestamp, and the word `yesterday` goes into the `ts` field with no complaint. What does that say?"
options:
  - text: "That a pattern that matches is not a pattern that validates: `\\S+` means any run of non-space characters, and the field it fills is only as well-defined as the pattern that describes it"
    correct: true
  - text: "That the crate falls back to a loose match when a strict one fails"
    correct: false
  - text: "That named groups are not type-checked, while numbered ones are"
    correct: false
  - text: "That the line was malformed and the pattern should have refused it"
    correct: false
explain: "Tightening the pattern is one answer and parsing the value afterwards is the other. What is not an answer is assuming a field is a timestamp because a pattern put it in a group called ts."
```

```task
id: quoted-values
title: "A value with a space in it"
goal: |
  `logline` splits `path="/var/log/syslog 2"` in the middle, because a pair's value is `\S+`. Teach `PAIR` about quoted values.

  - A value may be a quoted string, and the quotes are not part of the value: `path="/var/log/syslog 2"` is the field `path` with the value `/var/log/syslog 2`.
  - An unquoted value still works, and still stops at the first space.
  - Either way the whole pair, quotes and all, is taken out of `msg`.
hints:
  - "An alternation inside the value's place: a quoted branch and a bare one, as two named groups."
  - "`(?:...)` is a group that does not capture, which is what the alternation itself wants to be."
  - "Only one of the two branches takes part in a match, so read them with `c.name(..)` rather than by indexing, and take whichever is `Some`."
folder: /home/learner/lab/logline
setup: |
  @include shared/lib.sh
  logline_pkg quoted 'd{4}'
checks:
  - name: a quoted value keeps its space
    run: |
      @include shared/lib.sh
      fresh_logline || exit 0
      $b '2026-10-17T06:03:40Z ERROR api could not open path="/var/log/syslog 2" bytes=900'
    expect: |
      bytes=900
      level=error
      msg=could not open
      path=/var/log/syslog 2
      service=api
      ts=2026-10-17T06:03:40Z
    timeout: 300
  - name: the plain line is as it was
    run: |
      @include shared/lib.sh
      fresh_logline || exit 0
      $b '2026-10-17T06:03:41Z WARN db slow query ms=1200'
      $b 'nonsense'
    expect: |
      level=warn
      ms=1200
      msg=slow query
      service=db
      ts=2026-10-17T06:03:41Z
      that is not a log line
    timeout: 300
solution: |
  cd /home/learner/lab/logline
  cat > src/main.rs <<'RS'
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

  /// A key=value pair inside the message, the value either quoted or bare.
  static PAIR: LazyLock<Regex> = LazyLock::new(|| {
      Regex::new(
          r#"(?x)
          (?<key>[a-z_][a-z0-9_]*)
          =
          (?: " (?<quoted>[^"]*) " | (?<bare>\S+) )"#,
      )
      .unwrap()
  });

  /// Every field of one line, or nothing if it is not a line.
  fn fields(line: &str) -> Option<BTreeMap<String, String>> {
      let c = LINE.captures(line)?;
      let mut out = BTreeMap::new();
      out.insert("ts".to_string(), c["ts"].to_string());
      out.insert("level".to_string(), c["level"].to_lowercase());
      out.insert("service".to_string(), c["service"].to_string());
      let msg = c.name("msg").unwrap().as_str();
      for p in PAIR.captures_iter(msg) {
          let value = p.name("quoted").or_else(|| p.name("bare")).unwrap();
          out.insert(p["key"].to_string(), value.as_str().to_string());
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
  cargo build -q
```

```task
id: a-real-timestamp
title: "A timestamp that is a timestamp"
goal: |
  `yesterday OOPS api could not open` is not a log line, and `logline` reads it as one. Make the `ts` group a timestamp rather than anything without a space in it.

  - A timestamp is four digits, a dash, two digits, a dash, two digits, a `T`, two digits, a colon, two digits, a colon, two digits, and a `Z`.
  - A line whose first field is not one of those is not a log line.
  - The lines that were right before are still right.
hints:
  - "`\\d{4}-\\d{2}-\\d{2}` is the date, and the same shape with colons is the time."
  - "Verbose mode ignores whitespace in the pattern, so the timestamp can be written with spaces between its parts if that reads better."
  - "Nothing else in the program changes: `fields` already gives back `None` when `LINE` does not match."
folder: /home/learner/lab/logline
setup: |
  @include shared/lib.sh
  logline_pkg quoted 'd{4}'
checks:
  - name: a word is not a timestamp
    run: |
      @include shared/lib.sh
      fresh_logline || exit 0
      $b 'yesterday OOPS api could not open'
      $b '2026-10-17 ERROR api the disk is full'
      $b '2026-10-17T06:03:40Z ERROR api the disk is full bytes=900'
    expect: |
      that is not a log line
      that is not a log line
      bytes=900
      level=error
      msg=the disk is full
      service=api
      ts=2026-10-17T06:03:40Z
    timeout: 300
solution: |
  cd /home/learner/lab/logline
  cat > src/main.rs <<'RS'
  //! logline: one line of a text log, turned into the fields logq filters on.
  use regex::Regex;
  use std::collections::BTreeMap;
  use std::sync::LazyLock;

  /// The fixed shape of a line: a timestamp, a level, a service, and the message.
  static LINE: LazyLock<Regex> = LazyLock::new(|| {
      Regex::new(
          r"(?x)
          ^(?<ts> \d{4}-\d{2}-\d{2} T \d{2}:\d{2}:\d{2} Z )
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
  cargo build -q
```
