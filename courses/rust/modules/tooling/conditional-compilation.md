---
id: conditional-compilation
title: "Conditional compilation"
summary: "One crate, many targets: Linux, Windows, a static musl binary, WebAssembly. Conditional compilation keeps code out of a build when a condition is false, before the compiler checks it. This lesson reads the conditions rustc sets for each target, and uses them: `#[cfg]` on items and statements, `all`, `any` and `not`, the `cfg!` macro and what it can't do, `cfg_select!`, `cfg_attr` choosing a module's file, a program built for three targets and run under wasmtime, a custom cfg passed with `--cfg`, and the `unexpected_cfgs` lint that catches a misspelled one."
minutes: 40
objectives:
  - "Read the configuration options rustc sets for a target with `rustc --print cfg`, for the host and for other targets"
  - "Keep items and statements in or out of a build with `#[cfg]` and the predicates `all`, `any`, `not`, `true` and `false`, and explain why code behind a false `cfg` isn't type-checked"
  - "Choose a value with `cfg!` and `cfg_select!`, and explain why both branches of a `cfg!` must compile for every target"
  - "Write target-specific code that builds for each target, with `#[cfg]` functions or `cfg_attr` picking a module's file, and check it with `cargo build --target`"
  - "Set a custom cfg with `--cfg`, declare it for the `unexpected_cfgs` lint in `[lints.rust]`, and read the lint's suggestions for a misspelled name or value"
sources:
  - title: "The Rust Reference: Conditional compilation"
    url: https://doc.rust-lang.org/reference/conditional-compilation.html
  - title: "The rustc book: Checking conditional configurations"
    url: https://doc.rust-lang.org/rustc/check-cfg.html
  - title: "The rustc book: Cargo Specifics - Checking Conditional Configurations"
    url: https://doc.rust-lang.org/rustc/check-cfg/cargo-specifics.html
  - title: "Macro std::cfg"
    url: https://doc.rust-lang.org/std/macro.cfg.html
resources:
  - title: "The rustc book: Platform Support"
    url: https://doc.rust-lang.org/rustc/platform-support.html
    kind: reference
    note: "Every target rustc knows, by tier: which ones are built and tested on each release, and which ones only build. The name in its first column is what `--target` and `rustup target add` take."
  - title: "The Cargo Book: Platform specific dependencies"
    url: https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html#platform-specific-dependencies
    kind: reference
    note: "The `[target.'cfg(...)'.dependencies]` tables, which take the same predicates as `#[cfg]`, so a dependency is built only for the targets that use it."
---

## What rustc knows about the target

Most code is the same on every machine. Some isn't: Unix files have permission bits and Windows files don't, a static binary links its C library and a dynamic one loads it, WebAssembly has no processes. Conditional compilation lets one crate hold each version, and keeps all but the right one out of each build. From the Reference: "Conditionally compiled source code is source code that is compiled only under certain conditions."

The conditions are configuration options, which rustc sets before it compiles anything. `rustc --print cfg` lists them:

```console runnable
$ rustc --print cfg
debug_assertions
panic="unwind"
target_abi=""
target_arch="aarch64"
target_endian="little"
target_env="gnu"
target_family="unix"
target_feature="neon"
target_has_atomic="128"
target_has_atomic="16"
target_has_atomic="32"
target_has_atomic="64"
target_has_atomic="8"
target_has_atomic="ptr"
target_has_atomic_primitive_alignment="128"
target_has_atomic_primitive_alignment="16"
target_has_atomic_primitive_alignment="32"
target_has_atomic_primitive_alignment="64"
target_has_atomic_primitive_alignment="8"
target_has_atomic_primitive_alignment="ptr"
target_os="linux"
target_pointer_width="64"
target_vendor="unknown"
unix
$ rustc --print cfg -O | grep -c debug_assertions
0
$ rustc --print cfg --target x86_64-pc-windows-msvc | grep -v -E '^target_(has_atomic|feature)'
debug_assertions
panic="unwind"
target_abi=""
target_arch="x86_64"
target_endian="little"
target_env="msvc"
target_family="windows"
target_os="windows"
target_pointer_width="64"
target_vendor="pc"
windows
$ rustc --print cfg --target wasm32-wasip2 | grep -v -E '^target_(has_atomic|feature)'
debug_assertions
panic="abort"
target_abi=""
target_arch="wasm32"
target_endian="little"
target_env="p2"
target_family="wasm"
target_os="wasi"
target_pointer_width="32"
target_vendor="unknown"
$ rustup target list --installed
aarch64-unknown-linux-gnu
aarch64-unknown-linux-musl
wasm32-wasip2
```

- `rustc --print cfg`: the options for the host, the machine rustc runs on. Each line is one option. The Reference: "Configuration options are either names or key-value pairs, and are either set or unset." `unix` and `debug_assertions` are names. `target_os="linux"` is a key and a value.
  - `debug_assertions`: set when the build has no optimizations, which is a dev build. The Reference: "This can be used to enable extra debugging code in development but not in production." `debug_assert!` is built on it.
  - `panic="unwind"`: what a panic does, unwinding the stack or aborting.
  - `target_arch="aarch64"`, the CPU. The sandbox runs on 64-bit ARM. On an Intel or AMD machine it's `x86_64`.
  - `target_endian="little"`: the order of a number's bytes in memory, from [[types-and-layout]].
  - `target_env="gnu"`: the C library and ABI, here glibc. `target_abi=""` would say more about the ABI, and here there's nothing more to say.
  - `target_family="unix"` and `target_os="linux"`: the family of operating systems, and the one in it. `unix`, the name on the last line, is set whenever the family is `unix`.
  - `target_feature="neon"`: a CPU feature the build can use, ARM's vector instructions. There's one line for each.
  - `target_has_atomic`: one line for each size of atomic the CPU has, from 8 bits to 128, and `ptr` for a pointer's size. `target_has_atomic_primitive_alignment` says which of those have the same alignment as the plain integer.
  - `target_pointer_width="64"`: a pointer, and so a `usize`, is 64 bits. `target_vendor="unknown"`: no vendor in this target's name.
- `-O` optimizes, and `grep -c` counts 0 lines with `debug_assertions`: a release build doesn't set it.
- `--target x86_64-pc-windows-msvc`: the options for another target. The `grep -v` leaves out the feature and atomic lines. rustc only needs to know the target to list them. The Reference's note: "Configuration values for a specified target can be displayed with rustc --print cfg --target $TARGET."
  - `target_arch="x86_64"`, `target_os="windows"`, `target_family="windows"` and `windows` instead of `unix`. `target_env="msvc"`: Microsoft's C runtime and linker. `target_vendor="pc"`.
- `--target wasm32-wasip2`: WebAssembly, run by a WASI runtime such as wasmtime. `panic="abort"`: this target can't unwind. `target_pointer_width="32"`: a pointer is 32 bits, so `usize` is too. `target_os="wasi"`, `target_family="wasm"`, and `target_env="p2"`, the second version of WASI's interface. Neither `unix` nor `windows`.
- `rustup target list --installed`: the targets whose standard library is installed, which is what `cargo build --target` needs. Listing a target's options doesn't need it, and building for it does. The sandbox has the host, `aarch64-unknown-linux-gnu`; the same CPU with musl as its C library; and `wasm32-wasip2`. `rustup target add NAME` installs another.

The code can't change any of these. The Reference: "It is not possible to set a configuration option from within the source code of the crate being compiled." The compiler sets them, or `--cfg` does, which comes later.

## The cfg attribute

`#[cfg(PREDICATE)]` on an item keeps it in the build only when the predicate is true. `~/lab/whereami` says where it runs:

```console runnable
$ cargo new whereami
    Creating binary (application) `whereami` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    println!("{} on {}", family(), std::env::consts::ARCH);
    #[cfg(debug_assertions)]
    println!("a debug build");
}

#[cfg(unix)]
fn family() -> &'static str {
    "unix"
}

#[cfg(windows)]
fn family() -> &'static str {
    42
}

#[cfg(not(any(unix, windows)))]
fn family() -> &'static str {
    "something else"
}
$ cargo run -q
unix on aarch64
a debug build
$ cargo run -q --release
unix on aarch64
$ cargo expand 2>/dev/null
#![feature(prelude_import)]
extern crate std;
#[prelude_import]
use std::prelude::rust_2024::*;
fn main() {
    {
        ::std::io::_print(
            format_args!("{0} on {1}\n", family(), std::env::consts::ARCH),
        );
    };
    {
        ::std::io::_print(format_args!("a debug build\n"));
    };
}
fn family() -> &'static str {
    "unix"
}
$ cargo build -q --target wasm32-wasip2 && wasmtime run target/wasm32-wasip2/debug/whereami.wasm
something else on wasm32
a debug build
```

- `#[cfg(debug_assertions)]` is on a statement, the second `println!`. The Reference: "The cfg attribute may be used anywhere attributes are allowed." On a function, a `use`, a module, a struct's field, an enum's variant, a match arm, a statement.
- There are three functions named `family`. Two in one module would be an error. Here at most one survives each build, and that's what the predicates are written to ensure: `unix`, `windows`, and `not(any(unix, windows))`, which is true when neither is.
- The `windows` version returns `42` where it promises a `&'static str`. That's a type error, and the build doesn't report it.
- `cargo run -q`: `unix on aarch64` and `a debug build`. `std::env::consts::ARCH` is the CPU, as a string.
- `cargo run -q --release`: the debug line is gone. The release profile turns optimizations on, and with them `debug_assertions` off.
- `cargo expand` prints the crate after every macro has run, as in [[declarative-macros]]. `2>/dev/null` hides Cargo's progress lines.
  - `main` and one `family`, the `unix` one, with `"unix"`. The other two aren't hidden: they're gone. From the Reference: "If any predicate is false, the form is removed from the source code."
  - The `println!`s have become calls to `_print`, and the `#[cfg]` on the debug line has gone with them. The Reference: "If the predicates are true, the form is rewritten to not have the cfg attributes on it."
  - The lines above `main`, `extern crate std` and the prelude `use`, are what the compiler adds to every crate.
- That's why the type error didn't show. The `windows` function was removed before the compiler looked at types. It was only parsed. A build for Windows would keep it and report the error. Code for a target you don't build is code nobody has compiled, and the only way to check it is to build for that target.
- `cargo build --target wasm32-wasip2` builds for WASI, into `target/wasm32-wasip2/debug/whereami.wasm`. `wasmtime run` runs it. `something else on wasm32`: neither `unix` nor `windows` is set, so the third `family` is the one that stayed.

The predicates:

| Predicate | True when |
| --- | --- |
| `unix` | The name is set |
| `target_os = "linux"` | The key is set to that value. A key can have several values at once, such as `target_feature` |
| `all(A, B, ...)` | Every predicate in it is true, or the list is empty |
| `any(A, B, ...)` | At least one is true. Empty, it's false |
| `not(A)` | `A` is false |
| `true`, `false` | Always, or never |

They nest: `#[cfg(all(unix, not(target_os = "macos")))]` is every Unix but macOS. `#[cfg(false)]` takes code out of every build, which is a way to keep it parsed without compiling it.

## cfg! and cfg_select!

The attribute removes code. Two macros choose a value instead:

```console runnable
$ cat src/main.rs
fn main() {
    let build = if cfg!(debug_assertions) { "debug" } else { "release" };
    let libc = cfg_select! {
        target_env = "gnu" => "glibc, loaded when the program starts",
        target_env = "musl" => "musl, linked into the binary",
    };
    println!("{} on {}, a {build} build", family(), std::env::consts::ARCH);
    println!("C library: {libc}");
}

#[cfg(unix)]
fn family() -> &'static str {
    "unix"
}

#[cfg(not(unix))]
fn family() -> &'static str {
    "something else"
}
$ cargo run -q
unix on aarch64, a debug build
C library: glibc, loaded when the program starts
$ cargo run -q --release
unix on aarch64, a release build
C library: glibc, loaded when the program starts
$ cargo run -q --target aarch64-unknown-linux-musl
unix on aarch64, a debug build
C library: musl, linked into the binary
$ file target/debug/whereami target/aarch64-unknown-linux-musl/debug/whereami | cut -d, -f1,4
target/debug/whereami:                            ELF 64-bit LSB pie executable, dynamically linked
target/aarch64-unknown-linux-musl/debug/whereami: ELF 64-bit LSB executable, statically linked
$ cargo build -q --target wasm32-wasip2
error: none of the predicates in this `cfg_select` evaluated to true
 --> src/main.rs:3:16
  |
3 |       let libc = cfg_select! {
  |  ________________^
4 | |         target_env = "gnu" => "glibc, loaded when the program starts",
5 | |         target_env = "musl" => "musl, linked into the binary",
6 | |     };
  | |_____^

error: could not compile `whereami` (bin "whereami") due to 1 previous error
$ sed -i 's/^        target_env = "musl" => .*/&\n        _ => "none",/' src/main.rs && sed -n '3,7p' src/main.rs
    let libc = cfg_select! {
        target_env = "gnu" => "glibc, loaded when the program starts",
        target_env = "musl" => "musl, linked into the binary",
        _ => "none",
    };
$ cargo build -q --target wasm32-wasip2 && wasmtime run target/wasm32-wasip2/debug/whereami.wasm
something else on wasm32, a debug build
C library: none
```

- `cfg!(debug_assertions)` is the literal `true` or `false`. The `if` picks `"debug"` or `"release"`. Both branches stay in the program, and an optimized build drops the one that can't run.
- `cfg_select!` picks the first arm whose predicate is true, and becomes that arm's value. The Reference: "cfg_select expands to the payload of the first arm whose configuration predicate evaluates to true." The arms here look at `target_env`: `gnu` or `musl`.
- `cargo run -q`: the host build, `glibc, loaded when the program starts`. `--release`: `a release build`, through `cfg!`.
- `cargo run -q --target aarch64-unknown-linux-musl`: the same program built for the musl target and run. The sandbox's CPU runs it as it is. `target_env` is `musl`, so the second arm.
- `file ... | cut -d, -f1,4`: the first and fourth parts of `file`'s description of each binary. The glibc one is `dynamically linked`: it loads the C library when it starts. The musl one is `statically linked`: the C library is inside it, and it runs on any Linux of that CPU. Its `executable`, not `pie executable`, is a binary loaded at a fixed address.
- `cargo build --target wasm32-wasip2`: `none of the predicates in this cfg_select evaluated to true`. WASI's `target_env` is `p2`. The Reference: "It is a compile error if none of the predicates evaluate to true." The macro won't make up a value.
- The `sed` adds an arm after the musl one, and `sed -n '3,7p'` prints lines 3 to 7. `_` is always true: "The configuration predicate _ always evaluates to true." It goes last, since the first true arm wins.
- The WASI build now works, and prints `C library: none`.

`cfg_select!` works for items too: arms in braces, each with a version of a function, as the Reference shows. It replaces a chain of `#[cfg]`s whose predicates have to exclude each other by hand.

`cfg!` has a limit. From its docs: "cfg!, unlike #[cfg], does not remove any code and only evaluates to true or false." A function that reads Unix permission bits:

```console runnable
$ printf 'rice\n' > notes.txt && chmod 640 notes.txt && ls -l notes.txt | cut -d' ' -f1
-rw-r-----
$ cat src/main.rs
use std::fs;
use std::io;
use std::os::unix::fs::PermissionsExt;

/// The file's permission bits on Unix, and its size anywhere else.
fn describe(path: &str) -> io::Result<String> {
    let meta = fs::metadata(path)?;
    if cfg!(unix) {
        Ok(format!("mode {:o}", meta.permissions().mode() & 0o777))
    } else {
        Ok(format!("{} bytes", meta.len()))
    }
}

fn main() {
    for path in std::env::args().skip(1) {
        match describe(&path) {
            Ok(text) => println!("{path}: {text}"),
            Err(e) => println!("{path}: {e}"),
        }
    }
}
$ cargo run -q -- notes.txt missing.txt
notes.txt: mode 640
missing.txt: No such file or directory (os error 2)
$ cargo build -q --target wasm32-wasip2
error[E0433]: cannot find `unix` in `os`
 --> src/main.rs:3:14
  |
3 | use std::os::unix::fs::PermissionsExt;
  |              ^^^^ could not find `unix` in `os`

error[E0599]: no method named `mode` found for struct `Permissions` in the current scope
 --> src/main.rs:9:52
  |
9 |         Ok(format!("mode {:o}", meta.permissions().mode() & 0o777))
  |                                                    ^^^^ method not found in `Permissions`

Some errors have detailed explanations: E0433, E0599.
For more information about an error, try `rustc --explain E0433`.
error: could not compile `whereami` (bin "whereami") due to 2 previous errors
```

- The `printf` writes `notes.txt`, and `chmod 640` sets its permissions: the owner reads and writes, the group reads, others nothing. `ls -l` shows that as `-rw-r-----`, and `cut` keeps that column.
- `use std::os::unix::fs::PermissionsExt` imports a trait from `std::os::unix`, the part of the standard library that only exists on Unix. It adds `mode()` to `Permissions`: the permission bits as a number.
- `describe` asks `cfg!(unix)` which line to run. On Linux, `mode 640`: `{:o}` prints the bits in octal, as `chmod` takes them, and `& 0o777` keeps the permission bits and drops the file type above them.
- `missing.txt`: the error from `fs::metadata`, `No such file or directory (os error 2)`. 2 is Linux's number for it, `ENOENT`.
- The WASI build fails twice. `could not find unix in os`: there's no `std::os::unix` on WASI. And `no method named mode`: without the trait, `Permissions` has no `mode()`. The `else` branch would have run there, but the `if` branch still has to compile. The std docs: "all blocks in an if/else expression need to be valid when cfg! is used for the condition, regardless of what cfg! is evaluating."

`cfg!` is for code that compiles on every target, and only behaves differently. Code that uses an API one target doesn't have needs `#[cfg]`, so that the other targets never see it.

## Target-specific modules

A function per target, each behind `#[cfg]`, works for a function. For more than one, a module per target keeps each target's code together. `cfg_attr` picks the file:

```console runnable
$ cat src/describe_unix.rs
use std::fs;
use std::io;
use std::os::unix::fs::PermissionsExt;

/// The file's permission bits, in octal, as `ls -l` and `chmod` write them.
pub fn describe(path: &str) -> io::Result<String> {
    let mode = fs::metadata(path)?.permissions().mode();
    Ok(format!("mode {:o}", mode & 0o777))
}
$ cat src/describe_portable.rs
use std::fs;
use std::io;

/// For targets without Unix permission bits: the file's size.
pub fn describe(path: &str) -> io::Result<String> {
    Ok(format!("{} bytes", fs::metadata(path)?.len()))
}
$ cat src/main.rs
#[cfg_attr(unix, path = "describe_unix.rs")]
#[cfg_attr(not(unix), path = "describe_portable.rs")]
mod describe;

fn main() {
    for path in std::env::args().skip(1) {
        match describe::describe(&path) {
            Ok(text) => println!("{path}: {text}"),
            Err(e) => println!("{path}: {e}"),
        }
    }
}
$ cargo run -q -- notes.txt missing.txt
notes.txt: mode 640
missing.txt: No such file or directory (os error 2)
$ cargo build -q --target wasm32-wasip2 && wasmtime run --dir . target/wasm32-wasip2/debug/whereami.wasm notes.txt missing.txt
notes.txt: 5 bytes
missing.txt: No such file or directory (os error 44)
$ wasmtime run target/wasm32-wasip2/debug/whereami.wasm notes.txt
notes.txt: No such file or directory (os error 44)
```

- `describe_unix.rs` has the Unix version, with the import it needs. Nothing in it has a `#[cfg]`: the file is only compiled when the module points at it.
- `describe_portable.rs` has a version that works anywhere: `len()`, the size in bytes, which every target has.
- `#[cfg_attr(unix, path = "describe_unix.rs")]`: when `unix` is set, the attribute becomes `#[path = "describe_unix.rs"]`. From the Reference: "When the configuration predicate is true, cfg_attr expands out to the attributes listed after the predicate." `path` tells `mod describe;` which file to read, in place of `describe.rs`.
- The second `cfg_attr` covers the opposite case. On each target, exactly one of the two is true, and `mod describe` gets one file.
- Linux: `mode 640`, as before.
- WASI: the build works. `wasmtime run --dir .` gives the program the current folder: WASI code can only open files in folders the runtime lets it see. `notes.txt: 5 bytes`, `rice` and its newline. `missing.txt`: the same error text, with `os error 44`. That's WASI's number for `ENOENT`, which isn't Linux's.
- Without `--dir .`, the program can't see `notes.txt`, and gets the same error. The folder you ran it from isn't the program's.

The other ways to write the same split:

- `#[cfg(unix)] mod unix;` and `#[cfg(not(unix))] mod portable;`, each with its own name, and a `use` behind the same `cfg`s that gives one of them a common name.
- Functions behind `#[cfg]` in one file, as `family` was, when there are only one or two.
- A dependency only some targets need goes in `[target.'cfg(unix)'.dependencies]` in `Cargo.toml`, which takes the same predicates, as [[cargo-in-depth]] showed.

`cfg_attr` takes any attribute, and more than one after the predicate. `#[cfg_attr(test, derive(PartialEq))]` derives `PartialEq` only for the tests.

## A cfg of your own

`--cfg NAME` sets a name, and `--cfg 'NAME="VALUE"'` a key and a value. Cargo sets `feature = "..."` this way for each feature that's on, and `test` for the test build. For your own, Cargo passes `RUSTFLAGS` to rustc:

```console runnable
$ cat src/main.rs
#[cfg_attr(unix, path = "describe_unix.rs")]
#[cfg_attr(not(unix), path = "describe_portable.rs")]
mod describe;

fn main() {
    for path in std::env::args().skip(1) {
        #[cfg(trace_io)]
        eprintln!("reading {path}");
        match describe::describe(&path) {
            Ok(text) => println!("{path}: {text}"),
            Err(e) => println!("{path}: {e}"),
        }
    }
}
$ cargo run -q -- notes.txt
warning: unexpected `cfg` condition name: `trace_io`
 --> src/main.rs:7:15
  |
7 |         #[cfg(trace_io)]
  |               ^^^^^^^^
  |
  = help: expected names are: `docsrs`, `feature`, and `test` and 34 more
  = help: consider using a Cargo feature instead
  = help: or consider adding in `Cargo.toml` the `check-cfg` lint config for the lint:
           [lints.rust]
           unexpected_cfgs = { level = "warn", check-cfg = ['cfg(trace_io)'] }
  = help: or consider adding `println!("cargo::rustc-check-cfg=cfg(trace_io)");` to the top of the `build.rs`
  = note: see <https://doc.rust-lang.org/nightly/rustc/check-cfg/cargo-specifics.html> for more information about checking conditional configuration
  = note: `#[warn(unexpected_cfgs)]` on by default

notes.txt: mode 640
$ RUSTFLAGS='--cfg trace_io' cargo run -q -- notes.txt
warning: unexpected `cfg` condition name: `trace_io`
 --> src/main.rs:7:15
  |
7 |         #[cfg(trace_io)]
  |               ^^^^^^^^
  |
  = help: expected names are: `docsrs`, `feature`, and `test` and 34 more
  = help: consider using a Cargo feature instead
  = help: or consider adding in `Cargo.toml` the `check-cfg` lint config for the lint:
           [lints.rust]
           unexpected_cfgs = { level = "warn", check-cfg = ['cfg(trace_io)'] }
  = help: or consider adding `println!("cargo::rustc-check-cfg=cfg(trace_io)");` to the top of the `build.rs`
  = note: see <https://doc.rust-lang.org/nightly/rustc/check-cfg/cargo-specifics.html> for more information about checking conditional configuration
  = note: `#[warn(unexpected_cfgs)]` on by default

reading notes.txt
notes.txt: mode 640
$ printf '\n[lints.rust]\nunexpected_cfgs = { level = "warn", check-cfg = ["cfg(trace_io)"] }\n' >> Cargo.toml && tail -n 2 Cargo.toml
[lints.rust]
unexpected_cfgs = { level = "warn", check-cfg = ["cfg(trace_io)"] }
$ RUSTFLAGS='--cfg trace_io' cargo run -q -- notes.txt
reading notes.txt
notes.txt: mode 640
```

- `#[cfg(trace_io)]` on the `eprintln!`: a trace of each file read, on stderr, only in builds that ask for it.
- `cargo run -q`, without the flag: a warning, `unexpected cfg condition name: trace_io`. rustc checks every name a `#[cfg]` uses against a list of the names it expects, and `trace_io` isn't on it. The `help` lines give three ways to fix that: a Cargo feature, a `check-cfg` entry in `Cargo.toml`, or a line in a build script.
- `RUSTFLAGS='--cfg trace_io'`: the same warning, and then `reading notes.txt` before the output. The flag set the name, and the `eprintln!` stayed in. The warning didn't go: setting a name isn't declaring it. From the rustc book: "The command line --cfg arguments are currently NOT checked but may very well be checked in the future."
- The `printf` adds a `[lints.rust]` table to `Cargo.toml`, the one the warning suggested. `unexpected_cfgs` is the lint, still at `warn`, and `check-cfg` lists the names it should expect. `tail -n 2` shows the table.
- The run with the flag: no warning, and the trace.

`RUSTFLAGS` applies to every crate in the build, dependencies included, so the first build with a new value compiles all of them again. Cargo keeps the build of each value it has seen, as it did for `-C target-cpu=native` in the lesson on rustc's flags, so going back to one is `Fresh`. A Cargo feature, from [[cargo-in-depth]], is the usual way to make something optional. A `--cfg` suits a setting that isn't part of the crate's interface: something only its own developers or CI turn on.

A build script can set one as well, with `cargo::rustc-cfg`, and declares it with `cargo::rustc-check-cfg`, as the build scripts lesson of [[cargo-in-depth]] did. The rustc book on the `Cargo.toml` way: "it is mainly useful when the list of expected cfgs is known in advance."

## Catching a misspelled cfg

A `#[cfg]` with a typo in it is false on every target, and its code silently never compiles. The `unexpected_cfgs` lint exists for that:

```console runnable
$ cat src/typos.rs
#[cfg(target_os = "linx")]
pub fn on_linux() {}

#[cfg(windws)]
pub fn on_windows() {}

#[cfg(feature = "jsn")]
pub fn as_json() {}
$ sed -i '3a mod typos;' src/main.rs && sed -n '1,4p' src/main.rs
#[cfg_attr(unix, path = "describe_unix.rs")]
#[cfg_attr(not(unix), path = "describe_portable.rs")]
mod describe;
mod typos;
$ cargo build -q
warning: unexpected `cfg` condition value: `linx`
 --> src/typos.rs:1:7
  |
1 | #[cfg(target_os = "linx")]
  |       ^^^^^^^^^^^^------
  |                   |
  |                   help: there is a expected value with a similar name: `"linux"`
  |
  = note: expected values for `target_os` are: `aix`, `amdhsa`, `android`, `cuda`, `cygwin`, `dragonfly`, `emscripten`, `espidf`, `freebsd`, `fuchsia`, `haiku`, `helenos`, `hermit`, `horizon`, `hurd`, `illumos`, `ios`, `l4re`, `linux`, `lynxos178`, `macos`, `managarm`, `motor`, `netbsd`, `none`, `nto`, `nuttx`, `openbsd`, `psp`, `psx`, `qnx`, `qurt`, `redox`, `rtems`, and `solaris` and 15 more
  = note: see <https://doc.rust-lang.org/nightly/rustc/check-cfg/cargo-specifics.html> for more information about checking conditional configuration
  = note: requested on the command line with `-W unexpected-cfgs`

warning: unexpected `cfg` condition name: `windws`
 --> src/typos.rs:4:7
  |
4 | #[cfg(windws)]
  |       ^^^^^^ help: there is a config with a similar name: `windows`
  |
  = help: consider using a Cargo feature instead
  = help: or consider adding in `Cargo.toml` the `check-cfg` lint config for the lint:
           [lints.rust]
           unexpected_cfgs = { level = "warn", check-cfg = ['cfg(windws)'] }
  = help: or consider adding `println!("cargo::rustc-check-cfg=cfg(windws)");` to the top of the `build.rs`
  = note: see <https://doc.rust-lang.org/nightly/rustc/check-cfg/cargo-specifics.html> for more information about checking conditional configuration

warning: unexpected `cfg` condition value: `jsn`
 --> src/typos.rs:7:7
  |
7 | #[cfg(feature = "jsn")]
  |       ^^^^^^^^^^^^^^^ help: remove the condition
  |
  = note: no expected values for `feature`
  = help: consider adding `jsn` as a feature in `Cargo.toml`
  = note: see <https://doc.rust-lang.org/nightly/rustc/check-cfg/cargo-specifics.html> for more information about checking conditional configuration

$ touch src/main.rs && cargo build -v 2>&1 | grep -o -E -- "--check-cfg '[^']*'"
--check-cfg 'cfg(trace_io)'
--check-cfg 'cfg(docsrs,test)'
--check-cfg 'cfg(feature, values())'
```

- `typos.rs` has three functions behind misspelled predicates. The `sed` adds `mod typos;` after line 3 of `main.rs`.
- `target_os = "linx"`: `unexpected cfg condition value`. The name is a well-known one, and rustc knows its values: the note lists every `target_os` it knows, and the help line has the nearest, `"linux"`.
- The note under it, `requested on the command line with -W unexpected-cfgs`: Cargo turned the `[lints.rust]` table into a `-W` flag for rustc, and the lint now runs at the level that table set.
- `windws`: `unexpected cfg condition name`, and the nearest well-known name, `windows`.
- `feature = "jsn"`: `no expected values for feature`. This package has no `[features]` at all, so no value of `feature` is expected. With a `json` feature, the warning would list it.
- No warning about the three functions being unused: they were removed before that lint runs. Without `unexpected_cfgs`, nothing would say these functions never compile.
- `cargo build -v` prints the rustc command Cargo runs, and `grep -o` keeps its `--check-cfg` arguments. `touch` makes Cargo build again, so there's a command to print.
  - `cfg(trace_io)`: from `[lints.rust]`.
  - `cfg(docsrs,test)`: two names Cargo always expects. `test` is set for the test build. `docsrs` is the name docs.rs sets when it builds a crate's documentation, for code that only the published docs need.
  - `cfg(feature, values())`: the features this package declares, none. With `[features] json = []`, it would be `values("json")`.

The rustc book on what's checked: rustc checks every `#[cfg]` it reaches, against "a list of the expected config names and values." The well-known names, such as `target_os`, `unix`, `debug_assertions` and `doc`, need no declaration: "Well known names and values are implicitly added as long as at least one --check-cfg argument is present." Cargo always passes at least one.

The forms of `check-cfg`, from the rustc book:

| `check-cfg` entry | Expects |
| --- | --- |
| `cfg(trace_io)` | The name `trace_io`, with no value |
| `cfg(level, values("low", "high"))` | `level = "low"` and `level = "high"`, and no other value |
| `cfg(level, values(any()))` | `level` with any value |
| `cfg(a, b)` | The names `a` and `b` |

In CI, `level = "deny"` in place of `"warn"` turns a misspelled cfg into an error.

```mistakes Common mistakes
- **Using `cfg!` around an API one target lacks.** Both branches compile on every target. Put the code behind `#[cfg]`, in a function or a module of its own.
- **Trusting a build for one target.** Code behind a false `cfg` is parsed, not checked. Build for each target you support, `cargo build --target ...` or a CI job per target.
- **Two `#[cfg]` versions that can both be true, or both false.** Two functions of the same name, or none. Write the second as the `not(...)` of the first, or use `cfg_select!` with a `_` arm.
- **A `cfg_select!` without a `_` arm.** A target none of the arms match is a compile error. Add a `_` arm, or a `compile_error!` that says which targets are supported.
- **Ignoring `unexpected cfg condition name`.** A misspelled name is false everywhere, and its code never builds. Fix the name, or declare it in `[lints.rust]`'s `check-cfg`.
- **Thinking `--cfg` declares a name.** It sets it. The check still warns until `check-cfg` lists it.
- **A custom cfg for what a feature does.** A feature is part of the crate's interface, and its dependents can turn it on. `--cfg` through `RUSTFLAGS` is for the people who build the crate itself, and rebuilds every dependency.
- **Expecting `debug_assertions` in a release build.** The release profile turns it off. Code under it, `debug_assert!` included, isn't in the release binary.
```

## Check yourself

```quiz
id: unchecked
question: "A crate has `#[cfg(windows)] fn path() -> String { 42 }`. `cargo build` on Linux succeeds. Why?"
options:
  - text: "The function is removed before type checking, because `windows` isn't set on Linux"
    correct: true
  - text: "rustc checks the function, and the error is only a warning on Linux"
    why: "It's a type error, which is never a warning. rustc never got to types for this function: it was gone by then."
  - text: "Unused functions aren't type-checked"
    why: "An unused function is type-checked, and gets a `dead_code` warning on top. This one isn't in the crate at all."
explain: "A false `#[cfg]` removes the item after parsing. Only a build for Windows would type-check it, so every supported target needs a build of its own."
```

```quiz
id: cfg-macro
question: "`if cfg!(unix) { use_unix_api() } else { portable() }` fails to build for `wasm32-wasip2`, with `could not find unix in os`. Why?"
options:
  - text: "`cfg!` is only `true` or `false`: both branches stay in the code, and both must compile on WASI"
    correct: true
  - text: "`cfg!` doesn't work for WebAssembly targets"
    why: "It works on every target. Here it's `false`, and the `else` branch would run."
  - text: "`unix` is set on WASI"
    why: "It isn't: `rustc --print cfg --target wasm32-wasip2` has no `unix` line. That's why the `if` would take the `else` branch."
explain: "Use `#[cfg(unix)]` on a function or module, and `#[cfg(not(unix))]` on the other version, so WASI never sees the Unix code."
```

```quiz
id: select
question: "`cfg_select! { target_os = \"linux\" => \"linux\", windows => \"windows\" }` builds on Linux. What happens on macOS?"
options:
  - text: "A compile error: none of the predicates is true, and there's no `_` arm"
    correct: true
  - text: "It evaluates to `()`"
    why: "It doesn't make up a value. No true arm is an error."
  - text: "It picks the last arm"
    why: "It picks the first true arm, and there's none."
explain: "A `_` arm last, `_ => \"other\"`, is always true, and catches every target the other arms don't name."
```

```quiz
id: declare
question: "`RUSTFLAGS='--cfg fast' cargo build` warns `unexpected cfg condition name: fast`, though the flag sets it. What makes the warning go?"
options:
  - text: "`[lints.rust] unexpected_cfgs = { level = \"warn\", check-cfg = ['cfg(fast)'] }` in `Cargo.toml`"
    correct: true
  - text: "Passing `--cfg fast` on every build"
    why: "Setting a name doesn't declare it. The warning came from a build that set it."
  - text: "`#[allow(dead_code)]` on the code under `#[cfg(fast)]`"
    why: "The lint is `unexpected_cfgs`, about the name in the `cfg`. `dead_code` has nothing to do with it."
explain: "`check-cfg` lists the names and values the lint expects. A build script can declare one with `cargo::rustc-check-cfg` instead."
```

```quiz
id: typo
question: "`#[cfg(target_os = \"linx\")] mod linux;` is in a crate, and the lint is off. What happens on Linux?"
options:
  - text: "The module is never compiled on any target, and nothing says so"
    correct: true
  - text: "rustc rejects the unknown OS name"
    why: "Any string is a valid value. It's just never the value that's set, so the predicate is false everywhere."
  - text: "It matches Linux, since the names are close"
    why: "Values are compared exactly. Closeness only shows up in the lint's suggestion."
explain: "The `unexpected_cfgs` lint is what catches it: `unexpected cfg condition value: linx`, with `\"linux\"` as the nearest expected value."
```

```quiz
id: cfg-attr
question: "What does `#[cfg_attr(unix, path = \"sys_unix.rs\")] mod sys;` do on Linux?"
options:
  - text: "It becomes `#[path = \"sys_unix.rs\"] mod sys;`, so the module's code comes from `sys_unix.rs`"
    correct: true
  - text: "It keeps `mod sys` only on Unix"
    why: "That's `#[cfg(unix)]`. `cfg_attr` adds attributes when its predicate is true. It never removes the item."
  - text: "It looks for `sys.rs` first, and `sys_unix.rs` if that's missing"
    why: "With `path`, the module is read from that file and no other."
explain: "On a target where `unix` isn't set, the attribute disappears, and `mod sys;` reads `sys.rs`, unless another `cfg_attr` gives it a path."
```

## Practice

```task
id: portable
title: Build it for WASI too
goal: |
  `~/lab/portable` describes the files named on its command line: `notes.txt: mode 640`, the permission bits of each. It builds on Linux, and fails for `wasm32-wasip2`, because it uses `std::os::unix`.

  Make it build and run on both, without changing what it does on Linux:

  - On Unix, each file is still `PATH: mode NNN`, the bits in octal. On every other target, `PATH: N bytes`, the file's size.
  - The first line of output is `debug build` or `release build`, from the build's own configuration.
  - A build with `--cfg trace_io` in `RUSTFLAGS` prints `reading PATH` on stderr before each file. A build without it doesn't have that code at all.
  - No build warns: not the Linux one, not the WASI one, not the one with `--cfg trace_io`.

  `cargo build --target wasm32-wasip2` builds the WASI version, and `wasmtime run --dir . target/wasm32-wasip2/debug/portable.wasm notes.txt` runs it.
hints:
  - "`cfg!(unix)` won't do for the mode: both branches must compile on WASI. Two versions of `describe`, one under `#[cfg(unix)]` with the `use` inside it, one under `#[cfg(not(unix))]`."
  - "`cfg!(debug_assertions)` is `true` in a dev build and `false` in a release build."
  - "`#[cfg(trace_io)]` goes on the `eprintln!` statement. `[lints.rust]` in `Cargo.toml` takes `unexpected_cfgs = { level = \"warn\", check-cfg = ['cfg(trace_io)'] }`."
folder: /home/learner/lab/portable
setup: |
  if [ ! -e /home/learner/lab/portable/Cargo.toml ]; then
    mkdir -p /home/learner/lab/portable/src
    cd /home/learner/lab/portable
    printf '[package]\nname = "portable"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    printf 'rice\n' > notes.txt
    chmod 640 notes.txt
    cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;
  use std::io;
  use std::os::unix::fs::PermissionsExt;

  /// The file's permission bits, in octal, as `ls -l` and `chmod` write them.
  fn describe(path: &str) -> io::Result<String> {
      let mode = fs::metadata(path)?.permissions().mode();
      Ok(format!("mode {:o}", mode & 0o777))
  }

  fn main() {
      for path in env::args().skip(1) {
          match describe(&path) {
              Ok(text) => println!("{path}: {text}"),
              Err(e) => println!("{path}: {e}"),
          }
      }
  }
  RS
  fi
checks:
  - name: On Linux, the build line, then each file's mode
    run: |
      rm -rf /var/tmp/portable-probe && mkdir -p /var/tmp/portable-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/portable/ /var/tmp/portable-probe/
      cd /var/tmp/portable-probe
      cargo build --offline -q --target-dir /var/tmp/portable-target 2>/dev/null || { echo "the program doesn't build"; exit 0; }
      out=$(/var/tmp/portable-target/debug/portable notes.txt missing.txt 2>/dev/null | paste -s -d / -)
      echo "${out:-nothing}"
    expect: "debug build/notes.txt: mode 640/missing.txt: No such file or directory (os error 2)"
    timeout: 240
  - name: A release build says so
    run: |
      rm -rf /var/tmp/portable-probe && mkdir -p /var/tmp/portable-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/portable/ /var/tmp/portable-probe/
      cd /var/tmp/portable-probe
      cargo build --offline -q --release --target-dir /var/tmp/portable-target 2>/dev/null || { echo "the release build fails"; exit 0; }
      first=$(/var/tmp/portable-target/release/portable notes.txt 2>/dev/null | head -n 1)
      echo "release: ${first:-nothing}"
    expect: "release: release build"
    timeout: 240
  - name: It builds for WASI without a warning, and reports the size there
    run: |
      rm -rf /var/tmp/portable-probe && mkdir -p /var/tmp/portable-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/portable/ /var/tmp/portable-probe/
      cd /var/tmp/portable-probe
      log=$(cargo build --offline --target wasm32-wasip2 --target-dir /var/tmp/portable-target 2>&1) || { echo "the WASI build fails: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      w=$(printf '%s\n' "$log" | grep -c '^warning')
      out=$(wasmtime run --dir . /var/tmp/portable-target/wasm32-wasip2/debug/portable.wasm notes.txt 2>/dev/null | paste -s -d / -)
      echo "warnings: $w; wasi: ${out:-nothing}"
    expect: "warnings: 0; wasi: debug build/notes.txt: 5 bytes"
    timeout: 240
  - name: --cfg trace_io traces each read, and no build warns about it
    run: |
      rm -rf /var/tmp/portable-probe && mkdir -p /var/tmp/portable-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/portable/ /var/tmp/portable-probe/
      cd /var/tmp/portable-probe
      log=$(RUSTFLAGS='--cfg trace_io' cargo build --offline --target-dir /var/tmp/portable-trace 2>&1) || { echo "the build with --cfg trace_io fails"; exit 0; }
      w1=$(printf '%s\n' "$log" | grep -c '^warning')
      log=$(cargo build --offline --target-dir /var/tmp/portable-target 2>&1) || { echo "the program doesn't build"; exit 0; }
      w2=$(printf '%s\n' "$log" | grep -c '^warning')
      with=$(/var/tmp/portable-trace/debug/portable notes.txt missing.txt 2>&1 >/dev/null | paste -s -d / -)
      without=$(/var/tmp/portable-target/debug/portable notes.txt missing.txt 2>&1 >/dev/null | paste -s -d / -)
      echo "warnings: $((w1 + w2)); with: ${with:-nothing}; without: ${without:-nothing}"
    expect: "warnings: 0; with: reading notes.txt/reading missing.txt; without: nothing"
    timeout: 240
solution: |
  cd /home/learner/lab/portable
  printf '\n[lints.rust]\nunexpected_cfgs = { level = "warn", check-cfg = ["cfg(trace_io)"] }\n' >> Cargo.toml
  cat > src/main.rs <<'RS'
  use std::env;
  use std::fs;
  use std::io;

  /// The file's permission bits, in octal, as `ls -l` and `chmod` write them.
  #[cfg(unix)]
  fn describe(path: &str) -> io::Result<String> {
      use std::os::unix::fs::PermissionsExt;
      let mode = fs::metadata(path)?.permissions().mode();
      Ok(format!("mode {:o}", mode & 0o777))
  }

  /// For targets without Unix permission bits: the file's size.
  #[cfg(not(unix))]
  fn describe(path: &str) -> io::Result<String> {
      Ok(format!("{} bytes", fs::metadata(path)?.len()))
  }

  fn main() {
      println!("{} build", if cfg!(debug_assertions) { "debug" } else { "release" });
      for path in env::args().skip(1) {
          #[cfg(trace_io)]
          eprintln!("reading {path}");
          match describe(&path) {
              Ok(text) => println!("{path}: {text}"),
              Err(e) => println!("{path}: {e}"),
          }
      }
  }
  RS
  cargo run -q -- notes.txt
  cargo build --target wasm32-wasip2
  wasmtime run --dir . target/wasm32-wasip2/debug/portable.wasm notes.txt
  RUSTFLAGS='--cfg trace_io' cargo run -q -- notes.txt
```
