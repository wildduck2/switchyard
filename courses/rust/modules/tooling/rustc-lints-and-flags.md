---
id: rustc-lints-and-flags
title: "rustc's lints and flags"
summary: "Cargo runs `rustc` for you, and most of the time that's all you need. This lesson calls `rustc` by hand, on one file, to see what Cargo's settings turn into: lint levels on the command line and in attributes, `forbid` and `--cap-lints`, the `deprecated`, `must_use` and `on_unimplemented` attributes that put a library's own words in its users' warnings and errors, `--emit` to read MIR, LLVM IR and assembly, `--print` to ask the compiler about itself, `-C` codegen options and the profile settings that set them, `RUSTFLAGS` and `build.rustflags`, JSON diagnostics, `--remap-path-prefix`, and the exploit mitigations every Linux binary gets."
minutes: 45
objectives:
  - "Read `rustc -W help`, and set lint levels with `-A`, `-W`, `-D`, `-F` and `--cap-lints`, knowing how the order of the flags decides"
  - "Use `forbid` for a rule nothing below it may lift, and lint attributes with a `reason`"
  - "Write `#[deprecated]`, `#[must_use]` and `#[diagnostic::on_unimplemented]` so that a library's users get its own message"
  - "Read what the compiler makes with `--emit=mir,llvm-ir,asm`, and ask it about the target with `--print`"
  - "Map profile settings such as `overflow-checks` and `panic` to their `-C` options, and set extra flags with `RUSTFLAGS` or `build.rustflags`, knowing which one wins"
  - "Get diagnostics as JSON, remove home paths from a binary with `--remap-path-prefix`, and check a binary's exploit mitigations with `readelf`"
sources:
  - title: "The rustc book: Lints"
    url: https://doc.rust-lang.org/rustc/lints/index.html
  - title: "The rustc book: Lint Levels"
    url: https://doc.rust-lang.org/rustc/lints/levels.html
  - title: "The rustc book: Lint Groups"
    url: https://doc.rust-lang.org/rustc/lints/groups.html
  - title: "The rustc book: Command-line Arguments"
    url: https://doc.rust-lang.org/rustc/command-line-arguments.html
  - title: "The rustc book: Print Options"
    url: https://doc.rust-lang.org/rustc/command-line-arguments/print-options.html
  - title: "The rustc book: Codegen Options"
    url: https://doc.rust-lang.org/rustc/codegen-options/index.html
  - title: "The rustc book: JSON Output"
    url: https://doc.rust-lang.org/rustc/json.html
  - title: "The rustc book: Remap source paths"
    url: https://doc.rust-lang.org/rustc/remap-source-paths.html
  - title: "The rustc book: Exploit Mitigations"
    url: https://doc.rust-lang.org/rustc/exploit-mitigations.html
  - title: "The Rust Reference: Diagnostic attributes"
    url: https://doc.rust-lang.org/reference/attributes/diagnostics.html
  - title: "The Cargo Book: build.rustflags"
    url: https://doc.rust-lang.org/cargo/reference/config.html#buildrustflags
  - title: "The Cargo Book: Profiles"
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
resources:
  - title: "The rustc book: Allowed-by-default Lints"
    url: https://doc.rust-lang.org/rustc/lints/listing/allowed-by-default.html
    kind: reference
    note: "Every lint that's off until you turn it on, each with an example and the message it gives. The same book has the warn-by-default and deny-by-default lists."
  - title: "Compiler Explorer"
    url: https://godbolt.org/
    kind: tool
    note: "Paste a Rust function, pick a rustc version and flags such as `-C opt-level=3`, and read the assembly next to the source, line by line."
---

## rustc under Cargo

`rustc` is the Rust compiler. `cargo build` doesn't compile anything itself: it works out what to build and in which order, then runs `rustc` once per crate, with a long list of flags. `cargo build -v` prints each of those commands, and you've seen one: `Running` followed by `rustc --crate-name …`.

Every setting you give Cargo ends up as a `rustc` flag: `opt-level = 3` in a profile becomes `-C opt-level=3`, a `[lints]` table becomes `-W`/`-D` flags, `--release` picks a profile that adds its own. To know what those settings do, call `rustc` yourself. It compiles a single file, so there's nothing in the way.

This lesson works in two folders:

- `~/lab/thermo`: one file, `thermo.rs`, compiled with `rustc` directly. No `Cargo.toml`.
- `~/lab/meter`: a small Cargo binary, to see what Cargo passes to `rustc` and how to change it.

## The lints rustc knows

The rustc book says what a lint is in one line: "The Rust compiler contains a number of lints, and when it compiles your code, it will also run the lints." `rustc -W help` lists every one of them, for the compiler you have:

```console runnable
$ rustc -W help | head -n 13

Available lint options:
    -W <foo>           Warn about <foo>
    -A <foo>           Allow <foo>
    -D <foo>           Deny <foo>
    -F <foo>           Forbid <foo> (deny <foo> and all attempts to override)


Lint checks provided by rustc:

                                                       name  default  meaning
                                                       ----  -------  -------
                     absolute-paths-not-starting-with-crate  allow    fully qualified paths that start with a module name instead of `crate`, `self`, or an extern crate name
$ rustc -W help | grep -E '^ +(dead-code|missing-docs|unsafe-code|unused-variables|unused-results|arithmetic-overflow) '
                                               missing-docs  allow    detects missing documentation for public members
                                                unsafe-code  allow    usage of `unsafe` code and other potentially unsound constructs
                                             unused-results  allow    unused result of an expression in a statement
                                                  dead-code  warn     detect unused, unexported items
                                           unused-variables  warn     detect variables which are not used in any way
                                        arithmetic-overflow  deny     arithmetic operation overflows
$ rustc -W help | sed -n '/^Lint groups provided/,$p' | awk '/^Lint tools/ { exit } p && NF { print $1 } /^ +-+ +-+ *$/ { p = 1 }'
warnings
deprecated-safe
future-incompatible
keyword-idents
let-underscore
nonstandard-style
refining-impl-trait
rust-2018-compatibility
rust-2018-idioms
rust-2021-compatibility
rust-2024-compatibility
unknown-or-malformed-diagnostic-attributes
unused
$ rustc -W help | grep -E '^ +unused  ' | fold -s -w 100
                                        unused  unused-imports, unused-variables, 
unused-visibilities, unused-assignments, dead-code, unused-mut, unreachable-cfg-select-predicates, 
unreachable-code, unreachable-patterns, unused-must-use, unused-unsafe, path-statements, 
unused-attributes, unused-macros, unused-macro-rules, unused-allocation, unused-doc-comments, 
unused-extern-crates, unused-features, unused-labels, unused-parens, unused-braces, 
redundant-semicolons, map-unit-fn
```

- The first block is the four flags that set a level. `-W` is warn, `-A` allow, `-D` deny, `-F` forbid. Each takes a lint's name, or a group's.
- Then the table: `name`, `default` and `meaning`. The names are written with `-`, `dead-code`; in code the same lint is `dead_code`. `rustc` takes both spellings on the command line.
- The `grep` picks six lints, two from each default level:
  - `allow`: `missing-docs`, `unsafe-code` and `unused-results`. They exist, but say nothing unless you turn them on. "These lints exist mostly to be manually turned on via configuration".
  - `warn`: `dead-code` and `unused-variables`. You've seen both in every chapter of this course.
  - `deny`: `arithmetic-overflow`, for `255u8 + 1` written out as constants: the compiler can see that it overflows, and stops.
- The `awk` prints just the group names from the second table, `Lint groups provided by rustc`. A group is "several warnings through one name". `warnings` is the special one: every lint that is at the warn level at that moment, whichever lint it is. `rust-2024-compatibility` is the group `cargo fix --edition` turned on in the editions module. `unused` is the one you'll see named in notes.
- The last command prints the `unused` group's line, folded at 100 characters to fit: 24 lints, from `unused-imports` and `unused-variables` to `dead-code` and `unused-must-use`. `-D unused` sets all 24 at once.

## The warnings on one file

`thermo.rs` is a small library with two things wrong with it: a variable it never reads, and a private function nobody calls:

```console runnable
$ cat thermo.rs
//! Readings from a thermometer.

pub fn average(readings: &[f64]) -> f64 {
    let count = readings.len();
    readings.iter().sum::<f64>() / readings.len() as f64
}

fn to_fahrenheit(celsius: f64) -> f64 {
    celsius * 9.0 / 5.0 + 32.0
}
$ rustc --edition 2024 --crate-type lib thermo.rs; echo "exit=$?"
warning: unused variable: `count`
 --> thermo.rs:4:9
  |
4 |     let count = readings.len();
  |         ^^^^^ help: if this is intentional, prefix it with an underscore: `_count`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: function `to_fahrenheit` is never used
 --> thermo.rs:8:4
  |
8 | fn to_fahrenheit(celsius: f64) -> f64 {
  |    ^^^^^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: 2 warnings emitted

exit=0
```

- `--edition 2024` matters with `rustc`: "The default is 2015". Cargo passes the edition from `Cargo.toml`; by hand, you pass it.
- `--crate-type lib` builds a library. Without it `rustc` builds a binary, and `thermo.rs` has no `main`.
- `` warning: unused variable: `count` ``, at `thermo.rs:4:9`, and a suggestion: name it `_count` if it's meant to be unused.
- `` warning: function `to_fahrenheit` is never used ``: a private function is only usable inside the crate, and nothing in the crate calls it.
- `` = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default ``: the lint's name and its level, the group it's in, and why it's at that level: `on by default`, nobody set it. When something sets a level, the note says where, as you'll see below.
- `exit=0`. Warnings don't stop a build: the compiler made `libthermo.rlib`.

## Levels on the command line

Each flag sets one lint, or a group, to a level, for this run only:

```console runnable
$ rustc --edition 2024 --crate-type lib thermo.rs -W missing-docs 2>&1 | grep -E '^(warning|error)'
warning: unused variable: `count`
warning: function `to_fahrenheit` is never used
warning: missing documentation for a function
warning: 3 warnings emitted
$ rustc --edition 2024 --crate-type lib thermo.rs -D warnings 2>&1 | grep -E '^(warning|error)'
error: unused variable: `count`
error: function `to_fahrenheit` is never used
error: aborting due to 2 previous errors
$ rustc --edition 2024 --crate-type lib thermo.rs -D unused -A unused-variables 2>&1 | grep -E '^(warning|error)'
error: function `to_fahrenheit` is never used
error: aborting due to 1 previous error
$ rustc --edition 2024 --crate-type lib thermo.rs -A unused-variables -D unused 2>&1 | grep -E '^(warning|error)'
error: unused variable: `count`
error: function `to_fahrenheit` is never used
error: aborting due to 2 previous errors
$ rustc --edition 2024 --crate-type lib thermo.rs --cap-lints allow; echo "exit=$?"
exit=0
```

- `-W missing-docs` turns on an allowed lint: `warning: missing documentation for a function`. `average` is public and has no `///` comment. Three warnings now.
- `-D warnings` makes every warning an error: the same two messages start with `error:`, and `error: aborting due to 2 previous errors` means no library was built. This is the flag CI jobs used to use, before Cargo's `build.warnings`.
- `-D unused -A unused-variables`: deny the whole `unused` group, then allow one lint inside it. Only the dead function is an error; the unused variable says nothing at all, not even a warning. "The order of these command line arguments is taken into account": the last flag that names a lint, itself or through its group, decides.
- `-A unused-variables -D unused`, the same two flags the other way round: now `-D unused` comes last, and covers `unused-variables` too. Both are errors.
- `--cap-lints allow`: the most any lint may be is `allow`. Nothing is printed, and `exit=0`. A cap is a ceiling, not a level: it lowers a `deny` to the cap, and leaves a lower level alone. Cargo uses it on every dependency: "it will pass --cap-lints allow when compiling your dependencies, so that if they have any warnings, they do not pollute the output of your build." That's why a crate from crates.io never shows you its warnings.

The rustc book's levels, from lowest to highest, are `allow`, `expect`, `warn`, `force-warn`, `deny` and `forbid`. `expect` is the one Clippy's lesson used; it has no flag, "This level can only be defined via the #[expect] attribute". `force-warn` is `warn` that nothing can change, not even `--cap-lints`.

## Levels in the code, and forbid

The same levels work as attributes. `#![deny(missing_docs)]` with `!` sets the level for the whole crate; `#[allow(…)]` without `!` sets it for the one item it's on. The rule between them: "attributes at a lower-level in the syntax tree take precedence over attributes at a higher level". So a crate can deny a lint and one function can allow it again.

Except with `forbid`. `thermo.rs` now forbids unsafe code for the crate, and one function tries to allow it for itself:

```console runnable
$ cat thermo.rs
//! Readings from a thermometer.
#![forbid(unsafe_code)]
#![deny(missing_docs)]

/// The average of `readings`.
pub fn average(readings: &[f64]) -> f64 {
    readings.iter().sum::<f64>() / readings.len() as f64
}

/// The first reading, without a bounds check.
#[allow(unsafe_code)]
pub fn first(readings: &[f64]) -> f64 {
    unsafe { *readings.get_unchecked(0) }
}
$ rustc --edition 2024 --crate-type lib thermo.rs; echo "exit=$?"
error[E0453]: allow(unsafe_code) incompatible with previous forbid
  --> thermo.rs:11:9
   |
 2 | #![forbid(unsafe_code)]
   |           ----------- `forbid` level set here
...
11 | #[allow(unsafe_code)]
   |         ^^^^^^^^^^^ overruled by previous forbid

error: usage of an `unsafe` block
  --> thermo.rs:13:5
   |
13 |     unsafe { *readings.get_unchecked(0) }
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
note: the lint level is defined here
  --> thermo.rs:2:11
   |
 2 | #![forbid(unsafe_code)]
   |           ^^^^^^^^^^^

error: aborting due to 2 previous errors

For more information about this error, try `rustc --explain E0453`.
exit=1
```

- `#![forbid(unsafe_code)]` sets `unsafe_code` to forbid: an error, like `deny`, but "the 'forbid' level can not be overridden to be anything lower than an error".
- `#![deny(missing_docs)]` is a second crate-wide rule: every public item needs a `///` comment, which is why `first` has one.
- `error[E0453]: allow(unsafe_code) incompatible with previous forbid`: the `#[allow]` itself is the first error. The two labels show both ends: `` `forbid` level set here `` on line 2, `overruled by previous forbid` on line 11.
- `` error: usage of an `unsafe` block ``: the lint fires anyway, on line 13. `note: the lint level is defined here` points back at line 2, the `forbid`.
- `exit=1`: no library.

`deny` would have let `#[allow(unsafe_code)]` win on that one function. With `forbid`, a reviewer who reads `#![forbid(unsafe_code)]` at the top of `lib.rs` knows there's no `unsafe` anywhere in the crate, without reading the rest. Many libraries start with that line.

Every lint attribute takes a `reason`, which the compiler prints with the lint: "This reason will be displayed as part of the lint message, if the lint is emitted at the defined level." `#[allow(dead_code, reason = "only the tests call it")]` explains itself to the next reader.

## A library's own words: deprecated and must_use

Lints aren't only for the crate that sets them. Two attributes on a library's items make the compiler warn the library's users, in the library's words.

`thermo.rs` grows into a library with a history. `average` came first, and divides by zero on an empty slice; `mean` replaces it. `Sensor` is a trait for later. The library is built as an rlib, and `main.rs` uses it, as another crate would:

```console runnable
$ cat thermo.rs
//! Readings from a thermometer.

/// The average of `readings`.
#[deprecated(since = "0.2.0", note = "an empty slice gives NaN: use `mean`, which returns an Option")]
pub fn average(readings: &[f64]) -> f64 {
    readings.iter().sum::<f64>() / readings.len() as f64
}

/// The mean of `readings`, or None when there are none.
#[must_use = "the mean is computed, not stored anywhere"]
pub fn mean(readings: &[f64]) -> Option<f64> {
    if readings.is_empty() {
        None
    } else {
        Some(readings.iter().sum::<f64>() / readings.len() as f64)
    }
}

/// A sensor that gives readings in degrees Celsius.
#[diagnostic::on_unimplemented(
    message = "`{Self}` isn't a sensor",
    label = "this needs to implement `Sensor`",
    note = "a sensor implements `read`, which returns degrees Celsius"
)]
pub trait Sensor {
    /// The current temperature.
    fn read(&self) -> f64;
}

/// Reads `sensor` once.
pub fn sample(sensor: &impl Sensor) -> f64 {
    sensor.read()
}
$ rustc --edition 2024 --crate-type lib thermo.rs && ls
libthermo.rlib
thermo.rs
$ cat main.rs
fn main() {
    let readings = [20.5, 21.0, 22.5];
    println!("{}", thermo::average(&readings));
    thermo::mean(&readings);
}
$ rustc --edition 2024 main.rs --extern thermo=libthermo.rlib; echo "exit=$?"
warning: use of deprecated function `thermo::average`: an empty slice gives NaN: use `mean`, which returns an Option
 --> main.rs:3:28
  |
3 |     println!("{}", thermo::average(&readings));
  |                            ^^^^^^^
  |
  = note: `#[warn(deprecated)]` on by default

warning: unused return value of `mean` that must be used
 --> main.rs:4:5
  |
4 |     thermo::mean(&readings);
  |     ^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: the mean is computed, not stored anywhere
  = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
  |
4 |     let _ = thermo::mean(&readings);
  |     +++++++

warning: 2 warnings emitted

exit=0
```

- `#[deprecated(since = "0.2.0", note = "…")]` marks `average` as on its way out. `since` is the version that deprecated it: "rustc does not currently interpret the string", but rustdoc shows it. `note` is the part users read: why, and what to use instead.
- `#[must_use = "…"]` on `mean`: calling `mean` and dropping its result is a mistake, since computing it is all `mean` does.
- `rustc … thermo.rs && ls` builds `libthermo.rlib`, the library file. With Cargo it would sit in `target/debug/deps`.
- `--extern thermo=libthermo.rlib` tells `rustc` that the crate `thermo` is that file. That's what Cargo passes for every dependency.
- `` warning: use of deprecated function `thermo::average`: an empty slice gives NaN: use `mean`, which returns an Option ``: the note, word for word, after a colon. The lint is `deprecated`, a warning by default.
- `` warning: unused return value of `mean` that must be used ``, then `= note: the mean is computed, not stored anywhere`: the attribute's message, as a note. The lint is `unused_must_use`, in the `unused` group.
- `` help: use `let _ = ...` to ignore the resulting value ``: if dropping the value is really meant, `let _ =` says so and silences it.
- `exit=0`: both are warnings. A user who sets `-D warnings` gets errors.

`#[must_use]` also goes on types: `Result` has it, which is why an ignored `Result` warns. And it has a blind spot the Reference spells out: "Wrapping the result of a #[must_use] function in certain expressions can suppress the fn-based check". `Some(mean(&r));` doesn't warn, because the statement's value comes from `Some`, not from `mean`.

## A library's own errors: on_unimplemented

When a type doesn't implement a trait that a function needs, the compiler's error is `the trait bound … is not satisfied`, true and not very helpful to someone who has never heard of the trait. `#[diagnostic::on_unimplemented]` on the trait replaces it. `main.rs` now passes a `Window` to `sample`, which wants a `Sensor`:

```console runnable
$ cat main.rs
struct Window;

fn main() {
    println!("{}", thermo::sample(&Window));
}
$ rustc --edition 2024 main.rs --extern thermo=libthermo.rlib; echo "exit=$?"
error[E0277]: `Window` isn't a sensor
  --> main.rs:4:35
   |
 4 |     println!("{}", thermo::sample(&Window));
   |                    -------------- ^^^^^^^ this needs to implement `Sensor`
   |                    |
   |                    required by a bound introduced by this call
   |
help: the trait `Sensor` is not implemented for `Window`
  --> main.rs:1:1
   |
 1 | struct Window;
   | ^^^^^^^^^^^^^
   = note: a sensor implements `read`, which returns degrees Celsius
note: required by a bound in `thermo::sample`
  --> thermo.rs:31:29
   |
31 | pub fn sample(sensor: &impl Sensor) -> f64 {
   |                             ^^^^^^ required by this bound in `sample`

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0277`.
exit=1
```

- `` error[E0277]: `Window` isn't a sensor ``: the attribute's `message`, with `{Self}` replaced by the type that's missing the trait. E0277 is the error code for a missing trait.
- `` ^^^^^^^ this needs to implement `Sensor` ``: the `label`, under the argument that's wrong.
- `` = note: a sensor implements `read`, which returns degrees Celsius ``: the `note`. "The note option can appear several times, which results in several note messages being emitted."
- The rest is the compiler's own: `required by a bound introduced by this call`, and `` note: required by a bound in `thermo::sample` `` with the line in `thermo.rs` that asks for `impl Sensor`.

The `diagnostic` namespace holds attributes that only change messages. "The hints provided by these attributes are not guaranteed to be used", and a bad one is a warning, never an error, so a library can use them without risking its users' builds. The Reference documents one more, `#[diagnostic::do_not_recommend]`, which keeps an impl out of the compiler's suggestions when it would mislead.

## What the compiler makes: --emit

`rustc` doesn't go from source to machine code in one step. It lowers the code to MIR, its own intermediate form, where the borrow checker runs; then to LLVM IR, which LLVM optimizes; then LLVM writes the machine code. `--emit` saves each stage to a file, for one function that turns tenths of a degree Celsius into tenths of a degree Fahrenheit:

```console runnable
$ cat thermo.rs
//! Readings from a thermometer.

/// `celsius` in tenths of a degree, as tenths of a degree Fahrenheit.
#[inline(never)]
pub fn to_fahrenheit(celsius: i32) -> i32 {
    celsius * 9 / 5 + 320
}
$ rustc --edition 2024 --crate-type lib -C opt-level=3 --emit=asm,llvm-ir,mir,metadata thermo.rs && ls
libthermo.rmeta
thermo.ll
thermo.mir
thermo.rs
thermo.s
$ sed -n '/^fn to_fahrenheit/,/^}/p' thermo.mir
fn to_fahrenheit(_1: i32) -> i32 {
    debug celsius => _1;
    let mut _0: i32;
    let mut _2: i32;
    let mut _3: i32;

    bb0: {
        StorageLive(_2);
        StorageLive(_3);
        _3 = Mul(copy _1, const 9_i32);
        _2 = Div(move _3, const 5_i32);
        StorageDead(_3);
        _0 = Add(move _2, const 320_i32);
        StorageDead(_2);
        return;
    }
}
$ grep -A 6 '^define' thermo.ll
define noundef range(i32 -429496409, 429497050) i32 @_RNvCs6lBhg3GBa0M_6thermo13to_fahrenheit(i32 noundef %celsius) unnamed_addr #0 !guid !4 {
start:
  %_3 = mul i32 %celsius, 9
  %_2 = sdiv i32 %_3, 5
  %_0 = add nsw i32 %_2, 320
  ret i32 %_0
}
$ grep -v -E '^\s*\.cfi' thermo.s | grep -A 9 'to_fahrenheit:$'
_RNvCs6lBhg3GBa0M_6thermo13to_fahrenheit:
	add	w8, w0, w0, lsl #3
	mov	w9, #26215
	movk	w9, #26214, lsl #16
	smull	x8, w8, w9
	asr	x9, x8, #33
	add	x8, x9, x8, lsr #63
	add	w0, w8, #320
	ret
.Lfunc_end0:
$ rustc --edition 2024 --crate-type lib -C opt-level=3 -C overflow-checks=on --emit=asm=- thermo.rs | grep -v -E '^\s*\.cfi' | grep -A 17 'to_fahrenheit:$'
_RNvCs6lBhg3GBa0M_6thermo13to_fahrenheit:
	sxtw	x8, w0
	add	x8, x8, w0, sxtw #3
	cmp	x8, w8, sxtw
	b.ne	.LBB0_2
	mov	w9, #26215
	movk	w9, #26214, lsl #16
	smull	x8, w8, w9
	asr	x9, x8, #33
	add	x8, x9, x8, lsr #63
	add	w0, w8, #320
	ret
.LBB0_2:
	stp	x29, x30, [sp, #-16]!
	mov	x29, sp
	adrp	x0, .Lanon.d67eeb109d7e05034dba2febda105cec.1
	add	x0, x0, :lo12:.Lanon.d67eeb109d7e05034dba2febda105cec.1
	bl	_RNvNtNtCslpfLnFkgLmC_4core9panicking11panic_const24panic_const_mul_overflow
```

- `#[inline(never)]` keeps the function a function. Without it, `rustc` marks a function this small as one to inline into the crates that call it, and builds no machine code for it in the library at all: the `.s` file would have no `to_fahrenheit` in it.
- `-C opt-level=3` is the optimization level of a release build.
- `--emit=asm,llvm-ir,mir,metadata` writes four files: `thermo.s` (assembly), `thermo.ll` (LLVM IR), `thermo.mir` (MIR) and `libthermo.rmeta` (the metadata other crates read). No `.rlib`: "link" isn't in the list, and `link` is the default only "if --emit is not specified".
- **MIR**: `_1` is the parameter `celsius`, `_0` the return value, and `_2`, `_3` temporaries. `bb0` is a basic block, a run of statements with no jumps in it. `Mul`, `Div`, `Add`: the expression as three steps, in order. `StorageLive` and `StorageDead` mark when a temporary exists. There's no overflow check in it: this build has none.
- **LLVM IR**: `define … i32 @_RNvCs6lBhg3GBa0M_6thermo13to_fahrenheit(i32 noundef %celsius)`: a function taking and returning a 32-bit integer. The long name is the symbol, mangled: `6thermo` and `13to_fahrenheit` are the crate and function names, each after its length, and the hash in the middle tells apart two versions of a crate. `mul`, `sdiv` (signed division), `add nsw` (an add LLVM may assume doesn't overflow, so it can optimize around it), `ret`.
- **Assembly**, for this machine's processor, an `aarch64`:
  - `add w8, w0, w0, lsl #3` is `celsius + celsius * 8`, which is `celsius * 9`, without a multiply.
  - The next five lines divide by 5. Division is slow, so LLVM multiplies by a constant instead: `#26214` and `#26215` build `0x66666667`, about 2³³/5. `smull` multiplies, `asr #33` shifts the result back down, and `add …, lsr #63` corrects the rounding for negative numbers, so `-7 / 5` is `-1`, as Rust's `/` says.
  - `add w0, w8, #320` adds 320, and `ret` returns, with the result in `w0`.
- The last command builds with `-C overflow-checks=on`, and `--emit=asm=-` writes the assembly to standard output instead of a file. Three lines are new: `cmp` and `b.ne` check whether `celsius * 9` still fits in 32 bits, and if not, jump to `.LBB0_2`, which calls `panic_const_mul_overflow`, the panic you'd see as `attempt to multiply with overflow`. There's no check for the `+ 320`: after dividing by 5, LLVM can prove it never overflows, and drops it.

You won't read assembly every day. `--emit` is for the day you need to know whether a check, a copy or a call is really there, in the code that runs.

## Asking the compiler: --print

`--print` makes `rustc` answer a question and compile nothing. "Specifying an option will usually disable the --emit step and will only print the requested information.":

```console runnable
$ rustc --print host-tuple
aarch64-unknown-linux-gnu
$ rustc --print sysroot
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu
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
$ rustc --print target-list | wc -l && rustc --print target-list | grep -E '^(aarch64|x86_64)-unknown-linux-(gnu|musl)$'
331
aarch64-unknown-linux-gnu
aarch64-unknown-linux-musl
x86_64-unknown-linux-gnu
x86_64-unknown-linux-musl
$ rustc --print target-cpus | head -n 6
Available CPUs for this target:
    native          - Select the CPU of the current host (currently generic).
    a64fx
    ampere1
    ampere1a
    ampere1b
$ rustc --print crate-name --print file-names --crate-type lib --crate-type cdylib thermo.rs
thermo
libthermo.rlib
libthermo.so
```

- `host-tuple`: the target this compiler runs on, `aarch64-unknown-linux-gnu`: the processor, the vendor (`unknown`), the system and the C library (`gnu`, glibc).
- `sysroot`: where the toolchain lives. Under rustup, that's `~/.rustup/toolchains/` and the toolchain's name, `1.99.0-aarch64-unknown-linux-gnu`. The standard library's `.rlib` files are under it.
- `cfg`: every `cfg` value set for this target, what `#[cfg(…)]` tests against. `target_os="linux"`, `target_arch="aarch64"`, `target_pointer_width="64"`, `unix`. `debug_assertions` is there because no `-C opt-level` was given, and level 0 "also turns on cfg(debug_assertions)". `panic="unwind"` is the panic strategy. The conditional compilation lesson uses these.
- `target-list`: every target this `rustc` can build for, 331 of them, from the four Linux ones shown to Windows, macOS, WebAssembly and microcontrollers. Building for one needs its standard library, `rustup target add` and the target's name.
- `target-cpus`: the processors LLVM can tune for, for this target. `native` is the one this program runs on. `currently generic` says LLVM didn't recognize this sandbox's processor, so `native` would mean `generic` here.
- `--print crate-name --print file-names` with two `--crate-type` flags: the crate is `thermo`, and building it would make `libthermo.rlib` (for Rust crates) and `libthermo.so` (a `cdylib`, a shared library for C and other languages). Several `--print` flags answer in the order given.

## Profiles are codegen options

Codegen options are the `-C` flags, `C` for codegen, code generation: "All of these options are passed to rustc via the -C flag". `rustc -C help` lists them. A Cargo profile is mostly a list of them. `~/lab/meter` adds a reading from its command line to 10, as a `u8`, and has a `Log` value whose `Drop` prints `log flushed`, the way a real program flushes a log file on the way out:

```console runnable
$ cat src/main.rs
struct Log;

impl Drop for Log {
    fn drop(&mut self) {
        eprintln!("log flushed");
    }
}

fn main() {
    let _log = Log;
    let reading: u8 = std::env::args().nth(1).and_then(|a| a.parse().ok()).unwrap_or(0);
    let total = reading + std::hint::black_box(10u8);
    println!("total: {total}");
}
$ cargo build --release -v 2>&1 | grep -o -E -- '-C [a-z-]+=[a-z0-9-]+' | sort -u
-C embed-bitcode=no
-C extra-filename=-5f6307c1d8658a7a
-C metadata=08902a6bb08908aa
-C opt-level=3
-C strip=debuginfo
$ ./target/release/meter 200; ./target/release/meter 250; echo "exit=$?"
total: 210
log flushed
total: 4
log flushed
exit=0
$ cargo build -v 2>&1 | grep -o -E -- '-C [a-z-]+=[a-z0-9-]+' | sort -u
-C debuginfo=2
-C embed-bitcode=no
-C extra-filename=-32f97b8490c1f56b
-C metadata=a79164a4b5338221
$ ./target/debug/meter 250; echo "exit=$?"

thread 'main' (23486) panicked at src/main.rs:12:17:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
log flushed
exit=101
```

- `std::hint::black_box(10u8)` hides the 10 from the optimizer, so it can't work the answer out at compile time and skip the code this lesson is about.
- `cargo build --release -v` prints the `rustc` command, and the `grep -o` picks out the `-C` flags:
  - `-C opt-level=3`: the release profile's `opt-level = 3`.
  - `-C strip=debuginfo`: the release profile asks for no debug info, so Cargo also removes the debug info the standard library comes with, for a smaller binary.
  - `-C embed-bitcode=no`: "Cargo uses -C embed-bitcode=no whenever possible", since nothing here needs LLVM bitcode inside the library files.
  - `-C metadata=…` and `-C extra-filename=…`: Cargo's hash of the crate and its settings. `metadata` goes into the mangled symbol names, `extra-filename` into the output file's name.
- `meter 200` prints `total: 210`. `meter 250` prints `total: 4`: 260 doesn't fit in a `u8`, and with no overflow checks the add wraps around, 260 - 256. A wrong answer, silently, and `exit=0`. `log flushed` prints both times.
- The debug build's flags: `-C debuginfo=2`, full debug info, and no `opt-level`, so level 0. Level 0 turns on debug assertions, and "If not specified, overflow checks are enabled if debug-assertions are enabled".
- `target/debug/meter 250` panics: `attempt to add with overflow` at `src/main.rs:12:17`. `log flushed` is printed after it: a panic unwinds the stack, dropping each value on it, `_log` included. `exit=101` is a Rust panic's exit status.

## overflow-checks and panic = "abort"

Two settings in `[profile.release]`: keep the overflow checks in the release build, and end the process on a panic instead of unwinding:

```console runnable
$ tail -n 3 Cargo.toml
[profile.release]
overflow-checks = true
panic = "abort"
$ cargo build --release -v 2>&1 | grep -o -E -- '-C [a-z-]+=[a-z0-9-]+' | sort -u
-C embed-bitcode=no
-C extra-filename=-7cd0184ce70bc67e
-C metadata=4491843e8a15a896
-C opt-level=3
-C overflow-checks=on
-C panic=abort
-C strip=debuginfo
$ ./target/release/meter 250; echo "exit=$?"

thread 'main' (23511) panicked at src/main.rs:12:17:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Aborted
exit=134
```

- The flags now include `-C overflow-checks=on` and `-C panic=abort`: one `-C` option per profile setting, named almost the same.
- `meter 250` panics, as the debug build did: an overflow in production is now a crash with a message, not a wrong number.
- `Aborted` is the shell reporting that the process was killed by the `SIGABRT` signal, and `exit=134` is 128 + 6, the signal's number. With `panic = "abort"` there's no unwinding: "abort: terminate the process upon panic".
- No `log flushed`. Without unwinding, no `Drop` runs. A program that relies on `Drop` to save its work loses it on a panic.

What `panic = "abort"` buys is a smaller, slightly faster binary: no landing pads, the cleanup code that runs each `Drop` while the stack unwinds. Tests ignore it, "The rustc test harness currently requires unwind behavior". Overflow checks cost a compare and a branch per operation, as the assembly above showed; plenty of programs keep them in release.

## RUSTFLAGS and build.rustflags

A flag that no profile setting covers goes in `RUSTFLAGS`, an environment variable Cargo adds to every `rustc` it runs, or in `build.rustflags` in `.cargo/config.toml`. `-C target-cpu=native` is the usual example: "This instructs rustc to generate code specifically for a particular processor", the one doing the build, with every instruction it has. The binary may then crash with an illegal instruction on an older processor.

```console runnable
$ RUSTFLAGS='-C target-cpu=native' cargo build --release -v 2>&1 | grep -E 'Compiling|Running' | grep -o -E 'Compiling .*|-C target-cpu=[a-z]+'
Compiling meter v0.1.0 (/home/learner/lab/meter)
-C target-cpu=native
$ cargo build --release -v 2>&1 | grep -E 'Compiling|Fresh|Finished'
       Fresh meter v0.1.0 (/home/learner/lab/meter)
    Finished `release` profile [optimized] target(s) in 0.00s
$ ls target/release/deps | grep -E '^meter-[0-9a-f]+$'
meter-5f6307c1d8658a7a
meter-6172c4609f393d71
meter-7cd0184ce70bc67e
$ cat .cargo/config.toml
[build]
rustflags = ["-C", "target-cpu=native"]
$ cargo build --release -v 2>&1 | grep -o -E '(Compiling|Fresh) .*|-C target-cpu=[a-z]+'
Fresh meter v0.1.0 (/home/learner/lab/meter)
$ RUSTFLAGS='-C debug-assertions' cargo build --release -v 2>&1 | grep -o -E -- '-C (target-cpu|debug-assertions)[=a-z]*'
-C debug-assertions
```

- `RUSTFLAGS='-C target-cpu=native' cargo build --release -v`: `Compiling meter`, and `-C target-cpu=native` in the command. Cargo recompiled, because the flags changed.
- The next build, without `RUSTFLAGS`: `Fresh meter`. Nothing recompiled. Cargo doesn't throw the old build away when the flags change: `ls target/release/deps` shows three `meter-` binaries, one per set of flags so far (no checks; checks and abort; and that one with `native`). Changing flags back and forth costs nothing after the first time.
- `.cargo/config.toml` with `[build]` and `rustflags = ["-C", "target-cpu=native"]`: the same flags, from a file. `Fresh`: Cargo has a build with exactly these flags.
- `RUSTFLAGS='-C debug-assertions'` with that file still there: the command has `-C debug-assertions`, and no `target-cpu`. `RUSTFLAGS` didn't add to `build.rustflags`, it replaced it. "There are four mutually exclusive sources of extra flags. They are checked in order, with the first one being used", and the order is `CARGO_ENCODED_RUSTFLAGS`, then `RUSTFLAGS`, then `target.<triple>.rustflags` and `target.<cfg>.rustflags`, then `build.rustflags`.

Cargo's advice on what to put there: "It is not recommended to pass in flags that Cargo itself usually manages. For example, the flags driven by profiles are best handled by setting the appropriate profile setting." `opt-level`, `debuginfo`, `overflow-checks` and `panic` all belong in `[profile.*]`; `RUSTFLAGS` is for the rest.

## Diagnostics for programs

`--error-format` changes how messages are written. Editors and CI tools read the JSON one:

```console runnable
$ cat thermo.rs
pub fn average(readings: &[f64]) -> f64 {
    let count = readings.len();
    readings.iter().sum::<f64>() / readings.len() as f64
}
$ rustc --edition 2024 --crate-type lib --error-format=short thermo.rs
thermo.rs:2:9: warning: unused variable: `count`: help: if this is intentional, prefix it with an underscore: `_count`
warning: 1 warning emitted
$ rustc --edition 2024 --crate-type lib --error-format=json thermo.rs 2>&1 | head -n 1 | python3 -c 'import json, sys; d = json.load(sys.stdin); print(sorted(d)); print(d["level"], d["code"]["code"], d["message"]); s = d["spans"][0]; print(s["file_name"], s["line_start"], s["column_start"], s["text"][0]["text"].strip())'
['$message_type', 'children', 'code', 'level', 'message', 'rendered', 'spans']
warning unused_variables unused variable: `count`
thermo.rs 2 9 let count = readings.len();
```

- `--error-format=short`: one line per message, `file:line:column: level: message`, with the help on the same line. Easy to `grep`.
- `--error-format=json`: one JSON object per line, on stderr. "JSON messages are emitted one per line to stderr." The Python one-liner reads the first one:
  - The keys: `$message_type` (here `diagnostic`), `level`, `code`, `message`, `spans` (where), `children` (the notes and help) and `rendered`, the human text as it would have been printed.
  - `` warning unused_variables unused variable: `count` ``: the level, the lint as `code`, and the message.
  - The span: file `thermo.rs`, line 2, column 9, and the line of code itself.

`cargo build --message-format=json` passes the same option down, wrapped in Cargo's own messages. That's how rust-analyzer puts Clippy's warnings under the code in VS Code: it runs `cargo clippy` with a JSON `--message-format` and reads the spans.

## Paths in a binary: --remap-path-prefix

A binary built with debug info knows where its source files were, so that a backtrace or a debugger can show you the line. That's the full path on the machine that built it, home folder and all. For a program you ship, that's a detail about your machine in every copy:

```console runnable
$ tail -n 4 Cargo.toml
[profile.release]
overflow-checks = true
panic = "abort"
debug = "line-tables-only"
$ cargo build --release 2>&1 | tail -n 1 && strings target/release/meter | grep -c /home/learner
    Finished `release` profile [optimized + debuginfo] target(s) in 0.07s
14
$ strings target/release/meter | grep /home/learner | grep -v rustlib
/home/learner/lab/meter
$ strings target/release/meter | grep /home/learner | grep rustlib | head -n 3
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/sys
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src
$ RUST_BACKTRACE=1 ./target/release/meter 250 2>&1 | grep -E 'panicked|meter::main|at .*main.rs'
thread 'main' (23636) panicked at src/main.rs:12:17:
             at ./src/main.rs:12:17
Aborted
$ RUSTFLAGS='--remap-path-prefix=/home/learner=~' cargo build --release 2>&1 | tail -n 1 && strings target/release/meter | grep -c /home/learner
    Finished `release` profile [optimized + debuginfo] target(s) in 0.07s
0
$ strings target/release/meter | grep -E '^~/lab' | head -n 3
~/lab/meter
$ RUST_BACKTRACE=1 ./target/release/meter 250 2>&1 | grep -E 'panicked|meter::main|at .*main.rs'
thread 'main' (23667) panicked at src/main.rs:12:17:
             at ~/lab/meter/src/main.rs:12:17
Aborted
$ cargo build --release 2>&1 | head -n 4
error: failed to parse manifest at `/home/learner/lab/meter/Cargo.toml`

Caused by:
  feature `trim-paths` is required
```

- `debug = "line-tables-only"` in `[profile.release]`: the smallest debug info that gives a backtrace "filename/line number info, but not anything else".
- `strings target/release/meter | grep -c /home/learner`: 14 strings with the home folder in them. One is the project, `/home/learner/lab/meter`. The rest are the standard library's sources, inside the toolchain under `~/.rustup`.
- `RUST_BACKTRACE=1 ./target/release/meter 250`: the backtrace shows `at ./src/main.rs:12:17`, from the debug info. `Aborted`: still `panic = "abort"`.
- `RUSTFLAGS='--remap-path-prefix=/home/learner=~'`: replace `/home/learner` at the start of any path with `~`. "It takes a value of the form FROM=TO where a path prefix equal to FROM is rewritten to the value TO." Count: 0. `strings` finds `~/lab/meter` instead, and the backtrace shows `at ~/lab/meter/src/main.rs:12:17`.
- The panic message says `src/main.rs:12:17` either way: Cargo passes source paths relative to the package, and those were never absolute.
- `trim-paths = "all"` is the profile setting meant to do this for you. On stable Cargo it's an error: ``feature `trim-paths` is required``. It's still unstable, so the flag is the way for now. The `sed` takes the line out again.

The replacement "is purely textual". A build machine usually maps its own checkout folder to something fixed, such as `/build`, so that two builds of the same commit on two machines produce the same bytes. That's a reproducible build, which lets anyone check that a binary came from the source it claims.

## The exploit mitigations

Safe Rust can't overflow a buffer. `unsafe` code, and C libraries linked into a program, can. Every Linux binary `rustc` builds also gets the same defenses a C compiler adds, which make a memory bug much harder to turn into an attack. The rustc book lists them, with how to check each one with `readelf`, a tool that prints an ELF binary's headers:

```console runnable
$ readelf -h target/release/meter | grep Type:
  Type:                              DYN (Position-Independent Executable file)
$ readelf -l -W target/release/meter | grep -E 'GNU_STACK|GNU_RELRO'
  GNU_STACK      0x000000 0x0000000000000000 0x0000000000000000 0x000000 0x000000 RW  0x10
  GNU_RELRO      0x04df30 0x000000000005df30 0x000000000005df30 0x0020d0 0x0020d0 R   0x1
$ readelf -d target/release/meter | grep -E 'FLAGS'
 0x000000000000001e (FLAGS)              BIND_NOW
 0x000000006ffffffb (FLAGS_1)            Flags: NOW PIE
```

- `Type: DYN (Position-Independent Executable file)`: a position-independent executable. The program can be loaded at a different random address each run, which makes it hard for an attack to know where any code is. "An executable with an object type of ET_DYN (i.e., shared object) and not ET_EXEC (i.e., executable) is a position-independent executable".
- `GNU_STACK … RW`: the stack is readable and writable, but not executable, no `E` in the flags. Bytes written onto the stack can't be run as code.
- `GNU_RELRO … R`: once the dynamic loader has written the addresses of library functions and data into the program, those pages are made read-only, so they can't be overwritten to redirect calls.
- `FLAGS BIND_NOW` and `FLAGS_1 NOW PIE`: every library function is resolved when the program starts, so the whole table can be read-only from then on. The book calls the two together full RELRO. `PIE` is the position-independent executable again.

All of these are on by default; you don't set anything. Integer overflow checks are on the rustc book's list too, "enabled when debug assertions are enabled", which is the `overflow-checks` setting from earlier. The book's table also has a stack protector and control-flow protection, which need a nightly compiler and `-Z` flags. "Stack smashing protection" there says "No, -Z stack-protector": not on stable yet.

## Check yourself

```quiz
id: flag-order
question: "`thermo.rs` has an unused variable and an unused function. What does `rustc --crate-type lib thermo.rs -A unused-variables -D unused` report?"
options:
  - text: "Two errors: `-D unused` comes last, and the `unused` group includes `unused-variables`"
    correct: true
  - text: "One error, for the function: `-A unused-variables` allows the variable"
    why: "That's the result with the flags the other way round, `-D unused -A unused-variables`. The last flag that names a lint, itself or through a group, decides."
  - text: "Nothing: `-A` silences everything after it"
    why: "`-A` allows the one lint it names, and only until a later flag sets it again."
explain: "\"The order of these command line arguments is taken into account\". To deny a group but one of its lints, put the group first and the exception after it."
```

```quiz
id: forbid
question: "A crate starts with `#![forbid(unsafe_code)]`, and one function has `#[allow(unsafe_code)]` and an `unsafe` block. What happens?"
options:
  - text: "Two errors: E0453 for the `allow`, and the `unsafe_code` lint on the block"
    correct: true
  - text: "The function compiles: the attribute closest to the code wins"
    why: "That's how `deny` works. `forbid` is the level nothing below it can lower."
  - text: "A warning, since `allow` and `forbid` cancel out"
    why: "Nothing cancels: \"the 'forbid' level can not be overridden to be anything lower than an error\"."
explain: "`#![forbid(unsafe_code)]` at the top of `lib.rs` promises there's no `unsafe` anywhere in the crate. With `deny`, one `#[allow]` could break that promise."
```

```quiz
id: must-use
question: "A library puts `#[must_use]`, with a message, on `pub fn mean`. A user writes `thermo::mean(&readings);` on its own line. What do they get?"
options:
  - text: "The `unused_must_use` warning, with the library's message as a note"
    correct: true
  - text: "An error: the result must be used"
    why: "`unused_must_use` is a warning by default. It becomes an error only if the user's crate denies it, with `-D warnings` for example."
  - text: "Nothing: `must_use` only works on types, such as `Result`"
    why: "It works on functions too. On a type, it warns wherever a value of that type is dropped unused."
explain: "`let _ = thermo::mean(&readings);` says the value is dropped on purpose, and silences it."
```

```quiz
id: rustflags-wins
question: "`.cargo/config.toml` has `[build]` with `rustflags = [\"-C\", \"target-cpu=native\"]`. Someone runs `RUSTFLAGS='-C debug-assertions' cargo build`. Which flags does `rustc` get?"
options:
  - text: "Only `-C debug-assertions`: `RUSTFLAGS` is used instead of `build.rustflags`"
    correct: true
  - text: "Both: Cargo joins the two lists"
    why: "\"There are four mutually exclusive sources of extra flags. They are checked in order, with the first one being used\". `RUSTFLAGS` comes before `build.rustflags`."
  - text: "Only `-C target-cpu=native`: the project's file wins over the environment"
    why: "It's the other way round: the environment variable comes first."
explain: "The `-v` output shows exactly what `rustc` got. Only the `target.*.rustflags` entries are joined together; the four sources never are."
```

```quiz
id: abort-drop
question: "A release build with `panic = \"abort\"` panics. The program has a value whose `Drop` flushes a log file. What happens?"
options:
  - text: "The panic message prints, the process is killed with SIGABRT, and `Drop` never runs"
    correct: true
  - text: "The stack unwinds as usual, then the process aborts"
    why: "Aborting means not unwinding: no stack frame is cleaned up, so no value is dropped."
  - text: "Nothing prints: abort skips the panic hook"
    why: "That's `immediate-abort`. With `abort`, the message prints first, then the process ends."
explain: "The shell reports `Aborted`, and the exit status is 134, 128 + 6, SIGABRT's number. A program that needs its `Drop` code on a panic needs `panic = \"unwind\"`, the default."
```

```quiz
id: cap-lints
question: "A crate from crates.io has code that gives warnings. Why don't you see them when you build your project?"
options:
  - text: "Cargo builds dependencies with `--cap-lints allow`"
    correct: true
  - text: "crates.io refuses crates that have warnings"
    why: "It doesn't check. A new compiler can also add lints that old code trips."
  - text: "Cargo hides the output of crates that compile without errors"
    why: "Cargo shows your own crates' warnings. For dependencies it lowers every lint to `allow` before `rustc` runs."
explain: "Cargo \"will pass --cap-lints allow when compiling your dependencies, so that if they have any warnings, they do not pollute the output of your build.\""
```

```quiz
id: remap
question: "A release binary built with `debug = \"line-tables-only\"` contains `/home/learner/lab/meter` and paths into `~/.rustup`. What removes them?"
options:
  - text: "Building with `--remap-path-prefix=/home/learner=~` in `RUSTFLAGS` or `build.rustflags`"
    correct: true
  - text: "`strip = \"debuginfo\"` in the profile"
    why: "That removes the debug info, and the line numbers in backtraces with it. Remapping keeps the debug info and rewrites the paths."
  - text: "`trim-paths = \"all\"` in the profile, on stable Cargo"
    why: "It's still unstable: stable Cargo refuses the manifest with ``feature `trim-paths` is required``."
explain: "The replacement \"is purely textual\": every path that starts with the `FROM` part gets the `TO` part instead, in the debug info, the panic messages and the diagnostics."
```

## Practice

```task
id: sensors
title: The library's own words
goal: |
  `~/lab/sensors` is a small library of temperature sensors, about to publish version 0.3.0. Its users should hear from it, in its own words, when they use it wrong:

  - `kelvin` is deprecated since `0.3.0`, with a note that tells users to use `to_kelvin` instead. The note has to name `to_kelvin`.
  - Calling `calibrate` and ignoring what it returns warns, with a message of your own as a note.
  - Passing `calibrate` a type that isn't a `Sensor` gives the library's error: the message is `` `Probe` is not a sensor `` for a type named `Probe`, the label under the argument is `` this has no `read` method ``, and there's a note that names `Sensor`.
  - The crate forbids unsafe code, so that no `#[allow]` anywhere inside it can bring it back. `first` uses an `unsafe` block now; it has to keep working without one.

  The library must still build without a warning, and everything in it must work as it does now.
hints:
  - "`#[deprecated(since = \"…\", note = \"…\")]` and `#[must_use = \"…\"]` go on the functions."
  - "`#[diagnostic::on_unimplemented(message = \"…\", label = \"…\", note = \"…\")]` goes on the trait. `{Self}` in the message becomes the type's name."
  - "`#![forbid(unsafe_code)]` at the top of `lib.rs`, after the `//!` line. Slices have a method that returns the first element as an `Option`."
folder: /home/learner/lab/sensors
setup: |
  if [ ! -e /home/learner/lab/sensors/Cargo.toml ]; then
    mkdir -p /home/learner/lab/sensors/src
    cd /home/learner/lab/sensors
    printf '[package]\nname = "sensors"\nversion = "0.3.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! Temperature sensors and conversions.

  /// A temperature in degrees Celsius.
  pub type Celsius = f64;

  /// Converts degrees Celsius to kelvin.
  pub fn kelvin(c: Celsius) -> f64 {
      c + 273.15
  }

  /// Converts degrees Celsius to kelvin, or `None` below absolute zero.
  pub fn to_kelvin(c: Celsius) -> Option<f64> {
      if c < -273.15 { None } else { Some(c + 273.15) }
  }

  /// The reading of `sensor`, corrected by `offset`.
  pub fn calibrate(sensor: &impl Sensor, offset: f64) -> Celsius {
      sensor.read() + offset
  }

  /// The first of `readings`, or `None` if there are none.
  pub fn first(readings: &[Celsius]) -> Option<Celsius> {
      if readings.is_empty() {
          None
      } else {
          // SAFETY: `readings` isn't empty, so index 0 is in bounds.
          Some(unsafe { *readings.get_unchecked(0) })
      }
  }

  /// Something that reads a temperature.
  pub trait Sensor {
      /// The current temperature.
      fn read(&self) -> Celsius;
  }

  /// A sensor that always reads the same temperature.
  pub struct Fixed(pub Celsius);

  impl Sensor for Fixed {
      fn read(&self) -> Celsius {
          self.0
      }
  }
  RS
  fi
checks:
  - name: Everything works as before
    run: |
      sy-test /home/learner/lab/sensors <<'RS'
      #![allow(deprecated)]
      use sensors::{Fixed, Sensor, calibrate, first, kelvin, to_kelvin};

      #[test]
      fn conversions() {
          assert_eq!(kelvin(0.0), 273.15);
          assert_eq!(to_kelvin(0.0), Some(273.15));
          assert_eq!(to_kelvin(-300.0), None);
      }

      #[test]
      fn readings() {
          assert_eq!(Fixed(20.0).read(), 20.0);
          assert_eq!(calibrate(&Fixed(20.0), 0.5), 20.5);
          assert_eq!(first(&[3.0, 4.0]), Some(3.0));
          assert_eq!(first(&[]), None);
      }
      RS
    expect: ok
    timeout: 180
  - name: kelvin is deprecated since 0.3.0, and the note names to_kelvin
    run: |
      rm -rf /var/tmp/sensors-probe && mkdir -p /var/tmp/sensors-probe/examples
      cp -r /home/learner/lab/sensors/Cargo.toml /home/learner/lab/sensors/src /var/tmp/sensors-probe/
      cd /var/tmp/sensors-probe
      printf 'fn main() {\n    println!("{}", sensors::kelvin(20.0));\n}\n' > examples/old.rs
      w=$(cargo build --offline --example old 2>&1 | grep '^warning: use of deprecated function `sensors::kelvin`')
      case "$w" in *to_kelvin*) n=yes;; "") n=no-warning;; *) n=no;; esac
      cargo doc --offline -q --no-deps 2>/dev/null
      since=$(grep -o -h 'Deprecated since [0-9.]*' target/doc/sensors/fn.kelvin.html 2>/dev/null | head -n 1)
      echo "names to_kelvin: $n; ${since:-no since}"
    expect: "names to_kelvin: yes; Deprecated since 0.3.0"
    timeout: 180
  - name: Ignoring calibrate's result warns, with a message
    run: |
      rm -rf /var/tmp/sensors-probe && mkdir -p /var/tmp/sensors-probe/examples
      cp -r /home/learner/lab/sensors/Cargo.toml /home/learner/lab/sensors/src /var/tmp/sensors-probe/
      cd /var/tmp/sensors-probe
      printf 'fn main() {\n    sensors::calibrate(&sensors::Fixed(20.0), 0.5);\n}\n' > examples/unused.rs
      out=$(cargo build --offline --example unused 2>&1)
      w=$(echo "$out" | grep -c '^warning: unused return value of `calibrate` that must be used')
      m=$(echo "$out" | grep '^ *= note:' | grep -v -c '#\[warn(')
      echo "must_use=$w message=$m"
    expect: "must_use=1 message=1"
    timeout: 180
  - name: A type that isn't a Sensor gets the library's error
    run: |
      rm -rf /var/tmp/sensors-probe && mkdir -p /var/tmp/sensors-probe/examples
      cp -r /home/learner/lab/sensors/Cargo.toml /home/learner/lab/sensors/src /var/tmp/sensors-probe/
      cd /var/tmp/sensors-probe
      printf 'struct Probe;\n\nfn main() {\n    let _ = sensors::calibrate(&Probe, 0.5);\n}\n' > examples/nosensor.rs
      out=$(cargo build --offline --example nosensor 2>&1)
      msg=$(echo "$out" | grep -c '^error\[E0277\]: `Probe` is not a sensor$')
      label=$(echo "$out" | grep -c '\^ this has no `read` method$')
      if echo "$out" | grep '^ *= note:' | grep -q 'Sensor'; then note=yes; else note=no; fi
      echo "message=$msg label=$label note=$note"
    expect: "message=1 label=1 note=yes"
    timeout: 180
  - name: An allow inside the crate can't bring unsafe code back
    run: |
      rm -rf /var/tmp/sensors-probe && mkdir -p /var/tmp/sensors-probe
      cp -r /home/learner/lab/sensors/Cargo.toml /home/learner/lab/sensors/src /var/tmp/sensors-probe/
      cd /var/tmp/sensors-probe
      printf '\n/// Probe.\n#[allow(unsafe_code)]\npub fn probe_unsafe() -> u8 {\n    unsafe { std::mem::zeroed() }\n}\n' >> src/lib.rs
      out=$(cargo build --offline 2>&1)
      if echo "$out" | grep -q 'E0453'; then echo forbidden
      elif echo "$out" | grep -q '^error'; then echo "$out" | grep -m 1 '^error'
      else echo "a function with #[allow(unsafe_code)] and an unsafe block compiled"; fi
    expect: forbidden
    timeout: 180
  - name: The library builds without a warning
    run: |
      cd /home/learner/lab/sensors
      if out=$(CARGO_BUILD_WARNINGS=deny cargo build --offline 2>&1); then echo clean
      else echo "$out" | grep -m 3 -E '^(warning|error)'; fi
    expect: clean
    timeout: 120
solution: |
  cd /home/learner/lab/sensors
  cat > src/lib.rs <<'RS'
  //! Temperature sensors and conversions.
  #![forbid(unsafe_code)]

  /// A temperature in degrees Celsius.
  pub type Celsius = f64;

  /// Converts degrees Celsius to kelvin.
  #[deprecated(
      since = "0.3.0",
      note = "use `to_kelvin`, which rejects temperatures below absolute zero"
  )]
  pub fn kelvin(c: Celsius) -> f64 {
      c + 273.15
  }

  /// Converts degrees Celsius to kelvin, or `None` below absolute zero.
  pub fn to_kelvin(c: Celsius) -> Option<f64> {
      if c < -273.15 { None } else { Some(c + 273.15) }
  }

  /// The reading of `sensor`, corrected by `offset`.
  #[must_use = "calibrate returns the corrected reading, it changes nothing"]
  pub fn calibrate(sensor: &impl Sensor, offset: f64) -> Celsius {
      sensor.read() + offset
  }

  /// The first of `readings`, or `None` if there are none.
  pub fn first(readings: &[Celsius]) -> Option<Celsius> {
      readings.first().copied()
  }

  /// Something that reads a temperature.
  #[diagnostic::on_unimplemented(
      message = "`{Self}` is not a sensor",
      label = "this has no `read` method",
      note = "implement `Sensor` for it: it has one method, `read`"
  )]
  pub trait Sensor {
      /// The current temperature.
      fn read(&self) -> Celsius;
  }

  /// A sensor that always reads the same temperature.
  pub struct Fixed(pub Celsius);

  impl Sensor for Fixed {
      fn read(&self) -> Celsius {
          self.0
      }
  }
  RS
  CARGO_BUILD_WARNINGS=deny cargo build
```

```task
id: gauge
title: A release build that fails loudly
goal: |
  `~/lab/gauge` adds its argument to a level that starts at 200, in a `u8`. `cargo run -- 60` panics with `attempt to add with overflow`. `cargo run --release -- 60` prints `level: 4` instead: 260 doesn't fit, and the release build wraps around without a word. The `Drop` that prints `state saved` then saves the wrong number.

  Set the package up so that a plain `cargo build --release`, with no environment variables, makes a binary that:

  - panics on an overflow, as the debug build does;
  - ends the process at once on a panic, without unwinding, so that `state saved` never prints after a panic;
  - keeps line tables, so that `RUST_BACKTRACE=1` shows the file and line of each frame;
  - doesn't contain `/home/learner` anywhere: every path that starts with it starts with `~` instead.

  The profile settings go in `Cargo.toml`. The flag no profile setting covers goes in the package's own `.cargo/config.toml`. Don't change `src/main.rs`.
hints:
  - "Three settings in `[profile.release]`: `overflow-checks`, `panic` and `debug`. `debug = \"line-tables-only\"` is the smallest debug info a backtrace can use."
  - "`--remap-path-prefix=FROM=TO` is a `rustc` flag. In `.cargo/config.toml`, it goes in the `rustflags` list under `[build]`."
  - "`strings target/release/gauge | grep -c /home/learner` counts what's left. `RUSTFLAGS` set in the shell replaces `build.rustflags`, so unset it to test the file."
folder: /home/learner/lab/gauge
setup: |
  if [ ! -e /home/learner/lab/gauge/Cargo.toml ]; then
    mkdir -p /home/learner/lab/gauge/src
    cd /home/learner/lab/gauge
    printf '[package]\nname = "gauge"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  struct Gauge {
      level: u8,
  }

  impl Drop for Gauge {
      fn drop(&mut self) {
          eprintln!("state saved: {}", self.level);
      }
  }

  fn main() {
      let mut gauge = Gauge { level: 200 };
      let add: u8 = std::env::args().nth(1).and_then(|a| a.parse().ok()).unwrap_or(0);
      gauge.level += std::hint::black_box(add);
      println!("level: {}", gauge.level);
  }
  RS
  fi
checks:
  - name: The release build works, and aborts on an overflow
    run: |
      cd /home/learner/lab/gauge
      env -u RUSTFLAGS cargo build --release --offline -q 2>&1 | grep -m 1 '^error'
      ok=$(./target/release/gauge 30 2>/dev/null)
      out=$(./target/release/gauge 60 2>&1); s=$?
      echo "$ok exit=$s overflow=$(echo "$out" | grep -c 'attempt to add with overflow') saved=$(echo "$out" | grep -c 'state saved')"
    expect: "level: 230 exit=134 overflow=1 saved=0"
    timeout: 180
  - name: Backtraces show ~/lab/gauge, and the binary has no /home/learner
    run: |
      cd /home/learner/lab/gauge
      env -u RUSTFLAGS cargo build --release --offline -q 2>&1 | grep -m 1 '^error'
      home=$(strings target/release/gauge | grep -c /home/learner)
      if RUST_BACKTRACE=1 ./target/release/gauge 60 2>&1 | grep -q 'at ~/lab/gauge/src/main.rs:'; then lines=yes; else lines=no; fi
      echo "home=$home lines=$lines"
    expect: "home=0 lines=yes"
    timeout: 180
  - name: The overflow checks and the abort come from [profile.release]
    run: |
      rm -rf /var/tmp/gauge-probe && mkdir -p /var/tmp/gauge-probe
      cp -r /home/learner/lab/gauge/Cargo.toml /home/learner/lab/gauge/src /var/tmp/gauge-probe/
      cd /var/tmp/gauge-probe
      env -u RUSTFLAGS cargo build --release --offline -q 2>&1 | grep -m 1 '^error'
      out=$(./target/release/gauge 60 2>&1); s=$?
      echo "exit=$s saved=$(echo "$out" | grep -c 'state saved')"
    expect: "exit=134 saved=0"
    timeout: 180
  - name: The remap is in the package's .cargo/config.toml
    run: |
      cd /home/learner/lab/gauge
      if grep -q -- '--remap-path-prefix' .cargo/config.toml 2>/dev/null; then echo found
      else echo "no --remap-path-prefix in .cargo/config.toml"; fi
    expect: found
solution: |
  cd /home/learner/lab/gauge
  printf '\n[profile.release]\noverflow-checks = true\npanic = "abort"\ndebug = "line-tables-only"\n' >> Cargo.toml
  mkdir -p .cargo
  printf '[build]\nrustflags = ["--remap-path-prefix=/home/learner=~"]\n' > .cargo/config.toml
  cargo build --release
```
