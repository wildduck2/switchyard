---
id: clap
title: "Arguments with clap"
summary: "A program gets its arguments as a list of strings, and everything else, like flags, values, defaults and help, is convention. This lesson starts `sweep`, the tool the module builds, from `std::env::args`, then hands the parsing to clap's derive API: options with defaults and value names, value parsers for sizes and ages, an enum of choices, three subcommands that share a flattened filter, global flags that count, and the tests that find the mistakes clap can't."
minutes: 50
objectives:
  - "Read a program's arguments with `std::env::args` and `args_os`, and say why one panics where the other doesn't"
  - "Describe a command line as a struct that derives `Parser`, with doc comments as its help"
  - "Choose a field's type, `bool`, `Option<T>`, `Vec<T>` or a count, by how often the argument can appear"
  - "Parse values that aren't strings with `value_parser`, a function of your own, or a `ValueEnum`"
  - "Split a program into subcommands that share options through `#[command(flatten)]`, with global flags beside them"
  - "Test a parser with `Command::debug_assert` and `try_parse_from`, and check in code what clap can't"
sources:
  - title: "Command Line Applications in Rust: Parsing command-line arguments"
    url: https://rust-cli.github.io/book/tutorial/cli-args.html
  - title: "clap: Derive reference"
    url: https://docs.rs/clap/latest/clap/_derive/index.html
  - title: "clap: Derive tutorial"
    url: https://docs.rs/clap/latest/clap/_derive/_tutorial/index.html
  - title: "std::env::args"
    url: https://doc.rust-lang.org/std/env/fn.args.html
resources:
  - title: "Command Line Interface Guidelines"
    url: https://clig.dev/
    kind: article
    note: "A guide to what makes a command line program pleasant to use: help text, errors, flags, subcommands, output and exit codes. The rest of this module keeps coming back to its advice."
  - title: "clap's git-derive example"
    url: https://github.com/clap-rs/clap/blob/master/examples/git-derive.rs
    kind: reference
    note: "A small `git` with subcommands, nested subcommands and external ones, all with the derive API: the shapes this lesson doesn't need."
---

## The program this module builds

Every lesson in this module works on one program, `sweep`. It finds the files that clutter a directory tree, like build output, logs, editor backups and caches, says how much space they take, and cleans them up. Each lesson adds what its topic needs:

| Lesson | What `sweep` gets |
|---|---|
| 1, this one | its command line: subcommands, options, help and errors |
| 2 | a walk over the directory tree, with metadata, and a clean that moves files to a trash directory |
| 3 | buffered output, and file lists read from a file or a pipe |
| 4 | JSON output and a TOML file of rules |
| 5 | `git` as a child process, to skip what a repository ignores |
| 6 | Ctrl-C, exit codes, colour and a progress bar |
| 7 | a config file, a man page, shell completions and a static binary |

This lesson is about the first thing every command line program does: turn its arguments into values. By its end, `sweep` has three subcommands that share a set of filters, takes sizes like `5M` and ages like `7d`, prints help and errors that read like any other tool's, and prints what it parsed. Lesson 2 makes `find` find something.

## Arguments are strings

`cargo new` makes the project, in `~/lab`:

```console runnable
$ cargo new sweep
    Creating binary (application) `sweep` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

The standard library hands a program its arguments through `std::env::args`, an iterator of `String`s. A first `src/main.rs` prints each one with its index, and `cargo run` passes everything after `--` to the program instead of reading it itself:

```console runnable
$ cat src/main.rs
use std::env;

fn main() {
    for (i, arg) in env::args().enumerate() {
        println!("{i}: {arg:?}");
    }
}
$ cargo run -q -- find ~/lab 'two words' --larger-than=5M -e log
0: "target/debug/sweep"
1: "find"
2: "/home/learner/lab"
3: "two words"
4: "--larger-than=5M"
5: "-e"
6: "log"
```

- Index 0 is the program's own path, as it was started: `target/debug/sweep`, relative, because `cargo run` started it from the project. The standard library's docs warn that it "can be set to arbitrary text, and might not even exist", so it's for messages, not for finding files.
- `~/lab` arrived as `/home/learner/lab`. The shell expanded the `~` before the program started, as it expands `*` and `$HOME`. The program never sees the `~`.
- `'two words'` is one argument, and the quotes are gone: the shell split the line at spaces outside quotes, and removed the quotes.
- `--larger-than=5M` is one string. Nothing in the operating system knows that it's an option with a value. That, `-e log` being an option and its value, and `find` being a command, are conventions the program has to implement.

That's the whole interface: a list of strings. On Linux, it's not even a list of strings in Rust's sense, because an argument is a sequence of bytes that can be anything but a zero byte. `printf 'caf\351'` prints `caf` and the byte 0xE9, which is `é` in Latin-1 and not valid UTF-8 on its own:

```console runnable
$ cargo run -q -- $(printf 'caf\351')
0: "target/debug/sweep"

thread 'main' (10212) panicked at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/env.rs:878:51:
called `Result::unwrap()` on an `Err` value: "caf\xE9"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Index 0 printed, and the program panicked on the next one, as the docs say it will: "The returned iterator will panic during iteration if any argument to the process is not valid Unicode. If this is not desired, use the args_os function instead." `args_os` yields `OsString`s, which hold whatever bytes the operating system passed:

```console runnable
$ sed -n 4p src/main.rs
    for (i, arg) in env::args_os().enumerate() {
$ cargo run -q -- $(printf 'caf\351') café
0: "target/debug/sweep"
1: "caf\xE9"
2: "café"
```

`{:?}` shows the byte the `OsString` can't print as text as `\xE9`, and the real `café`, typed as UTF-8, as itself. File names on Linux are bytes too, so a program that takes paths should take them as `OsString`, or as `PathBuf`, which is a path built on one. Lesson 2 makes a file with a name like that, and finds it.

Splitting `--larger-than=5M` at the `=`, knowing that `-e` takes a value and `--hidden` doesn't, telling the user which option they misspelled, printing help: all of it can be written over `args_os`, and every program would write it again. The CLI book puts the better way like this: "Instead of thinking about them as a bunch of text, it often pays off to think of CLI arguments as a custom data type that represents the inputs to your program." clap turns that data type into the parser.

## clap

clap's derive API, which this lesson uses, is a feature that's off by default, so `cargo add` turns it on:

```console runnable
$ cargo add clap --features derive
    Updating crates.io index
      Adding clap v4.6.7 to dependencies
             Features:
             + color
             + derive
             + error-context
             + help
             + std
             + suggestions
             + usage
             - cargo
             - debug
             - deprecated
             - env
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
     Locking 21 packages to highest Rust 1.99.0 compatible versions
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
      Adding proc-macro2 v1.0.107
      Adding quote v1.0.47
      Adding strsim v0.11.1
      Adding syn v3.0.9
      Adding unicode-ident v1.0.27
      Adding utf8parse v0.2.2
      Adding windows-link v0.2.1
      Adding windows-sys v0.61.2
```

- `+` marks the features that will be on: clap's defaults, like `color` for coloured help and errors, `suggestions` for the tips that name a similar argument, and `usage` and `help` for the text they print, plus `derive`, asked for.
- `-` marks the ones that stay off. `env`, which lets an option fall back to an environment variable, comes back in lesson 7. `wrap_help` would wrap help text at the terminal's width. The `unstable-*` ones are previews of clap's next version.
- The second list is everything clap depends on, in the 21 packages `Cargo.lock` now pins. `anstream` and its `anstyle-*` helpers write the colours, `strsim` measures how similar two strings are, for the suggestions, and `clap_derive`, with `syn`, `quote` and `proc-macro2`, is the derive macro, which runs at compile time. The `windows-*` crates are only built for Windows targets.
- The highest versions compatible with Rust 1.99.0: cargo picks versions whose `rust-version` this toolchain satisfies.

## A first parser

The data type is a struct, and `#[derive(Parser)]` writes the parser for it:

```console runnable
$ cat src/main.rs
use std::path::PathBuf;

use clap::Parser;

/// Find the files that clutter a directory tree.
#[derive(Debug, Parser)]
struct Cli {
    /// The directories to search
    paths: Vec<PathBuf>,

    /// Only files with this extension
    #[arg(short, long)]
    ext: Option<String>,

    /// Look in hidden files and directories too
    #[arg(long)]
    hidden: bool,
}

fn main() {
    let cli = Cli::parse();
    println!("{cli:#?}");
}
$ cargo run -q -- ~/lab /var/tmp --ext log
Cli {
    paths: [
        "/home/learner/lab",
        "/var/tmp",
    ],
    ext: Some(
        "log",
    ),
    hidden: false,
}
```

- `#[derive(Debug, Parser)]` writes, among other things, `Cli::parse()`, which reads `std::env::args_os()`, parses it into a `Cli` or prints an error and exits. `Debug` is for the `println!` at the end, which shows what was parsed. Until lesson 2, that's all `sweep` does.
- The doc comments are the help: `/// Find the files...` on the struct is the program's description, and the one on each field is that argument's.
- `paths` has no `#[arg]` attribute, so it's a positional argument: whatever isn't an option. It's a `Vec`, so it takes any number of values, including none.
- `#[arg(short, long)]` makes `ext` an option, with a short name and a long one. Neither has a value given, so clap derives them from the field's name: `-e` and `--ext`. It's an `Option<String>`, so it's optional and takes a value.
- `hidden` is a `bool` with `#[arg(long)]`: a flag, `--hidden`, with no value. It's `true` when it's there.

The field's type says how often the argument can appear, and whether it's required. The derive reference has a table of them; these are the rows this lesson uses:

| Field type | clap reads it as |
|---|---|
| `bool` | a flag: `true` when given |
| `Option<T>` | an optional argument with a value |
| `T` | a required argument with a value, unless it has a default |
| `Vec<T>` | an argument that can appear any number of times |

`cargo run -q -- ~/lab /var/tmp --ext log` parsed into the struct: two paths and an extension. The paths came out as `PathBuf`s. clap parses each field's type with a value parser it picks for the type, and the one for `PathBuf` takes the `OsString` as it is, so a path that isn't UTF-8 gets through, where a `String` field would refuse it with an error.

`--help` is there without being asked for:

```console runnable
$ cargo run -q -- --help
Find the files that clutter a directory tree

Usage: sweep [OPTIONS] [PATHS]...

Arguments:
  [PATHS]...  The directories to search

Options:
  -e, --ext <EXT>  Only files with this extension
      --hidden     Look in hidden files and directories too
  -h, --help       Print help
```

The first line is the struct's doc comment. `Usage:` is built from the fields: `[OPTIONS]` for the options, and `[PATHS]...` for the positional one, in brackets because it's optional, with `...` because it repeats. `<EXT>` is the name of `--ext`'s value, from the field's name.

The mistakes are handled too:

```console runnable
$ cargo run -q -- --exe log; echo "exit status: $?"
error: unexpected argument '--exe' found

  tip: a similar argument exists: '--ext'

Usage: sweep --ext <EXT> [PATHS]...

For more information, try '--help'.
exit status: 2
$ cargo run -q -- --ext; echo "exit status: $?"
error: a value is required for '--ext <EXT>' but none was supplied

For more information, try '--help'.
exit status: 2
$ cargo run -q -- --help > /dev/null; echo "exit status: $?"
exit status: 0
```

- `--exe` isn't an option, and clap says so, then finds the one that's close and suggests it. The usage line under the error is the usage that the arguments it understood fit: `--ext <EXT> [PATHS]...`.
- `--ext` with nothing after it is an error too, because `ext` is an `Option<String>`: when it's there, it has a value.
- Errors exit with status 2, and `--help` with 0. 2 is the convention for a command line the program couldn't make sense of, which is what scripts that call `sweep` will test for. Lesson 6 has the rest of the exit codes.

`Cli::parse()` printed those and exited, so `main` never ran. The CLI book's note on `parse` says when that's right: "The parse method is meant to be used in your main function. When it fails, it will print out an error or help message and immediately exit the program." Anywhere else, like in a test, `try_parse` and `try_parse_from` return the error instead. The last section uses them.

## A shorter way to run it

`cargo run -q --` is long to type before every command. An alias in the terminal runs `sweep` from anywhere, by pointing cargo at the project's manifest:

```console
$ alias sweep='cargo run -q --manifest-path ~/lab/sweep/Cargo.toml --'
```

It lasts until the terminal closes. To keep it, add the same line to `~/.zshrc`. `cargo run` still rebuilds the program when the source changes, so the alias always runs the latest code. From here on, the commands use it:

```console runnable
$ sweep --hidden -e log
Cli {
    paths: [],
    ext: Some(
        "log",
    ),
    hidden: true,
}
```

`paths` is empty, because nothing that wasn't an option was given. A search of nothing isn't useful: the next section gives it a default.

## Options

The paths get a default, and the extension becomes a list, since cleaning `.log` and `.tmp` files in one go is the usual case:

```console runnable
$ sed -n '/^struct Cli/,/^}/p' src/main.rs
struct Cli {
    /// The directories to search
    #[arg(default_value = ".")]
    paths: Vec<PathBuf>,

    /// Only files with this extension; repeat it, or separate several with commas
    #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
    extensions: Vec<String>,

    /// Look in hidden files and directories too
    #[arg(long)]
    hidden: bool,
}
$ sweep -e log,tmp --ext bak
Cli {
    paths: [
        ".",
    ],
    extensions: [
        "log",
        "tmp",
        "bak",
    ],
    hidden: false,
}
```

- `default_value` makes the current directory, `.`, the path when none is given. The default is a string, parsed the way a value from the command line would be, into a `PathBuf`.
- The field is now `extensions`, a `Vec<String>`, since it holds several. The option stays `--ext`, set with `long = "ext"`, because that's the name the user types, and `value_name = "EXT"` keeps the name of its value in the help. Without those two, they'd be `--extensions` and `<EXTENSIONS>`.
- `short` alone still gives `-e`: the derive reference's rule for it is "Without <char>: defaults to first character in the case-converted field name", and `extensions` starts with an `e` too.
- `value_delimiter = ','` splits each value at commas, so `-e log,tmp --ext bak` collects all three. A `Vec<T>` field takes the option any number of times, and each one adds to it.

The help shows the default:

```console runnable
$ sweep -h
Find the files that clutter a directory tree

Usage: sweep [OPTIONS] [PATHS]...

Arguments:
  [PATHS]...  The directories to search [default: .]

Options:
  -e, --ext <EXT>  Only files with this extension; repeat it, or separate several with commas
      --hidden     Look in hidden files and directories too
  -h, --help       Print help
```

## Values that aren't strings

Three more options for the filter: how deep to look, and the size and age a file has to pass. Each has a type that isn't a string, so each needs a parser. In `src/main.rs`, the struct gets three fields, after `hidden`, and `use std::time::Duration;` goes at the top:

```rust
    /// How many directories deep to look; 1 is only the paths themselves
    #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
    max_depth: Option<u32>,

    /// Only files larger than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    larger_than: Option<u64>,

    /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
    #[arg(long, value_name = "AGE", value_parser = parse_age)]
    older_than: Option<Duration>,
```

The two parsers are functions, after the struct:

```rust
/// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
/// `5M`.
fn parse_size(s: &str) -> Result<u64, String> {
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
fn parse_age(s: &str) -> Result<Duration, String> {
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
```

- `value_parser = ...` sets the parser for one argument. Left out, clap picks one for the field's type with the `value_parser!` macro, which is how `u32` would have been parsed anyway. `value_parser!(u32).range(1..)` is that same parser with a range check added, because a depth of 0 would search nothing.
- A function `fn(&str) -> Result<T, E>` is a value parser too, when `E` converts into a boxed error, as `String` does. clap calls it with the option's value and stores the `T` in the field, so `larger_than` holds bytes and `older_than` a `Duration`: no code after parsing has to know about `5M`.
- `split_number` cuts the string after its digits. `trim_start_matches` takes them off the front, so what's left is the unit, and its length says where the digits end. `split_at` takes a byte index, and digits are one byte each in UTF-8, so the index is at a character boundary.
- The units are powers of two, `1 << 20` for `M`, as `du` and `ls -h` count. `checked_mul` returns `None` if the product overflows a `u64`, instead of wrapping around to a small number in a release build. The error says so.

```console runnable
$ sweep --max-depth 2 --larger-than 5M --older-than 7d
Cli {
    paths: [
        ".",
    ],
    extensions: [],
    hidden: false,
    max_depth: Some(
        2,
    ),
    larger_than: Some(
        5242880,
    ),
    older_than: Some(
        604800s,
    ),
}
```

5M became 5242880 bytes, and 7d became 604800 seconds, which is how `Duration`'s `Debug` prints it. Each mistake gets an error with its own message after clap's:

```console runnable
$ sweep --max-depth 0
error: invalid value '0' for '--max-depth <N>': 0 is not in 1..=4294967295

For more information, try '--help'.
$ sweep --max-depth two
error: invalid value 'two' for '--max-depth <N>': invalid digit found in string

For more information, try '--help'.
$ sweep --larger-than 5MB
error: invalid value '5MB' for '--larger-than <SIZE>': `MB` isn't a unit: use K, M or G

For more information, try '--help'.
$ sweep --older-than 7
error: invalid value '7' for '--older-than <AGE>': `7` needs a unit after the number: s, m, h or d

For more information, try '--help'.
$ sweep --larger-than 99999999999G
error: invalid value '99999999999G' for '--larger-than <SIZE>': `99999999999G` is too large

For more information, try '--help'.
```

- `0` fails the range check. The upper end, 4294967295, is the largest `u32`.
- `two` fails `u32`'s own parsing, and clap shows `ParseIntError`'s message: invalid digit found in string.
- The other three are the `Err` strings from `parse_size` and `parse_age`. clap puts them after the option and its value, so the message only has to say what's wrong with the value.

All five exit with status 2, like any other error that comes out of parsing.

## A fixed set of choices

`find` will list files in an order: by path, by size or by age. A `String` would take any word and leave the program to check it. An enum takes only the three, and `#[derive(ValueEnum)]` makes clap parse it. In `src/main.rs`, `use clap::Parser;` becomes `use clap::{Parser, ValueEnum};`, and the struct gets a field and an enum after it:

```rust
    /// How to order the files
    #[arg(long, value_enum, default_value_t = Sort::Path)]
    sort: Sort,
}

/// The orders `--sort` can list files in.
#[derive(Clone, Copy, Debug, ValueEnum)]
enum Sort {
    /// By path, A to Z
    Path,
    /// Largest first
    Size,
    /// Least recently changed first
    Age,
}
```

- `ValueEnum` names each variant's value after the variant, in kebab case: `path`, `size` and `age`. The variants' doc comments describe them in the help.
- `value_enum` tells the field to parse with it, and `default_value_t = Sort::Path` gives it a default as a Rust value, where `default_value` took a string. `sort` is a plain `Sort`, not an `Option`, because there's always one.

```console runnable
$ sweep --sort size | grep sort
    sort: Size,
$ sweep --sort largest
error: invalid value 'largest' for '--sort <SORT>'
  [possible values: path, size, age]

  tip: a similar value exists: 'age'

For more information, try '--help'.
$ sweep --sort siz
error: invalid value 'siz' for '--sort <SORT>'
  [possible values: path, size, age]

  tip: a similar value exists: 'size'

For more information, try '--help'.
$ sweep --help | sed -n '/--sort/,/^ *-h/p'
      --sort <SORT>
          How to order the files

          Possible values:
          - path: By path, A to Z
          - size: Largest first
          - age:  Least recently changed first
          
          [default: path]

  -h, --help
```

- `size` parsed into `Sort::Size`, and `grep` picked its line out of the `Debug` output.
- `largest` isn't one, so the error lists the three that are. The tip guesses `age`, by how similar the strings are, which for `largest` isn't much of a guess.
- `siz` is a typo of `size`, and the tip finds it.
- In `--help`, the option lists its values with their doc comments, and its default under them. That's the long help, which `--help` prints and `-h` doesn't: when an option has more to say than fits on a line, every option gets its name on a line of its own and its help under it, as `--sort` and `-h` do here. `-h` prints the short help, a line per option, as the earlier ones did.

## Subcommands

`sweep` does three different things with the same filters: lists the files, counts them, and cleans them up. Each is a subcommand, like `git commit` and `git log`, with its own options. The filter's options are the same for all three, so they move into a struct of their own, and each subcommand takes it with `#[command(flatten)]`. The whole of `src/main.rs`:

```console runnable
$ cat src/main.rs
//! sweep: finds the files that clutter a directory tree, and cleans them up.

use std::path::PathBuf;
use std::time::Duration;

use clap::{Args, Parser, Subcommand, ValueEnum};

/// Find the files that clutter a directory tree, and clean them up.
#[derive(Debug, Parser)]
#[command(version, about)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// List the files that match
    Find {
        #[command(flatten)]
        filter: Filter,

        /// How to order the files
        #[arg(long, value_enum, default_value_t = Sort::Path)]
        sort: Sort,
    },
    /// Count the files that match, and add up their sizes, by extension
    Stats {
        #[command(flatten)]
        filter: Filter,
    },
    /// Move the files that match to the trash
    Clean {
        #[command(flatten)]
        filter: Filter,

        /// Delete the files instead of moving them to the trash
        #[arg(long)]
        delete: bool,

        /// Say what would be cleaned, and clean nothing
        #[arg(short = 'n', long)]
        dry_run: bool,
    },
}

/// Which files match: the options `find`, `stats` and `clean` share.
#[derive(Debug, Args)]
struct Filter {
    /// The directories to search
    #[arg(default_value = ".")]
    paths: Vec<PathBuf>,

    /// Only files with this extension; repeat it, or separate several with commas
    #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
    extensions: Vec<String>,

    /// Look in hidden files and directories too
    #[arg(long)]
    hidden: bool,

    /// How many directories deep to look; 1 is only the paths themselves
    #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
    max_depth: Option<u32>,

    /// Only files larger than this, like 500, 10K, 5M or 1G
    #[arg(long, value_name = "SIZE", value_parser = parse_size)]
    larger_than: Option<u64>,

    /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
    #[arg(long, value_name = "AGE", value_parser = parse_age)]
    older_than: Option<Duration>,
}

/// The orders `find --sort` can list files in.
#[derive(Clone, Copy, Debug, ValueEnum)]
enum Sort {
    /// By path, A to Z
    Path,
    /// Largest first
    Size,
    /// Least recently changed first
    Age,
}

/// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
/// `5M`.
fn parse_size(s: &str) -> Result<u64, String> {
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
fn parse_age(s: &str) -> Result<Duration, String> {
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

fn main() {
    let cli = Cli::parse();
    println!("{cli:#?}");
}
$ sweep clean -n --ext log ~/lab
Cli {
    command: Clean {
        filter: Filter {
            paths: [
                "/home/learner/lab",
            ],
            extensions: [
                "log",
            ],
            hidden: false,
            max_depth: None,
            larger_than: None,
            older_than: None,
        },
        delete: false,
        dry_run: true,
    },
}
```

- `#[command(version, about)]` reads the version from `Cargo.toml`, so `--version` prints `sweep 0.1.0` and stays right when the version changes. `about` with no value takes the program's description from the `description` field of `Cargo.toml`, over the doc comment, when there is one. There isn't one yet, so the doc comment is still the description. Lesson 7 sets it.
- `#[command(subcommand)]` on `command` says that what follows the program's own options is a subcommand. The type is `Command`, an enum that derives `Subcommand`. Each variant is one subcommand, named after the variant in kebab case, `find`, `stats` and `clean`, and its doc comment is the subcommand's help.
- The variants are struct variants, and their fields are the subcommand's arguments, with the same `#[arg]` attributes as a struct's. `sort` moved into `Find`, the only one that lists, and `Clean` has `--delete` and `-n`/`--dry-run`.
- `Filter` derives `Args`: a set of arguments that isn't a whole command line, to be included in one. `#[command(flatten)]` includes it: its fields become the subcommand's own arguments, as if they'd been written in the variant.
- `command: Command` isn't an `Option`, so a subcommand is required.

`sweep clean -n --ext log ~/lab` put `-n` in `Clean`, and `--ext` and the path in its `Filter`. The help changes too:

```console runnable
$ sweep; echo "exit status: $?"
Find the files that clutter a directory tree, and clean them up

Usage: sweep <COMMAND>

Commands:
  find   List the files that match
  stats  Count the files that match, and add up their sizes, by extension
  clean  Move the files that match to the trash
  help   Print this message or the help of the given subcommand(s)

Options:
  -h, --help     Print help
  -V, --version  Print version
exit status: 2
$ sweep help clean
Move the files that match to the trash

Usage: sweep clean [OPTIONS] [PATHS]...

Arguments:
  [PATHS]...  The directories to search [default: .]

Options:
  -e, --ext <EXT>           Only files with this extension; repeat it, or separate several with commas
      --hidden              Look in hidden files and directories too
      --max-depth <N>       How many directories deep to look; 1 is only the paths themselves
      --larger-than <SIZE>  Only files larger than this, like 500, 10K, 5M or 1G
      --older-than <AGE>    Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
      --delete              Delete the files instead of moving them to the trash
  -n, --dry-run             Say what would be cleaned, and clean nothing
  -h, --help                Print help
$ sweep --version
sweep 0.1.0
$ sweep find --larger-than 1M --sort age -e tmp | head -n 3
Cli {
    command: Find {
        filter: Filter {
```

- `sweep` alone printed the help, and exited with status 2: the derive reference's table of subcommand types says a required subcommand implies `.subcommand_required(true).arg_required_else_help(true)`, and the second turns a command line with nothing on it into the help, as an error.
- `help` is a subcommand clap adds. `sweep help clean` prints the same as `sweep clean --help`: the flattened filter's options, then `Clean`'s own.
- `-V`/`--version` comes from the `version` attribute.
- `find` parsed `--larger-than`, `--sort` and `-e` in any order. `head` cut the output, which was all `Debug`.

The errors know about subcommands:

```console runnable
$ sweep fnd
error: unrecognized subcommand 'fnd'

  tip: a similar subcommand exists: 'find'

Usage: sweep <COMMAND>

For more information, try '--help'.
$ sweep --ext log find
error: unexpected argument '--ext' found

  tip: 'find --ext' exists

Usage: sweep <COMMAND>

For more information, try '--help'.
```

- `fnd` isn't a subcommand, and the tip finds `find`.
- `--ext log find` puts the option before the subcommand, where it isn't one: each subcommand's options belong to it, and the program's own options come before its name. clap knows `--ext` exists after `find`, and says so.

## Global options

Some options make sense with every subcommand, and before or after its name: how much to print, here. `-v` says more each time it's given, as `ssh -vvv` does, and `-q` prints only errors. Both go on `Cli`, before `command`:

```rust
struct Cli {
    /// Say more about what's happening; repeat for more
    #[arg(short, long, action = clap::ArgAction::Count, global = true)]
    verbose: u8,

    /// Print only errors
    #[arg(short, long, global = true, conflicts_with = "verbose")]
    quiet: bool,

    #[command(subcommand)]
    command: Command,
}
```

- `action = clap::ArgAction::Count` counts how many times the flag is given, into a `u8`. With no action, a `u8` field would take a value, like `--verbose 2`.
- `global = true` makes the option valid after the subcommand's name too, and its value lands on `Cli` wherever it was given.
- `conflicts_with = "verbose"` makes giving both an error. `"verbose"` is the other argument's id, which is its field's name.

```console runnable
$ sweep -v stats -vv | head -n 4
Cli {
    verbose: 2,
    quiet: false,
    command: Stats {
$ sweep stats -q -v
error: the argument '--quiet' cannot be used with '--verbose...'

Usage: sweep stats --quiet [PATHS]...

For more information, try '--help'.
$ sweep help | sed -n '/^Options/,$p'
Options:
  -v, --verbose...  Say more about what's happening; repeat for more
  -q, --quiet       Print only errors
  -h, --help        Print help
  -V, --version     Print version
```

- `-v` before `stats` and `-vv` after it added up to 2.
- `stats -q -v` is an error, and the usage line shows the arguments that were fine on their own.
- In the help, `--verbose...` has the `...` of an argument that can repeat.

## Testing the parser

The parser is code, and it can be wrong in ways that only show up for some command lines. clap checks the arguments it's given against each other when it builds a command, but only the command it builds, and only in debug builds. The tutorial's advice: "clap reports most development errors as debug_assert!s. Rather than checking every subcommand, you should have a test that calls Command::debug_assert". To see it find something, `Filter` gets a mistake on purpose: an option to skip directories by name, with `short`, after `hidden`:

```rust
    /// Skip files and directories with this name
    #[arg(short, long)]
    exclude: Vec<String>,
```

The test goes at the end of `src/main.rs`:

```console runnable
$ sed -n '/^#\[cfg(test)\]/,$p' src/main.rs
#[cfg(test)]
mod tests {
    use clap::CommandFactory;

    use super::*;

    #[test]
    fn cli_is_consistent() {
        Cli::command().debug_assert();
    }
}
$ cargo test -q 2>&1 | grep -v -E '^$|^running|^test result'
tests::cli_is_consistent --- FAILED
failures:
---- tests::cli_is_consistent stdout ----
thread 'tests::cli_is_consistent' (11280) panicked at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/clap_builder-4.6.7/src/builder/debug_asserts.rs:125:17:
Command find: Short option names must be unique for each argument, but '-e' is in use by both 'extensions' and 'exclude'
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
failures:
    tests::cli_is_consistent
error: test failed, to rerun pass `--bin sweep`
```

`Cli::command()` comes from the `CommandFactory` trait, which `Parser` derives: it builds the `clap::Command` that `parse` uses, and `debug_assert` builds every subcommand of it and checks each one. `use super::*` brings in everything `main.rs` has, its own `use` lines included, so the test module only needs its own import of `CommandFactory`, which `main.rs` doesn't have yet. The test failed: `exclude` starts with an `e` too, so `short` gave it `-e`, which `--ext` already has. The panic names the subcommand where it found the clash, `find`, the first one it checked.

Without the test, `sweep find` would have panicked in a debug build too, and a release build doesn't run these checks at all. `-x` is free:

```rust
    /// Skip files and directories with this name
    #[arg(short = 'x', long)]
    exclude: Vec<String>,
```

```console runnable
$ cargo test -q 2>&1 | grep -E '^test result'
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Then two tests of what the parser makes of command lines. `try_parse_from` takes the arguments as an iterator, the program's name first, and returns a `Result` instead of exiting:

```console runnable
$ sed -n '/fn sizes_and_ages/,$p' src/main.rs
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
        let e = Cli::try_parse_from(["sweep", "-q", "find", "-v"]).unwrap_err();
        assert_eq!(e.kind(), clap::error::ErrorKind::ArgumentConflict);
    }
}
$ cargo test -q 2>&1 | grep -v -E '^$|^running|^failures:$|^    tests::|RUST_BACKTRACE'
. 1/3
tests::quiet_and_verbose_conflict --- FAILED
.
---- tests::quiet_and_verbose_conflict stdout ----
thread 'tests::quiet_and_verbose_conflict' (11503) panicked at src/main.rs:174:68:
called `Result::unwrap_err()` on an `Ok` value: Cli { verbose: 1, quiet: true, command: Find { filter: Filter { paths: ["."], extensions: [], hidden: false, exclude: [], max_depth: None, larger_than: None, older_than: None }, sort: Path } }
test result: FAILED. 2 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
error: test failed, to rerun pass `--bin sweep`
```

- `sizes_and_ages` checks that the parsers turned `5M` and `7d` into numbers, and that `paths` got its default. `let ... else` takes the `Find` variant apart, or panics with what it got instead.
- `assert_eq!(filter.paths, [PathBuf::from(".")])` compares a `Vec` with an array, which works because `Vec<T>` implements `PartialEq` with arrays.
- `quiet_and_verbose_conflict` expects `-q find -v` to be an error. It isn't: `unwrap_err` panicked on an `Ok`, and printed the `Cli` it got, with `verbose: 1` and `quiet: true` both set.

`-q` and `-v` conflict when they're given together, as `stats -q -v` showed. These two weren't:

```console runnable
$ sweep -q find -v | head -n 4
Cli {
    verbose: 1,
    quiet: true,
    command: Find {
$ sweep -v find -q | head -n 4
Cli {
    verbose: 1,
    quiet: true,
    command: Find {
```

A global option is parsed by the command it's given to: `-q` before `find` by `sweep`, and `-v` after it by `find`. Each command checks its own arguments for conflicts, and each saw one of the two. clap copies the global values up to `Cli` after that, too late for the check. The test caught a case nobody would have thought to try by hand.

## Checking what clap can't

The check goes in code, run after parsing. It needs `ErrorKind` and `CommandFactory` in scope, so the `use` lines become:

```rust
use clap::error::ErrorKind;
use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};
```

`CommandFactory` is now imported at the top, so the test module's own `use clap::CommandFactory;` goes, and `use super::*` brings it in. The check is a method on `Cli`, and `main` calls it:

```console runnable
$ sed -n '/^impl Cli/,/^}/p' src/main.rs
impl Cli {
    /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
    /// commands, so neither command sees both.
    fn validate(self) -> Result<Cli, clap::Error> {
        if self.quiet && self.verbose > 0 {
            return Err(Cli::command().error(
                ErrorKind::ArgumentConflict,
                "the argument '--quiet' cannot be used with '--verbose'",
            ));
        }
        Ok(self)
    }
}
$ sed -n '/^fn main/,/^}/p' src/main.rs
fn main() {
    let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
    println!("{cli:#?}");
}
$ sed -n '/fn quiet_and_verbose_conflict/,/^    }/p' src/main.rs
    fn quiet_and_verbose_conflict() {
        for args in [["sweep", "-q", "find", "-v"], ["sweep", "find", "-q", "-v"]] {
            let e = Cli::try_parse_from(args)
                .and_then(Cli::validate)
                .unwrap_err();
            assert_eq!(e.kind(), ErrorKind::ArgumentConflict, "{args:?}");
        }
    }
$ cargo test -q 2>&1 | grep -E '^test result'
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ sweep -q find -v; echo "exit status: $?"
error: the argument '--quiet' cannot be used with '--verbose'

Usage: sweep [OPTIONS] <COMMAND>

For more information, try '--help'.
exit status: 2
```

- `Cli::command().error(kind, message)` makes a `clap::Error` like the ones clap makes, with its `error:` prefix, the usage line and the hint about `--help`. `ErrorKind::ArgumentConflict` is the kind clap uses for conflicts, so a caller that checks the kind sees the same one either way.
- `validate` takes the `Cli` and returns it, or the error. `Cli::parse().validate()` reads as one step, and the test can chain it with `and_then` after `try_parse_from`.
- `e.exit()` prints the error the way clap prints its own, to standard error, and exits with the status for its kind: 2, as the last command shows.
- The test now checks both orders, and the message in `assert_eq!` names which arguments failed, if one does.

## Where the output goes

A tool's output is often read by another program: piped into `grep`, or captured by a script. So errors go to standard error, and what the user asked for goes to standard output, and a script can tell them apart:

```console runnable
$ sweep --exe log 2> /dev/null; echo "exit status: $?"
exit status: 2
$ sweep --exe log 2>&1 > /dev/null | head -n 1
error: unexpected argument '--exe' found
$ sweep --help 2> /dev/null | head -n 1
Find the files that clutter a directory tree, and clean them up
$ sweep find --help > /dev/null; echo "exit status: $?"
exit status: 0
```

- With standard error thrown away, the bad option printed nothing, and the exit status still said it failed.
- `2>&1 > /dev/null` sends standard error into the pipe and standard output to `/dev/null`, so the line that came through is the error.
- `--help` goes to standard output, because the user asked for it, so `sweep --help | less` works. Its exit status is 0, because asking for help is not an error.

## Arguments that look like options

A directory named `-v` is a legal name, and a problem: clap reads it as the `-v` flag. `--` ends the options, and everything after it is positional, whatever it looks like:

```console runnable
$ mkdir -p /var/tmp/odd/-v && cd /var/tmp/odd && sweep find -v | head -n 2
Cli {
    verbose: 1,
$ cd /var/tmp/odd && sweep find -- -v | grep -A 2 paths
            paths: [
                "-v",
            ],
$ cd /var/tmp/odd && sweep find ./-v | grep -A 2 paths
            paths: [
                "./-v",
            ],
```

- `sweep find -v` counted a `-v`, as it should.
- After `--`, `-v` is a path.
- `./-v` is the same directory, and starts with `.`, so nothing reads it as an option. It's the way around it for programs that don't support `--`.

Last, clippy and rustfmt, which have nothing to say:

```console runnable
$ cargo clippy -q --all-targets && echo clippy: clean
clippy: clean
$ cargo fmt --check && echo fmt: clean
fmt: clean
```

The practice tasks extend the parser: a size range that clap can't check alone, and options for `clean` that only make sense together, or apart.

## Check yourself

```quiz
id: args-panics
question: "`cargo run -q -- $(printf 'caf\\351')` panicked with `env::args`, after printing index 0. Why?"
options:
  - text: "The argument isn't valid UTF-8, and `args` yields `String`s, so it panics when it reaches that argument; `args_os` yields `OsString`s, which hold any bytes"
    correct: true
  - text: "The shell couldn't pass a byte above 127 to a program"
    why: "It passed it: `args_os` printed it as `\\xE9`. An argument on Linux can be any bytes but a zero."
  - text: "`printf` printed an invalid character, which the terminal refused"
    why: "The terminal never saw it: `$(...)` captured `printf`'s output as the argument. The panic came from Rust, in the iterator."
explain: "The iterator checks each argument as it yields it, so index 0 printed first. A program that takes file names should read them as `OsString` or `PathBuf`, since names on Linux are bytes too."
```

```quiz
id: field-types
question: "In a struct that derives `Parser`, which field makes an option that can be given several times, like `-e log -e tmp`?"
options:
  - text: "`extensions: Vec<String>`"
    correct: true
  - text: "`extensions: Option<String>`"
    why: "That takes one value, when the option is there. A second `-e` would be an error."
  - text: "`extensions: String`"
    why: "A plain `T` is a required argument with one value, unless it has a default."
explain: "The type says how often an argument appears: `bool` for a flag, `Option<T>` for an optional value, `T` for a required one, and `Vec<T>` for any number. `value_delimiter = ','` also splits each value at commas."
```

```quiz
id: value-parser-fn
question: "`--larger-than` uses `value_parser = parse_size`, a `fn(&str) -> Result<u64, String>`. What does the field hold after parsing `--larger-than 5M`?"
options:
  - text: "`Some(5242880)`: clap called `parse_size` with the value and stored what it returned"
    correct: true
  - text: "`Some(\"5M\")`, for the program to convert later"
    why: "The field is an `Option<u64>`, so it can't hold a string. The conversion happens during parsing."
  - text: "Nothing yet: clap calls `parse_size` the first time the field is read"
    why: "Fields are plain values, filled in when `parse` runs. An `Err` from `parse_size` is a parse error, reported before `main` goes on."
explain: "A value parser turns the string into the field's type, and its `Err` becomes clap's error, after `invalid value '5MB' for '--larger-than <SIZE>'`. No code after parsing knows about `K`, `M` or `G`."
```

```quiz
id: flatten-filter
question: "Why does `Filter` derive `Args` and go into each subcommand with `#[command(flatten)]`?"
options:
  - text: "`find`, `stats` and `clean` take the same filter options; flattening adds `Filter`'s fields to each as if they'd been written there"
    correct: true
  - text: "So the filter options can be given before the subcommand's name"
    why: "They can't: `sweep --ext log find` was an error. Options that work on either side are `global`, like `-v`."
  - text: "Because a struct variant can't have more than one field"
    why: "`Clean` has three. `flatten` is about sharing one set of arguments among several commands."
explain: "Each subcommand gets its own copy of the filter's arguments, and its own `Filter` value in the parsed enum. `sweep help clean` lists them with `Clean`'s own options."
```

```quiz
id: global-conflict
question: "`quiet` has `conflicts_with = \"verbose\"`, and both are `global`. Why did `sweep -q find -v` parse without an error?"
options:
  - text: "`-q` was parsed by `sweep` and `-v` by `find`; each command checks its own arguments, so neither saw both, and the values were copied to `Cli` after the checks"
    correct: true
  - text: "`conflicts_with` only works on options that take values"
    why: "`sweep stats -q -v` failed with a conflict between two flags."
  - text: "A global option can't have a conflict"
    why: "It can, and it was checked: given to the same command, `-q` and `-v` conflicted."
explain: "A test with `try_parse_from` found it, and `Cli::validate` checks it after parsing, with `Cli::command().error(ErrorKind::ArgumentConflict, ...)` so the error looks like clap's own."
```

```quiz
id: debug-assert-test
question: "What does a test that calls `Cli::command().debug_assert()` catch?"
options:
  - text: "Mistakes in the parser's definition, like two arguments with the same short name, in every subcommand, not only the ones a run happens to use"
    correct: true
  - text: "Command lines that fail to parse"
    why: "It doesn't parse anything. `try_parse_from` tests command lines."
  - text: "Nothing a release build doesn't catch on its own"
    why: "A release build skips clap's checks, so it would build and run with the clash in it."
explain: "clap checks a command's definition when it builds it, in debug builds only, and builds subcommands as they're used. `debug_assert` builds and checks them all, so `cargo test` finds the clash."
```

```quiz
id: streams-and-status
question: "Where should a command line tool print an error about its arguments, and with what exit status?"
options:
  - text: "To standard error, with status 2, so a pipe or a script sees only real output, and can tell the failure from the status"
    correct: true
  - text: "To standard output, so the user sees it in the pipe"
    why: "Then `sweep --exe | grep log` would send the error into `grep`, and a script that captures the output would take the error for results."
  - text: "To standard error, with status 0, since the program didn't crash"
    why: "A script checks the status to know whether the command worked. 0 says it did."
explain: "clap does both on its own: `sweep --exe log 2> /dev/null` printed nothing and exited with 2. Help that was asked for goes to standard output, with 0."
```

## Practice

```task
id: size-range
title: A size range
goal: |
  `--larger-than` sets a lower bound on a file's size. Add the upper one, and refuse a range with nothing in it. In `~/lab/sweep`'s `src/main.rs`:

  - Add `--smaller-than SIZE` to `Filter`, in a field named `smaller_than`, parsed by `parse_size` like `--larger-than`, so `find`, `stats` and `clean` all take it.
  - When both are given and `--smaller-than` isn't larger than `--larger-than`, no file can match. Make that a usage error that names `--smaller-than`, exits with status 2, and looks like clap's own errors, from `Cli::validate`.

  `sweep find --larger-than 1M --smaller-than 5M` still parses, and so does either option alone. `cargo test` still passes.
hints:
  - "`Cli::validate` gets a `Cli` whose `command` is one of three variants, and each has a `filter`. A method `Command::filter(&self) -> &Filter`, with one `match` arm per variant joined by `|`, saves writing the check three times."
  - "`if let (Some(larger), Some(smaller)) = (filter.larger_than, filter.smaller_than) && smaller <= larger` checks both are there and the range is empty, in one condition: Rust 2024 allows `&&` after `if let`."
  - "`Cli::command().error(ErrorKind::ArgumentConflict, message)` takes any message that implements `Display`, so a `format!` with the two sizes in it works."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep.sh
  sweep_at 1
checks:
  - name: "`--smaller-than` takes a size"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b find --larger-than 1K --smaller-than 5M | flat | grep -o 'smaller_than:Some([0-9]*)'
    expect: "smaller_than:Some(5242880)"
    timeout: 180
  - name: "`stats` and `clean` take it too, alone"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      for c in stats clean; do $b $c --smaller-than 10K | flat | grep -o 'smaller_than:Some([0-9]*)'; done | paste -s -d ' '
    expect: "smaller_than:Some(10240) smaller_than:Some(10240)"
    timeout: 180
  - name: "An empty range exits with status 2"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b find --larger-than 5M --smaller-than 1M > /dev/null 2>&1; a=$?
      $b stats --larger-than 1M --smaller-than 1M > /dev/null 2>&1; echo "exit status: $a $?"
    expect: "exit status: 2 2"
    timeout: 180
  - name: "The error names `--smaller-than`, as clap's do"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b clean --larger-than 5M --smaller-than 1M 2>&1 > /dev/null | head -n 1
    match: "error: .*--smaller-than.*"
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
  cat > src/main.rs <<'RS'
  //! sweep: finds the files that clutter a directory tree, and cleans them up.

  use std::path::PathBuf;
  use std::time::Duration;

  use clap::error::ErrorKind;
  use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};

  /// Find the files that clutter a directory tree, and clean them up.
  #[derive(Debug, Parser)]
  #[command(version, about)]
  struct Cli {
      /// Say more about what's happening; repeat for more
      #[arg(short, long, action = clap::ArgAction::Count, global = true)]
      verbose: u8,

      /// Print only errors
      #[arg(short, long, global = true, conflicts_with = "verbose")]
      quiet: bool,

      #[command(subcommand)]
      command: Command,
  }

  #[derive(Debug, Subcommand)]
  enum Command {
      /// List the files that match
      Find {
          #[command(flatten)]
          filter: Filter,

          /// How to order the files
          #[arg(long, value_enum, default_value_t = Sort::Path)]
          sort: Sort,
      },
      /// Count the files that match, and add up their sizes, by extension
      Stats {
          #[command(flatten)]
          filter: Filter,
      },
      /// Move the files that match to the trash
      Clean {
          #[command(flatten)]
          filter: Filter,

          /// Delete the files instead of moving them to the trash
          #[arg(long)]
          delete: bool,

          /// Say what would be cleaned, and clean nothing
          #[arg(short = 'n', long)]
          dry_run: bool,
      },
  }

  /// Which files match: the options `find`, `stats` and `clean` share.
  #[derive(Debug, Args)]
  struct Filter {
      /// The directories to search
      #[arg(default_value = ".")]
      paths: Vec<PathBuf>,

      /// Only files with this extension; repeat it, or separate several with commas
      #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
      extensions: Vec<String>,

      /// Look in hidden files and directories too
      #[arg(long)]
      hidden: bool,

      /// Skip files and directories with this name
      #[arg(short = 'x', long)]
      exclude: Vec<String>,

      /// How many directories deep to look; 1 is only the paths themselves
      #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
      max_depth: Option<u32>,

      /// Only files larger than this, like 500, 10K, 5M or 1G
      #[arg(long, value_name = "SIZE", value_parser = parse_size)]
      larger_than: Option<u64>,

      /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
      #[arg(long, value_name = "AGE", value_parser = parse_age)]
      older_than: Option<Duration>,

      /// Only files smaller than this, like 500, 10K, 5M or 1G
      #[arg(long, value_name = "SIZE", value_parser = parse_size)]
      smaller_than: Option<u64>,
  }

  /// The orders `find --sort` can list files in.
  #[derive(Clone, Copy, Debug, ValueEnum)]
  enum Sort {
      /// By path, A to Z
      Path,
      /// Largest first
      Size,
      /// Least recently changed first
      Age,
  }

  /// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
  /// `5M`.
  fn parse_size(s: &str) -> Result<u64, String> {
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
  fn parse_age(s: &str) -> Result<Duration, String> {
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
              | Command::Stats { filter }
              | Command::Clean { filter, .. } => filter,
          }
      }
  }

  impl Cli {
      /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
      /// commands, so neither command sees both.
      fn validate(self) -> Result<Cli, clap::Error> {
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

  fn main() {
      let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
      println!("{cli:#?}");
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
```

```task
id: clean-safety
title: Options that go together, or don't
goal: |
  `clean` moves files to the trash, or deletes them with `--delete`. Give it a choice of trash directory, and make deleting take a second word. In `~/lab/sweep`'s `src/main.rs`, in the `Clean` variant:

  - Add `--trash-dir DIR`, in a field named `trash_dir` that holds a `PathBuf` when it's given. It moves the files somewhere, so it can't be used with `--delete`.
  - Add `-y`/`--yes`, a flag in a field named `yes`, and make `--delete` require it: `sweep clean --delete` is an error that asks for `--yes`, and `sweep clean --delete -y` parses.

  Let clap check both: each is one attribute. `cargo test` still passes.
hints:
  - "`#[arg(conflicts_with = \"delete\")]` names the other argument by its id, which is its field's name. A conflict goes both ways, so it only has to be on one of the two."
  - "`#[arg(requires = \"yes\")]` on `delete` makes `--yes` required whenever `--delete` is given, and only then."
  - "`#[arg(short, long)]` on `yes` gives `-y` and `--yes`. `debug_assert` in the tests finds a short name that's taken."
folder: /home/learner/lab/sweep
setup: |
  @include shared/sweep.sh
  sweep_at 1
checks:
  - name: "`clean --trash-dir` takes a directory"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b clean --trash-dir /var/tmp/trash | flat | grep -o 'trash_dir:Some("[^"]*")'
    expect: "trash_dir:Some(\"/var/tmp/trash\")"
    timeout: 180
  - name: "`--trash-dir` and `--delete` conflict"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b clean --trash-dir /var/tmp/trash --delete --yes > /dev/null 2>&1; echo "exit status: $?"
      $b clean --delete --yes --trash-dir /var/tmp/trash 2>&1 > /dev/null | head -n 1
    match: "exit status: 2\\nerror: .*cannot be used with.*"
    timeout: 180
  - name: "`--delete` without `--yes` is an error that asks for it"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b clean --delete > /dev/null 2>&1; echo "exit status: $?"
      $b clean --delete 2>&1 > /dev/null | grep -q -e '--yes' && echo "names --yes"
    expect: "exit status: 2\nnames --yes"
    timeout: 180
  - name: "`--delete -y` parses, and `--yes` alone too"
    run: |
      @include shared/sweep-check.sh
      sweep_bin || exit 0
      $b clean --delete -y | flat | grep -o -E 'delete:(true|false)|yes:(true|false)' | sort | paste -s -d ' '
      $b clean --yes | flat | grep -o -E 'delete:(true|false)|yes:(true|false)' | sort | paste -s -d ' '
    expect: "delete:true yes:true\ndelete:false yes:true"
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
  cat > src/main.rs <<'RS'
  //! sweep: finds the files that clutter a directory tree, and cleans them up.

  use std::path::PathBuf;
  use std::time::Duration;

  use clap::error::ErrorKind;
  use clap::{Args, CommandFactory, Parser, Subcommand, ValueEnum};

  /// Find the files that clutter a directory tree, and clean them up.
  #[derive(Debug, Parser)]
  #[command(version, about)]
  struct Cli {
      /// Say more about what's happening; repeat for more
      #[arg(short, long, action = clap::ArgAction::Count, global = true)]
      verbose: u8,

      /// Print only errors
      #[arg(short, long, global = true, conflicts_with = "verbose")]
      quiet: bool,

      #[command(subcommand)]
      command: Command,
  }

  #[derive(Debug, Subcommand)]
  enum Command {
      /// List the files that match
      Find {
          #[command(flatten)]
          filter: Filter,

          /// How to order the files
          #[arg(long, value_enum, default_value_t = Sort::Path)]
          sort: Sort,
      },
      /// Count the files that match, and add up their sizes, by extension
      Stats {
          #[command(flatten)]
          filter: Filter,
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
  struct Filter {
      /// The directories to search
      #[arg(default_value = ".")]
      paths: Vec<PathBuf>,

      /// Only files with this extension; repeat it, or separate several with commas
      #[arg(short, long = "ext", value_name = "EXT", value_delimiter = ',')]
      extensions: Vec<String>,

      /// Look in hidden files and directories too
      #[arg(long)]
      hidden: bool,

      /// Skip files and directories with this name
      #[arg(short = 'x', long)]
      exclude: Vec<String>,

      /// How many directories deep to look; 1 is only the paths themselves
      #[arg(long, value_name = "N", value_parser = clap::value_parser!(u32).range(1..))]
      max_depth: Option<u32>,

      /// Only files larger than this, like 500, 10K, 5M or 1G
      #[arg(long, value_name = "SIZE", value_parser = parse_size)]
      larger_than: Option<u64>,

      /// Only files last changed longer ago than this, like 90s, 30m, 12h or 7d
      #[arg(long, value_name = "AGE", value_parser = parse_age)]
      older_than: Option<Duration>,
  }

  /// The orders `find --sort` can list files in.
  #[derive(Clone, Copy, Debug, ValueEnum)]
  enum Sort {
      /// By path, A to Z
      Path,
      /// Largest first
      Size,
      /// Least recently changed first
      Age,
  }

  /// Parses a size in bytes, with K, M or G after the number for KiB, MiB or GiB: `500`, `10K`,
  /// `5M`.
  fn parse_size(s: &str) -> Result<u64, String> {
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
  fn parse_age(s: &str) -> Result<Duration, String> {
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

  impl Cli {
      /// Checks what clap can't: `-q` before the subcommand and `-v` after it are parsed by different
      /// commands, so neither command sees both.
      fn validate(self) -> Result<Cli, clap::Error> {
          if self.quiet && self.verbose > 0 {
              return Err(Cli::command().error(
                  ErrorKind::ArgumentConflict,
                  "the argument '--quiet' cannot be used with '--verbose'",
              ));
          }
          Ok(self)
      }
  }

  fn main() {
      let cli = Cli::parse().validate().unwrap_or_else(|e| e.exit());
      println!("{cli:#?}");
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
```
