---
id: rustup-and-toolchains
title: rustup and toolchains
summary: "rustup installs Rust in versions called toolchains and decides, every time you type `rustc` or `cargo`, which one runs. Read `rustup show` line by line, pick a toolchain for one command, for one folder and for a project, and learn the order rustup checks them in. Then the parts of a toolchain: components, profiles and targets, with a hello world built for WebAssembly and as a static Linux program."
minutes: 35
objectives:
  - Read `rustup show` and name the parts of a toolchain name
  - Pick a toolchain for one command, a folder and a project, and predict which one wins
  - List, add and recognise components, and say what a profile installs
  - Build for another target, and read the error for a target that is not installed
sources:
  - title: The rustup book, Concepts
    url: https://rust-lang.github.io/rustup/concepts/index.html
  - title: The rustup book, Toolchains
    url: https://rust-lang.github.io/rustup/concepts/toolchains.html
  - title: The rustup book, Overrides
    url: https://rust-lang.github.io/rustup/overrides.html
  - title: The rustup book, Components
    url: https://rust-lang.github.io/rustup/concepts/components.html
  - title: The rustup book, Profiles
    url: https://rust-lang.github.io/rustup/concepts/profiles.html
  - title: The rustup book, Cross-compilation
    url: https://rust-lang.github.io/rustup/cross-compilation.html
  - title: "The Rust Programming Language, Appendix G: How Rust is Made and Nightly Rust"
    url: https://doc.rust-lang.org/book/appendix-07-nightly-rust.html
resources:
  - title: Install Rust
    url: https://www.rust-lang.org/tools/install
    kind: guide
    note: How to install rustup on your own machine, on Linux, macOS and Windows.
  - title: The rustup book, Environment variables
    url: https://rust-lang.github.io/rustup/environment-variables.html
    kind: reference
    note: RUSTUP_TOOLCHAIN, RUSTUP_HOME, RUSTUP_AUTO_INSTALL and the others rustup reads.
  - title: wasm32-wasip2
    url: https://doc.rust-lang.org/rustc/platform-support/wasm32-wasip2.html
    kind: reference
    note: The WebAssembly target this lesson builds for, and what it needs to run.
  - title: Wasmtime
    url: https://docs.wasmtime.dev/
    kind: tool
    note: The WebAssembly runtime the sandbox uses to run `.wasm` programs.
  - title: Rust release notes
    url: https://doc.rust-lang.org/releases.html
    kind: reference
    note: What changed in every stable release, six weeks apart.
---

## Toolchains and channels

"Rust development operates on a train schedule. That is, all development is done in the main branch of the Rust repository" (from the Book, *Appendix G*), and "Rust releases every six weeks, like clockwork." Code moves through three **channels**:

- **nightly**: "Each night, a new nightly version of Rust is produced" from the main branch. It has every new feature, including unstable ones that may still change.
- **beta** is the next stable release, being tested for six weeks.
- **stable** is the release you build real programs with. The promise behind it: "you should never have to fear upgrading to a new version of stable Rust."

A **toolchain** is one installed copy of the compiler and its tools: rustc, Cargo, the standard library, and anything else you add. Its name is the channel or a version, then an optional date, then the host triple from lesson 1:

```
<channel or version>[-<date>]-<host>
nightly-2026-10-11-aarch64-unknown-linux-gnu
1.99.0-aarch64-unknown-linux-gnu
```

rustup is the program that installs toolchains, keeps several side by side, and picks one each time you run `rustc` or `cargo`.

```console runnable
$ rustup --version
rustup 1.29.1 (d95a37b6a 2026-08-13)
info: This is the version for the rustup toolchain manager, not the rustc compiler.
info: the currently active `rustc` version is `rustc 1.99.0 (b940084d7 2026-09-28)`
```

- **`rustup 1.29.1 (d95a37b6a 2026-08-13)`** is rustup's own version, which has nothing to do with Rust's.
- The two **`info:`** lines say so, and name the compiler rustup would run right now.

### What is installed

```console runnable
$ rustup show
Default host: aarch64-unknown-linux-gnu
rustup home:  /home/learner/.rustup

installed toolchains
--------------------
nightly-aarch64-unknown-linux-gnu
1.99.0-aarch64-unknown-linux-gnu (active, default)

active toolchain
----------------
name: 1.99.0-aarch64-unknown-linux-gnu
active because: it's the default toolchain
installed targets:
  aarch64-unknown-linux-gnu
  aarch64-unknown-linux-musl
  wasm32-wasip2
```

- **`Default host`** is the triple of this machine. rustup installs toolchains built to run here.
- **`rustup home`** is where rustup keeps toolchains and its settings, `~/.rustup`. `rustup show home` prints just this.
- **`installed toolchains`** lists two. `1.99.0-…` is stable Rust 1.99.0, the version every lesson's output comes from. `nightly-…` is one nightly, from 11 October 2026, installed under the plain name `nightly` for two tools that only run on nightly: Miri, which finds undefined behavior in unsafe code ([[unsafe-rust]]), and `cargo expand` ([[declarative-macros]]).
- **`(active, default)`**: 1.99.0 is the **default** toolchain, the one used when nothing says otherwise, and it is **active**, the one that would run here, now.
- **`active toolchain`** repeats the active one's name and says why it is active. This line changes in the sections below.
- **`installed targets`** are the platforms this toolchain can build for (see Targets, below).

```console runnable
$ rustup toolchain list
nightly-aarch64-unknown-linux-gnu
1.99.0-aarch64-unknown-linux-gnu (active, default)
$ rustup default
1.99.0-aarch64-unknown-linux-gnu (default)
$ rustc +nightly --version
rustc 1.101.0-nightly (6f5da406b 2026-10-10)
```

`rustup toolchain list` prints the same list, and `rustup default` the default alone; `rustup default <name>` would change it. The nightly is version **1.101.0**: stable is 1.99.0, beta is 1.100.0, and nightly is the release after that, two trains ahead. Its date, 2026-10-10, is the day of the commit it was built from; the nightly published on the 11th was built from the 10th's code.

```warning Leave the sandbox's toolchains as they are
`rustup update` and `rustup toolchain install stable` download a newer Rust, hundreds of MB. Every lesson's output comes from 1.99.0 and this nightly, a newer nightly may break Miri, and a sandbox reset does not undo either: only recreating the sandbox does. At home, `rustup update` is how you upgrade.
```

## Choosing a toolchain

### For one command

```console runnable
$ rustc +nightly --version
rustc 1.101.0-nightly (6f5da406b 2026-10-10)
$ cargo +nightly --version
cargo 1.101.0-nightly (29c5daa1a 2026-10-07)
$ rustup run nightly rustc --version
rustc 1.101.0-nightly (6f5da406b 2026-10-10)
$ RUSTUP_TOOLCHAIN=nightly rustc --version
rustc 1.101.0-nightly (6f5da406b 2026-10-10)
$ rustup which rustc --toolchain nightly
/home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/bin/rustc
```

- **`+nightly`** must come first, right after the command's name. The proxy, rustup, reads and removes it before running the real `rustc`, which never sees it.
- **`rustup run nightly <command>`** runs any command with that toolchain chosen for every `rustc` or `cargo` it starts, for programs and scripts that run them themselves.
- **`RUSTUP_TOOLCHAIN=nightly`** does the same through an environment variable, here for one command; exported in a shell, for every command after it.
- **`rustup which … --toolchain nightly`** prints which file would run, without running it.

### For a folder: directory overrides

```sh runnable
mkdir -p /home/learner/lab/pinned && cd /home/learner/lab/pinned
rustup override set nightly
rustc --version
```

```console runnable
$ rustup override set nightly
info: override toolchain for /home/learner/lab/pinned set to nightly-aarch64-unknown-linux-gnu
$ rustc --version
rustc 1.101.0-nightly (6f5da406b 2026-10-10)
$ rustup show active-toolchain
nightly-aarch64-unknown-linux-gnu (directory override for '/home/learner/lab/pinned')
$ rustup override list
/home/learner/lab/pinned                	nightly-aarch64-unknown-linux-gnu
$ cd /home/learner/lab
$ rustc --version
rustc 1.99.0 (b940084d7 2026-09-28)
```

- **`rustup override set nightly`** pins the folder you are in to a toolchain: a **directory override**. The `info:` line names the folder and expands `nightly` to the full toolchain name.
- **`rustup show active-toolchain`** prints just the active toolchain and why. Compare it with the default case, run in `~/lab`: `1.99.0-aarch64-unknown-linux-gnu (default)`.
- **`rustup override list`** lists every override: the folder, padding, then the toolchain.
- **`cd ~/lab`** leaves the folder, and `rustc` is 1.99.0 again.

An override also covers every folder inside the one it was set on:

```console runnable
$ pwd
/home/learner/lab/pinned/deeper/still
$ rustup show active-toolchain
nightly-aarch64-unknown-linux-gnu (directory override for '/home/learner/lab/pinned')
```

rustup keeps overrides in its own settings file, not in the folder:

```console runnable
$ cat /home/learner/.rustup/settings.toml
version = "12"
default_toolchain = "1.99.0-aarch64-unknown-linux-gnu"
profile = "minimal"
auto_self_update = "disable"

[overrides]
"/home/learner/lab/pinned" = "nightly-aarch64-unknown-linux-gnu"
```

- **`default_toolchain`** is what `rustup default` sets.
- **`profile`** is the profile new toolchains are installed with (see Components, below).
- **`auto_self_update = "disable"`**: the sandbox keeps rustup at the version it was built with.
- **`[overrides]`** maps each pinned folder to its toolchain.

So an override never leaves this machine: a teammate who clones the project gets their default toolchain. Removing one:

```console runnable
$ rustup override unset --path /home/learner/lab/pinned
info: override toolchain for '/home/learner/lab/pinned' removed
$ rustup override list
no overrides
```

`rustup override unset` alone removes the override of the folder you are in; `--path` names another. Deleting the folder does not remove its override: `rustup override list` then marks it `(not a directory)` and suggests the cleanup command:

```console runnable
$ rustup override list
/home/learner/lab/zz (not a directory)  	nightly-aarch64-unknown-linux-gnu

info: you may remove overrides for non-existent directories with
`rustup override unset --nonexistent`
$ rustup override unset --nonexistent
info: override toolchain for '/home/learner/lab/zz' removed
```

The sandbox's reset runs that last command after it empties `~/lab`.

### For a project: rust-toolchain.toml

A project that needs a particular toolchain says so in a file it carries with it, `rust-toolchain.toml`, at its root:

```sh runnable
mkdir -p /home/learner/lab/tc && cd /home/learner/lab/tc
cat > rust-toolchain.toml <<'EOF'
[toolchain]
channel = "nightly"
components = ["miri"]
EOF
rustup show active-toolchain
```

```console runnable
$ rustup show active-toolchain
nightly-aarch64-unknown-linux-gnu (overridden by '/home/learner/lab/tc/rust-toolchain.toml')
$ rustc --version
rustc 1.101.0-nightly (6f5da406b 2026-10-10)
$ rustc +1.99.0 --version
rustc 1.99.0 (b940084d7 2026-09-28)
```

- **`[toolchain]`** is the file's one table.
- **`channel = "nightly"`** names the toolchain: a channel (`stable`, `beta`, `nightly`), a version (`1.99.0`) or a dated nightly (`nightly-2026-10-11`). Use a version when everyone on the project must build with exactly the same compiler.
- **`components = ["miri"]`** lists components the project needs on top of the profile; rustup adds missing ones the first time the file is used. `targets = […]` does the same for targets, and `profile = "minimal"` picks the profile.
- **`(overridden by '…/rust-toolchain.toml')`**: rustup found the file and used it.
- **`rustc +1.99.0`** still wins over the file: `+` comes first, always.

`rustup show` says the same in its own words, and lists the active toolchain's targets, only the host one for the nightly:

```console runnable
$ rustup show
Default host: aarch64-unknown-linux-gnu
rustup home:  /home/learner/.rustup

installed toolchains
--------------------
nightly-aarch64-unknown-linux-gnu (active)
1.99.0-aarch64-unknown-linux-gnu (default)

active toolchain
----------------
name: nightly-aarch64-unknown-linux-gnu
active because: overridden by '/home/learner/lab/tc/rust-toolchain.toml'
installed targets:
  aarch64-unknown-linux-gnu
```

#### A toolchain that is not installed

If the file names a toolchain this machine does not have, rustup installs it the first time a proxy runs. Here the file says `channel = "1.80.0"`, and `RUSTUP_AUTO_INSTALL=0` turns that off:

```console runnable
$ RUSTUP_AUTO_INSTALL=0 rustc --version
error: toolchain '1.80.0-aarch64-unknown-linux-gnu' is not installed
help: run `rustup toolchain install` to install it
$ rustup show active-toolchain
info: syncing channel updates for 1.80.0-aarch64-unknown-linux-gnu
info: latest update on 2024-07-25 for version 1.80.0 (051478957 2024-07-21)
info: downloading 3 components
warn: the missing active toolchain `1.80.0-aarch64-unknown-linux-gnu` has been auto-installed
warn: auto-installation is deprecated for most `rustup` commands
warn: scripts relying on this behavior in `rustup` may stop working in the future
warn: to install the active toolchain, use `rustup install` instead
warn: see <https://github.com/rust-lang/rustup/issues/4836> for more info
1.80.0-aarch64-unknown-linux-gnu (overridden by '/home/learner/lab/tc/rust-toolchain.toml')
```

- **`error: toolchain '…' is not installed`** with the `help:` line is what you get with auto-install off.
- Without the variable, even `rustup show active-toolchain` downloaded the whole toolchain: **`downloading 3 components`**, the minimal profile's rustc, rust-std and cargo. The **`warn:`** lines say rustup's own commands will stop doing this in a future version; `rustc` and `cargo` still will.

So a `channel` with a typo, or `stable` in this sandbox, which has no toolchain by that name, starts a download of hundreds of MB. This lesson's tasks run their checks with `RUSTUP_AUTO_INSTALL=0` for that reason.

### Which one wins

rustup looks for a toolchain in this order and takes the first it finds (from the rustup book, *Overrides*):

1. **`+toolchain`** on the command line, such as `cargo +nightly`
2. **`RUSTUP_TOOLCHAIN`**, the environment variable
3. **a directory override**, set with `rustup override`
4. **`rust-toolchain.toml`**
5. **the default toolchain**

With both a directory override (nightly) and a `rust-toolchain.toml` (1.99.0) in the same folder:

```console runnable
$ rustup show active-toolchain
nightly-aarch64-unknown-linux-gnu (directory override for '/home/learner/lab/pinned')
$ RUSTUP_TOOLCHAIN=1.99.0 rustup show active-toolchain
1.99.0-aarch64-unknown-linux-gnu (overridden by environment variable RUSTUP_TOOLCHAIN)
$ rustup override unset
info: override toolchain for '/home/learner/lab/pinned' removed
$ rustup show active-toolchain
1.99.0-aarch64-unknown-linux-gnu (overridden by '/home/learner/lab/pinned/rust-toolchain.toml')
```

The override beats the file, the variable beats the override, and with the override gone the file decides. There is one exception: rustup looks for overrides and files from the current folder upward, and the nearer one wins. With the override on `~/lab/pinned` and a file in `~/lab/pinned/inner`:

```console runnable
$ pwd
/home/learner/lab/pinned/inner
$ rustup show active-toolchain
1.99.0-aarch64-unknown-linux-gnu (overridden by '/home/learner/lab/pinned/inner/rust-toolchain.toml')
```

```quiz
id: which-wins
question: "`~/lab/app` has a directory override for nightly and a `rust-toolchain.toml` that says `channel = \"1.99.0\"`. In that folder you run `RUSTUP_TOOLCHAIN=nightly rustc +1.99.0 --version`. Which compiler runs?"
options:
  - text: "1.99.0, because `+1.99.0` on the command line comes first"
    correct: true
  - text: "nightly, because the environment variable comes before the file"
    why: The variable does beat the file, but `+toolchain` beats the variable.
  - text: "nightly, because a directory override beats rust-toolchain.toml"
    why: True of those two, but both lose to `+toolchain`.
  - text: "1.99.0, because rust-toolchain.toml always wins inside a project"
    why: The file is fourth of five; only the default toolchain comes after it.
explain: "The order is `+toolchain`, `RUSTUP_TOOLCHAIN`, a directory override, `rust-toolchain.toml`, then the default."
```

```command
id: nightly-version
question: Without changing any setting, print the version of the nightly toolchain's rustc.
accept: [rustc +nightly --version, rustc +nightly -V, rustup run nightly rustc --version, rustup run nightly rustc -V]
pattern: '^(rustc \+nightly (--version|-V)|rustup run nightly rustc (--version|-V)|RUSTUP_TOOLCHAIN=nightly rustc (--version|-V))$'
placeholder: rustc …
```

## Components and profiles

A toolchain is made of **components**, each installed and updated on its own:

```console runnable
$ rustup component list --installed
cargo-aarch64-unknown-linux-gnu
clippy-aarch64-unknown-linux-gnu
llvm-tools-aarch64-unknown-linux-gnu
rust-analyzer-aarch64-unknown-linux-gnu
rust-src
rust-std-aarch64-unknown-linux-gnu
rust-std-aarch64-unknown-linux-musl
rust-std-wasm32-wasip2
rustc-aarch64-unknown-linux-gnu
rustfmt-aarch64-unknown-linux-gnu
```

Each name ends with the platform it is for; `rust-src` is source code, the same everywhere, so it has none.

- **`rustc`** is the compiler, and **`cargo`** the build tool.
- **`rust-std`** is the standard library, compiled, once per target: here for this machine, for musl and for WebAssembly.
- **`clippy`**, **`rustfmt`** and **`rust-analyzer`** are the linter, the formatter and the language server your editor talks to.
- **`rust-src`** is the standard library's source code. rust-analyzer reads it to know std's types, and Miri builds its own std from it.
- **`llvm-tools`** are LLVM's tools, such as `llvm-objdump`, for looking inside compiled programs ([[performance]]).

```console runnable
$ rustup component list | head -20
cargo-aarch64-unknown-linux-gnu (installed)
clippy-aarch64-unknown-linux-gnu (installed)
llvm-bitcode-linker-aarch64-unknown-linux-gnu
llvm-tools-aarch64-unknown-linux-gnu (installed)
rust-analysis-aarch64-unknown-linux-gnu
rust-analyzer-aarch64-unknown-linux-gnu (installed)
rust-docs-aarch64-unknown-linux-gnu
rust-src (installed)
rust-std-aarch64-apple-darwin
rust-std-aarch64-apple-ios
rust-std-aarch64-apple-ios-macabi
rust-std-aarch64-apple-ios-sim
rust-std-aarch64-apple-tvos
rust-std-aarch64-apple-tvos-sim
rust-std-aarch64-apple-visionos
rust-std-aarch64-apple-visionos-sim
rust-std-aarch64-apple-watchos
rust-std-aarch64-apple-watchos-sim
rust-std-aarch64-linux-android
rust-std-aarch64-pc-windows-gnullvm
$ rustup component list | wc -l
163
```

Without `--installed`, the list has every component this toolchain offers, 163 of them, with `(installed)` after the ones you have. Most are `rust-std` for some target. `rust-docs`, the offline copy of every Rust book and std's documentation, is not installed; lesson 7 adds it with `rustup component add rust-docs`. The nightly has only what its two tools need:

```console runnable
$ rustup component list --toolchain nightly --installed
cargo-aarch64-unknown-linux-gnu
miri-aarch64-unknown-linux-gnu
rust-src
rust-std-aarch64-unknown-linux-gnu
rustc-aarch64-unknown-linux-gnu
```

`--toolchain` asks about a toolchain other than the active one; most rustup commands take it.

A **profile** is the set of components a new toolchain starts with:

- **`minimal`**: rustc, rust-std and cargo.
- **`default`**: those, plus rust-docs, rustfmt and clippy. The installer at rust-lang.org uses this one.
- **`complete`**: every component there has ever been. The rustup book says it "should never be used": installing with it almost always fails.

```console runnable
$ rustup show profile
minimal
```

The sandbox installed its toolchains with `minimal` and added the components it needs by name, leaving out rust-docs's 914 MiB.

```quiz
id: component-for-what
question: rust-analyzer shows you std's types and documentation as you type. Which component does it read them from?
options:
  - text: rust-src
    correct: true
  - text: rust-docs
    why: rust-docs is the HTML documentation for a browser, and the sandbox does not have it.
  - text: rust-std
    why: rust-std is the compiled library; the editor needs the source.
explain: rust-src is the standard library's source code; rust-analyzer analyzes it like your own code.
```

## Targets

A **target** is a platform to build for, named by a triple. rustc can build for many targets from one machine, **cross-compiling**, as long as the standard library is installed for that target:

```console runnable
$ rustup target list --installed
aarch64-unknown-linux-gnu
aarch64-unknown-linux-musl
wasm32-wasip2
$ rustup target list | wc -l
118
```

Of the 118 targets rustup can install, three are here:

- **`aarch64-unknown-linux-gnu`**, this machine, with the GNU C library.
- **`aarch64-unknown-linux-musl`**, the same machine with musl, a small C library that can be linked into the program.
- **`wasm32-wasip2`**, WebAssembly with WASI 0.2, a standard way for WebAssembly programs to reach files, clocks and the terminal.

On an Intel or AMD machine the first two start with `x86_64` instead. `rustup target add <triple>` installs a target's `rust-std`.

### WebAssembly

```sh runnable
mkdir -p /home/learner/lab/wasm-hello && cd /home/learner/lab/wasm-hello
printf 'fn main() {\n    println!("Hello, world!");\n}\n' > main.rs
rustc --target wasm32-wasip2 main.rs
ls -l
```

`printf` writes the same three lines as lesson 1's heredoc, `\n` being a line break.

```console runnable
$ rustc --target wasm32-wasip2 main.rs
$ ls -l
total 2892
-rw-r--r-- 1 learner learner      45 Oct 12 15:41 main.rs
-rw-r--r-- 1 learner learner 2956444 Oct 12 15:41 main.wasm
$ file main.wasm
main.wasm: WebAssembly (wasm) binary module version 0x1000d
$ wasmtime main.wasm
Hello, world!
```

- **`--target wasm32-wasip2`** builds for WebAssembly instead of this machine, and rustc names the output `main.wasm`.
- **No `x` in the permissions**: the file is not a Linux program. The kernel cannot run it.
- **`WebAssembly (wasm) binary module version 0x1000d`**: the version number marks a WebAssembly **component**, the format WASI 0.2 programs come in, rather than a plain module.
- **`wasmtime main.wasm`** runs it in Wasmtime, a WebAssembly runtime. The same file runs on any machine with a WASI 0.2 runtime, whatever its processor. [[wasm-and-no-std]] builds for the browser too.

### A static Linux program

```console runnable
$ rustc --target aarch64-unknown-linux-musl main.rs -o main-musl
$ file main-musl
main-musl: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, BuildID[sha1]=66780f1953f7a360e8b7569d8a9f72fffbd9dd71, with debug_info, not stripped
$ ./main-musl
Hello, world!
```

Compare this `file` line with lesson 1's: **`statically linked`** where that one said `dynamically linked, interpreter /lib/ld-linux-aarch64.so.1`. musl is linked into the program, so it needs no libraries at all and runs on any Linux for this processor, which is why people ship command-line tools built this way.

### A target that is not installed

```console runnable
$ rustc --target x86_64-unknown-linux-gnu main.rs
error[E0463]: can't find crate for `std`
  |
  = note: the `x86_64-unknown-linux-gnu` target may not be installed
  = help: consider downloading the target with `rustup target add x86_64-unknown-linux-gnu`

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0463`.
```

rustc knows how to make Intel and AMD machine code, but `std` for that target is not installed, so it cannot find the crate `std` that every program uses (E0463). The `note:` and `help:` lines name the fix. Building a program that runs on another operating system can also need that system's linker; the rustup book's *Cross-compilation* page has the details.

```quiz
id: why-musl
question: Why does the musl build run on Linux machines that the gnu build might not?
options:
  - text: The C library is linked into the program, so it needs no shared libraries from the machine
    correct: true
  - text: musl programs are WebAssembly, which runs anywhere
    why: The musl build is an ELF program for one processor; only the wasm32 build is WebAssembly.
  - text: musl builds leave out the standard library
    why: std is in both; only the C library under it differs.
explain: "`file` says `statically linked`: everything the program needs is in the file."
```

```quiz
id: the-six-week-train
question: "What is on each of Rust's three channels?"
options:
  - text: "nightly, built from the main branch each night with every unstable feature; beta, the next stable release being tested for six weeks; and stable, released every six weeks"
    correct: true
  - text: "nightly for development, beta for release candidates chosen by hand, and stable once a year"
    why: "The schedule is the point: six weeks, like clockwork, with no hand-picking."
  - text: "Three levels of optimization for the same compiler"
    why: "A channel is which code the compiler was built from, not how it was built."
  - text: "nightly and beta for Rust's own developers, and stable for everyone else"
    why: "Nightly is where unstable features are tried by anybody who needs them, which is why a crate can ask for it."
explain: "The promise behind the arrangement is the one in the Book: you should never have to fear upgrading to a new version of stable Rust."
```

```quiz
id: a-toolchain-name
question: "`nightly-2026-10-11-aarch64-unknown-linux-gnu` — what are the three parts?"
options:
  - text: "The channel or version, an optional date, and the host triple: one installed copy of the compiler and its tools"
    correct: true
  - text: "The channel, the release date of the host system and the architecture"
    why: "The date is the nightly's own, and the last part is the whole host triple rather than only the architecture."
  - text: "The channel, a build number and the target it cross-compiles to"
    why: "Targets are added to a toolchain with `rustup target`; the triple in the name is the host it runs on."
  - text: "The version, the install date and the profile"
    why: "A profile chooses which components are installed and does not appear in the name."
explain: "`rustup --version` also prints two `info:` lines, because rustup's own version has nothing to do with Rust's and the question is almost always about the compiler."
```

```quiz
id: rustup-check-lists-the-nightly
question: "`rustup check` on a machine with 1.99.0 and a nightly installed lists only the nightly. Why?"
options:
  - text: "`1.99.0` names one exact release, which never changes, while `nightly` names a channel that moves — so only the second can have something newer"
    correct: true
  - text: "Because `check` only looks at the active toolchain"
    why: "It asks about the installed ones; the stable release simply has no update to report under that name."
  - text: "Because a version-named toolchain has to be updated with `rustup update` instead"
    why: "There is nothing to update: the release it names is fixed."
  - text: "Because the nightly was installed more recently"
    why: "Install order has nothing to do with it."
explain: "`check` asks the release servers what is new and installs nothing, which makes it the safe command to run before deciding to update."
```

## rustup's commands

```console runnable
$ rustup --help | head -25
rustup 1.29.1 (d95a37b6a 2026-08-13)

The Rust toolchain installer

Usage: rustup[EXE] [OPTIONS] [+toolchain] [COMMAND]

Commands:
  install      Install or update the given toolchains, or by default the active toolchain
  uninstall    Uninstall the given toolchains
  toolchain    Install, uninstall, or list toolchains
  default      Set the default toolchain
  show         Show the active and installed toolchains or profiles
  update       Update Rust toolchains and rustup
  check        Check for updates to Rust toolchains and rustup
  target       Modify a toolchain's supported targets
  component    Modify a toolchain's installed components
  override     Modify toolchain overrides for directories
  run          Run a command with an environment configured for a given toolchain
  which        Display which binary will be run for a given command
  doc          Open the documentation for the current toolchain
  man          View the man page for a given command
  self         Modify the rustup installation
  set          Alter rustup settings
  completions  Generate tab-completion scripts for your shell
  help         Print this message or the help of the given subcommand(s)
```

You have used `show`, `default`, `override`, `run`, `which`, `component` and `target`. Of the rest: `install`, `uninstall` and `update` manage toolchains; `self update` updates rustup; `doc` opens the offline documentation (lesson 7); `completions` prints Tab-completion scripts for a shell (the sandbox's bash has them); `check` asks the release servers what is new without installing anything:

```console runnable
$ rustup check
nightly-aarch64-unknown-linux-gnu - up to date: 1.101.0-nightly (6f5da406b 2026-10-10)
```

It lists only the nightly. `1.99.0` names one exact release, which never changes; `nightly` names a channel that gets a new build every night, so this answer depends on the day you ask. Every command has its own help: `rustup override --help`, `rustup help target`.

```mistakes Common mistakes
- **Putting `+nightly` after the subcommand.** `cargo build +nightly` stops with error: unexpected argument '+nightly' found. The toolchain comes right after the program's name: `cargo +nightly build`.
- **Expecting an override to travel with the project.** It is in `~/.rustup/settings.toml` on your machine. Commit a `rust-toolchain.toml` instead.
- **Writing `channel = "stable"` in a sandbox without a toolchain named `stable`.** rustup downloads the latest stable the next time a proxy runs. Name a toolchain that is installed, or set `RUSTUP_AUTO_INSTALL=0` while you experiment.
- **Wondering why a folder ignores its `rust-toolchain.toml`.** A directory override on the same folder or one above it beats the file; `rustup show active-toolchain` names the reason.
- **Adding a target and expecting every cross-build to link.** `rustup target add` installs the standard library, not the other platform's linker or C libraries.
```

## Practice

```task
id: pin-a-folder
title: Pin a folder to nightly
goal: |
  Make `~/lab/pinned` use the `nightly` toolchain with a directory override, so `rustc --version` there prints the nightly's version while the rest of `~/lab` keeps 1.99.0.
hints:
  - "`rustup override set` takes a toolchain name and pins the folder you are in."
  - "`rustup show active-toolchain`, run inside the folder, says why a toolchain is active."
setup: mkdir -p /home/learner/lab/pinned
checks:
  - name: The folder has a directory override for nightly
    run: cd /home/learner/lab/pinned && RUSTUP_AUTO_INSTALL=0 rustup show active-toolchain 2>&1
    match: 'nightly-\S+ \(directory override for ''/home/learner/lab/pinned''\)'
  - name: rustc there is the nightly
    run: cd /home/learner/lab/pinned && RUSTUP_AUTO_INSTALL=0 rustc --version 2>&1
    match: 'rustc [0-9.]+-nightly .*'
  - name: ~/lab itself still uses 1.99.0
    run: cd /home/learner/lab && RUSTUP_AUTO_INSTALL=0 rustc --version 2>&1 | cut -d' ' -f2
    expect: 1.99.0
solution: |
  cd /home/learner/lab/pinned
  rustup override set nightly
  rustup show active-toolchain
  rustc --version
```

```task
id: toolchain-file
title: Pin a folder with rust-toolchain.toml
goal: |
  In `~/lab/tc`, write a `rust-toolchain.toml` that selects the `nightly` toolchain and asks for its `miri` component, so the choice travels with the folder.
hints:
  - "The file has one table, `[toolchain]`, with a `channel` key and a `components` list."
  - "Write the channel as `nightly`: the sandbox has no toolchain named `stable`, and naming one starts a download."
setup: mkdir -p /home/learner/lab/tc
checks:
  - name: The file asks for the miri component
    run: python3 -c 'import tomllib; t = tomllib.load(open("/home/learner/lab/tc/rust-toolchain.toml", "rb")); print("miri" in t["toolchain"].get("components", []))' 2>&1 | tail -n 1
    expect: "True"
  - name: rustup takes the nightly from the file in that folder
    run: cd /home/learner/lab/tc && RUSTUP_AUTO_INSTALL=0 rustup show active-toolchain 2>&1
    match: 'nightly-\S+ \(overridden by ''/home/learner/lab/tc/rust-toolchain\.toml''\)'
solution: |
  cd /home/learner/lab/tc
  printf '[toolchain]\nchannel = "nightly"\ncomponents = ["miri"]\n' > rust-toolchain.toml
  cat rust-toolchain.toml
  rustup show active-toolchain
```

```task
id: wasm-hello
title: Build for WebAssembly
goal: |
  In `~/lab/wasm-hello`, write `main.rs` that prints `Hello from WebAssembly!`, compile it for the `wasm32-wasip2` target, and run the `main.wasm` it makes with `wasmtime`.
hints:
  - "`rustc --target wasm32-wasip2 main.rs` writes `main.wasm`."
  - "`wasmtime main.wasm` runs it."
setup: mkdir -p /home/learner/lab/wasm-hello
checks:
  - name: main.wasm is WebAssembly
    run: file -b /home/learner/lab/wasm-hello/main.wasm 2>&1
    match: 'WebAssembly \(wasm\) binary module.*'
  - name: wasmtime runs it, and it prints Hello from WebAssembly!
    run: cd /home/learner/lab/wasm-hello && wasmtime main.wasm 2>&1
    expect: Hello from WebAssembly!
solution: |
  cd /home/learner/lab/wasm-hello
  printf 'fn main() {\n    println!("Hello from WebAssembly!");\n}\n' > main.rs
  rustc --target wasm32-wasip2 main.rs
  wasmtime main.wasm
```

```task
id: static-binary
title: A static program with musl
optional: true
goal: |
  In `~/lab/static`, build a hello world named `hello` for this machine's musl target, so that `file` calls it statically linked and it still prints `Hello, world!`.
hints:
  - "`rustup target list --installed` shows the musl target's name; `uname -m` prints this machine's part of it."
  - "`rustc --target <triple> main.rs -o hello` names the output."
setup: mkdir -p /home/learner/lab/static
checks:
  - name: hello is statically linked
    run: file -b /home/learner/lab/static/hello 2>&1
    match: '.*statically linked.*'
  - name: It prints Hello, world!
    run: /home/learner/lab/static/hello 2>&1
    expect: Hello, world!
solution: |
  cd /home/learner/lab/static
  printf 'fn main() {\n    println!("Hello, world!");\n}\n' > main.rs
  rustc --target "$(uname -m)-unknown-linux-musl" main.rs -o hello
  file hello
  ./hello
```
