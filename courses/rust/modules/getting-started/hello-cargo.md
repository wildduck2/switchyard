---
id: hello-cargo
title: Hello, Cargo!
summary: "Cargo is Rust's build system and package manager, and nearly every Rust project uses it. Create a package with `cargo new` and read each file it makes, build it and walk through `target/` folder by folder, then use `run`, `check`, `--release` and `clean`, see the exact rustc command Cargo runs, and turn lesson 1's lone `main.rs` into a package with `cargo init`."
minutes: 35
objectives:
  - Create a package with `cargo new`, and say what `Cargo.toml`, `src/main.rs`, `.gitignore` and `Cargo.lock` are for
  - Build, run and check a package, and say what each folder in `target/` holds
  - Tell the dev and release profiles apart by their output and their programs
  - Turn existing code into a package with `cargo init`
sources:
  - title: The Rust Programming Language, Hello, Cargo!
    url: https://doc.rust-lang.org/book/ch01-03-hello-cargo.html
  - title: The Cargo Book, Creating a New Package
    url: https://doc.rust-lang.org/cargo/guide/creating-a-new-project.html
  - title: The Cargo Book, Package Layout
    url: https://doc.rust-lang.org/cargo/guide/project-layout.html
  - title: The Cargo Book, Build Cache
    url: https://doc.rust-lang.org/cargo/reference/build-cache.html
  - title: The Cargo Book, Profiles
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
resources:
  - title: The Manifest Format
    url: https://doc.rust-lang.org/cargo/reference/manifest.html
    kind: reference
    note: Every key `Cargo.toml` can have, the page `cargo new`'s note points to.
  - title: cargo new
    url: https://doc.rust-lang.org/cargo/commands/cargo-new.html
    kind: reference
    note: All of `cargo new`'s options, including `--vcs`, `--lib` and `--name`.
  - title: TOML
    url: https://toml.io/en/v1.0.0
    kind: spec
    note: The format of `Cargo.toml`, `Cargo.lock` and `rust-toolchain.toml`.
  - title: Why Cargo Exists
    url: https://doc.rust-lang.org/cargo/guide/why-cargo-exists.html
    kind: guide
    note: What Cargo does that calling rustc yourself does not.
---

## Why Cargo

Lesson 1 built a program by calling `rustc` on one file. That stops working as soon as a program has several files or uses a library from crates.io: something has to find the code, download the libraries, build each with the right options in the right order, and rebuild only what changed. "Cargo is Rust's build system and package manager" (from the Book, *Hello, Cargo!*), and it does all of that.

```console runnable
$ cargo --version
cargo 1.99.0 (5f94df478 2026-08-27)
```

Cargo is versioned with Rust: cargo 1.99.0 comes with rustc 1.99.0, and the proxy from lesson 2 picks both from the same toolchain.

## A new package

```sh runnable
cd /home/learner/lab
cargo new hello_cargo
cd hello_cargo
```

```console runnable
$ cargo new hello_cargo
    Creating binary (application) `hello_cargo` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

- **`Creating binary (application)`**: a **package** that builds a program you run. The other kind is a library, for other code to use (below).
- The package is named after the folder, **`hello_cargo`**, and Cargo makes the folder.
- **`note:`** points to the reference for `Cargo.toml`, which has many more keys than the few it starts with.

```console runnable
$ find . -path ./.git -prune -o -print | sort
.
./.gitignore
./Cargo.toml
./src
./src/main.rs
```

`find` lists everything in the folder; `-path ./.git -prune` skips the contents of `.git`, which is a Git repository: "It has also initialized a new Git repository along with a .gitignore file" (from the Book). So the package starts with:

- **`Cargo.toml`**, the **manifest**: the package's name, version and dependencies.
- **`src/main.rs`**, the code. "Cargo expects your source files to live inside the src directory. The top-level project directory is just for README files, license information, configuration files, and anything else not related to your code."
- **`.gitignore`** and **`.git`**, so the package is ready to commit.

### Cargo.toml

```console runnable
$ cat Cargo.toml
[package]
name = "hello_cargo"
version = "0.1.0"
edition = "2024"

[dependencies]
```

This is **TOML**, a format of `key = value` lines grouped into **tables**, each starting with a name in brackets.

- **`[package]`** describes the package.
- **`name`** is the package's name. The program is named after it: `target/debug/hello_cargo`.
- **`version`** follows semantic versioning, `major.minor.patch`; it matters when you publish a library ([[cargo-in-depth]]).
- **`edition`** is the **edition** of Rust the code is written in. Editions let Rust change a little syntax every few years without breaking old code: each package says which edition it uses, and every compiler still builds every edition. 2024 is the newest, and what `cargo new` picks. [[editions-and-stability]] is about them.
- **`[dependencies]`** lists the libraries the package uses. None yet; lesson 6 adds one.

### src/main.rs and .gitignore

```console runnable
$ cat src/main.rs
fn main() {
    println!("Hello, world!");
}
$ cat .gitignore
/target
$ git status --short --branch
## No commits yet on master
?? .gitignore
?? Cargo.toml
?? src/
```

- **`src/main.rs`** is lesson 1's hello world: Cargo writes it so the package builds right away.
- **`/target`** in `.gitignore` keeps Git away from `target/`, where Cargo puts everything it builds. It can always be built again, and it gets large.
- **`git status`** shows a repository on branch `master` with no commits, and the three new paths untracked (`??`).

Git files are not made "if you run `cargo new` within an existing Git repository", and `--vcs none` skips them anywhere:

```console runnable
$ cargo new --help | sed -n '1,21p'
Create a new cargo package at <path>

Usage: cargo new [OPTIONS] <PATH>

Arguments:
  <PATH>  

Options:
      --vcs <VCS>                Initialize a new repository for the given version control system,
                                 overriding a global configuration. [possible values: git, hg,
                                 pijul, fossil, none]
      --bin                      Use a binary (application) template [default]
      --lib                      Use a library template
      --edition <YEAR>           Edition to set for the crate generated [possible values: 2015,
                                 2018, 2021, 2024]
      --name <NAME>              Set the resulting package name, defaults to the directory name
      --registry <REGISTRY>      Registry to use
  -v, --verbose...               Use verbose output (-vv very verbose/build.rs output)
  -q, --quiet                    Do not print cargo log messages
      --color <WHEN>             Coloring [possible values: auto, always, never]
      --config <KEY=VALUE|PATH>  Override a configuration value
```

`<PATH>` can be a path, not just a name: `cargo new ~/lab/x` works from anywhere. `--bin` is the default, `--name` names the package something other than its folder, and `-q` silences the `Creating` line.

## Build and run

```console runnable
$ cargo build
   Compiling hello_cargo v0.1.0 (/home/learner/lab/hello_cargo)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.33s
$ ./target/debug/hello_cargo
Hello, world!
```

- **`Compiling hello_cargo v0.1.0 (/home/learner/lab/hello_cargo)`**: one line per package Cargo compiles, with its version and where its code is.
- **`Finished`** ends every successful build. **`dev` profile** is the settings Cargo builds with by default; a **profile** sets the optimization level, debug information and more. **`[unoptimized + debuginfo]`** sums it up: no optimizations, so it compiles fast, and debugging information included.
- The program lands in **`target/debug/`**, named after the package.

### What target/ holds

```console runnable
$ find target -maxdepth 2 | sort
target
target/.rustc_info.json
target/CACHEDIR.TAG
target/debug
target/debug/.cargo-artifact-lock
target/debug/.cargo-build-lock
target/debug/.cargo-lock
target/debug/.fingerprint
target/debug/build
target/debug/deps
target/debug/examples
target/debug/hello_cargo
target/debug/hello_cargo.d
target/debug/incremental
```

- **`.rustc_info.json`** caches what Cargo learned about the compiler, so it does not ask rustc again on every build.
- **`CACHEDIR.TAG`** marks `target/` as a cache, so backup tools that honour the tag skip it.
- **`debug/`** is the dev profile's output; the release profile writes to `release/` (below).
- **`.cargo-lock`** and the other two lock files stop two Cargo commands from building in the same folder at once: the second one waits for the first.
- **`.fingerprint/`** records what each thing was built from, so the next build can tell what changed.
- **`build/`** holds the output of **build scripts**, `build.rs` files some packages run before compiling ([[cargo-in-depth]]).
- **`deps/`** holds everything compiled, your code and every dependency, under names with a hash.
- **`examples/`** gets the programs in an `examples/` folder, if the package has one.
- **`hello_cargo`** is the program, and **`hello_cargo.d`** lists the source files it was built from.
- **`incremental/`** is the compiler's own cache for **incremental compilation**: after a small change, rustc reuses what it did last time.

```console runnable
$ ls target/debug/deps
hello_cargo-397a88a496bb12e0
hello_cargo-397a88a496bb12e0.d
$ ls -li target/debug/hello_cargo target/debug/deps/hello_cargo-397a88a496bb12e0
19466 -rwxr-xr-x 2 learner learner 4630392 Oct 12 15:41 target/debug/deps/hello_cargo-397a88a496bb12e0
19466 -rwxr-xr-x 2 learner learner 4630392 Oct 12 15:41 target/debug/hello_cargo
$ cat target/debug/hello_cargo.d
/home/learner/lab/hello_cargo/target/debug/hello_cargo: /home/learner/lab/hello_cargo/src/main.rs
```

- rustc writes the program into `deps/` as **`hello_cargo-397a88a496bb12e0`**. The hash comes from the package's name and version, the compiler, the profile and other settings, so two builds that differ in any of them never overwrite each other.
- **`ls -li`** shows the same inode number, 19466, for both names, and a link count of **2**: `target/debug/hello_cargo` is a **hard link**, a second name for the very same file, so the program sits where you expect without being copied.
- **`hello_cargo.d`** is in the format of a Makefile rule: the program, a colon, and the files it depends on. Here that is just `src/main.rs`.

### cargo run

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello_cargo`
Hello, world!
$ touch src/main.rs
$ cargo run
   Compiling hello_cargo v0.1.0 (/home/learner/lab/hello_cargo)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/hello_cargo`
Hello, world!
```

**`cargo run`** builds if anything changed, then runs the program. Nothing had changed the first time: no `Compiling` line, `Finished` in 0.00s, then **`Running`** with the program's path, then its output. `touch` updates the file's modification time without changing its contents, and that is enough for Cargo to compile again: it compares times, then rustc's incremental cache keeps the work small.

Arguments after `--` go to your program instead of Cargo:

```console runnable
$ cargo run -- extra args
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
     Running `target/debug/hello_cargo extra args`
Hello, world!
```

The program ignores them for now; [[project-minigrep]] reads them.

### cargo check

```console runnable
$ cargo check
    Checking hello_cargo v0.1.0 (/home/learner/lab/hello_cargo)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

"This command quickly checks your code to make sure it compiles but doesn't produce an executable" (from the Book). **`Checking`** instead of `Compiling`: rustc runs every check, type and borrow checking included, then stops before generating machine code, the slowest part. Use it while writing code. rust-analyzer, behind your editor, runs a stricter relative, Clippy, every time you save (lesson 4).

### Release builds

```console runnable
$ cargo build --release
   Compiling hello_cargo v0.1.0 (/home/learner/lab/hello_cargo)
    Finished `release` profile [optimized] target(s) in 0.04s
$ ls -l target/debug/hello_cargo target/release/hello_cargo
-rwxr-xr-x 2 learner learner 4630392 Oct 12 15:41 target/debug/hello_cargo
-rwxr-xr-x 2 learner learner  469032 Oct 12 15:41 target/release/hello_cargo
$ file -b target/release/hello_cargo
ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=3b5417c9b33f6f4cdf13da361758354d26937e75, for GNU/Linux 3.7.0, not stripped
```

- **`--release`** uses the **release** profile, **`[optimized]`**, and writes to `target/release/`.
- The release program is 469,032 bytes, a tenth of the debug one: `file` no longer says `with debug_info`. Cargo leaves out debugging information in release builds, the standard library's included, and keeps the symbol names (`not stripped`).
- The Book on why there are two: "one for development, when you want to rebuild quickly and often, and another for building the final program you'll give to a user that won't be rebuilt repeatedly and that will run as fast as possible." Measure speed with release builds only.

```console runnable
$ du -sh target
5.3M	target
$ cargo clean
     Removed 54 files, 10.0MiB total
$ ls
Cargo.lock
Cargo.toml
src
```

**`cargo clean`** deletes `target/`, here 54 files. Its 10.0 MiB adds up the size of every name it removed, so each hard-linked program counts twice; `du` counts each file once, hence 5.3M. The next build starts from scratch.

```quiz
id: check-vs-build
question: What does `cargo check` do that `cargo build` also does?
options:
  - text: Runs all of rustc's checks on the code, the borrow checker included
    correct: true
  - text: Writes the program to `target/debug`
    why: "`cargo check` stops before generating code, so there is no program."
  - text: Runs the program after building it
    why: Only `cargo run` runs the program.
explain: "`cargo check` reports the same errors as `cargo build`, faster, because it skips code generation."
```

## Cargo.lock

```console runnable
$ cat Cargo.lock
# This file is automatically @generated by Cargo.
# It is not intended for manual editing.
version = 4

[[package]]
name = "hello_cargo"
version = "0.1.0"
```

The first build wrote `Cargo.lock`. "This file keeps track of the exact versions of dependencies in your project" (from the Book), and "You won't ever need to change this file manually; Cargo manages its contents for you."

- **`version = 4`** is the version of the lock file's format, not of anything in it.
- **`[[package]]`** with double brackets is TOML's **array of tables**: one entry per package in the build. With no dependencies there is only `hello_cargo`.

Lesson 6 adds a dependency and the file grows. Commit `Cargo.lock` with a program's code, so every build of that commit uses the same versions.

## The command rustc runs

```console runnable
$ cargo build -v
   Compiling hello_cargo v0.1.0 (/home/learner/lab/hello_cargo)
     Running `/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/rustc --crate-name hello_cargo --edition=2024 src/main.rs --error-format=json --json=diagnostic-rendered-ansi,artifacts,future-incompat --crate-type bin --emit=dep-info,link -C embed-bitcode=no -C debuginfo=2 --check-cfg 'cfg(docsrs,test)' --check-cfg 'cfg(feature, values())' -C metadata=dcdfc23eefd004fa -C extra-filename=-397a88a496bb12e0 --out-dir /home/learner/lab/hello_cargo/target/debug/deps -C incremental=/home/learner/lab/hello_cargo/target/debug/incremental -L dependency=/home/learner/lab/hello_cargo/target/debug/deps`
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.31s
```

`-v` (verbose) prints the command Cargo runs. Everything in it comes from `Cargo.toml`, the profile and Cargo's layout:

- **The real `rustc`** of the toolchain, by its full path, so no proxy is involved.
- **`--crate-name hello_cargo`**, **`--edition=2024`** and **`src/main.rs`**: the manifest's name and edition, and the conventional place for a program's code.
- **`--error-format=json`** and **`--json=…`**: rustc reports to Cargo in JSON, and Cargo prints the messages for you.
- **`--crate-type bin`**: build a program, not a library.
- **`--emit=dep-info,link`**: write the `.d` file and the linked program.
- **`-C embed-bitcode=no`** leaves out LLVM bitcode that only link-time optimization needs, and **`-C debuginfo=2`** is the dev profile's full debugging information.
- **`--check-cfg`**: the `cfg` names this crate may test for, so rustc can warn about a misspelled one ([[tooling]]).
- **`-C metadata=…`** and **`-C extra-filename=-397a88a496bb12e0`**: the hash from `deps/`.
- **`--out-dir`**, **`-C incremental=`** and **`-L dependency=`**: where to write, where the incremental cache is, and where to find compiled dependencies.

Every command has a manual page: `cargo help build` opens it, starting like this:

```console runnable
$ cargo help build | head -5
CARGO-BUILD(1)

NAME
       cargo-build — Compile the current package

```

## Packages from existing code

`cargo new` refuses a folder that exists:

```console runnable
$ cargo new hello_cargo
    Creating binary (application) `hello_cargo` package
error: destination `/home/learner/lab/hello_cargo` already exists

Use `cargo init` to initialize the directory
```

The exit code is 101. **`cargo init`** makes a package in the folder you are in, around whatever is there. In `~/lab/old_dir`, holding lesson 1's `main.rs` and nothing else:

```console runnable
$ cargo init
    Creating binary (application) package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[package]
name = "old_dir"
version = "0.1.0"
edition = "2024"

[dependencies]

[[bin]]
name = "old_dir"
path = "main.rs"
$ cargo run
   Compiling old_dir v0.1.0 (/home/learner/lab/old_dir)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.21s
     Running `target/debug/old_dir`
Hello, world!
```

- The package is named after the folder, **`old_dir`**.
- **`[[bin]]`** is a **target** section, an array of tables again since a package can have several programs. `cargo init` found `main.rs` outside `src/`, so it wrote down where the program's code is, **`path = "main.rs"`**, instead of moving it.

The Book's way is different: "Move the project code into the src directory and create an appropriate Cargo.toml file. One easy way to get that Cargo.toml file is to run cargo init." In `~/lab/old_dir2`, with the file moved to `src/main.rs` first:

```console runnable
$ cargo init
    Creating binary (application) package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[package]
name = "old_dir2"
version = "0.1.0"
edition = "2024"

[dependencies]
$ find . -path ./.git -prune -o -print | sort
.
./.gitignore
./Cargo.toml
./src
./src/main.rs
```

With the code where Cargo looks, the manifest needs no `[[bin]]` at all: the package looks exactly like one from `cargo new`. That is Cargo's **convention over configuration**: follow the layout, and the manifest stays short.

### Libraries

```console runnable
$ cargo new --lib my_lib
    Creating library `my_lib` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat my_lib/src/lib.rs
pub fn add(left: u64, right: u64) -> u64 {
    left + right
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_works() {
        let result = add(2, 2);
        assert_eq!(result, 4);
    }
}
```

A **library** has `src/lib.rs` instead of `src/main.rs`: no `main`, nothing to run, just code for others to call, here a function `add` and a test of it. Its `Cargo.toml` is the same as a program's, `name = "my_lib"`. A package can have both files: [[modules-and-crates]] does that, and [[testing]] explains the test.

```quiz
id: init-bin
question: "`cargo init` wrote a `[[bin]]` section with `path = \"main.rs\"`. What does that tell you?"
options:
  - text: The program's code is in `main.rs` at the top of the package, not in `src/`
    correct: true
  - text: The package is a library
    why: A library would have a `[lib]` section or `src/lib.rs`; `[[bin]]` is a program.
  - text: Cargo moved `main.rs` into `src/`
    why: "`cargo init` never moves files; it recorded where the file is instead."
explain: With the code at `src/main.rs`, the default place, no `[[bin]]` section is needed.
```

```quiz
id: what-cargo-new-writes
question: "`cargo new hello_cargo` in an empty folder. What is in the package afterwards?"
options:
  - text: "`Cargo.toml`, `src/main.rs` with a hello world in it, a `.gitignore` holding `/target`, and a new Git repository — and no Git files at all if the folder is already inside one"
    correct: true
  - text: "`Cargo.toml` and an empty `src/`, for you to add a file to"
    why: "Cargo writes `src/main.rs` so the package builds immediately."
  - text: "`Cargo.toml`, `src/main.rs` and `Cargo.lock`"
    why: "The lock file is written by the first build, not by `cargo new`."
  - text: "The same files, and a Git repository whichever folder you are in"
    why: "Inside an existing repository Cargo makes none, and `--vcs none` skips them anywhere."
explain: "`/target` is ignored because everything in it can be built again and it gets large. The top of the package is for readmes and configuration; code lives under `src`."
```

```quiz
id: cargo-lock-version-4
question: "A fresh `Cargo.lock` starts with `version = 4`. What is that the version of?"
options:
  - text: "The lock file's own format — nothing in the project is at version 4"
    correct: true
  - text: "The package, which Cargo bumps on every build"
    why: "The package's version is in `Cargo.toml`, and the lock repeats it under `[[package]]`."
  - text: "The fourth resolution of the dependency graph"
    why: "The lock is rewritten, not numbered by generation."
  - text: "Cargo's own version"
    why: "Cargo prints that with `cargo --version`; the format number changes far more rarely."
explain: "The other thing worth knowing about this file: commit it with a program, so every build of that commit uses the same versions."
```

```quiz
id: cargo-build-verbose
question: "`cargo build -v` prints a long `rustc` command. Where did everything in it come from?"
options:
  - text: "The manifest, the profile and Cargo's layout: the crate name and edition from `Cargo.toml`, the debug information from the dev profile, the output and cache directories from `target/`"
    correct: true
  - text: "Cargo's own defaults, which is why the command is the same for every package"
    why: "The crate name, the edition and the hashes differ per package."
  - text: "A configuration file in `~/.cargo`, which `-v` reads"
    why: "A config file can add to it, but what is shown here is built from this package."
  - text: "The `rustc` wrapper, which assembles the arguments itself"
    why: "The command names the toolchain's real `rustc` by its full path, with no wrapper in the way."
explain: "It is worth reading once. Everything Cargo does for you is in that line: the edition, the crate type, the error format it parses back, and where compiled dependencies are found."
```

```quiz
id: editions-in-the-manifest
question: "`edition = \"2024\"` is in a new package's manifest. What does that line mean for building it?"
options:
  - text: "The package says which edition its code is written in, and every compiler still builds every edition — which is how Rust changes a little syntax every few years without breaking old code"
    correct: true
  - text: "The package needs a compiler released in 2024 or later"
    why: "An edition is not a minimum version; the `rust-version` key is the field for that."
  - text: "Dependencies have to be on the same edition"
    why: "Each package chooses its own, and crates on different editions build together."
  - text: "It selects which standard library is linked"
    why: "The standard library is the toolchain's; the edition changes the language the crate is parsed as."
explain: "That is why a crate written years ago still compiles with today's compiler, and why an example from an older edition may need one line changed rather than a different toolchain."
```

```command
id: run-with-args
question: Build and run the package in the current folder, passing it the two arguments `a` and `b`.
accept: [cargo run -- a b]
pattern: '^cargo run( -q| --quiet)? -- a b$'
placeholder: cargo …
```

```mistakes Common mistakes
- **Running Cargo outside the package.** `cargo build` in `~/lab` says error: could not find `Cargo.toml` in `/home/learner/lab` or any parent directory. Cargo looks in the current folder and every folder above it; `cd` into the package.
- **Running `./target/debug/hello_cargo` after editing without building.** The old program runs. `cargo run` builds first.
- **Measuring speed with a debug build.** The dev profile does not optimize at all. Use `--release` for anything you time.
- **Putting `+nightly` or Cargo's options after `--`.** Everything after `--` goes to your program; `cargo run --release -- a b` is the order.
- **Committing `target/`.** It is generated, large and machine-specific; `cargo new`'s `.gitignore` keeps it out.
- **Making a package inside another package's folder by mistake.** `cargo new` in `~/lab/hello_cargo` makes a package inside it; work in `~/lab`.
```

## Practice

```task
id: cargo-new
title: Create a package
goal: |
  In `~/lab`, create a program package named `hello_cargo` with Cargo, and build it.
hints:
  - "`cargo new` takes the folder's name and makes the folder."
  - "`cargo run` builds and runs it."
checks:
  - name: ~/lab/hello_cargo is a package named hello_cargo
    run: python3 -c 'import tomllib; print(tomllib.load(open("/home/learner/lab/hello_cargo/Cargo.toml", "rb"))["package"]["name"])' 2>&1 | tail -n 1
    expect: hello_cargo
  - name: It is a Git repository
    run: test -d /home/learner/lab/hello_cargo/.git && echo git
    expect: git
  - name: It builds and prints Hello, world!
    run: sy-run /home/learner/lab/hello_cargo
    expect: Hello, world!
solution: |
  cd /home/learner/lab
  cargo new hello_cargo
  cd hello_cargo
  cargo run
```

```task
id: hello-cargo-edit
title: Hello, Cargo!
goal: |
  Change `~/lab/hello_cargo` so that it prints `Hello, Cargo!`, and run it with Cargo.
hints:
  - "The text is in `src/main.rs`. `nano src/main.rs` is a simple editor: Ctrl-O saves, Ctrl-X quits. The next lesson's VS Code works too."
  - "`cargo run` rebuilds after the change."
setup: "[ -d /home/learner/lab/hello_cargo ] || cargo new -q /home/learner/lab/hello_cargo"
checks:
  - name: The package prints Hello, Cargo!
    run: sy-run /home/learner/lab/hello_cargo
    expect: Hello, Cargo!
solution: |
  cd /home/learner/lab/hello_cargo
  sed -i 's/Hello, world!/Hello, Cargo!/' src/main.rs
  cargo run
```

```task
id: release-build
title: An up-to-date release build
goal: |
  Build `~/lab/hello_cargo` with the release profile, so `target/release/hello_cargo` exists and prints the same as the code does now.
hints:
  - "`cargo build --release` writes to `target/release/`."
  - "A release build made before your last edit prints the old text: build again."
setup: "[ -d /home/learner/lab/hello_cargo ] || cargo new -q /home/learner/lab/hello_cargo"
checks:
  - name: The release program prints what the code says now
    run: |
      cd /home/learner/lab/hello_cargo 2>/dev/null || exit 0
      now=$(sy-run .) || { echo "the package does not build: $now"; exit 0; }
      rel=$(./target/release/hello_cargo 2>&1) || { echo "no release program in target/release"; exit 0; }
      [ "$rel" = "$now" ] && echo "up to date" || echo "the release program prints: $rel"
    expect: up to date
  - name: It was built without debug information
    run: file -b /home/learner/lab/hello_cargo/target/release/hello_cargo 2>&1 | grep -c with.debug_info
    expect: "0"
solution: |
  cd /home/learner/lab/hello_cargo
  cargo build --release
  ./target/release/hello_cargo
```

```task
id: init-the-books-way
title: A package from lesson 1's code
goal: |
  `~/lab/old_hello` holds a lone `main.rs`. Make the folder a Cargo package the Book's way: the code in `src/main.rs`, and a `Cargo.toml` without a `[[bin]]` section.
hints:
  - "Move the file into a new `src` folder first: `mkdir src && mv main.rs src/`."
  - "Then `cargo init`, in the folder."
setup: |
  mkdir -p /home/learner/lab/old_hello
  [ -e /home/learner/lab/old_hello/main.rs ] || [ -e /home/learner/lab/old_hello/src ] || printf 'fn main() {\n    println!("Hello, world!");\n}\n' > /home/learner/lab/old_hello/main.rs
checks:
  - name: The code is in src/main.rs, and nowhere else
    run: test -f /home/learner/lab/old_hello/src/main.rs && ! test -e /home/learner/lab/old_hello/main.rs && echo moved
    expect: moved
  - name: Cargo.toml names the package old_hello and has no `[[bin]]` section
    run: python3 -c 'import tomllib; t = tomllib.load(open("/home/learner/lab/old_hello/Cargo.toml", "rb")); print(t["package"]["name"], "bin" in t)' 2>&1 | tail -n 1
    expect: old_hello False
  - name: It builds and prints Hello, world!
    run: sy-run /home/learner/lab/old_hello
    expect: Hello, world!
solution: |
  cd /home/learner/lab/old_hello
  mkdir -p src
  mv main.rs src/
  cargo init
  cargo run
```
