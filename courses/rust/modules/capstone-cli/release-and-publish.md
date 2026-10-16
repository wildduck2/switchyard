---
id: release-and-publish
title: "Release and publish"
summary: "The tool works, is tested and is documented; this lesson ships it. It builds the release binary and measures what `lto`, `codegen-units`, `panic = \"abort\"` and `strip` each take off it, reads what the one file needs at run time, fills in the metadata a registry shows, keeps the sample logs out of the package with `exclude`, reads the `.crate` file and the manifest Cargo writes into it, publishes to the sandbox's registry, and installs the tool back from there as a user would."
minutes: 50
objectives:
  - "Measure what `lto`, `codegen-units`, `panic = \"abort\"` and `strip` take off a release binary, and say what each one costs"
  - "Read what a release binary needs at run time with `file` and `ldd`"
  - "Fill in the metadata a registry shows, and keep files out of the package with `exclude`"
  - "Package the crate, and read the `.crate` file and the manifest Cargo normalizes into it"
  - "Publish to the sandbox's registry, and install the tool from it the way a user would"
sources:
  - title: "The Cargo Book: Profiles"
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
  - title: "The Cargo Book: Publishing on crates.io"
    url: https://doc.rust-lang.org/cargo/reference/publishing.html
  - title: "The Cargo Book: The Manifest Format, the package section"
    url: https://doc.rust-lang.org/cargo/reference/manifest.html#the-package-section
  - title: "The Cargo Book: cargo install"
    url: https://doc.rust-lang.org/cargo/commands/cargo-install.html
  - title: "The Cargo Book: Registry Index"
    url: https://doc.rust-lang.org/cargo/reference/registry-index.html
resources:
  - title: "The Cargo Book: cargo package"
    url: https://doc.rust-lang.org/cargo/commands/cargo-package.html
    kind: reference
    note: "Every flag of `cargo package`, and what `--list`, `--no-verify` and `--allow-dirty` change."
  - title: "SPDX License List"
    url: https://spdx.org/licenses/
    kind: reference
    note: "The names a `license` expression is built from: `MIT`, `Apache-2.0`, and the `OR` and `AND` between them."
---
## The build that goes out

Every build so far has been `cargo build`, the dev profile: no optimization, full debug info, and a binary that carries the name of every function in it. What a user gets is `cargo build --release`:

```console runnable
$ cargo build --release
   Compiling proc-macro2 v1.0.107
   Compiling quote v1.0.47
   Compiling unicode-ident v1.0.27
   Compiling utf8parse v0.2.2
   Compiling anstyle-parse v1.0.0
   Compiling anstyle v1.0.14
   Compiling is_terminal_polyfill v1.70.2
   Compiling colorchoice v1.0.5
   Compiling anstyle-query v1.1.5
   Compiling zmij v1.0.23
   Compiling serde_core v1.0.229
   Compiling anstream v1.0.0
   Compiling syn v3.0.9
   Compiling heck v0.5.0
   Compiling clap_lex v1.1.1
   Compiling strsim v0.11.1
   Compiling serde_json v1.0.154
   Compiling clap_builder v4.6.7
   Compiling clap_derive v4.6.7
   Compiling memchr v2.8.3
   Compiling itoa v1.0.18
   Compiling clap v4.6.7
   Compiling logq v0.1.0 (/home/learner/lab/logq)
    Finished `release` profile [optimized] target(s) in 9.08s
$ wc -c target/debug/logq target/release/logq
17693328 target/debug/logq
 1219064 target/release/logq
18912392 total
$ ./target/release/logq -f count app.jsonl
6
```

- `--release` builds with the release profile — `opt-level = 3`, no debug info, no overflow checks — into `target/release`, beside the dev build rather than over it. That is why all 23 dependencies compile again: a crate built for one profile is not an artifact the other can use.
- 17,693,328 bytes against 1,219,064. The dev binary is fourteen times the size, and almost all of the difference is debug info: the line tables and type descriptions a debugger reads, which the release profile doesn't emit at all.
- The release binary answers what the dev one answered: `-f count app.jsonl` is 6, the spec's log having six records. An optimized build that gives a different answer is a bug, in the program or in the compiler, and the tests of lesson 5 are what would catch the first.

## What three settings take off it

`[profile.release]` in `Cargo.toml` changes that profile for this package. [[cargo-in-depth]] reads the flags each profile turns into and [[performance]] measures them on a program built to show them off; here they go into the tool that is actually being shipped, one at a time, with the binary measured after each:

```console runnable
$ cat >> Cargo.toml <<'TOML'

[profile.release]
lto = true
codegen-units = 1
TOML
$ cargo build --release 2>&1 | tail -n 1; wc -c < target/release/logq
    Finished `release` profile [optimized] target(s) in 11.93s
869056
$ cat >> Cargo.toml <<'TOML'
panic = "abort"
TOML
$ cargo build --release 2>&1 | tail -n 1; wc -c < target/release/logq
    Finished `release` profile [optimized] target(s) in 9.72s
839584
$ cat >> Cargo.toml <<'TOML'
strip = "symbols"
TOML
$ cargo build --release 2>&1 | tail -n 1; wc -c < target/release/logq
    Finished `release` profile [optimized] target(s) in 11.83s
660392
$ readelf -S target/release/logq | grep -E 'symtab|strtab'
  [29] .shstrtab         STRTAB           0000000000000000  000a0b08
$ cargo test -q 2>&1 | grep -E '^test result'
test result: ok. 17 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 10 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- It is the root package's table that counts. A `[profile]` table in a dependency's manifest is ignored, so these four lines are `logq`'s and not `clap`'s — and because the table is in the package, they are also what someone's `cargo install` of `logq` will build with.
- `lto = true` is fat link-time optimization: instead of handing LLVM one crate at a time, rustc hands it the whole program, so a function from `clap` can be inlined into ours and anything nothing reaches can be dropped. `codegen-units = 1` stops splitting our own crate into units that compile in parallel, which gives LLVM all of it at once. Together they take 350,008 bytes off — 1,219,064 to 869,056 — and the build goes from 9.08 to 11.93 seconds. That trade is the whole point of a release profile: time you pay once for size and speed every user gets.
- `panic = "abort"` is 29,472 bytes more, 839,584. A panic no longer unwinds the stack, so the tables that say what to drop on the way out — `.gcc_except_table` and the landing pads in the code — aren't needed. What it costs is real: `std::panic::catch_unwind` can catch nothing, destructors don't run as a panic leaves, and the process dies on `SIGABRT` rather than returning a status. For a tool whose panics are bugs and whose errors all go through `Failure` and `ExitCode`, that is a fair trade; [[error-handling]] is the long version of the choice.
- `strip = "symbols"` is the largest cut, 179,192 bytes: the symbol table, which is a name for every function in the program and every one it pulled in from the standard library. `strip = true` means the same thing, and `strip = "debuginfo"` would keep the names and drop only debug sections. `readelf -S` lists the binary's sections, and the only name-like one left is `.shstrtab`, the names of the sections themselves: there is no `.symtab`, so a backtrace out of this binary is addresses. A release build had no debug info to begin with, so there wasn't a readable backtrace to lose.
- 660,392 bytes, 54% of the plain release build, for four lines of manifest and two seconds of build time.
- `cargo test` still runs 33 tests and passes all of them. Tests are built with the `test` profile, which inherits from `dev`, so nothing above touches them: the binary a user gets aborts on a panic, and the tests that prove it still unwind. `cargo test --release` is the command that would use these settings.
- None of this is a recipe to copy. The numbers are this program's — a program that is mostly argument parsing and JSON will answer differently from one that is mostly arithmetic — and the way to know is to measure, which is three commands.

## One file, and what it needs

```console runnable
$ file target/release/logq
target/release/logq: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=b22f5fac12be757f71f1f5a150567a73ea0f96f0, for GNU/Linux 3.7.0, stripped
$ ldd target/release/logq
	linux-vdso.so.1 (0x0000ffff98bb7000)
	libgcc_s.so.1 => /usr/lib/aarch64-linux-gnu/libgcc_s.so.1 (0x0000ffff98a80000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff988b0000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff98b70000)
$ ./target/release/logq -l warn app.jsonl
2026-10-16T08:01:12Z WARN  slow request ms=1840 path=/api/items
2026-10-16T08:02:30Z ERROR request failed path=/api/orders status=500
```

- `file` reads the ELF header: a 64-bit `pie executable`, position-independent so the loader can place it anywhere; `ARM aarch64`, because this sandbox runs on ARM, and the same source builds the same way for x86-64; `dynamically linked` with `/lib/ld-linux-aarch64.so.1` as its loader; `for GNU/Linux 3.7.0`, the oldest kernel it asks for; and `stripped`, which is the setting above.
- `ldd` lists what it needs at run time, and the list is short: `libc.so.6`, `libgcc_s.so.1` for the unwinder the C library wants, the kernel's `linux-vdso.so.1`, and the loader. There is no Rust library among them — the standard library is inside those 660KB. It is why a Rust program runs on a machine that has never had a toolchain on it.
- So the install of this tool is one file. Copy it to another Linux machine of the same architecture with a glibc no older, and `logq` works there; for a binary that needs nothing at all, not even a C library, the musl target is the usual answer.

## What the registry will say about it

A package is more than its code: a registry has a page for it, a search that has to find it, and rules about what it won't take. All of that is `[package]` keys.

```console runnable
$ cat Cargo.toml
[package]
name = "logq"
version = "0.1.0"
edition = "2024"
rust-version = "1.90"
description = "Filters JSON lines logs by level, field and time, and prints them as text, json or a count"
license = "MIT OR Apache-2.0"
repository = "https://example.invalid/logq"
readme = "README.md"
keywords = ["log", "json", "jsonl", "cli", "filter"]
categories = ["command-line-utilities"]
publish = ["sy"]

[dependencies]
clap = { version = "4.6.7", features = ["derive", "env"] }
serde_json = "1.0.152"

[profile.release]
lto = true
codegen-units = 1
panic = "abort"
strip = "symbols"
```

- `description` is the one line a search prints. Ours says what the tool does in the spec's own words, not that it is "a fast, modern log tool".
- `license = "MIT OR Apache-2.0"` is an SPDX expression, and the two together are what most Rust crates offer: a user may take whichever suits them. `license-file` names a file instead, for a licence with no SPDX name.
- `repository` is where the source is. `https://example.invalid/logq` is a placeholder on purpose: `.invalid` is the top-level domain reserved for names that are meant never to resolve.
- `readme = "README.md"` sends the file to the registry, which shows it on the package's page. Without the key Cargo would find a `README.md` anyway; writing it says which file, and makes it an error if that file disappears.
- `keywords` is for the search — crates.io takes at most five — and `categories` comes from the registry's own list, of which `command-line-utilities` is one.
- `rust-version = "1.90"` is the oldest toolchain this crate claims to build with. Cargo refuses to build it with an older one and says which version is needed, and the registry records it, so a resolver on an old toolchain can skip a version it couldn't compile.
- `publish = ["sy"]` is a guard: this crate may go to the lab registry and nowhere else. A `cargo publish` typed in the wrong window can't reach crates.io, and with exactly one registry allowed, `cargo publish` needs no `--registry` at all.
- `[profile.release]` stays at the bottom, below the dependencies. It is not metadata and the registry shows nothing of it, but it is in the package, which is what makes an install of `logq` build the binary the way this lesson built it.

## What goes in the package

```console runnable
$ cargo package --list
Cargo.lock
Cargo.toml
Cargo.toml.orig
README.md
app.jsonl
src/filter.rs
src/format.rs
src/lib.rs
src/main.rs
src/record.rs
tests/cli.rs
$ sed -i '/^publish = /i exclude = ["*.jsonl"]' Cargo.toml && grep -n -B1 -A1 '^exclude' Cargo.toml
11-categories = ["command-line-utilities"]
12:exclude = ["*.jsonl"]
13-publish = ["sy"]
$ cargo package --list
Cargo.lock
Cargo.toml
Cargo.toml.orig
README.md
src/filter.rs
src/format.rs
src/lib.rs
src/main.rs
src/record.rs
tests/cli.rs
$ cargo package
   Packaging logq v0.1.0 (/home/learner/lab/logq)
    Updating crates.io index
    Packaged 10 files, 38.1KiB (11.1KiB compressed)
   Verifying logq v0.1.0 (/home/learner/lab/logq)
   Compiling logq v0.1.0 (/home/learner/lab/logq/target/package/logq-0.1.0)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.25s
$ tar tzf target/package/logq-0.1.0.crate
logq-0.1.0/Cargo.lock
logq-0.1.0/Cargo.toml
logq-0.1.0/Cargo.toml.orig
logq-0.1.0/README.md
logq-0.1.0/src/filter.rs
logq-0.1.0/src/format.rs
logq-0.1.0/src/lib.rs
logq-0.1.0/src/main.rs
logq-0.1.0/src/record.rs
logq-0.1.0/tests/cli.rs
$ tar xzf target/package/logq-0.1.0.crate -O logq-0.1.0/Cargo.toml | head -n 30
# THIS FILE IS AUTOMATICALLY GENERATED BY CARGO
#
# When uploading crates to the registry Cargo will automatically
# "normalize" Cargo.toml files for maximal compatibility
# with all versions of Cargo and also rewrite `path` dependencies
# to registry (e.g., crates.io) dependencies.
#
# If you are reading this file be aware that the original Cargo.toml
# will likely look very different (and much more reasonable).
# See Cargo.toml.orig for the original contents.

[package]
edition = "2024"
rust-version = "1.90"
name = "logq"
version = "0.1.0"
build = false
exclude = ["*.jsonl"]
publish = ["sy"]
autolib = false
autobins = false
autoexamples = false
autotests = false
autobenches = false
description = "Filters JSON lines logs by level, field and time, and prints them as text, json or a count"
readme = "README.md"
keywords = [
    "log",
    "json",
    "jsonl",
```

- `cargo package --list` prints the files a publish would send. `app.jsonl` is in it: the spec's sample log, which the lessons have been querying and which has no business in a published crate. Cargo leaves out `target/` and anything the version control system ignores, and here there is no version control, so everything else is in.
- `exclude` is a list of glob patterns to leave out, and `include` is the other way round — the only files to package. The `sed` line inserts the key before `publish`, with `-i` editing the file in place; in the editor it is one line typed into `[package]`.
- With `exclude = ["*.jsonl"]`, the list is ten files, and the sample log is gone. Nothing was deleted: `exclude` is about the package, and `app.jsonl` is still in the folder, where the next `logq app.jsonl` will read it.
- `cargo package` writes `target/package/logq-0.1.0.crate` and then verifies it: it unpacks the archive into `target/package/logq-0.1.0` and builds that copy. A file left out by an `exclude` that was too wide fails there, in a build of the package, rather than in a user's.
- `tar tzf` lists the archive: ten files under a `logq-0.1.0/` folder, which is what a download unpacks into. `Cargo.lock` is in it because the package has a binary — a library's lock file is nobody's business, but `cargo install --locked` of a tool builds it with the versions the author tested.
- The `Cargo.toml` inside is not the one I wrote; that one is `Cargo.toml.orig`. Cargo normalizes the manifest for older versions of Cargo: it writes out what it resolved and spells out what it inferred — `build = false` because there is no build script, `autolib`, `autobins`, `autoexamples`, `autotests` and `autobenches` all `false` because the targets are now listed explicitly, and the keywords one to a line.

## The dry run

```console runnable
$ cargo publish --dry-run 2>&1 | tail -n 8
   Packaging logq v0.1.0 (/home/learner/lab/logq)
    Updating crates.io index
    Packaged 10 files, 38.1KiB (11.1KiB compressed)
   Verifying logq v0.1.0 (/home/learner/lab/logq)
   Compiling logq v0.1.0 (/home/learner/lab/logq/target/package/logq-0.1.0)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.12s
   Uploading logq v0.1.0 (/home/learner/lab/logq)
warning: aborting upload due to dry run
$ cargo publish --dry-run --offline 2>&1 | tail -n 2
note: found `sy` as only allowed registry. Publishing to it automatically.
error: attempting to make an HTTP request, but --offline was specified
```

- `cargo publish --dry-run` does everything a publish does except the upload: it packages, it verifies by building the package, and then it says `warning: aborting upload due to dry run`. It needs no token, so it is the command to run before the one that can't be taken back.
- `Updating crates.io index` in the middle of it is the verification build resolving `clap` and `serde_json`, which is why a publish of a crate with dependencies needs that index even when the crate itself goes somewhere else.
- What the dry run doesn't do is check that a registry will take the package. Cargo warns only when a manifest has none of `description`, `license`, `license-file`, `documentation`, `homepage` or `repository`; it is crates.io that refuses a package without a description and a licence, and `sy` takes whatever it is given. A dry run proves the package builds, not that it is publishable.
- `--offline` and publishing don't go together: `error: attempting to make an HTTP request, but --offline was specified`. Every other command in this course has run with `--offline` against crates already on the machine; this is the one that has to talk to a server.

## Published

```console runnable
$ echo labtoken | cargo login --registry sy
       Login token for `sy` saved
$ cargo publish
note: found `sy` as only allowed registry. Publishing to it automatically.
    Updating `sy` index
   Packaging logq v0.1.0 (/home/learner/lab/logq)
    Updating crates.io index
    Packaged 10 files, 38.1KiB (11.1KiB compressed)
   Verifying logq v0.1.0 (/home/learner/lab/logq)
   Compiling logq v0.1.0 (/home/learner/lab/logq/target/package/logq-0.1.0)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.11s
   Uploading logq v0.1.0 (/home/learner/lab/logq)
    Uploaded logq v0.1.0 to registry `sy`
note: waiting for logq v0.1.0 to be available at registry `sy`
help: you may press ctrl-c to skip waiting; the crate should be available shortly
   Published logq v0.1.0 at registry `sy`
$ cargo search --registry sy logq
logq = "0.1.0"    # Filters JSON lines logs by level, field and time, and prints them as text, json or a count
note: to learn more about a package, run `cargo info <name>`
$ curl -s http://127.0.0.1:3500/index/lo/gq/logq | python3 -m json.tool
{
    "name": "logq",
    "vers": "0.1.0",
    "deps": [
        {
            "name": "clap",
            "req": "^4.6.7",
            "features": [
                "derive",
                "env"
            ],
            "optional": false,
            "default_features": true,
            "target": null,
            "kind": "normal",
            "registry": "https://github.com/rust-lang/crates.io-index"
        },
        {
            "name": "serde_json",
            "req": "^1.0.152",
            "features": [],
            "optional": false,
            "default_features": true,
            "target": null,
            "kind": "normal",
            "registry": "https://github.com/rust-lang/crates.io-index"
        }
    ],
    "cksum": "be2293277b986b1ceeec8284be0980054067801659abe9601d3756119ab2e4ae",
    "features": {},
    "yanked": false,
    "links": null,
    "v": 2,
    "rust_version": "1.90"
}
$ cargo publish 2>&1 | tail -n 1
error: crate logq@0.1.0 already exists on `sy` index
```

- `cargo login --registry sy` reads the token from standard input and saves it in `~/.cargo/credentials.toml`, which [[cargo-in-depth]] prints. `sy` takes any token; a real registry gives you one on your account's page.
- `cargo publish` with no registry picks ours, with a note that it found `sy` as the only allowed registry and is publishing to it automatically. That is the `publish = ["sy"]` line earning its place.
- Then the steps, in order: it updates the `sy` index, packages the ten files, verifies them by building the copy, uploads 11.1KiB, and waits for the version to appear in the index, because the server writes that file after it takes the upload and Cargo won't claim a publish it can't see. The last line is the one that counts: published, version 0.1.0, at registry `sy`.
- `cargo search --registry sy logq` is the description doing its job: the name, the version, and the line a user reads before deciding.
- The index entry is one JSON object per version, and this is the whole contract between the registry and Cargo: the name and `vers`; the two dependencies with the requirement each was written with, their features, and a `registry` field pointing at crates.io, because a dependency keeps the registry it came from — which is why a crate on an alternate registry may depend on crates.io and a crate on crates.io may not depend on an alternate one; `cksum`, the SHA-256 of the `.crate` file, which is how Cargo knows a download is the file the index named; `yanked: false`; `v: 2`, the version of the index format itself; and `rust_version`, from the manifest.
- Publishing the same version twice is an error: the crate `logq@0.1.0` already exists on the `sy` index. A published version is immutable — that is what makes a lock file worth anything — so a fix is 0.1.1, never a quieter 0.1.0.

## Installed, the way a user would

```console runnable
$ cargo install --registry sy logq 2>&1 | tail -n 4
   Compiling logq v0.1.0 (registry `sy`)
    Finished `release` profile [optimized] target(s) in 12.44s
  Installing /home/learner/.cargo/bin/logq
   Installed package `logq v0.1.0 (registry `sy`)` (executable `logq`)
$ which logq; logq --version
/home/learner/.cargo/bin/logq
logq 0.1.0
$ logq -l warn -f json /home/learner/lab/logq-spec/app.jsonl
{"ts":"2026-10-16T08:01:12Z","level":"warn","msg":"slow request","path":"/api/items","ms":1840}
{"ts":"2026-10-16T08:02:30Z","level":"error","msg":"request failed","path":"/api/orders","status":500}
$ cargo install --list | grep -A1 '^logq'
logq v0.1.0 (registry `sparse+http://127.0.0.1:3500/index/`):
    logq
$ cargo install --locked --registry sy logq 2>&1 | tail -n 2
    Updating `sy` index
     Ignored package `logq v0.1.0 (registry `sy`)` is already installed, use --force to override
```

- `cargo install --registry sy logq` is what someone else types. It downloads the `.crate`, builds it in release with the profile the package carries — 13.42 seconds, the fat-LTO build — and puts the binary in `~/.cargo/bin`, which the sandbox has on the PATH.
- `which logq` says `/home/learner/.cargo/bin/logq`, and `logq --version` says `logq 0.1.0`, which is `env!("CARGO_PKG_VERSION")` from lesson 3 reading the manifest at compile time.
- Then the spec's own example, typed as a user would type it, by name and not by path: `logq -l warn -f json` over the sample log prints the two records at `warn` and above, as JSON, exactly as lesson 1's spec said it should.
- `cargo install --list` prints what is installed, by package: `logq v0.1.0`, the index it came from, and the one program it installed.
- `cargo install --locked` builds with the `Cargo.lock` inside the package instead of resolving dependencies afresh, which is the flag to reach for when a newer minor version of a dependency might not compile. Here it says the package is ignored because that version is already installed, and to use `--force` to override: `cargo install` will not quietly replace a version with itself.

## Done

```console runnable
$ cargo test -q 2>&1 | grep -E '^test result'
test result: ok. 17 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.03s
test result: ok. 10 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s
$ sy-lint /home/learner/lab/logq
ok
$ cargo doc -q --no-deps && ls target/doc/logq
all.html
filter
format
index.html
record
sidebar-items.js
$ wc -l src/*.rs tests/*.rs README.md Cargo.toml
  114 src/filter.rs
   69 src/format.rs
   11 src/lib.rs
  283 src/main.rs
  280 src/record.rs
  167 tests/cli.rs
   45 README.md
   23 Cargo.toml
  992 total
$ cat Cargo.toml
[package]
name = "logq"
version = "0.1.0"
edition = "2024"
rust-version = "1.90"
description = "Filters JSON lines logs by level, field and time, and prints them as text, json or a count"
license = "MIT OR Apache-2.0"
repository = "https://example.invalid/logq"
readme = "README.md"
keywords = ["log", "json", "jsonl", "cli", "filter"]
categories = ["command-line-utilities"]
exclude = ["*.jsonl"]
publish = ["sy"]

[dependencies]
clap = { version = "4.6.7", features = ["derive", "env"] }
serde_json = "1.0.152"

[profile.release]
lto = true
codegen-units = 1
panic = "abort"
strip = "symbols"
```

- 33 tests over four targets, all passing. Clippy with `-D warnings` and rustfmt clean over the tests as well. `cargo doc` writing `index.html` and a folder for each of the three modules.
- 992 lines: 474 of library, 283 of binary with its own tests, 167 of tests that run the command, 45 of README, 23 of manifest.
- Against lesson 1's spec: the five options and the levels above a level, the three formats and the environment variable behind them, standard input or any number of files, the three exit statuses, the two message shapes, a closed pipe that is quiet and a full disk that isn't. Each of those is a test, and the tests are what made the last three lessons possible to change.
- The tool is written, proved, documented, built small, packaged, published and installed. What's left of this module is its exam.

## Check yourself

```quiz
id: strip-took-the-most
question: "Of `lto = true` with `codegen-units = 1`, `panic = \"abort\"` and `strip = \"symbols\"`, which took the most bytes off the binary, and what were they?"
options:
  - text: "`lto` with `codegen-units = 1`, 350,008 bytes of code that inlining and dead-code removal could do without"
    correct: true
  - text: "`strip`, 179,192 bytes of symbol names"
    why: "That was the second largest, and it is names rather than code: the program does exactly as much after it."
  - text: "`panic = \"abort\"`, 29,472 bytes of unwinding tables"
    why: "The smallest of the three, and the only one that changes how the program behaves."
explain: "1,219,064 bytes to 660,392, and the order of the cuts isn't the order anyone guesses — which is the argument for measuring your own program."
```

```quiz
id: abort-gives-up
question: "What does `panic = \"abort\"` give up, besides the unwinding tables?"
options:
  - text: "Destructors on the way out of a panic, and any chance of catching one with `catch_unwind`"
    correct: true
  - text: "The panic message: an aborting program dies without printing anything"
    why: "The message is printed by the panic hook, before the abort. What's gone is the unwinding that would have followed it."
  - text: "Errors: a program that aborts can't return an exit status"
    why: "Errors in this tool never panic — they go through `Failure` and `ExitCode`. Only a panic aborts."
explain: "A panic in `logq` is a bug, not a condition to recover from, so there is nothing here that wanted to catch one."
```

```quiz
id: tests-kept-passing
question: "After `panic = \"abort\"` and `strip = \"symbols\"` went into `[profile.release]`, `cargo test` still ran 33 tests and passed. Why?"
options:
  - text: "Tests are built with the `test` profile, which inherits from `dev`, so nothing in `[profile.release]` reaches them"
    correct: true
  - text: "Cargo ignores `panic` and `strip` when a package has tests"
    why: "It ignores neither. The settings apply to the release build, which `cargo test` doesn't make."
  - text: "The tests don't panic, so an aborting profile makes no difference to them"
    why: "What the tests do has nothing to do with it: the reason they are unaffected is the profile they are built with."
explain: "`cargo test --release` is the command that would build the tests with those settings."
```

```quiz
id: exclude-is-about-the-package
question: "`exclude = [\"*.jsonl\"]` took `app.jsonl` out of `cargo package --list`. What happened to the file?"
options:
  - text: "Nothing: it's still in the folder, and `logq app.jsonl` still reads it"
    correct: true
  - text: "Cargo moved it out of the package folder into `target/package`"
    why: "`target/package` holds the archive and the copy Cargo builds to verify it. The folder you work in is untouched."
  - text: "It's ignored by the build too, so `cargo build` no longer sees it"
    why: "`exclude` is about what a publish sends. The build never cared about a `.jsonl` file either way."
explain: "`include` is the same idea from the other end: the only files to package, which is the safer key for a crate with a lot of scratch in its folder."
```

```quiz
id: install-builds-it
question: "`cargo install --registry sy logq` took 13 seconds and the words `release profile` went past. What did it do?"
options:
  - text: "It downloaded the `.crate` and built it from source, in release, with the `[profile.release]` the package carries"
    correct: true
  - text: "It downloaded the binary this lesson built and copied it to `~/.cargo/bin`"
    why: "A registry holds source, not binaries. The 13 seconds are the build, and the LTO in the manifest is why there were 13 of them."
  - text: "It built it with the default release profile, because a profile isn't published"
    why: "The profile table is part of `Cargo.toml`, and the manifest is in the package."
explain: "A profile in a dependency's manifest is ignored — but an installed tool is the root package, so its profile is the one in force."
```

```quiz
id: what-a-dry-run-proves
question: "`cargo publish --dry-run` ended with `warning: aborting upload due to dry run` and no complaint. What does that prove?"
options:
  - text: "That the package builds from the files it would send — not that a registry will accept it"
    correct: true
  - text: "That the metadata is complete, since Cargo checks it before packaging"
    why: "Cargo warns only when a manifest has none of description, license, documentation, homepage or repository. The registry is what enforces its own rules."
  - text: "That the version isn't taken yet on the registry"
    why: "A dry run does say so when it knows the registry — as a warning, which doesn't stop it."
explain: "The verification build is the valuable half: it compiles the unpacked archive, so a file left out of the package fails here instead of in someone's install."
```

## Your turn

```task
id: the-release-build
title: The build that goes out
goal: |
  `~/lab/logq` passes its 33 tests and has no release profile of its own. Give it the one a shipped tool wants, and prove what it did.

  - `[profile.release]` in `Cargo.toml`, with `lto`, `codegen-units`, `panic` and `strip` set: the whole program through LLVM at once, one codegen unit, a panic that aborts instead of unwinding, and no symbol table.
  - `cargo build --release`, and the binary still answers the spec: `-f count` over `~/lab/logq-spec/app.jsonl` is 6.
  - `file target/release/logq` says stripped, and `readelf -S` lists no `.symtab`.
  - `cargo test` still passes every test, because the release settings must not reach them.

  Measure as you go: `wc -c < target/release/logq` after each setting is what says whether it was worth a line.
hints:
  - "`[profile.release]` goes at the bottom of `Cargo.toml`, below `[dependencies]`: a profile is neither metadata nor a dependency."
  - "`lto = true` is fat link-time optimization, `codegen-units = 1` stops splitting the crate into parallel units, `panic = \"abort\"` drops the unwinding tables and `strip = \"symbols\"` drops the names."
  - "`readelf -S target/release/logq | grep symtab` prints nothing at all when the symbol table is gone — the `.shstrtab` line is the section names, which every binary keeps."
  - "Tests are built with the `test` profile, which inherits from `dev`, so none of this reaches them. `cargo test --release` is the command that would use the settings."
folder: /home/learner/lab/logq
setup: |
  @include shared/logq.sh
  logq_spec
  logq_lib
  logq_cli
  logq_codes
  logq_docs
  cd $L && cargo build -q --offline >/dev/null 2>&1
checks:
  - name: the four settings are in the release profile
    run: |
      cd /home/learner/lab/logq
      grep -c -E '^\[profile\.release\]$' Cargo.toml
      grep -c -E '^(lto|codegen-units|panic|strip) = ' Cargo.toml
    expect: |
      1
      4
  - name: the binary is stripped, and still right
    timeout: 300
    run: |
      cd /home/learner/lab/logq
      cargo build --release -q --offline
      file target/release/logq | grep -o 'not stripped\|stripped'
      readelf -S target/release/logq | grep -c ' \.symtab'
      ./target/release/logq -f count /home/learner/lab/logq-spec/app.jsonl
    expect: |
      stripped
      0
      6
  - name: the tests are untouched by the release settings
    timeout: 300
    run: |
      cd /home/learner/lab/logq
      cargo test -q --offline 2>/dev/null | grep -c -E '^test result: ok\.'
    expect: "4"
solution: |
  cd /home/learner/lab/logq
  cat >> Cargo.toml <<'TOML'

  [profile.release]
  lto = true
  codegen-units = 1
  panic = "abort"
  strip = "symbols"
  TOML
  cargo build --release
  wc -c < target/release/logq
  file target/release/logq
  readelf -S target/release/logq | grep -E 'symtab|strtab'
  ./target/release/logq -f count ~/lab/logq-spec/app.jsonl
  cargo test -q
```

```task
id: ready-to-publish
title: Ready to publish
goal: |
  `~/lab/logq` is a program; a registry needs a package. Say what the registry will show, and keep the lab's logs out of it.

  - The `[package]` metadata: `description`, `license` as an SPDX expression, `repository`, `readme`, `keywords` and `categories`, and `publish` set to the one registry this crate may go to, `sy`.
  - `exclude` so that no `.jsonl` file is packaged. `cargo package --list` is then ten files: the five sources of the library and the binary, the integration test, the README, the lock file and the two manifests.
  - `cargo publish --dry-run` packages it, builds the unpacked copy to verify it, and stops before the upload with nothing to report.

  Don't publish it: the dry run is the task. The lesson's own publish has taken the name already.
hints:
  - "`cargo package --list` prints exactly what a publish would send. Run it before the `exclude` and after."
  - "`license = \"MIT OR Apache-2.0\"` is the pair most Rust crates offer; the expression's names come from the SPDX list."
  - "`publish = [\"sy\"]` is the list of registries this crate is allowed on. With one name on it, `cargo publish` needs no `--registry` and can't reach crates.io."
  - "`exclude` takes glob patterns and leaves the files where they are: it is about the package, not the folder."
  - "A dry run needs no token. It ends with a warning that it aborted the upload, which is the line to look for."
folder: /home/learner/lab/logq
setup: |
  @include shared/logq.sh
  logq_spec
  logq_lib
  logq_cli
  logq_codes
  logq_docs
  cp /home/learner/lab/logq-spec/app.jsonl $L/
  cd $L && cargo build -q --offline >/dev/null 2>&1
checks:
  - name: the metadata a registry shows, and the registry it may go to
    run: |
      cd /home/learner/lab/logq
      grep -c -E '^(description|license|repository|readme|keywords|categories) = ' Cargo.toml
      grep -c -E '^publish = \["sy"\]$' Cargo.toml
    expect: |
      6
      1
  - name: ten files, and no logs among them
    timeout: 300
    run: |
      cd /home/learner/lab/logq
      cargo package --list 2>/dev/null > /var/tmp/logq-list
      wc -l < /var/tmp/logq-list
      grep -c jsonl /var/tmp/logq-list
      grep -c -x README.md /var/tmp/logq-list
    expect: |
      10
      0
      1
  - name: the dry run packages it, verifies it and stops
    timeout: 300
    run: |
      cd /home/learner/lab/logq
      cargo publish --dry-run > /var/tmp/logq-dry 2>&1
      grep -c -F 'aborting upload due to dry run' /var/tmp/logq-dry
      grep -c -E '^error' /var/tmp/logq-dry
    expect: |
      1
      0
solution: |
  cd /home/learner/lab/logq
  cat > Cargo.toml <<'TOML'
  [package]
  name = "logq"
  version = "0.1.0"
  edition = "2024"
  rust-version = "1.90"
  description = "Filters JSON lines logs by level, field and time, and prints them as text, json or a count"
  license = "MIT OR Apache-2.0"
  repository = "https://example.invalid/logq"
  readme = "README.md"
  keywords = ["log", "json", "jsonl", "cli", "filter"]
  categories = ["command-line-utilities"]
  exclude = ["*.jsonl"]
  publish = ["sy"]

  [dependencies]
  clap = { version = "4.6.7", features = ["derive", "env"] }
  serde_json = "1.0.152"
  TOML
  cargo package --list
  cargo publish --dry-run
```
