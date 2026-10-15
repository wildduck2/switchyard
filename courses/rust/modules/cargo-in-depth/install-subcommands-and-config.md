---
id: install-subcommands-and-config
title: "Installing, subcommands and configuration"
summary: "`cargo install` builds a program from a registry or a folder and puts it in `~/.cargo/bin`. A program there named `cargo-something` is a new Cargo command, `cargo something`. This lesson installs one from `sy`, then writes one: it sees the arguments Cargo passes, calls back into Cargo through `CARGO`, and finds the package with `cargo locate-project`. It reads `cargo metadata`, the JSON that tools use to learn a package's targets and dependencies. Last, it configures Cargo for one project with `.cargo/config.toml`: aliases, the target folder and environment variables. It also sets the same keys from the environment and the command line, and from a config file one folder up."
minutes: 45
objectives:
  - "Install a program with `cargo install` from a registry and from a path, and say when Cargo reinstalls, replaces or skips it"
  - "Write a `cargo-*` program that Cargo runs as a subcommand, and explain the arguments and the `CARGO` variable it gets"
  - "Read `cargo metadata`'s JSON: packages, targets, dependencies, package IDs and the resolve graph"
  - "Configure Cargo with `.cargo/config.toml`: `[alias]`, `[build]` and `[env]`"
  - "Explain how config files in parent folders, environment variables and `--config` combine, and which wins"
sources:
  - title: The Cargo Book, cargo install
    url: https://doc.rust-lang.org/cargo/commands/cargo-install.html
  - title: The Rust Programming Language, Installing Binaries with cargo install
    url: https://doc.rust-lang.org/book/ch14-04-installing-binaries.html
  - title: The Rust Programming Language, Extending Cargo with Custom Commands
    url: https://doc.rust-lang.org/book/ch14-05-extending-cargo.html
  - title: The Cargo Book, External Tools
    url: https://doc.rust-lang.org/cargo/reference/external-tools.html
  - title: The Cargo Book, cargo metadata
    url: https://doc.rust-lang.org/cargo/commands/cargo-metadata.html
  - title: The Cargo Book, Configuration
    url: https://doc.rust-lang.org/cargo/reference/config.html
resources:
  - title: The Cargo Book, Environment Variables
    url: https://doc.rust-lang.org/cargo/reference/environment-variables.html
    kind: reference
    note: "The variables Cargo reads, and the ones it sets for build scripts, crates and subcommands, `CARGO` among them."
  - title: The Cargo Book, Package ID Specifications
    url: https://doc.rust-lang.org/cargo/reference/pkgid-spec.html
    kind: reference
    note: "The syntax of the `id` fields in `cargo metadata`'s output, and of the `-p` arguments that name a package."
  - title: cargo_metadata on docs.rs
    url: https://docs.rs/cargo_metadata
    kind: reference
    note: "Types for `cargo metadata`'s JSON, for a subcommand written in Rust that reads it."
---

## Installing a program

`cargo install` builds a package's programs in the `release` profile and copies them into a folder of programs. `sy` has `sy-todo`, a package whose program lists the `TODO` comments in a folder:

```console runnable
$ cargo install sy-todo --registry sy
    Updating `sy` index
  Installing sy-todo v0.2.0 (registry `sy`)
    Updating `sy` index
   Compiling sy-todo v0.2.0 (registry `sy`)
    Finished `release` profile [optimized] target(s) in 0.20s
  Installing /home/learner/.cargo/bin/cargo-todo
   Installed package `sy-todo v0.2.0 (registry `sy`)` (executable `cargo-todo`)
$ ls ~/.cargo/bin
cargo
cargo-clippy
cargo-expand
cargo-fmt
cargo-miri
cargo-todo
cbindgen
clippy-driver
mini-redis-cli
mini-redis-server
rls
rust-analyzer
rust-gdb
rust-gdbgui
rust-lldb
rustc
rustdoc
rustfmt
rustup
$ cargo install --list
cargo-expand v1.0.127:
    cargo-expand
cbindgen v0.29.4:
    cbindgen
mini-redis v0.4.1:
    mini-redis-cli
    mini-redis-server
sy-todo v0.2.0 (registry `sparse+http://127.0.0.1:3500/index/`):
    cargo-todo
$ cargo install sy-todo --registry sy
    Updating `sy` index
     Ignored package `sy-todo v0.2.0 (registry `sy`)` is already installed, use --force to override
$ cargo install sy-todo@0.1.0 --registry sy
    Updating `sy` index
  Installing sy-todo v0.1.0 (registry `sy`)
    Updating `sy` index
   Compiling sy-todo v0.1.0 (registry `sy`)
    Finished `release` profile [optimized] target(s) in 0.17s
   Replacing /home/learner/.cargo/bin/cargo-todo
    Replaced package `sy-todo v0.2.0 (registry `sy`)` with `sy-todo v0.1.0 (registry `sy`)` (executable `cargo-todo`)
$ cargo install --list
cargo-expand v1.0.127:
    cargo-expand
cbindgen v0.29.4:
    cbindgen
mini-redis v0.4.1:
    mini-redis-cli
    mini-redis-server
sy-todo v0.1.0 (registry `sparse+http://127.0.0.1:3500/index/`):
    cargo-todo
$ cargo install sy-todo --registry sy
    Updating `sy` index
  Installing sy-todo v0.2.0 (registry `sy`)
    Updating `sy` index
   Compiling sy-todo v0.2.0 (registry `sy`)
    Finished `release` profile [optimized] target(s) in 0.16s
   Replacing /home/learner/.cargo/bin/cargo-todo
    Replaced package `sy-todo v0.1.0 (registry `sy`)` with `sy-todo v0.2.0 (registry `sy`)` (executable `cargo-todo`)
```

- `cargo install sy-todo --registry sy` downloaded the newest version, `0.2.0`, and built it, `Compiling sy-todo v0.2.0`, with `Finished `release` profile`. Only a package with a binary target, a `[[bin]]` table or `src/main.rs`, or an example, can be installed: a library has nothing to install.
- `Installing /home/learner/.cargo/bin/cargo-todo`: the package is `sy-todo`, and its one binary target is named `cargo-todo`. The program keeps the target's name, and the next section is why it has that name.
- A package from a registry is "built in a temporary target directory", which `cargo install` deletes when it's done. Only the program stays.
- `~/.cargo/bin` is the "installation root's bin folder". The root is, "in order of precedence": the `--root` option, the `CARGO_INSTALL_ROOT` environment variable, the `install.root` config value, the `CARGO_HOME` environment variable, then `$HOME/.cargo`. Nothing in the sandbox sets the first four, so it's `~/.cargo`.
- `ls ~/.cargo/bin` shows what else is there. `cargo`, `rustc`, `rustup`, `rustfmt` and the others are rustup's: each is a small program that runs the same tool from the selected toolchain. `cargo-expand`, `cbindgen` and the two `mini-redis` programs were installed with `cargo install` by the sandbox, for other lessons.
- The terminal finds them because `~/.cargo/bin` is on `PATH`. "Ensure that this directory is in your $PATH to be able to run programs you’ve installed with cargo install." rustup's installer adds it, and so does the sandbox's shell setup.
- `cargo install --list` lists what `cargo install` put there, by package: each one's version and source, and the programs it installed. rustup's programs aren't on it. `sy-todo`'s source is `sy`'s index, `sparse+http://127.0.0.1:3500/index/`.
- The same `cargo install` again did nothing: `Ignored package `sy-todo v0.2.0 (registry `sy`)` is already installed, use --force to override`. "If the package is already installed, Cargo will reinstall it if the installed version does not appear to be up-to-date." It's up to date when the version and source, the set of binaries, the features, the profile and the target all match.
- `sy-todo@0.1.0` asked for another version, so Cargo built it and `Replacing /home/learner/.cargo/bin/cargo-todo`: `Replaced package `sy-todo v0.2.0 ...` with `sy-todo v0.1.0 ...``. One package has one installed version. The plain `cargo install` after it went back up to `0.2.0`, the newest.

Two flags change how a program is built:

- `--locked`: "By default, the Cargo.lock file that is included with the package will be ignored." Cargo resolves the package's dependencies again, and can pick versions newer than the ones it was published with. "The --locked flag can be used to force Cargo to use the packaged Cargo.lock file if it is available." A published package always carries its `Cargo.lock`, as the last lesson's `.crate` listing showed.
- `--path DIR` installs a package from a folder, your own program or one you cloned. "Installing with --path will always build and install, unless there are conflicting binaries from another package." It builds in the package's own `target`, not a temporary one.

`cargo install` doesn't read the current folder's `.cargo/config.toml`, the subject of the last sections: "This command operates on system or user level, not project level. This means that the local configuration discovery is ignored." With `--path`, it reads the config of the folder it installs from.

## A Cargo subcommand

"If a binary in your $PATH is named cargo-something, you can run it as if it were a Cargo subcommand by running cargo something." That's why `sy-todo`'s program is `cargo-todo`. A project to try it on:

```console runnable
$ cargo new easel
    Creating binary (application) `easel` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
// TODO: read the size from the command line
const SIZE: (u32, u32) = (60, 40);

fn main() {
    let (width, height) = SIZE;
    // TODO: draw a border
    println!("an easel for a {width}x{height} canvas");
}
$ cargo todo
src/main.rs:1: // TODO: read the size from the command line
src/main.rs:6: // TODO: draw a border
2 TODO lines
$ cargo todo src
src/main.rs:1: // TODO: read the size from the command line
src/main.rs:6: // TODO: draw a border
2 TODO lines
$ cargo --list | grep -E '^    (todo|install)'
    install              Install a Rust binary
    todo
```

- `cargo todo` isn't one of Cargo's commands, so Cargo ran `cargo-todo`: "The external tool must be present in one of the user’s $PATH directories." It searches `~/.cargo/bin` first: "Cargo defaults to prioritizing external tools in $CARGO_HOME/bin over $PATH."
- `cargo fmt` and `cargo clippy` work the same way. `ls ~/.cargo/bin` showed `cargo-fmt` and `cargo-clippy`, rustup's programs for the two tools.
- `cargo-todo` lists each line with `TODO`, as `file:line: text`, then the count, `2 TODO lines`. With no argument, it searched the current folder.
- `cargo todo src` passed `src` on: "Any additional arguments on the command line will be forwarded unchanged."
- `cargo --list` lists Cargo's commands. `install` has a description. `todo` is listed too, with none: Cargo found it in `~/.cargo/bin` and has no description for it. "Custom commands like this are also listed when you run cargo --list."

A subcommand is an ordinary program, so writing one is writing a binary package named `cargo-NAME`. This one, `cargo loc`, counts the lines of Rust in the current package's `src` folder, and prints what Cargo passed it:

```console runnable
$ cargo new cargo-loc
    Creating binary (application) `cargo-loc` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::{env, fs, path::Path, process::Command};

// cargo loc: counts the lines of the .rs files in the current package's src folder
fn main() {
    let args: Vec<String> = env::args().collect();
    println!("arguments: {:?}", &args[1..]);
    // the cargo that ran this one, which finds the package's Cargo.toml
    let cargo = env::var("CARGO").unwrap_or_else(|_| "cargo".to_string());
    println!("CARGO: {cargo}");
    let found = Command::new(&cargo)
        .args(["locate-project", "--message-format", "plain"])
        .output()
        .unwrap();
    let manifest = String::from_utf8(found.stdout).unwrap();
    let src = Path::new(manifest.trim()).with_file_name("src");
    let mut lines = 0;
    count(&src, &mut lines);
    println!("{lines} lines of Rust in {}", src.display());
}

fn count(path: &Path, lines: &mut usize) {
    if path.is_dir() {
        for entry in fs::read_dir(path).unwrap().flatten() {
            count(&entry.path(), lines);
        }
    } else if path.extension().is_some_and(|e| e == "rs") {
        *lines += fs::read_to_string(path).unwrap().lines().count();
    }
}
$ cargo install --path .
  Installing cargo-loc v0.1.0 (/home/learner/lab/cargo-loc)
   Compiling cargo-loc v0.1.0 (/home/learner/lab/cargo-loc)
    Finished `release` profile [optimized] target(s) in 0.14s
  Installing /home/learner/.cargo/bin/cargo-loc
   Installed package `cargo-loc v0.1.0 (/home/learner/lab/cargo-loc)` (executable `cargo-loc`)
$ cargo loc
arguments: ["loc"]
CARGO: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/cargo
8 lines of Rust in /home/learner/lab/atelier/easel/src
$ cd src && cargo loc --all
arguments: ["loc", "--all"]
CARGO: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/cargo
8 lines of Rust in /home/learner/lab/atelier/easel/src
$ PATH=$HOME/.cargo/bin:$PATH; cargo-loc
arguments: []
CARGO: cargo
8 lines of Rust in /home/learner/lab/atelier/easel/src
$ cargo --list | grep -E '^    (loc|todo)'
    loc
    locate-project       Print a JSON representation of a Cargo.toml file's location
    todo
```

- `cargo install --path .` built `cargo-loc` and copied it to `~/.cargo/bin`. `cargo loc` works from any folder now, like `cargo todo`.
- `arguments: ["loc"]`: `args[0]`, which the program skips, is the program's own path. "The second argument will be the subcommand name itself", so a program can tell whether Cargo ran it. Arguments after `loc` follow: `cargo loc --all` gave `["loc", "--all"]`.
- `CARGO` is an environment variable Cargo sets for the subcommands it runs, "Path to the cargo binary performing the build". It's the toolchain's own `cargo`, `/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/cargo`, not rustup's `~/.cargo/bin/cargo`. "Custom subcommands may use the CARGO environment variable to call back to Cargo": calling `$CARGO` runs the same version, with the same toolchain, as the `cargo` that ran the subcommand.
- `$CARGO locate-project --message-format plain` prints the path of the current package's `Cargo.toml`, and `cargo-loc` looks for `src` beside it. From `src`, `cd src && cargo loc` still found `/home/learner/lab/atelier/easel/src`: like every Cargo command, `locate-project` searches the current folder and the ones above it for a `Cargo.toml`.
- `8 lines of Rust`: `src/main.rs`, the only `.rs` file in `src`, has 8 lines.
- `cargo-loc` on its own is the same program, run without Cargo. The `PATH=` part puts `~/.cargo/bin` on the capture shell's `PATH`, where the terminal already has it. `arguments: []` has no `loc`, and `CARGO: cargo` is the fallback, since nothing set `CARGO`. It still worked: `cargo` on `PATH` is rustup's, which runs the same toolchain.
- `cargo --list` lists `loc` now, next to `locate-project`, which is one of Cargo's.

"Cargo can also display the help output of a custom subcommand with cargo help ${command}. Cargo assumes that the subcommand will print a help message if its third argument is --help." `cargo help loc` runs `cargo-loc loc --help`. `cargo-loc` ignores `--help` and counts lines, so a real subcommand would check for it.

## cargo metadata

A subcommand often needs more than the path of `Cargo.toml`: the package's targets, its dependencies, the workspace's members. Reading `Cargo.toml` misses what Cargo works out, so Cargo prints it all as JSON. "Instead, it is encouraged to use the CLI interface to drive Cargo. The cargo metadata command can be used to obtain information about the current project":

```console runnable
$ cargo add sy-palette@1 --registry sy
    Updating `sy` index
      Adding sy-palette v1 to dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v1.1.0 (registry `sy`) (available: v2.0.0)
$ cargo metadata --format-version 1 --no-deps | python3 -m json.tool
{
    "packages": [
        {
            "name": "easel",
            "version": "0.1.0",
            "id": "path+file:///home/learner/lab/atelier/easel#0.1.0",
            "license": null,
            "license_file": null,
            "description": null,
            "source": null,
            "dependencies": [
                {
                    "name": "sy-palette",
                    "source": "sparse+http://127.0.0.1:3500/index/",
                    "req": "^1",
                    "kind": null,
                    "rename": null,
                    "optional": false,
                    "uses_default_features": true,
                    "features": [],
                    "target": null,
                    "registry": "sparse+http://127.0.0.1:3500/index/"
                }
            ],
            "targets": [
                {
                    "kind": [
                        "bin"
                    ],
                    "crate_types": [
                        "bin"
                    ],
                    "name": "easel",
                    "src_path": "/home/learner/lab/atelier/easel/src/main.rs",
                    "edition": "2024",
                    "doc": true,
                    "doctest": false,
                    "test": true
                }
            ],
            "features": {},
            "manifest_path": "/home/learner/lab/atelier/easel/Cargo.toml",
            "metadata": null,
            "publish": null,
            "authors": [],
            "categories": [],
            "keywords": [],
            "readme": null,
            "repository": null,
            "homepage": null,
            "documentation": null,
            "edition": "2024",
            "links": null,
            "default_run": null,
            "rust_version": null
        }
    ],
    "workspace_members": [
        "path+file:///home/learner/lab/atelier/easel#0.1.0"
    ],
    "workspace_default_members": [
        "path+file:///home/learner/lab/atelier/easel#0.1.0"
    ],
    "resolve": null,
    "target_directory": "/home/learner/lab/atelier/easel/target",
    "build_directory": "/home/learner/lab/atelier/easel/target",
    "version": 1,
    "workspace_root": "/home/learner/lab/atelier/easel",
    "metadata": null
}
$ cargo metadata --format-version 1 | python3 -c 'import json, sys; print(sorted(json.load(sys.stdin)))'
['build_directory', 'metadata', 'packages', 'resolve', 'target_directory', 'version', 'workspace_default_members', 'workspace_members', 'workspace_root']
$ cargo metadata --format-version 1 | python3 -c 'import json, sys
for node in json.load(sys.stdin)["resolve"]["nodes"]:
    print(node["id"], [d["name"] for d in node["deps"]])'
path+file:///home/learner/lab/atelier/easel#0.1.0 ['sy_palette']
sparse+http://127.0.0.1:3500/index/#sy-palette@1.1.0 []
```

- `--format-version 1` is the format of the JSON, and 1 is "the only possible value". "The format is stable and versioned. When calling cargo metadata, you should pass --format-version flag explicitly to avoid forward incompatibility hazard." If Cargo ever changes the format in a way that breaks tools, it will be version 2, and a tool that asked for 1 keeps getting 1. New fields can appear in version 1: "Adding new fields — New fields will be added when needed."
- `--no-deps` lists only the workspace's own packages, and doesn't resolve their dependencies: "Output information only about the workspace members and don’t fetch dependencies." Here that's `easel`. `python3 -m json.tool` printed the JSON indented.
- `"id": "path+file:///home/learner/lab/atelier/easel#0.1.0"` is the package's ID: where it comes from, `path+file://` and the folder, then `#` and the version. Every package in the output is named by its ID. `"source": null` means a local package.
- `dependencies` holds the dependencies as `Cargo.toml` states them: `"req": "^1"` is the requirement `1`, written as the caret requirement it is. `"kind": null` is "a normal dependency", from `[dependencies]`, where `"dev"` and `"build"` are the other two. `source` and `registry` are `sy`'s index. "Each package definition is intended to be an unaltered reproduction of the information within Cargo.toml": there's no `1.1.0` here.
- `targets` has one, the binary: its `kind` and `crate_types` are `bin`, and `src_path` is `src/main.rs`. `"doctest": false`, since doctests are for libraries.
- `edition`, `features`, `publish`, `rust_version` and the last lesson's metadata keys are there too, each `null` or empty when `Cargo.toml` doesn't set it, as all but `edition` here.
- `workspace_members` and `workspace_default_members` hold IDs. `easel` is its own workspace.
- `"resolve": null`: the dependency graph "is null if --no-deps is specified".
- `target_directory`, `/home/learner/lab/atelier/easel/target`, is where Cargo builds, after every setting that changes it. The next section changes it. `"version": 1` is the format's version.
- Without `--no-deps`, the top level has the same keys. `packages` has `sy-palette` too, and `resolve` is filled in.
- `resolve.nodes` has a node for each package in the build, with its `deps`. `easel` depends on `sy_palette`, the name the code uses, with an underscore. The node's ID, `sparse+http://127.0.0.1:3500/index/#sy-palette@1.1.0`, names the version Cargo chose: `^1` in `dependencies`, `1.1.0` here. "The resolved dependency graph for the entire workspace."

A subcommand in Rust can read this JSON with the `cargo_metadata` crate: "See the cargo_metadata crate for a Rust API for reading the metadata."

## .cargo/config.toml

`Cargo.toml` describes a package: its name, its dependencies, what it builds. How Cargo behaves when you run it, such as where it builds and what shortcuts it has, is configuration, and it lives in `.cargo/config.toml`. "It looks for configuration files in the current directory and all parent directories", and then in `$CARGO_HOME/config.toml`, `~/.cargo/config.toml`, for your own defaults. The sandbox's `~/.cargo/config.toml` is where `[registries.sy]` came from. A config file for `easel`:

```console runnable
$ cat .cargo/config.toml
[alias]
todos = "todo src"
loud = ["run", "--", "--loud"]

[build]
target-dir = "out"

[env]
EASEL_PAINT = "oil"
$ cat src/main.rs
fn main() {
    let loud = std::env::args().any(|a| a == "--loud");
    let line = format!("an easel for {} paint", env!("EASEL_PAINT"));
    println!("{}", if loud { line.to_uppercase() } else { line });
}
$ cargo run
   Compiling sy-palette v1.1.0 (registry `sy`)
   Compiling easel v0.1.0 (/home/learner/lab/atelier/easel)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `out/debug/easel`
an easel for oil paint
$ ls
Cargo.lock
Cargo.toml
out
src
$ cargo loud
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `out/debug/easel --loud`
AN EASEL FOR OIL PAINT
$ cargo todos
0 TODO lines
$ cargo --list | grep -E '^    (todos|loud|b|t) '
    b                    alias: build
    loud                 alias: run -- --loud
    t                    alias: test
    todos                alias: todo src
$ sed -i 's/^todos = "todo src"$/&\nbuild = "build --release"/' .cargo/config.toml && sed -n '1,4p' .cargo/config.toml
[alias]
todos = "todo src"
build = "build --release"
loud = ["run", "--", "--loud"]
$ cargo build
warning: user-defined alias `build` is ignored, because it is shadowed by a built-in command
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
$ sed -i '/^build = /d' .cargo/config.toml
```

- `[build] target-dir = "out"`: `Running `out/debug/easel``, and `ls` shows `out` and no `target`. A relative path in a config file is relative to the folder that holds `.cargo`, here `easel`. `build.target-dir` is "The path to where all compiler output is placed."
- `[env] EASEL_PAINT = "oil"`: "The [env] section allows you to set additional environment variables for build scripts, rustc invocations, cargo run and cargo build." `env!("EASEL_PAINT")` read it when `rustc` compiled `main.rs`, so the program prints `an easel for oil paint`.
- `[alias]` adds commands. "Each key in the table is the subcommand, and the value is the actual command to run." A string "will be split on spaces into subcommand and arguments", and an array is the same, already split. An array is the way to pass an argument with a space in it.
- `cargo loud` is `cargo run -- --loud`, and `Running `out/debug/easel --loud`` printed the uppercase line.
- `cargo todos` is `cargo todo src`: an alias can run a subcommand too. `0 TODO lines`, since the new `main.rs` has none.
- `cargo --list` shows each alias with what it runs. `b` and `t` weren't in the file: "The following aliases are built-in to Cargo", `b` for `build`, `c` for `check`, `d` for `doc`, `t` for `test`, `r` for `run` and `rm` for `remove`.
- `build = "build --release"` tried to make every build a release build. Cargo warned, `user-defined alias `build` is ignored, because it is shadowed by a built-in command`, and built `dev`. "Aliases are not allowed to redefine existing built-in commands."

Every config key can be set two other ways, for one command:

```console runnable
$ CARGO_BUILD_TARGET_DIR=env-out cargo build && ls -d *out
   Compiling sy-palette v1.1.0 (registry `sy`)
   Compiling easel v0.1.0 (/home/learner/lab/atelier/easel)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
env-out
out
$ cargo build --config 'build.target-dir="flag-out"' && ls -d *out
   Compiling sy-palette v1.1.0 (registry `sy`)
   Compiling easel v0.1.0 (/home/learner/lab/atelier/easel)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
env-out
flag-out
out
$ rm -rf out env-out flag-out
```

- An environment variable: "For each configuration key of the form foo.bar the environment variable CARGO_FOO_BAR can also be used to define the value. Keys are converted to uppercase, dots and dashes are converted to underscores." `build.target-dir` is `CARGO_BUILD_TARGET_DIR`, and the build went to `env-out`. This key has a short name too, `CARGO_TARGET_DIR`.
- `--config KEY=VALUE`, with the value in TOML, so a string is quoted. The build went to `flag-out`.
- Both won over the file's `out`, and `--config` wins over both: "Configuration values specified this way take precedence over environment variables, which take precedence over configuration files." The command line is the most specific, the files the least.
- Paths from an environment variable or `--config KEY=VALUE` are relative to the current folder. Here that's `easel` either way.

A config file in a parent folder applies to every project under it. `atelier` holds `easel`, and gets one:

```console runnable
$ cat ../.cargo/config.toml
[env]
EASEL_PAINT = "acrylic"

[alias]
paint = "run -q"
$ cargo paint
an easel for oil paint
$ sed -i '/^\[env\]$/,$d' .cargo/config.toml && cargo paint
an easel for acrylic paint
$ EASEL_PAINT=ink cargo paint
an easel for ink paint
$ cargo clean && EASEL_PAINT=ink cargo paint
     Removed 86 files, 10.3MiB total
an easel for ink paint
```

- `cargo paint` works in `easel`: the `[alias]` table from `atelier/.cargo/config.toml` and the one from `easel/.cargo/config.toml` were merged. "If a key is specified in multiple config files, the values will get merged together."
- Both files set `EASEL_PAINT`, and `easel`'s `oil` won: "Numbers, strings, and booleans will use the value in the deeper config directory taking precedence over ancestor directories, where the home directory is the lowest priority." The deeper file is the one closer to the current folder. "Arrays will be joined together with higher precedence items being placed later in the merged array."
- With `easel`'s `[env]` deleted, the only `EASEL_PAINT` left is `atelier`'s: `acrylic`.
- `EASEL_PAINT=ink cargo paint` printed `ink`. An environment variable that's already set beats `[env]`: "By default, the variables specified will not override values that already exist in the environment. This behavior can be changed by setting the force flag." That's `EASEL_PAINT = { value = "acrylic", force = true }`.
- `ink` came from a new build: the one before it had `acrylic` compiled in. Cargo tracks the variables that `env!` reads, and rebuilds when one changes. After `cargo clean`, a build from nothing printed `ink` too.

The lesson is done with `cargo todo`:

```console runnable
$ cargo uninstall sy-todo
    Removing /home/learner/.cargo/bin/cargo-todo
```

`cargo uninstall PACKAGE` deletes the programs the package installed, here `cargo-todo`, and its line in `cargo install --list`.

## Check yourself

```quiz
id: install-root
question: "You run `cargo install sy-todo --registry sy --root /opt/tools`. Where does `cargo-todo` go?"
options:
  - text: "`/opt/tools/bin/cargo-todo`"
    correct: true
  - text: "`/opt/tools/cargo-todo`"
    why: "`--root` is the installation root, and \"all executables are installed into the installation root’s bin folder\"."
  - text: "`~/.cargo/bin/cargo-todo`, with a link in `/opt/tools`"
    why: "`--root` comes first in the precedence list, before `CARGO_HOME` and `$HOME/.cargo`. Nothing goes to `~/.cargo/bin`."
explain: "Without `--root`, `CARGO_INSTALL_ROOT` or `install.root`, the root is `CARGO_HOME`, which is `~/.cargo` unless it's set, so programs go to `~/.cargo/bin`."
```

```quiz
id: reinstall
question: "`sy-todo 0.2.0` is installed, and 0.2.0 is still the newest. What does `cargo install sy-todo --registry sy` do?"
options:
  - text: "Nothing: it prints that the package is already installed"
    correct: true
  - text: "It builds 0.2.0 again and replaces `cargo-todo`"
    why: "It printed `Ignored package `sy-todo v0.2.0 (registry `sy`)` is already installed`. Only `--force`, or a change of version, source, binaries, features, profile or target, makes it build again."
  - text: "It fails with an error, because `cargo-todo` exists"
    why: "It isn't an error: `Ignored` means there was nothing to do. An error comes when another package installed a program with the same name."
explain: "With `@0.1.0` it did build, and `Replaced` 0.2.0 with 0.1.0: one package has one installed version."
```

```quiz
id: subcommand-args
question: "You run `cargo loc --all` in a package. What arguments does `cargo-loc` get, after its own path?"
options:
  - text: "`loc`, then `--all`"
    correct: true
  - text: "`--all` only"
    why: "`cargo loc` printed `arguments: [\"loc\"]`. \"The second argument will be the subcommand name itself.\""
  - text: "Nothing: Cargo keeps `--all` for itself"
    why: "\"Any additional arguments on the command line will be forwarded unchanged.\" `cargo loc --all` printed `[\"loc\", \"--all\"]`."
explain: "Run directly as `cargo-loc`, it got no `loc`. That's how a subcommand can tell how it was run."
```

```quiz
id: cargo-var
question: "Why does `cargo-loc` run `$CARGO locate-project` rather than `cargo locate-project`?"
options:
  - text: "`CARGO` is the `cargo` that ran the subcommand, so the call back uses the same Cargo and toolchain"
    correct: true
  - text: "`cargo` isn't on the `PATH` of a subcommand"
    why: "It is: the fallback, `cargo`, worked when `cargo-loc` ran on its own. But that's rustup's `cargo`, a different program from the one that ran `cargo-loc`."
  - text: "`locate-project` only works when `CARGO` is set"
    why: "`locate-project` is an ordinary Cargo command. `CARGO` matters to the subcommand, which uses it to find the right `cargo`."
explain: "\"Custom subcommands may use the CARGO environment variable to call back to Cargo.\" It held `/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/cargo`."
```

```quiz
id: metadata-version
question: "A tool reads `cargo metadata`'s JSON. Why does it pass `--format-version 1`?"
options:
  - text: "So that a newer Cargo with a new format still prints the format the tool reads"
    correct: true
  - text: "Without it, `cargo metadata` prints nothing"
    why: "It prints JSON either way. The flag pins the format: \"you should pass --format-version flag explicitly to avoid forward incompatibility hazard.\""
  - text: "It makes the output smaller, with only version 1's fields"
    why: "Version 1 gets new fields when Cargo needs them: \"Adding new fields — New fields will be added when needed.\" A tool ignores the fields it doesn't know."
explain: "\"The format is stable and versioned.\" 1 is the only version so far."
```

```quiz
id: metadata-versions
question: "In `cargo metadata`'s JSON, where is the version of `sy-palette` that `easel` is built with?"
options:
  - text: "In `resolve`: `easel`'s node depends on the ID `sparse+http://127.0.0.1:3500/index/#sy-palette@1.1.0`"
    correct: true
  - text: "In `easel`'s `dependencies`: `\"req\": \"^1\"`"
    why: "`req` is the requirement from `Cargo.toml`. Any 1.x version meets it, and `dependencies` is \"an unaltered reproduction of the information within Cargo.toml\"."
  - text: "Nowhere: it's only in `Cargo.lock`"
    why: "`resolve` holds the graph Cargo resolved, with an ID for each package, and `packages` has `sy-palette`'s entry with its `version`. With `--no-deps`, `resolve` is `null`."
explain: "The requirement is in `packages`, and the chosen version in `resolve`. A tool that wants the version follows the node's `deps` to the package's ID."
```

```quiz
id: config-precedence
question: "`~/lab/atelier/.cargo/config.toml` sets `EASEL_PAINT = \"acrylic\"` in `[env]`, and `~/lab/atelier/easel/.cargo/config.toml` sets `\"oil\"`. In `easel`, you run `EASEL_PAINT=ink cargo run`. Which paint does `env!(\"EASEL_PAINT\")` get?"
options:
  - text: "`ink`"
    correct: true
  - text: "`oil`, from the deepest config file"
    why: "`oil` wins over `acrylic`, since the deeper file wins. But `[env]` doesn't replace a variable that's already set: \"By default, the variables specified will not override values that already exist in the environment.\""
  - text: "`acrylic`, from the first file Cargo reads"
    why: "Of the two files, the deeper one wins: \"the value in the deeper config directory taking precedence over ancestor directories\"."
explain: "`EASEL_PAINT = { value = \"oil\", force = true }` would replace `ink`."
```

```quiz
id: alias-builtin
question: "You put `build = \"build --release\"` in `[alias]`, to make every build a release build. What does `cargo build` do?"
options:
  - text: "A debug build, as before: an alias can't replace a built-in command"
    correct: true
  - text: "A release build"
    why: "Cargo warned `user-defined alias `build` is ignored, because it is shadowed by a built-in command`, and built `dev`."
  - text: "It loops, since `build` runs `build`"
    why: "Aliases are recursive, as with `rr = \"run --release\"` and `recursive_example = \"rr --example recursions\"`, but `build` is a built-in, so the alias is never used."
explain: "Name it something new, such as `br = \"build --release\"`."
```

```command
id: install-locked
question: "Install the package `sy-todo` from the registry `sy`, with the dependency versions in the `Cargo.lock` it was published with."
accept: ["cargo install sy-todo --registry sy --locked", "cargo install --locked sy-todo --registry sy"]
pattern: '^cargo install(?=.* --locked( |$))(?=.* sy-todo( |$))(?=.* --registry[ =]sy( |$))( (--locked|sy-todo|--registry[ =]sy)){3}$'
placeholder: cargo install …
```

```command
id: target-dir-env
question: "Run `cargo build` with its target directory set to `/var/tmp/out` by an environment variable, for this one command."
accept: ["CARGO_BUILD_TARGET_DIR=/var/tmp/out cargo build", "CARGO_TARGET_DIR=/var/tmp/out cargo build"]
pattern: '^CARGO_(BUILD_)?TARGET_DIR=/var/tmp/out/? cargo build$'
placeholder: … cargo build
```

## Practice

```task
id: tally-subcommand
title: cargo tally
goal: |
  `~/lab/cargo-tally` is a binary package with nothing in its `main` yet. Make it a Cargo subcommand, `cargo tally`, that prints how many functions the current package has:

  ```
  5 functions
  ```

  - It counts the lines of the `.rs` files in the package's `src` folder, and in the folders inside it, that start with `fn ` or `pub fn ` once the spaces before them are trimmed.
  - It finds the package the way `cargo loc` did, so that it works from any folder inside the package, and counts `src` only: not `tests`, not other files.

  Install it, so that `cargo tally` works in any package.
hints:
  - "`cargo loc` in the lesson finds `src` and walks it. `str::trim_start` and `starts_with` are the rest."
  - "Install with `cargo install --path .` in `~/lab/cargo-tally`, and again after each change."
folder: /home/learner/lab/cargo-tally
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/cargo-tally/Cargo.toml ]; then
    pkg /home/learner/lab/cargo-tally
    cat > /home/learner/lab/cargo-tally/src/main.rs <<'RS'
  // cargo tally: counts the functions in the current package's src folder
  fn main() {
      todo!("count the lines that start with `fn ` or `pub fn `")
  }
  RS
  fi
checks:
  - name: cargo-tally is installed
    run: |
      if cargo install --list | grep -q -x '    cargo-tally'; then echo "cargo-tally is installed"; else echo "cargo-tally isn't installed"; fi
    expect: cargo-tally is installed
    timeout: 120
  - name: cargo tally counts a package's functions, from its folder and from a folder in src
    run: |
      # a package with 5 functions in src, and fn lines it must not count: a comment, a .txt file
      # and a test outside src
      F=/var/cache/sy-grade/tally/shapes
      rm -rf /var/cache/sy-grade/tally && mkdir -p $F/src/polygon $F/tests
      printf '[package]\nname = "shapes"\nversion = "0.1.0"\nedition = "2024"\n' > $F/Cargo.toml
      printf 'mod circle;\nmod polygon;\n\nfn main() {\n    println!("{}", circle::area(1.0));\n}\n' > $F/src/main.rs
      printf '// fn in a comment is not a function\npub fn area(r: f64) -> f64 {\n    std::f64::consts::PI * r * r\n}\n\npub fn circumference(r: f64) -> f64 {\n    2.0 * std::f64::consts::PI * r\n}\n' > $F/src/circle.rs
      printf 'pub struct Square(pub f64);\n\nimpl Square {\n    pub fn area(&self) -> f64 {\n        self.0 * self.0\n    }\n\n    fn side(&self) -> f64 {\n        self.0\n    }\n}\n' > $F/src/polygon/mod.rs
      printf 'fn this is not Rust\n' > $F/src/polygon/notes.txt
      printf 'fn outside_src() {}\n' > $F/tests/shapes.rs
      E=/var/cache/sy-grade/tally/err
      r=$(cd $F && cargo tally 2>$E) || r=$(grep -m1 '^error' $E)
      echo "in shapes: $r"
      r=$(cd $F/src/polygon && cargo tally 2>$E) || r=$(grep -m1 '^error' $E)
      echo "in shapes/src/polygon: $r"
    expect: |
      in shapes: 5 functions
      in shapes/src/polygon: 5 functions
    timeout: 120
solution: |
  cd /home/learner/lab/cargo-tally
  cat > src/main.rs <<'RS'
  use std::{env, fs, path::Path, process::Command};

  // cargo tally: counts the functions in the current package's src folder
  fn main() {
      // the cargo that ran this one finds the package's Cargo.toml, from any folder in it
      let cargo = env::var("CARGO").unwrap_or_else(|_| "cargo".to_string());
      let found = Command::new(cargo)
          .args(["locate-project", "--message-format", "plain"])
          .output()
          .unwrap();
      let manifest = String::from_utf8(found.stdout).unwrap();
      let src = Path::new(manifest.trim()).with_file_name("src");
      let mut functions = 0;
      count(&src, &mut functions);
      println!("{functions} functions");
  }

  fn count(path: &Path, functions: &mut usize) {
      if path.is_dir() {
          for entry in fs::read_dir(path).unwrap().flatten() {
              count(&entry.path(), functions);
          }
      } else if path.extension().is_some_and(|e| e == "rs") {
          let text = fs::read_to_string(path).unwrap();
          let lines = text.lines().map(str::trim_start);
          *functions += lines.filter(|l| l.starts_with("fn ") || l.starts_with("pub fn ")).count();
      }
  }
  RS
  cargo install --path .
  cd /home/learner/lab/cargo-tally/src && cargo tally
```

```task
id: kettle-config
title: A kettle's config
goal: |
  `~/lab/kettle` is a program that reads `KETTLE_LITRES` with `env!`, so it doesn't compile yet. Give it a `.cargo/config.toml`, in `~/lab/kettle`, so that in `~/lab/kettle`:

  - `rustc` gets `KETTLE_LITRES` set to `1.7` when Cargo builds the program;
  - `cargo brew` runs the program with the argument `strong`, and prints:

    ```
    boiling 1.7 litres for strong tea
    ```

  - Cargo builds into `build/`, rather than `target/`, so that `cargo build` makes `build/debug/kettle`.
hints:
  - "The three settings are in three tables: `[env]`, `[alias]` and `[build]`."
  - "`cargo run -- strong` passes `strong` to the program."
folder: /home/learner/lab/kettle
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/kettle/Cargo.toml ]; then
    pkg /home/learner/lab/kettle
    cat > /home/learner/lab/kettle/src/main.rs <<'RS'
  // boils water for tea: the litres come from KETTLE_LITRES when the program is compiled, and the
  // tea from the first argument
  fn main() {
      let tea = std::env::args().nth(1).unwrap_or_else(|| "green".to_string());
      println!("boiling {} litres for {tea} tea", env!("KETTLE_LITRES"));
  }
  RS
  fi
checks:
  - name: cargo brew boils 1.7 litres for strong tea
    run: |
      cd /home/learner/lab/kettle || exit 1
      cargo brew 2>/var/cache/sy-grade/kettle.err || grep -m1 '^error' /var/cache/sy-grade/kettle.err
    expect: boiling 1.7 litres for strong tea
    timeout: 120
  - name: cargo build makes build/debug/kettle
    run: |
      cd /home/learner/lab/kettle || exit 1
      cargo build -q 2>/dev/null
      if [ -x build/debug/kettle ]; then echo "build/debug/kettle is there"; else echo "build/debug/kettle isn't there"; fi
    expect: build/debug/kettle is there
    timeout: 120
  - name: The settings are in ~/lab/kettle/.cargo/config.toml
    run: |
      python3 -c '
      import tomllib
      try:
          c = tomllib.load(open("/home/learner/lab/kettle/.cargo/config.toml", "rb"))
      except OSError:
          raise SystemExit(print("~/lab/kettle/.cargo/config.toml is missing"))
      for table, key in [("alias", "brew"), ("env", "KETTLE_LITRES"), ("build", "target-dir")]:
          print(table + "." + key + ":", "set" if key in c.get(table, {}) else "missing")'
    expect: |
      alias.brew: set
      env.KETTLE_LITRES: set
      build.target-dir: set
    timeout: 120
solution: |
  cd /home/learner/lab/kettle
  mkdir -p .cargo
  cat > .cargo/config.toml <<'TOML'
  [alias]
  brew = "run -- strong"

  [build]
  target-dir = "build"

  [env]
  KETTLE_LITRES = "1.7"
  TOML
  cargo brew
```

```task
id: atlas-metadata
title: Reading an atlas
goal: |
  `~/lab/atlas` is a workspace with two packages, `globe` and `maps`, and a `.cargo/config.toml`. Fill in `~/lab/atlas/answers.toml` from `cargo metadata --format-version 1`, run in `~/lab/atlas`:

  - `target_directory`: the folder Cargo builds into, as the absolute path `cargo metadata` prints;
  - `palette_for_globe` and `palette_for_maps`: the version of `sy-palette` each package is built with, such as `"0.1.0"`;
  - `globe_id`: `globe`'s package ID.

  Each value is a TOML string. Change nothing else in the workspace.
hints:
  - "`python3 -m json.tool` indents the JSON. The `-c` scripts in the lesson print parts of it."
  - "A version in `Cargo.toml` is a requirement. The version each package is built with is in `resolve`."
folder: /home/learner/lab/atlas
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/atlas/Cargo.toml ]; then
    A=/home/learner/lab/atlas
    mkdir -p $A/.cargo
    printf '[workspace]\nresolver = "3"\nmembers = ["globe", "maps"]\n' > $A/Cargo.toml
    printf '[build]\ntarget-dir = "build/cache"\n' > $A/.cargo/config.toml
    pkg $A/globe
    pkg $A/maps
    printf 'sy-palette = { version = "2", registry = "sy" }\nmaps = { path = "../maps" }\n' >> $A/globe/Cargo.toml
    printf 'sy-palette = { version = "1", registry = "sy" }\n' >> $A/maps/Cargo.toml
    printf 'fn main() {\n    println!("red is {:#08x} on the globe", sy_palette::hex("red").unwrap());\n    println!("{}", maps::legend());\n}\n' > $A/globe/src/main.rs
    printf '/// The legend printed under each map.\npub fn legend() -> String {\n    format!("colors from sy-palette {}", sy_palette::VERSION)\n}\n' > $A/maps/src/lib.rs
    # maps is held at sy-palette 1.0.0, older than the newest 1.x
    (cd $A && cargo generate-lockfile -q && cargo update -q -p sy-palette@1.1.0 --precise 1.0.0) >/dev/null 2>&1
    cat > $A/answers.toml <<'TOML'
  # Each value from `cargo metadata --format-version 1`, run in ~/lab/atlas
  # the folder Cargo builds into, as an absolute path
  target_directory = ""
  # the version of sy-palette that globe is built with, such as "0.1.0"
  palette_for_globe = ""
  # the version of sy-palette that maps is built with
  palette_for_maps = ""
  # globe's package ID
  globe_id = ""
  TOML
  fi
checks:
  - name: target_directory
    run: |
      cd /home/learner/lab/atlas || exit 1
      cargo metadata -q --format-version 1 > /var/cache/sy-grade/atlas.json 2>/dev/null
      python3 -c '
      import json, tomllib
      m = json.load(open("/var/cache/sy-grade/atlas.json"))
      try:
          a = tomllib.load(open("/home/learner/lab/atlas/answers.toml", "rb"))
      except (OSError, ValueError) as e:
          raise SystemExit(print("answers.toml does not load:", e))
      print("target_directory:", "right" if a.get("target_directory") == m["target_directory"] else "wrong")'
    expect: "target_directory: right"
    timeout: 120
  - name: palette_for_globe and palette_for_maps
    run: |
      cd /home/learner/lab/atlas || exit 1
      cargo metadata -q --format-version 1 > /var/cache/sy-grade/atlas.json 2>/dev/null
      python3 -c '
      import json, tomllib
      m = json.load(open("/var/cache/sy-grade/atlas.json"))
      try:
          a = tomllib.load(open("/home/learner/lab/atlas/answers.toml", "rb"))
      except (OSError, ValueError) as e:
          raise SystemExit(print("answers.toml does not load:", e))
      version = {p["id"]: p["version"] for p in m["packages"]}
      deps = {n["id"]: n["deps"] for n in m["resolve"]["nodes"]}
      for member in ["globe", "maps"]:
          pid = next(p["id"] for p in m["packages"] if p["name"] == member and p["id"] in m["workspace_members"])
          palette = next((version[d["pkg"]] for d in deps[pid] if d["name"] == "sy_palette"), None)
          key = "palette_for_" + member
          print(key + ":", "right" if a.get(key) == palette else "wrong")'
    expect: |
      palette_for_globe: right
      palette_for_maps: right
    timeout: 120
  - name: globe_id
    run: |
      cd /home/learner/lab/atlas || exit 1
      cargo metadata -q --format-version 1 --no-deps > /var/cache/sy-grade/atlas.json 2>/dev/null
      python3 -c '
      import json, tomllib
      m = json.load(open("/var/cache/sy-grade/atlas.json"))
      try:
          a = tomllib.load(open("/home/learner/lab/atlas/answers.toml", "rb"))
      except (OSError, ValueError) as e:
          raise SystemExit(print("answers.toml does not load:", e))
      ids = [p["id"] for p in m["packages"] if p["name"] == "globe"]
      print("globe_id:", "right" if ids and a.get("globe_id") == ids[0] else "wrong")'
    expect: "globe_id: right"
    timeout: 120
solution: |
  cd /home/learner/lab/atlas
  cargo metadata --format-version 1 | python3 -c 'import json, sys
  m = json.load(sys.stdin)
  print("target_directory", m["target_directory"])
  for p in m["packages"]:
      print(p["name"], p["version"], p["id"])
  for node in m["resolve"]["nodes"]:
      print(node["id"], [d["pkg"] for d in node["deps"]])'
  cat > answers.toml <<'TOML'
  target_directory = "/home/learner/lab/atlas/build/cache"
  palette_for_globe = "2.0.0"
  palette_for_maps = "1.0.0"
  globe_id = "path+file:///home/learner/lab/atlas/globe#0.1.0"
  TOML
```
