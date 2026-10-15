---
id: inlining-bounds-and-machine-code
title: "Inlining, bounds checks and machine code"
summary: "The machine code is where a hot loop's real cost shows. This lesson reads small Rust functions in it with `objdump` and `--emit asm`, finds the bounds checks that indexing left in, removes them with iterators, a sliced or fixed-size array and an assertion, and measures each with cachegrind. Then it follows inlining: how it moves a function's cost into its caller, why a function from another crate isn't inlined, and how `#[inline]` and LTO change that."
minutes: 45
objectives:
  - "Disassemble one function of a release build with `objdump --disassemble`, and get the compiler's assembly with `cargo rustc -- --emit asm`"
  - "Find a function's bounds checks in its machine code by their calls to `panic_bounds_check`"
  - "Remove bounds checks from a loop with iterators, a slice cut before the loop, a fixed-size array or an assertion, and measure what each saves"
  - "Keep a function out of line with `#[inline(never)]` and `#[unsafe(no_mangle)]`, to read and measure it on its own"
  - "Tell from cachegrind's annotated source whether a function was inlined"
  - "Get a function from another crate inlined, with `#[inline]` on it or with LTO"
sources:
  - title: "The Rust Performance Book: Inlining"
    url: https://nnethercote.github.io/perf-book/inlining.html
  - title: "The Rust Performance Book: Bounds Checks"
    url: https://nnethercote.github.io/perf-book/bounds-checks.html
  - title: "The Rust Performance Book: Machine Code"
    url: https://nnethercote.github.io/perf-book/machine-code.html
  - title: "The Rust Reference: Code generation attributes"
    url: https://doc.rust-lang.org/reference/attributes/codegen.html
  - title: "The rustc book: Command-line arguments, --emit"
    url: https://doc.rust-lang.org/rustc/command-line-arguments.html#--emit-specifies-the-types-of-output-files-to-generate
  - title: "Rust release notes: 1.75.0"
    url: https://github.com/rust-lang/rust/blob/master/RELEASES.md#version-1750-2023-12-28
resources:
  - title: "Compiler Explorer"
    url: https://godbolt.org/
    kind: tool
    note: "Paste a function, pick `rustc` and `-C opt-level=3`, and see its assembly line by line, coloured to match the source. The quickest way to try a variant of a small loop."
  - title: "cargo-show-asm"
    url: https://github.com/pacak/cargo-show-asm
    kind: tool
    note: "A Cargo subcommand that prints the assembly, LLVM IR or MIR of one function in a whole project, by its Rust name."
  - title: "The Bounds Check Cookbook"
    url: https://github.com/Shnatsel/bounds-check-cookbook/
    kind: guide
    note: "The Performance Book's pointer for the hard cases: the loops where the simple fixes don't work, with the machine code for each attempt."
  - title: "core::arch module documentation"
    url: https://doc.rust-lang.org/core/arch/index.html
    kind: reference
    note: "The CPU's own SIMD instructions as Rust functions, for when the compiler doesn't vectorize a loop by itself."
---
## Below the source

A profiler says which function is hot. To learn why, you sometimes have to read the instructions the compiler made of it. The Rust Performance Book's Machine Code chapter: "When you have a small piece of very hot code it may be worth inspecting the generated machine code to see if it has any inefficiencies, such as removable bounds checks."

Two things show up there that the source doesn't show:

- **Bounds checks.** `v[i]` on a slice or a `Vec` checks that `i` is below the length, and panics if it isn't. The Performance Book: "These can affect performance, e.g. within hot loops, though less often than you might expect." The compiler removes the checks it can prove are never needed, and the machine code says which ones it couldn't.
- **Inlining.** The compiler can copy a function's body into its caller instead of calling it. The book: "Entry to and exit from hot, uninlined functions often accounts for a non-trivial fraction of execution time. Inlining these functions removes these entries and exits and can enable additional low-level optimizations by the compiler." Inlined code has no function of its own any more, in the machine code or in a profile.

This lesson reads both in small functions, each with a measurement from cachegrind, the instruction counter from the profiling lesson.

The listings are from the sandbox, an `aarch64` (64-bit ARM) machine. On an `x86_64` machine the instructions and their counts are different, but the function names, the calls and the commands are the same, and so is the story they tell.

## Kernels, kept apart

`~/lab/kernels` holds a few small functions that each do one loop, and `~/lab/scoring` is a library crate it uses:

```console runnable
$ cargo new -q --lib scoring && cargo new -q kernels
$ cat ../scoring/src/lib.rs
//! Scores for a quiz: raw points brought into the range a report shows.

/// A raw score clamped to 0..=100.
pub fn clamp_score(x: i32) -> i32 {
    x.clamp(0, 100)
}

/// A score with the 5-point curve every student gets.
pub fn curve(x: i32) -> i32 {
    x + 5
}
$ cat src/hist.rs
//! Byte histograms: how many times each byte value occurs.

/// Counts into a slice, which needs at least 256 entries.
#[unsafe(no_mangle)]
#[inline(never)]
pub fn hist_slice(bytes: &[u8], counts: &mut [u32]) {
    for &b in bytes {
        counts[b as usize] += 1;
    }
}

/// Counts into an array of exactly 256 entries.
#[unsafe(no_mangle)]
#[inline(never)]
pub fn hist_array(bytes: &[u8], counts: &mut [u32; 256]) {
    for &b in bytes {
        counts[b as usize] += 1;
    }
}

/// Counts into a slice, cut to its first 256 entries before the loop.
#[unsafe(no_mangle)]
#[inline(never)]
pub fn hist_resliced(bytes: &[u8], counts: &mut [u32]) {
    let counts = &mut counts[..256];
    for &b in bytes {
        counts[b as usize] += 1;
    }
}
$ cat src/mul.rs
//! Element-wise products: `out[i] = a[i] * b[i]`, written four ways.

/// Indexes all three slices in the loop.
#[unsafe(no_mangle)]
#[inline(never)]
pub fn mul_index(out: &mut [u32], a: &[u32], b: &[u32]) {
    for i in 0..out.len() {
        out[i] = a[i].wrapping_mul(b[i]);
    }
}

/// Cuts `a` and `b` to the length of `out` before the loop.
#[unsafe(no_mangle)]
#[inline(never)]
pub fn mul_slice(out: &mut [u32], a: &[u32], b: &[u32]) {
    let n = out.len();
    let (a, b) = (&a[..n], &b[..n]);
    for i in 0..n {
        out[i] = a[i].wrapping_mul(b[i]);
    }
}

/// Walks the three slices together with iterators.
#[unsafe(no_mangle)]
#[inline(never)]
pub fn mul_zip(out: &mut [u32], a: &[u32], b: &[u32]) {
    for ((o, x), y) in out.iter_mut().zip(a).zip(b) {
        *o = x.wrapping_mul(*y);
    }
}

/// Asserts the lengths before the loop.
#[unsafe(no_mangle)]
#[inline(never)]
pub fn mul_assert(out: &mut [u32], a: &[u32], b: &[u32]) {
    assert!(a.len() >= out.len() && b.len() >= out.len());
    for i in 0..out.len() {
        out[i] = a[i].wrapping_mul(b[i]);
    }
}
$ cat src/scores.rs
//! Totals of quiz scores, with the scoring rules from the `scoring` crate.

/// The total of the raw scores, each clamped to 0..=100 and curved.
#[unsafe(no_mangle)]
#[inline(never)]
pub fn total_scores(raw: &[i32]) -> i32 {
    raw.iter()
        .map(|&x| scoring::curve(scoring::clamp_score(x)))
        .sum()
}
```

- `cargo new -q --lib scoring` makes a library package, and `cargo new -q kernels` a binary one, side by side in `~/lab`.
- `scoring` has two one-line functions. `clamp_score(x)` returns `x.clamp(0, 100)`: `x`, but no less than 0 and no more than 100. `curve(x)` adds 5.
- `src/hist.rs` counts how many times each byte value occurs in `bytes`, three ways:
  - `hist_slice` counts into a `&mut [u32]` slice, whose length is only known at run time.
  - `hist_array` counts into a `&mut [u32; 256]`, a reference to an array whose length, 256, is part of its type.
  - `hist_resliced` takes a slice too, but first replaces it with `&mut counts[..256]`, its first 256 entries.
- `src/mul.rs` multiplies two slices element by element into a third, four ways. `wrapping_mul` multiplies without the overflow check that `*` does in debug builds, so all four do exactly the same arithmetic in every build.
  - `mul_index` indexes all three slices with `i`, which runs up to `out.len()`.
  - `mul_slice` first cuts `a` and `b` to `n`, the length of `out`.
  - `mul_zip` walks the three slices together with `iter_mut()` and `zip`, and has no index at all. `zip` stops at the end of the shorter side. [[closures-and-iterators]] covered `zip`.
  - `mul_assert` asserts that `a` and `b` are at least as long as `out`, then indexes like `mul_index`.
- `src/scores.rs` has `total_scores`, which sums the scores after `scoring::clamp_score` and `scoring::curve`. `rustfmt` split the chain over three lines.
- Every one of these functions has two attributes, so it can be read and measured on its own:
  - `#[inline(never)]`. The Performance Book: "This strongly suggests that the function should not be inlined." Each call stays a call, so the function keeps its own machine code, and cachegrind reports its instructions under its own name.
  - `#[unsafe(no_mangle)]`. The compiler normally gives each function a mangled symbol name, which encodes the crate and module path, so that two functions called `hist_slice` in different modules can't clash. `no_mangle` keeps the name as written, so `objdump` finds the function as `hist_slice`. It's `unsafe` because then nothing stops a clash. [[ffi]] used `no_mangle` for functions that C calls, and [[editions-and-stability]] covered why edition 2024 wraps it in `unsafe(...)`.

## The driver

`main` runs each function on fixed data, and prints a value from each result, so the compiler can't drop any of the work as unused:

```console runnable
$ cat src/main.rs
//! Runs each kernel on fixed data and prints a result from each, so none of the work can be
//! skipped. `black_box` hides the inputs from the optimizer.

mod hist;
mod mul;
mod scores;

use std::hint::black_box;

fn main() {
    let bytes: Vec<u8> = (0..100_000u32).map(|i| (i * 7 % 251) as u8).collect();
    let mut by_slice = vec![0u32; 256];
    let mut by_array = [0u32; 256];
    let mut by_resliced = vec![0u32; 256];
    hist::hist_slice(black_box(&bytes), &mut by_slice);
    hist::hist_array(black_box(&bytes), &mut by_array);
    hist::hist_resliced(black_box(&bytes), &mut by_resliced);

    let a: Vec<u32> = (0..1000).collect();
    let b: Vec<u32> = (0..1000).map(|x| x * 3).collect();
    let mut out = vec![0u32; 1000];
    for _ in 0..1000 {
        mul::mul_index(black_box(&mut out), black_box(&a), black_box(&b));
        mul::mul_slice(black_box(&mut out), black_box(&a), black_box(&b));
        mul::mul_zip(black_box(&mut out), black_box(&a), black_box(&b));
        mul::mul_assert(black_box(&mut out), black_box(&a), black_box(&b));
    }

    let raw: Vec<i32> = (0..100_000).map(|i| i % 150 - 20).collect();
    let total = scores::total_scores(black_box(&raw));

    println!("byte 7: {} {} {}", by_slice[7], by_array[7], by_resliced[7]);
    println!("out[999]: {}", out[999]);
    println!("total score: {total}");
}
$ printf 'scoring = { path = "../scoring" }\n\n[profile.profiling]\ninherits = "release"\ndebug = "line-tables-only"\n' >> Cargo.toml && cat Cargo.toml
[package]
name = "kernels"
version = "0.1.0"
edition = "2024"

[dependencies]
scoring = { path = "../scoring" }

[profile.profiling]
inherits = "release"
debug = "line-tables-only"
$ cargo build -q --profile profiling && target/profiling/kernels
byte 7: 399 399 399
out[999]: 2994003
total score: 5797860
```

- `bytes` holds 100,000 bytes. `i * 7 % 251` spreads them over the values 0 to 250.
- `by_slice` and `by_resliced` are `Vec`s of 256 zeros, and `by_array` is an array of 256 zeros. Each histogram function fills its own.
- `a` holds 0 to 999, and `b` three times as much. Each of the four `mul` functions runs 1,000 times over the 1,000 elements, into `out`.
- `raw` holds 100,000 scores from -20 to 129, so `clamp_score` has work to do at both ends.
- `black_box`, from `std::hint`, returns its argument unchanged, but the compiler has to assume it could have done anything with it. The Benchmarking lesson used it for the same reason: without it, the compiler could work the results out while compiling, with no loop left to look at.
- The `printf` adds `scoring` as a path dependency, and the `profiling` profile from the earlier lessons: release optimizations, plus line tables so tools can name source lines.
- The three histograms agree that byte value 7 occurs 399 times. `out[999]` is 999 × 2,997 = 2,994,003, and the total score is 5,797,860.

## Reading one function

`objdump -d` disassembles a binary: it turns the machine code back into instructions you can read. `--disassemble=NAME` limits it to one symbol, and `--no-show-raw-insn` leaves out each instruction's bytes:

```console runnable
$ objdump -d --no-show-raw-insn --disassemble=hist_slice target/profiling/kernels

target/profiling/kernels:     file format elf64-littleaarch64


Disassembly of section .init:

Disassembly of section .plt:

Disassembly of section .text:

0000000000008f14 <hist_slice>:
    8f14:	stp	x29, x30, [sp, #-16]!
    8f18:	mov	x29, sp
    8f1c:	cbz	x1, 8f40 <hist_slice+0x2c>
    8f20:	ldrb	w8, [x0], #1
    8f24:	cmp	x3, x8
    8f28:	b.ls	8f48 <hist_slice+0x34>  // b.plast
    8f2c:	ldr	w9, [x2, x8, lsl #2]
    8f30:	subs	x1, x1, #0x1
    8f34:	add	w9, w9, #0x1
    8f38:	str	w9, [x2, x8, lsl #2]
    8f3c:	b.ne	8f20 <hist_slice+0xc>  // b.any
    8f40:	ldp	x29, x30, [sp], #16
    8f44:	ret
    8f48:	adrp	x2, 5d000 <__abi_tag+0x12e94>
    8f4c:	add	x2, x2, #0xfd8
    8f50:	mov	x0, x8
    8f54:	mov	x1, x3
    8f58:	bl	8474 <_RNvNtCslpfLnFkgLmC_4core9panicking18panic_bounds_check>

Disassembly of section .fini:
$ objdump -d -C --no-show-raw-insn --disassemble=hist_slice target/profiling/kernels | grep panic
    8f58:	bl	8474 <core::panicking::panic_bounds_check>
$ grep -n -B 4 'fn panic_bounds_check' $(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/panicking.rs
262-#[cfg_attr(not(panic = "immediate-abort"), inline(never), cold, optimize(size))]
263-#[cfg_attr(panic = "immediate-abort", inline)]
264-#[track_caller]
265-#[lang = "panic_bounds_check"] // needed by codegen for panic on OOB array/slice access
266:fn panic_bounds_check(index: usize, len: usize) -> ! {
```

- The header lines name the file's format, `elf64-littleaarch64`, and each section objdump looked through: `.init`, `.plt`, `.text`, where the program's code is, and `.fini`. Only `.text` holds `hist_slice`.
- `0000000000008f14 <hist_slice>:` is the function's address and name. Each line after it is one instruction: its address, its name, and its operands.
- Registers on `aarch64` are `x0` to `x30`, 64 bits each, and `w0` to `w30` name their lower 32 bits. The first arguments arrive in `x0`, `x1`, `x2` and so on, and a slice takes two: its address and its length. So `bytes` is `x0` (address) and `x1` (length), and `counts` is `x2` and `x3`.
- `stp x29, x30, [sp, #-16]!` and `mov x29, sp` set up a stack frame, and `ldp ... ret` at the end undoes it and returns.
- `cbz x1, 8f40` jumps to the return if `x1`, the number of bytes, is zero.
- The loop runs from `8f20` to `8f3c`, once per byte:
  - `ldrb w8, [x0], #1` loads a byte into `w8`, and moves `x0` on to the next one.
  - `cmp x3, x8` and `b.ls 8f48` are the bounds check: compare the length of `counts` with the byte, and if the length is lower or the same, jump to `8f48`.
  - `ldr w9, [x2, x8, lsl #2]` loads `counts[b]`: `lsl #2` multiplies the index by 4, the size of a `u32`. `add` adds 1, and `str` stores it back.
  - `subs x1, x1, #0x1` counts down the bytes left, and `b.ne 8f20` jumps back to the top until that reaches zero.
- After the `ret`, at `8f48`, comes the code that only runs when the check fails: it loads the arguments, the index and the length, and calls `panic_bounds_check`, which never returns.
- That name, `_RNvNtCslpfLnFkgLmC_4core9panicking18panic_bounds_check`, is a mangled one. `-C` demangles: it prints `core::panicking::panic_bounds_check`.
- The function that's called is in `core`, and its attributes, in the source the toolchain ships:
  - `inline(never)`, `cold` and `optimize(size)`, unless the program is built with `panic = "immediate-abort"`, in which case it's `inline`.
  - `#[track_caller]`, so the panic message names the line of your code that indexed, not a line in `core`.
  - `#[lang = "panic_bounds_check"]`: the compiler calls this function itself, for every out-of-range index.
- The Reference: "The cold attribute suggests that the attributed function is unlikely to be called which may help the compiler produce better code." Here, that code is the layout: the call is out of the loop and after the `ret`, so the loop never jumps over it, and every check costs two instructions: a compare, and a branch that isn't taken.

## Three histograms

`hist_array` has a length the compiler knows:

```console runnable
$ objdump -d --no-show-raw-insn --disassemble=hist_array target/profiling/kernels | sed -n '/<hist_array>:/,$p'
0000000000008ea4 <hist_array>:
    8ea4:	cbz	x1, 8ec0 <hist_array+0x1c>
    8ea8:	ldrb	w8, [x0], #1
    8eac:	subs	x1, x1, #0x1
    8eb0:	ldr	w9, [x2, x8, lsl #2]
    8eb4:	add	w9, w9, #0x1
    8eb8:	str	w9, [x2, x8, lsl #2]
    8ebc:	b.ne	8ea8 <hist_array+0x4>  // b.any
    8ec0:	ret

Disassembly of section .fini:
```

- `sed -n '/<hist_array>:/,$p'` prints from the function's name to the end, which skips objdump's header lines. The last line, `Disassembly of section .fini:`, is the header of the section after `.text`.
- The loop has no `cmp` and no `b.ls`, and nothing after the `ret`: `b as usize` comes from a `u8`, so it's at most 255, and the array always has 256 entries. The compiler proved the check is never needed, and left it out.
- It has no stack frame either: the function calls nothing, so it has nothing to save.

To compare functions without reading every line, `asm.sh` sums one up:

```console runnable
$ cat asm.sh
# asm.sh FUNCTION...: a summary of each function's machine code in the profiling build: its
# instructions, its calls to panic_bounds_check, its instructions on vector registers (v and q on
# aarch64, xmm and ymm on x86_64) and the functions it calls
for f in "$@"; do
  objdump -d -C --no-show-raw-insn --disassemble="$f" target/profiling/kernels | sed -n "/<$f>:/,\$p" > "/var/tmp/asm-$f.txt"
  n=$(grep -c '^ ' "/var/tmp/asm-$f.txt")
  checks=$(grep -c 'panic_bounds_check' "/var/tmp/asm-$f.txt")
  vector=$(grep -E -c '[[:space:],{]([vq][0-9]+|[xy]mm[0-9]+)' "/var/tmp/asm-$f.txt")
  calls=$(grep -E '[[:space:]](bl|call)[[:space:]]' "/var/tmp/asm-$f.txt" | sed 's/.*<//; s/>.*//' | sort -u | tr '\n' ' ')
  echo "$f: $n instructions, $checks bounds-check calls, $vector vector instructions; calls: ${calls:-none}"
done
$ sh asm.sh hist_slice hist_array hist_resliced
hist_slice: 18 instructions, 1 bounds-check calls, 0 vector instructions; calls: core::panicking::panic_bounds_check 
hist_array: 8 instructions, 0 bounds-check calls, 0 vector instructions; calls: none
hist_resliced: 20 instructions, 0 bounds-check calls, 0 vector instructions; calls: core::slice::index::slice_index_fail 
$ cat /var/tmp/asm-hist_resliced.txt
0000000000008ec4 <hist_resliced>:
    8ec4:	stp	x29, x30, [sp, #-16]!
    8ec8:	mov	x29, sp
    8ecc:	cmp	x3, #0xff
    8ed0:	b.ls	8ef8 <hist_resliced+0x34>  // b.plast
    8ed4:	cbz	x1, 8ef0 <hist_resliced+0x2c>
    8ed8:	ldrb	w8, [x0], #1
    8edc:	subs	x1, x1, #0x1
    8ee0:	ldr	w9, [x2, x8, lsl #2]
    8ee4:	add	w9, w9, #0x1
    8ee8:	str	w9, [x2, x8, lsl #2]
    8eec:	b.ne	8ed8 <hist_resliced+0x14>  // b.any
    8ef0:	ldp	x29, x30, [sp], #16
    8ef4:	ret
    8ef8:	adrp	x8, 5d000 <__abi_tag+0x12e94>
    8efc:	add	x8, x8, #0xfc0
    8f00:	mov	x0, xzr
    8f04:	mov	w1, #0x100                 	// #256
    8f08:	mov	x2, x3
    8f0c:	mov	x3, x8
    8f10:	bl	8610 <core::slice::index::slice_index_fail>

Disassembly of section .fini:
```

- For each name, `objdump -d -C ... --disassemble=$f` writes the listing to `/var/tmp/asm-$f.txt`, from the function's name on.
- `grep -c '^ '` counts the instruction lines, the only ones that start with a space.
- `grep -c 'panic_bounds_check'` counts the bounds-check calls.
- The vector count is the lines that use a vector register, which hold several numbers at once: `v0` to `v31` and their 128-bit view `q0` to `q31` on `aarch64`, `xmm` and `ymm` on `x86_64`.
- The last `grep -E` finds the call instructions, `bl` on `aarch64` and `call` on `x86_64`. `sed` keeps the name between `<` and `>`, and `sort -u` lists each one once.
- `hist_slice`: 18 instructions with 1 bounds-check call. `hist_array`: 8 instructions with none.
- `hist_resliced`: 20 instructions, no bounds-check call, and a call to `core::slice::index::slice_index_fail`.

`hist_resliced` in full:

- `cmp x3, #0xff` and `b.ls 8ef8` come before the loop: if `counts` has 255 entries or fewer, `&mut counts[..256]` can't be made, and the jump goes to `slice_index_fail`, which panics with the range and the length (`mov w1, #0x100` is the 256).
- From then on, the compiler knows that `counts` has exactly 256 entries, and the loop at `8ed8` to `8eec` is the same 6 instructions as `hist_array`'s. One check per call instead of one per byte, without changing what the function accepts.

## What the checks cost

The machine code shows a check. Cachegrind shows what it costs, per function:

```console runnable
$ valgrind --tool=cachegrind --cachegrind-out-file=cg.out target/profiling/kernels > /dev/null 2>&1 && cg_annotate cg.out > cg.txt && grep '^> ' cg.txt | head -n 9
> 1,357,000 (15.1%, 15.1%)  mul_index:
> 1,268,000 (14.1%, 29.2%)  mul_slice:
> 1,268,000 (14.1%, 43.3%)  mul_assert:
> 1,265,000 (14.1%, 57.4%)  mul_zip:
>   800,005  (8.9%, 66.3%)  hist_slice:
>   600,013  (6.7%, 73.0%)  total_scores:
>   600,007  (6.7%, 79.6%)  hist_resliced:
>   600,002  (6.7%, 86.3%)  hist_array:
>   500,000  (5.6%, 91.9%)  scoring::clamp_score:
```

- `cg_annotate` writes its report to `cg.txt`, and the lines that start with `> ` are its Function:file summary: the instructions run in each function, with the function's share of the program, and the running total.
- `hist_slice` ran 800,005 instructions for 100,000 bytes: the 8 of its loop per byte, and 5 to set up and return. `hist_array` ran 600,002, the 6 of its loop per byte.
- `hist_resliced` ran 600,007: the same loop as `hist_array`, plus the check before it.
- So the bounds check cost a third more instructions in this loop. It's a loop that does almost nothing else, which is when a check matters most.

## Checks the compiler removed itself

The four `mul` functions do the same work:

```console runnable
$ sh asm.sh mul_index mul_slice mul_zip mul_assert
mul_index: 62 instructions, 2 bounds-check calls, 5 vector instructions; calls: core::panicking::panic_bounds_check 
mul_slice: 52 instructions, 0 bounds-check calls, 5 vector instructions; calls: core::slice::index::slice_index_fail 
mul_zip: 38 instructions, 0 bounds-check calls, 5 vector instructions; calls: none
mul_assert: 47 instructions, 0 bounds-check calls, 5 vector instructions; calls: core::panicking::panic 
```

- `mul_index` still has 2 bounds-check calls, and the other three have none.
- `mul_slice` calls `slice_index_fail` instead, from `&a[..n]` and `&b[..n]`. `mul_assert` calls `core::panicking::panic`, from the `assert!`. `mul_zip` calls nothing: `zip` stops at the shortest slice, and has nothing to check.
- All four have 5 vector instructions. They multiply 4 numbers at a time.

`mul_index` in full:

```console runnable
$ sed -n '/<mul_index>:/,$p' /var/tmp/asm-mul_index.txt
0000000000009018 <mul_index>:
    9018:	stp	x29, x30, [sp, #-16]!
    901c:	mov	x29, sp
    9020:	cbz	x1, 90e0 <mul_index+0xc8>
    9024:	cmp	x5, x3
    9028:	sub	x8, x1, #0x1
    902c:	csel	x9, x5, x3, cc	// cc = lo, ul, last
    9030:	cmp	x9, x8
    9034:	csel	x8, x9, x8, cc	// cc = lo, ul, last
    9038:	cmp	x8, #0x7
    903c:	b.hi	9048 <mul_index+0x30>  // b.pmore
    9040:	mov	x8, xzr
    9044:	b	9094 <mul_index+0x7c>
    9048:	add	x8, x8, #0x1
    904c:	mov	w10, #0x8                   	// #8
    9050:	add	x11, x2, #0x10
    9054:	ands	x9, x8, #0x7
    9058:	csel	x9, x10, x9, eq	// eq = none
    905c:	add	x10, x4, #0x10
    9060:	sub	x8, x8, x9
    9064:	add	x9, x0, #0x10
    9068:	mov	x12, x8
    906c:	ldp	q0, q3, [x10, #-16]
    9070:	subs	x12, x12, #0x8
    9074:	ldp	q1, q2, [x11, #-16]
    9078:	add	x10, x10, #0x20
    907c:	add	x11, x11, #0x20
    9080:	mul	v0.4s, v0.4s, v1.4s
    9084:	mul	v1.4s, v3.4s, v2.4s
    9088:	stp	q0, q1, [x9, #-16]
    908c:	add	x9, x9, #0x20
    9090:	b.ne	906c <mul_index+0x54>  // b.any
    9094:	lsl	x12, x8, #2
    9098:	mov	x9, xzr
    909c:	sub	x13, x5, x8
    90a0:	sub	x14, x3, x8
    90a4:	sub	x8, x1, x8
    90a8:	add	x10, x2, x12
    90ac:	add	x11, x4, x12
    90b0:	add	x12, x0, x12
    90b4:	cmp	x14, x9
    90b8:	b.eq	90e8 <mul_index+0xd0>  // b.none
    90bc:	cmp	x13, x9
    90c0:	b.eq	90fc <mul_index+0xe4>  // b.none
    90c4:	ldr	w15, [x10, x9, lsl #2]
    90c8:	ldr	w16, [x11, x9, lsl #2]
    90cc:	mul	w15, w16, w15
    90d0:	str	w15, [x12, x9, lsl #2]
    90d4:	add	x9, x9, #0x1
    90d8:	cmp	x8, x9
    90dc:	b.ne	90b4 <mul_index+0x9c>  // b.any
    90e0:	ldp	x29, x30, [sp], #16
    90e4:	ret
    90e8:	adrp	x2, 5e000 <__do_global_dtors_aux_fini_array_entry+0x78>
    90ec:	add	x2, x2, #0x8
    90f0:	mov	x0, x3
    90f4:	mov	x1, x3
    90f8:	bl	8474 <core::panicking::panic_bounds_check>
    90fc:	adrp	x2, 5e000 <__do_global_dtors_aux_fini_array_entry+0x78>
    9100:	add	x2, x2, #0x20
    9104:	mov	x0, x5
    9108:	mov	x1, x5
    910c:	bl	8474 <core::panicking::panic_bounds_check>

Disassembly of section .fini:
```

- The arguments: `out` is `x0` and `x1`, `a` is `x2` and `x3`, `b` is `x4` and `x5`.
- From `9024` to `903c`, the `cmp` and `csel` (conditional select) instructions work out how many elements all three slices certainly have: the smaller of `a.len()` and `b.len()`, and no more than `out.len()`. If that's more than 7, the vector loop runs.
- The vector loop, `906c` to `9090`, does 8 elements per pass: `ldp q0, q3` loads 8 numbers of `b` into two 128-bit registers, `ldp q1, q2` 8 of `a`, the two `mul v0.4s` multiply 4 pairs each, and `stp q0, q1` stores 8 results into `out`. No checks in it at all.
- The vector loop always leaves 1 to 8 elements to a plain loop, `90b4` to `90dc`, which checks every index: `cmp x14, x9` and `b.eq 90e8` against `a`'s length, `cmp x13, x9` and `b.eq 90fc` against `b`'s. If a slice is too short, the plain loop is where it panics, at the same `i` and with the same message as the source would.
- The two `bl panic_bounds_check` after the `ret` are those two checks' panics.

So the compiler kept the panics where the source has them, and still took the checks out of almost every pass. The cost: 1,357,000 instructions for `mul_index` against 1,265,000 to 1,268,000 for the others, about 90 more per call, 7%.

The Performance Book lists the safe ways to tell the compiler what it needs:

- "Replace direct element accesses in a loop by using iteration." That's `mul_zip`, and the shortest machine code.
- "Instead of indexing into a Vec within a loop, make a slice of the Vec before the loop and then index into the slice within the loop." That's `mul_slice` and `hist_resliced`.
- "Add assertions on the ranges of index variables." That's `mul_assert`.
- "As a last resort, there are the unsafe methods `get_unchecked` and `get_unchecked_mut`." They skip the check, and an index out of range is then undefined behavior. [[unsafe-rust]] covered what that means. Every safe fix here got to the same instruction count without them.

The book's warning: "Getting these to work can be tricky." Whether a fix worked is in the machine code, not in the source.

## The compiler's own assembly

`objdump` reads the finished binary. The compiler can also write out the assembly it made, before it's assembled and linked. The rustc book on `--emit`: "asm — Generates a file with the crate's assembly code."

```console runnable
$ cargo rustc -q --profile profiling -- --emit asm && ls target/profiling/deps/*.s
target/profiling/deps/kernels-9cbd5e9455b13123.s
$ sed -n '/^hist_array:/,/^.Lfunc_end/p' target/profiling/deps/kernels-*.s
hist_array:
.Lfunc_begin5:
	.cfi_startproc
	.file	20 "/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/iter" "macros.rs"
	.loc	20 180 28 prologue_end
	cbz	x1, .LBB5_2
.Ltmp170:
.LBB5_1:
	.file	21 "/home/learner/lab/kernels" "src/hist.rs"
	.loc	21 16 10
	ldrb	w8, [x0], #1
.Ltmp171:
	.file	22 "/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr" "non_null.rs"
	.loc	22 1663 9
	subs	x1, x1, #1
.Ltmp172:
	.loc	21 17 9
	ldr	w9, [x2, x8, lsl #2]
	add	w9, w9, #1
	str	w9, [x2, x8, lsl #2]
.Ltmp173:
	.loc	20 180 28
	b.ne	.LBB5_1
.Ltmp174:
.LBB5_2:
	.loc	21 19 2
	ret
.Ltmp175:
.Lfunc_end5:
```

- `cargo rustc` builds the package like `cargo build`, and passes what comes after `--` to `rustc`, for this crate only. `--emit asm` makes `rustc` write a `.s` file, in `target/profiling/deps`, named after the crate.
- `hist_array:` is the function's label. The instructions are the same 8 as objdump showed, with labels where objdump had addresses: `.LBB5_1` is the loop's start, `.LBB5_2` the return.
- The lines that start with `.` are directives, for the assembler, not instructions:
  - `.file 21 "/home/learner/lab/kernels" "src/hist.rs"` numbers a source file.
  - `.loc 21 16 10` says that the instructions after it come from file 21, line 16, column 10: `hist_array`'s `for` line. These are the line tables that `debug = "line-tables-only"` asks for, and how cachegrind knows which line each instruction belongs to.
  - `.loc 20 180 28` points into `core`'s `slice/iter/macros.rs`: the code of the slice iterator that `for &b in bytes` uses, inlined into the loop.
  - `.cfi_startproc` begins the call frame information, which tells a debugger or an unwinding panic how to find the caller's frame.
- `.Ltmp` labels mark places the debug information refers to.

The Performance Book names two easier ways to look at small pieces: "The Compiler Explorer website is an excellent resource when doing this on small snippets. cargo-show-asm is an alternative tool that can be used on full Rust projects." Both are in the resources.

## Where inlined code goes

What happens to the histograms without `#[inline(never)]`:

```console runnable
$ cp src/hist.rs /var/tmp/hist.rs.keep && sed -i '/^#\[inline(never)\]$/d' src/hist.rs && grep -c 'inline(never)' src/hist.rs
0
$ cargo build -q --profile profiling && nm -C target/profiling/kernels | grep -c hist_
0
$ objdump -d -C --no-show-raw-insn target/profiling/kernels | sed -n '/<kernels::main>:/,/^$/p' | grep -E '[[:space:]]bl[[:space:]]' | grep -v -E 'rust_(alloc|dealloc|no_alloc)|handle_error|Unwind'
    89ec:	bl	3d00 <memset@plt>
    8b64:	bl	8f64 <mul_index>
    8b80:	bl	905c <mul_slice>
    8b9c:	bl	912c <mul_zip>
    8bb8:	bl	8ea8 <mul_assert>
    8c70:	bl	91c4 <total_scores>
    8ca8:	bl	22a94 <std::io::stdio::_print>
    8cc0:	bl	22a94 <std::io::stdio::_print>
    8ce0:	bl	22a94 <std::io::stdio::_print>
$ valgrind --tool=cachegrind --cachegrind-out-file=cg-inl.out target/profiling/kernels > /dev/null 2>&1 && cg_annotate --diff cg.out cg-inl.out > diff-inl.txt && grep -m 1 'PROGRAM TOTALS' diff-inl.txt && grep '^> ' diff-inl.txt | head -n 4
-195,573 (100.0%)  PROGRAM TOTALS
> 1,799,999 (-920.4%, -920.4%)  kernels::main:
>  -800,005  (409.1%, -511.3%)  hist_slice:
>  -600,007  (306.8%, -204.5%)  hist_resliced:
>  -600,002  (306.8%,  102.3%)  hist_array:
$ cg_annotate cg-inl.out > cg-inl.txt && grep '^> .*kernels::main' cg-inl.txt
> 2,275,816 (25.9%, 25.9%)  kernels::main:
$ sed -n '/^-- Annotated source file: .*kernels\/src\/hist.rs/,/^-- Annotated source file/p' cg-inl.txt | sed -n '5,32p'
      .         //! Byte histograms: how many times each byte value occurs.
      .         
      .         /// Counts into a slice, which needs at least 256 entries.
      .         #[unsafe(no_mangle)]
      .         pub fn hist_slice(bytes: &[u8], counts: &mut [u32]) {
100,000 (1.1%)      for &b in bytes {
300,000 (3.4%)          counts[b as usize] += 1;
      .             }
      .         }
      .         
      .         /// Counts into an array of exactly 256 entries.
      .         #[unsafe(no_mangle)]
      .         pub fn hist_array(bytes: &[u8], counts: &mut [u32; 256]) {
100,000 (1.1%)      for &b in bytes {
300,000 (3.4%)          counts[b as usize] += 1;
      .             }
      .         }
      .         
      .         /// Counts into a slice, cut to its first 256 entries before the loop.
      .         #[unsafe(no_mangle)]
      .         pub fn hist_resliced(bytes: &[u8], counts: &mut [u32]) {
      .             let counts = &mut counts[..256];
100,000 (1.1%)      for &b in bytes {
300,000 (3.4%)          counts[b as usize] += 1;
      .             }
      .         }

--------------------------------------------------------------------------------
$ cp /var/tmp/hist.rs.keep src/hist.rs && grep -c 'inline(never)' src/hist.rs
3
```

- `cp` keeps a copy of `hist.rs` to put back afterwards. `sed -i '/^#\[inline(never)\]$/d'` deletes the three attribute lines, and `grep -c` confirms none are left.
- `nm` lists the binary's symbols, and none has `hist_` in its name any more. `main` got its own copy of each function, nothing calls the originals, and the linker drops code that nothing calls, `pub` or not.
- `main`'s calls are `memset`, the four `mul` functions, `total_scores` and three `_print`s, for the three `println!`. The `grep -v` hides the calls to the allocator, to its error handler and to the unwinding code. No `hist_` call, and no `panic_bounds_check` either.
- `cg_annotate --diff cg.out cg-inl.out` subtracts the first run from this one. `main` ran 1,799,999 more instructions, and the three histogram functions are gone, with the 2,000,014 they ran. The program as a whole ran 195,573 fewer.
- `main` is now the most expensive function in the program, with 2,275,816 instructions, and none of that is `main`'s own work. A profile of an optimized build charges inlined code to the function it was inlined into.
- The annotated source of `hist.rs` shows the three loops, each with 100,000 instructions on the `for` line and 300,000 on the counting line, all inside `main`. The `pub fn` lines and the closing `}` lines have none.

The Performance Book's rule for reading that: "you can tell that a function has been inlined if (and only if) its first and last lines are not marked with event counts." A function of its own runs some instructions at its first line, setting up, or at its last line, returning.

The 1,799,999 are 600,000 per histogram, 6 per byte, `hist_array`'s rate for all three. `hist_slice` ran 800,005 on its own, and 600,000 inside `main`. Inside `main`, `counts` is `by_slice`, a `Vec` that `main` made two lines before with 256 entries, and a `u8` is never 256 or more. The compiler saw both, and dropped the check: one of the "additional low-level optimizations" the book means.

The last command puts `hist.rs` back, with its three `#[inline(never)]`.

## Across a crate boundary

`total_scores` calls two functions from `scoring`, without attributes on either:

```console runnable
$ sh asm.sh total_scores && nm -C target/profiling/kernels | grep scoring::
total_scores: 25 instructions, 0 bounds-check calls, 0 vector instructions; calls: scoring::clamp_score 
0000000000009284 T scoring::clamp_score
$ sed -n '/^-- Annotated source file: .*scoring\/src\/lib.rs/,/^-- Annotation summary/p' cg.txt | sed -n '5,16p'
      .         //! Scores for a quiz: raw points brought into the range a report shows.
      .         
      .         /// A raw score clamped to 0..=100.
      .         pub fn clamp_score(x: i32) -> i32 {
      .             x.clamp(0, 100)
100,000 (1.1%)  }
      .         
      .         /// A score with the 5-point curve every student gets.
      .         pub fn curve(x: i32) -> i32 {
100,000 (1.1%)      x + 5
      .         }
```

- `total_scores`: 25 instructions, no vector instructions, and a call to `scoring::clamp_score`, once per score.
- `nm` finds `scoring::clamp_score` in the binary, and no `scoring::curve`.
- The annotated source of `scoring/src/lib.rs`, from the first cachegrind run:
  - `clamp_score` has 100,000 instructions on its closing `}`: its `ret`, once per call. It's a function of its own. The rest of its 500,000 are `Ord::clamp`'s code from `core`, inlined into it.
  - `curve` has 100,000 on `x + 5`, one addition per score, and none on its first or last line. It was inlined into `total_scores`, from another crate.

Why one and not the other: `rustc` compiles each crate on its own. When it compiles `kernels`, `scoring` is already machine code, plus metadata that describes its items. For a normal function, the metadata has the signature, so `kernels` can call it, but not the body, so it can't inline it. Generic functions are the exception: they're compiled in the crate that uses them, for its types, as [[generics-and-traits]] showed with monomorphization.

Since Rust 1.75, the compiler makes an exception for small functions too. The release notes: "Automatically enable cross-crate inlining for small functions". `curve` is one addition. `clamp_score` calls `Ord::clamp`, and didn't get the same treatment.

## `#[inline]`

The Reference: "The inline attribute suggests whether a copy of the attributed function's code should be placed in the caller rather than generating a call to the function." On a function in a library, it also puts the function's body in the crate's metadata, so other crates can compile their own copy, and inline it:

```console runnable
$ sed -n '3,7p' ../scoring/src/lib.rs
/// A raw score clamped to 0..=100.
#[inline]
pub fn clamp_score(x: i32) -> i32 {
    x.clamp(0, 100)
}
$ cargo build -q --profile profiling && target/profiling/kernels | tail -n 1 && sh asm.sh total_scores
total score: 5797860
total_scores: 86 instructions, 0 bounds-check calls, 40 vector instructions; calls: none
$ valgrind --tool=cachegrind --cachegrind-out-file=cg2.out target/profiling/kernels > /dev/null 2>&1 && cg_annotate --diff cg.out cg2.out > diff.txt && grep -m 1 'PROGRAM TOTALS' diff.txt && grep '^> ' diff.txt | head -n 2
-970,548 (100.0%)  PROGRAM TOTALS
> -500,000 (51.5%,  51.5%)  scoring::clamp_score:
> -474,988 (48.9%, 100.5%)  total_scores:
```

- `sed -n '3,7p'` shows `clamp_score` with `#[inline]` above it.
- The output is the same. `total_scores` is now 86 instructions with no calls, and 40 of them use vector registers. With `clamp_score`'s code in the loop, the compiler saw the whole computation, clamp, add 5, sum, and works on 4 scores per vector instruction.
- The cachegrind diff: `scoring::clamp_score` lost all its 500,000 instructions, it's no longer called, and `total_scores` lost 474,988, from 600,013 to 125,025. For the 100,000 scores: 11 instructions per score before, counting both functions, about 1.25 after.

The Performance Book lists four inline attributes:

- "None. The compiler will decide itself if the function should be inlined. This will depend on factors such as the optimization level, the size of the function, whether the function is generic, and if the inlining is across a crate boundary."
- "`#[inline]`. This suggests that the function should be inlined."
- "`#[inline(always)]`. This strongly suggests that the function should be inlined."
- "`#[inline(never)]`. This strongly suggests that the function should not be inlined."

They're hints, all four. The book: "Inline attributes do not guarantee that a function is inlined or not inlined, but in practice `#[inline(always)]` will cause inlining in all but the most exceptional cases." And: "Inlining is non-transitive. If a function f calls a function g and you want both functions to be inlined together at a callsite to f, both functions should be marked with an inline attribute." `Ord::clamp` is `#[inline]` in `core`, which got it into `clamp_score`, but not `clamp_score` into `total_scores`.

The costs, from the book: "You should measure again after adding inline attributes, because the effects can be unpredictable." And: "Inlining can also affect compile times, especially cross-crate inlining which involves duplicating internal representations of the functions." Every crate that calls an `#[inline]` function compiles it again.

## Link-time optimization

The other way across the boundary works from the binary's side, without touching `scoring`:

```console runnable
$ grep -c inline ../scoring/src/lib.rs; printf 'lto = true\n' >> Cargo.toml && tail -n 4 Cargo.toml
0
[profile.profiling]
inherits = "release"
debug = "line-tables-only"
lto = true
$ cargo build -q --profile profiling && sh asm.sh total_scores
total_scores: 86 instructions, 0 bounds-check calls, 40 vector instructions; calls: none
$ sed -i 's/^lto = true$/lto = "thin"/' Cargo.toml && tail -n 1 Cargo.toml && cargo build -q --profile profiling && sh asm.sh total_scores
lto = "thin"
total_scores: 86 instructions, 0 bounds-check calls, 40 vector instructions; calls: none
```

- `sed -i '/^#\[inline\]$/d'` took the attribute off again: `grep -c inline` finds nothing.
- `lto = true`, added to the `profiling` profile, is the Build configuration lesson's fat LTO, which hands LLVM the code of every crate at once, when the program is linked.
- `total_scores`: 86 instructions, 40 vector, no calls, exactly as with `#[inline]`.
- `lto = "thin"`, the cheaper kind, does the same here.

Which to use:

- `#[inline]` goes on the library's function. It helps every program that uses the library, in any optimized build, and costs compile time in each crate that calls it.
- LTO goes in the program's profile. It works on crates you can't edit, all at once, and makes every release build link more slowly.

## Hot code and cold code

Inlining has a size cost: each copy is more code. The Performance Book on a large function that's hot at only one of its call sites: "split the function always-inlined and never-inlined variants, with the latter calling the former." The hot call site calls the `#[inline(always)]` one, and the others call a small `#[inline(never)]` wrapper around it.

The book's opposite: "outlining: moving rarely executed code into a separate function. You can add a `#[cold]` attribute to such functions to tell the compiler that the function is rarely called. This can result in better code generation for the hot path." `core` does this for every panic: `panic_bounds_check` is `cold` and `inline(never)`. That's why, in every listing in this lesson, the calls that panic sit after the `ret`, out of the way of the loop.
## Check yourself

```quiz
id: find-checks
question: "How does a bounds check show up in a release build's machine code?"
options:
  - text: "As a compare and a branch, which jumps on a bad index to a call to `panic_bounds_check`, placed after the function's `ret`"
    correct: true
  - text: "As a call to a checking function before every indexed access"
    why: "The check itself is inline: a `cmp` and a `b.ls` in `hist_slice`. Only the panic is a call, and it runs only when the check fails."
  - text: "It doesn't: release builds leave bounds checks out"
    why: "Release builds keep them. Only overflow checks on arithmetic are off by default in release."
explain: "`grep panic_bounds_check` on a function's listing counts its checks. `panic_bounds_check` is `cold` and `inline(never)` in `core`, which is why its calls end up after the `ret`, out of the loop."
```

```quiz
id: array-length
question: "`hist_array` counts into a `&mut [u32; 256]` with `counts[b as usize] += 1`, and has no bounds check. Why?"
options:
  - text: "`b` is a `u8`, so the index is at most 255, and the array's type says it has 256 entries"
    correct: true
  - text: "Arrays are never bounds-checked"
    why: "They are, when the compiler can't prove the index is in range: `counts[i]` with a `usize` `i` would be checked."
  - text: "`#[inline(never)]` turns the checks off"
    why: "It only keeps the function out of line. `hist_slice` has the same attribute, and a check."
explain: "With a slice, the length is only known at run time, so the same line costs a check per byte: 8 instructions per byte against 6, a third more."
```

```quiz
id: reslice
question: "`hist_resliced` takes a slice, like `hist_slice`, but starts with `let counts = &mut counts[..256];`. What does that change in its machine code?"
options:
  - text: "One check before the loop, which calls `slice_index_fail` if the slice is too short, and then the same 6-instruction loop as `hist_array`"
    correct: true
  - text: "Nothing: the loop still checks every index"
    why: "After the cut, the compiler knows the length is exactly 256. Cachegrind: 600,007 instructions, against 600,002 for `hist_array` and 800,005 for `hist_slice`."
  - text: "It copies the 256 entries into a new array"
    why: "`&mut counts[..256]` borrows part of the slice. Nothing is copied."
explain: "The Performance Book's second fix: make a slice before the loop, and index that in the loop. The function still accepts any slice of at least 256 entries."
```

```quiz
id: mul-index-checks
question: "`mul_index` still calls `panic_bounds_check` from 2 places, and yet most of its work runs in a vector loop with no checks. How?"
options:
  - text: "The compiler works out how many elements all three slices surely have, does those 8 at a time without checks, and leaves the last few to a checked loop, so a short slice panics at the same index as in the source"
    correct: true
  - text: "The vector instructions check the bounds themselves"
    why: "`ldp` and `mul v0.4s` check nothing. The checks are the `cmp` and `b.eq` pairs in the plain loop."
  - text: "The compiler removed the checks, and the 2 calls are left over, never reached"
    why: "They're reached when a slice is too short: the plain loop branches to them."
explain: "The result: about 90 instructions more per call than the iterator, slice and `assert!` versions, 7%. Fewer than you might expect, as the Performance Book says."
```

```quiz
id: inlined-cost
question: "Without `#[inline(never)]`, the three histogram functions vanished from cachegrind's report, and `main` became the most expensive function. What happened?"
options:
  - text: "Each was inlined into `main`, so its instructions were charged to `main`: the annotated source showed the loops' lines with counts, and their first and last lines with none"
    correct: true
  - text: "The compiler dropped the histograms, because their results weren't used"
    why: "The results are printed, and the output didn't change. The work moved, it didn't go away."
  - text: "cachegrind can't measure functions without `#[inline(never)]`"
    why: "It measures every instruction. It reports them under the function they ran in, which after inlining is `main`."
explain: "Inlined into `main`, `hist_slice` also lost its bounds check: `main` made `by_slice` with 256 entries, and the compiler could see it. 800,005 instructions became 600,000."
```

```quiz
id: curve-inlined
question: "`total_scores` calls `scoring::curve` and `scoring::clamp_score`, neither with an attribute. `curve` was inlined and `clamp_score` wasn't. Why the difference?"
options:
  - text: "Since Rust 1.75, small functions are made available to other crates for inlining automatically; `curve` is one addition, while `clamp_score` calls another function, `Ord::clamp`"
    correct: true
  - text: "`curve` is defined after `clamp_score` in the file"
    why: "Order in the file doesn't matter. What matters is whether `kernels` gets a function's body or only its machine code."
  - text: "`clamp_score` is generic"
    why: "Neither is generic. A generic function would have been compiled in `kernels`, for its types, and could have been inlined."
explain: "A normal function from another crate arrives as finished machine code, which can be called but not inlined. `nm` found `scoring::clamp_score` in the binary, and no `scoring::curve`."
```

```quiz
id: inline-or-lto
question: "`#[inline]` on `clamp_score` and `lto = true` in the binary's profile gave `total_scores` the same 86 instructions. When would you pick LTO?"
options:
  - text: "When the function is in a crate you can't edit, or to let every call across every crate be inlined, at the cost of slower release links"
    correct: true
  - text: "Never: LTO is only for making binaries smaller"
    why: "LTO's point here is optimizing across crates. LLVM sees all the code at link time, and inlines across crate boundaries."
  - text: "When the function is generic"
    why: "Generic functions are already compiled in the crate that uses them, and need neither."
explain: "`#[inline]` is the library author's choice, and helps every program that uses the library. It costs compile time in each crate that calls the function, which compiles it again."
```
## Practice

```task
id: bounds-checks
title: Take the bounds checks out of two image loops
goal: |
  `~/lab/levels` brightens a 640×480 grayscale image through a lookup table with `apply_lut`, then smooths each row with `smooth`, which averages every three neighbouring pixels. Both loops index their slices, and in the release build `apply_lut` calls `panic_bounds_check` from 2 places and `smooth` from 3. Rewrite the two functions so that neither calls it:

  - The output has to stay exactly the same.
  - In `target/release/levels`, neither `apply_lut` nor `smooth` calls `panic_bounds_check`. Both keep `#[unsafe(no_mangle)]` and `#[inline(never)]`, so they stay functions of their own, under those names.
  - No `unsafe` blocks and no `get_unchecked`: only safe code.
hints:
  - "Look first: `cargo build --release`, then `objdump -d -C --no-show-raw-insn --disassemble=apply_lut target/release/levels | grep panic_bounds_check`. Same for `smooth`."
  - "In `apply_lut`, `out[i]` is checked because nothing says `out` is as long as `pixels`. Walk the two together with `out.iter_mut().zip(pixels)`, and there's no `i` to check."
  - "`lut[p as usize]` is checked because `lut` could be shorter than 256. Cut it first, `let lut = &lut[..256];`, and a `u8` can never be out of range: one length check before the loop instead of one per pixel."
  - "In `smooth`, `row.windows(3)` hands out each run of three pixels as a slice, and zipping it with `out.iter_mut()` stops at the shorter of the two. `row.array_windows::<3>()` hands them out as `[u8; 3]` arrays, so the pattern `[a, b, c]` can take them apart."
folder: /home/learner/lab/levels
setup: |
  if [ ! -e /home/learner/lab/levels/Cargo.toml ]; then
    mkdir -p /home/learner/lab/levels/src
    cd /home/learner/lab/levels
    printf '[package]\nname = "levels"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! Levels: brightens a grayscale image through a lookup table, then smooths each row.

  use std::hint::black_box;

  /// Maps every pixel through a 256-entry lookup table.
  #[unsafe(no_mangle)]
  #[inline(never)]
  pub fn apply_lut(pixels: &[u8], lut: &[u8], out: &mut [u8]) {
      for i in 0..pixels.len() {
          out[i] = lut[pixels[i] as usize];
      }
  }

  /// Averages every three neighbouring pixels: `out[i]` is the mean of `row[i]`, `row[i + 1]`
  /// and `row[i + 2]`, so `out` is two pixels shorter than `row`.
  #[unsafe(no_mangle)]
  #[inline(never)]
  pub fn smooth(row: &[u8], out: &mut [u8]) {
      for i in 0..out.len() {
          let sum = row[i] as u16 + row[i + 1] as u16 + row[i + 2] as u16;
          out[i] = (sum / 3) as u8;
      }
  }

  fn main() {
      let (width, height) = (640, 480);
      let image: Vec<u8> = (0..width * height)
          .map(|i| ((i * 37) % 256) as u8)
          .collect();
      let lut: Vec<u8> = (0..=255u32).map(|v| (v + (255 - v) / 4) as u8).collect();
      let mut bright = vec![0u8; image.len()];
      apply_lut(black_box(&image), black_box(&lut), &mut bright);
      let mut smoothed = vec![0u8; width - 2];
      let mut checksum = 0u64;
      for row in bright.chunks(width) {
          smooth(black_box(row), &mut smoothed);
          for &p in &smoothed {
              checksum = checksum.wrapping_mul(31).wrapping_add(p as u64);
          }
      }
      let total: u64 = bright.iter().map(|&p| p as u64).sum();
      let mean = total / bright.len() as u64;
      println!("{width}x{height}, mean brightness {mean}");
      println!("checksum {checksum}");
  }
  RS
  fi
checks:
  - name: The output is the same
    run: |
      rm -rf /var/tmp/levels-probe && mkdir -p /var/tmp/levels-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/levels/ /var/tmp/levels-probe/
      cd /var/tmp/levels-probe
      log=$(cargo build --offline -q --release --target-dir /var/tmp/levels-target 2>&1) || { echo "levels doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      expected=$(printf '%s\n' '640x480, mean brightness 159' 'checksum 2489894913979199360')
      out=$(/var/tmp/levels-target/release/levels 2>&1)
      if [ "$out" = "$expected" ]; then echo "output: same"; else echo "output: different: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-120)"; fi
    expect: "output: same"
    timeout: 300
  - name: apply_lut and smooth call no panic_bounds_check
    run: |
      rm -rf /var/tmp/levels-probe && mkdir -p /var/tmp/levels-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/levels/ /var/tmp/levels-probe/
      cd /var/tmp/levels-probe
      log=$(cargo build --offline -q --release --target-dir /var/tmp/levels-target 2>&1) || { echo "levels doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      for f in apply_lut smooth; do
        objdump -d -C --no-show-raw-insn --disassemble=$f /var/tmp/levels-target/release/levels > /var/tmp/levels-asm.txt 2>&1
        if ! grep -q "<$f>:" /var/tmp/levels-asm.txt; then
          printf '%s: not in the release build; ' "$f"
        else
          printf '%s: %s bounds-check calls; ' "$f" "$(grep -c panic_bounds_check /var/tmp/levels-asm.txt)"
        fi
      done
      echo
    expect: "apply_lut: 0 bounds-check calls; smooth: 0 bounds-check calls;"
    timeout: 300
  - name: No unsafe code
    run: |
      cd /home/learner/lab/levels
      found=$(grep -r -l -E 'unsafe[[:space:]]*\{|get_unchecked' src 2>/dev/null | tr '\n' ' ')
      if [ -z "$found" ]; then echo "no unsafe blocks"; else echo "unsafe code in $found"; fi
    expect: "no unsafe blocks"
solution: |
  cd /home/learner/lab/levels
  python3 - <<'PY'
  p = 'src/main.rs'
  s = open(p).read()
  for a, b in [
      ('''    for i in 0..pixels.len() {
          out[i] = lut[pixels[i] as usize];
      }''', '''    let lut = &lut[..256];
      for (o, &p) in out.iter_mut().zip(pixels) {
          *o = lut[p as usize];
      }'''),
      ('''    for i in 0..out.len() {
          let sum = row[i] as u16 + row[i + 1] as u16 + row[i + 2] as u16;
          out[i] = (sum / 3) as u8;
      }''', '''    for (o, [a, b, c]) in out.iter_mut().zip(row.array_windows::<3>()) {
          let sum = *a as u16 + *b as u16 + *c as u16;
          *o = (sum / 3) as u8;
      }'''),
  ]:
      s = s.replace(a, b, 1)
  open(p, 'w').write(s)
  PY
  cargo build --release && target/release/levels
  objdump -d -C --no-show-raw-insn --disassemble=apply_lut target/release/levels | grep panic_bounds_check | wc -l
  objdump -d -C --no-show-raw-insn --disassemble=smooth target/release/levels | grep panic_bounds_check | wc -l
```

```task
id: cross-crate
title: Get a function from another crate inlined into a hot loop
goal: |
  `~/lab/report` adds up the grade points of 200,000 exam scores in `total_points`, with `points` from the `grading` crate in `~/lab/grading`. In the release build, `total_points` calls `grading::points` once per score: it can't inline a function from another crate. Make it inline:

  - In `target/release/report`, `total_points` doesn't call `grading::points`.
  - `points` stays in `grading`, and `total_points` still calls it: no copying it into `report`.
  - `total_points` keeps `#[unsafe(no_mangle)]` and `#[inline(never)]`, and the output stays the same.
hints:
  - "Look first: `cargo build --release` in `~/lab/report`, then `objdump -d -C --no-show-raw-insn --disassemble=total_points target/release/report | grep grading`."
  - "Without an attribute, `grading` is compiled on its own, and `report` only gets to call the finished machine code. `#[inline]` on `points` puts its source, as MIR, into `grading`'s metadata too, so `report` can compile its own copy into `total_points`."
  - "The other way: `lto = true` or `lto = \"thin\"` under `[profile.release]` in `report/Cargo.toml` lets LLVM inline across crates at link time, without touching `grading`."
folder: /home/learner/lab/report
setup: |
  if [ ! -e /home/learner/lab/report/Cargo.toml ]; then
    mkdir -p /home/learner/lab/grading/src /home/learner/lab/report/src
    printf '[package]\nname = "grading"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > /home/learner/lab/grading/Cargo.toml
    cat > /home/learner/lab/grading/src/lib.rs <<'RS'
  //! Grading rules: raw exam scores turned into grade points.

  /// The grade points, 0 to 4, for a raw score; scores outside 0..=100 are clamped first.
  pub fn points(score: i32) -> u32 {
      (score.clamp(0, 100) as u32 * 4 + 50) / 100
  }
  RS
    printf '[package]\nname = "report"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\ngrading = { path = "../grading" }\n' > /home/learner/lab/report/Cargo.toml
    cat > /home/learner/lab/report/src/main.rs <<'RS'
  //! Report: the grade points of a whole year's exams.

  use std::hint::black_box;

  /// The total grade points of all the scores.
  #[unsafe(no_mangle)]
  #[inline(never)]
  pub fn total_points(scores: &[i32]) -> u64 {
      scores.iter().map(|&s| grading::points(s) as u64).sum()
  }

  fn main() {
      let scores: Vec<i32> = (0..200_000).map(|i| (i * 7919) % 131 - 15).collect();
      let total = total_points(black_box(&scores));
      println!("{} scores, {total} grade points", scores.len());
  }
  RS
  fi
checks:
  - name: The output is the same
    run: |
      rm -rf /var/tmp/report-probe && mkdir -p /var/tmp/report-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/report /home/learner/lab/grading /var/tmp/report-probe/
      cd /var/tmp/report-probe/report
      log=$(cargo build --offline -q --release --target-dir /var/tmp/report-target 2>&1) || { echo "report doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      out=$(/var/tmp/report-target/release/report 2>&1)
      if [ "$out" = "200000 scores, 400001 grade points" ]; then echo "output: same"; else echo "output: different: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-120)"; fi
    expect: "output: same"
    timeout: 300
  - name: total_points doesn't call grading::points
    run: |
      rm -rf /var/tmp/report-probe && mkdir -p /var/tmp/report-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/report /home/learner/lab/grading /var/tmp/report-probe/
      cd /var/tmp/report-probe/report
      log=$(cargo build --offline -q --release --target-dir /var/tmp/report-target 2>&1) || { echo "report doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      objdump -d -C --no-show-raw-insn --disassemble=total_points /var/tmp/report-target/release/report > /var/tmp/report-asm.txt 2>&1
      if ! grep -q '<total_points>:' /var/tmp/report-asm.txt; then
        echo "total_points is not in the release build"
      else
        echo "calls to grading::points in total_points: $(grep -c 'grading::points' /var/tmp/report-asm.txt)"
      fi
    expect: "calls to grading::points in total_points: 0"
    timeout: 300
  - name: points stays in grading, and total_points calls it
    run: |
      lib=$(grep -c -E 'pub[[:space:]]+fn[[:space:]]+points' /home/learner/lab/grading/src/lib.rs 2>/dev/null)
      bin=$(grep -c 'grading::points' /home/learner/lab/report/src/main.rs 2>/dev/null)
      own=$(grep -c -E 'fn[[:space:]]+points' /home/learner/lab/report/src/main.rs 2>/dev/null)
      if [ "${lib:-0}" -ge 1 ] && [ "${bin:-0}" -ge 1 ] && [ "${own:-0}" -eq 0 ]; then
        echo "points is in grading, and report calls it"
      else
        echo "points in grading: ${lib:-0}; grading::points in report: ${bin:-0}; fn points in report: ${own:-0}"
      fi
    expect: "points is in grading, and report calls it"
solution: |
  cd /home/learner/lab/grading
  sed -i 's/^pub fn points/#[inline]\npub fn points/' src/lib.rs
  cd /home/learner/lab/report
  cargo build --release && target/release/report
  objdump -d -C --no-show-raw-insn --disassemble=total_points target/release/report | grep grading::points | wc -l
```
