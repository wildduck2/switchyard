---
id: build-scripts
title: "Build scripts"
summary: "A build script is a `build.rs` that Cargo compiles and runs before it compiles the package. It talks to Cargo by printing `cargo::` lines: one sets an environment variable for the compiler, another a `cfg` flag, another a library to link. This lesson writes build scripts that do each of these. One generates Rust code from a text file into `OUT_DIR`. Another sets a `cfg` flag from an environment variable. A third compiles a C file and links it. Along the way it narrows when a script runs again with `rerun-if-changed` and `rerun-if-env-changed`, and reports problems with `cargo::warning` and `cargo::error`."
minutes: 45
objectives:
  - "Explain when Cargo compiles and runs `build.rs`, and find what it printed in `target/debug/build`"
  - "Choose when a build script runs again with `cargo::rerun-if-changed` and `cargo::rerun-if-env-changed`"
  - "Generate Rust code into `OUT_DIR` and include it with `include!`"
  - "Report problems from a build script with `cargo::warning` and `cargo::error`"
  - "Set a `cfg` flag with `cargo::rustc-cfg`, and declare it with `cargo::rustc-check-cfg`"
  - "Compile a C file in a build script, with the `cc` crate or with the compiler itself, and link it with `rustc-link-lib` and `rustc-link-search`"
sources:
  - title: The Cargo Book, Build Scripts
    url: https://doc.rust-lang.org/cargo/reference/build-scripts.html
  - title: The Cargo Book, Build Script Examples
    url: https://doc.rust-lang.org/cargo/reference/build-script-examples.html
  - title: The Cargo Book, Environment variables Cargo sets for build scripts
    url: https://doc.rust-lang.org/cargo/reference/environment-variables.html#environment-variables-cargo-sets-for-build-scripts
resources:
  - title: The rustc book, Cargo specifics of check-cfg
    url: https://doc.rust-lang.org/rustc/check-cfg/cargo-specifics.html
    kind: reference
    note: "The page the `unexpected cfg` warning links to: declaring custom `cfg` names in `build.rs` or in `[lints.rust]`."
  - title: The cc crate
    url: https://docs.rs/cc
    kind: reference
    note: "`cc::Build`, the builder this lesson's C example uses: files, include paths, defines and flags, and the environment variables it reads, such as `CC` and `CFLAGS`."
---

## A build script

"Placing a file named build.rs in the root of a package will cause Cargo to compile that script and execute it just before building the package." It's a program with a `main`, and it talks to Cargo by printing: "Cargo will interpret each line that starts with cargo:: as an instruction that will influence compilation of the package. All other lines are ignored."

This one prints two instructions. `cargo::warning` shows a message, and `cargo::rustc-env` sets an environment variable for the compiler, which `env!` reads:

```console runnable
$ cargo new chart
    Creating binary (application) `chart` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat build.rs
fn main() {
    // runs before the package is compiled, in the package's folder
    let profile = std::env::var("PROFILE").unwrap();
    println!("cargo::warning=build.rs runs in {}", std::env::current_dir().unwrap().display());
    println!("cargo::rustc-env=BUILT_FOR={profile}");
}
$ cat src/main.rs
fn main() {
    println!("built for {}", env!("BUILT_FOR"));
}
$ cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
warning: chart@0.1.0: build.rs runs in /home/learner/lab/chart
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
     Running `target/debug/chart`
built for debug
$ cargo run --release
   Compiling chart v0.1.0 (/home/learner/lab/chart)
warning: chart@0.1.0: build.rs runs in /home/learner/lab/chart
    Finished `release` profile [optimized] target(s) in 0.08s
     Running `target/release/chart`
built for release
$ cargo run
warning: chart@0.1.0: build.rs runs in /home/learner/lab/chart
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/chart`
built for debug
$ ls target/debug/build/
chart-1bb334ee06150e29
chart-aa3bc9f3376ae856
$ cat target/debug/build/chart-*/output
cargo::warning=build.rs runs in /home/learner/lab/chart
cargo::rustc-env=BUILT_FOR=debug
```

- `cargo run` compiled `build.rs`, ran it, then compiled `src/main.rs`. Its warning is `warning: chart@0.1.0: ...`: the package's name and version, then the message.
- `build.rs runs in /home/learner/lab/chart`: "the build script's current directory is the root directory of the build script's package." A relative path such as `colors.txt` is a file next to `Cargo.toml`.
- `PROFILE` is one of the environment variables Cargo sets for a build script: "release for release builds, debug for other builds." The Cargo Book adds that "Using this environment variable is not recommended", because a custom profile can inherit from either. It's here because its value is easy to see.
- `cargo run --release` ran the script again, for the release build. The last `cargo run` compiled nothing, and still printed the warning: Cargo kept it from the script's last run and showed it again.
- `target/debug/build/` has two folders for `chart`. Cargo compiles `build.rs` into one, as a program named `build-script-build`, and runs it in the other.
- `output`: "All the lines printed to stdout by a build script are written to a file like target/debug/build/<pkg>/output". Next to it, `stderr` has what the script printed to stderr. During a build Cargo shows neither: "The output of the script is hidden from the terminal during normal compilation." `cargo build -vv` shows it, when the script runs.

`package.build` in `Cargo.toml` names another file as the build script, and `build = false` turns off the `build.rs` in the root.

## When it runs again

"By default, Cargo will re-run the build script if any of the files in the package changes." `cargo build -v` says why it rebuilds a package, on a `Dirty` line, and prints each program it runs, the build script among them. `grep -o` keeps the reason and the script's run:

```console runnable
$ touch src/main.rs && cargo build -v 2>&1 | grep -o -E 'Dirty chart.*changed|Running `[^ ]*build-script-build`'
Dirty chart v0.1.0 (/home/learner/lab/chart): the precalculated components changed
Running `/home/learner/lab/chart/target/debug/build/chart-1bb334ee06150e29/build-script-build`
$ sed -i 's|^    // runs before|    println!("cargo::rerun-if-changed=build.rs");\n&|' build.rs && head -3 build.rs
fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    // runs before the package is compiled, in the package's folder
$ cargo build -v 2>&1 | grep -o -E 'Dirty chart.*changed|Running `[^ ]*build-script-build`'
Dirty chart v0.1.0 (/home/learner/lab/chart): the file `build.rs` has changed
Running `/home/learner/lab/chart/target/debug/build/chart-1bb334ee06150e29/build-script-build`
$ touch src/main.rs && cargo build -v 2>&1 | grep -o -E 'Dirty chart.*changed|Running `[^ ]*build-script-build`'
Dirty chart v0.1.0 (/home/learner/lab/chart): the file `src/main.rs` has changed
```

- `touch src/main.rs` changed a file in the package, and the script ran: `Running` ... `build-script-build`. `the precalculated components changed` is the reason Cargo gives when it watches the whole package.
- `cargo::rerun-if-changed=build.rs` narrows that to one file. "If the build script inherently does not need to re-run under any circumstance, then emitting cargo::rerun-if-changed=build.rs is a simple way to prevent it from being re-run". The first build after the change compiled and ran the new script: `the file `build.rs` has changed`.
- After it, `touch src/main.rs` rebuilt the package and didn't run the script. A build script that reads files prints a `rerun-if-changed` for each of them.

"Currently, Cargo only uses the filesystem last-modified “mtime” timestamp to determine if the file has changed", so `touch` counts as a change. "If the path points to a directory, it will scan the entire directory for any modifications."

## Generating code

A build script can write Rust code for the package to include. "Build scripts may save any output files or intermediate artifacts in the directory specified in the OUT_DIR environment variable. Scripts should not modify any files outside of that directory." This one reads `colors.txt` and writes `colors.rs`, a function with a `match` arm for each color:

```console runnable
$ cat colors.txt
red ff0000
green 00ff00
blue 0000ff
$ cat build.rs
use std::{env, fs, path::Path};

// generates $OUT_DIR/colors.rs from colors.txt: a function with a match arm for each line
fn main() {
    println!("cargo::rerun-if-changed=colors.txt");
    let text = fs::read_to_string("colors.txt").unwrap();
    let mut arms = String::new();
    for line in text.lines() {
        let (name, hex) = line.split_once(' ').unwrap();
        arms += &format!("        {name:?} => Some(0x{hex}),\n");
    }
    let code = format!("/// A color by its name, from colors.txt.\npub fn hex(name: &str) -> Option<u32> {{\n    match name {{\n{arms}        _ => None,\n    }}\n}}\n");
    let out = Path::new(&env::var("OUT_DIR").unwrap()).join("colors.rs");
    fs::write(out, code).unwrap();
}
$ cat src/main.rs
include!(concat!(env!("OUT_DIR"), "/colors.rs"));

fn main() {
    for name in ["red", "teal"] {
        println!("{name} is {:?}", hex(name).map(|h| format!("{h:#08x}")));
    }
}
$ cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
     Running `target/debug/chart`
red is Some("0xff0000")
teal is None
$ cat target/debug/build/chart-*/out/colors.rs
/// A color by its name, from colors.txt.
pub fn hex(name: &str) -> Option<u32> {
    match name {
        "red" => Some(0xff0000),
        "green" => Some(0x00ff00),
        "blue" => Some(0x0000ff),
        _ => None,
    }
}
$ echo 'teal 008080' >> colors.txt && cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/chart`
red is Some("0xff0000")
teal is Some("0x008080")
$ touch src/main.rs && cargo build -v 2>&1 | grep -o -E 'Dirty chart.*changed|Running `[^ ]*build-script-build`'
Dirty chart v0.1.0 (/home/learner/lab/chart): the file `src/main.rs` has changed
$ touch colors.txt && cargo build -v 2>&1 | grep -o -E 'Dirty chart.*changed|Running `[^ ]*build-script-build`'
Dirty chart v0.1.0 (/home/learner/lab/chart): the file `colors.txt` has changed
Running `/home/learner/lab/chart/target/debug/build/chart-1bb334ee06150e29/build-script-build`
```

- `{name:?}` writes the name as a string literal, with its quotes: `"red"`. `{{` and `}}` are a `{` and a `}` in `format!`'s output.
- `env::var("OUT_DIR")`: the `out` folder next to the script's `output` file. "Cargo does not clean or reset OUT_DIR between builds", so this script writes `colors.rs` over the old one each time it runs.
- `include!(concat!(env!("OUT_DIR"), "/colors.rs"))`: Cargo sets `OUT_DIR` when it compiles the package too. `env!` reads it, `concat!` joins it to the file's name, and `include!` pastes the file's code in, as if it were in `src/main.rs`.
- `{h:#08x}`: hex with `0x`, padded with zeros to eight characters in all.
- `teal is None` at first. Adding a line to `colors.txt` ran the script, and the new `hex` knows teal.
- With `rerun-if-changed=colors.txt`, touching `src/main.rs` rebuilt the package only, and touching `colors.txt` ran the script too.

The generated file is in `target`, not in `src`. Writing into the package's own folder "does cause problems when you use such crate as a dependency, because there’s an implicit invariant that sources in .cargo/registry should be immutable. cargo won’t allow such scripts when packaging."

## Warnings and errors

A script that can't do its job stops the build. "Scripts should exit with a non-zero exit code to halt the build if there is an error", and a panic, from an `unwrap` for example, does that. `cargo::error` is the tidier way: "The error instruction tells Cargo to display an error after the build script has finished running, and then fail the build." This script skips a line it can't read with a warning, and stops the build without `colors.txt`:

```console runnable
$ cat build.rs
use std::{env, fs, path::Path};

// generates $OUT_DIR/colors.rs from colors.txt; a line that isn't a name and six hex digits is
// skipped with a warning, and a missing colors.txt stops the build
fn main() {
    println!("cargo::rerun-if-changed=colors.txt");
    let Ok(text) = fs::read_to_string("colors.txt") else {
        println!("cargo::error=colors.txt is missing: it has a line for each color, a name and six hex digits");
        return;
    };
    let mut arms = String::new();
    for (number, line) in text.lines().enumerate() {
        match line.split_once(' ') {
            Some((name, hex)) if hex.len() == 6 && u32::from_str_radix(hex, 16).is_ok() => {
                arms += &format!("        {name:?} => Some(0x{hex}),\n");
            }
            _ => println!("cargo::warning=colors.txt:{}: skipped {line:?}", number + 1),
        }
    }
    let code = format!("/// A color by its name, from colors.txt.\npub fn hex(name: &str) -> Option<u32> {{\n    match name {{\n{arms}        _ => None,\n    }}\n}}\n");
    let out = Path::new(&env::var("OUT_DIR").unwrap()).join("colors.rs");
    fs::write(out, code).unwrap();
}
$ echo 'gold ffd7' >> colors.txt && cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
warning: chart@0.1.0: colors.txt:5: skipped "gold ffd7"
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/chart`
red is Some("0xff0000")
teal is Some("0x008080")
$ mv colors.txt colors.bak && cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
error: chart@0.1.0: colors.txt is missing: it has a line for each color, a name and six hex digits
error: build script logged errors
$ mv colors.bak colors.txt
```

- `gold ffd7` has four hex digits, so the script skipped it: `warning: chart@0.1.0: colors.txt:5: skipped "gold ffd7"`. The build went on.
- Without `colors.txt`, the script printed `cargo::error=...` and returned. Cargo showed the message, then `error: build script logged errors`, and compiled nothing more.

"Warnings are only shown for path dependencies (that is, those you’re working on locally), so for example warnings printed out in crates.io crates are not emitted by default, unless the build fails." `-vv` shows every crate's.

## A cfg flag

`cargo::rustc-cfg=NAME` passes `--cfg NAME` to rustc, and `#[cfg(NAME)]` in the package sees it, as `#[cfg(feature = "...")]` sees a feature. This script sets `dark` when the environment variable `CHART_THEME` is `dark`:

```console runnable
$ cat build.rs
fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-env-changed=CHART_THEME");
    if std::env::var("CHART_THEME").as_deref() == Ok("dark") {
        println!("cargo::rustc-cfg=dark");
    }
}
$ cat src/main.rs
fn main() {
    #[cfg(dark)]
    println!("background #202020, text #f0f0f0");
    #[cfg(not(dark))]
    println!("background #ffffff, text #202020");
}
$ cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
warning: unexpected `cfg` condition name: `dark`
 --> src/main.rs:2:11
  |
2 |     #[cfg(dark)]
  |           ^^^^
  |
  = help: expected names are: `docsrs`, `feature`, and `test` and 34 more
  = help: consider using a Cargo feature instead
  = help: or consider adding in `Cargo.toml` the `check-cfg` lint config for the lint:
           [lints.rust]
           unexpected_cfgs = { level = "warn", check-cfg = ['cfg(dark)'] }
  = help: or consider adding `println!("cargo::rustc-check-cfg=cfg(dark)");` to the top of the `build.rs`
  = note: see <https://doc.rust-lang.org/nightly/rustc/check-cfg/cargo-specifics.html> for more information about checking conditional configuration
  = note: `#[warn(unexpected_cfgs)]` on by default

warning: unexpected `cfg` condition name: `dark`
 --> src/main.rs:4:15
  |
4 |     #[cfg(not(dark))]
  |               ^^^^
  |
  = help: consider using a Cargo feature instead
  = help: or consider adding in `Cargo.toml` the `check-cfg` lint config for the lint:
           [lints.rust]
           unexpected_cfgs = { level = "warn", check-cfg = ['cfg(dark)'] }
  = help: or consider adding `println!("cargo::rustc-check-cfg=cfg(dark)");` to the top of the `build.rs`
  = note: see <https://doc.rust-lang.org/nightly/rustc/check-cfg/cargo-specifics.html> for more information about checking conditional configuration

warning: `chart` (bin "chart") generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running `target/debug/chart`
background #ffffff, text #202020
$ sed -i 's|^    println!("cargo::rerun-if-env-changed=CHART_THEME");|&\n    println!("cargo::rustc-check-cfg=cfg(dark)");|' build.rs && sed -n '1,4p' build.rs
fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-env-changed=CHART_THEME");
    println!("cargo::rustc-check-cfg=cfg(dark)");
$ cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/chart`
background #ffffff, text #202020
$ CHART_THEME=dark cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/chart`
background #202020, text #f0f0f0
$ CHART_THEME=dark cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/chart`
background #202020, text #f0f0f0
$ cargo run
   Compiling chart v0.1.0 (/home/learner/lab/chart)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/chart`
background #ffffff, text #202020
```

- The first build warned twice: `unexpected `cfg` condition name: `dark``. rustc checks every name in a `#[cfg]`, and nothing told it that `dark` is one. "Custom cfgs must either be expected using the cargo::rustc-check-cfg instruction or usage will need to allow the unexpected_cfgs lint to avoid unexpected cfgs warnings."
- `cargo::rustc-check-cfg=cfg(dark)` declares it, and the warnings went. The script prints it whether `dark` is set or not: "all possible cfgs should be defined, regardless of which cfgs are currently enabled."
- `CHART_THEME=dark cargo run` ran the script and built the dark one. The same command again compiled nothing, and a plain `cargo run` built the light one again: "The rerun-if-env-changed instruction tells Cargo to re-run the build script if the value of an environment variable of the given name has changed." Without it, `rerun-if-changed=build.rs` would keep the first answer whatever `CHART_THEME` said.

A `cfg` flag isn't a feature: "this does not affect Cargo’s dependency resolution. This cannot be used to enable an optional dependency, or enable other Cargo features." And a build script runs on the computer that builds, which isn't always the one the program is for. To ask about the target, a script reads the `CARGO_CFG_*` variables, `CARGO_CFG_TARGET_OS` for example, and doesn't use `cfg!`, which describes the computer the script runs on.

## Compiling C

A build script can compile code in another language and link it in. The `cc` crate runs the system's C compiler, the right one for the target. It's for the build script, so it goes in `[build-dependencies]`, as lesson 2 showed:

```console runnable
$ cat src/blend.c
/* the color halfway between two colors, each as 0xRRGGBB */
unsigned int blend(unsigned int a, unsigned int b) {
    unsigned int result = 0;
    for (int shift = 0; shift <= 16; shift += 8) {
        result |= ((((a >> shift) & 0xff) + ((b >> shift) & 0xff)) / 2) << shift;
    }
    return result;
}
$ cargo clean
     Removed 107 files, 20.1MiB total
$ cargo add --build cc
    Updating crates.io index
      Adding cc v1.8.0 to build-dependencies
             Features:
             - jobserver
             - parallel
    Updating crates.io index
     Locking 3 packages to highest Rust 1.99.0 compatible versions
      Adding cc v1.8.0
      Adding find-msvc-tools v0.1.14
      Adding shlex v2.0.1
$ sed -n '/^\[build-dependencies\]/,$p' Cargo.toml
[build-dependencies]
cc = "1.8.0"
$ cat build.rs
fn main() {
    println!("cargo::rerun-if-changed=src/blend.c");
    // compiles src/blend.c with the system's C compiler into libblend.a, and tells Cargo to
    // link it
    cc::Build::new().file("src/blend.c").compile("blend");
}
$ cat src/main.rs
unsafe extern "C" {
    // from src/blend.c
    fn blend(a: u32, b: u32) -> u32;
}

fn main() {
    let purple = unsafe { blend(0xff0000, 0x0000ff) };
    println!("red and blue make {purple:#08x}");
}
$ cargo run
   Compiling find-msvc-tools v0.1.14
   Compiling shlex v2.0.1
   Compiling cc v1.8.0
   Compiling chart v0.1.0 (/home/learner/lab/chart)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.60s
     Running `target/debug/chart`
red and blue make 0x7f007f
$ touch src/blend.c && cargo build -vv 2>&1 | grep -E '^\[chart [^]]*\] cargo::?(rustc-link|rerun-if-changed)'
[chart 0.1.0] cargo::rerun-if-changed=src/blend.c
[chart 0.1.0] cargo:rustc-link-lib=static=blend
[chart 0.1.0] cargo:rustc-link-search=native=/home/learner/lab/chart/target/debug/build/chart-c405e63e08b77d08/out
$ touch src/blend.c && cargo build -vv 2>&1 | grep -c 'cargo:rerun-if-env-changed'
33
$ ls target/debug/build/chart-*/out/
ea708c7824d36062-blend.o
flag_check
flag_check.c
libblend.a
$ cargo tree -e build
chart v0.1.0 (/home/learner/lab/chart)
[build-dependencies]
└── cc v1.8.0
```

- `cargo add --build cc` added `cc = "1.8.0"` to `[build-dependencies]`. "The build script does not have access to the dependencies listed in the dependencies or dev-dependencies section (they’re not built yet!)", and the package can't use a build dependency unless it's in `[dependencies]` too.
- `cc::Build::new().file("src/blend.c").compile("blend")` compiled `blend.c` into `OUT_DIR` and made the static library `libblend.a` from it.
- `unsafe extern "C"` names a function that another language defines, here C's `blend`, with its argument and result types. Rust can't check C code, so calling it is `unsafe`. The unsafe-rust module is about both.
- `cargo run` compiled `cc` and its two dependencies before `chart`, since the build script needs them. `red and blue make 0x7f007f` is C's answer.
- `-vv` showed what the script printed. Two of the lines are `cc`'s: `cargo:rustc-link-lib=static=blend` tells rustc to link `libblend.a`, and `cargo:rustc-link-search=native=...` says which folder it's in. They have one colon, the older form: "MSRV: 1.77 is required for cargo::KEY=VALUE syntax. To support older versions, use the cargo:KEY=VALUE syntax."
- `cc` also printed 33 `rerun-if-env-changed` lines, for `CC`, `CFLAGS` and the other variables that change how C compiles.
- `OUT_DIR` has the object file `blend.o`, the library, and `flag_check`, a test compile `cc` uses to see which flags the compiler takes.
- `cargo tree -e build` shows the build dependencies.

Without `cc`, a build script runs the compiler itself. The Cargo Book's example runs `gcc` to compile the C file into an object file, and `ar` to make a static library from it, each with `std::process::Command`, then prints `rustc-link-search` and `rustc-link-lib` itself. That's what `cc` does, but `gcc` and `ar` aren't on every computer, and "These commands do not take cross-compilation into account."

A package that links a native library, one from the system or one it builds, can say so with `links = "NAME"` in `[package]`: "Cargo requires that there is at most one package per links value", so two copies of a library never meet in one program. By convention such a package is named `NAME-sys`, as `libz-sys` links `libz`.

## Check yourself

```quiz
id: default-rerun
question: "A package's `build.rs` prints no `rerun-if` lines. You edit `src/main.rs` and run `cargo build`. Does the build script run?"
options:
  - text: "Yes: without `rerun-if` lines, a change to any file in the package runs it"
    correct: true
  - text: "No: only a change to `build.rs` runs it"
    why: "That's what `cargo::rerun-if-changed=build.rs` does. Without it, `touch src/main.rs` ran the script: `Running` ... `build-script-build`."
  - text: "No: Cargo runs a build script once, on the first build"
    why: "\"By default, Cargo will re-run the build script if any of the files in the package changes.\""
explain: "That's the safe default, and a slow one for a script that does a lot. A `rerun-if-changed` for each file the script reads makes it run only when it has to."
```

```quiz
id: stale-input
question: "`build.rs` reads `units.txt`, and prints only `cargo::rerun-if-changed=build.rs`. You add a line to `units.txt` and run `cargo build`. What happens?"
options:
  - text: "The script doesn't run, and the package keeps the code generated from the old `units.txt`"
    correct: true
  - text: "The script runs, because it reads `units.txt`"
    why: "Cargo doesn't know which files a script reads. It watches the ones the script names, here only `build.rs`."
  - text: "Cargo stops with an error, because `units.txt` changed"
    why: "Nothing tells Cargo that `units.txt` matters, so its change does nothing."
explain: "Each file a script reads gets its own `rerun-if-changed`, as `colors.txt` did."
```

```quiz
id: where-generated
question: "A build script generates `table.rs`. Where does it write it?"
options:
  - text: "In the folder `OUT_DIR` names, which the package includes with `include!(concat!(env!(\"OUT_DIR\"), \"/table.rs\"))`"
    correct: true
  - text: "In `src/`, next to the code that uses it"
    why: "\"Scripts should not modify any files outside of that directory.\" A package from a registry is read-only, and Cargo won't package a script that writes into its own folder."
  - text: "Anywhere in `target`, as long as it's the same path each time"
    why: "`OUT_DIR` is the script's own folder in `target`, and it's different for each package, profile and target. Only `OUT_DIR` says which it is."
explain: "Cargo sets `OUT_DIR` for the script and again when it compiles the package, so both find the same folder."
```

```quiz
id: other-lines
question: "A build script prints `compiled 3 tables` on a line of its own. What does Cargo do with it?"
options:
  - text: "Ignores it: it writes it to the script's `output` file and shows it only with `-vv`"
    correct: true
  - text: "Shows it as a warning"
    why: "Only `cargo::warning=...` lines are warnings. \"All other lines are ignored.\""
  - text: "Stops the build: every line must start with `cargo::`"
    why: "Any other line is fine. `cc` prints many lines that aren't instructions."
explain: "To show a message during a normal build, print `cargo::warning=compiled 3 tables`."
```

```quiz
id: declare-cfg
question: "`build.rs` prints `cargo::rustc-cfg=fast` when `FAST=1`, and `cargo::rustc-check-cfg=cfg(fast)` right after it, in the same `if`. A build without `FAST` warns `unexpected cfg condition name: fast`. Why?"
options:
  - text: "The `check-cfg` line is only printed when `FAST=1`, and it has to be printed every time"
    correct: true
  - text: "`check-cfg` only works in `Cargo.toml`"
    why: "`cargo::rustc-check-cfg` is a build script instruction. `[lints.rust]` is the other place to declare a cfg."
  - text: "rustc can't check a `cfg` that comes from a build script"
    why: "It checks it once it's declared. With the `check-cfg` line printed every time, `chart` built without warnings."
explain: "\"Note that all possible cfgs should be defined, regardless of which cfgs are currently enabled.\""
```

```quiz
id: cfg-not-feature
question: "Can a build script turn on a package's optional dependency with `cargo::rustc-cfg=feature=\"json\"`?"
options:
  - text: "No: Cargo resolves dependencies before the script runs, and a `cfg` doesn't change them"
    correct: true
  - text: "Yes: `feature=\"json\"` is the `cfg` that a feature sets"
    why: "It is, and rustc would see it. But \"This cannot be used to enable an optional dependency, or enable other Cargo features.\""
  - text: "Yes, if the script also prints `cargo::rerun-if-changed=Cargo.toml`"
    why: "`rerun-if-changed` says when the script runs again. Features come from `Cargo.toml` and the command line."
explain: "Features are Cargo's and decided first. A build script's `cfg` flags reach rustc only."
```

```quiz
id: build-dep-only
question: "`build.rs` uses the `cc` crate, which is in `[build-dependencies]`. Can `src/main.rs` use `cc` too?"
options:
  - text: "Only if `cc` is also in `[dependencies]`"
    correct: true
  - text: "Yes: a build dependency is a dependency of the whole package"
    why: "\"build dependencies are not available to the package itself unless also explicitly added in the [dependencies] table.\""
  - text: "No: a crate can't be in both tables"
    why: "It can, as `sy-palette` was in lesson 2, once as 1.x for the build script and once as 2.x for the package."
explain: "The build script and the package are compiled separately, each with its own dependencies."
```

```command
id: very-verbose
question: "Build the package, and show what its build script prints."
accept: ["cargo build -vv"]
pattern: '^cargo build (-vv|-v -v|--verbose --verbose)$'
placeholder: cargo build …
```

```command
id: add-build-dep
question: "Add the `cc` crate to the package's build dependencies."
accept: ["cargo add --build cc"]
pattern: '^cargo add (--build cc|cc --build)$'
placeholder: cargo add …
```

## Practice

```task
id: gauge-table
title: A table from a text file
goal: |
  `~/lab/gauge` has `units.txt`, a unit and its length in metres on each line:

  ```
  mm 0.001
  cm 0.01
  m 1
  km 1000
  ```

  Its `src/main.rs` includes `units.rs` from `OUT_DIR` and calls `metres(unit)`, which it expects to be a `pub fn metres(unit: &str) -> Option<f64>`. Don't change `src/main.rs`.

  Write `build.rs`, which generates `units.rs` from `units.txt` into `OUT_DIR`, so that:

  - `cargo run` prints `1 cm is 0.01 m`, `1 km is 1000 m` and `mile is not a unit`;
  - a line added to `units.txt` adds a unit;
  - the script runs again when `units.txt` changes, and not when `src/main.rs` does.
hints:
  - "`m 1` gives `1`, an integer in Rust code. Parse the number into an `f64` in the script, and write it with `{:?}`, which writes `1.0`."
  - "`cargo build -v` prints `Running` ... `build-script-build` when the script runs."
folder: /home/learner/lab/gauge
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/gauge/Cargo.toml ]; then
    pkg /home/learner/lab/gauge
    printf 'mm 0.001\ncm 0.01\nm 1\nkm 1000\n' > /home/learner/lab/gauge/units.txt
    cat > /home/learner/lab/gauge/src/main.rs <<'RS'
  include!(concat!(env!("OUT_DIR"), "/units.rs"));

  fn main() {
      for unit in ["cm", "km", "mile"] {
          match metres(unit) {
              Some(m) => println!("1 {unit} is {m} m"),
              None => println!("{unit} is not a unit"),
          }
      }
  }
  RS
  fi
checks:
  - name: cargo run prints the units
    run: |
      cd /home/learner/lab/gauge || exit 1
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: |
      1 cm is 0.01 m
      1 km is 1000 m
      mile is not a unit
    timeout: 120
  - name: A line in units.txt adds a unit
    run: |
      # a copy of the package, with a mile added to its units.txt
      d=/var/cache/sy-grade/gauge
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/gauge/. $d/ && cd $d && rm -rf target || exit 1
      echo 'mile 1609.344' >> units.txt
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out" | grep mile
    expect: 1 mile is 1609.344 m
    timeout: 120
  - name: The script runs again for units.txt only
    run: |
      d=/var/cache/sy-grade/gauge
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/gauge/. $d/ && cd $d && rm -rf target || exit 1
      cargo build -q 2>&1 | grep -m 1 -E '^error'
      for f in src/main.rs units.txt; do
        touch $f
        if cargo build -v 2>&1 | grep -q 'build-script-build`'; then echo "after touching $f, the script ran"; else echo "after touching $f, the script didn't run"; fi
      done
    expect: |
      after touching src/main.rs, the script didn't run
      after touching units.txt, the script ran
    timeout: 120
solution: |
  cd /home/learner/lab/gauge
  cat > build.rs <<'RS'
  use std::{env, fs, path::Path};

  // generates $OUT_DIR/units.rs from units.txt: a function with a match arm for each unit
  fn main() {
      println!("cargo::rerun-if-changed=units.txt");
      let text = fs::read_to_string("units.txt").unwrap();
      let mut arms = String::new();
      for line in text.lines() {
          let (unit, metres) = line.split_once(' ').unwrap();
          let metres: f64 = metres.parse().unwrap();
          arms += &format!("        {unit:?} => Some({metres:?}),\n");
      }
      let code = format!("pub fn metres(unit: &str) -> Option<f64> {{\n    match unit {{\n{arms}        _ => None,\n    }}\n}}\n");
      fs::write(Path::new(&env::var("OUT_DIR").unwrap()).join("units.rs"), code).unwrap();
  }
  RS
  cargo run
```

```task
id: greeter-loud
title: A cfg from the environment
goal: |
  `~/lab/greeter`'s `src/main.rs` prints one greeting or another, by a `cfg` named `loud`:

  ```rust
  fn main() {
      #[cfg(loud)]
      println!("HELLO, LEARNER!");
      #[cfg(not(loud))]
      println!("hello, learner");
  }
  ```

  Write `build.rs`, which sets `loud` when the environment variable `GREETER_LOUD` is `1`, so that:

  - `cargo run` prints `hello, learner`, and `GREETER_LOUD=1 cargo run` prints `HELLO, LEARNER!`;
  - each command prints its greeting whichever ran before it, without `cargo clean`;
  - the build has no `unexpected cfg` warnings.

  Don't change `src/main.rs`.
hints:
  - "`cargo::rustc-cfg=loud` sets it, and `cargo::rustc-check-cfg=cfg(loud)` declares it, every time."
  - "Cargo doesn't know that the script reads `GREETER_LOUD` until the script says so."
folder: /home/learner/lab/greeter
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/greeter/Cargo.toml ]; then
    pkg /home/learner/lab/greeter
    cat > /home/learner/lab/greeter/src/main.rs <<'RS'
  fn main() {
      #[cfg(loud)]
      println!("HELLO, LEARNER!");
      #[cfg(not(loud))]
      println!("hello, learner");
  }
  RS
  fi
checks:
  - name: The greeting follows GREETER_LOUD
    run: |
      # a fresh copy, run plain, loud and plain again
      d=/var/cache/sy-grade/greeter
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/greeter/. $d/ && cd $d && rm -rf target || exit 1
      unset GREETER_LOUD
      for v in "" 1 ""; do
        out=$(env ${v:+GREETER_LOUD=$v} cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
        printf '%s\n' "$out" | tail -n 1
      done
    expect: |
      hello, learner
      HELLO, LEARNER!
      hello, learner
    timeout: 120
  - name: No unexpected cfg warnings
    run: |
      d=/var/cache/sy-grade/greeter
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/greeter/. $d/ && cd $d && rm -rf target || exit 1
      echo "unexpected cfg warnings: $(cargo build 2>&1 | grep -c 'unexpected `cfg`')"
    expect: "unexpected cfg warnings: 0"
    timeout: 120
solution: |
  cd /home/learner/lab/greeter
  cat > build.rs <<'RS'
  fn main() {
      println!("cargo::rerun-if-changed=build.rs");
      println!("cargo::rerun-if-env-changed=GREETER_LOUD");
      println!("cargo::rustc-check-cfg=cfg(loud)");
      if std::env::var("GREETER_LOUD").as_deref() == Ok("1") {
          println!("cargo::rustc-cfg=loud");
      }
  }
  RS
  cargo run && GREETER_LOUD=1 cargo run
```

```task
id: levels-gcc
title: C, compiled by hand
goal: |
  `~/lab/levels` has a C function in `src/clamp.c`, `clamp_level`, which keeps a value between a low and a high one. Its `src/main.rs` declares it in an `unsafe extern "C"` block and calls it. Don't change either.

  Write `build.rs`, which compiles `src/clamp.c` into a static library in `OUT_DIR` and tells Cargo to link it, so that:

  - `cargo run` prints `-5 -> 0`, `40 -> 40` and `130 -> 100`;
  - a change to `src/clamp.c` is built, and the script runs again for it and not for `src/main.rs`;
  - the package has no build dependencies: run `gcc` and `ar` with `std::process::Command`, as the Cargo Book's example does.
hints:
  - "`gcc -c -fPIC src/clamp.c -o OUT_DIR/clamp.o` makes the object file, and `ar crs libclamp.a clamp.o`, run in `OUT_DIR`, the library."
  - "`cc` printed what to tell Cargo: `rustc-link-search=native=` the folder, and `rustc-link-lib=static=` the library's name, without `lib` and `.a`."
folder: /home/learner/lab/levels
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/levels/Cargo.toml ]; then
    pkg /home/learner/lab/levels
    cat > /home/learner/lab/levels/src/clamp.c <<'RS'
  /* value, kept between low and high */
  int clamp_level(int value, int low, int high) {
      if (value < low) return low;
      if (value > high) return high;
      return value;
  }
  RS
    cat > /home/learner/lab/levels/src/main.rs <<'RS'
  unsafe extern "C" {
      // from src/clamp.c
      fn clamp_level(value: i32, low: i32, high: i32) -> i32;
  }

  fn main() {
      for level in [-5, 40, 130] {
          println!("{level} -> {}", unsafe { clamp_level(level, 0, 100) });
      }
  }
  RS
  fi
checks:
  - name: cargo run prints the levels
    run: |
      cd /home/learner/lab/levels || exit 1
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: |
      -5 -> 0
      40 -> 40
      130 -> 100
    timeout: 120
  - name: A change to clamp.c is built, and the script runs for it only
    run: |
      # a copy, built, then touched and changed
      d=/var/cache/sy-grade/levels
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/levels/. $d/ && cd $d && rm -rf target || exit 1
      cargo build -q 2>&1 | grep -m 1 -E '^error'
      touch src/main.rs
      if cargo build -v 2>&1 | grep -q 'build-script-build`'; then echo "after touching src/main.rs, the script ran"; else echo "after touching src/main.rs, the script didn't run"; fi
      sed -i 's/return high;/return high - 1;/' src/clamp.c
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out" | tail -n 1
    expect: |
      after touching src/main.rs, the script didn't run
      130 -> 99
    timeout: 120
  - name: No build dependencies
    run: |
      cd /home/learner/lab/levels || exit 1
      cargo metadata -q --no-deps --format-version 1 2>/dev/null | python3 -c '
      import json, sys
      deps = json.load(sys.stdin)["packages"][0]["dependencies"]
      print("build dependencies:", sum(d["kind"] == "build" for d in deps))' || echo "the package doesn't load"
    expect: "build dependencies: 0"
    timeout: 120
solution: |
  cd /home/learner/lab/levels
  cat > build.rs <<'RS'
  use std::{env, process::Command};

  // compiles src/clamp.c into $OUT_DIR/libclamp.a with gcc and ar, and tells Cargo to link it
  fn main() {
      println!("cargo::rerun-if-changed=src/clamp.c");
      let out = env::var("OUT_DIR").unwrap();
      let gcc = Command::new("gcc")
          .args(["-c", "-fPIC", "src/clamp.c", "-o"])
          .arg(format!("{out}/clamp.o"))
          .status()
          .unwrap();
      assert!(gcc.success(), "gcc failed");
      let ar = Command::new("ar")
          .args(["crs", "libclamp.a", "clamp.o"])
          .current_dir(&out)
          .status()
          .unwrap();
      assert!(ar.success(), "ar failed");
      println!("cargo::rustc-link-search=native={out}");
      println!("cargo::rustc-link-lib=static=clamp");
  }
  RS
  cargo run
```
