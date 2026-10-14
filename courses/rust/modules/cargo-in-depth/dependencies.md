---
id: dependencies
title: "Dependencies"
summary: "Every dependency in `Cargo.toml` says where a crate comes from and which versions of it will do. This lesson adds crates from the sandbox's own registry and resolves each kind of version requirement against its versions, yanked and pre-release ones among them. Then it depends on two major versions of one crate at once, on a package in a folder and on a git repository at a branch, tag or commit, adds dependencies only for tests, only for the build script and only for one platform, and replaces a dependency everywhere in the build with a fixed copy, with `[patch]`."
minutes: 50
objectives:
  - "Add dependencies from a registry with `cargo add`, and read the version requirement and the `Cargo.lock` entry it writes"
  - "Tell which versions caret, tilde, wildcard, comparison and exact requirements match, and why yanked and pre-release versions are left out"
  - "Depend on two major versions of a crate with `package`, on a path, and on a git repository at a branch, tag or commit"
  - "Put a dependency in `[dev-dependencies]`, `[build-dependencies]` or a `[target.'cfg(...)'.dependencies]` table, and say where each one can be used"
  - "Replace a dependency in the whole build with a local copy, with `[patch]`"
sources:
  - title: The Cargo Book, Specifying Dependencies
    url: https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html
  - title: The Cargo Book, Overriding Dependencies
    url: https://doc.rust-lang.org/cargo/reference/overriding-dependencies.html
  - title: The Cargo Book, cargo add
    url: https://doc.rust-lang.org/cargo/commands/cargo-add.html
resources:
  - title: The Cargo Book, Registries
    url: https://doc.rust-lang.org/cargo/reference/registries.html
    kind: reference
    note: "How `[registries]` in `.cargo/config.toml` names a registry other than crates.io, and how `registry = \"...\"` in a dependency uses it."
  - title: The Cargo Book, SemVer Compatibility
    url: https://doc.rust-lang.org/cargo/reference/semver.html
    kind: reference
    note: "Which changes to a crate are breaking, and so need a new major version, which a caret requirement never updates to."
---

## The sandbox's registry

A registry is where Cargo finds crates by name and version. crates.io is the default. The sandbox runs one more, `sy`, a small server on `127.0.0.1:3500` that holds a few crates made for this module. Cargo knows it from `~/.cargo/config.toml`:

```console runnable
$ cat /home/learner/.cargo/config.toml
[registries.sy]
index = "sparse+http://127.0.0.1:3500/index/"
$ cargo search --registry sy sy-
sy-brush = "1.0.0"      # Paints with sy-palette's colors, a fixture of the course's registry
sy-glow = "1.1.0"       # A fixture of the course's registry whose newer version needs a newer Rust
sy-palette = "2.0.0"    # Named colors, a fixture of the course's registry
sy-todo = "0.2.0"       # cargo todo: lists the TODO comments in a package, a fixture of the course's registry
note: to learn more about a package, run `cargo info <name>`
```

- `[registries.sy]` gives the registry its name, `sy`. A dependency with `registry = "sy"` comes from it, and `--registry sy` points a command at it.
- `index = "sparse+http://..."`: the index is the list of every crate's versions, which Cargo reads before it downloads anything. `sparse+` means Cargo fetches the index's files over HTTP, one per crate, only for the crates it needs. That's how it reads crates.io's index too.
- `cargo search` lists the crates whose names match, with each one's newest version. Their names start with `sy-` so they are never confused with crates.io's.

The sandbox starts `sy` with these crates, and a reset puts it back as it was. Lesson 7 publishes to it.

## Adding a dependency

A new package, `paint`, and `sy-palette`:

```console runnable
$ cargo new paint
    Creating binary (application) `paint` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add sy-palette --registry sy
    Updating `sy` index
      Adding sy-palette v2.0.0 to dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
$ cat Cargo.toml
[package]
name = "paint"
version = "0.1.0"
edition = "2024"

[dependencies]
sy-palette = { version = "2.0.0", registry = "sy" }
$ cat src/main.rs
fn main() {
    println!("sy-palette {}", sy_palette::VERSION);
    println!("red is {:?}", sy_palette::hex("red"));
}
$ cargo run
   Compiling sy-palette v2.0.0 (registry `sy`)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/paint`
sy-palette 2.0.0
red is Some(16711680)
$ grep -B1 -A3 'name = "sy-palette"' Cargo.lock
[[package]]
name = "sy-palette"
version = "2.0.0"
source = "sparse+http://127.0.0.1:3500/index/"
checksum = "2e08e37b0ad3235cd02f61b08497ea66f8065de03649711d9b5721b22252a551"
```

- `cargo add sy-palette --registry sy` picked the newest version, `2.0.0`, and wrote a line in `[dependencies]`: `version = "2.0.0"` is the version requirement, and `registry = "sy"` the registry. Without `registry`, the crate would come from crates.io.
- The crate is `sy_palette` in the code: Rust names can't have `-`, so Cargo turns it into `_`.
- `Some(16711680)` is `0xff0000`: sy-palette 2's `hex` gives a color as a number.
- `Locking 1 package`: Cargo chose the exact version and wrote it to `Cargo.lock`, with the registry's index as its `source` and a `checksum`, the SHA-256 of the downloaded `.crate` file. Cargo checks every download against it, and the next build uses the same version. Lesson 3 is about the lock file.

## The versions sy has

The index file for `sy-palette`, the line for each version cut down to its version number, and to `"yanked":true` where it's yanked:

```console runnable
$ curl -s http://127.0.0.1:3500/index/sy/-p/sy-palette | grep -o '"vers":"[^"]*"\|"yanked":true'
"vers":"0.1.0"
"vers":"0.1.1"
"vers":"0.2.0"
"vers":"1.0.0"
"vers":"1.0.1"
"vers":"1.1.0"
"vers":"1.1.1"
"yanked":true
"vers":"2.0.0"
"vers":"2.1.0-beta.1"
```

Versions in 0.1, 0.2, 1.0 and 1.1, then `2.0.0`. `1.1.1` is yanked: its author marked it as not to be used, and Cargo leaves it out from now on. `2.1.0-beta.1` is a pre-release: a version with a `-` and a label after the three numbers.

## Version requirements

The Cargo Book: "The version string "0.1.12" is called a version requirement. It specifies a range of versions that can be selected from when resolving dependencies." Cargo picks the newest version in the range. Each requirement, in turn, with `Cargo.lock` deleted first so that Cargo picks again:

```console runnable
$ for r in '1.0.0' '1.1' '1' '0.1' '0.1.0' '~1.0' '1.*' '=1.0.0' '>=0.2, <1.1' '*'; do rm Cargo.lock; cargo add -q "sy-palette@$r" --registry sy; echo "$r: $(cargo tree -q --depth 1 | grep -o 'sy-palette v.*')"; done
1.0.0: sy-palette v1.1.0 (registry `sy`)
1.1: sy-palette v1.1.0 (registry `sy`)
1: sy-palette v1.1.0 (registry `sy`)
0.1: sy-palette v0.1.1 (registry `sy`)
0.1.0: sy-palette v0.1.1 (registry `sy`)
~1.0: sy-palette v1.0.1 (registry `sy`)
1.*: sy-palette v1.1.0 (registry `sy`)
=1.0.0: sy-palette v1.0.0 (registry `sy`)
>=0.2, <1.1: sy-palette v1.0.1 (registry `sy`)
*: sy-palette v2.0.0 (registry `sy`)
```

- `cargo add -q "sy-palette@$r"` writes `version = "$r"`. `cargo tree --depth 1` prints the package and its direct dependencies with their versions, and `grep -o` keeps the `sy-palette` one.
- `1.0.0`, `1.1` and `1` are caret requirements, Cargo's default, the same as `^1.0.0`. Each one means at least that version, and below the next major version: `>=1.0.0, <2.0.0`. All three got `1.1.0`, the newest 1.x but for the yanked `1.1.1`.
- `0.1` and `0.1.0` got `0.1.1`, not `0.2.0`. "Versions are considered compatible if their left-most non-zero major/minor/patch component is the same." Below 1.0, the minor number is the breaking one: `0.1` means `>=0.1.0, <0.2.0`.
- `~1.0` got `1.0.1`. A tilde requirement allows patch updates only: `>=1.0.0, <1.1.0`.
- `1.*` got `1.1.0`: a wildcard allows any number where the `*` is.
- `=1.0.0` got exactly `1.0.0`.
- `>=0.2, <1.1` got `1.0.1`: comparisons, and every requirement in a list separated by commas has to hold.
- `*` got `2.0.0`, the newest version, but not `2.1.0-beta.1`.

```diagram version-choice
The newest version in each requirement's range, without the yanked one and the pre-release.
```

A caret requirement is the one to write. The Cargo Book recommends: "When in doubt, use the default version requirement operator." It warns against an upper bound below the next major version in a library: "avoid ">=2.0, <2.4", "2.0.*", or ~2.0), as other packages in the dependency tree may require a newer version, leading to an unresolvable error".

## When no version matches

The requirement written in `Cargo.toml` by hand, with `sed`, and three that match nothing:

```console runnable
$ sed -i 's/^sy-palette = .*/sy-palette = { version = "<1.1, ^1.1", registry = "sy" }/' Cargo.toml
$ cargo build
    Updating `sy` index
error: failed to select a version for the requirement `sy-palette = "<1.1, ^1.1"`
candidate versions found which didn't match: 2.1.0-beta.1, 2.0.0, 1.1.0, ...
location searched: `sy` index
required by package `paint v0.1.0 (/home/learner/lab/paint)`
help: if you are looking for the prerelease package it needs to be specified explicitly
    sy-palette = { version = "2.1.0-beta.1" }
$ sed -i '/^sy-palette/s/version = "[^"]*"/version = "=1.1.1"/' Cargo.toml
$ cargo build
    Updating `sy` index
error: failed to select a version for the requirement `sy-palette = "=1.1.1"`
  version 1.1.1 is yanked
location searched: `sy` index
required by package `paint v0.1.0 (/home/learner/lab/paint)`
$ sed -i '/^sy-palette/s/version = "[^"]*"/version = "2.1"/' Cargo.toml
$ cargo build
    Updating `sy` index
error: failed to select a version for the requirement `sy-palette = "^2.1"`
candidate versions found which didn't match: 2.1.0-beta.1, 2.0.0, 1.1.0, ...
location searched: `sy` index
required by package `paint v0.1.0 (/home/learner/lab/paint)`
help: if you are looking for the prerelease package it needs to be specified explicitly
    sy-palette = { version = "2.1.0-beta.1" }
```

- `<1.1, ^1.1`: no version is both below 1.1 and at least 1.1. Cargo lists the `candidate versions found which didn't match`, newest first, and the package that asked.
- `=1.1.1`: `version 1.1.1 is yanked`. The resolver "will ignore all yanked releases unless they already exist in the Cargo.lock file or are explicitly requested by the --precise flag of cargo update." A package whose `Cargo.lock` already had 1.1.1 would go on building with it: yanking stops new users, without breaking old ones.
- `2.1` is printed as `^2.1`: the caret is the default. The only 2.1 is `2.1.0-beta.1`, and "Version requirements exclude pre-release versions, such as 1.0.0-alpha, unless specifically asked for." The `help` gives the requirement that asks for it.

The `help` about the pre-release is in the first error too: Cargo adds it whenever there is one.

## Asking for a pre-release

```console runnable
$ sed -i '/^sy-palette/s/version = "[^"]*"/version = "2.1.0-beta.1"/' Cargo.toml
$ cargo run
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
    Updating sy-palette v2.0.0 (registry `sy`) -> v2.1.0-beta.1
   Compiling sy-palette v2.1.0-beta.1 (registry `sy`)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/paint`
sy-palette 2.1.0-beta.1
red is Some(16711680)
```

`Updating sy-palette v2.0.0 (registry `sy`) -> v2.1.0-beta.1`: `cargo run` found the lock file's version no longer matched the requirement, chose again and printed what changed, before building. The Cargo Book: "It is recommended to not use pre-release dependencies in a library if your library is not also a pre-release."

## A new major version breaks code

Back to 1.x:

```console runnable
$ cargo add sy-palette@1 --registry sy
    Updating `sy` index
      Adding sy-palette v1 to dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
 Downgrading sy-palette v2.1.0-beta.1 (registry `sy`) -> v1.1.0 (available: v2.0.0)
$ cargo run
   Compiling sy-palette v1.1.0 (registry `sy`)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/paint`
sy-palette 1.1.0
red is Some("#ff0000")
$ cat src/main.rs
fn main() {
    let red: &str = sy_palette::hex("red").unwrap();
    println!("red is {red}");
}
$ cargo run
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/paint`
red is #ff0000
```

- `Downgrading ... -> v1.1.0 (available: v2.0.0)`: a newer version exists, outside the requirement.
- `Some("#ff0000")`: 1.x's `hex` gives a string. The code that relies on it, `let red: &str`, builds and runs.

And to 2.x:

```console runnable
$ cargo add sy-palette@2 --registry sy
    Updating `sy` index
      Adding sy-palette v2 to dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
    Updating sy-palette v1.1.0 (registry `sy`) -> v2.0.0
$ cargo build
   Compiling paint v0.1.0 (/home/learner/lab/paint)
error[E0308]: mismatched types
 --> src/main.rs:2:21
  |
2 |     let red: &str = sy_palette::hex("red").unwrap();
  |              ----   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected `&str`, found `u32`
  |              |
  |              expected due to this

For more information about this error, try `rustc --explain E0308`.
error: could not compile `paint` (bin "paint") due to 1 previous error
```

`expected `&str`, found `u32``: the same call returns another type. That's what a new major version announces, and why a caret requirement never moves to one by itself.

## Two versions of one crate

Code can use both. A dependency's key in `Cargo.toml` is the name the code uses, and `package` names the crate, so one crate can be there twice under two names:

```console runnable
$ cargo add sy-palette@1 --registry sy --rename palette1
    Updating `sy` index
      Adding sy-palette v1 to dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v1.1.0 (registry `sy`) (available: v2.0.0)
$ cat Cargo.toml
[package]
name = "paint"
version = "0.1.0"
edition = "2024"

[dependencies]
palette1 = { version = "1", registry = "sy", package = "sy-palette" }
sy-palette = { version = "2", registry = "sy" }
$ cat src/main.rs
fn main() {
    let old: &str = palette1::hex("red").unwrap();
    let new: u32 = sy_palette::hex("red").unwrap();
    println!("{old} in sy-palette {}, {new:#08x} in sy-palette {}", palette1::VERSION, sy_palette::VERSION);
}
$ cargo run
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/paint`
#ff0000 in sy-palette 1.1.0, 0xff0000 in sy-palette 2.0.0
$ cargo tree
paint v0.1.0 (/home/learner/lab/paint)
├── sy-palette v1.1.0 (registry `sy`)
└── sy-palette v2.0.0 (registry `sy`)
$ grep -A1 'name = "sy-palette"' Cargo.lock
name = "sy-palette"
version = "1.1.0"
--
name = "sy-palette"
version = "2.0.0"
$ cargo remove palette1
    Removing palette1 from dependencies
```

- `cargo add ... --rename palette1` wrote `palette1 = { version = "1", registry = "sy", package = "sy-palette" }`. The Cargo Book lists what renaming is for: "Avoid the need to use foo as bar in Rust source", "Depend on multiple versions of a crate" and "Depend on crates with the same name from different registries."
- `palette1::hex` returned 1.x's string, and `sy_palette::hex` 2.x's number.
- `cargo tree` shows both versions, and `Cargo.lock` has a `[[package]]` for each. Two versions in one build are possible only when they aren't compatible. Cargo "will unify dependency versions if they are SemVer compatible according to the Caret version requirements. If two compatible versions cannot be unified because of conflicting version requirements, Cargo will error."
- To the compiler they're two crates: "the types and items are considered different by the Rust compiler, even if they have the same name." A `palette1` type can't be passed where a `sy_palette` one is expected.
- `cargo remove palette1` deletes the line again.

## Path dependencies

A dependency can be a package in a folder. A library, `shades`, next to `paint`:

```console runnable
$ cargo new --lib shades
    Creating library `shades` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat shades/src/lib.rs
/// A darker shade of a color, as 0xRRGGBB.
pub fn darker(color: u32) -> u32 {
    (color >> 1) & 0x7f7f7f
}
$ cargo add --path ../shades
      Adding shades (local) to dependencies
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding shades v0.1.0 (/home/learner/lab/shades)
$ cat Cargo.toml
[package]
name = "paint"
version = "0.1.0"
edition = "2024"

[dependencies]
shades = { version = "0.1.0", path = "../shades" }
sy-palette = { version = "2", registry = "sy" }
$ cat src/main.rs
fn main() {
    let red = sy_palette::hex("red").unwrap();
    println!("red {red:#08x}, darker {:#08x}", shades::darker(red));
}
$ cargo run
   Compiling shades v0.1.0 (/home/learner/lab/shades)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/paint`
red 0xff0000, darker 0x7f0000
$ grep -A2 'name = "shades"' Cargo.lock
name = "shades"
version = "0.1.0"

$ sed -i 's/(color >> 1) \& 0x7f7f7f/(color >> 2) \& 0x3f3f3f/' ../shades/src/lib.rs && cat ../shades/src/lib.rs
/// A darker shade of a color, as 0xRRGGBB.
pub fn darker(color: u32) -> u32 {
    (color >> 2) & 0x3f3f3f
}
$ cargo run
   Compiling shades v0.1.0 (/home/learner/lab/shades)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/paint`
red 0xff0000, darker 0x3f0000
```

- `cargo add --path ../shades` wrote `shades = { version = "0.1.0", path = "../shades" }`: the path, relative to `Cargo.toml`, and the version the folder has now.
- `Adding shades (local)`, and `Cargo.lock` has only its `name` and `version`, without a `source` or `checksum`: the folder is the source, and it can change.
- `Compiling shades v0.1.0 (/home/learner/lab/shades)`. Cargo checks a path dependency's files on every build like the package's own: after `sed` changed `darker`, `cargo run` compiled both again, and printed `0x3f0000`.

The version next to the path:

```console runnable
$ sed -i 's|^shades = .*|shades = { path = "../shades", version = "0.2" }|' Cargo.toml
$ cargo build
error: failed to select a version for the requirement `shades = "^0.2"`
candidate versions found which didn't match: 0.1.0
location searched: /home/learner/lab/shades
required by package `paint v0.1.0 (/home/learner/lab/paint)`
$ sed -i 's|^shades = .*|shades = { path = "../shades", version = "0.1" }|' Cargo.toml
$ cargo build
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
```

- With `version = "0.2"`, the build stopped: `candidate versions found which didn't match: 0.1.0` and `location searched: /home/learner/lab/shades`.
- The Cargo Book: "The git or path dependency will be used locally (in which case the version is checked against the local copy), and when published to a registry like crates.io, it will use the registry version." The version is what makes the package publishable: "Crates that use dependencies specified with only a path are not permitted on crates.io."

## Git dependencies

A dependency can come from a git repository. `tint` is a library in a repository of its own, with a tag `v0.1.0`. The sandbox's git has no name and email to put in commits yet, so `git config --global` sets them first:

```console runnable
$ cargo new --lib tint
    Creating library `tint` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
/// The name of a tint of a color.
pub fn tint(color: &str) -> String {
    format!("light {color}")
}
$ git config --global user.name Learner
$ git config --global user.email learner@example.com
$ git add . && git commit -q -m 'tint 0.1.0' && git tag v0.1.0 && git log --oneline
e81807e tint 0.1.0
$ cargo add --git file:///home/learner/lab/tint
    Updating git repository `file:///home/learner/lab/tint`
    Updating git repository `file:///home/learner/lab/tint`
      Adding tint (git) to dependencies
    Updating git repository `file:///home/learner/lab/tint`
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding tint v0.1.0 (file:///home/learner/lab/tint#e81807eb)
$ grep '^tint' Cargo.toml
tint = { git = "file:///home/learner/lab/tint", version = "0.1.0" }
$ cat src/main.rs
fn main() {
    println!("{}", tint::tint("red"));
}
$ cargo run
   Compiling tint v0.1.0 (file:///home/learner/lab/tint#e81807eb)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/paint`
light red
$ grep -A2 'name = "tint"' Cargo.lock
name = "tint"
version = "0.1.0"
source = "git+file:///home/learner/lab/tint#e81807eb443f409d6bebe98a27792e3fe521d3d0"
$ ls ~/.cargo/git/checkouts/
tint-88aa8d5297c4e561
```

- `cargo add --git file:///home/learner/lab/tint`: the repository's URL. `file://` is a repository on this machine. Usually it's `https://`, the URL you'd clone.
- `tint = { git = "...", version = "0.1.0" }`. Cargo cloned the repository, found the package in it, and took the version from its `Cargo.toml`.
- `Cargo.lock` has `source = "git+file:///home/learner/lab/tint#` and the commit's full hash: the exact commit the build uses. Cargo keeps a clone of the repository in `~/.cargo/git/db`, and a checkout of each commit it uses in `~/.cargo/git/checkouts`.

A new commit in `tint`:

```console runnable
$ sed -i 's/light/pale/' src/lib.rs && git commit -q -am 'pale tints' && git log --oneline
9af290d pale tints
e81807e tint 0.1.0
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/paint`
light red
$ cargo update tint
    Updating git repository `file:///home/learner/lab/tint`
     Locking 1 package to highest Rust 1.99.0 compatible version
    Updating tint v0.1.0 (file:///home/learner/lab/tint#e81807eb) -> #9af290d5
$ cargo run
   Compiling tint v0.1.0 (file:///home/learner/lab/tint#9af290d5)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/paint`
pale red
$ grep -A2 'name = "tint"' Cargo.lock
name = "tint"
version = "0.1.0"
source = "git+file:///home/learner/lab/tint#9af290d5aec386adee0dac399beacc24e8ca96e4"
```

- `cargo run` still printed `light red`, without compiling anything: "Cargo locks the commits of git dependencies in Cargo.lock file at the time of their addition and checks for updates only when you run cargo update command."
- `cargo update tint` fetched the repository and moved the lock to the new commit: `Updating tint v0.1.0 (...#...) -> #...`. Then `pale red`.

Which commit, by tag or by commit:

```console runnable
$ cargo add --git file:///home/learner/lab/tint --tag v0.1.0
    Updating git repository `file:///home/learner/lab/tint`
    Updating git repository `file:///home/learner/lab/tint`
      Adding tint (git) to dependencies
    Updating git repository `file:///home/learner/lab/tint`
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding tint v0.1.0 (file:///home/learner/lab/tint?tag=v0.1.0#e81807eb)
$ grep '^tint' Cargo.toml
tint = { git = "file:///home/learner/lab/tint", version = "0.1.0", tag = "v0.1.0" }
$ cargo run
   Compiling tint v0.1.0 (file:///home/learner/lab/tint?tag=v0.1.0#e81807eb)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/paint`
light red
$ grep -A2 'name = "tint"' Cargo.lock
name = "tint"
version = "0.1.0"
source = "git+file:///home/learner/lab/tint?tag=v0.1.0#e81807eb443f409d6bebe98a27792e3fe521d3d0"
$ cargo add --git file:///home/learner/lab/tint --rev $(git -C ../tint rev-parse --short HEAD) && grep '^tint' Cargo.toml
    Updating git repository `file:///home/learner/lab/tint`
    Updating git repository `file:///home/learner/lab/tint`
      Adding tint (git) to dependencies
    Updating git repository `file:///home/learner/lab/tint`
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding tint v0.1.0 (file:///home/learner/lab/tint?rev=9af290d#9af290d5)
tint = { git = "file:///home/learner/lab/tint", version = "0.1.0", rev = "9af290d" }
$ cargo run
   Compiling tint v0.1.0 (file:///home/learner/lab/tint?rev=9af290d#9af290d5)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/paint`
pale red
$ cargo remove tint
    Removing tint from dependencies
```

- `--tag v0.1.0` added `tag = "v0.1.0"`, and the lock's source got `?tag=v0.1.0`: the build is back on the tagged commit, `light red`. A tag stays on its commit, so `cargo update` has nothing to move.
- `--rev` takes a commit's hash: `rev = "..."`. "Anything that is not a branch or a tag falls under rev key."
- `--branch next` would write `branch = "next"`: the latest commit on `next`, as of the last `cargo update`. Without any of the three, it's the latest commit on the default branch.

## Dev-dependencies

Dependencies for the tests only go in `[dev-dependencies]`. `tempfile`, from crates.io, makes temporary folders that delete themselves, and the tests of a `save` function use it:

```console runnable
$ cargo add --dev tempfile
    Updating crates.io index
      Adding tempfile v3.27.0 to dev-dependencies
             Features:
             + getrandom
             - nightly
    Updating crates.io index
     Locking 13 packages to highest Rust 1.99.0 compatible versions
      Adding bitflags v2.13.2
      Adding cfg-if v1.0.5
      Adding errno v0.3.14
      Adding fastrand v2.5.0
      Adding getrandom v0.4.3
      Adding libc v0.2.190
      Adding linux-raw-sys v0.12.1
      Adding once_cell v1.21.4
      Adding r-efi v6.0.0
      Adding rustix v1.1.5
      Adding tempfile v3.27.0
      Adding windows-link v0.2.1
      Adding windows-sys v0.61.2
$ sed -n '/^\[dev-dependencies\]/,$p' Cargo.toml
[dev-dependencies]
tempfile = "3.27.0"
$ cat src/main.rs
use std::{fs, path::Path};

fn save(path: &Path, color: u32) {
    fs::write(path, format!("{color:#08x}\n")).unwrap();
}

fn main() {
    save(Path::new("red.txt"), sy_palette::hex("red").unwrap());
    print!("{}", fs::read_to_string("red.txt").unwrap());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saves_the_code() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("c.txt");
        save(&path, 0x00ff00);
        assert_eq!(fs::read_to_string(&path).unwrap(), "0x00ff00\n");
    }
}
$ cargo build
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
$ cargo test
   Compiling libc v0.2.190
   Compiling rustix v1.1.5
   Compiling getrandom v0.4.3
   Compiling linux-raw-sys v0.12.1
   Compiling bitflags v2.13.2
   Compiling cfg-if v1.0.5
   Compiling once_cell v1.21.4
   Compiling fastrand v2.5.0
   Compiling tempfile v3.27.0
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.95s
     Running unittests src/main.rs (target/debug/deps/paint-ce89b91205303f65)

running 1 test
test tests::saves_the_code ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo tree --depth 1
paint v0.1.0 (/home/learner/lab/paint)
├── shades v0.1.0 (/home/learner/lab/shades)
└── sy-palette v2.0.0 (registry `sy`)
[dev-dependencies]
└── tempfile v3.27.0
$ cargo tree --depth 1 -e normal
paint v0.1.0 (/home/learner/lab/paint)
├── shades v0.1.0 (/home/learner/lab/shades)
└── sy-palette v2.0.0 (registry `sy`)
```

- `cargo add --dev` wrote `[dev-dependencies]` and `tempfile = "3.27.0"`.
- `cargo build` compiled only `paint`. `cargo test` compiled `tempfile` and its dependencies first: "Dev-dependencies are not used when compiling a package for building, but are used for compiling tests, examples, and benchmarks."
- `cargo tree` shows them under `[dev-dependencies]`, and `-e normal` leaves them out. "These dependencies are not propagated to other packages which depend on this package": a package that depends on `paint` doesn't get `tempfile`.
- `Locking 13 packages`, and `cargo test` compiled 9 of them. `Cargo.lock` lists packages this build doesn't use, like `windows-sys`, which is for Windows. The section after next shows why.

`tempfile` in `main`:

```console runnable
$ sed -i 's/^fn main() {/fn main() {\n    let _dir = tempfile::tempdir();/' src/main.rs
$ cargo build
   Compiling paint v0.1.0 (/home/learner/lab/paint)
error[E0433]: cannot find module or crate `tempfile` in this scope
 --> src/main.rs:8:16
  |
8 |     let _dir = tempfile::tempdir();
  |                ^^^^^^^^ use of unresolved module or unlinked crate `tempfile`
  |
  = help: if you wanted to use a crate named `tempfile`, use `cargo add tempfile` to add it to your `Cargo.toml`

For more information about this error, try `rustc --explain E0433`.
error: could not compile `paint` (bin "paint") due to 1 previous error
$ sed -i '/let _dir = tempfile/d' src/main.rs
```

`use of unresolved module or unlinked crate `tempfile``: the program is compiled without dev-dependencies. The `help` suggests `cargo add tempfile`, which would make it a normal dependency.

## Build dependencies

A build script, `build.rs`, is Rust that Cargo compiles and runs before it compiles the package. Lesson 6 is about build scripts. Its dependencies are `[build-dependencies]`, and they're separate from the package's:

```console runnable
$ cargo add --build sy-palette@1 --registry sy
    Updating `sy` index
      Adding sy-palette v1 to build-dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v1.1.0 (registry `sy`) (available: v2.0.0)
$ sed -n '/^\[build-dependencies\]/,$p' Cargo.toml
[build-dependencies]
sy-palette = { version = "1", registry = "sy" }
$ cat build.rs
fn main() {
    // the build script's own sy-palette, 1.x, whose hex gives a string
    println!("cargo::rustc-env=RED_HEX={}", sy_palette::hex("red").unwrap());
}
$ cat src/main.rs
fn main() {
    println!("1.x said {}, the package's own sy-palette {} says {:#08x}", env!("RED_HEX"), sy_palette::VERSION, sy_palette::hex("red").unwrap());
}
$ cargo run
   Compiling sy-palette v1.1.0 (registry `sy`)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/paint`
1.x said #ff0000, the package's own sy-palette 2.0.0 says 0xff0000
$ cargo tree --depth 1
paint v0.1.0 (/home/learner/lab/paint)
├── shades v0.1.0 (/home/learner/lab/shades)
└── sy-palette v2.0.0 (registry `sy`)
[build-dependencies]
└── sy-palette v1.1.0 (registry `sy`)
[dev-dependencies]
└── tempfile v3.27.0
$ rm build.rs && cargo remove --build sy-palette
    Removing sy-palette from build-dependencies
```

- The build script uses `sy-palette` 1.x, while the package uses 2.x. `cargo::rustc-env=RED_HEX=...` sets an environment variable for the package's compilation, and `env!` reads it.
- `Compiling sy-palette v1.1.0`: the build script's own. "The build script does not have access to the dependencies listed in the dependencies or dev-dependencies section. Build dependencies will likewise not be available to the package itself unless listed under the dependencies section as well."
- `cargo tree` has a `[build-dependencies]` section.

## Platform-specific dependencies

A dependency can be for some systems only. `rustc --print=cfg` prints the `cfg` values of the system it compiles for:

```console runnable
$ rustc --print=cfg | grep -E '^(unix|windows|target_family|target_os|target_arch)'
target_arch="aarch64"
target_family="unix"
target_os="linux"
unix
$ cargo add libc --target 'cfg(unix)'
    Updating crates.io index
      Adding libc v0.2.190 to dependencies for target `cfg(unix)`
             Features:
             + std
             - align
             - const-extern-fn
             - extra_traits
             - rustc-dep-of-std
             - rustc-std-workspace-core
             - use_std
$ cargo add sy-glow --registry sy --target 'cfg(windows)'
    Updating `sy` index
warning: ignoring sy-glow@1.1.0 (which requires rustc 1.120) as it is incompatible with rustc 1.99.0
      Adding sy-glow v1.0.0 to dependencies for target `cfg(windows)`
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-glow v1.0.0 (registry `sy`) (available: v1.1.0, requires Rust 1.120)
$ sed -n '/^\[target/,$p' Cargo.toml
[target."cfg(unix)".dependencies]
libc = "0.2.190"

[target."cfg(windows)".dependencies]
sy-glow = { version = "1.0.0", registry = "sy" }
$ cat src/main.rs
fn main() {
    #[cfg(unix)]
    println!("process {}", unsafe { libc::getpid() } > 0);
    #[cfg(windows)]
    println!("glow {}", sy_glow::VERSION);
}
$ cargo run
   Compiling libc v0.2.190
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.41s
     Running `target/debug/paint`
process true
$ cargo tree --depth 1
paint v0.1.0 (/home/learner/lab/paint)
├── libc v0.2.190
├── shades v0.1.0 (/home/learner/lab/shades)
└── sy-palette v2.0.0 (registry `sy`)
[dev-dependencies]
└── tempfile v3.27.0
$ cargo tree --depth 1 --target all
paint v0.1.0 (/home/learner/lab/paint)
├── libc v0.2.190
├── shades v0.1.0 (/home/learner/lab/shades)
├── sy-glow v1.0.0 (registry `sy`)
└── sy-palette v2.0.0 (registry `sy`)
[dev-dependencies]
└── tempfile v3.27.0
$ grep -c 'name = "sy-glow"' Cargo.lock
1
$ cargo remove libc --target 'cfg(unix)' && cargo remove sy-glow --target 'cfg(windows)'
    Removing libc from dependencies for target `cfg(unix)`
    Removing sy-glow from dependencies for target `cfg(windows)`
```

- `unix`, `target_os="linux"` and `target_family="unix"`. The sandbox is `aarch64`. On an Intel or AMD machine, it says `x86_64`.
- `--target 'cfg(unix)'` wrote a `[target."cfg(unix)".dependencies]` table. The quotes keep the shell from reading the parentheses. Cargo's `cfg(...)` is Rust's: "the syntax here supports the not, any, and all operators to combine various cfg name/value pairs."
- `sy-glow` went in `[target."cfg(windows)".dependencies]`. `cargo add` skipped `sy-glow` 1.1.0 because it needs a newer Rust than 1.99.0, and took 1.0.0. Lesson 3 comes back to it.
- `#[cfg(unix)]` and `#[cfg(windows)]` in the code match: each statement compiles only where its dependency is there. Here, `process true`, and `sy-glow` wasn't compiled.
- `cargo tree` leaves `sy-glow` out. `--target all` shows the dependencies of every platform.
- `Cargo.lock` has `sy-glow` anyway: one lock file serves every platform, so a Windows build of this package gets the same versions.

## Patching a dependency

sy-palette 1.x has no yellow. To try a fix in a dependency, without waiting for its author to publish one, `[patch]` puts a local copy in its place. Cargo unpacks each crate it downloads in `~/.cargo/registry/src/`, in a folder named after the registry:

```console runnable
$ cargo add sy-palette@1 --registry sy
    Updating `sy` index
      Adding sy-palette v1 to dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
 Downgrading sy-palette v2.0.0 (registry `sy`) -> v1.1.0 (available: v2.0.0)
$ cat src/main.rs
fn main() {
    println!("sy-palette {}", sy_palette::VERSION);
    for name in ["red", "yellow"] {
        println!("{name} is {:?}", sy_palette::hex(name));
    }
}
$ cargo run
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/paint`
sy-palette 1.1.0
red is Some("#ff0000")
yellow is None
$ cp -r ~/.cargo/registry/src/127.0.0.1-*/sy-palette-1.1.0 ../palette-fix && ls ../palette-fix
Cargo.toml
src
$ sed -i 's|"blue" => Some("#0000ff"),|&\n        "yellow" => Some("#ffff00"),|' ../palette-fix/src/lib.rs && grep -n yellow ../palette-fix/src/lib.rs
12:        "yellow" => Some("#ffff00"),
$ printf '\n[patch.sy]\nsy-palette = { path = "../palette-fix" }\n' >> Cargo.toml && tail -4 Cargo.toml
tempfile = "3.27.0"

[patch.sy]
sy-palette = { path = "../palette-fix" }
$ cargo run
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v1.1.0 (/home/learner/lab/palette-fix)
   Compiling sy-palette v1.1.0 (/home/learner/lab/palette-fix)
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/paint`
sy-palette 1.1.0
red is Some("#ff0000")
yellow is Some("#ffff00")
$ cargo tree
paint v0.1.0 (/home/learner/lab/paint)
├── shades v0.1.0 (/home/learner/lab/shades)
└── sy-palette v1.1.0 (/home/learner/lab/palette-fix)
[dev-dependencies]
└── tempfile v3.27.0
    ├── fastrand v2.5.0
    ├── getrandom v0.4.3
    │   ├── cfg-if v1.0.5
    │   └── libc v0.2.190
    ├── once_cell v1.21.4
    └── rustix v1.1.5
        ├── bitflags v2.13.2
        └── linux-raw-sys v0.12.1
$ grep -A2 'name = "sy-palette"' Cargo.lock
name = "sy-palette"
version = "1.1.0"
```

- `cp -r` copied sy-palette 1.1.0 to `../palette-fix`, and `sed` added a line for yellow.
- `[patch.sy]` patches the registry named `sy`. For crates.io, it's `[patch.crates-io]`. The table under it is like `[dependencies]`: here, a path.
- `Adding sy-palette v1.1.0 (/home/learner/lab/palette-fix)`, then `yellow is Some("#ffff00")`. For crates.io the Cargo Book puts it like this: "it’ll load the dependency at ../path/to/uuid and then whenever crates.io is queried for versions of uuid it’ll also return the local version." The copy is a version of `sy-palette` like the registry's, and it won: the build has one 1.1.0, the copy.
- `[patch]` applies to the whole build, so a dependency of a dependency gets the copy too: "Remember that [patch] is applicable transitively but can only be defined at the top level".

The copy's version decides whether it matches:

```console runnable
$ cargo add sy-palette@2 --registry sy && cargo build
    Updating `sy` index
      Adding sy-palette v2 to dependencies
    Updating `sy` index
warning: patch `sy-palette v1.1.0 (/home/learner/lab/palette-fix)` was not used in the crate graph
help: Check that the patched package version and available features are compatible
      with the dependency requirements. If the patch has a different version from
      what is locked in the Cargo.lock file, run `cargo update` to use the new
      version. This may also occur with an optional dependency that is not enabled.
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v2.0.0 (registry `sy`)
warning: patch `sy-palette v1.1.0 (/home/learner/lab/palette-fix)` was not used in the crate graph
help: Check that the patched package version and available features are compatible
      with the dependency requirements. If the patch has a different version from
      what is locked in the Cargo.lock file, run `cargo update` to use the new
      version. This may also occur with an optional dependency that is not enabled.
   Compiling paint v0.1.0 (/home/learner/lab/paint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
```

`patch ... was not used in the crate graph`: `paint` now asks for `2`, and the copy is 1.1.0. "This means that the version number of the local checkout is significant and will affect whether the patch is used."

## Check yourself

```quiz
id: caret-zero
question: "A crate has the versions 0.3.0, 0.3.4 and 0.4.1. Which does `version = \"0.3\"` get?"
options:
  - text: "0.3.4"
    correct: true
  - text: "0.4.1, the newest compatible one"
    why: "Below 1.0, the minor number is the breaking one: `0.3` means `>=0.3.0, <0.4.0`. `0.1` got `0.1.1`, not `0.2.0`."
  - text: "0.3.0, exactly"
    why: "That's `=0.3.0`. A requirement without an operator is a caret requirement, a range, and Cargo picks the newest version in it."
explain: "\"Versions are considered compatible if their left-most non-zero major/minor/patch component is the same.\""
```

```quiz
id: tilde-range
question: "Which versions does `~1.4` match?"
options:
  - text: "1.4.0 and later 1.4.x versions, but not 1.5.0"
    correct: true
  - text: "Every 1.x from 1.4.0 on"
    why: "That's `1.4`, the caret requirement. `~1.0` got `1.0.1`, though `1.1.0` was there."
  - text: "Only 1.4.0"
    why: "That's `=1.4.0`. A tilde allows patch updates."
explain: "`~1.2 := >=1.2.0, <1.3.0` in the Cargo Book's table."
```

```quiz
id: yanked-lock
question: "Your `Cargo.lock` has `foo` 1.2.3, and its author yanks 1.2.3. What happens to your next `cargo build`?"
options:
  - text: "It builds with 1.2.3, as before"
    correct: true
  - text: "It fails, because 1.2.3 is yanked"
    why: "Only choosing it again fails: `=1.1.1` gave `version 1.1.1 is yanked` because no lock file had it. Yanked releases are ignored \"unless they already exist in the Cargo.lock file\"."
  - text: "Cargo moves to the newest version that isn't yanked"
    why: "A build never changes a version the lock file has, while it still matches the requirement. `cargo update` would choose again."
explain: "Yanking stops new users of a version without breaking the ones whose lock file already has it."
```

```quiz
id: prerelease-match
question: "A crate has the versions 3.0.0 and 3.1.0-rc.1. Which does `version = \"3\"` get?"
options:
  - text: "3.0.0"
    correct: true
  - text: "3.1.0-rc.1, the newest"
    why: "\"Version requirements exclude pre-release versions … unless specifically asked for.\" `*` got `2.0.0`, not `2.1.0-beta.1`."
  - text: "Neither: Cargo asks you to choose"
    why: "It picks the newest version that isn't a pre-release, and asking for a pre-release takes a requirement like `3.1.0-rc.1`."
explain: "`2.1` matched nothing, though `2.1.0-beta.1` was there."
```

```quiz
id: git-new-commit
question: "A dependency is `{ git = \"https://...\", branch = \"main\" }`, and someone pushes a commit to `main`. When does your build use it?"
options:
  - text: "After `cargo update` for that dependency"
    correct: true
  - text: "On the next `cargo build`"
    why: "`Cargo.lock` has the commit. After the new commit in `tint`, `cargo run` still printed `light red`."
  - text: "Never, unless you change `branch` to `rev`"
    why: "`cargo update tint` moved the lock to the branch's new commit."
explain: "\"Cargo locks the commits of git dependencies in Cargo.lock file at the time of their addition and checks for updates only when you run cargo update command.\""
```

```quiz
id: dev-dep-main
question: "`tempfile` is in `[dev-dependencies]`. Where can you use it?"
options:
  - text: "In tests, examples and benchmarks"
    correct: true
  - text: "Anywhere in a dev build, but not in a release build"
    why: "Dev-dependencies don't depend on the profile. `cargo build` failed on `tempfile` in `main` with `use of unresolved module or unlinked crate`."
  - text: "Anywhere, but it isn't passed on to packages that depend on yours"
    why: "That's true of passing on, but `main` couldn't use it: dev-dependencies \"are used for compiling tests, examples, and benchmarks\"."
explain: "`cargo build` didn't compile `tempfile`, and `cargo test` did."
```

```quiz
id: lock-target
question: "A package has `[target.'cfg(windows)'.dependencies] winapi = \"0.3\"`. You build it on Linux. Where does `winapi` appear?"
options:
  - text: "In `Cargo.lock`, but it isn't compiled"
    correct: true
  - text: "Nowhere: Cargo ignores the table on Linux"
    why: "`grep -c 'name = \"sy-glow\"' Cargo.lock` printed `1`: one lock file serves every platform."
  - text: "It's compiled, but not linked"
    why: "`cargo run` compiled `libc` and `paint`, not `sy-glow`."
explain: "`cargo tree` left `sy-glow` out, and `cargo tree --target all` showed it."
```

```quiz
id: patch-version
question: "You patch crates.io's `uuid` with a local copy whose version is 0.8.2. Your package asks for `uuid = \"1\"`. What happens?"
options:
  - text: "Cargo warns that the patch was not used, and builds with crates.io's 1.x"
    correct: true
  - text: "The copy is used: `[patch]` replaces `uuid`, whatever its version"
    why: "The copy is one more version of `uuid`, and `1` doesn't match 0.8.2. `paint` asking for `2` didn't use the 1.1.0 copy."
  - text: "The build fails: the patch and the requirement conflict"
    why: "It printed a `warning`, and built with sy-palette 2.0.0 from the registry."
explain: "\"This means that the version number of the local checkout is significant and will affect whether the patch is used.\""
```

```command
id: add-registry
question: "Add `sy-palette` from the registry named `sy`, any 1.x version, as a dependency."
accept: ["cargo add sy-palette@1 --registry sy", "cargo add --registry sy sy-palette@1"]
pattern: '^cargo add( --registry[ =]sy)? sy-palette@(\^)?1(\.0(\.0)?)?( --registry[ =]sy)?$'
placeholder: cargo add …
```

```command
id: add-git-tag
question: "Add a dependency on the package in the git repository `https://example.com/tint.git`, at its tag `v1.2.0`."
accept: ["cargo add --git https://example.com/tint.git --tag v1.2.0"]
pattern: '^cargo add( tint)? (--git[ =]https://example\.com/tint\.git( tint)? --tag[ =]v1\.2\.0|--tag[ =]v1\.2\.0 --git[ =]https://example\.com/tint\.git)( tint)?$'
placeholder: cargo add …
```

## Practice

```task
id: two-palettes
title: Two major versions side by side
goal: |
  `~/lab/legacy` uses sy-palette, from the sandbox's registry `sy`, twice: its reports still need the `"#rrggbb"` strings of the 1.0 line, as `old_palette`, and the rest uses sy-palette 2, as `sy_palette`. Change only its `Cargo.toml`, so that `cargo run` prints:

  ```
  old #00ff00 from sy-palette 1.0.1
  new 00ff00 from sy-palette 2.0.0
  ```

  - `old_palette` accepts 1.0.0 and every later 1.0.x patch release, and nothing else: not 1.1.0, and not 0.x. `legacy` is a program, which no other package depends on, so an upper bound below the next major version is fine here.
  - `sy_palette` is sy-palette 2.
hints:
  - "`cargo add` takes a requirement after `@`, `--registry sy`, and `--rename` for the name in the code."
  - "Which requirement allows patch updates only?"
  - "`cargo tree` shows which version each one got."
folder: /home/learner/lab/legacy
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/legacy/Cargo.toml ]; then
    pkg /home/learner/lab/legacy
    cat > /home/learner/lab/legacy/src/main.rs <<'RS'
  fn main() {
      // the reports still need sy-palette 1.0's "#rrggbb" strings
      let old: &str = old_palette::hex("green").unwrap();
      // and the rest uses sy-palette 2's numbers
      let new: u32 = sy_palette::hex("green").unwrap();
      println!("old {old} from sy-palette {}", old_palette::VERSION);
      println!("new {new:06x} from sy-palette {}", sy_palette::VERSION);
  }
  RS
  fi
checks:
  - name: It prints green from both versions
    run: |
      cd /home/learner/lab/legacy || exit 1
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: |
      old #00ff00 from sy-palette 1.0.1
      new 00ff00 from sy-palette 2.0.0
    timeout: 120
  - name: old_palette accepts 1.0.x and nothing else
    run: |
      # a copy of the package, whose lock file Cargo moves to each version in turn
      d=/var/cache/sy-grade/legacy
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/legacy/Cargo.toml /home/learner/lab/legacy/src $d/ && cd $d || exit 1
      old() {
        cargo metadata -q --format-version 1 2>/dev/null | python3 -c '
      import json, sys
      m = json.load(sys.stdin)
      node = next(n for n in m["resolve"]["nodes"] if n["id"] == m["resolve"]["root"])
      for d in node["deps"]:
          if d["name"] == "old_palette":
              print(next(p["version"] for p in m["packages"] if p["id"] == d["pkg"]))'
      }
      cargo generate-lockfile -q 2>/dev/null || { echo "Cargo.toml doesn't resolve"; exit 0; }
      cp Cargo.lock lock0
      v0=$(old)
      [ -n "$v0" ] || { echo "there's no dependency called old_palette"; exit 0; }
      for v in 0.2.0 1.0.0 1.0.1 1.1.0 2.0.0; do
        cp lock0 Cargo.lock
        if cargo update -q -p "sy-palette@$v0" --precise "$v" 2>/dev/null && [ "$(old)" = "$v" ]; then echo "$v accepted"; else echo "$v not accepted"; fi
      done
    expect: |
      0.2.0 not accepted
      1.0.0 accepted
      1.0.1 accepted
      1.1.0 not accepted
      2.0.0 not accepted
    timeout: 120
solution: |
  cd /home/learner/lab/legacy
  cargo add sy-palette@~1.0 --registry sy --rename old_palette
  cargo add sy-palette@2 --registry sy
  cargo run
```

```task
id: patch-yellow
title: Yellow, before sy-palette has it
goal: |
  `~/lab/mural` paints with sy-brush 0.9, which gets its colors from sy-palette 1.x. sy-palette 1.x has no yellow, so `cargo run` prints `no paint called yellow`. Without changing `src/main.rs` or `mural`'s dependency on sy-brush:

  - make a copy of sy-palette 1.1.0's source in `~/lab/palette-yellow`, and add yellow, `"#ffff00"`, to its `hex`
  - make the whole build use that copy in place of the registry's sy-palette

  Then `cargo run` prints:

  ```
  painting red with #ff0000, sy-palette 1.1.0
  painting yellow with #ffff00, sy-palette 1.1.0
  ```
hints:
  - "A build downloads sy-palette's source to `~/.cargo/registry/src/127.0.0.1-*/sy-palette-1.1.0`."
  - "sy-palette isn't one of `mural`'s dependencies, so a line in `[dependencies]` won't change what sy-brush uses."
  - "The registry's name goes after `[patch.`."
folder: /home/learner/lab/mural
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/mural/Cargo.toml ]; then
    pkg /home/learner/lab/mural
    echo 'sy-brush = { version = "0.9", registry = "sy" }' >> /home/learner/lab/mural/Cargo.toml
    cat > /home/learner/lab/mural/src/main.rs <<'RS'
  fn main() {
      for color in ["red", "yellow"] {
          println!("{}", sy_brush::paint(color));
      }
  }
  RS
  fi
checks:
  - name: mural paints yellow
    run: |
      cd /home/learner/lab/mural || exit 1
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: |
      painting red with #ff0000, sy-palette 1.1.0
      painting yellow with #ffff00, sy-palette 1.1.0
    timeout: 120
  - name: sy-palette is the copy in ~/lab/palette-yellow
    run: |
      cd /home/learner/lab/mural || exit 1
      cargo tree -q -i sy-palette -e normal --prefix none 2>&1 | head -n 1
    expect: sy-palette v1.1.0 (/home/learner/lab/palette-yellow)
    timeout: 120
  - name: mural depends on sy-brush 0.9 only, and its code is as it was
    run: |
      cd /home/learner/lab/mural || exit 1
      cargo tree -q --depth 1 -e normal --prefix none 2>&1
      grep -q ffff00 src/main.rs && echo "src/main.rs has a yellow of its own"
    expect: |
      mural v0.1.0 (/home/learner/lab/mural)
      sy-brush v0.9.0 (registry `sy`)
    timeout: 120
solution: |
  cd /home/learner/lab/mural
  cargo fetch -q
  rm -rf ../palette-yellow
  cp -r ~/.cargo/registry/src/127.0.0.1-*/sy-palette-1.1.0 ../palette-yellow
  sed -i 's|"blue" => Some("#0000ff"),|&\n        "yellow" => Some("#ffff00"),|' ../palette-yellow/src/lib.rs
  cat >> Cargo.toml <<'TOML'

  [patch.sy]
  sy-palette = { path = "../palette-yellow" }
  TOML
  cargo run
```

```task
id: git-tag
title: A library from git, at its tag
goal: |
  `~/lab/figures` is a git repository with a library, `figures`. Its tag `v1.0.0` has a function `big`. The commit after it, tagged `v2.0.0`, is `main` now, and renamed `big` to `shout`.

  `~/lab/banner` calls `figures::big("hello")`. Add `figures` to it as a git dependency, from `file:///home/learner/lab/figures` at the tag `v1.0.0`, so that `cargo run` prints `HELLO`.
hints:
  - "`cargo add` has `--git` and `--tag`."
  - "`git -C ~/lab/figures log --oneline --decorate` shows the two commits and their tags."
  - "The lock file's `source` for `figures` should end with `?tag=v1.0.0#` and a commit."
folder: /home/learner/lab/banner
setup: |
  @include shared/lib.sh
  if [ ! -d /home/learner/lab/figures/.git ]; then
    rm -rf /home/learner/lab/figures
    pkg /home/learner/lab/figures
    cd /home/learner/lab/figures
    sed -i 's/^version = "0.1.0"$/version = "1.0.0"/' Cargo.toml
    printf '/// The text in capitals.\npub fn big(text: &str) -> String {\n    text.to_uppercase()\n}\n' > src/lib.rs
    printf 'target\nCargo.lock\n' > .gitignore
    git init -q -b main
    git add .
    git -c user.name=Figures -c user.email=figures@example.com commit -q -m "figures 1.0.0"
    git tag v1.0.0
    sed -i 's/^version = "1.0.0"$/version = "2.0.0"/' Cargo.toml
    printf '/// The text in capitals, with an exclamation mark.\npub fn shout(text: &str) -> String {\n    format!("{}!", text.to_uppercase())\n}\n' > src/lib.rs
    git -c user.name=Figures -c user.email=figures@example.com commit -q -am "figures 2.0.0: big is shout now"
    git tag v2.0.0
  fi
  if [ ! -e /home/learner/lab/banner/Cargo.toml ]; then
    pkg /home/learner/lab/banner
    printf 'fn main() {\n    println!("{}", figures::big("hello"));\n}\n' > /home/learner/lab/banner/src/main.rs
  fi
checks:
  - name: banner prints HELLO
    run: |
      cd /home/learner/lab/banner || exit 1
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: HELLO
    timeout: 120
  - name: figures comes from the repository, at the tag v1.0.0
    run: |
      cd /home/learner/lab/banner || exit 1
      cargo metadata -q --format-version 1 --no-deps 2>/dev/null | python3 -c '
      import json, sys
      for d in json.load(sys.stdin)["packages"][0]["dependencies"]:
          if d["name"] == "figures":
              print(d["name"], d["source"])'
      tag=$(git -C /home/learner/lab/figures rev-parse v1.0.0 2>/dev/null)
      grep -q "^source = \"git+file:///home/learner/lab/figures?tag=v1.0.0#$tag\"" Cargo.lock && echo "the lock has v1.0.0's commit"
    expect: |
      figures git+file:///home/learner/lab/figures?tag=v1.0.0
      the lock has v1.0.0's commit
    timeout: 120
solution: |
  cd /home/learner/lab/banner
  cargo add --git file:///home/learner/lab/figures --tag v1.0.0 figures
  cargo run
```
