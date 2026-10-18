---
id: serde
title: "Serde"
summary: "Serde turns Rust types into JSON, TOML and other formats, and back, through two traits that its derive macros implement for you. This lesson prints each of serde's four ways of writing an enum, gives `sweep find` a `--json` that writes a JSON object per line, first by deriving `Serialize` on the type it has and then on a type made for the output, which handles paths that aren't UTF-8, and reads named rules from a TOML file into types that turn every mistake in the file into an error that says where it is."
minutes: 55
objectives:
  - "Say what `Serialize` and `Deserialize` do, and where serde's data model sits between a type and a format"
  - "Pick an enum representation: externally, internally or adjacently tagged, or untagged, and say what each writes"
  - "Write JSON Lines through a `Write` with `serde_json::to_writer`, keeping a broken pipe a broken pipe"
  - "Make a type for a program's output, with names and shapes chosen with `rename_all` and `skip_serializing_if`"
  - "Read a TOML file into types with `deny_unknown_fields`, `default`, `rename_all` and `try_from`, and report its mistakes with the line they're on"
sources:
  - title: "Serde data model"
    url: https://serde.rs/data-model.html
  - title: "Serde: Using derive"
    url: https://serde.rs/derive.html
  - title: "Serde: Enum representations"
    url: https://serde.rs/enum-representations.html
  - title: "Serde: Container attributes"
    url: https://serde.rs/container-attrs.html
  - title: "Serde: Field attributes"
    url: https://serde.rs/field-attrs.html
  - title: "serde_json"
    url: https://docs.rs/serde_json/latest/serde_json/
  - title: "toml"
    url: https://docs.rs/toml/latest/toml/
resources:
  - title: "Command Line Applications in Rust: Communicating with machines"
    url: https://rust-cli.github.io/book/in-depth/machine-communication.html
    kind: guide
    note: "The CLI book on output for other programs: why JSON, one JSON document per line, and ripgrep's `--json`, which writes its paths as `{\"text\":…}` objects, as `sweep` does."
  - title: "jq manual"
    url: https://jqlang.org/manual/
    kind: reference
    note: "The filters this lesson runs on `sweep`'s JSON Lines, like `select` and object construction, and the rest of jq."
---
## Types in, text out

So far `sweep` prints for people: paths, one per line, and tables of counts. Another program can read those lines, but it has to know their layout, and it can't tell a size from part of a name. This lesson gives `sweep` output for programs, in JSON, and input from a file of named rules, in TOML, both through serde. It starts from `~/lab/sweep` as lesson 3 left it, with both practice tasks done: `-z` applies to `--from`, and `stats` takes `-o FILE`. If you skipped them, their solutions are in lesson 3's practice tasks. In a new terminal, define the alias again, make lesson 2's mess again with its script, and go to `~/lab/sweep`, where this lesson's commands run:

```sh
$ alias sweep='cargo run -q --manifest-path ~/lab/sweep/Cargo.toml --'
$ sh ~/lab/mess.sh
$ cd ~/lab/sweep
```

One command near the middle uses lesson 3's `~/lab/big`, the directory of 20000 empty files. If it's gone, make it again with the command from lesson 3.

Serde is a framework, not a format. It has two traits: `Serialize`, for a type that can be written out, and `Deserialize`, for one that can be read in. The formats are other crates, like `serde_json` and `toml`, and they never see your types. Between the two is serde's data model, which the docs describe as "The Serde data model is the API by which data structures and data formats interact. You can think of it as Serde's type system." A type's `Serialize` describes its value in the data model's terms: a struct with these fields, a sequence of these elements, a string. The format turns that description into its own syntax: a JSON object, a TOML table. The docs count the model's types: "These are a way of mapping every Rust data structure into one of 29 possible types." So a type that implements `Serialize` once can be written as JSON, TOML, or any format with a serde crate, and a format crate works with every type that implements the traits.

## Adding serde

Nobody writes those impls by hand for an ordinary struct. Serde's derive macros write them, and they're behind a feature of the `serde` crate, `derive`. `serde_json` is the JSON format:

```console runnable
$ cargo add serde --features derive
    Updating crates.io index
      Adding serde v1.0.229 to dependencies
             Features:
             + derive
             + serde_derive
             + std
             - alloc
             - rc
             - unstable
    Updating crates.io index
     Locking 3 packages to highest Rust 1.99.0 compatible versions
      Adding serde v1.0.229
      Adding serde_core v1.0.229
      Adding serde_derive v1.0.229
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
     Locking 4 packages to highest Rust 1.99.0 compatible versions
      Adding itoa v1.0.18
      Adding memchr v2.8.3
      Adding serde_json v1.0.154
      Adding zmij v1.0.23
```

- `--features derive` adds `features = ["derive"]` to the dependency. The list under it shows each feature of the crate: `+` is on, and `-` is available but off. `derive` turns on `serde_derive`, the crate with the macros, and `std` is on by default.
- `Locking 3 packages` is cargo writing `Cargo.lock`: `serde`, `serde_core`, which has the traits that `serde` re-exports, and `serde_derive`. Cargo picks the newest versions that the installed Rust, 1.99.0, can build.
- `serde_json` brings three crates of its own: `itoa` and `zmij` write integers and floating-point numbers as text, fast, and `memchr` searches bytes, for the parser.

## Four ways to write an enum

A struct has one obvious JSON form, an object with a key for each field. An enum doesn't: the output has to say which variant it is, and serde has four ways to do it. This example, `examples/enums.rs`, defines the same enum four times, with the same three variants: a struct variant, a newtype variant holding a string, and a unit variant. Each copy has a different attribute, and `main` prints all three variants of each as JSON. Write it, then run it:

```console runnable
$ cat examples/enums.rs
//! Serializes the same three events with each of serde's four representations of an enum, and
//! prints the JSON.

use serde::Serialize;

/// The default: externally tagged, the variant's name around its content.
#[derive(Serialize)]
enum External {
    Moved {
        from: &'static str,
        to: &'static str,
    },
    Deleted(&'static str),
    Skipped,
}

/// Internally tagged: the variant's name in a field, beside the content's own fields.
#[derive(Serialize)]
#[serde(tag = "event")]
enum Internal {
    Moved {
        from: &'static str,
        to: &'static str,
    },
    Deleted(&'static str),
    Skipped,
}

/// Adjacently tagged: the variant's name in one field, and its content in another.
#[derive(Serialize)]
#[serde(tag = "event", content = "data")]
enum Adjacent {
    Moved {
        from: &'static str,
        to: &'static str,
    },
    Deleted(&'static str),
    Skipped,
}

/// Untagged: the content alone, with nothing to say which variant it was.
#[derive(Serialize)]
#[serde(untagged)]
enum Untagged {
    Moved {
        from: &'static str,
        to: &'static str,
    },
    Deleted(&'static str),
    Skipped,
}

fn main() {
    show(
        "external",
        &[
            External::Moved {
                from: "a.log",
                to: "trash/a.log",
            },
            External::Deleted("b.log"),
            External::Skipped,
        ],
    );
    show(
        "internal",
        &[
            Internal::Moved {
                from: "a.log",
                to: "trash/a.log",
            },
            Internal::Deleted("b.log"),
            Internal::Skipped,
        ],
    );
    show(
        "adjacent",
        &[
            Adjacent::Moved {
                from: "a.log",
                to: "trash/a.log",
            },
            Adjacent::Deleted("b.log"),
            Adjacent::Skipped,
        ],
    );
    show(
        "untagged",
        &[
            Untagged::Moved {
                from: "a.log",
                to: "trash/a.log",
            },
            Untagged::Deleted("b.log"),
            Untagged::Skipped,
        ],
    );
}

/// Prints each value as JSON, or the error serde returned for it.
fn show<T: Serialize>(name: &str, values: &[T]) {
    for value in values {
        match serde_json::to_string(value) {
            Ok(json) => println!("{name:<9} {json}"),
            Err(e) => println!("{name:<9} error: {e}"),
        }
    }
}
$ cargo run -q --example enums
external  {"Moved":{"from":"a.log","to":"trash/a.log"}}
external  {"Deleted":"b.log"}
external  "Skipped"
internal  {"event":"Moved","from":"a.log","to":"trash/a.log"}
internal  error: cannot serialize tagged newtype variant Internal::Deleted containing a string
internal  {"event":"Skipped"}
adjacent  {"event":"Moved","data":{"from":"a.log","to":"trash/a.log"}}
adjacent  {"event":"Deleted","data":"b.log"}
adjacent  {"event":"Skipped"}
untagged  {"from":"a.log","to":"trash/a.log"}
untagged  "b.log"
untagged  null
```

- `#[derive(Serialize)]` implements `Serialize` for each enum. `show` takes a slice of any type that implements it, `T: Serialize`, and `serde_json::to_string` writes each value to a `String` of JSON, which is a `Result`, since serializing can fail. Each line is the name of the representation, then the JSON or the error.
- **Externally tagged**, the default, puts the content inside an object whose one key is the variant's name: `{"Moved":{…}}`, `{"Deleted":"b.log"}`. A unit variant has no content, so it's just the name, as a string: `"Skipped"`. The docs give the reason it's the default: "The externally tagged representation is characterized by being able to know which variant we are dealing with before beginning to parse the content of the variant." A reader sees the name first, and knows what to expect.
- **Internally tagged**, `#[serde(tag = "event")]`, puts the variant's name in a field, `"event"`, next to the content's own fields: `{"event":"Moved","from":…,"to":…}`. That needs the content to have fields. `Deleted` holds a string, so there's nowhere to put the tag, and serializing it failed, with an error that says it can't serialize the tagged newtype variant `Internal::Deleted` containing a string. The docs: "This representation works for struct variants, newtype variants containing structs or maps, and unit variants but does not work for enums containing tuple variants." A tuple variant is a compile error. A newtype holding a string compiles, and fails only when the value is serialized.
- **Adjacently tagged**, `#[serde(tag = "event", content = "data")]`, puts the name and the content in two fields: "The tag and the content are adjacent to each other as two fields within the same object." That works for every variant: `Deleted` is `{"event":"Deleted","data":"b.log"}`, and `Skipped`, with no content, has only the tag.
- **Untagged**, `#[serde(untagged)]`, writes the content and nothing else: the fields of `Moved`, the string `"b.log"`, and `null` for `Skipped`. Nothing in the output says which variant it was. Reading it back, serde has to guess: "Serde will try to match the data against each variant in order and the first one that deserializes successfully is the one returned." That makes it the one to use when the input can be one of several shapes, like a number or a string, which is how a rules file will use it later in this lesson.

The attribute changes what the derive writes, so the same enum can be written each of these ways without changing its Rust definition.

## JSON from the type you have

`find --json` will print each file as a JSON object, one per line. The CLI book describes that shape: "One easy way to support this approach when outputting JSON is to write one JSON document per message and to put each JSON document on new line (sometimes called Line-delimited JSON)." A program reads it a line at a time, without reading the whole output first, and `head` and `grep` still work on it.

The quickest way is to derive `Serialize` on `Found`, the struct `walk` returns, and write each one. `cli.rs` gets the option, `walk.rs` gets the derive, and `main.rs` gets `print_json`:

```console runnable
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-15 22:59:32.024555013 +0000
+++ src/cli.rs	2026-10-15 22:59:32.030555013 +0000
@@ -36,6 +36,10 @@
         /// How to order the files
         #[arg(long, value_enum, default_value_t = Sort::Path)]
         sort: Sort,
+
+        /// Print each file as a line of JSON, for programs to read
+        #[arg(long)]
+        json: bool,
     },
     /// Count the files that match, and add up their sizes, by extension
     Stats {
$ diff -u /var/tmp/walk-before.rs src/walk.rs
--- /var/tmp/walk-before.rs	2026-10-15 22:59:32.025555013 +0000
+++ src/walk.rs	2026-10-15 22:59:32.040555013 +0000
@@ -8,12 +8,13 @@
 use std::path::{Path, PathBuf};
 use std::time::Duration;
 
+use serde::Serialize;
 use walkdir::{DirEntry, WalkDir};
 
 use crate::cli::Filter;
 
 /// A file that matched, with what the filters found out about it.
-#[derive(Debug)]
+#[derive(Debug, Serialize)]
 pub struct Found {
     pub path: PathBuf,
     pub size: u64,
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-15 22:59:32.025555013 +0000
+++ src/main.rs	2026-10-15 22:59:32.059555013 +0000
@@ -18,6 +18,7 @@
 use clap::Parser;
 
 use crate::cli::{Cli, Command, Sort};
+use crate::walk::Found;
 
 fn main() {
     let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
@@ -36,13 +37,16 @@
 /// Runs the command, and writes what it prints to `out`.
 fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
     match &cli.command {
-        Command::Find { filter, sort } => {
+        Command::Find { filter, sort, json } => {
             let mut found = walk::find(filter, cli.zero_terminated)?;
             match sort {
                 Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                 Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                 Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
             }
+            if *json {
+                return print_json(&found, out);
+            }
             // with -z, each path is written as its bytes and ends with a NUL, for programs to read
             let end = if cli.zero_terminated { b'\0' } else { b'\n' };
             for f in &found {
@@ -112,6 +116,16 @@
     }
     Ok(())
 }
+
+/// Writes the files as JSON Lines: a JSON object on each line, which a program can read one line
+/// at a time.
+fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
+    for f in found {
+        serde_json::to_writer(&mut *out, f)?;
+        out.write_all(b"\n")?;
+    }
+    Ok(())
+}
 
 /// The trash directory when there's no `--trash-dir`: `~/.local/share/sweep/trash`.
 fn default_trash() -> PathBuf {
$ sweep find --json -e log -x locked ~/lab/mess
{"path":"/home/learner/lab/mess/logs/build.log","size":1048576,"age":{"secs":864006,"nanos":571774794},"mode":33188}
{"path":"/home/learner/lab/mess/logs/run.log","size":3145728,"age":{"secs":6,"nanos":573746753},"mode":33188}
{"path":"/home/learner/lab/mess/logs/test.log","size":2097152,"age":{"secs":10806,"nanos":571599087},"mode":33188}
$ sweep find --json -e txt -x locked ~/lab/mess; echo "exit status: $?"
sweep: path contains invalid UTF-8 characters
exit status: 1
```

- `json: bool` with `#[arg(long)]` is a flag, `--json`, on `find` only. `run` destructures it from `Command::Find`, and after the sort, `if *json` returns `print_json`'s result instead of printing lines, so `--sort` applies to the JSON too.
- `print_json` writes each `Found` with `serde_json::to_writer`, then a newline. The docs list the ways to write JSON: "There is also serde_json::to_vec which serializes to a Vec<u8> and serde_json::to_writer which serializes to any io::Write such as a File or a TCP stream." `to_writer` writes into the `BufWriter` directly, with no `String` in between.
- `to_writer` takes its writer by value: any `W: Write`. Passing `out` would move the `&mut` reference into the first call, and the second time round the loop wouldn't have it. `&mut *out` reborrows: a new `&mut` to the same writer, for that call only. A `&mut W` implements `Write` when `W` does, so it's a writer too.
- `to_writer` returns a `serde_json::Error`, and `?` turns it into the `io::Error` that `print_json` returns, with an impl of `From` that `serde_json` provides. That impl keeps an I/O error as it was, kind and all, so a broken pipe is still `BrokenPipe` when it reaches `main`.

The output works, and shows what `Found` is made of. `age` is a `Duration`, whose `Serialize` writes a struct of `secs` and `nanos`. `mode` is the whole mode, `33188`, which is `0o100644` in decimal: the file type bits and the permissions, in a form nobody reads. And the `.txt` files fail: the first one, in path order, is `café.txt`, whose name isn't UTF-8, and `sweep` stops with path contains invalid UTF-8 characters and exit status 1. A JSON string is Unicode text, and `Path`'s `Serialize` returns that error rather than write a name that isn't the file's. `serde_json`'s `From` made it an `io::Error` of kind `InvalidData`, and `main` printed it.

The derive wrote out `Found` as it is, and `Found` is shaped for `sweep`'s own code. Output for programs is an interface: once a script reads `mode`, changing it breaks the script. The CLI book quotes the Unix philosophy on this: "Expect the output of every program to become the input to another, as yet unknown, program."

## A type for the output

The fix is a type that exists only to be written: its fields are what the output promises, with the names and the forms a reader wants, and `Found` can change without changing the output. `src/json.rs` holds it, and `print_json` converts each `Found` into it. `Found` doesn't need the derive any more, so take `Serialize` off it, and its `use`:

```console runnable
$ cat src/json.rs
//! What `--json` prints: sweep's results as types for serde to write as JSON.

use std::os::unix::ffi::OsStrExt;
use std::path::Path;

use serde::Serialize;

use crate::walk::Found;

/// A file that matched, as `find --json` prints it.
#[derive(Serialize)]
pub struct Entry<'a> {
    path: PathData<'a>,
    size: u64,
    /// How long ago it last changed, in seconds.
    age: u64,
    /// The permission bits, in octal, like `644`.
    mode: String,
}

/// A path: its text when it's UTF-8, and its bytes when it isn't, since a JSON string is text.
#[derive(Serialize)]
#[serde(rename_all = "lowercase")]
enum PathData<'a> {
    Text(&'a str),
    Bytes(&'a [u8]),
}

impl<'a> From<&'a Path> for PathData<'a> {
    fn from(path: &'a Path) -> Self {
        match path.to_str() {
            Some(text) => PathData::Text(text),
            None => PathData::Bytes(path.as_os_str().as_bytes()),
        }
    }
}

impl<'a> From<&'a Found> for Entry<'a> {
    fn from(f: &'a Found) -> Self {
        Entry {
            path: f.path.as_path().into(),
            size: f.size,
            age: f.age.as_secs(),
            mode: format!("{:03o}", f.mode & 0o777),
        }
    }
}
$ diff -u /var/tmp/main-before.rs src/main.rs
--- /var/tmp/main-before.rs	2026-10-15 22:59:32.582555014 +0000
+++ src/main.rs	2026-10-15 22:59:32.612555014 +0000
@@ -2,6 +2,7 @@
 
 mod clean;
 mod cli;
+mod json;
 mod show;
 mod stats;
 mod walk;
@@ -121,7 +122,7 @@
 /// at a time.
 fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
     for f in found {
-        serde_json::to_writer(&mut *out, f)?;
+        serde_json::to_writer(&mut *out, &json::Entry::from(f))?;
         out.write_all(b"\n")?;
     }
     Ok(())
$ sweep find --json -e txt -x locked ~/lab/mess
{"path":{"bytes":[47,104,111,109,101,47,108,101,97,114,110,101,114,47,108,97,98,47,109,101,115,115,47,110,111,116,101,115,47,99,97,102,233,46,116,120,116]},"size":5,"age":6,"mode":"644"}
{"path":{"text":"/home/learner/lab/mess/notes/todo.txt"},"size":9,"age":6,"mode":"644"}
$ sweep find --json -x locked ~/lab/mess | jq -c 'select(.size > 1000000) | {path: .path.text, size}'
{"path":"/home/learner/lab/mess/app/target/debug/app","size":6291456}
{"path":"/home/learner/lab/mess/logs/build.log","size":1048576}
{"path":"/home/learner/lab/mess/logs/run.log","size":3145728}
{"path":"/home/learner/lab/mess/logs/test.log","size":2097152}
$ { sweep find --json ~/lab/big; echo "exit status: $?" >&2; } | head -n 2
{"path":{"text":"/home/learner/lab/big/00001"},"size":0,"age":7,"mode":"644"}
{"path":{"text":"/home/learner/lab/big/00002"},"size":0,"age":7,"mode":"644"}
exit status: 0
```

- `Entry<'a>` borrows from the `Found` it's made from: the path as a `&'a str` or a `&'a [u8]`, the rule later. No string is copied for a line. `print_json` makes an `Entry` for each file, serializes it, and drops it.
- `age` is the whole seconds, a `u64`, from `as_secs`. `mode` is the permission bits, `f.mode & 0o777`, as three octal digits in a `String`: `"644"`, as `ls -l` would show it.
- `PathData` is an enum with two variants, written the default way, externally tagged. A path that's UTF-8 is `{"text":"…"}`, and one that isn't is `{"bytes":[…]}`, an array of its bytes as numbers, since that's how `serde_json` writes a `&[u8]`. A reader checks which key is there. ripgrep's `--json` writes paths as `{"text":…}` objects for the same reason.
- `#[serde(rename_all = "lowercase")]` is a container attribute: it changes the names of all the variants, `Text` and `Bytes`, to `text` and `bytes`. The docs: "Rename all the fields (if this is a struct) or variants (if this is an enum) according to the given case convention."
- `From<&'a Path> for PathData<'a>` picks the variant with `to_str`, which is `None` for a path that isn't UTF-8, and `as_bytes` gives the bytes as they are. `From<&'a Found> for Entry<'a>` builds the rest, and `f.path.as_path().into()` calls the first `From`.
- The `///` comments on the fields are documentation, and serde doesn't read them.

`café.txt` comes out as numbers, ending in `99,97,102,233,46,116,120,116`: `caf`, the byte `233`, which is `0xE9`, and `.txt`. Every path is in the output now, intact.

`jq` is a program for reading JSON on the command line, and the second command is the sort of thing JSON Lines is for. `-c` prints each result on one line, `select(.size > 1000000)` keeps the objects whose `size` is over a million, and `{path: .path.text, size}` builds a new object from two fields, `size` being short for `size: .size`. No parsing of columns, and a name with a space or a newline in it would make no difference.

The last command is lesson 3's `head` pipeline: `head` closes the pipe after two lines, and `sweep` exits quietly with status 0. The `BufWriter`'s write failed inside `to_writer`, with `BrokenPipe`, and `serde_json`'s `From` passed that kind through `?` to `main`.

## Reading TOML

The other direction: a file that `sweep` reads. Typing `-e log --older-than 1d` every time gets old, so `sweep` will read named rules from a file, each a set of filters, and `--rules FILE` will keep only the files that match one of them. TOML is the format for that, as the `toml` crate's docs say: "The TOML format tends to be relatively common throughout the Rust community for configuration, notably being used by Cargo, Rust’s package manager." Add it:

```console runnable
$ cargo add toml
    Updating crates.io index
      Adding toml v1.1.8 to dependencies
             Features:
             + display
             + parse
             + serde
             + std
             - debug
             - fast_hash
             - preserve_order
             - unbounded
    Updating crates.io index
     Locking 9 packages to highest Rust 1.99.0 compatible versions
      Adding equivalent v1.0.3
      Adding hashbrown v0.17.1
      Adding indexmap v2.14.2
      Adding serde_spanned v1.1.2
      Adding toml v1.1.8+spec-1.1.0
      Adding toml_datetime v1.1.2+spec-1.1.0
      Adding toml_parser v1.1.5+spec-1.1.0
      Adding toml_writer v1.1.3+spec-1.1.0
      Adding winnow v1.0.4
```

`toml`'s default features are `parse`, for reading TOML, `display`, for writing it, `serde`, and `std`. It locked eight more crates: its parser and its writer, `toml_parser` and `toml_writer`, `toml_datetime` for TOML's dates and times, `serde_spanned`, which keeps a value together with where it was in the file, `winnow`, a parsing library, and `indexmap`, a map that keeps its keys in the order they were added, with its two dependencies.

## Rules as types

A rules file looks like this, with a table for each rule, named after `rules.`:

```toml
[rules.old-logs]
extensions = ["log"]
older-than = "1d"
```

`src/rules.rs` has the types it's read into, and the code that loads them and matches files against them. `cli.rs` gets `--rules`, and makes its two parsers public, `walk.rs` applies the rules, and `json.rs` writes the rule each file matched. Add `mod rules;` to `main.rs`, next to the other modules:

```console runnable
$ cat src/rules.rs
//! Rules: named sets of filters, read from a TOML file with `--rules`.

use std::collections::BTreeMap;
use std::ffi::OsStr;
use std::fs;
use std::io;
use std::path::Path;
use std::time::Duration;

use serde::Deserialize;

use crate::cli::{parse_age, parse_size};
use crate::walk::Found;

/// A rules file: its rules, by name, each in a table of its own, `[rules.NAME]`.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Rules {
    #[serde(default)]
    rules: BTreeMap<String, Rule>,
}

/// One rule: the filters a file has to pass, written as on the command line.
#[derive(Deserialize)]
#[serde(rename_all = "kebab-case", deny_unknown_fields)]
struct Rule {
    #[serde(default)]
    extensions: Vec<String>,
    larger_than: Option<Size>,
    smaller_than: Option<Size>,
    older_than: Option<Age>,
}

/// A size in bytes, written as for `--larger-than`: `500`, `10K`, `5M`.
#[derive(Clone, Copy, Deserialize)]
#[serde(try_from = "String")]
struct Size(u64);

impl TryFrom<String> for Size {
    type Error = String;

    fn try_from(s: String) -> Result<Size, String> {
        parse_size(&s).map(Size)
    }
}

/// An age, written as for `--older-than`: `90s`, `30m`, `12h`, `7d`.
#[derive(Clone, Copy, Deserialize)]
#[serde(try_from = "String")]
struct Age(Duration);

impl TryFrom<String> for Age {
    type Error = String;

    fn try_from(s: String) -> Result<Age, String> {
        parse_age(&s).map(Age)
    }
}

impl Rules {
    /// Reads a rules file. An error names the file, and a mistake in it says where it is.
    pub fn load(path: &Path) -> io::Result<Rules> {
        let text = fs::read_to_string(path)
            .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", path.display())))?;
        toml::from_str(&text).map_err(|e| {
            // toml's message ends with a newline, after the line it points at
            let message = e.to_string();
            let message = format!("{}: {}", path.display(), message.trim_end());
            io::Error::new(io::ErrorKind::InvalidData, message)
        })
    }

    /// The name of the first rule a file matches, in the order of their names.
    pub fn matching(&self, f: &Found) -> Option<&str> {
        self.rules
            .iter()
            .find(|(_, rule)| rule.matches(f))
            .map(|(name, _)| name.as_str())
    }
}

impl Rule {
    /// Whether a file passes all of the rule's filters. A filter the rule doesn't have lets every
    /// file through, as on the command line.
    fn matches(&self, f: &Found) -> bool {
        self.larger_than.is_none_or(|n| f.size > n.0)
            && self.smaller_than.is_none_or(|n| f.size < n.0)
            && self.older_than.is_none_or(|a| f.age > a.0)
            && (self.extensions.is_empty()
                || self
                    .extensions
                    .iter()
                    .any(|x| f.path.extension() == Some(OsStr::new(x))))
    }
}
$ diff -u /var/tmp/cli-before.rs src/cli.rs
--- /var/tmp/cli-before.rs	2026-10-15 22:59:33.664745000 +0000
+++ src/cli.rs	2026-10-15 22:59:33.695745000 +0000
@@ -84,6 +84,10 @@
     #[arg(long, value_name = "FILE", conflicts_with = "paths")]
     pub from: Option<PathBuf>,
 
+    /// Only files that match one of the rules in FILE, a TOML file of named filters
+    #[arg(long, value_name = "FILE")]
+    pub rules: Option<PathBuf>,
+
     /// Only files with this extension; repeat it, or separate several with commas
     #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
     pub extensions: Vec<String>,
@@ -126,7 +130,7 @@
 
 /// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
 /// `5M`.
-fn parse_size(s: &str) -> Result<u64, String> {
+pub fn parse_size(s: &str) -> Result<u64, String> {
     let (digits, unit) = split_number(s);
     let n: u64 = digits
         .parse()
@@ -143,7 +147,7 @@
 }
 
 /// Parses an age: a number and a unit, `s`, `m`, `h` or `d`: `90s`, `30m`, `12h`, `7d`.
-fn parse_age(s: &str) -> Result<Duration, String> {
+pub fn parse_age(s: &str) -> Result<Duration, String> {
     let (digits, unit) = split_number(s);
     let n: u64 = digits
         .parse()
$ diff -u /var/tmp/walk-before.rs src/walk.rs
--- /var/tmp/walk-before.rs	2026-10-15 22:59:33.665745000 +0000
+++ src/walk.rs	2026-10-15 22:59:33.716745000 +0000
@@ -11,6 +11,7 @@
 use walkdir::{DirEntry, WalkDir};
 
 use crate::cli::Filter;
+use crate::rules::Rules;
 
 /// A file that matched, with what the filters found out about it.
 #[derive(Debug)]
@@ -21,16 +22,27 @@
     pub age: Duration,
     /// Its mode: the file type and permission bits, like `0o100644`.
     pub mode: u32,
+    /// The name of the rule it matched, with `--rules`.
+    pub rule: Option<String>,
 }
 
 /// Finds the files that match: the ones `--from` lists, or the ones under the filter's paths. With
 /// `zero`, each path in the list ends with a NUL byte instead of a newline. A path it can't read is
 /// reported on standard error, and it goes on.
 pub fn find(filter: &Filter, zero: bool) -> io::Result<Vec<Found>> {
-    match &filter.from {
-        Some(list) => listed(filter, list, if zero { b'\0' } else { b'\n' }),
-        None => Ok(walk(filter)),
+    // the rules are read first, so that a mistake in them is reported before a long walk
+    let rules = filter.rules.as_deref().map(Rules::load).transpose()?;
+    let mut found = match &filter.from {
+        Some(list) => listed(filter, list, if zero { b'\0' } else { b'\n' })?,
+        None => walk(filter),
+    };
+    if let Some(rules) = rules {
+        found.retain_mut(|f| {
+            f.rule = rules.matching(f).map(String::from);
+            f.rule.is_some()
+        });
     }
+    Ok(found)
 }
 
 /// Walks each of the filter's paths, and returns the files that match.
@@ -136,6 +148,7 @@
             size: meta.len(),
             age,
             mode: meta.permissions().mode(),
+            rule: None,
         }
     }
 }
$ diff -u /var/tmp/json-before.rs src/json.rs
--- /var/tmp/json-before.rs	2026-10-15 22:59:33.666745000 +0000
+++ src/json.rs	2026-10-15 22:59:33.730745000 +0000
@@ -16,6 +16,9 @@
     age: u64,
     /// The permission bits, in octal, like `644`.
     mode: String,
+    /// The rule it matched, with `--rules`; without, there's no `rule` at all.
+    #[serde(skip_serializing_if = "Option::is_none")]
+    rule: Option<&'a str>,
 }
 
 /// A path: its text when it's UTF-8, and its bytes when it isn't, since a JSON string is text.
@@ -42,6 +45,7 @@
             size: f.size,
             age: f.age.as_secs(),
             mode: format!("{:03o}", f.mode & 0o777),
+            rule: f.rule.as_deref(),
         }
     }
 }
```

`rules.rs`, first the types. They derive `Deserialize`, and their attributes make the file strict, so that a mistake in it is an error rather than a rule that quietly does something else:

- `Rules` is the whole file: one field, `rules`, a map from each rule's name to the rule. `[rules.old-logs]` is TOML for a table `rules` with a table `old-logs` inside it, so the names are the map's keys. A `BTreeMap` keeps its keys sorted, so the rules are in the order of their names.
- `#[serde(default)]` on `rules` is a field attribute: "If the value is not present when deserializing, use the Default::default()." A file with no rules at all is an empty map, not an error.
- `#[serde(deny_unknown_fields)]` is a container attribute, on both structs. The docs: "Always error during deserialization when encountering unknown fields. When this attribute is not present, by default unknown fields are ignored for self-describing formats like JSON." Without it, a misspelt filter would be ignored, and a rule meant for old logs would match every log.
- `rename_all = "kebab-case"` on `Rule` turns `larger_than` into `larger-than`, the names the options have on the command line, and the style of `Cargo.toml`.
- Each filter is optional. An `Option` field that's missing is `None`, without an attribute, and `extensions` uses `#[serde(default)]`, so a missing list is empty, which means any extension.
- `Size` and `Age` are newtypes around a `u64` and a `Duration`, and `#[serde(try_from = "String")]` says how to read them: "Deserialize this type by deserializing into FromType, then converting fallibly." Serde reads a `String`, then calls `Size::try_from` on it. The docs set the terms: "This type must implement TryFrom<FromType> with an error type that implements Display, and FromType must implement Deserialize." The error is a `String`, and the conversions are `parse_size` and `parse_age` from `cli.rs`, so a rule's `"5M"` means what `--larger-than 5M` means.
- `Clone, Copy` on the newtypes let `matches` take them out of the `Option` by value, as `is_none_or` does.

Then the code:

- `Rules::load` reads the file with `fs::read_to_string`, whose error doesn't name the file, so `map_err` makes one that does, as `open` in `walk.rs` does. `toml::from_str` parses the text and deserializes a `Rules` from it, a type it gets from `load`'s return type. Its error message has the line and column, and ends with a newline, which `trim_end` takes off. The error becomes an `io::Error` of kind `InvalidData`, with the file's name in front.
- `matching` returns the name of the first rule the file matches, in name order: `iter` on the `BTreeMap` goes through them sorted, `find` stops at the first match, and `map` keeps the name.
- `Rule::matches` is the filters, joined with `&&`. `is_none_or` is true for a filter the rule doesn't have, and otherwise checks the value, so a rule with no filters matches every file, as `sweep find` with no options does.

`--rules FILE` goes in `Filter`, so `find`, `stats` and `clean` all take it. In `walk.rs`:

- `Found` has a `rule` field, the name of the rule it matched, `None` until the rules are applied.
- `find` loads the rules before it walks, so a mistake in the file is reported at once, not after a long walk. `filter.rules.as_deref()` is an `Option<&Path>`, `map(Rules::load)` makes it an `Option<io::Result<Rules>>`, and `transpose` swaps the two, into an `io::Result<Option<Rules>>`, for `?` to return the error from.
- `retain_mut` keeps the elements for which the closure returns `true`, and lets it change them as it goes: it sets each file's `rule`, and keeps the file if it matched.

`json.rs` writes the rule, with a field attribute: `skip_serializing_if = "Option::is_none"`. The docs: "Call a function to determine whether to skip serializing this field." Without `--rules`, there's no `rule` key at all, rather than `"rule":null` on every line, and the output is what it was before.

## Rules in use

`rules.toml`, in `~/lab/sweep`, has three rules. `#` starts a comment. Write it, then try it on the mess:

```console runnable
$ cat rules.toml
# rules.toml: what sweep cleans up, as named sets of filters

[rules.old-logs]
extensions = ["log"]
older-than = "1d"

[rules.big]
larger-than = "5M"

[rules.swap-files]
extensions = ["swp"]
$ sweep find -x locked --rules rules.toml ~/lab/mess
/home/learner/lab/mess/app/target/debug/app
/home/learner/lab/mess/logs/build.log
$ sweep find -x locked --rules rules.toml --hidden --json ~/lab/mess
{"path":{"text":"/home/learner/lab/mess/app/target/debug/app"},"size":6291456,"age":864009,"mode":"644","rule":"big"}
{"path":{"text":"/home/learner/lab/mess/logs/build.log"},"size":1048576,"age":864009,"mode":"644","rule":"old-logs"}
{"path":{"text":"/home/learner/lab/mess/notes/.todo.txt.swp"},"size":0,"age":9,"mode":"644","rule":"swap-files"}
$ sweep find -x locked -e log --json ~/lab/mess
{"path":{"text":"/home/learner/lab/mess/logs/build.log"},"size":1048576,"age":864009,"mode":"644"}
{"path":{"text":"/home/learner/lab/mess/logs/run.log"},"size":3145728,"age":9,"mode":"644"}
{"path":{"text":"/home/learner/lab/mess/logs/test.log"},"size":2097152,"age":10809,"mode":"644"}
$ sweep stats -x locked --rules rules.toml --hidden ~/lab/mess
-            1   6.0M
log          1   1.0M
swp          1      0
total        3   7.0M
```

- `find --rules` found two files. `app`, 6.0M, matched `big`, and `build.log`, ten days old, matched `old-logs`. `run.log` and `test.log` are logs, but newer than a day, and neither is over 5M.
- `.todo.txt.swp` is hidden, so it appears only with `--hidden`, and matches `swap-files`. With `--json`, each line says which rule matched. A file that matched two rules shows the first in name order: `app` matches only `big`, but a ten-day-old log over 5M would show `big` too.
- `-e log --json` without `--rules` has no `rule` key on its lines: `skip_serializing_if` at work.
- `stats` takes `--rules` too, through `Filter`: three files, counted by extension, `app` under `-`.

## When the file is wrong

Each of these writes a small file with a mistake in it, with `printf '%s\n'`, which prints each of its arguments on a line of its own, then runs `sweep` on it:

```console runnable
$ printf '%s\n' '[rules.logs]' 'extensions = ["log"]' 'olderthan = "1d"' > bad.toml && sweep find --rules bad.toml ~/lab/mess; echo "exit status: $?"
sweep: bad.toml: TOML parse error at line 3, column 1
  |
3 | olderthan = "1d"
  | ^^^^^^^^^
unknown field `olderthan`, expected one of `extensions`, `larger-than`, `smaller-than`, `older-than`
exit status: 1
$ printf '%s\n' '[rules.logs]' 'extensions = "log"' > bad.toml && sweep find --rules bad.toml ~/lab/mess
sweep: bad.toml: TOML parse error at line 2, column 14
  |
2 | extensions = "log"
  |              ^^^^^
invalid type: string "log", expected a sequence
$ printf '%s\n' '[rules.logs]' 'larger-than = "lots"' > bad.toml && sweep find --rules bad.toml ~/lab/mess
sweep: bad.toml: TOML parse error at line 2, column 15
  |
2 | larger-than = "lots"
  |               ^^^^^^
`lots` doesn't start with a number
$ printf '%s\n' '[rules.logs]' 'larger-than = 5242880' > bad.toml && sweep find --rules bad.toml ~/lab/mess
sweep: bad.toml: TOML parse error at line 2, column 15
  |
2 | larger-than = 5242880
  |               ^^^^^^^
invalid type: integer `5242880`, expected a string
$ printf '%s\n' '[rule.logs]' 'larger-than = "5M"' > bad.toml && sweep find --rules bad.toml ~/lab/mess
sweep: bad.toml: TOML parse error at line 1, column 2
  |
1 | [rule.logs]
  |  ^^^^
unknown field `rule`, expected `rules`
$ sweep find --rules none.toml ~/lab/mess
sweep: none.toml: No such file or directory (os error 2)
$ printf '' > bad.toml && sweep find --rules bad.toml -x locked ~/lab/mess; echo "exit status: $?"
exit status: 0
```

- `olderthan` isn't a field, and `deny_unknown_fields` makes that an error. toml's message has the place, line 3, column 1, the line itself with `^` under the key, then serde's message, which lists the fields that would have been accepted, under their kebab-case names. The exit status is 1, from `main`.
- `extensions = "log"` is a string where a list was expected, and serde says so: the invalid type, a string, and what it wanted, a sequence, the data model's name for a list.
- `"lots"` is a string, so `try_from` read it, and `parse_size` returned its error. That message came from `sweep`'s own code, and toml put the place in front of it, so the error points at the value.
- `5242880` is an integer, and `Size` reads a `String` first, so the integer is an invalid type, before `parse_size` is reached. It's a reasonable thing to write for a size, and one of this lesson's tasks makes it work.
- `[rule.logs]` misspells the table, and `Rules` denies unknown fields too: `rule` isn't a field, `rules` is.
- A file that isn't there is the error from `read_to_string`, with its name.
- An empty file is valid TOML. `rules` defaults to an empty map, so there are no rules, no file matches one, and `sweep` finds nothing, with status 0.

Every error names the file, and every mistake in it says which line it's on. That came from deriving `Deserialize` and adding attributes, with no code that looks at the TOML itself. Clean up the last file:

```sh
$ rm bad.toml
```

## Checking the work

```console runnable
$ cargo clippy -q --all-targets && echo clippy: clean
clippy: clean
$ cargo fmt --check && echo fmt: clean
fmt: clean
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Clippy and `rustfmt` have nothing to say, and the parser's three tests still pass. `sweep` writes JSON for programs, from a type that's only for output, and reads TOML into types that reject what they don't expect. The practice tasks add JSON to `stats`, and let a rules file give sizes and ages as plain numbers, which takes an untagged enum.

## Check yourself

```quiz
id: data-model
question: "`Found` derived `Serialize`, and `serde_json` wrote it as JSON. What does each of the two crates know about the other?"
options:
  - text: "Nothing: the derive describes `Found` in serde's data model, a struct with these fields, and `serde_json` turns that description into JSON"
    correct: true
  - text: "The derive writes JSON, and `serde_json` only adds the newline"
    why: "The derive doesn't know about JSON. The same impl would write TOML through the `toml` crate, as a table."
  - text: "`serde_json` reads `Found`'s fields at run time, by reflection"
    why: "Rust has no reflection. The derive wrote an impl of `Serialize` at compile time, which calls the serializer once for each field."
explain: "Serde's data model is the middle: a type's `Serialize` speaks it, and a format's serializer turns it into the format. Any type works with any format that has a serde crate."
```

```quiz
id: internal-tag-string
question: "With `#[serde(tag = \"event\")]`, `Internal::Deleted(\"b.log\")` failed to serialize, while `Moved` and `Skipped` worked. Why?"
options:
  - text: "The tag goes in a field next to the content's own fields, and a string has no fields to put it beside"
    correct: true
  - text: "Internally tagged enums can't have newtype variants"
    why: "They can, when the newtype holds a struct or a map, which has fields for the tag to sit beside. A string doesn't."
  - text: "The tag's name, `event`, clashes with a field"
    why: "Nothing in `Deleted` is named `event`. It has no field names at all, just the string."
explain: "It compiled, and failed when the value was serialized. Adjacently tagged, with `content = \"data\"`, puts the content in a field of its own, so it works for every variant."
```

```quiz
id: untagged-reading
question: "An untagged enum wrote `Deleted(\"b.log\")` as `\"b.log\"`, with nothing to say which variant it was. How does serde read such a value back?"
options:
  - text: "It tries each variant in order, and the first one that the data deserializes into is the result"
    correct: true
  - text: "It can't: untagged enums can only be serialized"
    why: "They can be read too. That's what they're for when an input can be one of several shapes, like a number or a string."
  - text: "It reads the variant's name from a hidden field"
    why: "There's no hidden field: the output is the content, and only the content."
explain: "Because the first match wins, the order of the variants matters when the data could fit more than one."
```

```quiz
id: path-not-utf8
question: "With `#[derive(Serialize)]` on `Found`, `sweep find --json -e txt` stopped with path contains invalid UTF-8 characters, exit status 1. Why didn't it write `café.txt`'s path anyway?"
options:
  - text: "A JSON string is Unicode text, so `Path`'s `Serialize` returns an error for a name that isn't UTF-8, rather than write a different name"
    correct: true
  - text: "`serde_json` can't write the letter é"
    why: "It can, in UTF-8. The name holds the single byte `0xE9`, which on its own isn't UTF-8 at all."
  - text: "`to_writer` can only write to a `String`"
    why: "It writes to any `io::Write`, here the `BufWriter`. The error came from the path, before anything was written."
explain: "`PathData` writes such a path as `{\"bytes\":[…]}`, an array of its bytes, so every file reaches the output intact, and a reader can tell which form it got."
```

```quiz
id: broken-pipe-through-serde
question: "`sweep find --json ~/lab/big | head -n 2` exited with status 0. The failed write happened inside `serde_json::to_writer`. How did `main` still see a broken pipe?"
options:
  - text: "`serde_json`'s conversion to `io::Error`, which `?` uses, gives back an I/O error as it was, kind and all"
    correct: true
  - text: "`to_writer` ignores write errors"
    why: "It returns them. Ignoring them would have printed nothing, and lost errors like a full disk too."
  - text: "`head` sent `sweep` a signal"
    why: "`head` just exits, closing the pipe. The next `write` returned `EPIPE`, which `main` recognised by its kind."
explain: "Other `serde_json` errors, like a path that isn't UTF-8, become `InvalidData`, which `main` prints. Only the kind `BrokenPipe` ends quietly."
```

```quiz
id: skip-none
question: "`Entry`'s `rule` field has `#[serde(skip_serializing_if = \"Option::is_none\")]`. What does `sweep find --json` without `--rules` write for it?"
options:
  - text: "Nothing at all: there's no `rule` key on the line"
    correct: true
  - text: "`\"rule\":null`"
    why: "That's what an `Option` that's `None` writes without the attribute. The attribute skips the field when the function returns `true`."
  - text: "`\"rule\":\"\"`"
    why: "There's no rule name to write. The field is skipped, not filled in."
explain: "So the lines are what they were before rules existed, and a reader that checks for the key can tell a file that matched a rule from one that wasn't checked."
```

```quiz
id: deny-unknown
question: "Without `#[serde(deny_unknown_fields)]` on `Rule`, what would a rule with `extensions = [\"log\"]` and the misspelt `olderthan = \"1d\"` do?"
options:
  - text: "Load without an error, with `olderthan` ignored, and match every log, whatever its age"
    correct: true
  - text: "Fail with the same error as now"
    why: "The error came from the attribute. By default, an unknown field is skipped."
  - text: "Match nothing, since one of its filters is broken"
    why: "Nothing in the rule is broken once the field is ignored: it has `extensions`, and no age, so every log passes."
explain: "For a file that decides what gets deleted, a filter that's silently dropped is the worst kind of mistake. With the attribute, it's an error that names the line."
```

```quiz
id: try-from-string
question: "`Size` has `#[serde(try_from = \"String\")]`, and `larger-than = 5242880` failed with an invalid type: integer, expected a string. Why didn't `parse_size` handle it?"
options:
  - text: "Serde first reads the value as a `String`, the type `try_from` names, and an integer isn't one, so `parse_size` never ran"
    correct: true
  - text: "`parse_size` doesn't accept plain numbers"
    why: "`--larger-than 5242880` works on the command line, through the same function. The integer never reached it."
  - text: "TOML integers are too small for a `u64`"
    why: "TOML integers are 64 bits, and 5242880 fits easily. The trouble is that it isn't a string."
explain: "`try_from` deserializes the type it names, then converts. Reading a number or a string takes a type that can be either, like an untagged enum."
```

## Practice

```task
id: stats-json
title: Counts as JSON
goal: |
  `find` has `--json`, and `stats` still prints only its table, which a program would have to pick apart by columns. Give `stats` a `--json` too, in `~/lab/sweep`'s `src/cli.rs`, `src/stats.rs` and `src/main.rs`:

  - `sweep stats --json` prints one JSON object with two keys. `extensions` is an object with a key for each extension, `-` for the files without one, and `total` is for all the files. Each count is an object with `files`, the number of files, and `bytes`, their total size in bytes, both as numbers: `{"extensions":{"log":{"files":3,"bytes":4096}},"total":{"files":3,"bytes":4096}}`.
  - The filters apply, as they do to the table. When no file matches, `extensions` is empty, and both of `total`'s numbers are 0.
  - With `-o FILE`, the JSON goes to FILE, as the table does.
  - Without `--json`, the table is unchanged.

  `cargo test` still passes.
hints:
  - "A struct with `files` and `bytes` that derives `Serialize` and `Default` can replace the `(usize, u64)` tuple in the map, and `or_default()` still makes a zero count for a new extension. A tuple would be written as a JSON array, `[3,4096]`, not an object."
  - "A `BTreeMap<String, Count>` is written as a JSON object whose keys are the extensions, in order. Another struct with `extensions` and `total` is the whole object."
  - "`serde_json::to_writer(&mut *out, &value)?` writes it, and `out.write_all(b\"\\n\")` ends the line, as `print_json` does for `find`. `stats::print` can take the flag as a parameter, so the table and the JSON are written to the same `out`, file or not."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep2.sh
  sweep_at 7
checks:
  - name: "`stats --json` prints the counts as one JSON object"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      out=$($b stats --json $F 2> /dev/null)
      printf '%s\n' "$out" | jq -s length; printf '%s\n' "$out" | jq -cS .
    expect: "1\n{\"extensions\":{\"-\":{\"bytes\":10,\"files\":1},\"log\":{\"bytes\":4096,\"files\":3},\"md\":{\"bytes\":7,\"files\":1},\"tmp\":{\"bytes\":300,\"files\":1},\"zip\":{\"bytes\":5,\"files\":1}},\"total\":{\"bytes\":4418,\"files\":7}}"
    timeout: 180
  - name: "The filters apply, and no files is no extensions and zero totals"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      $b stats --json -e log $F 2> /dev/null | jq -cS .
      $b stats --json -e zzz $F 2> /dev/null | jq -cS .
    expect: "{\"extensions\":{\"log\":{\"bytes\":4096,\"files\":3}},\"total\":{\"bytes\":4096,\"files\":3}}\n{\"extensions\":{},\"total\":{\"bytes\":0,\"files\":0}}"
    timeout: 180
  - name: "`-o FILE` writes the JSON to FILE, and nothing to standard output"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      rm -f /var/tmp/sweep-stats.json
      $b stats --json -o /var/tmp/sweep-stats.json $F > /var/tmp/sweep-stdout.txt 2> /dev/null
      echo "standard output: $(wc -c < /var/tmp/sweep-stdout.txt) bytes"
      jq -cS . /var/tmp/sweep-stats.json
    expect: "standard output: 0 bytes\n{\"extensions\":{\"-\":{\"bytes\":10,\"files\":1},\"log\":{\"bytes\":4096,\"files\":3},\"md\":{\"bytes\":7,\"files\":1},\"tmp\":{\"bytes\":300,\"files\":1},\"zip\":{\"bytes\":5,\"files\":1}},\"total\":{\"bytes\":4418,\"files\":7}}"
    timeout: 180
  - name: "Without `--json`, the table is unchanged"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      F=/var/tmp/sweep-s; rm -rf $F; mkdir -p $F/sub $F/.hid
      truncate -s 1K $F/a.log; truncate -s 2K $F/b.log; truncate -s 1K $F/sub/d.log; truncate -s 9 $F/.hid/g.log
      truncate -s 300 $F/c.tmp; truncate -s 10 $F/README; truncate -s 5 $F/e.zip; truncate -s 7 $F/f.md
      $b stats $F 2> /dev/null | LC_ALL=C awk '{$1 = $1; print}'
    expect: "- 1 10\nlog 3 4.0K\nmd 1 7\ntmp 1 300\nzip 1 5\ntotal 7 4.3K"
    timeout: 180
  - name: "`cargo test` passes"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      log=$(cargo test --offline -q --target-dir $T 2>&1) && echo "tests: pass" || printf '%s\n' "$log" | grep -E 'panicked|^error' | head -n 3
    expect: "tests: pass"
    timeout: 240
solution: |
  cd /home/learner/lab/sweep
  cat > src/cli.rs <<'RS'
  //! The command line: sweep's arguments, and how they're parsed.

  use std::path::PathBuf;
  use std::time::Duration;

  use clap::error::ErrorKind;
  use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};

  /// Find the files that clutter a directory tree, and clean them up.
  #[derive(Debug, Parser)]
  #[command(version, about)]
  pub struct Cli {
      /// Say more about what's happening; repeat for more
      #[arg(short, long, action = clap::ArgAction::Count, global = true)]
      pub verbose: u8,

      /// Print only errors
      #[arg(short, long, global = true, conflicts_with = "verbose")]
      pub quiet: bool,

      /// End each path with a NUL byte instead of a newline, in what sweep prints and reads
      #[arg(short = 'z', long, global = true)]
      pub zero_terminated: bool,

      #[command(subcommand)]
      pub command: Command,
  }

  #[derive(Debug, Subcommand)]
  pub enum Command {
      /// List the files that match
      Find {
          #[command(flatten)]
          filter: Filter,

          /// How to order the files
          #[arg(long, value_enum, default_value_t = Sort::Path)]
          sort: Sort,

          /// Print each file as a line of JSON, for programs to read
          #[arg(long)]
          json: bool,
      },
      /// Count the files that match, and add up their sizes, by extension
      Stats {
          #[command(flatten)]
          filter: Filter,

          /// Write the counts to FILE instead of standard output; - is standard output
          #[arg(short, long, value_name = "FILE")]
          output: Option<PathBuf>,

          /// Print the counts as one JSON object, for programs to read
          #[arg(long)]
          json: bool,
      },
      /// Move the files that match to the trash
      Clean {
          #[command(flatten)]
          filter: Filter,

          /// Delete the files instead of moving them to the trash
          #[arg(long, requires = "yes")]
          delete: bool,

          /// Move the files to this directory instead of the trash
          #[arg(long, value_name = "DIR", conflicts_with = "delete")]
          trash_dir: Option<PathBuf>,

          /// Don't ask before deleting: --delete needs it
          #[arg(short, long)]
          yes: bool,

          /// Say what would be cleaned, and clean nothing
          #[arg(short = 'n', long)]
          dry_run: bool,
      },
  }

  /// Which files match: the options `find`, `stats` and `clean` share.
  #[derive(Debug, Args)]
  pub struct Filter {
      /// The directories to search
      #[arg(default_value = ".")]
      pub paths: Vec<PathBuf>,

      /// Check the paths listed in FILE, one per line, instead of searching; - reads standard input
      #[arg(long, value_name = "FILE", conflicts_with = "paths")]
      pub from: Option<PathBuf>,

      /// Only files that match one of the rules in FILE, a TOML file of named filters
      #[arg(long, value_name = "FILE")]
      pub rules: Option<PathBuf>,

      /// Only files with this extension; repeat it, or separate several with commas
      #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
      pub extensions: Vec<String>,

      /// Look in hidden files and directories too
      #[arg(long)]
      pub hidden: bool,

      /// Skip files and directories with this name
      #[arg(short = 'x', long)]
      pub exclude: Vec<String>,

      /// How many directories deep to look; 1 is only the paths themselves
      #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
      pub max_depth: Option<u32>,

      /// Only files larger than this, like 500, 10K, 5M or 1G
      #[arg(long, value_name = "SIZE", value_parser = parse_size)]
      pub larger_than: Option<u64>,

      /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
      #[arg(long, value_name = "AGE", value_parser = parse_age)]
      pub older_than: Option<Duration>,

      /// Only files smaller than this, like 500, 10K, 5M or 1G
      #[arg(long, value_name = "SIZE", value_parser = parse_size)]
      pub smaller_than: Option<u64>,
  }

  /// The orders `find --sort` can list files in.
  #[derive(Clone, Copy, Debug, ValueEnum)]
  pub enum Sort {
      /// By path, A to Z
      Path,
      /// Largest first
      Size,
      /// Least recently changed first
      Age,
  }

  /// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
  /// `5M`.
  pub fn parse_size(s: &str) -> Result<u64, String> {
      let (digits, unit) = split_number(s);
      let n: u64 = digits
          .parse()
          .map_err(|_| format!("`{s}` doesn't start with a number"))?;
      let unit: u64 = match unit {
          "" => 1,
          "K" => 1 << 10,
          "M" => 1 << 20,
          "G" => 1 << 30,
          _ => return Err(format!("`{unit}` isn't a unit: use K, M or G")),
      };
      n.checked_mul(unit)
          .ok_or_else(|| format!("`{s}` is too large"))
  }

  /// Parses an age: a number and a unit, `s`, `m`, `h` or `d`: `90s`, `30m`, `12h`, `7d`.
  pub fn parse_age(s: &str) -> Result<Duration, String> {
      let (digits, unit) = split_number(s);
      let n: u64 = digits
          .parse()
          .map_err(|_| format!("`{s}` doesn't start with a number"))?;
      let seconds: u64 = match unit {
          "s" => 1,
          "m" => 60,
          "h" => 60 * 60,
          "d" => 24 * 60 * 60,
          _ => return Err(format!("`{s}` needs a unit after the number: s, m, h or d")),
      };
      n.checked_mul(seconds)
          .map(Duration::from_secs)
          .ok_or_else(|| format!("`{s}` is too long"))
  }

  /// Splits `s` after its leading digits: `5M` into `5` and `M`.
  fn split_number(s: &str) -> (&str, &str) {
      let unit = s.trim_start_matches(|c: char| c.is_ascii_digit());
      s.split_at(s.len() - unit.len())
  }

  impl Command {
      /// Which files the command works on: every command has a filter.
      fn filter(&self) -> &Filter {
          match self {
              Command::Find { filter, .. }
              | Command::Stats { filter, .. }
              | Command::Clean { filter, .. } => filter,
          }
      }
  }

  impl Cli {
      /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
      /// commands, so neither command sees both.
      pub fn validate(self) -> Result<Cli, clap::Error> {
          if self.quiet && self.verbose > 0 {
              return Err(Cli::command().error(
                  ErrorKind::ArgumentConflict,
                  "the argument '--quiet' cannot be used with '--verbose'",
              ));
          }
          let filter = self.command.filter();
          if let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than)
              && smaller <= larger
          {
              return Err(Cli::command().error(
                  ErrorKind::ArgumentConflict,
                  format!(
                      "--smaller-than ({smaller} bytes) has to be larger than --larger-than ({larger} bytes)"
                  ),
              ));
          }
          Ok(self)
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn cli_is_consistent() {
          Cli::command().debug_assert();
      }

      #[test]
      fn sizes_and_ages() {
          let cli =
              Cli::try_parse_from(["sweep", "find", "--larger-than", "5M", "--older-than", "7d"])
                  .unwrap();
          let Command::Find { filter, .. } = cli.command else {
              panic!("not find: {:?}", cli.command);
          };
          assert_eq!(filter.larger_than, Some(5 * 1024 * 1024));
          assert_eq!(
              filter.older_than,
              Some(Duration::from_secs(7 * 24 * 60 * 60))
          );
          assert_eq!(filter.paths, [PathBuf::from(".")]);
      }

      #[test]
      fn quiet_and_verbose_conflict() {
          for args in [["sweep", "-q", "find", "-v"], ["sweep", "find", "-q", "-v"]] {
              let e = Cli::try_parse_from(args)
                  .and_then(Cli::validate)
                  .unwrap_err();
              assert_eq!(e.kind(), ErrorKind::ArgumentConflict, "{args:?}");
          }
      }
  }
  RS
  cat > src/stats.rs <<'RS'
  //! Counting the files that match, by extension.

  use std::collections::BTreeMap;
  use std::io::{self, Write};

  use serde::Serialize;

  use crate::show;
  use crate::walk::Found;

  /// How many files, and their total size in bytes.
  #[derive(Default, Serialize)]
  struct Count {
      files: usize,
      bytes: u64,
  }

  /// The counts for each extension, and for all the files: what `stats --json` prints.
  #[derive(Serialize)]
  struct Stats {
      extensions: BTreeMap<String, Count>,
      total: Count,
  }

  /// Counts the files by extension. Files with no extension count under `-`.
  fn count(found: &[Found]) -> Stats {
      let mut extensions: BTreeMap<String, Count> = BTreeMap::new();
      for f in found {
          let ext = match f.path.extension() {
              Some(e) => e.to_string_lossy().into_owned(),
              None => "-".to_string(),
          };
          let count = extensions.entry(ext).or_default();
          count.files += 1;
          count.bytes += f.size;
      }
      let total = Count {
          files: found.len(),
          bytes: found.iter().map(|f| f.size).sum(),
      };
      Stats { extensions, total }
  }

  /// Writes to `out` a line for each extension, in order, with how many files have it and their total
  /// size, then a line for all of them. With `json`, writes the counts as one JSON object instead.
  pub fn print(found: &[Found], json: bool, out: &mut impl Write) -> io::Result<()> {
      let stats = count(found);
      if json {
          serde_json::to_writer(&mut *out, &stats)?;
          return out.write_all(b"\n");
      }
      for (ext, count) in &stats.extensions {
          writeln!(
              out,
              "{ext:<8} {:>5} {:>6}",
              count.files,
              show::size(count.bytes)
          )?;
      }
      writeln!(
          out,
          "{:<8} {:>5} {:>6}",
          "total",
          stats.total.files,
          show::size(stats.total.bytes)
      )
  }
  RS
  cat > src/main.rs <<'RS'
  //! sweep: finds the files that clutter a directory tree, and cleans them up.

  mod clean;
  mod cli;
  mod json;
  mod rules;
  mod show;
  mod stats;
  mod walk;

  use std::cmp::Reverse;
  use std::env;
  use std::fs::File;
  use std::io::{self, BufWriter, Write};
  use std::os::unix::ffi::OsStrExt;
  use std::path::{Path, PathBuf};
  use std::process;
  use std::time::{SystemTime, UNIX_EPOCH};

  use clap::Parser;

  use crate::cli::{Cli, Command, Sort};
  use crate::walk::Found;

  fn main() {
      let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
      let mut out = BufWriter::new(io::stdout().lock());
      match run(&cli, &mut out).and_then(|()| out.flush()) {
          Ok(()) => {}
          // whatever reads the output stopped reading, as `head` does once it has its lines
          Err(e) if e.kind() == io::ErrorKind::BrokenPipe => {}
          Err(e) => {
              eprintln!("sweep: {e}");
              process::exit(1);
          }
      }
  }

  /// Runs the command, and writes what it prints to `out`.
  fn run(cli: &Cli, out: &mut impl Write) -> io::Result<()> {
      match &cli.command {
          Command::Find { filter, sort, json } => {
              let mut found = walk::find(filter, cli.zero_terminated)?;
              match sort {
                  Sort::Path => found.sort_by(|a, b| a.path.cmp(&b.path)),
                  Sort::Size => found.sort_by_key(|f| Reverse(f.size)),
                  Sort::Age => found.sort_by_key(|f| Reverse(f.age)),
              }
              if *json {
                  return print_json(&found, out);
              }
              // with -z, each path is written as its bytes and ends with a NUL, for programs to read
              let end = if cli.zero_terminated { b'\0' } else { b'\n' };
              for f in &found {
                  if cli.verbose > 0 {
                      write!(
                          out,
                          "{:03o} {:>5} {:>4} ",
                          f.mode & 0o777,
                          show::size(f.size),
                          show::age(f.age)
                      )?;
                  }
                  if cli.zero_terminated {
                      out.write_all(f.path.as_os_str().as_bytes())?;
                  } else {
                      write!(out, "{}", f.path.display())?;
                  }
                  out.write_all(&[end])?;
              }
          }
          Command::Stats {
              filter,
              output,
              json,
          } => {
              let found = walk::find(filter, cli.zero_terminated)?;
              match output {
                  Some(path) if path != Path::new("-") => {
                      let file = File::create(path).map_err(|e| {
                          io::Error::new(e.kind(), format!("{}: {e}", path.display()))
                      })?;
                      let mut file = BufWriter::new(file);
                      stats::print(&found, *json, &mut file)?;
                      // a BufWriter's drop ignores an error writing out what's left; flush reports it
                      file.flush()?;
                  }
                  _ => stats::print(&found, *json, out)?,
              }
          }
          Command::Clean {
              filter,
              delete,
              trash_dir,
              dry_run,
              ..
          } => {
              let found = walk::find(filter, cli.zero_terminated)?;
              let trash = if *delete {
                  None
              } else {
                  // each clean gets a directory of its own in the trash, named for when it ran
                  let dir = trash_dir.clone().unwrap_or_else(default_trash);
                  let now = SystemTime::now()
                      .duration_since(UNIX_EPOCH)
                      .unwrap_or_default();
                  Some(dir.join(now.as_secs().to_string()))
              };
              let (count, bytes) = clean::clean(&found, trash.as_deref(), *dry_run, out)?;
              let done = match (*dry_run, &trash) {
                  (true, _) => "would clean",
                  (false, Some(_)) => "moved",
                  (false, None) => "deleted",
              };
              writeln!(out, "{done} {}, {}", show::files(count), show::size(bytes))?;
              if let (false, Some(run)) = (*dry_run, &trash)
                  && count > 0
              {
                  writeln!(out, "to {}", run.display())?;
              }
          }
      }
      Ok(())
  }

  /// Writes the files as JSON Lines: a JSON object on each line, which a program can read one line
  /// at a time.
  fn print_json(found: &[Found], out: &mut impl Write) -> io::Result<()> {
      for f in found {
          serde_json::to_writer(&mut *out, &json::Entry::from(f))?;
          out.write_all(b"\n")?;
      }
      Ok(())
  }

  /// The trash directory when there's no `--trash-dir`: `~/.local/share/sweep/trash`.
  fn default_trash() -> PathBuf {
      env::home_dir()
          .unwrap_or_default()
          .join(".local/share/sweep/trash")
  }
  RS
```

```task
id: rule-numbers
title: Numbers in rules
goal: |
  In a rules file, `larger-than = 5242880` is an error, because `Size` is read from a string. Let a rule give its sizes as a number of bytes, and its age as a number of seconds, as well as the strings it takes now, in `~/lab/sweep`'s `src/rules.rs`:

  - `larger-than = 5242880` matches the files larger than 5242880 bytes, as `larger-than = "5M"` does, and `smaller-than = 100` matches the files smaller than 100 bytes.
  - `older-than = 86400` matches the files older than 86400 seconds, a day, as `older-than = "1d"` does.
  - Strings work as they do now.
  - A number below 0, like `-5`, or one with a fraction, like `1.5`, is an error whose message has the line it's on, and exit status 1.

  `cargo test` still passes.
hints:
  - "An untagged enum with a variant for each shape reads either: `Number(u64)` and `Text(String)`. Serde tries them in order. `try_from` can name that enum, in place of `String`, for both `Size` and `Age`."
  - "A `u64` can't hold `-5`, and an integer can't hold `1.5`, so neither matches a variant, and the error has its line from toml, as the others do. `Duration::from_secs` makes an age from a number of seconds."
  - "When no variant matches, serde's error says only that the data didn't match the enum. The container attribute `expecting = \"…\"` replaces that message with yours."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep2.sh
  sweep_at 7
checks:
  - name: "`larger-than` and `smaller-than` take a number of bytes"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      G=/var/tmp/sweep-r; rm -rf $G; mkdir -p $G; R=/var/tmp/sweep-r.toml
      truncate -s 6M $G/big.bin; truncate -s 2M $G/mid.dat; touch -d '3 days ago' $G/mid.dat
      truncate -s 10 $G/old.log; touch -d '2 days ago' $G/old.log; truncate -s 20 $G/new.log
      printf '%s\n' '[rules.big]' 'larger-than = 5242880' > $R; $b find --rules $R $G 2>&1
      printf '%s\n' '[rules.small]' 'smaller-than = 100' > $R; $b find --rules $R $G 2>&1
    expect: "/var/tmp/sweep-r/big.bin\n/var/tmp/sweep-r/new.log\n/var/tmp/sweep-r/old.log"
    timeout: 180
  - name: "`older-than` takes a number of seconds"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      G=/var/tmp/sweep-r; rm -rf $G; mkdir -p $G; R=/var/tmp/sweep-r.toml
      truncate -s 6M $G/big.bin; truncate -s 2M $G/mid.dat; touch -d '3 days ago' $G/mid.dat
      truncate -s 10 $G/old.log; touch -d '2 days ago' $G/old.log; truncate -s 20 $G/new.log
      printf '%s\n' '[rules.old]' 'older-than = 86400' > $R; $b find --rules $R $G 2>&1
      printf '%s\n' '[rules.old-logs]' 'extensions = ["log"]' 'older-than = 86400' > $R; $b find --rules $R $G 2>&1
    expect: "/var/tmp/sweep-r/mid.dat\n/var/tmp/sweep-r/old.log\n/var/tmp/sweep-r/old.log"
    timeout: 180
  - name: "Strings still work"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      G=/var/tmp/sweep-r; rm -rf $G; mkdir -p $G; R=/var/tmp/sweep-r.toml
      truncate -s 6M $G/big.bin; truncate -s 2M $G/mid.dat; touch -d '3 days ago' $G/mid.dat
      truncate -s 10 $G/old.log; touch -d '2 days ago' $G/old.log; truncate -s 20 $G/new.log
      printf '%s\n' '[rules.big]' 'larger-than = "1M"' '' '[rules.old]' 'older-than = "1d"' > $R
      $b find --json --rules $R $G 2>&1 | jq -r '"\(.path.text) \(.rule)"'
    expect: "/var/tmp/sweep-r/big.bin big\n/var/tmp/sweep-r/mid.dat big\n/var/tmp/sweep-r/old.log old"
    timeout: 180
  - name: "A number below 0 is an error with its line, and status 1"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      G=/var/tmp/sweep-r; rm -rf $G; mkdir -p $G; R=/var/tmp/sweep-r.toml
      truncate -s 6M $G/big.bin; truncate -s 2M $G/mid.dat; touch -d '3 days ago' $G/mid.dat
      truncate -s 10 $G/old.log; touch -d '2 days ago' $G/old.log; truncate -s 20 $G/new.log
      printf '%s\n' '[rules.big]' 'larger-than = -5' > $R
      err=$($b find --rules $R $G 2>&1 > /dev/null); st=$?
      case $err in *"line 2"*) echo "names line 2, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "names line 2, exit status 1"
    timeout: 180
  - name: "A number with a fraction is an error with its line, and status 1"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      G=/var/tmp/sweep-r; rm -rf $G; mkdir -p $G; R=/var/tmp/sweep-r.toml
      truncate -s 6M $G/big.bin; truncate -s 2M $G/mid.dat; touch -d '3 days ago' $G/mid.dat
      truncate -s 10 $G/old.log; touch -d '2 days ago' $G/old.log; truncate -s 20 $G/new.log
      printf '%s\n' '[rules.old]' 'extensions = ["log"]' 'older-than = 1.5' > $R
      err=$($b find --rules $R $G 2>&1 > /dev/null); st=$?
      case $err in *"line 3"*) echo "names line 3, exit status $st" ;; *) echo "exit status $st, the error: $err" ;; esac
    expect: "names line 3, exit status 1"
    timeout: 180
  - name: "`cargo test` passes"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      log=$(cargo test --offline -q --target-dir $T 2>&1) && echo "tests: pass" || printf '%s\n' "$log" | grep -E 'panicked|^error' | head -n 3
    expect: "tests: pass"
    timeout: 240
solution: |
  cd /home/learner/lab/sweep
  cat > src/rules.rs <<'RS'
  //! Rules: named sets of filters, read from a TOML file with `--rules`.

  use std::collections::BTreeMap;
  use std::ffi::OsStr;
  use std::fs;
  use std::io;
  use std::path::Path;
  use std::time::Duration;

  use serde::Deserialize;

  use crate::cli::{parse_age, parse_size};
  use crate::walk::Found;

  /// A rules file: its rules, by name, each in a table of its own, `[rules.NAME]`.
  #[derive(Deserialize)]
  #[serde(deny_unknown_fields)]
  pub struct Rules {
      #[serde(default)]
      rules: BTreeMap<String, Rule>,
  }

  /// One rule: the filters a file has to pass, written as on the command line.
  #[derive(Deserialize)]
  #[serde(rename_all = "kebab-case", deny_unknown_fields)]
  struct Rule {
      #[serde(default)]
      extensions: Vec<String>,
      larger_than: Option<Size>,
      smaller_than: Option<Size>,
      older_than: Option<Age>,
  }

  /// A value a size or an age can be written as: a number, or a string as on the command line.
  /// Untagged, so serde tries a number first, then a string, and says `expecting` when neither fits.
  #[derive(Deserialize)]
  #[serde(
      untagged,
      expecting = "expected a number that's 0 or more, or a string like 5M or 1d"
  )]
  enum Value {
      Number(u64),
      Text(String),
  }

  /// A size in bytes: a number of bytes, like `5242880`, or a string as for `--larger-than`, like
  /// `"5M"`.
  #[derive(Clone, Copy, Deserialize)]
  #[serde(try_from = "Value")]
  struct Size(u64);

  impl TryFrom<Value> for Size {
      type Error = String;

      fn try_from(v: Value) -> Result<Size, String> {
          match v {
              Value::Number(n) => Ok(Size(n)),
              Value::Text(s) => parse_size(&s).map(Size),
          }
      }
  }

  /// An age: a number of seconds, like `86400`, or a string as for `--older-than`, like `"1d"`.
  #[derive(Clone, Copy, Deserialize)]
  #[serde(try_from = "Value")]
  struct Age(Duration);

  impl TryFrom<Value> for Age {
      type Error = String;

      fn try_from(v: Value) -> Result<Age, String> {
          match v {
              Value::Number(n) => Ok(Age(Duration::from_secs(n))),
              Value::Text(s) => parse_age(&s).map(Age),
          }
      }
  }

  impl Rules {
      /// Reads a rules file. An error names the file, and a mistake in it says where it is.
      pub fn load(path: &Path) -> io::Result<Rules> {
          let text = fs::read_to_string(path)
              .map_err(|e| io::Error::new(e.kind(), format!("{}: {e}", path.display())))?;
          toml::from_str(&text).map_err(|e| {
              // toml's message ends with a newline, after the line it points at
              let message = e.to_string();
              let message = format!("{}: {}", path.display(), message.trim_end());
              io::Error::new(io::ErrorKind::InvalidData, message)
          })
      }

      /// The name of the first rule a file matches, in the order of their names.
      pub fn matching(&self, f: &Found) -> Option<&str> {
          self.rules
              .iter()
              .find(|(_, rule)| rule.matches(f))
              .map(|(name, _)| name.as_str())
      }
  }

  impl Rule {
      /// Whether a file passes all of the rule's filters. A filter the rule doesn't have lets every
      /// file through, as on the command line.
      fn matches(&self, f: &Found) -> bool {
          self.larger_than.is_none_or(|n| f.size > n.0)
              && self.smaller_than.is_none_or(|n| f.size < n.0)
              && self.older_than.is_none_or(|a| f.age > a.0)
              && (self.extensions.is_empty()
                  || self
                      .extensions
                      .iter()
                      .any(|x| f.path.extension() == Some(OsStr::new(x))))
      }
  }
  RS
```
