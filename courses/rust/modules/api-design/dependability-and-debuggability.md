---
id: dependability-and-debuggability
title: "Dependability and debuggability"
summary: "A dependable function says no to arguments it can't use, says how it fails, and doesn't fail where no one can see it. A debuggable type can be printed. This lesson gives `tint` a `lerp` that panics on a `t` it can't use instead of answering wrongly, a search whose expensive check runs only in debug builds, `# Errors` and `# Panics` sections everywhere clippy finds them missing, a look at what a dropped `BufWriter` does with a write that fails, and `Debug` for every public type."
minutes: 45
objectives:
  - "Choose how a function enforces what it needs from its arguments: a type, an `assert!`, a `debug_assert!`, or an unchecked sibling"
  - "Panic on arguments that only a bug in the caller would pass, and say so in a `# Panics` section"
  - "Document every function's `# Errors` and `# Panics`, and find the missing sections with clippy's `missing_errors_doc` and `missing_panics_doc`"
  - "Keep destructors from failing or blocking, and give callers a method that reports the errors a drop would ignore"
  - "Give every public type a `Debug`, derived or written with `debug_struct`, and find the types without one with `missing_debug_implementations`"
  - "Keep `Debug` output informative, and never empty, even for empty values"
sources:
  - title: "Rust API Guidelines: Dependability"
    url: https://rust-lang.github.io/api-guidelines/dependability.html
  - title: "Rust API Guidelines: Debuggability"
    url: https://rust-lang.github.io/api-guidelines/debuggability.html
  - title: "Rust API Guidelines: Documentation"
    url: https://rust-lang.github.io/api-guidelines/documentation.html
  - title: "std::io::BufWriter"
    url: https://doc.rust-lang.org/std/io/struct.BufWriter.html
  - title: "std::fmt::DebugStruct"
    url: https://doc.rust-lang.org/std/fmt/struct.DebugStruct.html
resources:
  - title: "Parse, don't validate"
    url: https://lexi-lambda.github.io/blog/2019/11/05/parse-don-t-validate/
    kind: article
    note: "Alexis King on checking input by turning it into a type that can't hold bad values, so the check and the conversion are one step: the static enforcement C-VALIDATE prefers, argued at length."
  - title: "Clippy: missing_errors_doc"
    url: https://rust-lang.github.io/rust-clippy/master/index.html#missing_errors_doc
    kind: reference
    note: "The pedantic lint this lesson runs, with `missing_panics_doc` and `missing_safety_doc` beside it in the list."
---
## What dependability and debuggability ask for

A dependable API does what its signature and docs say, or fails in a way the caller can see. A debuggable one can be printed when something goes wrong. Three short chapters of the guidelines cover this, plus one guideline from the chapter on documentation:

| Code | Guideline | In this lesson |
|---|---|---|
| C-VALIDATE | Functions validate their arguments | `lerp` and `search_luma` |
| C-FAILURE | Function docs include error, panic, and safety considerations | `# Errors` and `# Panics` sections |
| C-DTOR-FAIL | Destructors never fail | a `BufWriter` dropped on a full disk |
| C-DTOR-BLOCK | Destructors that may block have alternatives | methods that close |
| C-DEBUG | All public types implement `Debug` | `GplWriter` and the iterators |
| C-DEBUG-NONEMPTY | Debug representation is never empty | an empty palette |

The lesson starts from `tint 8`: lesson 4's end, with the practice's `Steps` and `Rgb::only` and `Rgb::channels`.

## Liberal in what it accepts

`tint` gets a function for the colors between two others: `lerp`, short for linear interpolation. `a.lerp(b, t)` is the color `t` of the way from `a` to `b`, so `t` is 0 for `a`, 1 for `b`, and 0.5 for halfway. It goes in `src/lib.rs`, before `mix`, and `examples/lerp.rs` tries six values of `t`:

```console runnable
$ sed -n '/of the way from this one/,/^    }/p' src/lib.rs
    /// The color `t` of the way from this one to `to`: this one at 0, `to` at 1, each level
    /// rounded down.
    pub fn lerp(self, to: Rgb, t: f64) -> Rgb {
        let level = |a: u8, b: u8| (f64::from(a) + (f64::from(b) - f64::from(a)) * t) as u8;
        Rgb {
            r: level(self.r, to.r),
            g: level(self.g, to.g),
            b: level(self.b, to.b),
        }
    }
$ cat examples/lerp.rs
use tint::{BLACK, WHITE};

fn main() {
    for t in [0.0, 0.25, 1.0, 1.5, -1.0, f64::NAN] {
        println!("{t:>4}: {}", BLACK.lerp(WHITE, t));
    }
}
$ cargo run -q --example lerp
   0: #000000
0.25: #3f3f3f
   1: #ffffff
 1.5: #ffffff
  -1: #000000
 NaN: #000000
```

- `level` computes `a + (b - a) * t` in `f64`, so the levels can be subtracted without overflowing a `u8`, and `as u8` turns the result back into a level, dropping the fraction.
- `{t:>4}` right-aligns `t` in 4 columns. A float prints without a trailing `.0`, so `0.0` is `0`.

The first three are right: a quarter of the way from black to white is 63.75 on each level, which is 63, `0x3f`. The next three have no right answer, and get one anyway. 1.5 of the way is 382.5, which doesn't fit a `u8`, and `as` saturates a float that's too big to 255, so the answer is white. `-1` saturates the other way, to black. NaN, "not a number", is what `0.0 / 0.0` gives, so a caller that computes `t` as `i as f64 / (n - 1) as f64` for a gradient of `n` colors gets one when `n` is 1. `as` turns NaN into 0, and the answer is black. Three bugs in the caller, and three plausible colors that hide them.

That's the robustness principle at work: "be conservative in what you send; be liberal in what you accept". C-VALIDATE says Rust APIs don't generally follow it: "Instead, Rust code should enforce the validity of input whenever practical."

## Four ways to say no

The guideline lists the ways to enforce an argument's validity, best first.

The best is a type that can't hold a bad value, as the practice's `Steps` did for the gradient's step count, with `Steps::new` the only way to make one. Static enforcement "pushes the costs to the boundaries": the check runs once, where the value is made, and never again in the functions that take it. For `lerp`, that would be a `Fraction` type, and every caller would have to make one before each call, for a function this small.

The next is dynamic enforcement: a check in the function, as it runs. `assert!` panics if its condition is false, with the message that follows. The doc comment gets a `# Panics` section saying when:

```console runnable
$ sed -n '/of the way from this one/,/assert/p' src/lib.rs
    /// The color `t` of the way from this one to `to`: this one at 0, `to` at 1, each level
    /// rounded down.
    ///
    /// # Panics
    ///
    /// Panics if `t` is below 0, above 1, or NaN.
    pub fn lerp(self, to: Rgb, t: f64) -> Rgb {
        assert!((0.0..=1.0).contains(&t), "lerp: t is {t}, not from 0 to 1");
$ cargo run -q --example lerp
   0: #000000
0.25: #3f3f3f
   1: #ffffff

thread 'main' (61136) panicked at src/lib.rs:129:9:
lerp: t is 1.5, not from 0 to 1
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ sed -i 's/, 1.5, -1.0, f64::NAN//' examples/lerp.rs
```

- `(0.0..=1.0).contains(&t)` is whether `t` is in the range from 0 to 1, both included. NaN isn't in any range, because every comparison with NaN is false, so it fails the check too.
- The run stops at 1.5. The panic message names the thread, `main`, with its thread ID in parentheses, and where the panic happened, `src/lib.rs:129:9`: line 129, column 9, the `assert!`. Then the message, with the value that broke it.
- The last command takes the three bad values out of the example, since there's nothing more to learn from them.

A panic is right here because a `t` outside 0 to 1 is a bug in the caller, like an index past the end of a slice, and the caller can check it before calling. A value that comes from a user or a file is different: there, a bad value is expected, and the function should return a `Result` or an `Option`, so the caller handles it. That's the trade-off the guideline names for dynamic checks: they cost time when the program runs, catch bugs late, and add failure cases, "either via panic! or Result/Option types, which must then be dealt with by client code." [[error-handling]] has a lesson on choosing between them.

## A check that costs more than the work

`search_luma` finds where a brightness is, or would go, in a palette sorted by brightness, with a binary search. It's only right if the palette is sorted. Checking that means looking at every color, which costs more than the search, which looks at a few. That's what `debug_assert!` is for: an `assert!` that's compiled only when debug assertions are on, which they are in the `dev` profile `cargo run` uses, and aren't in `--release`. It goes in `src/palette.rs`, before `write_to`:

```console runnable
$ sed -n '/Where a color of luma/,/^    }/p' src/palette.rs
    /// Where a color of luma `l` is, or would go, in a palette sorted by luma, lowest first: `Ok`
    /// with the index of a color of that luma, or `Err` with the index to insert one at.
    ///
    /// # Panics
    ///
    /// In debug builds, panics if the palette isn't sorted by luma. Release builds skip the check,
    /// and an unsorted palette gets an index that means nothing.
    pub fn search_luma(&self, l: Luma) -> Result<usize, usize> {
        debug_assert!(
            self.colors.is_sorted_by_key(|c| c.luma()),
            "search_luma: the palette isn't sorted by luma"
        );
        self.colors.binary_search_by_key(&l, |c| c.luma())
    }
$ cat examples/insert.rs
use tint::palette::{Order, SortKey};
use tint::{Luma, Palette, Rgb};

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    let bright = warm.sorted(SortKey::Brightness, Order::Ascending);
    println!("sorted: {:?}", bright.search_luma(Luma(100)));
    println!("as it was: {:?}", warm.search_luma(Luma(100)));
}
$ cargo run -q --example insert
sorted: Err(1)

thread 'main' (61251) panicked at src/palette.rs:96:9:
search_luma: the palette isn't sorted by luma
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ cargo run -q --release --example insert
sorted: Err(1)
as it was: Err(2)
```

- `is_sorted_by_key(|c| c.luma())` is whether the lumas never go down. `binary_search_by_key` searches by luma, and returns the same `Result<usize, usize>` as `binary_search`, from lesson 3: `Ok` with an index where it found one, `Err` with the index to insert at.
- `warm` is in its own order, with lumas 156, 90 and 202. `bright` is sorted, so its lumas are 90, 156 and 202, and a luma of 100 would go at index 1: `Err(1)`.
- In the debug build, the search on `warm` panics with the `debug_assert!`'s message.
- In the release build, the check isn't there, and the search on `warm` answers `Err(2)`, an index that means nothing for an unsorted palette.

The `# Panics` section says the panic happens only in debug builds, and what the release build does instead, so a caller knows what the function promises in both.

The last way is an opt-out: a sibling function that skips the check, for callers who know their input is valid and can't afford checking it. "The convention is to mark these opt-out functions with a suffix like _unchecked or by placing them in a raw submodule." The standard library's are `unsafe`, like `str::from_utf8_unchecked` and `slice::get_unchecked`, because the checks they skip are what keeps memory safe. [[unsafe-rust]] covers how such a function documents what its callers must guarantee.

## Saying how a function fails

C-FAILURE asks for a function's error conditions in an `# Errors` section of its docs, its panic conditions in `# Panics`, and for an `unsafe` function, a `# Safety` section "that explains all invariants that the caller is responsible for upholding to use the function correctly." Two of clippy's pedantic lints check the first two: `missing_errors_doc` flags a public function that returns a `Result` with no `# Errors` section, and `missing_panics_doc` one that may panic with no `# Panics`. They're off by default, and `-W` turns them on for a run:

```console runnable
$ cargo clippy -q -- -W clippy::missing_errors_doc -W clippy::missing_panics_doc
warning: docs for function returning `Result` missing `# Errors` section
  --> src/gpl.rs:32:5
   |
32 |     pub fn header(mut self, name: &str) -> io::Result<GplWriter<W, Colors>> {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_errors_doc
   = note: requested on the command line with `-W clippy::missing-errors-doc`

warning: docs for function returning `Result` missing `# Errors` section
  --> src/gpl.rs:45:5
   |
45 |     pub fn color(&mut self, c: Rgb) -> io::Result<()> {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_errors_doc

warning: docs for function returning `Result` missing `# Errors` section
  --> src/palette.rs:95:5
   |
95 |     pub fn search_luma(&self, l: Luma) -> Result<usize, usize> {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_errors_doc

warning: docs for function returning `Result` missing `# Errors` section
   --> src/palette.rs:107:5
    |
107 |     pub fn write_to<W: Write>(&self, mut writer: W) -> io::Result<()> {
    |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
    |
    = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_errors_doc

warning: docs for function which may panic missing `# Panics` section
  --> src/lib.rs:61:5
   |
61 |     pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
note: first possible panic found here
  --> src/lib.rs:67:32
   |
67 |         let level = |i: usize| u8::from_str_radix(&digits[i..i + 2], 16).unwrap();
   |                                ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_panics_doc
   = note: requested on the command line with `-W clippy::missing-panics-doc`

warning: docs for function returning `Result` missing `# Errors` section
  --> src/lib.rs:61:5
   |
61 |     pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#missing_errors_doc
```

- `header`, `color` and `write_to` return `io::Result`, and don't say when they fail.
- `search_luma` is flagged too. Its `Err` isn't a failure, it's an answer, but the lint can't tell, and a reader can't either, without a sentence saying so.
- `from_hex` has no `# Errors`, and is flagged for a panic too. The note points at the `unwrap` on `from_str_radix`, which can't fail, because every digit was checked first. Clippy can't see that.

`lerp`'s `assert!` and `search_luma`'s `debug_assert!` aren't flagged: they're documented. The guideline doesn't ask for every panic to be listed: "It is not necessary to document all conceivable panic cases, especially if the panic occurs in logic provided by the caller."

For `from_hex`, a `# Panics` section would be wrong, since it never panics. The better fix is the code: check each digit and convert it in one step, so there's no second step that could fail. `char::to_digit(16)` does both: it returns the digit's value, or `None` if the character isn't a hex digit, which `ok_or` turns into `BadDigit`. Then the sections:

```console runnable
$ sed -n '/Parses a color written/,/^    }/p' src/lib.rs
    /// Parses a color written as `#rrggbb`, like `#ff8800`.
    ///
    /// # Errors
    ///
    /// [`ParseColorError::BadLength`] if `s` doesn't start with `#` or isn't 7 bytes long, and
    /// [`ParseColorError::BadDigit`] with the first character after the `#` that isn't a hex digit.
    pub fn from_hex(s: &str) -> Result<Rgb, ParseColorError> {
        let digits = s.strip_prefix('#').filter(|d| d.len() == 6);
        let digits = digits.ok_or(ParseColorError::BadLength(s.len()))?;
        let mut n = 0;
        for c in digits.chars() {
            let d = c.to_digit(16).ok_or(ParseColorError::BadDigit(c))?;
            n = n * 16 + d;
        }
        let [_, r, g, b] = n.to_be_bytes();
        Ok(Rgb { r, g, b })
    }
$ grep -n -A4 '# Errors' src/gpl.rs src/palette.rs
src/gpl.rs:33:    /// # Errors
src/gpl.rs-34-    ///
src/gpl.rs-35-    /// Any error from writing to `out`. The writer is dropped with it.
src/gpl.rs-36-    pub fn header(mut self, name: &str) -> io::Result<GplWriter<W, Colors>> {
src/gpl.rs-37-        writeln!(self.out, "GIMP Palette")?;
--
src/gpl.rs:50:    /// # Errors
src/gpl.rs-51-    ///
src/gpl.rs-52-    /// Any error from writing to `out`.
src/gpl.rs-53-    pub fn color(&mut self, c: Rgb) -> io::Result<()> {
src/gpl.rs-54-        writeln!(self.out, "{:3} {:3} {:3}\t{c}", c.r, c.g, c.b)
--
src/palette.rs:91:    /// # Errors
src/palette.rs-92-    ///
src/palette.rs-93-    /// `Err` isn't a failure: it's the answer when no color has luma `l`, with the index where one
src/palette.rs-94-    /// would go, as `binary_search` does.
src/palette.rs-95-    ///
--
src/palette.rs:113:    /// # Errors
src/palette.rs-114-    ///
src/palette.rs-115-    /// Any error from `writer`. Some of the palette may have been written by then.
src/palette.rs-116-    pub fn write_to<W: Write>(&self, mut writer: W) -> io::Result<()> {
src/palette.rs-117-        writeln!(writer, "{}", self.name)?;
$ cargo run -q --example errors
2 colors
error: expected 7 characters like #ff8800, found 5
error: 'g' is not a hex digit
as an io::Error: expected 7 characters like #ff8800, found 5
$ cargo clippy -- -W clippy::missing_errors_doc -W clippy::missing_panics_doc
    Checking tint v0.1.0 (/home/learner/lab/tint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
```

- `n = n * 16 + d` builds the 6 digits into one number, `0xff8800` for orange. `to_be_bytes` splits a `u32` into its 4 bytes, biggest first, and the pattern `[_, r, g, b]` skips the first, which is 0.
- The `# Errors` sections say when each function returns an error, and what's left behind: `header` drops the writer, and `write_to` may have written part of the palette. In rustdoc, a path in square brackets, like the first section's `ParseColorError::BadLength`, becomes a link to it.
- `examples/errors.rs`, from lesson 2, prints the same messages as before, so the rewrite kept the behavior.
- The lints are silent.

## Drops that can't report

Writing to a file a line at a time is slow, so writers are usually wrapped in a `BufWriter`, which collects the writes in memory and passes them on in large blocks. Writes to it succeed as long as there's room in its buffer, so most errors happen later, when the buffer is written out, which happens when it fills, when `flush` is called, or when the `BufWriter` is dropped. `/dev/full` is a Linux device whose writes all fail, as on a full disk. `examples/full.rs` writes a GIMP palette to it twice:

```console runnable
$ cat examples/full.rs
use std::fs::File;
use std::io::{self, BufWriter, Write};

use tint::gpl::GplWriter;
use tint::{BLACK, WHITE};

// Writes a palette of two colors to /dev/full, where every write fails, and flushes it only if
// `flush` is true
fn write(flush: bool) -> io::Result<()> {
    let out = BufWriter::new(File::create("/dev/full")?);
    let mut gpl = GplWriter::new(out).header("grey")?;
    gpl.color(BLACK)?;
    gpl.color(WHITE)?;
    if flush {
        gpl.finish().flush()?;
    }
    Ok(())
}

fn main() {
    println!("dropped: {:?}", write(false));
    println!("flushed: {:?}", write(true));
}
$ cargo run -q --example full
dropped: Ok(())
flushed: Err(Os { code: 28, kind: StorageFull, message: "No space left on device" })
```

- `dropped`: `write(false)` returns `Ok(())`. All four writes went into the buffer, which never filled, and the function returned. Then `gpl` was dropped, which dropped the `BufWriter`, whose `Drop` flushed the buffer to `/dev/full`. That write failed, and `drop` returns nothing, so the error was ignored. The palette is lost, and the program can't tell.
- `flushed`: `finish` returns the `BufWriter`, and `flush` writes the buffer out while the caller is still there to get the error. `Os { code: 28, ... }` is the operating system's error number, 28, `ENOSPC`. `kind` is Rust's portable name for it, `StorageFull`, and `message` the system's description.

That's C-DTOR-FAIL. A destructor can't return an error, and it can't panic either, because "Destructors are executed while panicking, and in that context a failing destructor causes the program to abort." So a type whose cleanup can fail should "provide a separate method for checking for clean teardown, e.g. a close method, that returns a Result to signal problems", and its `Drop` should do the cleanup anyway, ignoring or logging the error, for callers who didn't call it. `BufWriter` does exactly that: `flush` and `into_inner` report the error, and `Drop` tries and ignores it. Its docs tell callers to flush before dropping. `GplWriter` follows the same pattern, since `finish` hands the writer back for the caller to flush.

C-DTOR-BLOCK is the same idea for waiting: "destructors should not invoke blocking operations, which can make debugging much more difficult." A program that hangs in a `}`, where a value is dropped, is hard to find. The standard library's `JoinHandle` is an example. Dropping it doesn't wait for the thread; it lets it run on. Waiting is a method, `join`, which the caller calls where it can see the wait.

## Debug for every public type

C-DEBUG: "All public types implement Debug", and "If there are exceptions, they are rare." A type without `Debug` can't be printed with `{:?}` or `dbg!`, and neither can anything that contains it: a caller's `#[derive(Debug)]` on a struct with a `GplWriter` field fails to compile. And `unwrap` on a `Result` needs its error type to implement `Debug`. rustc has a lint for the types that don't, `missing_debug_implementations`, off by default. It isn't one of clippy's, but clippy runs rustc's lints too, so `-W` turns it on the same way:

```console runnable
$ cargo clippy -q -- -W missing_debug_implementations
warning: type does not implement `std::fmt::Debug`; consider adding `#[derive(Debug)]` or a manual implementation
 --> src/gpl.rs:9:1
  |
9 | pub struct Header;
  | ^^^^^^^^^^^^^^^^^^
  |
  = note: requested on the command line with `-W missing-debug-implementations`

warning: type does not implement `std::fmt::Debug`; consider adding `#[derive(Debug)]` or a manual implementation
  --> src/gpl.rs:12:1
   |
12 | pub struct Colors;
   | ^^^^^^^^^^^^^^^^^^

warning: type does not implement `std::fmt::Debug`; consider adding `#[derive(Debug)]` or a manual implementation
  --> src/gpl.rs:17:1
   |
17 | / pub struct GplWriter<W, S> {
18 | |     out: W,
19 | |     state: PhantomData<S>,
20 | | }
   | |_^

warning: type does not implement `std::fmt::Debug`; consider adding `#[derive(Debug)]` or a manual implementation
   --> src/palette.rs:131:1
    |
131 | pub struct Iter<'a>(std::slice::Iter<'a, Rgb>);
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

warning: type does not implement `std::fmt::Debug`; consider adding `#[derive(Debug)]` or a manual implementation
   --> src/palette.rs:141:1
    |
141 | pub struct IterMut<'a>(std::slice::IterMut<'a, Rgb>);
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

warning: type does not implement `std::fmt::Debug`; consider adding `#[derive(Debug)]` or a manual implementation
   --> src/palette.rs:168:1
    |
168 | pub struct IntoIter(std::vec::IntoIter<Rgb>);
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
```

Six types: `gpl`'s state types and its writer, and the palette's three iterators. For five of them, `#[derive(Debug)]` is enough. `GplWriter` is different, and gets one written by hand:

```console runnable
$ grep -n -B1 -E '^pub struct (Header|Colors|Iter|IterMut|IntoIter)\b' src/gpl.rs src/palette.rs
src/gpl.rs-10-#[derive(Debug)]
src/gpl.rs:11:pub struct Header;
--
src/gpl.rs-14-#[derive(Debug)]
src/gpl.rs:15:pub struct Colors;
--
src/palette.rs-131-#[derive(Debug)]
src/palette.rs:132:pub struct Iter<'a>(std::slice::Iter<'a, Rgb>);
--
src/palette.rs-142-#[derive(Debug)]
src/palette.rs:143:pub struct IterMut<'a>(std::slice::IterMut<'a, Rgb>);
--
src/palette.rs-170-#[derive(Debug)]
src/palette.rs:171:pub struct IntoIter(std::vec::IntoIter<Rgb>);
$ sed -n '/^impl<W, S> fmt::Debug/,/^}/p' src/gpl.rs
impl<W, S> fmt::Debug for GplWriter<W, S> {
    /// Shows the state, by its type's name, and not `out`, which needn't implement `Debug`.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("GplWriter")
            .field("state", &std::any::type_name::<S>())
            .finish_non_exhaustive()
    }
}
$ cargo clippy -- -W missing_debug_implementations
    Checking tint v0.1.0 (/home/learner/lab/tint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
```

- The derive on the iterators prints their one field, a `std::slice::Iter` or `std::vec::IntoIter`, which implement `Debug` already.
- A derived `Debug` on `GplWriter<W, S>` would be `impl<W: Debug, S: Debug> Debug`: derives require each type parameter to implement the trait. A `GplWriter` around a writer without `Debug` would have no `Debug` either. The impl written by hand has no bounds, so every `GplWriter` has one.
- It shows what's useful: the state. `std::any::type_name::<S>()` is the name of the type `S`, as a string, for debugging. Its exact text isn't guaranteed to stay the same between compiler versions, which is fine for `Debug` output, and wrong for anything a program would compare.
- `f.debug_struct("GplWriter")` writes `GplWriter { ... }`, `.field` adds one field, and `.finish_non_exhaustive()` ends with `..`, which says there are fields it didn't show.

The lint is silent now.

## Never empty

C-DEBUG-NONEMPTY: "Even for conceptually empty values, the Debug representation should never be empty." An empty line in a log tells nothing, even that there was a value. `examples/debug.rs` prints the empty values `tint` has:

```console runnable
$ cat examples/debug.rs
use std::io;

use tint::gpl::GplWriter;
use tint::{Channels, Luma, Palette};

fn main() -> io::Result<()> {
    let empty = Palette::new("");
    println!("{empty:?}");
    println!("{:?}", empty.iter());
    println!("{:?} {:?}", Channels::empty(), Luma::default());
    println!("{:?}", GplWriter::new(Vec::new()));
    println!("{:#?}", GplWriter::new(Vec::new()).header("grey")?);
    Ok(())
}
$ cargo run -q --example debug
Palette { name: "", colors: [] }
Iter(Iter([]))
Channels(0x0) Luma(0)
GplWriter { state: "tint::gpl::Header", .. }
GplWriter {
    state: "tint::gpl::Colors",
    ..
}
```

- The empty palette shows its type, its fields, the name `""` with its quotes, and the colors `[]`. A derived `Debug` always shows the type's name, so it's never empty.
- The iterator over it shows the slice iterator inside, over nothing.
- The empty set of channels is `Channels(0x0)`, as lesson 4's practice found: bitflags shows the bits when there are no names to show.
- `{:#?}` is `Debug`'s pretty form, one field per line. `debug_struct` handles it, so the impl written by hand has it too.

## Checking again

Clippy, over everything, with serde on, and the tests:

```console runnable
$ cargo clippy --all-targets --features serde
   Compiling proc-macro2 v1.0.107
   Compiling unicode-ident v1.0.27
   Compiling quote v1.0.47
   Compiling serde_core v1.0.229
   Compiling syn v3.0.9
   Compiling serde v1.0.229
    Checking zmij v1.0.23
    Checking memchr v2.8.3
    Checking itoa v1.0.18
    Checking serde_json v1.0.154
   Compiling serde_derive v1.0.229
    Checking tint v0.1.0 (/home/learner/lab/tint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 2.16s
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

No warnings, and the test passes.

## Summary

- Functions check their arguments rather than guess: a type that can't hold a bad value is best, then an `assert!`, then a `debug_assert!` for checks that cost more than the work, then an `_unchecked` sibling for callers who can't afford the check (C-VALIDATE).
- Panic on arguments only a caller's bug would pass, and return a `Result` or an `Option` for input that may well be bad.
- Every function that can fail has an `# Errors` section, every one that can panic a `# Panics`, and every `unsafe` one a `# Safety`. `-W clippy::missing_errors_doc -W clippy::missing_panics_doc` finds the missing ones. A panic that can't happen is better removed from the code than documented (C-FAILURE).
- A destructor doesn't fail or block. Cleanup that can fail gets a method that returns a `Result`, like `BufWriter::flush`, and `Drop` does it anyway and ignores the error (C-DTOR-FAIL, C-DTOR-BLOCK).
- Every public type implements `Debug`, and `-W missing_debug_implementations` finds the ones that don't. A derive bounds every type parameter. An impl written with `debug_struct` has no bounds, and shows what's useful (C-DEBUG).
- `Debug` output is never empty: a derived `Debug` always shows the type's name (C-DEBUG-NONEMPTY).
## Check yourself

```quiz
id: liberal-lerp
question: "Before it checked `t`, `BLACK.lerp(WHITE, f64::NAN)` returned `#000000`. Why is that worse than a panic?"
options:
  - text: "A NaN `t` is a bug in the caller, and a plausible color hides it, so the wrong output shows up far from its cause, if at all"
    correct: true
  - text: "It isn't worse: black is the right answer for NaN"
    why: "There's no right color for \"not a number\" of the way. Black came from `as u8` turning NaN into 0, not from any meaning."
  - text: "Because `as u8` on a NaN is undefined behavior"
    why: "It's defined: a float-to-integer `as` cast saturates, and NaN becomes 0. The output is predictable, and wrong."
explain: "C-VALIDATE: Rust APIs don't follow \"be conservative in what you send; be liberal in what you accept\". A function that can't use an argument says so, with a type, a panic or an error, rather than guessing."
```

```quiz
id: panic-or-result
question: "`lerp` panics on a `t` outside 0 to 1. When would returning `Option<Rgb>` be the better choice?"
options:
  - text: "When `t` usually comes from outside the program, like a user's input, so a bad value is expected and the caller has to handle it"
    correct: true
  - text: "Never: a panic is always better, because it stops the program"
    why: "Stopping the program is right for a bug. For input that may well be bad, the caller should get the chance to report it and carry on."
  - text: "When `lerp` is called in a loop, because panics are slow"
    why: "Speed isn't the question. A correct program never triggers `lerp`'s panic, so its cost doesn't matter."
explain: "A panic says the caller broke the function's contract, as indexing past a slice's end does. A `Result` or `Option` is a failure the caller is expected to handle. The guideline counts both as costs of dynamic checks: they add failure cases that \"must then be dealt with by client code.\""
```

```quiz
id: debug-assert-when
question: "Why does `search_luma` check that the palette is sorted with `debug_assert!` rather than `assert!`?"
options:
  - text: "Checking every color costs more than the binary search it guards, so the check runs only in debug builds"
    correct: true
  - text: "`assert!` can't take a message"
    why: "It can: `lerp`'s `assert!` has one. Both macros take the same arguments."
  - text: "`debug_assert!` checks at compile time"
    why: "It checks when the program runs, like `assert!`, but only when debug assertions are on: in the `dev` profile, not in `--release`."
explain: "The release build skipped the check and answered `Err(2)` for an unsorted palette. That's the trade: a free check in release builds, and a wrong answer when a caller breaks the rule there. The `# Panics` section says both."
```

```quiz
id: unwrap-cannot-fail
question: "Clippy's `missing_panics_doc` flagged `from_hex` for an `unwrap` that couldn't fail, since every digit was checked first. What did the lesson do about it?"
options:
  - text: "Rewrote it to check and convert each digit in one step with `to_digit`, so there's no `unwrap` left"
    correct: true
  - text: "Added a `# Panics` section saying it panics on a bad digit"
    why: "It doesn't panic on a bad digit: it returns `BadDigit`. A `# Panics` section for a panic that can't happen would mislead callers."
  - text: "Turned the lint off for the whole crate"
    why: "The lint found real gaps elsewhere: four functions with no `# Errors`. And from `from_hex`, it pointed at code that could be simpler."
explain: "When a check and a conversion are separate steps, the second has to trust the first, and an `unwrap` is that trust. Doing both in one step, with `to_digit(16).ok_or(...)?`, leaves nothing to trust. The resources' \"Parse, don't validate\" makes the same argument for types."
```

```quiz
id: bufwriter-drop
question: "`write(false)` wrote a palette to a `BufWriter` on `/dev/full`, didn't flush, and returned `Ok(())`. What happened to the error?"
options:
  - text: "`BufWriter`'s `Drop` flushed the buffer, the write failed, and the error was ignored, because a destructor has no way to return it"
    correct: true
  - text: "There was none: the data was written before `/dev/full` filled"
    why: "Every write to `/dev/full` fails. The data sat in the buffer, and when the drop wrote it out, that failed too."
  - text: "The program aborted, because a destructor failed"
    why: "It printed both lines, so it didn't abort. `BufWriter`'s `Drop` ignores the error rather than panicking, as C-DTOR-FAIL asks."
explain: "`flush` reported it: `Os { code: 28, kind: StorageFull, ... }`. A type whose cleanup can fail offers a method like that, which returns a `Result`, and its `Drop` does the cleanup anyway for callers who didn't call it."
```

```quiz
id: derive-bounds
question: "Why does `GplWriter` get a `Debug` impl written by hand instead of `#[derive(Debug)]`?"
options:
  - text: "The derive would require `W: Debug` and `S: Debug`, so a writer around a type without `Debug` would have none; the impl by hand has no bounds"
    correct: true
  - text: "`#[derive(Debug)]` doesn't work on generic structs"
    why: "It does. It adds a `Debug` bound on each type parameter, which is the problem here."
  - text: "`PhantomData` doesn't implement `Debug`"
    why: "`PhantomData<T>` implements `Debug` for every `T`. The derive's bounds come from the type parameters, not the fields."
explain: "The impl shows the state, with `type_name::<S>()`, and ends with `finish_non_exhaustive()`, which prints `..` for the writer it leaves out. `missing_debug_implementations` found `GplWriter` and five other public types without `Debug`."
```

```quiz
id: debug-nonempty
question: "A set type's `Debug` is written by hand as the names of its members joined with ` | `. What does C-DEBUG-NONEMPTY say about it?"
options:
  - text: "The empty set would print nothing, and the guideline says `Debug` is never empty, so it needs output for that case, like bitflags' `Channels(0x0)`"
    correct: true
  - text: "Nothing: `Debug` written by hand is exempt"
    why: "The guideline is about the output, however it's produced. A derive never prints nothing, which is why a hand-written impl is where this goes wrong."
  - text: "That `Debug` must print the type's size"
    why: "It asks only that the output isn't empty: `\"\"` for an empty string and `[]` for an empty `Vec` are its examples."
explain: "\"Even for conceptually empty values, the Debug representation should never be empty.\" An empty line in a log says nothing, not even that a value was printed."
```
## Practice

```task
id: palette-swap
title: A swap that checks, and one that panics
goal: |
  `Palette` lends its colors as a slice, so `p.as_mut_slice().swap(0, 5)` works, and panics with the slice's message, which says nothing about palettes. Give `Palette` its own swaps, one for each kind of caller, in `~/lab/tint`'s `src/palette.rs`:

  - `pub struct OutOfRange { pub index: usize, pub len: usize }`, deriving `Clone`, `Copy`, `Debug`, `PartialEq` and `Eq`, whose `Display` is `index 5 is out of range for a palette of 3 colors`, and which implements `std::error::Error`.
  - `try_swap(&mut self, a: usize, b: usize) -> Result<(), OutOfRange>`: swaps the colors at `a` and `b`, or returns the first of `a` and `b` that's out of range, `a` before `b`, and leaves the palette as it was.
  - `swap(&mut self, a: usize, b: usize)`: the same, but panics instead, with the message `swap: ` and then the `Display` of the `OutOfRange`.

  Document them, so `cargo clippy -- -W clippy::missing_errors_doc -W clippy::missing_panics_doc` stays as silent as the lesson left it.
hints:
  - "`[a, b].into_iter().find(|&i| i >= len)` is the first index that's out of range, if there is one."
  - "`swap` can call `try_swap` and panic on its `Err`: `panic!(\"swap: {e}\")` writes the error with its `Display`."
  - "The `Error` impl can be empty, `impl std::error::Error for OutOfRange {}`, since `Debug` and `Display` are all it needs."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 9
checks:
  - name: "`try_swap` swaps, or returns the first index out of range"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, Rgb};

      fn hex(p: &Palette) -> String {
          p.iter().map(|c| c.to_string()).collect::<Vec<_>>().join(" ")
      }

      fn main() {
          let mut p: Palette = [[1, 1, 1], [2, 2, 2], [3, 3, 3]].into_iter().map(Rgb::from).collect();
          let swapped = p.try_swap(0, 2);
          let after = hex(&p);
          let one = p.try_swap(1, 5);
          let both = p.try_swap(7, 9);
          println!("{swapped:?} {after} | {one:?} {both:?} | {}", hex(&p));
      }
      RS
    expect: "Ok(()) #030303 #020202 #010101 | Err(OutOfRange { index: 5, len: 3 }) Err(OutOfRange { index: 7, len: 3 }) | #030303 #020202 #010101"
    timeout: 120
  - name: "`OutOfRange` is an error with a message"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use std::error::Error;

      use tint::Palette;

      fn main() {
          let mut p = Palette::new("none");
          let e: Box<dyn Error> = Box::new(p.try_swap(0, 0).unwrap_err());
          println!("{e}");
      }
      RS
    expect: "index 0 is out of range for a palette of 0 colors"
    timeout: 120
  - name: "`swap` swaps, and panics with the error's message"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use std::panic;

      use tint::{Palette, Rgb};

      fn main() {
          panic::set_hook(Box::new(|_| {}));
          let mut p: Palette = [[1, 1, 1], [2, 2, 2]].into_iter().map(Rgb::from).collect();
          p.swap(0, 1);
          print!("{} ", p.get(0).unwrap());
          let caught = panic::catch_unwind(move || p.swap(1, 4)).unwrap_err();
          let message = caught
              .downcast_ref::<String>()
              .map(String::as_str)
              .or(caught.downcast_ref::<&str>().copied())
              .unwrap_or("a panic without a message");
          println!("{message}");
      }
      RS
    expect: "#020202 swap: index 4 is out of range for a palette of 2 colors"
    timeout: 120
  - name: "Every `Result` and panic is documented, and clippy is silent"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --target-dir $T -- -D warnings -W clippy::missing_errors_doc -W clippy::missing_panics_doc 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  cat >> src/palette.rs <<'RS'

  /// An index past the end of a palette, from [`Palette::try_swap`].
  #[derive(Clone, Copy, Debug, PartialEq, Eq)]
  pub struct OutOfRange {
      /// The index.
      pub index: usize,
      /// How many colors the palette has.
      pub len: usize,
  }

  impl std::fmt::Display for OutOfRange {
      fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
          write!(
              f,
              "index {} is out of range for a palette of {} colors",
              self.index, self.len
          )
      }
  }

  impl std::error::Error for OutOfRange {}

  impl Palette {
      /// Swaps the colors at `a` and `b`.
      ///
      /// # Errors
      ///
      /// [`OutOfRange`] with the first of `a` and `b` that isn't below [`Palette::len`], `a` before
      /// `b`. The palette is left as it was.
      pub fn try_swap(&mut self, a: usize, b: usize) -> Result<(), OutOfRange> {
          let len = self.colors.len();
          if let Some(index) = [a, b].into_iter().find(|&i| i >= len) {
              return Err(OutOfRange { index, len });
          }
          self.colors.swap(a, b);
          Ok(())
      }

      /// Swaps the colors at `a` and `b`.
      ///
      /// # Panics
      ///
      /// Panics if `a` or `b` isn't below [`Palette::len`].
      pub fn swap(&mut self, a: usize, b: usize) {
          if let Err(e) = self.try_swap(a, b) {
              panic!("swap: {e}");
          }
      }
  }
  RS
  cargo clippy -- -W clippy::missing_errors_doc -W clippy::missing_panics_doc
```

```task
id: gradient-debug
title: A Debug that shows colors as colors
goal: |
  `Gradient` derives `Debug`, which prints its colors as `Rgb { r: 255, g: 136, b: 0 }` and its steps as `Steps(5)`: right, and hard to read. Replace the derive with a `Debug` written by hand, in `~/lab/tint`'s `src/gradient.rs`, that prints `Gradient { from: #000000, to: #ffffff, steps: 5, name: "gradient" }` for `Gradient::new(BLACK, WHITE)`: the colors as `#rrggbb`, the steps as a number, and the name with quotes, as a string's `Debug` shows it. `{:#?}` should spread it over lines, one field each, as a derived `Debug` would. `Rgb`'s own `Debug` stays as it is.
hints:
  - "`f.debug_struct(\"Gradient\")` builds the output a field at a time, with `.field(name, &value)`, and `.finish()`. It handles `{:#?}` by itself."
  - "A field's value is shown with its `Debug`. `format_args!(\"{}\", self.from)` is a value whose `Debug` is the text it formats, so `.field(\"from\", &format_args!(\"{}\", self.from))` shows `from: #000000`."
  - "Take `Debug` out of the `#[derive(...)]` on `Gradient`, or the two impls conflict, with E0119."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 9
checks:
  - name: "`{:?}` shows the colors in hex and the steps as a number"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{BLACK, Gradient, WHITE};

      fn main() {
          println!("{:?} / {:?}", Gradient::new(BLACK, WHITE), BLACK);
      }
      RS
    expect: "Gradient { from: #000000, to: #ffffff, steps: 5, name: \"gradient\" } / Rgb { r: 0, g: 0, b: 0 }"
    timeout: 120
  - name: "`{:#?}` puts each field on its own line"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::gradient::Steps;
      use tint::{Gradient, Rgb, WHITE};

      fn main() {
          let mut fade = Gradient::new(Rgb::from([255, 136, 0]), WHITE);
          fade.name("fade").steps(Steps::new(9).unwrap());
          let pretty = format!("{fade:#?}");
          println!("{}", pretty.lines().collect::<Vec<_>>().join("|"));
      }
      RS
    expect: "Gradient {|    from: #ff8800,|    to: #ffffff,|    steps: 9,|    name: \"fade\",|}"
    timeout: 120
  - name: "`cargo clippy --all-targets` has no warnings"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --target-dir $T -- -D warnings -W missing_debug_implementations 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  sed -i 's/^#\[derive(Clone, Debug)\]$/#[derive(Clone)]/' src/gradient.rs
  cat >> src/gradient.rs <<'RS'

  impl std::fmt::Debug for Gradient {
      /// Shows the colors as `#rrggbb`, and the steps as a number.
      fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
          f.debug_struct("Gradient")
              .field("from", &format_args!("{}", self.from))
              .field("to", &format_args!("{}", self.to))
              .field("steps", &self.steps.get())
              .field("name", &self.name)
              .finish()
      }
  }
  RS
  grep -n -B1 'pub struct Gradient' src/gradient.rs
  cargo clippy --all-targets
```
