---
id: clippy
title: "Clippy"
summary: "Clippy is the linter that comes with Rust: over 800 lints for code that compiles but is wrong, slow, or harder to read than it needs to be. This lesson runs it on a small library, reads its warnings and `--explain`, applies its fixes with `--fix`, sees a correctness lint stop code that `cargo build` passed, turns on the pedantic group in `Cargo.toml`, silences lints with a reason, picks restriction lints and configures them in `clippy.toml`, and makes CI fail on any warning."
minutes: 40
objectives:
  - "Run `cargo clippy`, read a lint's message, its link and its level, and look a lint up with `--explain`"
  - "Apply Clippy's machine-applicable suggestions with `cargo clippy --fix`, and fix the rest by hand"
  - "Name Clippy's lint groups and their default levels, and enable `pedantic` from the `[lints.clippy]` table with the right priority"
  - "Silence a lint with `#[allow]` or `#[expect]` and a `reason`, and tell the two apart"
  - "Configure lints in `clippy.toml`, such as `allow-unwrap-in-tests` and `disallowed-methods`"
  - "Make a CI job fail on warnings with `build.warnings = \"deny\"` or `-D warnings`, and know what each one costs"
sources:
  - title: "Clippy Documentation"
    url: https://doc.rust-lang.org/clippy/index.html
  - title: "Clippy: Usage"
    url: https://doc.rust-lang.org/clippy/usage.html
  - title: "Clippy: Configuring Clippy"
    url: https://doc.rust-lang.org/clippy/configuration.html
  - title: "Clippy: Lint Configuration Options"
    url: https://doc.rust-lang.org/clippy/lint_configuration.html
  - title: "Clippy: Continuous Integration"
    url: https://doc.rust-lang.org/clippy/continuous_integration/index.html
  - title: "The rustc book: Lint Levels"
    url: https://doc.rust-lang.org/rustc/lints/levels.html
  - title: "The Cargo Book: The [lints] section"
    url: https://doc.rust-lang.org/cargo/reference/manifest.html#the-lints-section
  - title: "The Cargo Book: build.warnings"
    url: https://doc.rust-lang.org/cargo/reference/config.html#buildwarnings
  - title: "Rust in Visual Studio Code: Linting"
    url: https://code.visualstudio.com/docs/languages/rust#_linting
resources:
  - title: "Clippy Lints"
    url: https://rust-lang.github.io/rust-clippy/stable/index.html
    kind: reference
    note: "Every lint, searchable and filtered by group and level, with what it does, why, and an example. The link at the end of each warning lands here."
  - title: "Clippy: GitHub Actions"
    url: https://doc.rust-lang.org/clippy/continuous_integration/github_actions.html
    kind: guide
    note: "A complete workflow file that runs `cargo clippy --all-targets --all-features` on every push and fails on warnings."
---
## What Clippy is

The compiler already has lints: `unused_variables`, `dead_code` and the others warn about code that compiles but is probably not what you meant. Clippy adds many more. Its documentation starts: "A collection of lints to catch common mistakes and improve your Rust code. There are over 800 lints included in this crate!"

A lint looks at code that compiles and says something about it: that it's wrong, that it does nothing, that it's slow, or that there's a plainer way to write it. Clippy doesn't change what the compiler accepts. It only adds warnings and errors on top.

## The tools

Clippy comes with Rust, as a rustup component, the way rustfmt does:

```console runnable
$ cargo clippy --version
clippy 0.1.99 (b940084d7e 2026-09-28)
$ rustup component list --installed | grep clippy
clippy-aarch64-unknown-linux-gnu
```

- `cargo clippy --version` prints `clippy 0.1.99`. Clippy's version follows Rust's: 0.1.99 is the Clippy of Rust 1.99. `b940084d7e 2026-09-28` is the commit and the date of the Rust release it came with, the same ones `rustc --version` prints.
- `clippy-aarch64-unknown-linux-gnu` is the component, built for this machine. A toolchain without it gets it with `rustup component add clippy`.

`cargo clippy` is a program named `cargo-clippy`. It runs the same steps as `cargo check`, with `clippy-driver` in place of `rustc`: the compiler, with Clippy's lints added.

## A first run

`~/lab/grades` is a new library, with two functions written by someone who's new to Rust:

```console runnable
$ cargo new --lib grades
    Creating library `grades` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
//! Grades for a class.

/// The average of `scores`, or None when there are none.
pub fn average(scores: &Vec<u32>) -> Option<f64> {
    if scores.len() == 0 {
        return None;
    }
    let mut total = 0;
    for i in 0..scores.len() {
        total += scores[i];
    }
    return Some(total as f64 / scores.len() as f64);
}

/// Whether `score` is a pass: from 50 to 100.
pub fn passed(score: u32) -> bool {
    score >= 50 && score <= 100
}
$ cargo build
   Compiling grades v0.1.0 (/home/learner/lab/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
$ cargo clippy; echo "exit=$?"
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: unneeded `return` statement
  --> src/lib.rs:12:5
   |
12 |     return Some(total as f64 / scores.len() as f64);
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_return
   = note: `#[warn(clippy::needless_return)]` on by default
help: remove `return`
   |
12 -     return Some(total as f64 / scores.len() as f64);
12 +     Some(total as f64 / scores.len() as f64)
   |

warning: writing `&Vec` instead of `&[_]` involves a new object where a slice will do
 --> src/lib.rs:4:24
  |
4 | pub fn average(scores: &Vec<u32>) -> Option<f64> {
  |                        ^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#ptr_arg
  = note: `#[warn(clippy::ptr_arg)]` on by default
help: change this to
  |
4 - pub fn average(scores: &Vec<u32>) -> Option<f64> {
4 + pub fn average(scores: &[u32]) -> Option<f64> {
  |

warning: length comparison to zero
 --> src/lib.rs:5:8
  |
5 |     if scores.len() == 0 {
  |        ^^^^^^^^^^^^^^^^^ help: using `is_empty` is clearer and more explicit: `scores.is_empty()`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#len_zero
  = note: `#[warn(clippy::len_zero)]` on by default

warning: the loop variable `i` is only used to index `scores`
 --> src/lib.rs:9:14
  |
9 |     for i in 0..scores.len() {
  |              ^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_range_loop
  = note: `#[warn(clippy::needless_range_loop)]` on by default
help: consider using an iterator
  |
9 -     for i in 0..scores.len() {
9 +     for <item> in &scores {
  |

warning: manual `RangeInclusive::contains` implementation
  --> src/lib.rs:17:5
   |
17 |     score >= 50 && score <= 100
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^ help: use: `(50..=100).contains(&score)`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#manual_range_contains
   = note: `#[warn(clippy::manual_range_contains)]` on by default

warning: `grades` (lib) generated 5 warnings (run `cargo clippy --fix --lib -p grades -- ` to apply 3 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
exit=0
```

- `cargo build` compiles it with no warning at all. The code is correct: `average` and `passed` give the right answers.
- `cargo clippy` prints `Checking`, like `cargo check`: it checks the code without building a library, and it finds five things to say. It exits with 0: a warning doesn't fail anything.

Each warning has the same parts. Take the first one:

- `` warning: unneeded `return` statement `` is what's wrong.
- `--> src/lib.rs:12:5` is where: line 12, column 5. The lines after it show the code, with `^^^` under the part the warning is about.
- `= help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_return` is a link to the lint's page in Clippy's lint list, for this version of Clippy. `needless_return` at the end is the lint's name.
- `` = note: `#[warn(clippy::needless_return)]` on by default `` says the lint's level: it warns, and nobody asked for it, it's on by default. `clippy::` in front of the name says it's a Clippy lint, not one of the compiler's.
- `` help: remove `return` `` is a suggestion, written as a diff: the `-` line is the code now, the `+` line is what Clippy suggests.

The five lints:

- `needless_return`: the last expression of a function is its value. `Some(…)` without `return` and without `;` says the same thing.
- `ptr_arg`: `&Vec<u32>` asks the caller for a `Vec`. `&[u32]`, a slice, takes a `Vec` just as well, through `&scores`, and also an array or part of another slice. A function that only reads the numbers has no reason to want a `Vec`.
- `len_zero`: `scores.is_empty()` says what `scores.len() == 0` means. Here the suggestion is on the same line as the carets, after `help:`.
- `needless_range_loop`: `i` is only used for `scores[i]`. Looping over the items themselves is clearer, and it doesn't check `i` against the length each time. `<item>` in the suggestion is a placeholder: Clippy doesn't pick the name.
- `manual_range_contains`: `score >= 50 && score <= 100` is `(50..=100).contains(&score)`, which states the range once.

The last line counts them: `` generated 5 warnings (run `cargo clippy --fix --lib -p grades -- ` to apply 3 suggestions) ``. Three of the five suggestions can be applied by a program. The other two need a person.

## Looking a lint up

`--explain` prints a lint's documentation, from the same text as the lint list:

````console runnable
$ cargo clippy --explain needless_range_loop
### What it does
Checks for looping over the range of `0..len` of some
collection just to get the values by index.

### Why is this bad?
Just iterating the collection itself makes the intent
more clear and is probably faster because it eliminates
the bounds check that is done when indexing.

### Example
```rust
let vec = vec!['a', 'b', 'c'];
for i in 0..vec.len() {
    println!("{}", vec[i]);
}
```

Use instead:
```rust
let vec = vec!['a', 'b', 'c'];
for i in vec {
    println!("{}", i);
}
```
````

- `What it does` is the pattern the lint looks for: a loop over `0..len` that only uses the index to read the items.
- `Why is this bad?` is the case for changing it: the intent is clearer, and the code is probably faster, because indexing checks the index against the length every time.
- `Example` and `Use instead` show the change. Every lint has these sections.

## Fixing

`--fix` applies the suggestions that can be applied safely:

```console runnable
$ cargo clippy --fix; echo "exit=$?"
error: the working directory of this package has uncommitted changes, and `cargo fix` can potentially perform destructive changes; if you'd like to suppress this error pass `--allow-dirty`, or commit the changes to these files:

  * .gitignore (dirty)
  * Cargo.lock (dirty)
  * Cargo.toml (dirty)
  * src/ (dirty)


exit=101
$ cargo clippy --fix --lib -p grades
    Checking grades v0.1.0 (/home/learner/lab/grades)
       Fixed src/lib.rs (3 fixes)
warning: writing `&Vec` instead of `&[_]` involves a new object where a slice will do
 --> src/lib.rs:4:24
  |
4 | pub fn average(scores: &Vec<u32>) -> Option<f64> {
  |                        ^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#ptr_arg
  = note: `#[warn(clippy::ptr_arg)]` on by default
help: change this to
  |
4 - pub fn average(scores: &Vec<u32>) -> Option<f64> {
4 + pub fn average(scores: &[u32]) -> Option<f64> {
  |

warning: the loop variable `i` is only used to index `scores`
 --> src/lib.rs:9:14
  |
9 |     for i in 0..scores.len() {
  |              ^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_range_loop
  = note: `#[warn(clippy::needless_range_loop)]` on by default
help: consider using an iterator
  |
9 -     for i in 0..scores.len() {
9 +     for <item> in &scores {
  |

warning: `grades` (lib) generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
$ git diff
diff --git a/src/lib.rs b/src/lib.rs
index abe8901..9681d76 100644
--- a/src/lib.rs
+++ b/src/lib.rs
@@ -2,17 +2,17 @@
 
 /// The average of `scores`, or None when there are none.
 pub fn average(scores: &Vec<u32>) -> Option<f64> {
-    if scores.len() == 0 {
+    if scores.is_empty() {
         return None;
     }
     let mut total = 0;
     for i in 0..scores.len() {
         total += scores[i];
     }
-    return Some(total as f64 / scores.len() as f64);
+    Some(total as f64 / scores.len() as f64)
 }
 
 /// Whether `score` is a pass: from 50 to 100.
 pub fn passed(score: u32) -> bool {
-    score >= 50 && score <= 100
+    (50..=100).contains(&score)
 }
```

- The first try fails, with exit status 101. `cargo clippy --fix` edits files, so it refuses to run when they have changes git hasn't recorded: here, every file of the new package. That way the edits can be seen with `git diff`, and undone. `--allow-dirty` would skip the check.
- After a commit, `cargo clippy --fix --lib -p grades` is the command the summary suggested: `--lib` for the library, `-p grades` for the package. It prints `Fixed src/lib.rs (3 fixes)`.
- Two warnings are left, `ptr_arg` and `needless_range_loop`. `--fix` applies only the suggestions marked as safe for a program to apply. These two need a decision: `&[u32]` changes what a public function accepts, and the loop's suggestion has the `<item>` placeholder.
- `git diff` shows the three fixes: `is_empty()`, no `return`, and `contains`.

The Clippy book notes that "`--fix` implies `--all-targets`", so without `--lib` it would fix the tests and examples too.

## The rest by hand

The other two changes are in `average`. With `&[u32]`, and `sum()` in place of the loop:

```console runnable
$ git diff
diff --git a/src/lib.rs b/src/lib.rs
index abe8901..2a0cd25 100644
--- a/src/lib.rs
+++ b/src/lib.rs
@@ -1,18 +1,15 @@
 //! Grades for a class.
 
 /// The average of `scores`, or None when there are none.
-pub fn average(scores: &Vec<u32>) -> Option<f64> {
-    if scores.len() == 0 {
+pub fn average(scores: &[u32]) -> Option<f64> {
+    if scores.is_empty() {
         return None;
     }
-    let mut total = 0;
-    for i in 0..scores.len() {
-        total += scores[i];
-    }
-    return Some(total as f64 / scores.len() as f64);
+    let total: u32 = scores.iter().sum();
+    Some(total as f64 / scores.len() as f64)
 }
 
 /// Whether `score` is a pass: from 50 to 100.
 pub fn passed(score: u32) -> bool {
-    score >= 50 && score <= 100
+    (50..=100).contains(&score)
 }
$ cargo clippy
    Checking grades v0.1.0 (/home/learner/lab/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
```

- `git diff` compares with the commit made before `--fix`, so it shows every change so far.
- `scores: &[u32]` is the slice. Callers that pass `&vec` don't change.
- `let total: u32 = scores.iter().sum();` replaces the loop and its index. `sum()` can add up to several types, so `total` needs its type written.
- `cargo clippy` checks again, and says nothing more.

## A real bug

`grades` gets a third function, `failed`, with a mistake in it:

```console runnable
$ tail -n 4 src/lib.rs
/// Whether `score` isn't a pass: below 50, or over 100, which is a mistake.
pub fn failed(score: u32) -> bool {
    score < 50 && score > 100
}
$ cargo build
   Compiling grades v0.1.0 (/home/learner/lab/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
$ cargo clippy; echo "exit=$?"
    Checking grades v0.1.0 (/home/learner/lab/grades)
error: boolean expression will never evaluate to 'true'
  --> src/lib.rs:19:5
   |
19 |     score < 50 && score > 100
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: since `50` < `100`, the expression evaluates to false for any value of `score`
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#impossible_comparisons
   = note: `#[deny(clippy::impossible_comparisons)]` on by default

error: could not compile `grades` (lib) due to 1 previous error
exit=101
$ tail -n 3 src/lib.rs && cargo clippy
pub fn failed(score: u32) -> bool {
    !passed(score)
}
    Checking grades v0.1.0 (/home/learner/lab/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
```

- `score < 50 && score > 100` was meant to be `||`. No number is both below 50 and above 100, so `failed` always returns `false`. It's valid Rust, though, and `cargo build` compiles it without a warning.
- Clippy reports it as an `error`, not a warning: `boolean expression will never evaluate to 'true'`, and why, `` since `50` < `100`, the expression evaluates to false for any value of `score` ``.
- `#[deny(clippy::impossible_comparisons)] on by default`: this lint's default level is `deny`, so it fails the check, `` could not compile `grades` ``, with exit status 101.
- `!passed(score)` says what was meant, and Clippy is quiet again.

## Lint groups

Every lint belongs to one group, and each group has a default level. The Clippy book lists them:

| Group | What its lints find | Default level |
| --- | --- | --- |
| `clippy::correctness` | "code that is outright wrong or useless" | deny |
| `clippy::suspicious` | "code that is most likely wrong or useless" | warn |
| `clippy::style` | "code that should be written in a more idiomatic way" | warn |
| `clippy::complexity` | "code that does something simple but in a complex way" | warn |
| `clippy::perf` | "code that can be written to run faster" | warn |
| `clippy::pedantic` | "lints which are rather strict or have occasional false positives" | allow |
| `clippy::restriction` | "lints which prevent the use of language and library features" | allow |
| `clippy::nursery` | "new lints that are still under development" | allow |
| `clippy::cargo` | "lints for the cargo manifest" | allow |

`clippy::all` is the first five, the ones on by default. `impossible_comparisons` is `deny`, so it's a correctness lint: those are the only ones that fail a plain `cargo clippy`.

## The pedantic group

A group's lints can be turned on from the command line. What comes after `--` goes to Clippy, and `-W` sets a lint, or a group, to warn:

```console runnable
$ cargo clippy -- -W clippy::pedantic
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: this function could have a `#[must_use]` attribute
 --> src/lib.rs:4:8
  |
4 | pub fn average(scores: &[u32]) -> Option<f64> {
  |        ^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#must_use_candidate
  = note: `-W clippy::must-use-candidate` implied by `-W clippy::pedantic`
  = help: to override `-W clippy::pedantic` add `#[allow(clippy::must_use_candidate)]`
help: add the attribute
  |
4 + #[must_use]
5 | pub fn average(scores: &[u32]) -> Option<f64> {
  |

warning: casts from `u32` to `f64` can be expressed infallibly using `From`
 --> src/lib.rs:9:10
  |
9 |     Some(total as f64 / scores.len() as f64)
  |          ^^^^^^^^^^^^
  |
  = help: an `as` cast can become silently lossy if the types change in the future
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#cast_lossless
  = note: `-W clippy::cast-lossless` implied by `-W clippy::pedantic`
  = help: to override `-W clippy::pedantic` add `#[allow(clippy::cast_lossless)]`
help: use `f64::from` instead
  |
9 -     Some(total as f64 / scores.len() as f64)
9 +     Some(f64::from(total) / scores.len() as f64)
  |

warning: casting `usize` to `f64` may cause a loss of precision (`usize` can be up to 64 bits wide depending on the target architecture, but `f64`'s mantissa is only 52 bits wide)
 --> src/lib.rs:9:25
  |
9 |     Some(total as f64 / scores.len() as f64)
  |                         ^^^^^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#cast_precision_loss
  = note: `-W clippy::cast-precision-loss` implied by `-W clippy::pedantic`
  = help: to override `-W clippy::pedantic` add `#[allow(clippy::cast_precision_loss)]`

warning: this function could have a `#[must_use]` attribute
  --> src/lib.rs:13:8
   |
13 | pub fn passed(score: u32) -> bool {
   |        ^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#must_use_candidate
help: add the attribute
   |
13 + #[must_use]
14 | pub fn passed(score: u32) -> bool {
   |

warning: this function could have a `#[must_use]` attribute
  --> src/lib.rs:18:8
   |
18 | pub fn failed(score: u32) -> bool {
   |        ^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#must_use_candidate
help: add the attribute
   |
18 + #[must_use]
19 | pub fn failed(score: u32) -> bool {
   |

warning: `grades` (lib) generated 5 warnings (run `cargo clippy --fix --lib -p grades -- -W clippy::pedantic` to apply 4 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
```

- `must_use_candidate`, three times: `average`, `passed` and `failed` only compute a value, so calling one and ignoring its result is surely a mistake. `#[must_use]` would make the compiler warn about that.
- `cast_lossless`: `total as f64` can't lose anything, since every `u32` fits in an `f64`. `f64::from(total)` says so, and stops compiling if `total` ever becomes a type that doesn't fit, where `as` would quietly round. That's the reason the `help:` line gives.
- `cast_precision_loss`: `scores.len()` is a `usize`, which can be 64 bits wide, and an `f64` holds integers exactly only up to 2^53. A count above that would be rounded.
- `-W clippy::must-use-candidate implied by -W clippy::pedantic` says why each lint is on, the first time it appears. `to override … add #[allow(clippy::must_use_candidate)]` says how to turn just this one off.

The Clippy book on this group: "This group contains really opinionated lints, that may have some intentional false positives in order to prevent false negatives. So while this group is ready to be used in production, you can expect to sprinkle multiple `#[allow(..)]`s in your code." Clippy uses it on its own code.

## Lints in Cargo.toml

Flags after `--` have to be typed every time, by everyone, and by CI. The `[lints.clippy]` table in `Cargo.toml` sets levels for the package, for every `cargo clippy` run on it. The team here wants the pedantic group, without `must_use_candidate`:

```console runnable
$ tail -n 4 Cargo.toml

[lints.clippy]
pedantic = "warn"
must_use_candidate = "allow"
$ cargo clippy; echo "exit=$?"
    Checking grades v0.1.0 (/home/learner/lab/grades)
error: lint group `pedantic` has the same priority (0) as a lint
  --> Cargo.toml:9:1
   |
 9 | pedantic = "warn"
   | ^^^^^^^^   ------ has an implicit priority of 0
10 | must_use_candidate = "allow"
   | ------------------ has the same priority as this lint
   |
   = note: the order of the lints in the table is ignored by Cargo
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#lint_groups_priority
   = note: `#[deny(clippy::lint_groups_priority)]` on by default
help: to have lints override the group set `pedantic` to a lower priority
   |
 9 - pedantic = "warn"
 9 + pedantic = { level = "warn", priority = -1 }
   |

warning: casts from `u32` to `f64` can be expressed infallibly using `From`
 --> src/lib.rs:9:10
  |
9 |     Some(total as f64 / scores.len() as f64)
  |          ^^^^^^^^^^^^
  |
  = help: an `as` cast can become silently lossy if the types change in the future
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#cast_lossless
  = note: `-W clippy::cast-lossless` implied by `-W clippy::pedantic`
  = help: to override `-W clippy::pedantic` add `#[allow(clippy::cast_lossless)]`
help: use `f64::from` instead
  |
9 -     Some(total as f64 / scores.len() as f64)
9 +     Some(f64::from(total) / scores.len() as f64)
  |

warning: casting `usize` to `f64` may cause a loss of precision (`usize` can be up to 64 bits wide depending on the target architecture, but `f64`'s mantissa is only 52 bits wide)
 --> src/lib.rs:9:25
  |
9 |     Some(total as f64 / scores.len() as f64)
  |                         ^^^^^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#cast_precision_loss
  = note: `-W clippy::cast-precision-loss` implied by `-W clippy::pedantic`
  = help: to override `-W clippy::pedantic` add `#[allow(clippy::cast_precision_loss)]`

warning: `grades` (lib) generated 2 warnings
error: could not compile `grades` (lib) due to 1 previous error; 2 warnings emitted
exit=101
$ tail -n 4 Cargo.toml

[lints.clippy]
pedantic = { level = "warn", priority = -1 }
must_use_candidate = "allow"
$ cargo clippy
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: casts from `u32` to `f64` can be expressed infallibly using `From`
 --> src/lib.rs:9:10
  |
9 |     Some(total as f64 / scores.len() as f64)
  |          ^^^^^^^^^^^^
  |
  = help: an `as` cast can become silently lossy if the types change in the future
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#cast_lossless
  = note: `-W clippy::cast-lossless` implied by `-W clippy::pedantic`
  = help: to override `-W clippy::pedantic` add `#[allow(clippy::cast_lossless)]`
help: use `f64::from` instead
  |
9 -     Some(total as f64 / scores.len() as f64)
9 +     Some(f64::from(total) / scores.len() as f64)
  |

warning: casting `usize` to `f64` may cause a loss of precision (`usize` can be up to 64 bits wide depending on the target architecture, but `f64`'s mantissa is only 52 bits wide)
 --> src/lib.rs:9:25
  |
9 |     Some(total as f64 / scores.len() as f64)
  |                         ^^^^^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#cast_precision_loss
  = note: `-W clippy::cast-precision-loss` implied by `-W clippy::pedantic`
  = help: to override `-W clippy::pedantic` add `#[allow(clippy::cast_precision_loss)]`

warning: `grades` (lib) generated 2 warnings (run `cargo clippy --fix --lib -p grades -- ` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `pedantic = "warn"` and `must_use_candidate = "allow"` look right, but Clippy stops with an error: `` lint group `pedantic` has the same priority (0) as a lint ``.
- `the order of the lints in the table is ignored by Cargo`. Cargo turns the table into flags, and a later flag wins over an earlier one. Cargo doesn't keep the order of the lines, so it can't know that `must_use_candidate` was meant to win. The Cargo book: priority "is a signed integer that controls which lints or lint groups override other lint groups: … lower (particularly negative) numbers have lower priority, being overridden by higher numbers".
- The error is itself a lint, `lint_groups_priority`, and its `help:` gives the fix: `pedantic = { level = "warn", priority = -1 }`. The group goes first, and the single lint overrides it.
- With that, `must_use_candidate` is gone, and the two casts are left. The note still says `implied by -W clippy::pedantic`: Cargo passed the table to Clippy as the same flags.

The table has a section for each tool, `[lints.rust]` for the compiler's lints and `[lints.clippy]` for Clippy's. Cargo applies it to this package only, never to its dependencies.

## Allowing a lint, with a reason

`f64::from(total)` fixes the first cast. The second is a false alarm here: no class has anywhere near 2^52 students. So it gets an attribute that silences it, with a reason. Here the attribute ends up on the wrong function:

```console runnable
$ sed -n '3,17p' src/lib.rs
/// The average of `scores`, or None when there are none.
pub fn average(scores: &[u32]) -> Option<f64> {
    if scores.is_empty() {
        return None;
    }
    let total: u32 = scores.iter().sum();
    Some(f64::from(total) / scores.len() as f64)
}

/// Whether `score` is a pass: from 50 to 100.
#[expect(clippy::cast_precision_loss, reason = "a class has far fewer than 2^52 scores")]
pub fn passed(score: u32) -> bool {
    (50..=100).contains(&score)
}

$ cargo clippy
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: casting `usize` to `f64` may cause a loss of precision (`usize` can be up to 64 bits wide depending on the target architecture, but `f64`'s mantissa is only 52 bits wide)
 --> src/lib.rs:9:29
  |
9 |     Some(f64::from(total) / scores.len() as f64)
  |                             ^^^^^^^^^^^^^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#cast_precision_loss
  = note: `-W clippy::cast-precision-loss` implied by `-W clippy::pedantic`
  = help: to override `-W clippy::pedantic` add `#[allow(clippy::cast_precision_loss)]`

warning: this lint expectation is unfulfilled
  --> src/lib.rs:13:10
   |
13 | #[expect(clippy::cast_precision_loss, reason = "a class has far fewer than 2^52 scores")]
   |          ^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: a class has far fewer than 2^52 scores
   = note: `#[warn(unfulfilled_lint_expectations)]` on by default

warning: `grades` (lib) generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ sed -n '3,10p' src/lib.rs
/// The average of `scores`, or None when there are none.
#[expect(clippy::cast_precision_loss, reason = "a class has far fewer than 2^52 scores")]
pub fn average(scores: &[u32]) -> Option<f64> {
    if scores.is_empty() {
        return None;
    }
    let total: u32 = scores.iter().sum();
    Some(f64::from(total) / scores.len() as f64)
$ cargo clippy
    Checking grades v0.1.0 (/home/learner/lab/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `#[expect(clippy::cast_precision_loss, reason = "…")]` is on `passed`, but the cast is in `average`. The warning on line 9 is still there.
- And there's a second one, on the attribute: `this lint expectation is unfulfilled`. `#[expect]` silences a lint, and says so when there was nothing to silence. The reason is printed with it, as a note.
- Moved onto `average`, the expectation is met: no warnings at all.

The rustc book: "Sometimes, it can be helpful to suppress lints, but at the same time ensure that the code in question still emits them. The 'expect' level does exactly this. If the lint in question is not emitted, the `unfulfilled_lint_expectations` lint triggers on the expect attribute, notifying you that the expectation is no longer fulfilled."

`#[allow(…)]` in the same place would have said nothing, on `passed` or on `average`. A misplaced `#[allow]` hides nothing and nobody notices, and an `#[allow]` whose code was fixed later stays forever. An `#[expect]` reports both.

`reason = "…"` works on every lint attribute. The rustc book: "This reason will be displayed as part of the lint message, if the lint is emitted at the defined level." Mostly, it's for the next person who reads the code.

## Requiring the reason

Next comes `percent`, which turns a score into a percentage that fits in a `u8`. Converting a `u32` to a `u8` is the pedantic lint `cast_possible_truncation`, and it's allowed here without a word:

```rust
/// `score` out of `max`, as a percentage.
#[allow(clippy::cast_possible_truncation)]
pub fn percent(score: u32, max: u32) -> u8 {
    (score * 100 / max) as u8
}
```

The restriction lint `allow_attributes_without_reason` makes every `#[allow]` give a reason:

```console runnable
$ tail -n 5 Cargo.toml

[lints.clippy]
pedantic = { level = "warn", priority = -1 }
must_use_candidate = "allow"
allow_attributes_without_reason = "warn"
$ cargo clippy
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: `allow` attribute without specifying a reason
  --> src/lib.rs:24:1
   |
24 | #[allow(clippy::cast_possible_truncation)]
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = help: try adding a reason at the end with `, reason = ".."`
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#allow_attributes_without_reason
   = note: requested on the command line with `-W clippy::allow-attributes-without-reason`

warning: `grades` (lib) generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ cargo clippy
    Checking grades v0.1.0 (/home/learner/lab/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
```

- `allow_attributes_without_reason = "warn"` is one more line in `[lints.clippy]`.
- `` `allow` attribute without specifying a reason ``, on line 24, with the fix: `` try adding a reason at the end with `, reason = ".."` ``.
- `requested on the command line with -W clippy::allow-attributes-without-reason`: again, this is how Cargo passes the table on.
- The second `cargo clippy` ran after the attribute got its reason. Nothing left to say:

```rust
#[allow(clippy::cast_possible_truncation, reason = "score is at most max, so this is at most 100")]
```

## Restriction lints

The restriction group is a list to pick from, never to turn on whole. The Clippy book: "The restriction category should, emphatically, not be enabled as a whole. The contained lints may lint against perfectly reasonable code, may not have an alternative suggestion, and may contradict any other lints (including other categories)." One of its examples: "Preventing panicking in certain functions (e.g. `clippy::unwrap_used`)".

The team adds `unwrap_used = "warn"` to `[lints.clippy]`, then a function that reads scores from a line of text, and a test:

```rust
/// The scores in `line`, such as `"70, 45, 90"`.
pub fn parse_scores(line: &str) -> Vec<u32> {
    line.split(',').map(|s| s.trim().parse().unwrap()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn average_of_parsed() {
        assert_eq!(average(&parse_scores("70, 45, 90")).unwrap(), 205.0 / 3.0);
    }
}
```

A plain `cargo clippy` checks the library, and the binaries if there are any, the way `cargo check` does. The test module is compiled only for tests, so it needs `--all-targets`, which checks tests, examples and benchmarks too:

```console runnable
$ cargo clippy --all-targets
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: docs for function which may panic missing `# Panics` section
  --> src/lib.rs:30:1
   |
30 | pub fn parse_scores(line: &str) -> Vec<u32> {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
note: first possible panic found here
  --> src/lib.rs:31:29
   |
31 |     line.split(',').map(|s| s.trim().parse().unwrap()).collect()
   |                             ^^^^^^^^^^^^^^^^^^^^^^^^^
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_panics_doc
   = note: `-W clippy::missing-panics-doc` implied by `-W clippy::pedantic`
   = help: to override `-W clippy::pedantic` add `#[allow(clippy::missing_panics_doc)]`

warning: used `unwrap()` on a `Result` value
  --> src/lib.rs:31:29
   |
31 |     line.split(',').map(|s| s.trim().parse().unwrap()).collect()
   |                             ^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: if this value is an `Err`, it will panic
   = help: consider using `expect()` to provide a better panic message
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#unwrap_used
   = note: requested on the command line with `-W clippy::unwrap-used`

warning: used `unwrap()` on an `Option` value
  --> src/lib.rs:40:20
   |
40 |         assert_eq!(average(&parse_scores("70, 45, 90")).unwrap(), 205.0 / 3.0);
   |                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: if this value is `None`, it will panic
   = help: consider using `expect()` to provide a better panic message
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#unwrap_used

warning: `grades` (lib) generated 2 warnings
warning: `grades` (lib test) generated 3 warnings (2 duplicates)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ cat clippy.toml
allow-unwrap-in-tests = true
$ cargo clippy --all-targets
warning: docs for function which may panic missing `# Panics` section
  --> src/lib.rs:30:1
   |
30 | pub fn parse_scores(line: &str) -> Vec<u32> {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
note: first possible panic found here
  --> src/lib.rs:31:29
   |
31 |     line.split(',').map(|s| s.trim().parse().unwrap()).collect()
   |                             ^^^^^^^^^^^^^^^^^^^^^^^^^
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_panics_doc
   = note: `-W clippy::missing-panics-doc` implied by `-W clippy::pedantic`
   = help: to override `-W clippy::pedantic` add `#[allow(clippy::missing_panics_doc)]`

warning: used `unwrap()` on a `Result` value
  --> src/lib.rs:31:29
   |
31 |     line.split(',').map(|s| s.trim().parse().unwrap()).collect()
   |                             ^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: if this value is an `Err`, it will panic
   = help: consider using `expect()` to provide a better panic message
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#unwrap_used
   = note: requested on the command line with `-W clippy::unwrap-used`

warning: `grades` (lib) generated 2 warnings
warning: used `unwrap()` on an `Option` value
  --> src/lib.rs:40:20
   |
40 |         assert_eq!(average(&parse_scores("70, 45, 90")).unwrap(), 205.0 / 3.0);
   |                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: if this value is `None`, it will panic
   = help: consider using `expect()` to provide a better panic message
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#unwrap_used

warning: `grades` (lib test) generated 3 warnings (2 duplicates)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
$ touch src/lib.rs && cargo clippy --all-targets
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: docs for function which may panic missing `# Panics` section
  --> src/lib.rs:30:1
   |
30 | pub fn parse_scores(line: &str) -> Vec<u32> {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
note: first possible panic found here
  --> src/lib.rs:31:29
   |
31 |     line.split(',').map(|s| s.trim().parse().unwrap()).collect()
   |                             ^^^^^^^^^^^^^^^^^^^^^^^^^
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_panics_doc
   = note: `-W clippy::missing-panics-doc` implied by `-W clippy::pedantic`
   = help: to override `-W clippy::pedantic` add `#[allow(clippy::missing_panics_doc)]`

warning: used `unwrap()` on a `Result` value
  --> src/lib.rs:31:29
   |
31 |     line.split(',').map(|s| s.trim().parse().unwrap()).collect()
   |                             ^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = note: if this value is an `Err`, it will panic
   = help: consider using `expect()` to provide a better panic message
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#unwrap_used
   = note: requested on the command line with `-W clippy::unwrap-used`

warning: `grades` (lib) generated 2 warnings
warning: `grades` (lib test) generated 2 warnings (2 duplicates)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ cargo clippy --all-targets && cargo test -q 2>&1 | grep 'test result'
    Checking grades v0.1.0 (/home/learner/lab/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `missing_panics_doc` is pedantic: `parse_scores` is public and can panic, so its documentation should have a `# Panics` section that says when. `note: first possible panic found here` points at the `unwrap()`.
- `unwrap_used`, in `parse_scores`: `` if this value is an `Err`, it will panic ``. A line such as `"70, abc"` would crash the program.
- `unwrap_used` again, in the test, on the `Option` that `average` returns.
- `(lib) generated 2 warnings` is the library. `(lib test) generated 3 warnings (2 duplicates)` is the library compiled again as a test program, with the test module in it: the same two warnings, counted as duplicates, and the one in the test.

In a test, `unwrap()` is the usual way to say "this must work": if it doesn't, the test fails, which is what should happen. Clippy has a setting for that in `clippy.toml`, its configuration file: `allow-unwrap-in-tests`, "Whether unwrap should be allowed in test functions or `#[cfg(test)]`".

- The first `cargo clippy --all-targets` after writing `clippy.toml` prints the same three warnings, and no `Checking` line. Cargo found no change in the files of the last check, so it printed the warnings it had saved from then. `clippy.toml` didn't exist then, so it wasn't one of those files.
- `touch src/lib.rs` updates the file's time, which makes Cargo check again. Clippy reads `clippy.toml` this time, and the warning in the test is gone. Once `clippy.toml` exists, editing it is enough to make Cargo check again.

The panic in `parse_scores` is a real problem, though, and the right fix is not to panic. It returns a `Result` now, and its documentation says when it fails:

```rust
/// The scores in `line`, such as `"70, 45, 90"`.
///
/// # Errors
///
/// When a score isn't a number.
pub fn parse_scores(line: &str) -> Result<Vec<u32>, std::num::ParseIntError> {
    line.split(',').map(|s| s.trim().parse()).collect()
}
```

`collect()` into a `Result<Vec<u32>, _>` stops at the first error and returns it. The test becomes `average(&parse_scores("70, 45, 90").unwrap()).unwrap()`, with two `unwrap()`s, both in a test:

- `cargo clippy --all-targets` has nothing to say, and `cargo test` passes its one test. The second `test result` line is for the documentation tests, of which there are none.

The `# Errors` section matters too: the pedantic lint `missing_errors_doc` asks for one on every public function that returns a `Result`.

## Disallowing a method

`clippy.toml` can also name things the project doesn't use, for its own reasons. The next function ranks students by score:

```rust
/// The students, best score first.
pub fn ranked(mut students: Vec<(String, u32)>) -> Vec<(String, u32)> {
    students.sort_unstable_by_key(|s| std::cmp::Reverse(s.1));
    students
}
```

`sort_unstable_by_key` is fast, but it may reorder students with equal scores. Their order in the input is alphabetical, and it has to stay that way. `disallowed-methods` lists methods by their full path:

```console runnable
$ cat clippy.toml
allow-unwrap-in-tests = true
disallowed-methods = [
    { path = "slice::sort_unstable_by_key", reason = "students with equal scores keep their order: use sort_by_key" },
]
$ cargo clippy
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: use of a disallowed method `slice::sort_unstable_by_key`
  --> src/lib.rs:40:14
   |
40 |     students.sort_unstable_by_key(|s| std::cmp::Reverse(s.1));
   |              ^^^^^^^^^^^^^^^^^^^^
   |
   = note: students with equal scores keep their order: use sort_by_key
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#disallowed_methods
   = note: `#[warn(clippy::disallowed_methods)]` on by default

warning: `grades` (lib) generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ cargo clippy
    Checking grades v0.1.0 (/home/learner/lab/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
$ cat clippy.toml && cargo clippy 2>&1 | head -n 12
allow-unwrap-in-test = true
    Checking grades v0.1.0 (/home/learner/lab/grades)
error: unknown field name
 --> /home/learner/lab/grades/clippy.toml:1:1
  |
1 | allow-unwrap-in-test = true
  | ^^^^^^^^^^^^^^^^^^^^ help: did you mean: `allow-unwrap-in-tests`
  |
  = note: possible values:
          absolute-paths-allowed-crates
          absolute-paths-max-segments
          accept-comment-above-attributes
          accept-comment-above-statement
```

- Each entry has a `path`, here `slice::sort_unstable_by_key`, the method of slices that a `Vec` uses. The Lint Configuration page lists two optional fields, `reason`, "explanation why this method is disallowed", and `replacement`, a method to use instead.
- `use of a disallowed method`, with the reason as a note. The lint, `disallowed_methods`, is on by default, but it does nothing until `clippy.toml` gives it a list.
- `sort_by_key` is a stable sort: equal scores keep their order. Clippy is quiet again.
- The last run is a typo, `allow-unwrap-in-test` without the `s`. Clippy stops with an error, `unknown field name`, suggests `allow-unwrap-in-tests`, and lists the settings it knows. `head -n 12` shows the first four. rustfmt only warns about a mistyped option: Clippy refuses to go on.

Most lints have no settings. The ones that have are listed, with their defaults, on the Lint Configuration Options page. The Clippy book also warns: "The configuration file is unstable and may be deprecated in the future." Lint levels belong in `Cargo.toml`, and only settings go in `clippy.toml`.

## Clippy in CI

A CI job should fail when Clippy has something to say. Here the code has one warning again, in a new function, `empty`, that compares `scores.len()` with 0. Three ways to run Clippy on it:

```console runnable
$ cargo clippy --all-targets --all-features -- -D warnings; echo "exit=$?"
    Checking grades v0.1.0 (/home/learner/lab/grades)
error: length comparison to zero
  --> src/lib.rs:46:5
   |
46 |     scores.len() == 0
   |     ^^^^^^^^^^^^^^^^^ help: using `is_empty` is clearer and more explicit: `scores.is_empty()`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#len_zero
   = note: `-D clippy::len-zero` implied by `-D warnings`
   = help: to override `-D warnings` add `#[allow(clippy::len_zero)]`

error: could not compile `grades` (lib) due to 1 previous error
warning: build failed, waiting for other jobs to finish...
error: could not compile `grades` (lib test) due to 1 previous error
exit=101
$ cargo clippy --all-targets --all-features; echo "exit=$?"
    Checking grades v0.1.0 (/home/learner/lab/grades)
warning: length comparison to zero
  --> src/lib.rs:46:5
   |
46 |     scores.len() == 0
   |     ^^^^^^^^^^^^^^^^^ help: using `is_empty` is clearer and more explicit: `scores.is_empty()`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#len_zero
   = note: `#[warn(clippy::len_zero)]` on by default

warning: `grades` (lib) generated 1 warning (run `cargo clippy --fix --lib -p grades -- ` to apply 1 suggestion)
warning: `grades` (lib test) generated 1 warning (1 duplicate)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
exit=0
$ CARGO_BUILD_WARNINGS=deny cargo clippy --all-targets --all-features; echo "exit=$?"
warning: length comparison to zero
  --> src/lib.rs:46:5
   |
46 |     scores.len() == 0
   |     ^^^^^^^^^^^^^^^^^ help: using `is_empty` is clearer and more explicit: `scores.is_empty()`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#len_zero
   = note: `#[warn(clippy::len_zero)]` on by default

error: `grades` (lib) generated 1 warning (run `cargo clippy --fix --lib -p grades -- ` to apply 1 suggestion)
error: warnings are denied by `build.warnings` configuration
exit=101
```

- `--all-targets --all-features` checks everything: tests, examples, and the code behind every feature. That's the command in the Clippy book's GitHub Actions example.
- `-- -D warnings` sets every warning to `deny`. `len_zero` is an `error` now, `-D clippy::len-zero implied by -D warnings`, and the exit status is 101. The library and its test build both fail.
- Without it, the same warning is a warning, and the exit status is 0. A CI job that runs this passes.
- `CARGO_BUILD_WARNINGS=deny` fails too, with exit status 101 and `error: warnings are denied by build.warnings configuration`. The warning itself stays a warning. Cargo saw it, and failed the run because of it.

The two ways to fail differ in one thing. `-D warnings` changes the arguments Clippy gets, so Cargo can't use what it saved from earlier runs: the first run printed `Checking`, and so did the plain run after it, to go back. `CARGO_BUILD_WARNINGS=deny` has no `Checking` line: Cargo reused the plain run's result. The Clippy book prefers it: "Since Cargo 1.97, the recommended way to do this is by using the `build.warnings` config option". About `-D warnings`: "Note, however, that this will invalidate build caches and is therefore not recommended."

`build.warnings` can be set for a project in `.cargo/config.toml`:

```toml
[build]
warnings = "deny"
```

It covers every lint warning, the compiler's too, such as an unused variable, and every Cargo command, `cargo build` included. Its other values are `"warn"`, the default, and `"allow"`, which hides lint warnings.

The Clippy book also recommends running "Clippy from the same toolchain, that you use for compiling your crate". New lints come with new Rust releases, so a job that fails on warnings can turn red after a toolchain update with no change to the code: pin the toolchain, and update it on purpose.

## Clippy in the editor

VS Code's Rust extension, rust-analyzer, checks the code when a file is saved. By default it runs `cargo check`. The VS Code documentation: "To enable clippy integration in rust-analyzer, change the Rust-analyzer > Check: Command (`rust-analyzer.check.command`) setting to clippy instead of the default check."

This sandbox's VS Code has that setting already. Clippy's warnings show up as you save, under the code and in the Problems view, and `Ctrl+.` on a warning offers its suggestion as a quick fix. The levels come from `Cargo.toml` and the settings from `clippy.toml`, so the editor, the terminal and CI all agree.

## Check yourself

```quiz
id: build-passes
question: "`cargo build` compiles a library without a warning, but `cargo clippy` fails on it with an error and exit status 101. What does that mean?"
options:
  - text: "Clippy found a lint whose level is `deny`, such as a correctness lint: code that compiles but is wrong or useless"
    correct: true
  - text: "Clippy uses a stricter compiler, so the code doesn't really compile"
    why: "Clippy accepts exactly what the compiler accepts. It only adds lints on top."
  - text: "Clippy fails on any warning unless the project allows it"
    why: "A plain `cargo clippy` exits with 0 when it only has warnings. Errors come from lints at the `deny` level, and the correctness group is `deny` by default."
explain: "The correctness group is \"code that is outright wrong or useless\", and it's the one group that fails a plain `cargo clippy`. `score < 50 && score > 100` compiles, and can never be true."
```

```quiz
id: fix-leftovers
question: "`cargo clippy --fix` reports `Fixed src/lib.rs (3 fixes)`, but two warnings are still there. Why?"
options:
  - text: "`--fix` only applies suggestions that are safe for a program to apply. The rest need someone to decide, such as a placeholder name or a change to a public signature"
    correct: true
  - text: "`--fix` fixes three warnings per run, and the next run fixes the rest"
    why: "Running it again changes nothing: the two left have no suggestion it may apply."
  - text: "The two were in the tests, which `--fix` doesn't touch"
    why: "`--fix` implies `--all-targets`: it fixes the tests too."
explain: "Commit first, so `git diff` shows exactly what `--fix` changed. Then fix the rest by hand."
```

```quiz
id: priority
question: "`Cargo.toml` has `[lints.clippy]` with `pedantic = \"warn\"` and, on the next line, `must_use_candidate = \"allow\"`. What does `cargo clippy` do?"
options:
  - text: "It stops with the `lint_groups_priority` error: the group and the lint have the same priority, and Cargo ignores the order of the lines"
    correct: true
  - text: "It warns about every pedantic lint but `must_use_candidate`, since the lint comes after the group"
    why: "That's what was meant, but the order in the table means nothing to Cargo. Clippy refuses to guess."
  - text: "It warns about every pedantic lint, `must_use_candidate` included, since the group wins"
    why: "Neither wins: the setup is an error. `pedantic = { level = \"warn\", priority = -1 }` makes the lint win."
explain: "Lower priorities come first, and later ones override them, so a group gets `priority = -1` when single lints inside it are set differently."
```

```quiz
id: expect-allow
question: "`#[expect(clippy::cast_precision_loss, reason = \"…\")]` is on a function that has no such cast. What happens?"
options:
  - text: "A warning that the lint expectation is unfulfilled, with the reason as a note"
    correct: true
  - text: "Nothing: there's nothing to silence"
    why: "That's what `#[allow]` would do. `#[expect]` reports an expectation that wasn't met."
  - text: "An error, and the build stops"
    why: "`unfulfilled_lint_expectations` is a warning by default."
explain: "\"If the lint in question is not emitted, the `unfulfilled_lint_expectations` lint triggers on the expect attribute\". So `#[expect]` catches a misplaced attribute, and one that's no longer needed."
```

```quiz
id: restriction
question: "A team wants Clippy to stop `unwrap()` in library code. What should it turn on?"
options:
  - text: "The single restriction lint `unwrap_used`, in `[lints.clippy]`"
    correct: true
  - text: "The whole `clippy::restriction` group"
    why: "\"The restriction category should, emphatically, not be enabled as a whole.\" Its lints contradict each other, and other groups."
  - text: "The `clippy::pedantic` group"
    why: "Pedantic has no lint against `unwrap()` itself. `missing_panics_doc` only asks for a `# Panics` section in the documentation."
explain: "Restriction lints are picked one at a time. `allow-unwrap-in-tests = true` in `clippy.toml` keeps `unwrap()` fine in tests."
```

```quiz
id: ci-deny
question: "A CI job has to fail on any warning. Why does the Clippy book prefer `CARGO_BUILD_WARNINGS=deny` to `cargo clippy -- -D warnings`?"
options:
  - text: "`-D warnings` changes the arguments the compiler gets, so Cargo can't reuse its earlier results and checks everything again"
    correct: true
  - text: "`-D warnings` only works on nightly"
    why: "It works on every toolchain: it's the older way, for Cargo before 1.97."
  - text: "`-D warnings` doesn't apply to Clippy's lints"
    why: "It turns every warning into an error, Clippy's included: `-D clippy::len-zero implied by -D warnings`."
explain: "\"Note, however, that this will invalidate build caches and is therefore not recommended.\" `build.warnings` lets the lints stay warnings, and Cargo fails the run when it sees one."
```

## Practice

```task
id: tally
title: Clean, by fixing
goal: |
  `~/lab/tally` counts the votes of an election. It compiles, and its test passes, but `cargo clippy --all-targets` fails on it.

  Make `cargo clippy --all-targets` pass without a single warning, by fixing the code, not by silencing Clippy: no `allow` or `expect` attributes, no `[lints]` table and no `clippy.toml`.

  One of the warnings is a real bug. `invalid_turnout` has to be `true` for a turnout below 25 or over 100, and `false` from 25 to 100. Everything else should work as it does now.
hints:
  - "Most warnings come with a suggestion. `cargo clippy --fix` applies the ones a program can apply safely; `~/lab/tally` isn't a git repository, so it asks for `--allow-no-vcs`."
  - "The error stops the library from compiling, so Clippy doesn't get to `tests/tally.rs` until it's fixed. Run it again after: the test file has warnings of its own."
  - "`invalid_turnout` is the opposite of `valid_turnout`."
folder: /home/learner/lab/tally
setup: |
  if [ ! -e /home/learner/lab/tally/Cargo.toml ]; then
    mkdir -p /home/learner/lab/tally/src /home/learner/lab/tally/tests
    cd /home/learner/lab/tally
    printf '[package]\nname = "tally"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! Vote counting.

  /// The number of votes for `name` in `votes`.
  pub fn votes_for(votes: &Vec<String>, name: &str) -> usize {
      let mut n = 0;
      for i in 0..votes.len() {
          if votes[i] == name {
              n = n + 1;
          }
      }
      return n;
  }

  /// Whether `votes` has no votes in it.
  pub fn no_votes(votes: &Vec<String>) -> bool {
      votes.len() == 0
  }

  /// Whether a turnout of `percent` counts: from 25 to 100.
  pub fn valid_turnout(percent: u32) -> bool {
      percent >= 25 && percent <= 100
  }

  /// Whether a turnout of `percent` doesn't count: below 25, or over 100.
  pub fn invalid_turnout(percent: u32) -> bool {
      percent < 25 && percent > 100
  }
  RS
    cat > tests/tally.rs <<'RS'
  use tally::{no_votes, votes_for};

  #[test]
  fn counts() {
      let votes = vec!["ada".to_string(), "bo".to_string(), "ada".to_string()];
      assert_eq!(votes_for(&votes, "ada"), 2);
      assert_eq!(no_votes(&votes), false);
      assert_eq!(no_votes(&vec![]), true);
  }
  RS
  fi
checks:
  - name: The votes count as before, and invalid_turnout works
    run: |
      sy-test /home/learner/lab/tally <<'RS'
      use tally::{invalid_turnout, no_votes, valid_turnout, votes_for};

      #[test]
      fn votes() {
          let votes = vec!["ada".to_string(), "bo".to_string(), "ada".to_string()];
          assert_eq!(votes_for(&votes, "ada"), 2);
          assert_eq!(votes_for(&votes, "cy"), 0);
          assert!(!no_votes(&votes));
          assert!(no_votes(&Vec::new()));
      }

      #[test]
      fn turnout() {
          for (percent, valid) in [(0, false), (24, false), (25, true), (60, true), (100, true), (101, false)] {
              assert_eq!(valid_turnout(percent), valid, "valid_turnout({percent})");
              assert_eq!(invalid_turnout(percent), !valid, "invalid_turnout({percent})");
          }
      }
      RS
    expect: ok
    timeout: 180
  - name: cargo clippy --all-targets passes, warnings denied
    run: |
      cd /home/learner/lab/tally
      if out=$(CARGO_BUILD_WARNINGS=deny cargo clippy --all-targets 2>&1); then echo clean
      else lints=$(echo "$out" | grep -o 'index.html#[a-z_]*' | sed 's/.*#//' | sort -u | tr '\n' ' '); echo "${lints:-$(echo "$out" | grep -m1 '^error')}"; fi
    expect: clean
    timeout: 120
  - name: Nothing is silenced
    run: |
      cd /home/learner/lab/tally
      silenced=$(cat src/*.rs tests/*.rs | grep -c -E '#!?\[(allow|expect)\(')
      lints=$(grep -c '^\[lints' Cargo.toml)
      config=$(ls clippy.toml .clippy.toml 2>/dev/null | wc -l)
      echo "silenced=$silenced lints=$lints config=$config"
    expect: "silenced=0 lints=0 config=0"
solution: |
  cd /home/learner/lab/tally
  cat > src/lib.rs <<'RS'
  //! Vote counting.

  /// The number of votes for `name` in `votes`.
  pub fn votes_for(votes: &[String], name: &str) -> usize {
      votes.iter().filter(|v| *v == name).count()
  }

  /// Whether `votes` has no votes in it.
  pub fn no_votes(votes: &[String]) -> bool {
      votes.is_empty()
  }

  /// Whether a turnout of `percent` counts: from 25 to 100.
  pub fn valid_turnout(percent: u32) -> bool {
      (25..=100).contains(&percent)
  }

  /// Whether a turnout of `percent` doesn't count: below 25, or over 100.
  pub fn invalid_turnout(percent: u32) -> bool {
      !valid_turnout(percent)
  }
  RS
  sed -i -e 's/assert_eq!(no_votes(&votes), false);/assert!(!no_votes(\&votes));/' -e 's/assert_eq!(no_votes(&vec!\[\]), true);/assert!(no_votes(\&[]));/' tests/tally.rs
  CARGO_BUILD_WARNINGS=deny cargo clippy --all-targets
```

```task
id: inventory
title: The team's lints
goal: |
  `~/lab/inventory` keeps a shop's stock. `cargo clippy` has nothing to say about it, but the team wants stricter lints, set in the package's own files so that everyone's terminal, editor and CI apply the same ones:

  - every lint of the `pedantic` group warns, except `must_use_candidate`, which is allowed;
  - the restriction lint `unwrap_used` warns, except in tests, where `unwrap()` is fine;
  - a lint warning fails every Cargo command run in the package, `cargo clippy` and `cargo build` included.

  Set that up, then fix the code so that `cargo clippy --all-targets` passes. Fix what the lints find instead of silencing them: `parse_line` should return `None` for a line it can't read, instead of panicking, so its signature becomes `pub fn parse_line(line: &str) -> Option<(String, u32)>`.
hints:
  - "The levels go in a `[lints.clippy]` table in `Cargo.toml`. A group and a lint inside it at the same priority is an error: give the group `priority = -1`."
  - "`allow-unwrap-in-tests = true` goes in `clippy.toml`, and `warnings = \"deny\"` under `[build]` in `.cargo/config.toml`."
  - "In `parse_line`, `?` works on the `Option` that `next()` returns, and `.ok()?` on the `Result` of `parse()`. The test then needs an `unwrap()` of its own."
folder: /home/learner/lab/inventory
setup: |
  if [ ! -e /home/learner/lab/inventory/Cargo.toml ]; then
    mkdir -p /home/learner/lab/inventory/src
    cd /home/learner/lab/inventory
    printf '[package]\nname = "inventory"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! Stock levels for a shop.

  use std::collections::BTreeMap;

  /// The stock of each item, by name.
  #[derive(Debug, Default)]
  pub struct Stock {
      items: BTreeMap<String, u32>,
  }

  impl Stock {
      /// Adds `count` of `item`.
      pub fn add(&mut self, item: &str, count: u32) {
          *self.items.entry(item.to_string()).or_insert(0) += count;
      }

      /// How many of `item` there are.
      pub fn count(&self, item: &str) -> u32 {
          self.items.get(item).copied().unwrap_or(0)
      }

      /// How many items there are in all.
      pub fn total(&self) -> u64 {
          self.items.values().map(|&n| n as u64).sum()
      }
  }

  /// Reads a line such as `"apples 12"`: an item, and how many there are.
  pub fn parse_line(line: &str) -> (String, u32) {
      let mut parts = line.split_whitespace();
      let item = parts.next().unwrap();
      let count = parts.next().unwrap().parse().unwrap();
      (item.to_string(), count)
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn adds_up() {
          let mut stock = Stock::default();
          let (item, count) = parse_line("apples 12");
          stock.add(&item, count);
          stock.add("apples", 3);
          assert_eq!(stock.count("apples"), 15);
          assert_eq!(stock.total(), 15);
      }
  }
  RS
  fi
checks:
  - name: Stock and parse_line work
    run: |
      sy-test /home/learner/lab/inventory <<'RS'
      use inventory::{Stock, parse_line};

      #[test]
      fn stock() {
          let mut stock = Stock::default();
          stock.add("apples", 12);
          stock.add("pears", 4_000_000_000);
          stock.add("apples", 3);
          assert_eq!(stock.count("apples"), 15);
          assert_eq!(stock.count("plums"), 0);
          assert_eq!(stock.total(), 4_000_000_015);
      }

      #[test]
      fn lines() {
          assert_eq!(parse_line("apples 12"), Some(("apples".to_string(), 12)));
          assert_eq!(parse_line("  pears   7 "), Some(("pears".to_string(), 7)));
          assert_eq!(parse_line(""), None);
          assert_eq!(parse_line("apples"), None);
          assert_eq!(parse_line("apples many"), None);
      }
      RS
    expect: ok
    timeout: 180
  - name: cargo clippy --all-targets passes, warnings denied
    run: |
      cd /home/learner/lab/inventory
      if out=$(CARGO_BUILD_WARNINGS=deny cargo clippy --all-targets 2>&1); then echo clean
      else lints=$(echo "$out" | grep -o 'index.html#[a-z_]*' | sed 's/.*#//' | sort -u | tr '\n' ' '); echo "${lints:-$(echo "$out" | grep -m1 '^error')}"; fi
    expect: clean
    timeout: 120
  - name: The settings are in the package's files
    run: |
      cd /home/learner/lab/inventory
      python3 - <<'PY'
      import os, tomllib
      def load(p):
          return tomllib.load(open(p, "rb")) if os.path.exists(p) else {}
      lints = load("Cargo.toml").get("lints", {}).get("clippy", {})
      clippy = load("clippy.toml") or load(".clippy.toml")
      config = load(".cargo/config.toml")
      print(" ".join(f"{k}={int(k in lints)}" for k in ("pedantic", "must_use_candidate", "unwrap_used")),
            f"tests={int(clippy.get('allow-unwrap-in-tests') is True)}",
            f"warnings={config.get('build', {}).get('warnings', 'unset')}")
      PY
    expect: "pedantic=1 must_use_candidate=1 unwrap_used=1 tests=1 warnings=deny"
  - name: New code gets the team's lints
    run: |
      rm -rf /var/tmp/inventory-probe && mkdir /var/tmp/inventory-probe
      tar -C /home/learner/lab/inventory --exclude=./target -cf - . | tar -C /var/tmp/inventory-probe -xf -
      cd /var/tmp/inventory-probe
      cat >> src/lib.rs <<'RS'

      /// A probe: a cast that can't lose anything.
      pub fn probe_widen(x: u32) -> u64 {
          x as u64
      }

      /// A probe: an unwrap.
      pub fn probe_unwrap(s: &str) -> u32 {
          s.parse().unwrap()
      }

      #[cfg(test)]
      mod probe_tests {
          #[test]
          fn probe() {
              let n: u32 = "1".parse().unwrap();
              assert_eq!(n, 1);
          }
      }
      RS
      out=$(CARGO_BUILD_WARNINGS=warn cargo clippy --all-targets 2>&1)
      for l in cast_lossless unwrap_used must_use_candidate; do printf '%s=%s ' "$l" "$(echo "$out" | grep -c "index.html#$l\$")"; done
      cargo clippy -q >/dev/null 2>&1; echo "deny=$?"
      cd / && rm -rf /var/tmp/inventory-probe
    expect: "cast_lossless=1 unwrap_used=1 must_use_candidate=0 deny=101"
    timeout: 180
solution: |
  cd /home/learner/lab/inventory
  printf '\n[lints.clippy]\npedantic = { level = "warn", priority = -1 }\nmust_use_candidate = "allow"\nunwrap_used = "warn"\n' >> Cargo.toml
  printf 'allow-unwrap-in-tests = true\n' > clippy.toml
  mkdir -p .cargo && printf '[build]\nwarnings = "deny"\n' > .cargo/config.toml
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  for old, new in [
      ("map(|&n| n as u64)", "map(|&n| u64::from(n))"),
      ("pub fn parse_line(line: &str) -> (String, u32) {", "pub fn parse_line(line: &str) -> Option<(String, u32)> {"),
      ("    let item = parts.next().unwrap();\n    let count = parts.next().unwrap().parse().unwrap();\n    (item.to_string(), count)\n",
       "    let item = parts.next()?;\n    let count = parts.next()?.parse().ok()?;\n    Some((item.to_string(), count))\n"),
      ('parse_line("apples 12");', 'parse_line("apples 12").unwrap();'),
  ]:
      assert t.count(old) == 1, old
      t = t.replace(old, new)
  open(p, "w").write(t)
  PY
  cargo clippy --all-targets
```
