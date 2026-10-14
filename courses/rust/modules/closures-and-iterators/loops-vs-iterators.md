---
id: loops-vs-iterators
title: "Loops vs iterators"
summary: "The Book calls iterators a zero-cost abstraction and backs it with a benchmark. This lesson checks the claim without a stopwatch: it builds a loop and an iterator chain in a release build, writes their assembly with `cargo rustc --release -- --emit asm`, and reads the two side by side, down to the instructions that add four numbers at once. On the way: a function that isn't in the assembly until it gets `#[inline(never)]`, mangled names and `c++filt`, a debug build full of calls, a bounds check moved out of a loop, a `for` loop over a `chain` that handles one item at a time where `sum` doesn't, a `step_by` that does the same, loops that can stop early, and `opt-level = \"z\"`."
minutes: 60
objectives:
  - "Build a package with the `dev` and the `release` profile, and say what each one turns on"
  - "Write a package's assembly with `cargo rustc --release -- --emit asm`, find a function in it, and keep the function there with `#[inline(never)]`"
  - "Read an aarch64 loop well enough to tell a vectorized loop from one that handles an item at a time"
  - "Compare a loop and an iterator chain by the machine code the compiler makes of them, never by a timing"
  - "Say where iterators cost nothing, where they do better (`zip`, `chain` with `sum`), and where they do worse (`step_by` on a slice, a `for` loop over a `chain`)"
sources:
  - title: The Rust Programming Language, Performance in Loops vs. Iterators
    url: https://doc.rust-lang.org/book/ch13-04-performance.html
  - title: The Cargo Book, cargo rustc
    url: https://doc.rust-lang.org/cargo/commands/cargo-rustc.html
  - title: The Cargo Book, Profiles
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
  - title: The rustc book, --emit
    url: https://doc.rust-lang.org/rustc/command-line-arguments.html#--emit-specifies-the-types-of-output-files-to-generate
  - title: The Rust Reference, the inline attribute
    url: https://doc.rust-lang.org/reference/attributes/codegen.html#the-inline-attribute
  - title: The rustc book, v0 Symbol Format
    url: https://doc.rust-lang.org/rustc/symbol-mangling/v0.html
  - title: The standard library, Iterator::for_each
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.for_each
  - title: The standard library, Iterator::step_by
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.step_by
resources:
  - title: Rust release notes, Version 1.75.0
    url: https://doc.rust-lang.org/releases.html#version-1750-2023-12-28
    kind: reference
    note: "The release that made small functions inlinable in other crates on their own, which is why a function can be missing from its own crate's assembly."
  - title: rustc's source, cross_crate_inline.rs
    url: https://github.com/rust-lang/rust/blob/master/compiler/rustc_mir_transform/src/cross_crate_inline.rs
    kind: reference
    note: "The rule itself, short and commented: `#[inline(never)]` first, then no calls and a few statements, and never at `opt-level = 0` or with incremental compilation."
  - title: The rustc book, Codegen Options
    url: https://doc.rust-lang.org/rustc/codegen-options/index.html
    kind: reference
    note: "`-C no-vectorize-loops`, which turns loop vectorization off, and `-C metadata`, the hash that ends up in every mangled name."
---

## The claim

The Book's chapter 13 rewrites a search function from a `for` loop to an iterator chain, then times both on the text of a whole novel:

```
test bench_search_for  ... bench:  19,620,300 ns/iter (+/- 915,700)
test bench_search_iter ... bench:  19,234,900 ns/iter (+/- 657,200)
```

"The two implementations have similar performance!", and the conclusion: "Iterators, although a high-level abstraction, get compiled down to roughly the same code as if you’d written the lower-level code yourself."

- The `+/-` is how much the times varied from one run to the next: more than the difference between the two. A timing depends on the machine, on what else it's doing, and on the input.
- The Book calls iterators "one of Rust’s zero-cost abstractions", after Bjarne Stroustrup's rule for C++: "What you don’t use, you don’t pay for. And further: What you do use, you couldn’t hand code any better."
- It goes further: "In many cases, Rust code using iterators compiles to the same assembly you’d write by hand."

Assembly is the machine's own instructions, written as text. This lesson checks the claim there: it builds a loop and an iterator chain that do the same work, and reads what the compiler makes of each. The answer is the same on every build, with no stopwatch.

## Two profiles

A new library package, `loops`, with the same sum written twice:

```console runnable
$ cargo new --lib loops
    Creating library `loops` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
pub fn sum_loop(v: &[i32]) -> i32 {
    let mut total = 0;
    for x in v {
        total += x;
    }
    total
}

pub fn sum_iter(v: &[i32]) -> i32 {
    v.iter().sum()
}
```

- `sum_loop` adds the numbers with a `for` loop, `sum_iter` with `sum`. Both return the same total for any slice.
- A library has no `main`. Its functions are what the lesson compiles and reads.

Cargo builds with a profile, a set of settings for the compiler:

```console runnable
$ cargo build
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
$ cargo build --release
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.03s
$ ls target
CACHEDIR.TAG
debug
release
```

- `cargo build` uses the `dev` profile, "[unoptimized + debuginfo]". Its defaults include `opt-level = 0`, "no optimizations", `debug = true`, information for a debugger, and `overflow-checks = true`, a panic when arithmetic overflows.
- `--release` uses the `release` profile, "[optimized]": `opt-level = 3`, "all optimizations", `debug = false` and `overflow-checks = false`.
- Each profile builds into its own folder under `target`: `debug` for `dev`, and `release`.
- Benchmarks like the Book's run with `cargo bench`, whose `bench` profile is `inherits = "release"`. A question about speed is a question about a release build: that's the code that runs.

## The assembly file

`cargo build` has no way to ask for the assembly. `cargo rustc` builds the package the same way, and passes what comes after `--` to the compiler: "The specified args will all be passed to the final compiler invocation, not any of the dependencies."

rustc's `--emit asm` "Generates a file with the crate’s assembly code.":

```console runnable
$ cargo rustc --release -- --emit asm=loops.s
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.02s
$ ls
Cargo.lock
Cargo.toml
loops.s
src
target
$ wc -l loops.s
82 loops.s
```

- "Each emit type can optionally be followed by `=` to specify an explicit output path that only applies to the output of that type.": `asm=loops.s` puts the file in the package's folder, next to `Cargo.toml`. Without a path, it goes into `target/release/deps`, with a hash in its name.
- 82 lines, for two functions of a few lines each.
- Run the same command again with nothing changed, and Cargo only prints `Finished`: the package is up to date, and `loops.s` isn't written again. A change to `src/lib.rs`, or to the arguments after `--`, makes it compile again.

The whole file:

```console runnable
$ cat loops.s
	.file	"loops.435cfa15ae697369-cgu.0"
	.section	.text._RNvCs5MzvoRo03Fd_5loops8sum_iter,"ax",@progbits
	.globl	_RNvCs5MzvoRo03Fd_5loops8sum_iter
	.p2align	2
	.type	_RNvCs5MzvoRo03Fd_5loops8sum_iter,@function
_RNvCs5MzvoRo03Fd_5loops8sum_iter:
	.cfi_startproc
	cbz	x1, .LBB0_3
	cmp	x1, #4
	b.hs	.LBB0_4
	mov	x9, xzr
	mov	w8, wzr
	b	.LBB0_13
.LBB0_3:
	mov	w8, wzr
	mov	w0, w8
	ret
.LBB0_4:
	cmp	x1, #16
	b.hs	.LBB0_6
	mov	x9, xzr
	mov	w8, wzr
	b	.LBB0_10
.LBB0_6:
	movi	v0.2d, #0000000000000000
	movi	v1.2d, #0000000000000000
	and	x10, x1, #0xc
	movi	v2.2d, #0000000000000000
	movi	v3.2d, #0000000000000000
	and	x9, x1, #0x1ffffffffffffff0
	add	x8, x0, #32
	and	x11, x1, #0x1ffffffffffffff0
.LBB0_7:
	ldp	q4, q5, [x8, #-32]
	subs	x11, x11, #16
	ldp	q6, q7, [x8], #64
	add	v0.4s, v4.4s, v0.4s
	add	v1.4s, v5.4s, v1.4s
	add	v2.4s, v6.4s, v2.4s
	add	v3.4s, v7.4s, v3.4s
	b.ne	.LBB0_7
	add	v0.4s, v1.4s, v0.4s
	cmp	x1, x9
	add	v0.4s, v2.4s, v0.4s
	add	v0.4s, v3.4s, v0.4s
	addv	s0, v0.4s
	fmov	w8, s0
	b.eq	.LBB0_15
	cbz	x10, .LBB0_13
.LBB0_10:
	movi	v0.2d, #0000000000000000
	mov	x10, x9
	and	x9, x1, #0x1ffffffffffffffc
	mov	v0.s[0], w8
	add	x8, x0, x10, lsl #2
	sub	x10, x10, x9
.LBB0_11:
	ldr	q1, [x8], #16
	adds	x10, x10, #4
	add	v0.4s, v1.4s, v0.4s
	b.ne	.LBB0_11
	addv	s0, v0.4s
	cmp	x1, x9
	fmov	w8, s0
	b.eq	.LBB0_15
.LBB0_13:
	add	x10, x0, x9, lsl #2
	sub	x9, x1, x9
.LBB0_14:
	ldr	w11, [x10], #4
	subs	x9, x9, #1
	add	w8, w11, w8
	b.ne	.LBB0_14
.LBB0_15:
	mov	w0, w8
	ret
.Lfunc_end0:
	.size	_RNvCs5MzvoRo03Fd_5loops8sum_iter, .Lfunc_end0-_RNvCs5MzvoRo03Fd_5loops8sum_iter
	.cfi_endproc

	.ident	"rustc version 1.99.0 (b940084d7 2026-09-28)"
	.section	".note.GNU-stack","",@progbits
```

A line is one of three things:

- **A directive**, indented and starting with a dot, is for the assembler, not the processor:
  - `.file` names the code it came from: `loops`, a hash that identifies this build of the crate, and `cgu.0`, codegen unit 0. rustc splits a crate into codegen units and compiles them in parallel.
  - `.section .text.…,"ax",@progbits` puts the function in a section of its own, of code: `a` for allocated in memory, `x` for executable, and `@progbits` for contents stored in the file.
  - `.globl` makes the name visible to the linker, so other code can call the function. `.type …,@function` marks the name as a function.
  - `.p2align 2` starts the function at an address that's a multiple of 2², 4: every aarch64 instruction is 4 bytes.
  - `.cfi_startproc` and `.cfi_endproc` mark where the function's call frame information starts and ends, the records a panic or a debugger uses to walk back through the calls on the stack.
  - `.size` is the function's size in bytes: from its name to `.Lfunc_end0`.
  - `.ident` names the compiler that made the file: rustc 1.99.0. `.note.GNU-stack` tells the linker that the code doesn't need a stack it can run code from.
- **A label** ends in `:` and starts at the left edge: a name for the address of the next instruction. `_RNvCs5MzvoRo03Fd_5loops8sum_iter:` is the function, and `.LBB0_3:` and the other `.L` labels are places inside it that the code jumps to.
- **An instruction**, indented, is one step for the processor: `cbz x1, .LBB0_3` and every line like it. The next sections read them.

The labels that start with `_R` are the functions:

```console runnable
$ grep -E '^_R.*:$' loops.s
_RNvCs5MzvoRo03Fd_5loops8sum_iter:
```

There is one. `sum_loop` isn't in the file.

## Where sum_loop went

`--emit mir` writes the code as rustc has it before it makes machine code, "rustc’s mid-level intermediate representation", MIR:

```console runnable
$ cargo rustc --release -- --emit mir=loops.mir
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.02s
$ grep -E '^fn |-> \[return' loops.mir
fn sum_loop(_1: &[i32]) -> i32 {
fn sum_iter(_1: &[i32]) -> i32 {
        _0 = <std::slice::Iter<'_, i32> as Iterator>::fold::<i32, {closure@<i32 as Sum<&i32>>::sum<std::slice::Iter<'_, i32>>::{closure#0}}>(move _2, const 0_i32, const ZeroSized: {closure@<i32 as Sum<&i32>>::sum<std::slice::Iter<'_, i32>>::{closure#0}}) -> [return: bb1, unwind continue];
```

- The `grep` prints each function's first line, and each call: a call in MIR ends with `-> [return: …]`, where to go on when it returns.
- `sum_iter` calls `<std::slice::Iter<'_, i32> as Iterator>::fold`, with `const 0_i32`, the total to start from, and the closure from `<i32 as Sum<&i32>>::sum`: `sum` is built on `fold`. `_1` is the function's first argument, `v`, `_2` is `v.iter()`, and `_0` is the value the function returns.
- `sum_loop` calls nothing. In a release build rustc has already inlined the loop's `into_iter` and `next`, and the `+=`, into it: their code is copied in, in place of the calls.

A function with no calls and a few statements is small enough to be inlined into code in other crates. Since Rust 1.75, rustc finds such functions itself: the release notes for Version 1.75.0 say "Automatically enable cross-crate inlining for small functions". The machine code of a function inlined across crates is made in the crates that call it, so `loops.s`, the library's own, has none for `sum_loop`.

The `inline` attribute "suggests whether a copy of the attributed function’s code should be placed in the caller rather than generating a call to the function.", and "rustc automatically inlines functions when doing so seems worthwhile." `#[inline(never)]` "suggests that inline expansion should never be performed.", and rustc checks it before its own rule. Its source says why: "Obey source annotations first; this is important because it means we can use #[inline(never)] to force code generation."

```console runnable
$ cat src/lib.rs
#[inline(never)]
pub fn sum_loop(v: &[i32]) -> i32 {
    let mut total = 0;
    for x in v {
        total += x;
    }
    total
}

#[inline(never)]
pub fn sum_iter(v: &[i32]) -> i32 {
    v.iter().sum()
}
$ cargo rustc --release -- --emit asm=loops.s
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.02s
$ grep -E '^_R.*:$' loops.s
_RNvCs5MzvoRo03Fd_5loops8sum_iter:
_RNvCs5MzvoRo03Fd_5loops8sum_loop:
$ grep -E '^_R.*:$' loops.s | c++filt
loops[435cfa15ae697369]::sum_iter:
loops[435cfa15ae697369]::sum_loop:
```

- Both functions are in the file now. `#[inline(never)]` is for looking at assembly: on a real function, it would keep rustc from inlining it where that helps.
- The names are mangled: Rust's paths, `loops::sum_iter`, written with letters, digits and `_` only. "A mangled symbol starts with the two characters _R which is a prefix to identify the symbol as a Rust symbol."
- In `_RNvCs5MzvoRo03Fd_5loops8sum_iter`, `N` starts a path to a name inside something else, here the crate, and `v` is a namespace letter that rustc uses for itself. `C` is the root of a crate, and `s5MzvoRo03Fd_` its disambiguator: "Since Rust supports linking multiple crates with the same name, the disambiguator is used to make the name unique across the crate graph." `5loops` and `8sum_iter` are names, each after its length.
- `c++filt`, the demangler from GNU binutils, reads Rust names too: `loops[435cfa15ae697369]::sum_iter`, with the disambiguator in hex, in brackets, the hash from the `.file` line. The rustc book names a tool of Rust's own, `rustfilt`, which isn't installed here.

## Reading a vectorized loop

Assembly is written for one kind of processor, and this machine's is:

```console runnable
$ uname -m
aarch64
```

`aarch64` is 64-bit ARM. A shell function prints one function from the file, without its directives:

```console runnable
$ asm() { awk "/$1:\$/,/^\.Lfunc_end/" "${2:-loops.s}" | grep -v -E '^\s+\.'; }
$ asm sum_loop
_RNvCs5MzvoRo03Fd_5loops8sum_loop:
	cbz	x1, .LBB1_3
	lsl	x9, x1, #2
	sub	x8, x9, #4
	cmp	x8, #12
	b.hs	.LBB1_4
	mov	w8, wzr
	mov	x11, x0
	b	.LBB1_13
.LBB1_3:
	mov	w8, wzr
	mov	w0, w8
	ret
.LBB1_4:
	lsr	x10, x8, #2
	cmp	x8, #60
	add	x10, x10, #1
	b.hs	.LBB1_6
	mov	x12, xzr
	mov	w8, wzr
	b	.LBB1_10
.LBB1_6:
	movi	v0.2d, #0000000000000000
	movi	v1.2d, #0000000000000000
	and	x12, x10, #0x7ffffffffffffff0
	movi	v2.2d, #0000000000000000
	movi	v3.2d, #0000000000000000
	add	x11, x0, x12, lsl #2
	and	x13, x10, #0xc
	add	x8, x0, #32
	and	x14, x10, #0x7ffffffffffffff0
.LBB1_7:
	ldp	q4, q5, [x8, #-32]
	subs	x14, x14, #16
	ldp	q6, q7, [x8], #64
	add	v0.4s, v4.4s, v0.4s
	add	v1.4s, v5.4s, v1.4s
	add	v2.4s, v6.4s, v2.4s
	add	v3.4s, v7.4s, v3.4s
	b.ne	.LBB1_7
	add	v0.4s, v1.4s, v0.4s
	cmp	x10, x12
	add	v0.4s, v2.4s, v0.4s
	add	v0.4s, v3.4s, v0.4s
	addv	s0, v0.4s
	fmov	w8, s0
	b.eq	.LBB1_15
	cbz	x13, .LBB1_13
.LBB1_10:
	movi	v0.2d, #0000000000000000
	add	x13, x0, x12, lsl #2
	mov	v0.s[0], w8
	and	x8, x10, #0x7ffffffffffffffc
	add	x11, x0, x8, lsl #2
	sub	x12, x12, x8
.LBB1_11:
	ldr	q1, [x13], #16
	adds	x12, x12, #4
	add	v0.4s, v1.4s, v0.4s
	b.ne	.LBB1_11
	addv	s0, v0.4s
	cmp	x10, x8
	fmov	w8, s0
	b.eq	.LBB1_15
.LBB1_13:
	add	x9, x0, x9
.LBB1_14:
	ldr	w10, [x11], #4
	cmp	x11, x9
	add	w8, w10, w8
	b.ne	.LBB1_14
.LBB1_15:
	mov	w0, w8
	ret
.Lfunc_end1:
```

- `awk "/$1:\$/,/^\.Lfunc_end/"` prints the lines from the one that ends in the function's name and a `:`, to the next `.Lfunc_end` label. `"${2:-loops.s}"` is the file: the second argument, or `loops.s` if there's none.
- `grep -v -E '^\s+\.'` drops the directives: lines of spaces or tabs, then a dot.

What the instructions work with:

- `x0` to `x30` are 64-bit registers, and `w0` to `w30` the low 32 bits of the same ones: an `i32` lives in a `w` register. `xzr` and `wzr` always read as 0.
- A slice comes in two registers: `x0` is the address of its first `i32`, and `x1` its length. The function returns its `i32` in `w0`.
- `v0` to `v31` are 128-bit vector registers. `v0.4s` is `v0` as four 32-bit numbers, four `i32`s side by side, and `q4` is all 128 bits of `v4`, for loading and storing.

`sum_loop`, from the top:

- `cbz x1, .LBB1_3`: compare and branch on zero. An empty slice jumps to `.LBB1_3`, which puts 0 in `w8`, copies it to `w0`, and returns with `ret`.
- `lsl x9, x1, #2` shifts the length left 2 bits, × 4: the slice's size in bytes. `sum_loop` measures in bytes: it works with addresses, the way the slice's iterator does. `cmp x8, #12` and `b.hs` (branch if higher or same) send a slice of fewer than 4 items to `.LBB1_13`, the one-at-a-time loop, and `cmp x8, #60` sends fewer than 16 to `.LBB1_10`.
- `.LBB1_6`: four `movi vN.2d, #0000000000000000` set `v0` to `v3` to 0: four vectors of four, 16 running totals. The `and`s work out how many items the main loop takes, the length rounded down to a multiple of 16, and `add x8, x0, #32` points `x8` 32 bytes into the slice.
- `.LBB1_7` is the main loop. `ldp q4, q5, [x8, #-32]` loads a pair: 32 bytes from 32 before `x8`, eight `i32`s, into `v4` and `v5`. `ldp q6, q7, [x8], #64` loads the next eight, then moves `x8` on 64 bytes.
- The four `add vN.4s, …` add four numbers each: 16 numbers a pass, in four instructions. `subs x14, x14, #16` takes 16 from the count, and `b.ne .LBB1_7` loops while it isn't 0.
- After the loop, three `add`s put the four vectors' totals together in `v0`, `addv s0, v0.4s` adds `v0`'s four numbers into one, and `fmov w8, s0` copies it to `w8`.
- `.LBB1_11` takes what's left 4 at a time, with one `ldr q1` and one `add` a pass. `.LBB1_14` takes the last few one at a time: `ldr w10, [x11], #4` loads one `i32` and moves on 4 bytes, `add w8, w10, w8` adds it, and `cmp x11, x9` checks for the end of the slice.
- `mov w0, w8` and `ret` return the total.

Doing the work of several passes of a loop with one instruction on several numbers is what the Profiles chapter calls "loop vectorization". The compiler did it for a plain `for` loop.

```console runnable
$ asm sum_iter
_RNvCs5MzvoRo03Fd_5loops8sum_iter:
	cbz	x1, .LBB0_3
	cmp	x1, #4
	b.hs	.LBB0_4
	mov	x9, xzr
	mov	w8, wzr
	b	.LBB0_13
.LBB0_3:
	mov	w8, wzr
	mov	w0, w8
	ret
.LBB0_4:
	cmp	x1, #16
	b.hs	.LBB0_6
	mov	x9, xzr
	mov	w8, wzr
	b	.LBB0_10
.LBB0_6:
	movi	v0.2d, #0000000000000000
	movi	v1.2d, #0000000000000000
	and	x10, x1, #0xc
	movi	v2.2d, #0000000000000000
	movi	v3.2d, #0000000000000000
	and	x9, x1, #0x1ffffffffffffff0
	add	x8, x0, #32
	and	x11, x1, #0x1ffffffffffffff0
.LBB0_7:
	ldp	q4, q5, [x8, #-32]
	subs	x11, x11, #16
	ldp	q6, q7, [x8], #64
	add	v0.4s, v4.4s, v0.4s
	add	v1.4s, v5.4s, v1.4s
	add	v2.4s, v6.4s, v2.4s
	add	v3.4s, v7.4s, v3.4s
	b.ne	.LBB0_7
	add	v0.4s, v1.4s, v0.4s
	cmp	x1, x9
	add	v0.4s, v2.4s, v0.4s
	add	v0.4s, v3.4s, v0.4s
	addv	s0, v0.4s
	fmov	w8, s0
	b.eq	.LBB0_15
	cbz	x10, .LBB0_13
.LBB0_10:
	movi	v0.2d, #0000000000000000
	mov	x10, x9
	and	x9, x1, #0x1ffffffffffffffc
	mov	v0.s[0], w8
	add	x8, x0, x10, lsl #2
	sub	x10, x10, x9
.LBB0_11:
	ldr	q1, [x8], #16
	adds	x10, x10, #4
	add	v0.4s, v1.4s, v0.4s
	b.ne	.LBB0_11
	addv	s0, v0.4s
	cmp	x1, x9
	fmov	w8, s0
	b.eq	.LBB0_15
.LBB0_13:
	add	x10, x0, x9, lsl #2
	sub	x9, x1, x9
.LBB0_14:
	ldr	w11, [x10], #4
	subs	x9, x9, #1
	add	w8, w11, w8
	b.ne	.LBB0_14
.LBB0_15:
	mov	w0, w8
	ret
.Lfunc_end0:
$ asm sum_loop | grep -c '\.4s'
10
$ asm sum_iter | grep -c '\.4s'
10
```

- The same loops, with the same instructions: four vectors, 16 numbers a pass, then 4, then one at a time. The register numbers differ, and `sum_iter` counts items, `cmp x1, #4`, where `sum_loop` counts bytes.
- `grep -c '\.4s'` counts the lines that work on four `i32`s at once: 10 in each. For a function over `i32`s on this machine, 0 means no loop in it is vectorized. It's a quick test, not a measurement: other types use other shapes, `.16b` for 16 bytes, `.8h` for eight 16-bit numbers, `.2d` for two 64-bit ones.

## Debug builds

Without `--release`, `cargo rustc` uses the `dev` profile:

```console runnable
$ cargo rustc -- --emit asm=debug.s
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ wc -l loops.s debug.s
  165 loops.s
 3874 debug.s
 4039 total
$ grep -c -E '^_R.*:$' loops.s debug.s
loops.s:2
debug.s:13
$ asm sum_loop debug.s
_RNvCs99PV6J0349n_5loops8sum_loop:
.Lfunc_begin5:
	sub	sp, sp, #80
	stp	x29, x30, [sp, #64]
	add	x29, sp, #64
	mov	x8, x0
	stur	x8, [x29, #-24]
	stur	x1, [x29, #-16]
.Ltmp35:
	str	wzr, [sp, #12]
.Ltmp36:
	bl	_RNvXs_NtNtCslpfLnFkgLmC_4core5slice4iterRSlNtNtNtNtB8_4iter6traits7collect12IntoIterator9into_iterCs99PV6J0349n_5loops
	str	x0, [sp, #16]
	str	x1, [sp, #24]
.Ltmp37:
	b	.LBB5_1
.LBB5_1:
	add	x0, sp, #16
	bl	_RNvXs2J_NtNtCslpfLnFkgLmC_4core5slice4iterINtB6_4IterlENtNtNtNtBa_4iter6traits8iterator8Iterator4nextCs99PV6J0349n_5loops
	str	x0, [sp, #32]
	ldr	x8, [sp, #32]
	subs	x8, x8, #0
	cset	x8, ne
	tbnz	w8, #0, .LBB5_2
	b	.LBB5_3
.LBB5_2:
	ldr	x1, [sp, #32]
	stur	x1, [x29, #-8]
.Ltmp38:
	add	x0, sp, #12
	adrp	x2, .Lanon.26a2169828e1c03bbc938ee04ad29fd2.8
	add	x2, x2, :lo12:.Lanon.26a2169828e1c03bbc938ee04ad29fd2.8
	bl	_RNvXs5R_NtNtCslpfLnFkgLmC_4core3ops5arithlINtB6_9AddAssignRlE10add_assignCs99PV6J0349n_5loops
	b	.LBB5_1
.Ltmp39:
.LBB5_3:
	ldr	w0, [sp, #12]
.Ltmp40:
	ldp	x29, x30, [sp, #64]
	add	sp, sp, #80
	ret
.Ltmp41:
.Lfunc_end5:
```

- `debug.s` has 3874 lines and 13 functions. The 11 that aren't in `src/lib.rs` are code from the standard library that the two call, and that calls in turn: with nothing inlined, each is made in this crate as a function of its own.
- The name's disambiguator, `s99PV6J0349n_`, isn't the release build's. Cargo hands rustc a hash of the build's settings, `-C metadata`, and "Mangled symbols will incorporate a hash of the metadata." `cargo build -v` prints it, a different one for each profile.
- `sum_loop` keeps everything in memory. `sub sp, sp, #80` makes 80 bytes of room on the stack, and `stp x29, x30, [sp, #64]` saves the frame pointer and the return address, which every `bl` overwrites. `stur x8, [x29, #-24]` and `stur x1, [x29, #-16]` store `v`, and `str wzr, [sp, #12]` stores 0 as `total`.
- `bl` is a call: branch with link, which leaves the return address in `x30`. The first makes the iterator, and `str x0, [sp, #16]` and `str x1, [sp, #24]` store it. At `.LBB5_1`, each pass calls the iterator's `next`: `x0` comes back as the address of the item, or 0 for `None`, and `cset` and `tbnz` turn that into a jump to `.LBB5_2` or to the end.
- `.LBB5_2` calls `add_assign` with the address of `total` in `x0`, the address of the item in `x1`, and in `x2` the address of a record of where the `+=` is in `src/lib.rs`, for the message if it overflows. The `dev` profile checks for overflow.
- The `.Lfunc_begin` and `.Ltmp` labels are places the debug information points at.

`c++filt` names the calls:

```console runnable
$ asm sum_loop debug.s | grep -E '^\s+bl\s' | c++filt
	bl	<&[i32] as core[f95829038d642618]::iter::traits::collect::IntoIterator>::into_iter
	bl	<core[f95829038d642618]::slice::iter::Iter<i32> as core[f95829038d642618]::iter::traits::iterator::Iterator>::next
	bl	<i32 as core[f95829038d642618]::ops::arith::AddAssign<&i32>>::add_assign
$ asm sum_iter debug.s | grep -E '^\s+bl\s' | c++filt
	bl	<[i32]>::iter
	bl	<core[f95829038d642618]::slice::iter::Iter<i32> as core[f95829038d642618]::iter::traits::iterator::Iterator>::sum::<i32>
$ asm sum_loop debug.s | grep -c '\.4s'
0
```

- In `sum_loop`, the `for` loop as it's written underneath: `IntoIterator::into_iter`, then `Iterator::next` on the slice's `Iter` for each item, and `AddAssign::add_assign` for each `+=`.
- In `sum_iter`, `iter` and `Iterator::sum`, which goes on to call more.
- No `.4s`: nothing is vectorized. A debug build is made to build fast and to be easy to step through in a debugger. It tells you nothing about which form is faster.

## Indexes and bounds checks

The Book's list of what makes iterators fast includes "eliminating bounds checking on array access". `a[i]` checks that `i` is less than `a.len()`, and panics if it isn't. Two dot products, an index loop and a `zip`:

```console runnable
$ cat src/lib.rs
#[inline(never)]
pub fn dot_index(a: &[i32], b: &[i32]) -> i32 {
    let mut total = 0;
    for i in 0..a.len() {
        total += a[i] * b[i];
    }
    total
}

#[inline(never)]
pub fn dot_zip(a: &[i32], b: &[i32]) -> i32 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}
$ cargo rustc --release -- --emit asm=loops.s
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.02s
$ asm dot_index
_RNvCs5MzvoRo03Fd_5loops9dot_index:
	stp	x29, x30, [sp, #-16]!
	mov	x29, sp
	cbz	x1, .LBB1_4
	sub	x8, x1, #1
	cmp	x3, x8
	b.ls	.LBB1_17
	cmp	x1, #3
	b.hi	.LBB1_5
	mov	w8, wzr
	mov	x9, xzr
	b	.LBB1_14
.LBB1_4:
	mov	w8, wzr
	mov	w0, w8
	ldp	x29, x30, [sp], #16
	ret
.LBB1_5:
	cmp	x1, #16
	b.hs	.LBB1_7
	mov	x9, xzr
	mov	w8, wzr
	b	.LBB1_11
.LBB1_7:
	movi	v0.2d, #0000000000000000
	movi	v1.2d, #0000000000000000
	and	x10, x1, #0xc
	movi	v2.2d, #0000000000000000
	movi	v3.2d, #0000000000000000
	and	x9, x1, #0x1ffffffffffffff0
	add	x8, x0, #32
	add	x11, x2, #32
	and	x12, x1, #0x1ffffffffffffff0
.LBB1_8:
	ldp	q4, q5, [x8, #-32]
	subs	x12, x12, #16
	ldp	q6, q7, [x8], #64
	ldp	q16, q17, [x11, #-32]
	ldp	q18, q19, [x11], #64
	mla	v0.4s, v16.4s, v4.4s
	mla	v1.4s, v17.4s, v5.4s
	mla	v2.4s, v18.4s, v6.4s
	mla	v3.4s, v19.4s, v7.4s
	b.ne	.LBB1_8
	add	v0.4s, v1.4s, v0.4s
	add	v1.4s, v3.4s, v2.4s
	cmp	x1, x9
	add	v0.4s, v1.4s, v0.4s
	addv	s0, v0.4s
	fmov	w8, s0
	b.eq	.LBB1_16
	cbz	x10, .LBB1_14
.LBB1_11:
	movi	v0.2d, #0000000000000000
	lsl	x11, x9, #2
	mov	x10, x9
	and	x9, x1, #0x1ffffffffffffffc
	mov	v0.s[0], w8
	sub	x8, x10, x9
	add	x10, x2, x11
	add	x11, x0, x11
.LBB1_12:
	ldr	q1, [x11], #16
	adds	x8, x8, #4
	ldr	q2, [x10], #16
	mla	v0.4s, v2.4s, v1.4s
	b.ne	.LBB1_12
	addv	s0, v0.4s
	cmp	x1, x9
	fmov	w8, s0
	b.eq	.LBB1_16
.LBB1_14:
	lsl	x11, x9, #2
	sub	x9, x1, x9
	add	x10, x2, x11
	add	x11, x0, x11
.LBB1_15:
	ldr	w12, [x11], #4
	subs	x9, x9, #1
	ldr	w13, [x10], #4
	madd	w8, w13, w12, w8
	b.ne	.LBB1_15
.LBB1_16:
	mov	w0, w8
	ldp	x29, x30, [sp], #16
	ret
.LBB1_17:
	adrp	x2, .Lanon.eadc0f986e759fa863e25139996ad933.1
	add	x2, x2, :lo12:.Lanon.eadc0f986e759fa863e25139996ad933.1
	mov	x0, x3
	mov	x1, x3
	bl	_RNvNtCslpfLnFkgLmC_4core9panicking18panic_bounds_check
.Lfunc_end1:
```

- `a` comes in `x0` and `x1`, and `b` in `x2` and `x3`. `stp x29, x30, [sp, #-16]!` and `mov x29, sp` set up a stack frame: the function can call another, `panic_bounds_check`.
- `a[i]` needs no check: `i` comes from `0..a.len()`, and the compiler knows it's in bounds. `b[i]` does.
- `sub x8, x1, #1` is `a.len() - 1`, the last index. `cmp x3, x8` and `b.ls .LBB1_17`, branch if lower or same, jump to the panic when `b.len()` is no more than the last index: when some `b[i]` would be out of bounds.
- That's one check, before the loop, not one for each item. The loop would have panicked at index `b.len()`, and the function panics before it starts: no one can see the difference, since a panic loses `total` either way. `mov x0, x3` and `mov x1, x3` pass `b.len()` as both the index and the length, the message the loop would have printed.
- With the check out of the way, the loop is vectorized: `mla v0.4s, v16.4s, v4.4s` is multiply-add, `v0 += v16 × v4`, on four numbers at once. `madd w8, w13, w12, w8` is the same on one, in the one-at-a-time loop.

`zip` stops at the end of the shorter of the two:

```console runnable
$ asm dot_zip | head -9
_RNvCs5MzvoRo03Fd_5loops7dot_zip:
	cmp	x3, x1
	csel	x9, x3, x1, lo
	cbz	x9, .LBB0_3
	cmp	x9, #4
	b.hs	.LBB0_4
	mov	w8, wzr
	mov	x10, xzr
	b	.LBB0_13
$ asm dot_index | grep -c '\.4s'
10
$ asm dot_zip | grep -c '\.4s'
10
```

- `cmp x3, x1` and `csel x9, x3, x1, lo`, conditional select, put the smaller length in `x9`: `b.len()` if it's lower, else `a.len()`. Every item it reads is in bounds, so there's nothing to check and no panic.
- Both are vectorized, 10 lines each.

The two aren't the same function when `b` is shorter. A `main.rs` next to `lib.rs` is a program that uses the library, as `loops::`:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3];
    let b = [4, 5];
    println!("zip:   {}", loops::dot_zip(&a, &b));
    println!("index: {}", loops::dot_index(&a, &b));
}
$ cargo run -q
zip:   14

thread 'main' (121314) panicked at src/lib.rs:5:25:
index out of bounds: the len is 2 but the index is 2
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ rm src/main.rs
```

- `dot_zip` gives 1 × 4 + 2 × 5, 14, and ignores the 3. `dot_index` panics, at `src/lib.rs:5:25`, the `b[i]`.
- Pick by what the function means. Lengths that must match are a bug when they don't: index, or check them first with `assert_eq!`. Pairs as far as both go is `zip`. The speed is the same.

## A for loop over a chain

`chain` from the last lesson joins two slices. Three ways to add them all up:

```console runnable
$ cat src/lib.rs
#[inline(never)]
pub fn both_for(a: &[i32], b: &[i32]) -> i32 {
    let mut total = 0;
    for x in a.iter().chain(b) {
        total += x;
    }
    total
}

#[inline(never)]
pub fn both_sum(a: &[i32], b: &[i32]) -> i32 {
    a.iter().chain(b).sum()
}

#[inline(never)]
pub fn both_for_each(a: &[i32], b: &[i32]) -> i32 {
    let mut total = 0;
    a.iter().chain(b).for_each(|x| total += x);
    total
}
$ cargo rustc --release -- --emit asm=loops.s
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.03s
$ asm both_for | grep -c '\.4s'
0
$ asm both_sum | grep -c '\.4s'
20
$ asm both_for_each | grep -c '\.4s'
20
```

- `sum` and `for_each` are vectorized, 20 lines each: two loops of 10, one for each slice. The `for` loop isn't.

```console runnable
$ asm both_for
_RNvCs5MzvoRo03Fd_5loops8both_for:
	add	x9, x2, x3, lsl #2
	add	x10, x0, x1, lsl #2
	mov	x8, x0
	mov	w0, wzr
	b	.LBB1_3
.LBB1_1:
	add	x11, x8, #4
.LBB1_2:
	ldr	w12, [x8]
	mov	x8, x11
	add	w0, w12, w0
.LBB1_3:
	cmp	x8, x10
	ccmp	x8, #0, #4, ne
	b.ne	.LBB1_1
	cmp	x2, x9
	b.eq	.LBB1_6
	add	x12, x2, #4
	mov	x11, xzr
	mov	x8, x2
	mov	x2, x12
	b	.LBB1_2
.LBB1_6:
	ret
.Lfunc_end1:
```

- One loop, one item a pass: `ldr w12, [x8]` loads an `i32`, and `add w0, w12, w0` adds it.
- And a check of where it is, on every pass. `cmp x8, x10` tests for the end of `a`, and `ccmp x8, #0, #4, ne`, a conditional compare, tests `x8` for 0 only if it isn't at the end. `x8` is 0 once `a` is used up: the `Chain` keeps `a` in an `Option`, and sets it to `None`. Then `cmp x2, x9` tests for the end of `b`.
- A `for` loop calls `next` for each item, and `Chain`'s `next` has to ask which of the two it's on, every time.

The docs for `for_each`: "In some cases for_each may also be faster than a loop, because it will use internal iteration on adapters like Chain." With internal iteration the iterator runs the loop itself, and calls the closure for each item. `sum` is built on `fold`, as the MIR showed, and so is `for_each`. A `Chain`'s `fold` folds all of `a`, then all of `b`: two plain loops, which the compiler vectorizes like any other.

## Every other item

Three ways to add the items at even indexes, 0, 2, 4 and on:

```console runnable
$ cat src/lib.rs
#[inline(never)]
pub fn evens_while(v: &[i32]) -> i32 {
    let mut total = 0;
    let mut i = 0;
    while i < v.len() {
        total += v[i];
        i += 2;
    }
    total
}

#[inline(never)]
pub fn evens_step_by(v: &[i32]) -> i32 {
    v.iter().step_by(2).sum()
}

#[inline(never)]
pub fn evens_indexes(v: &[i32]) -> i32 {
    (0..v.len()).step_by(2).map(|i| v[i]).sum()
}
$ cargo rustc --release -- --emit asm=loops.s
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.03s
$ asm evens_while | grep -c '\.4s'
10
$ asm evens_step_by | grep -c '\.4s'
0
$ asm evens_indexes | grep -c '\.4s'
8
```

- The `while` loop is vectorized, 10. `step_by(2)` on the slice's iterator isn't, 0. `step_by(2)` on a range of indexes, with `map` reading `v[i]`, is vectorized, 8 lines, in a different shape.

```console runnable
$ asm evens_step_by
_RNvCs5MzvoRo03Fd_5loops13evens_step_by:
	cbz	x1, .LBB2_5
	lsl	x9, x1, #2
	mov	x8, x0
	ldr	w0, [x0]
	sub	x10, x9, #9
	cmn	x10, #6
	b.hi	.LBB2_4
	sub	x9, x9, #4
	add	x8, x8, #8
.LBB2_3:
	ldr	w10, [x8], #8
	sub	x9, x9, #8
	cmp	x9, #4
	add	w0, w10, w0
	b.hi	.LBB2_3
.LBB2_4:
	ret
.LBB2_5:
	mov	w0, wzr
	ret
.Lfunc_end2:
```

- `ldr w0, [x0]` loads `v[0]` before the loop: `step_by` gives the first item first. Then each pass loads one `i32`, `ldr w10, [x8], #8`, and moves on 8 bytes, two items.
- The docs: "StepBy behaves like the sequence self.next(), self.nth(step-1), self.nth(step-1), …": after the first item, each one is an `nth(1)` on the slice's iterator, which skips one and gives the next. The compiler makes a tidy loop of it, one item at a time.
- The range in `evens_indexes` makes numbers, and `map` reads each `v[i]`, a loop over indexes that the compiler can vectorize.

Iterators cost nothing in most chains, not all. Which form the compiler vectorizes depends on how each adapter is written, and on what the compiler can see through it. You find out by looking.

## Loops that stop early

`position` returns the index of the first item that matches. A loop that does the same:

```console runnable
$ cat src/lib.rs
#[inline(never)]
pub fn first_negative_loop(v: &[i32]) -> Option<usize> {
    let mut i = 0;
    while i < v.len() {
        if v[i] < 0 {
            return Some(i);
        }
        i += 1;
    }
    None
}

#[inline(never)]
pub fn first_negative_iter(v: &[i32]) -> Option<usize> {
    v.iter().position(|&x| x < 0)
}
$ cargo rustc --release -- --emit asm=loops.s
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.02s
$ asm first_negative_loop
_RNvCs5MzvoRo03Fd_5loops19first_negative_loop:
	cbz	x1, .LBB1_5
	mov	x8, x1
	mov	x9, x0
	mov	x1, xzr
	mov	w0, #1
.LBB1_2:
	ldr	w10, [x9, x1, lsl #2]
	tbnz	w10, #31, .LBB1_6
	add	x1, x1, #1
	cmp	x8, x1
	b.ne	.LBB1_2
	mov	x0, xzr
	mov	x1, x8
	ret
.LBB1_5:
	mov	x0, xzr
.LBB1_6:
	ret
.Lfunc_end1:
$ asm first_negative_iter
_RNvCs5MzvoRo03Fd_5loops19first_negative_iter:
	cbz	x1, .LBB0_4
	mov	x9, x1
	mov	x8, x0
	mov	x1, xzr
	lsl	x9, x9, #2
	mov	w0, #1
.LBB0_2:
	ldr	w10, [x8, x1, lsl #2]
	tbnz	w10, #31, .LBB0_5
	subs	x9, x9, #4
	add	x1, x1, #1
	b.ne	.LBB0_2
.LBB0_4:
	mov	x0, xzr
.LBB0_5:
	ret
.Lfunc_end0:
$ asm first_negative_loop | grep -c '\.4s'
0
$ asm first_negative_iter | grep -c '\.4s'
0
```

- The two are the same code, nearly instruction for instruction. `ldr w10, [x9, x1, lsl #2]` loads `v[i]`: the address in `x9`, plus `x1`, the index, × 4.
- `tbnz w10, #31, .LBB1_6` tests bit 31, the sign bit of an `i32`, and jumps to `ret` when it's set: the number is negative. An `Option<usize>` comes back in two registers: `x0` is 1 for `Some` and 0 for `None`, and `x1` holds the index.
- Neither is vectorized. A loop that can stop at any item is one the compiler didn't vectorize here, in either form.

## Optimizing for size

The `release` profile can be changed in `Cargo.toml`. `opt-level = "z"`: "optimize for binary size, but also turn off loop vectorization."

```console runnable
$ cat src/lib.rs
#[inline(never)]
pub fn sum_loop(v: &[i32]) -> i32 {
    let mut total = 0;
    for x in v {
        total += x;
    }
    total
}

#[inline(never)]
pub fn sum_iter(v: &[i32]) -> i32 {
    v.iter().sum()
}
$ cat Cargo.toml
[package]
name = "loops"
version = "0.1.0"
edition = "2024"

[dependencies]

[profile.release]
opt-level = "z"
$ cargo rustc --release -- --emit asm=loops.s
   Compiling loops v0.1.0 (/home/learner/lab/loops)
    Finished `release` profile [optimized] target(s) in 0.02s
$ asm sum_loop
_RNvCsei4pxKrZuTl_5loops8sum_loop:
	lsl	x9, x1, #2
	mov	w8, wzr
	cbz	x9, .LBB3_2
.LBB3_1:
	ldr	w10, [x0], #4
	sub	x9, x9, #4
	add	w8, w10, w8
	cbnz	x9, .LBB3_1
.LBB3_2:
	mov	w0, w8
	ret
.Lfunc_end3:
$ asm sum_iter
_RNvCsei4pxKrZuTl_5loops8sum_iter:
	add	x1, x0, x1, lsl #2
	b	_RINvXsc_NtNtNtCslpfLnFkgLmC_4core4iter6traits5accumlINtB6_3SumRlE3sumINtNtNtBc_5slice4iter4IterlEECsei4pxKrZuTl_5loops
.Lfunc_end2:
$ asm sum_iter | c++filt
loops[a6762b0e3f5d34a9]::sum_iter:
	add	x1, x0, x1, lsl #2
	b	<i32 as core[f95829038d642618]::iter::traits::accum::Sum<&i32>>::sum::<core[f95829038d642618]::slice::iter::Iter<i32>>
.Lfunc_end2:
```

- `sum_loop` is four instructions in a loop, one `i32` a pass: `ldr w10, [x0], #4`, `sub`, `add`, and `cbnz` back while bytes are left.
- `sum_iter` has no loop of its own. `add x1, x0, x1, lsl #2` works out the address just past the slice's end, and `b` jumps to `Sum::sum` for a slice's `Iter`, compiled into this crate, which returns straight to `sum_iter`'s caller. At `"z"`, the code that iterators are built from is left as calls more often: an iterator chain can cost calls that a loop doesn't.
- The disambiguator, `sei4pxKrZuTl_`, is new again: another setting, another hash.

## Other machines

The assembly here is aarch64's. On x86-64, the same code has other registers and other instructions, `xmm0` and `paddd` where this has `v0.4s` and `add`, and a count of `.4s` lines means nothing there. Other compiler versions make other choices: "You may also want to reevaluate your settings over time as newer versions of rustc change optimization behavior."

What carries over is the method: put the two versions in one package, with `#[inline(never)]`, build them with `--release`, and compare them with each other, on the same machine and the same compiler. Is one vectorized where the other isn't? Does one call something the other doesn't?

What this lesson's pairs showed:

- A plain chain, `iter().sum()`, `zip` with `map`, `position`, compiles to the same kind of loop as the hand-written one: zero-cost, as the Book says.
- An iterator can do better: `zip` has no bounds to check, and `sum`, `fold` and `for_each` run a `chain` as two plain loops.
- An iterator can do worse: `step_by` on a slice's iterator handles one item at a time, and so does a `for` loop over a `chain`.
- Neither form vectorized a loop that can stop early, and `opt-level = "z"` vectorizes nothing.

## Check yourself

```quiz
id: cargo-rustc-args
question: "`cargo rustc --release -- --emit asm=loops.s`. What gets `--emit asm=loops.s`?"
options:
  - text: "The rustc command that compiles this package's own code"
    correct: true
  - text: "Cargo, which writes the assembly after the build"
    why: "Cargo passes everything after `--` on, to rustc. rustc writes the file."
  - text: "Every rustc command in the build, the dependencies' included"
    why: "Only the final one: the arguments aren't passed to \"any of the dependencies\"."
explain: "`cargo rustc` builds like `cargo build`, and adds what comes after `--` to the rustc command for your package."
```

```quiz
id: missing-function
question: "`loops.s` from a release build has `sum_iter` in it, and not `sum_loop`, a public function with no calls. Why?"
options:
  - text: "rustc made `sum_loop` inlinable in other crates, so its code is made in the crates that call it, and the library itself doesn't"
    correct: true
  - text: "Nothing calls it, so the release build left it out"
    why: "It's `pub`: other crates can call it, and get its code when they do."
  - text: "Its code is in `debug.s`, since it's too small to optimize"
    why: "The debug build has every function as a function of its own, but that's because nothing is inlined there."
explain: "Since Rust 1.75, small functions with no calls are inlinable across crates without an attribute. `#[inline(never)]` keeps a function's code in its own crate."
```

```quiz
id: spot-the-vector
question: "Which of these aarch64 instructions adds four `i32`s at once?"
options:
  - text: "`add v0.4s, v4.4s, v0.4s`"
    correct: true
  - text: "`add w8, w10, w8`"
    why: "A `w` register holds one 32-bit number: this is one addition."
  - text: "`ldr w10, [x11], #4`"
    why: "That loads one `i32`, and moves the address on 4 bytes. It adds nothing."
explain: "`v0.4s` is the 128-bit register `v0` as four 32-bit numbers. One `add` on it does four additions."
```

```quiz
id: index-vs-zip
question: "`dot_index` reads `b[i]` for each `i` in `0..a.len()`, and `dot_zip` zips `a` with `b`. `a` has 3 items and `b` has 2. What happens?"
options:
  - text: "`dot_index` panics, index out of bounds, and `dot_zip` adds up the first two products"
    correct: true
  - text: "Both panic"
    why: "`zip` stops at the end of the shorter one. It never reads past it."
  - text: "Both add up the first two products"
    why: "`b[2]` is out of bounds, and indexing past the end panics."
explain: "In a release build both are vectorized: the index loop checks `b`'s length once, before the loop. They differ in what they do with a short `b`, not in speed."
```

```quiz
id: for-over-chain
question: "Why is `a.iter().chain(b).sum()` vectorized, when a `for` loop over `a.iter().chain(b)` that adds up the items isn't?"
options:
  - text: "`sum` is built on `fold`, and a `Chain`'s `fold` runs through all of `a`, then all of `b`: two plain loops"
    correct: true
  - text: "`sum` is built into the compiler, and always vectorized"
    why: "`sum` is a library method, built on `fold`. `v.iter().step_by(2).sum()` isn't vectorized."
  - text: "A `for` loop is never vectorized"
    why: "`sum_loop`, a `for` loop over a slice, was vectorized just like `sum_iter`."
explain: "A `for` loop calls `next` for each item, and a `Chain`'s `next` checks which of the two it's on, every time."
```

```quiz
id: step-by-on-a-slice
question: "`v.iter().step_by(2).sum()` isn't vectorized in a release build. Which of these, adding the same items, is?"
options:
  - text: "`(0..v.len()).step_by(2).map(|i| v[i]).sum()`"
    correct: true
  - text: "`v.iter().copied().step_by(2).sum()`"
    why: "`copied` doesn't change how `step_by` goes through the slice's iterator: one item at a time."
  - text: "`for x in v.iter().step_by(2) { total += x; }`"
    why: "It's the same `step_by` on the slice's iterator, in a `for` loop: one item at a time too."
explain: "A range of indexes with `step_by` is a counted loop the compiler vectorizes. A `while` loop with `i += 2` is too."
```

```quiz
id: opt-level-z
question: "`[profile.release]` gets `opt-level = \"z\"`. What happens to `sum_loop`'s vectorized loop?"
options:
  - text: "It's gone: `\"z\"` optimizes for size and turns loop vectorization off, so the loop takes one `i32` a pass"
    correct: true
  - text: "Nothing: `opt-level` only changes debug builds"
    why: "`[profile.release]` holds the release build's settings, and `--release` uses them."
  - text: "It gets wider, eight `i32`s an instruction"
    why: "The width comes from the machine's registers, 128 bits on aarch64. \"z\" turns the vector loop off."
explain: "Size and speed pull different ways: a vectorized loop is bigger than a plain one, with its 16-at-a-time, 4-at-a-time and one-at-a-time parts."
```

```quiz
id: debug-build-calls
question: "In a debug build, `sum_loop` calls `next` and `add_assign` for each item. What does that say about loops and iterators?"
options:
  - text: "Nothing about speed: a debug build isn't optimized, so compare them in a release build"
    correct: true
  - text: "That a `for` loop is slow, and `sum` is the one to use"
    why: "`sum_iter` makes calls in a debug build too, and in a release build the two are the same code."
  - text: "That an iterator costs a call per item"
    why: "Only with nothing inlined. In a release build, the calls are inlined away."
explain: "The `dev` profile has `opt-level = 0`, no optimizations: it builds fast, and is easy to step through in a debugger."
```

```command
id: emit-asm-release
question: "Write the assembly of a release build of the package you're in to a file named `out.s`."
accept: [cargo rustc --release -- --emit asm=out.s]
pattern: '^cargo rustc (--release|-r) -- --emit[ =]asm=out\.s$'
placeholder: cargo rustc …
```
## Practice

```task
id: meter-loops-and-chains
title: Four questions, twice
goal: |
  `~/lab/crates/meter` has a meter's readings, and four questions about them, each answered by a loop: `peak_loop`, `weighted_loop`, `sensor_total_loop` and `first_over_loop`. Each loop has a twin whose body is `todo!()`: `peak_chain`, `weighted_chain`, `sensor_total_chain` and `first_over_chain`. Write each twin as an iterator chain, with no `for`, `while` or `loop` in it, so:

  - it returns what its loop returns, for every input, and panics when its loop panics: `weighted_loop` panics when there are fewer weights than readings, so `weighted_chain` has to as well
  - in a release build it's vectorized when its loop is, and not when its loop isn't. The check builds the package with `--release`, writes its assembly, and compares each twin with its loop as it's given here

  Leave `#[inline(never)]` on every function, so each one is in the assembly. To see what the check sees, run `cargo rustc --release -- --emit asm=meter.s` in the package, and read each function as the lesson did. When two functions compile to exactly the same code, the file has it once, under one name, and a line like `_RNv…10peak_chain = _RNv…9peak_loop` gives it the other name too.
hints:
  - "`peak_chain` and `first_over_chain` are a method each: `max` and `position`. `max` returns an `Option`, `None` when there are no readings."
  - "`zip` stops at the shorter of the two, so with too few weights a plain `zip` returns a smaller total instead of panicking. Zip `readings` with `&weights[..readings.len()]`: slicing panics when `weights` is too short, and the slice is as long as `readings`."
  - "`readings.iter().skip(sensor).step_by(3)` gives the right readings, one at a time, where the `while` loop is vectorized. Step through the indexes instead, `(sensor..readings.len()).step_by(3)`, and `map` each index to its reading."
folder: /home/learner/lab/crates/meter
setup: |
  @include shared/loops-vs-iterators.sh
checks:
  - name: meter passes the tests
    run: |
      sy-test /home/learner/lab/crates/meter <<'RS'
      use meter::*;

      fn samples() -> Vec<Vec<u32>> {
          vec![
              vec![],
              vec![7],
              vec![3, 9, 4],
              (0..40).map(|i| i * 7 % 23).collect(),
              (0..101).map(|i| (i * 13 + 5) % 50).collect(),
          ]
      }

      #[test]
      fn the_highest_reading() {
          assert_eq!(peak_chain(&[]), 0);
          assert_eq!(peak_chain(&[3, 9, 4]), 9);
          for s in samples() {
              assert_eq!(peak_chain(&s), peak_loop(&s), "readings {s:?}");
          }
      }

      #[test]
      fn readings_times_their_weights() {
          assert_eq!(weighted_chain(&[1, 2, 3], &[4, 5, 6]), 32);
          assert_eq!(weighted_chain(&[1, 2, 3], &[4, 5, 6, 7]), 32);
          assert_eq!(weighted_chain(&[], &[]), 0);
          for s in samples() {
              let w: Vec<u32> = (1..=s.len() as u32 + 2).collect();
              assert_eq!(weighted_chain(&s, &w), weighted_loop(&s, &w), "readings {s:?}");
          }
      }

      #[test]
      #[should_panic]
      fn too_few_weights_panics() {
          weighted_chain(&[1, 2, 3], &[4, 5]);
      }

      #[test]
      fn one_sensors_readings() {
          let r = [1, 10, 100, 2, 20, 200, 3];
          assert_eq!(sensor_total_chain(&r, 0), 6);
          assert_eq!(sensor_total_chain(&r, 1), 30);
          assert_eq!(sensor_total_chain(&r, 2), 300);
          assert_eq!(sensor_total_chain(&[5], 2), 0);
          for s in samples() {
              for sensor in 0..3 {
                  let (chain, lp) = (sensor_total_chain(&s, sensor), sensor_total_loop(&s, sensor));
                  assert_eq!(chain, lp, "readings {s:?}, sensor {sensor}");
              }
          }
      }

      #[test]
      fn the_first_reading_over_the_limit() {
          assert_eq!(first_over_chain(&[3, 9, 4, 12], 8), Some(1));
          assert_eq!(first_over_chain(&[3, 9], 9), None);
          assert_eq!(first_over_chain(&[], 0), None);
          for s in samples() {
              assert_eq!(first_over_chain(&s, 20), first_over_loop(&s, 20), "readings {s:?}");
          }
      }
      RS
    expect: ok
  - name: Each chain is vectorized when its loop is, and only then
    run: |
      cd /home/learner/lab/crates/meter || exit
      t=$(mktemp -d)
      mkdir "$t/meter" && cp -r src "$t/meter/"
      printf '[package]\nname = "meter"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > "$t/meter/Cargo.toml"
      cat >> "$t/meter/src/lib.rs" <<'RS'

      #[inline(never)]
      pub fn given_peak(readings: &[u32]) -> u32 {
          let mut peak = 0;
          for &r in readings {
              if r > peak {
                  peak = r;
              }
          }
          peak
      }

      #[inline(never)]
      #[allow(clippy::needless_range_loop)]
      pub fn given_weighted(readings: &[u32], weights: &[u32]) -> u32 {
          let mut total = 0;
          for i in 0..readings.len() {
              total += readings[i] * weights[i];
          }
          total
      }

      #[inline(never)]
      pub fn given_sensor_total(readings: &[u32], sensor: usize) -> u32 {
          let mut total = 0;
          let mut i = sensor;
          while i < readings.len() {
              total += readings[i];
              i += 3;
          }
          total
      }

      #[inline(never)]
      pub fn given_first_over(readings: &[u32], limit: u32) -> Option<usize> {
          let mut i = 0;
          while i < readings.len() {
              if readings[i] > limit {
                  return Some(i);
              }
              i += 1;
          }
          None
      }
      RS
      if ! (cd "$t/meter" && CARGO_TARGET_DIR="$t/target" cargo rustc -q --offline --release --lib -- --emit asm="$t/meter.s") >/dev/null 2>&1; then
        echo "meter doesn't build: $(sy-build .)"; rm -rf "$t"; exit
      fi
      vec() {
        a=$(awk -v n="[0-9]$1" '($1 ~ n "$" && $2 == "=") || ($1 == ".set" && $2 ~ n ",$") { print $3; exit }' "$t/meter.s")
        awk -v n="${a:-[0-9]$1}:\$" '
          $0 ~ n { found = 1; on = 1; next }
          on && /^\.Lfunc_end/ { exit }
          on && $1 !~ /^(v?mov[a-z]*|dup|ldr|str|ldp|stp|ldur|stur)$/ && (/\.(16b|8b|8h|4h|4s|2s|2d)([^0-9a-z]|$)/ || /%[xy]mm[0-9]/) { v++ }
          END { print found ? (v ? "yes" : "no") : "missing" }' "$t/meter.s"
      }
      rustfmt --edition 2024 "$t/meter/src/lib.rs" 2>/dev/null
      out=
      for f in peak weighted sensor_total first_over; do
        body=$(awk -v n="fn ${f}_chain(" 'index($0, n) { on = 1 } on { print } on && /^}/ { exit }' "$t/meter/src/lib.rs")
        c=$(vec "${f}_chain"); g=$(vec "given_$f")
        if [ "$c" = missing ]; then out="$out ${f}_chain isn't in the assembly: keep #[inline(never)] on it."
        elif printf '%s\n' "$body" | grep -q -E '\b(for|while|loop)\b|_loop\('; then out="$out ${f}_chain has a for, while or loop in it, or calls ${f}_loop: write it as an iterator chain."
        elif [ "$c" = no ] && [ "$g" = yes ]; then out="$out ${f}_loop is vectorized and ${f}_chain isn't."
        elif [ "$c" = yes ] && [ "$g" = no ]; then out="$out ${f}_chain is vectorized and ${f}_loop isn't."
        fi
      done
      rm -rf "$t"
      if [ -n "$out" ]; then echo "${out# }"; else echo ok; fi
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/meter
    expect: ok
solution: |
  cd /home/learner/lab/crates/meter
  cat > src/lib.rs <<'RS'
  //! A meter's readings, and four questions about them, each answered twice: by a loop, and by an
  //! iterator chain that returns the same. `#[inline(never)]` keeps every function in the
  //! assembly, so the two can be compared.

  /// The highest reading, or 0 if there are none.
  #[inline(never)]
  pub fn peak_loop(readings: &[u32]) -> u32 {
      let mut peak = 0;
      for &r in readings {
          if r > peak {
              peak = r;
          }
      }
      peak
  }

  #[inline(never)]
  pub fn peak_chain(readings: &[u32]) -> u32 {
      readings.iter().copied().max().unwrap_or(0)
  }

  /// Each reading times its weight, `weights[i]` for `readings[i]`, added up. Weights past the
  /// last reading are ignored. Panics if there are fewer weights than readings.
  #[inline(never)]
  #[allow(clippy::needless_range_loop)]
  pub fn weighted_loop(readings: &[u32], weights: &[u32]) -> u32 {
      let mut total = 0;
      for i in 0..readings.len() {
          total += readings[i] * weights[i];
      }
      total
  }

  #[inline(never)]
  pub fn weighted_chain(readings: &[u32], weights: &[u32]) -> u32 {
      readings
          .iter()
          .zip(&weights[..readings.len()])
          .map(|(r, w)| r * w)
          .sum()
  }

  /// The readings of one sensor, added up. The meter's three sensors take turns, so sensor 0's
  /// readings are at indexes 0, 3, 6 and on, sensor 1's at 1, 4, 7, and sensor 2's at 2, 5, 8.
  #[inline(never)]
  pub fn sensor_total_loop(readings: &[u32], sensor: usize) -> u32 {
      let mut total = 0;
      let mut i = sensor;
      while i < readings.len() {
          total += readings[i];
          i += 3;
      }
      total
  }

  #[inline(never)]
  pub fn sensor_total_chain(readings: &[u32], sensor: usize) -> u32 {
      (sensor..readings.len())
          .step_by(3)
          .map(|i| readings[i])
          .sum()
  }

  /// The index of the first reading over `limit`, or `None` if there is none.
  #[inline(never)]
  pub fn first_over_loop(readings: &[u32], limit: u32) -> Option<usize> {
      let mut i = 0;
      while i < readings.len() {
          if readings[i] > limit {
              return Some(i);
          }
          i += 1;
      }
      None
  }

  #[inline(never)]
  pub fn first_over_chain(readings: &[u32], limit: u32) -> Option<usize> {
      readings.iter().position(|&r| r > limit)
  }
  RS
  cargo build
```

```task
id: shifts-one-chain
title: Two shifts, one chain
goal: |
  `~/lab/crates/shifts` keeps the minutes worked in a day of two shifts, as two slices of entries, `morning` and `evening`. Each of its three functions goes through both with a `for` loop over `morning.iter().chain(evening)`, and returns the right answer: `day_total` adds the minutes up, `day_longest` finds the longest entry, 0 if there are none, and `day_over` counts the entries longer than `limit`.

  In a release build none of the three is vectorized, and the same work done with two `for` loops, one for each slice, is. Keep the `chain`, and change how each function uses it, so:

  - each returns what it returns now
  - each has `chain` in it, and no `for`, `while` or `loop`
  - each is vectorized in a release build. The check builds the package with `--release` and compares each function with the same work done in two plain loops

  Leave `#[inline(never)]` on the three, so each one is in the assembly.
hints:
  - "A `for` loop calls the `Chain`'s `next` for each item, and `next` checks which slice it's on, every time. A consumer like `sum`, `max` or `fold` runs through all of `morning`, then all of `evening`: two loops."
  - "`day_total` is `sum`, and `day_longest` is `copied().max()`, with `unwrap_or(0)` for a day with no entries."
  - "`for_each` runs the chain as two loops too, but with an `if` in its closure the compiler doesn't vectorize it here. `filter`, then `count`, does the same job, and is vectorized."
folder: /home/learner/lab/crates/shifts
setup: |
  @include shared/loops-vs-iterators.sh
checks:
  - name: shifts passes the tests
    run: |
      sy-test /home/learner/lab/crates/shifts <<'RS'
      use shifts::*;

      fn long_day() -> (Vec<u32>, Vec<u32>) {
          let morning = (0..37).map(|i| i * 7 % 50 + 5).collect();
          let evening = (0..23).map(|i| i * 3 % 40).collect();
          (morning, evening)
      }

      #[test]
      fn all_the_minutes() {
          assert_eq!(day_total(&[30, 45], &[60]), 135);
          assert_eq!(day_total(&[], &[20]), 20);
          assert_eq!(day_total(&[], &[]), 0);
          let (m, e) = long_day();
          assert_eq!(day_total(&m, &e), m.iter().sum::<u32>() + e.iter().sum::<u32>());
      }

      #[test]
      fn the_longest_entry() {
          assert_eq!(day_longest(&[30, 45], &[60, 10]), 60);
          assert_eq!(day_longest(&[90], &[]), 90);
          assert_eq!(day_longest(&[], &[]), 0);
          let (m, e) = long_day();
          assert_eq!(day_longest(&m, &e), 54);
      }

      #[test]
      fn entries_over_the_limit() {
          assert_eq!(day_over(&[30, 45, 90], &[60, 10], 40), 3);
          assert_eq!(day_over(&[30], &[30], 30), 0);
          assert_eq!(day_over(&[], &[], 0), 0);
          let (m, e) = long_day();
          let over = m.iter().filter(|&&x| x > 25).count() + e.iter().filter(|&&x| x > 25).count();
          assert_eq!(day_over(&m, &e, 25), over);
      }
      RS
    expect: ok
  - name: Each function is vectorized, as two plain loops are
    run: |
      cd /home/learner/lab/crates/shifts || exit
      t=$(mktemp -d)
      mkdir "$t/shifts" && cp -r src "$t/shifts/"
      printf '[package]\nname = "shifts"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > "$t/shifts/Cargo.toml"
      cat >> "$t/shifts/src/lib.rs" <<'RS'

      #[inline(never)]
      pub fn given_total(morning: &[u32], evening: &[u32]) -> u32 {
          let mut total = 0;
          for m in morning {
              total += m;
          }
          for m in evening {
              total += m;
          }
          total
      }

      #[inline(never)]
      pub fn given_longest(morning: &[u32], evening: &[u32]) -> u32 {
          let mut longest = 0;
          for &m in morning {
              longest = longest.max(m);
          }
          for &m in evening {
              longest = longest.max(m);
          }
          longest
      }

      #[inline(never)]
      pub fn given_over(morning: &[u32], evening: &[u32], limit: u32) -> usize {
          let mut n = 0;
          for &m in morning {
              if m > limit {
                  n += 1;
              }
          }
          for &m in evening {
              if m > limit {
                  n += 1;
              }
          }
          n
      }
      RS
      if ! (cd "$t/shifts" && CARGO_TARGET_DIR="$t/target" cargo rustc -q --offline --release --lib -- --emit asm="$t/shifts.s") >/dev/null 2>&1; then
        echo "shifts doesn't build: $(sy-build .)"; rm -rf "$t"; exit
      fi
      vec() {
        a=$(awk -v n="[0-9]$1" '($1 ~ n "$" && $2 == "=") || ($1 == ".set" && $2 ~ n ",$") { print $3; exit }' "$t/shifts.s")
        awk -v n="${a:-[0-9]$1}:\$" '
          $0 ~ n { found = 1; on = 1; next }
          on && /^\.Lfunc_end/ { exit }
          on && $1 !~ /^(v?mov[a-z]*|dup|ldr|str|ldp|stp|ldur|stur)$/ && (/\.(16b|8b|8h|4h|4s|2s|2d)([^0-9a-z]|$)/ || /%[xy]mm[0-9]/) { v++ }
          END { print found ? (v ? "yes" : "no") : "missing" }' "$t/shifts.s"
      }
      rustfmt --edition 2024 "$t/shifts/src/lib.rs" 2>/dev/null
      out=
      for f in total longest over; do
        body=$(awk -v n="fn day_$f(" 'index($0, n) { on = 1 } on { print } on && /^}/ { exit }' "$t/shifts/src/lib.rs")
        c=$(vec "day_$f"); g=$(vec "given_$f")
        if [ "$c" = missing ]; then out="$out day_$f isn't in the assembly: keep #[inline(never)] on it."
        elif printf '%s\n' "$body" | grep -q -E '\b(for|while|loop)\b'; then out="$out day_$f has a for, while or loop in it: keep the chain, and give it to a consumer instead."
        elif ! printf '%s\n' "$body" | grep -q -F '.chain('; then out="$out day_$f has no chain in it: keep morning.iter().chain(evening)."
        elif [ "$c" = no ] && [ "$g" = yes ]; then out="$out day_$f isn't vectorized, and two plain loops doing the same work are."
        fi
      done
      rm -rf "$t"
      if [ -n "$out" ]; then echo "${out# }"; else echo ok; fi
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shifts
    expect: ok
solution: |
  cd /home/learner/lab/crates/shifts
  cat > src/lib.rs <<'RS'
  //! Minutes worked in a day of two shifts, as the entries of each: `morning` and `evening`.

  /// All the minutes of the day, added up.
  #[inline(never)]
  pub fn day_total(morning: &[u32], evening: &[u32]) -> u32 {
      morning.iter().chain(evening).sum()
  }

  /// The longest entry of the day, or 0 if there are none.
  #[inline(never)]
  pub fn day_longest(morning: &[u32], evening: &[u32]) -> u32 {
      morning.iter().chain(evening).copied().max().unwrap_or(0)
  }

  /// The number of entries of the day longer than `limit` minutes.
  #[inline(never)]
  pub fn day_over(morning: &[u32], evening: &[u32], limit: u32) -> usize {
      morning
          .iter()
          .chain(evening)
          .filter(|&&m| m > limit)
          .count()
  }
  RS
  cargo build
```
