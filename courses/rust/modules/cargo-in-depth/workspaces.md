---
id: workspaces
title: "Workspaces"
summary: "A workspace is several packages that Cargo manages together: one `Cargo.lock`, one `target` folder, and commands that run on all of them or on the ones you pick. This lesson makes a workspace with no package of its own, adds members with `cargo new`, and makes one depend on another. Then it shares what members have in common in the root `Cargo.toml`: dependencies in `[workspace.dependencies]`, keys such as `version` and `edition` in `[workspace.package]`, and lints in `[workspace.lints]`. Last, the settings only the root can have, profiles among them, and choosing members with globs and `default-members`."
minutes: 40
objectives:
  - "Make a virtual workspace, and add members to it with `cargo new`"
  - "Explain why a workspace has one `Cargo.lock` and one `target` folder, and find its root with `cargo locate-project --workspace`"
  - "Run commands on the whole workspace, on one member with `-p`, or on the member in the current folder"
  - "Share dependencies with `[workspace.dependencies]` and `workspace = true`"
  - "Inherit package keys and lints from `[workspace.package]` and `[workspace.lints]`"
  - "Put profiles in the root manifest, and choose members with globs and `default-members`"
sources:
  - title: The Cargo Book, Workspaces
    url: https://doc.rust-lang.org/cargo/reference/workspaces.html
  - title: The Rust Programming Language, Cargo Workspaces
    url: https://doc.rust-lang.org/book/ch14-03-cargo-workspaces.html
  - title: The Cargo Book, Specifying Dependencies, Inheriting a dependency from a workspace
    url: https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html#inheriting-a-dependency-from-a-workspace
  - title: The Cargo Book, cargo locate-project
    url: https://doc.rust-lang.org/cargo/commands/cargo-locate-project.html
resources:
  - title: The Cargo Book, Profiles
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
    kind: reference
    note: "Profiles, from lesson 1. \"Cargo only looks at the profile settings in the Cargo.toml manifest at the root of the workspace.\""
  - title: The Cargo Book, The Manifest Format, The lints section
    url: https://doc.rust-lang.org/cargo/reference/manifest.html#the-lints-section
    kind: reference
    note: "The lint tools, `rust`, `clippy` and `rustdoc`, and the levels and priorities `[lints]` takes."
---

## A workspace and its members

"A workspace is a collection of one or more packages, called workspace members, that are managed together." Its root is a `Cargo.toml` with a `[workspace]` table. This one has no `[package]` of its own, "This is called a virtual manifest":

```console runnable
$ cat Cargo.toml
[workspace]
resolver = "3"
$ cargo new --lib crates/blend
    Creating library `blend` package
      Adding `blend` as member of workspace at `/home/learner/lab/colorkit`
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo new crates/report
    Creating binary (application) `report` package
      Adding `report` as member of workspace at `/home/learner/lab/colorkit`
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[workspace]
resolver = "3"
members = ["crates/blend", "crates/report"]
$ cargo build
   Compiling report v0.1.0 (/home/learner/lab/colorkit/crates/report)
   Compiling blend v0.1.0 (/home/learner/lab/colorkit/crates/blend)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
$ ls; ls crates/blend crates/report
Cargo.lock
Cargo.toml
crates
target
crates/blend:
Cargo.toml
src

crates/report:
Cargo.toml
src
```

- `resolver = "3"`: a package's edition chooses its resolver, and a virtual manifest has no package, so "resolver must be set explicitly in virtual workspaces as they have no package.edition to infer it from resolver version." `3` is edition 2024's, the one lesson 3 used.
- `cargo new` in a workspace's folder made the package and added it to `members`: `Adding `blend` as member of workspace at ...`.
- `cargo build` in the root built both: "Commands run in the workspace root will run against all workspace members by default".
- One `Cargo.lock` and one `target`, in the root. The members have neither.

## One member depends on another

`report` uses `blend`'s `mix`. "Cargo doesn’t assume that crates in a workspace will depend on each other, so we need to be explicit about the dependency relationships":

```console runnable
$ cat crates/blend/src/lib.rs
//! Mixes colors.

/// The color halfway between two colors, each as 0xRRGGBB.
pub fn mix(a: u32, b: u32) -> u32 {
    [16, 8, 0].into_iter().map(|s| ((a >> s & 0xff) + (b >> s & 0xff)) / 2 << s).sum()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn red_and_blue_make_purple() {
        assert_eq!(mix(0xff0000, 0x0000ff), 0x7f007f);
    }
}
$ cargo add --path ../blend
      Adding blend (local) to dependencies
$ grep -A1 '^\[dependencies\]' Cargo.toml
[dependencies]
blend = { version = "0.1.0", path = "../blend" }
$ cat src/main.rs
fn main() {
    println!("red and blue make {:#08x}", blend::mix(0xff0000, 0x0000ff));
}
$ cargo run
   Compiling blend v0.1.0 (/home/learner/lab/colorkit/crates/blend)
   Compiling report v0.1.0 (/home/learner/lab/colorkit/crates/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `/home/learner/lab/colorkit/target/debug/report`
red and blue make 0x7f007f
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/report`
red and blue make 0x7f007f
$ cargo tree
blend v0.1.0 (/home/learner/lab/colorkit/crates/blend)

report v0.1.0 (/home/learner/lab/colorkit/crates/report)
└── blend v0.1.0 (/home/learner/lab/colorkit/crates/blend)
```

- A member depends on another with a path dependency, as lesson 2 did: `blend = { version = "0.1.0", path = "../blend" }`.
- In `report`'s folder, `cargo run` built into the root's `target`, `/home/learner/lab/colorkit/target/debug/report`. In the root, `cargo run` found the workspace's one program and ran it, without compiling anything.
- `cargo tree` in the root shows a tree for each member.

## Choosing members

"If neither of those flags are specified, Cargo will use the package in the current working directory. However, if the current directory is a workspace root, the default-members will be used." With no `default-members`, a virtual manifest's are all of them:

```console runnable
$ cargo test
   Compiling report v0.1.0 (/home/learner/lab/colorkit/crates/report)
   Compiling blend v0.1.0 (/home/learner/lab/colorkit/crates/blend)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running unittests src/lib.rs (target/debug/deps/blend-7929d0f53129c5df)

running 1 test
test tests::red_and_blue_make_purple ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/report-69bb2ec3bd1ee276)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests blend

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo clean
     Removed 127 files, 29.1MiB total
$ cargo build -p blend
   Compiling blend v0.1.0 (/home/learner/lab/colorkit/crates/blend)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
$ cargo build
   Compiling report v0.1.0 (/home/learner/lab/colorkit/crates/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
$ cargo build
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
$ cargo locate-project --workspace
{"root":"/home/learner/lab/colorkit/Cargo.toml"}
$ ls target ../../target/debug
ls: cannot access 'target': No such file or directory
../../target/debug:
build
deps
examples
incremental
libblend.d
libblend.rlib
report
report.d
```

- `cargo test` in the root ran the tests of every member: `blend`'s one test, `report`'s none, and `blend`'s doc tests.
- After `cargo clean`, `cargo build -p blend` compiled `blend` only. `cargo build` then compiled `report`, and reused `blend`.
- In `crates/blend`, `cargo build` built `blend`, and had nothing to do: "The workspace has one target directory at the top level that the compiled artifacts will be placed into". `crates/blend` has no `target`.
- `cargo locate-project --workspace` prints the root manifest of the workspace the current folder is in. Cargo finds it the same way: "When inside a subdirectory within the workspace, Cargo will automatically search the parent directories for a Cargo.toml file with a [workspace] definition".

## One lock file

Each member adds sy-palette, with different major versions:

```console runnable
$ cargo add sy-palette@2 --registry sy
    Updating `sy` index
      Adding sy-palette v2 to dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v2.0.0 (registry `sy`)
$ cargo add sy-palette@1 --registry sy
    Updating `sy` index
      Adding sy-palette v1 to dependencies
    Updating `sy` index
     Locking 1 package to highest Rust 1.99.0 compatible version
      Adding sy-palette v1.1.0 (registry `sy`) (available: v2.0.0)
$ ls crates/*/Cargo.lock Cargo.lock
ls: cannot access 'crates/*/Cargo.lock': No such file or directory
Cargo.lock
$ grep -A1 'name = "sy-palette"' Cargo.lock
name = "sy-palette"
version = "1.1.0"
--
name = "sy-palette"
version = "2.0.0"
$ cargo tree -d
sy-palette v1.1.0 (registry `sy`)
└── report v0.1.0 (/home/learner/lab/colorkit/crates/report)

sy-palette v2.0.0 (registry `sy`)
└── blend v0.1.0 (/home/learner/lab/colorkit/crates/blend)
    └── report v0.1.0 (/home/learner/lab/colorkit/crates/report)
```

- Both `cargo add`s wrote to the one `Cargo.lock`, in the root. "This ensures that all crates are using the same version of all dependencies."
- "Cargo will ensure that every crate in every package in the workspace using the rand package will use the same version as long as they specify compatible versions of rand". Here they're 1 and 2, which aren't compatible, so the workspace has both, as lesson 3's `gallery` did.

## Workspace dependencies

"The workspace.dependencies table is where you define dependencies to be inherited by members of a workspace." sy-palette 2 and `blend` go there, and the members inherit them:

```console runnable
$ printf '\n[workspace.dependencies]\nsy-palette = { version = "2", registry = "sy" }\nblend = { path = "crates/blend" }\n' >> Cargo.toml && cat Cargo.toml
[workspace]
resolver = "3"
members = ["crates/blend", "crates/report"]

[workspace.dependencies]
sy-palette = { version = "2", registry = "sy" }
blend = { path = "crates/blend" }
$ sed -i '/^sy-palette = /d' Cargo.toml && cargo add sy-palette
    Updating `sy` index
      Adding sy-palette (workspace) to dependencies
$ sed -n '/^\[dependencies\]/,$p' Cargo.toml
[dependencies]
sy-palette.workspace = true
$ tail -5 src/lib.rs

/// The color halfway between two of sy-palette's colors, by name.
pub fn mix_named(a: &str, b: &str) -> Option<u32> {
    Some(mix(sy_palette::hex(a)?, sy_palette::hex(b)?))
}
$ sed -i '/^sy-palette = /d; /^blend = /d' Cargo.toml && cargo add sy-palette blend
    Updating `sy` index
      Adding sy-palette (workspace) to dependencies
      Adding blend (workspace) to dependencies
$ sed -n '/^\[dependencies\]/,$p' Cargo.toml
[dependencies]
blend.workspace = true
sy-palette.workspace = true
$ cat src/main.rs
fn main() {
    println!("red and blue make {:#08x}", blend::mix_named("red", "blue").unwrap());
    println!("with sy-palette {}", sy_palette::VERSION);
}
$ cargo run
   Compiling sy-palette v2.0.0 (registry `sy`)
   Compiling blend v0.1.0 (/home/learner/lab/colorkit/crates/blend)
   Compiling report v0.1.0 (/home/learner/lab/colorkit/crates/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/report`
red and blue make 0x7f007f
with sy-palette 2.0.0
$ cargo tree -d
warning: nothing to print.

To find dependencies that require specific target platforms, try to use option `--target all` first, and then narrow your search scope accordingly.
```

- With the entry in the root, `cargo add sy-palette` in a member found it: `Adding sy-palette (workspace) to dependencies`, and wrote `sy-palette.workspace = true`. That's TOML for `sy-palette = { workspace = true }`.
- `blend = { path = "crates/blend" }` is relative to the root, where it's written. Each member that inherits it gets the right path.
- The version is in one place now, so the members can't drift apart: one sy-palette, 2.0.0, and `cargo tree -d` has `nothing to print`.
- A member can add to what it inherits: "features declared in this table are additive with the features from [dependencies]". `regex = { workspace = true, features = ["unicode"] }` is the Cargo Book's example.

## Inherited package keys

"The workspace.package table is where you define keys that can be inherited by members of a workspace. These keys can be inherited by defining them in the member package with {key}.workspace = true":

```console runnable
$ sed -i 's/^\[workspace.dependencies\]$/[workspace.package]\nversion = "0.3.0"\nedition = "2024"\nrust-version = "1.85"\nlicense = "MIT OR Apache-2.0"\n\n&/' Cargo.toml && cat Cargo.toml
[workspace]
resolver = "3"
members = ["crates/blend", "crates/report"]

[workspace.package]
version = "0.3.0"
edition = "2024"
rust-version = "1.85"
license = "MIT OR Apache-2.0"

[workspace.dependencies]
sy-palette = { version = "2", registry = "sy" }
blend = { path = "crates/blend" }
$ for m in blend report; do sed -i 's/^version = "0.1.0"$/version.workspace = true/; s/^edition = "2024"$/edition.workspace = true\nrust-version.workspace = true\nlicense.workspace = true/' crates/$m/Cargo.toml; done; cat crates/report/Cargo.toml
[package]
name = "report"
version.workspace = true
edition.workspace = true
rust-version.workspace = true
license.workspace = true

[dependencies]
blend.workspace = true
sy-palette.workspace = true
$ cargo tree --depth 0
blend v0.3.0 (/home/learner/lab/colorkit/crates/blend)

report v0.3.0 (/home/learner/lab/colorkit/crates/report)
$ cargo build
   Compiling blend v0.3.0 (/home/learner/lab/colorkit/crates/blend)
   Compiling report v0.3.0 (/home/learner/lab/colorkit/crates/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
```

- Both members now take `version`, `edition`, `rust-version` and `license` from the root: `cargo tree --depth 0` shows each member alone, `v0.3.0`.
- The keys that can be inherited include `authors`, `description`, `documentation`, `edition`, `homepage`, `license`, `publish`, `readme`, `repository`, `rust-version` and `version`. `name` isn't one: each package has its own.

## Inherited lints

`[workspace.lints]` is the same for lints, which `[lints]` in a member turns on with `workspace = true`. Here, no `unsafe` anywhere in the workspace:

```console runnable
$ printf '\n[workspace.lints.rust]\nunsafe_code = "forbid"\n' >> Cargo.toml && tail -3 Cargo.toml

[workspace.lints.rust]
unsafe_code = "forbid"
$ for m in blend report; do printf '\n[lints]\nworkspace = true\n' >> crates/$m/Cargo.toml; done; tail -3 crates/blend/Cargo.toml

[lints]
workspace = true
$ cat crates/report/src/main.rs
fn main() {
    let purple = blend::mix_named("red", "blue").unwrap();
    let bytes: [u8; 4] = unsafe { std::mem::transmute(purple.to_be()) };
    println!("red and blue make {bytes:?}");
}
$ cargo build
   Compiling blend v0.3.0 (/home/learner/lab/colorkit/crates/blend)
   Compiling report v0.3.0 (/home/learner/lab/colorkit/crates/report)
error: usage of an `unsafe` block
 --> crates/report/src/main.rs:3:26
  |
3 |     let bytes: [u8; 4] = unsafe { std::mem::transmute(purple.to_be()) };
  |                          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: requested on the command line with `-F unsafe-code`

warning: unnecessary transmute
 --> crates/report/src/main.rs:3:35
  |
3 |     let bytes: [u8; 4] = unsafe { std::mem::transmute(purple.to_be()) };
  |                                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = help: there's also `to_le_bytes` and `to_be_bytes` if you expect a particular byte order
  = note: `#[warn(unnecessary_transmutes)]` on by default
help: replace this with
  |
3 -     let bytes: [u8; 4] = unsafe { std::mem::transmute(purple.to_be()) };
3 +     let bytes: [u8; 4] = unsafe { u32::to_ne_bytes(purple.to_be()) };
  |

warning: `report` (bin "report") generated 1 warning
error: could not compile `report` (bin "report") due to 1 previous error; 1 warning emitted
$ cat crates/report/src/main.rs
fn main() {
    let purple = blend::mix_named("red", "blue").unwrap();
    println!("red and blue make {:?}", purple.to_be_bytes());
}
$ cargo run
   Compiling report v0.3.0 (/home/learner/lab/colorkit/crates/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/report`
red and blue make [0, 127, 0, 127]
```

- `unsafe_code = "forbid"` made the `unsafe` block an error: `usage of an `unsafe` block`, `requested on the command line with `-F unsafe-code``. Cargo passes lints from `Cargo.toml` to rustc as flags.
- `forbid` is `deny` that code can't relax with `#[allow(unsafe_code)]`.
- rustc's other comment, `unnecessary transmute`, had the safe way: `to_be_bytes`.

## Settings only the root has

"The [patch], [replace] and [profile.*] sections in Cargo.toml are only recognized in the root manifest, and ignored in member crates’ manifests":

```console runnable
$ printf '\n[profile.release]\nopt-level = 1\n' >> crates/report/Cargo.toml && tail -3 crates/report/Cargo.toml

[profile.release]
opt-level = 1
$ cargo build --release
warning: profiles for the non root package will be ignored, specify profiles at the workspace root:
package:   /home/learner/lab/colorkit/crates/report/Cargo.toml
workspace: /home/learner/lab/colorkit/Cargo.toml
   Compiling sy-palette v2.0.0 (registry `sy`)
   Compiling blend v0.3.0 (/home/learner/lab/colorkit/crates/blend)
   Compiling report v0.3.0 (/home/learner/lab/colorkit/crates/report)
    Finished `release` profile [optimized] target(s) in 0.07s
$ sed -i '/^\[profile.release\]$/,$d' crates/report/Cargo.toml && printf '[profile.release]\nopt-level = 1\n' >> Cargo.toml
$ cargo build --release -v 2>&1 | grep -o -E 'Compiling [a-z-]+|opt-level=[0-9]'
Compiling sy-palette
opt-level=1
Compiling blend
opt-level=1
Compiling report
opt-level=1
```

- In `report`'s `Cargo.toml`, `[profile.release]` was ignored, with a warning that says where it goes.
- In the root, `opt-level = 1` reached rustc for every package in the release build, sy-palette included: profiles apply to the whole build, so the workspace has one set.

## Globs and default members

"Keep all member packages in a flat directory (commonly crates/) and use a glob pattern for the members field, e.g. members = ["crates/*"]":

```console runnable
$ sed -i 's|^members = .*|members = ["crates/*"]\ndefault-members = ["crates/report"]|' Cargo.toml && sed -n '1,4p' Cargo.toml
[workspace]
resolver = "3"
members = ["crates/*"]
default-members = ["crates/report"]
$ cargo new --lib crates/swatches
    Creating library `swatches` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ sed -n '1,4p' Cargo.toml
[workspace]
resolver = "3"
members = ["crates/*"]
default-members = ["crates/report"]
$ cat crates/swatches/Cargo.toml
[package]
name = "swatches"
version.workspace = true
edition.workspace = true
rust-version.workspace = true
license.workspace = true

[dependencies]

[lints]
workspace = true
$ cargo build -v
       Fresh sy-palette v2.0.0 (registry `sy`)
       Fresh blend v0.3.0 (/home/learner/lab/colorkit/crates/blend)
       Fresh report v0.3.0 (/home/learner/lab/colorkit/crates/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
$ cargo build --workspace
   Compiling swatches v0.3.0 (/home/learner/lab/colorkit/crates/swatches)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ cargo tree --workspace --depth 0
blend v0.3.0 (/home/learner/lab/colorkit/crates/blend)

report v0.3.0 (/home/learner/lab/colorkit/crates/report)

swatches v0.3.0 (/home/learner/lab/colorkit/crates/swatches)
```

- With `crates/*`, `cargo new` had nothing to add to `members`: the glob already takes in `crates/swatches`.
- In a workspace with `[workspace.package]`, `cargo new` wrote a member that inherits it all: `version.workspace = true` and the rest, and `[lints] workspace = true`.
- `default-members = ["crates/report"]`: in the root, `cargo build` built `report` and its dependencies, and not `swatches`. `--workspace` built every member.
- Path dependencies are members too: "All path dependencies residing in the workspace directory automatically become members." `exclude` keeps a folder out.

A workspace can also have a root package: a `Cargo.toml` with both `[workspace]` and `[package]`. Then "the package is the root package of the workspace", commands in the root run on it alone unless you pass `-p` or `--workspace`, and the resolver comes from its edition.

## Check yourself

```quiz
id: one-lock
question: "A workspace has two members, and both depend on `rand = \"0.8\"`. How many versions of rand can the workspace build with?"
options:
  - text: "One: the workspace has one Cargo.lock, and compatible requirements share a version"
    correct: true
  - text: "Two, one in each member's Cargo.lock"
    why: "Members have no Cargo.lock of their own. `ls crates/*/Cargo.lock` found none, and both `cargo add`s wrote to the root's."
  - text: "One, but only if rand is in `[workspace.dependencies]`"
    why: "Workspace dependencies keep the requirements the same in `Cargo.toml`. The one lock file and the resolver are what share a version, as they did for `gallery` and `sy-brush` in lesson 3."
explain: "\"Cargo will ensure that every crate in every package in the workspace using the rand package will use the same version as long as they specify compatible versions of rand\"."
```

```quiz
id: member-target
question: "You run `cargo build` in `crates/blend`, a member of the workspace in `colorkit`. Where do the compiled files go?"
options:
  - text: "`colorkit/target`"
    correct: true
  - text: "`colorkit/crates/blend/target`"
    why: "\"Even if we were to run cargo build from inside the adder directory, the compiled artifacts would still end up in add/target\". `ls target` in `crates/blend` found nothing."
  - text: "Nowhere: a member can only be built from the root"
    why: "Commands in a member's folder run on that member. `cargo run` in `crates/report` built and ran `report`."
explain: "Members share one `target`, so a crate they all use is compiled once."
```

```quiz
id: root-default
question: "In the root of a virtual workspace with no `default-members`, what does `cargo test` test?"
options:
  - text: "Every member"
    correct: true
  - text: "Nothing: a virtual manifest has no package to test"
    why: "\"In the case of a virtual workspace, all members will be used (as if --workspace were specified on the command-line).\" `cargo test` ran `blend`'s and `report`'s tests."
  - text: "The first member in `members`"
    why: "The order of `members` doesn't matter. Without `-p`, the root runs on `default-members`, or on all of them."
explain: "With a root package instead, it would test the root package only."
```

```quiz
id: member-profile
question: "A member's `Cargo.toml` has `[profile.release] opt-level = \"s\"`. What does `cargo build --release` in the workspace use?"
options:
  - text: "The root's release profile; Cargo warns that the member's is ignored"
    correct: true
  - text: "`opt-level = \"s\"` for that member, and the root's profile for the others"
    why: "Profiles are the whole build's, so they're the root's only: `profiles for the non root package will be ignored, specify profiles at the workspace root`."
  - text: "`opt-level = \"s\"` for that member and its dependencies"
    why: "Settings for one package exist, in `[profile.release.package.NAME]`, as lesson 1 used `[profile.dev.package.NAME]`. They go in the root's `Cargo.toml` too."
explain: "`[patch]` and `[replace]` are the same: only the root manifest's count."
```

```quiz
id: ws-dep-features
question: "The root has `[workspace.dependencies] serde = { version = \"1\", features = [\"std\"] }`, and a member has `serde = { workspace = true, features = [\"derive\"] }`. Which features does that member ask for?"
options:
  - text: "`std` and `derive`"
    correct: true
  - text: "`derive` only: the member's features replace the workspace's"
    why: "\"features declared in this table are additive with the features from [dependencies]\"."
  - text: "`std` only: a member can't change an inherited dependency"
    why: "A member can add features to it, as the Cargo Book's `regex = { workspace = true, features = [\"unicode\"] }` does."
explain: "The version and the source come from the workspace. Features add up, as they did in lesson 4."
```

```quiz
id: path-members
question: "A workspace's `members` is `[\"app\"]`, and `app` has a path dependency on `./libs/util`, inside the workspace's folder. Is `util` a member?"
options:
  - text: "Yes: path dependencies in the workspace's folder become members"
    correct: true
  - text: "No: only what `members` lists"
    why: "\"All path dependencies residing in the workspace directory automatically become members.\""
  - text: "Only once it has a `[workspace]` table of its own"
    why: "A member has no `[workspace]` table. Cargo finds the root by searching the parent folders for one."
explain: "`exclude` keeps a folder out of the workspace, for example a path dependency that shouldn't be a member."
```

```command
id: test-one
question: "In the root of a workspace, run the tests of the member `blend` only."
accept: ["cargo test -p blend", "cargo test --package blend"]
pattern: '^cargo test (-p|--package)[ =]blend$'
placeholder: cargo test …
```

```command
id: build-all
question: "In the root of a workspace whose `default-members` lists one member, build every member."
accept: ["cargo build --workspace"]
pattern: '^cargo build (--workspace|--all)$'
placeholder: cargo build …
```

## Practice

```task
id: one-workspace
title: Two packages, one workspace
goal: |
  `~/lab/shop` has two packages, each on its own: `prices`, a library, and `till`, a program that depends on `prices` with a path dependency. Each has its own `Cargo.lock`.

  Make `~/lab/shop` a virtual workspace with `resolver = "3"` and the two packages as its members, so that:

  - `cargo run` in `~/lab/shop` runs `till`, which prints `total: 1200 cents`;
  - the workspace has one `Cargo.lock`, in `~/lab/shop`: delete the members' own;
  - a build in a member's folder writes to `~/lab/shop/target`.
hints:
  - "A virtual manifest is a `Cargo.toml` with a `[workspace]` table and no `[package]`."
  - "`members` lists the members' folders, relative to the root."
folder: /home/learner/lab/shop
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/shop/till/Cargo.toml ]; then
    pkg /home/learner/lab/shop/prices
    pkg /home/learner/lab/shop/till
    printf '/// A price in cents, with 20%% tax.\npub fn with_tax(cents: u32) -> u32 {\n    cents * 120 / 100\n}\n' > /home/learner/lab/shop/prices/src/lib.rs
    echo 'prices = { path = "../prices" }' >> /home/learner/lab/shop/till/Cargo.toml
    printf 'fn main() {\n    println!("total: {} cents", prices::with_tax(1000));\n}\n' > /home/learner/lab/shop/till/src/main.rs
    (cd /home/learner/lab/shop/prices && cargo generate-lockfile -q)
    (cd /home/learner/lab/shop/till && cargo generate-lockfile -q)
  fi
checks:
  - name: cargo run in the root runs till
    run: |
      cd /home/learner/lab/shop || exit 1
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: "total: 1200 cents"
    timeout: 120
  - name: Both members are in the workspace in ~/lab/shop, with resolver 3
    run: |
      for m in prices till; do
        (cd /home/learner/lab/shop/$m && cargo locate-project -q --workspace 2>&1 | head -n 1)
      done
      cd /home/learner/lab/shop && cargo tree -q --depth 0 2>&1 | grep -v '^$'
      # without resolver = "3", Cargo warns that it uses resolver 1
      cargo metadata --format-version 1 --no-deps 2>&1 >/dev/null | grep -m 1 -o 'defaulting to `resolver = "[0-9]"`'
    expect: |
      {"root":"/home/learner/lab/shop/Cargo.toml"}
      {"root":"/home/learner/lab/shop/Cargo.toml"}
      prices v0.1.0 (/home/learner/lab/shop/prices)
      till v0.1.0 (/home/learner/lab/shop/till)
    timeout: 120
  - name: One lock file and one target
    run: |
      cd /home/learner/lab/shop/till || exit 1
      cargo build -q 2>&1 | grep -m 1 -E '^error'
      cd /home/learner/lab/shop
      for f in Cargo.lock prices/Cargo.lock till/Cargo.lock target/debug/till; do
        if [ -e $f ]; then echo "$f is there"; else echo "no $f"; fi
      done
    expect: |
      Cargo.lock is there
      no prices/Cargo.lock
      no till/Cargo.lock
      target/debug/till is there
    timeout: 120
solution: |
  cd /home/learner/lab/shop
  printf '[workspace]\nresolver = "3"\nmembers = ["prices", "till"]\n' > Cargo.toml
  rm prices/Cargo.lock till/Cargo.lock
  cargo run
```

```task
id: fleet-inherits
title: Say it once
goal: |
  `~/lab/fleet` is a workspace with three members in `crates/`: `engine` and `hull`, libraries, and `dock`, a program. Each member's `Cargo.toml` says `version = "0.4.2"`, `edition = "2024"` and `license = "MIT"`, and each depends on `sy-palette = { version = "1", registry = "sy" }`. `cargo run` prints the versions:

  ```
  dock 0.4.2, engine 0.4.2, hull 0.4.2, sy-palette 1.1.0
  ```

  Put each of these in one place, in the root `Cargo.toml`, for the members to inherit: `version`, `edition` and `license` in `[workspace.package]`, and sy-palette in `[workspace.dependencies]`. Then move the version to 0.5.0, so that `cargo run` prints `dock 0.5.0, engine 0.5.0, hull 0.5.0, sy-palette 1.1.0`.
hints:
  - "A member inherits a key with `version.workspace = true`, and a dependency with `sy-palette.workspace = true`."
  - "With sy-palette in `[workspace.dependencies]`, `cargo add sy-palette` in a member writes the line for you."
folder: /home/learner/lab/fleet
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/fleet/Cargo.toml ]; then
    F=/home/learner/lab/fleet
    mkdir -p $F
    printf '[workspace]\nresolver = "3"\nmembers = ["crates/*"]\n' > $F/Cargo.toml
    for m in engine hull dock; do
      mkdir -p $F/crates/$m/src
      printf '[package]\nname = "%s"\nversion = "0.4.2"\nedition = "2024"\nlicense = "MIT"\n\n[dependencies]\nsy-palette = { version = "1", registry = "sy" }\n' $m > $F/crates/$m/Cargo.toml
    done
    for m in engine hull; do
      printf '/// This version of %s.\npub const VERSION: &str = env!("CARGO_PKG_VERSION");\n' $m > $F/crates/$m/src/lib.rs
    done
    printf 'engine = { path = "../engine" }\nhull = { path = "../hull" }\n' >> $F/crates/dock/Cargo.toml
    cat > $F/crates/dock/src/main.rs <<'RS'
  fn main() {
      println!(
          "dock {}, engine {}, hull {}, sy-palette {}",
          env!("CARGO_PKG_VERSION"),
          engine::VERSION,
          hull::VERSION,
          sy_palette::VERSION
      );
  }
  RS
  fi
checks:
  - name: Everything is at 0.5.0
    run: |
      cd /home/learner/lab/fleet || exit 1
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: dock 0.5.0, engine 0.5.0, hull 0.5.0, sy-palette 1.1.0
    timeout: 120
  - name: The members follow the root
    run: |
      # a copy of the workspace, whose root changes version, edition, license and sy-palette
      d=/var/cache/sy-grade/fleet
      rm -rf $d && mkdir -p $d && cd /home/learner/lab/fleet || exit 1
      cp -r Cargo.toml crates $d/ && cd $d && rm -rf crates/*/target || exit 1
      sed -i 's/^version = .*/version = "9.9.9"/; s/^edition = .*/edition = "2021"/; s/^license = .*/license = "Apache-2.0"/; s/^sy-palette = .*/sy-palette = { version = "2", registry = "sy" }/' Cargo.toml
      cargo metadata -q --no-deps --format-version 1 2>/dev/null | python3 -c '
      import json, sys
      for p in sorted(json.load(sys.stdin)["packages"], key=lambda p: p["name"]):
          print(p["name"], p["version"], p["edition"], p["license"])' || echo "the copy doesn't load"
      out=$(cargo run -q 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
      cargo tree -q -i sy-palette --depth 0 --prefix none 2>&1 | head -n 1
    expect: |
      dock 9.9.9 2021 Apache-2.0
      engine 9.9.9 2021 Apache-2.0
      hull 9.9.9 2021 Apache-2.0
      dock 9.9.9, engine 9.9.9, hull 9.9.9, sy-palette 2.0.0
      sy-palette v2.0.0 (registry `sy`)
    timeout: 120
solution: |
  cd /home/learner/lab/fleet
  printf '\n[workspace.package]\nversion = "0.5.0"\nedition = "2024"\nlicense = "MIT"\n\n[workspace.dependencies]\nsy-palette = { version = "1", registry = "sy" }\n' >> Cargo.toml
  for m in engine hull dock; do
    sed -i 's/^version = "0.4.2"$/version.workspace = true/; s/^edition = "2024"$/edition.workspace = true/; s/^license = "MIT"$/license.workspace = true/; s/^sy-palette = .*/sy-palette.workspace = true/' crates/$m/Cargo.toml
  done
  cargo run
```

```task
id: lighthouse-profile
title: A profile for the whole workspace
goal: |
  `~/lab/lighthouse` is a workspace with two members: `beam`, a library, and `keeper`, a program that uses it. Release builds should be small: `opt-level = "s"` and `codegen-units = 1`. Someone put those in `keeper`'s `Cargo.toml`, and every command in the workspace warns that they're ignored.

  Move the release profile to where Cargo reads it, so that release builds of every member use those two settings and Cargo stops warning.
hints:
  - "`cargo build --release` says where profiles go."
  - "`cargo build --release -v` prints the rustc commands, with `-C opt-level=...` and `-C codegen-units=...`. A build that has nothing to do prints none: change a file, or `cargo clean`, first."
folder: /home/learner/lab/lighthouse
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lighthouse/Cargo.toml ]; then
    H=/home/learner/lab/lighthouse
    mkdir -p $H
    printf '[workspace]\nresolver = "3"\nmembers = ["beam", "keeper"]\n' > $H/Cargo.toml
    pkg $H/beam
    pkg $H/keeper
    printf '/// Turns of the lamp in a minute.\npub fn rpm(seconds_a_turn: u32) -> u32 {\n    60 / seconds_a_turn\n}\n' > $H/beam/src/lib.rs
    printf 'beam = { path = "../beam" }\n\n[profile.release]\nopt-level = "s"\ncodegen-units = 1\n' >> $H/keeper/Cargo.toml
    printf 'fn main() {\n    println!("the lamp turns at {} rpm", beam::rpm(4));\n}\n' > $H/keeper/src/main.rs
  fi
checks:
  - name: keeper's release build runs
    run: |
      cd /home/learner/lab/lighthouse || exit 1
      out=$(cargo run -q --release 2>&1) || { printf '%s\n' "$out" | grep -m 1 -E '^error'; exit 0; }
      printf '%s\n' "$out"
    expect: the lamp turns at 15 rpm
    timeout: 120
  - name: Release builds use opt-level s and one codegen unit
    run: |
      # a fresh build of a copy, so that rustc runs for every member
      d=/var/cache/sy-grade/lighthouse
      rm -rf $d && mkdir -p $d && cd /home/learner/lab/lighthouse || exit 1
      cp -r Cargo.toml beam keeper $d/ && cd $d && rm -rf beam/target keeper/target || exit 1
      cargo build --release -v 2>&1 | grep -o -E 'Compiling [a-z]+|^warning: profiles.*|^error.*|opt-level=[a-z0-9]+|codegen-units=[0-9]+'
    expect: |
      Compiling beam
      opt-level=s
      codegen-units=1
      Compiling keeper
      opt-level=s
      codegen-units=1
    timeout: 120
solution: |
  cd /home/learner/lab/lighthouse
  sed -i '/^\[profile.release\]$/,$d' keeper/Cargo.toml
  printf '\n[profile.release]\nopt-level = "s"\ncodegen-units = 1\n' >> Cargo.toml
  cargo run --release
```
