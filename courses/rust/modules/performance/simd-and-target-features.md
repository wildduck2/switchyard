---
id: simd-and-target-features
title: "SIMD and target features"
summary: "One instruction can add four numbers at once, and the compiler reaches for those instructions by itself — for integers. This lesson reads the vector instructions out of the emitted assembly, finds out why the same loop over floats keeps them away, writes the lanes by hand with the `std::arch` intrinsics under `#[target_feature]`, asks the processor at run time what it can do, and ends on `std::simd`, the portable version that is still nightly."
minutes: 50
objectives:
  - "Find the vector instructions a loop compiled to, and say what stopped them when there are none"
  - "Call an architecture's intrinsics from a `#[target_feature]` function, and say which of them still need `unsafe`"
  - "Guard a feature-dependent call with `is_aarch64_feature_detected!` and a fallback"
  - "Say what `-C target-cpu=native` changes, and why a shipped binary usually can't use it"
sources:
  - title: "std::arch"
    url: https://doc.rust-lang.org/std/arch/index.html
  - title: "The Rust Reference, Code generation attributes"
    url: https://doc.rust-lang.org/reference/attributes/codegen.html
resources:
  - title: "std::simd"
    url: https://doc.rust-lang.org/std/simd/index.html
    kind: reference
    note: "The portable lanes, nightly only: one type for every architecture, with the per-architecture fallbacks written for you."
  - title: "The Rust Performance Book, SIMD"
    url: https://nnethercote.github.io/perf-book/simd.html
    kind: article
    note: "When hand-written lanes are worth the trouble, and the crates that carry them for common jobs."
---

## The compiler goes first

Every aarch64 processor can add four 32-bit integers to four others in one instruction. The compiler knows that, and a sum over a slice is the kind of loop it rewrites by itself. `~/lab/simd` is where to watch it happen.

```console runnable
$ cargo new simd
    Creating binary (application) `simd` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
/// The sum of a slice of readings.
#[inline(never)]
pub fn total(xs: &[i32]) -> i32 {
    let mut t = 0;
    for x in xs {
        t += x;
    }
    t
}

fn main() {
    let xs: Vec<i32> = (0..1024).collect();
    println!("{}", total(&xs));
}
$ cargo run -q --release --offline
523776
```

`#[inline(never)]` keeps `total` as a function of its own, so there is something to look at in the assembly. Without it the whole loop would be folded into `main` and the sum computed at compile time.

Asking for the assembly is one flag. `cargo rustc` passes flags to the final crate only, and `--emit asm` makes the compiler write a `.s` file beside the object files instead of only linking:

```console runnable
$ cargo rustc -q --release --offline -- --emit asm -C opt-level=3
$ S=$(ls target/release/deps/simd-*.s); awk "/4simd5total:\$/{f=1} /Lfunc_end/{f=0} f" "$S" | grep -E "v[0-9]+\.4s" | head -n 8
	add	v0.4s, v4.4s, v0.4s
	add	v1.4s, v5.4s, v1.4s
	add	v2.4s, v6.4s, v2.4s
	add	v3.4s, v7.4s, v3.4s
	add	v0.4s, v1.4s, v0.4s
	add	v0.4s, v2.4s, v0.4s
	add	v0.4s, v3.4s, v0.4s
	addv	s0, v0.4s
$ awk "/4simd5total:\$/{f=1} /Lfunc_end/{f=0} f" "$S" | grep -c -E "v[0-9]+\.4s"
10
```

Those are the vector instructions. `v0.4s` names a 128-bit register read as four 32-bit lanes — that is what the `4s` says — and `add v0.4s, v4.4s, v0.4s` adds four pairs of integers in one go. The compiler is running four of those chains at once, `v0` to `v3`, because a chain of dependent additions would stall on each other; at the end it folds the four chains together and `addv s0, v0.4s` adds the four lanes of the last register into one scalar. Sixteen integers per pass through the loop.

This module's machine-code lesson read assembly this way for bounds checks; the same `--emit asm` is doing the work here.

The rewrite is an optimization, so it answers to the optimizer's level:

```console runnable
$ cargo rustc -q --release --offline -- --emit asm -C opt-level=1
$ awk "/4simd5total:\$/{f=1} /Lfunc_end/{f=0} f" "$S" | grep -c -E "v[0-9]+\.4s"
0
```

No vector instructions at all at `opt-level=1`. A measurement of hand-written lanes against a loop compiled without optimization is a measurement of nothing.

## The loop that will not vectorize

Change the readings from `i32` to `f32` and the same loop, at the same optimization level, gets nothing:

```console runnable
$ cat src/main.rs
/// The sum of a slice of readings, in floating point this time.
#[inline(never)]
pub fn total(xs: &[f32]) -> f32 {
    let mut t = 0.0;
    for x in xs {
        t += x;
    }
    t
}

fn main() {
    let xs: Vec<f32> = (0..1024).map(|i| i as f32).collect();
    println!("{}", total(&xs));
}
$ cargo rustc -q --release --offline -- --emit asm -C opt-level=3 && S=$(ls target/release/deps/simd-*.s | head -n 1) && awk "/4simd5total:\$/{f=1} /Lfunc_end/{f=0} f" "$S" | grep -c -E "v[0-9]+\.4s"
0
```

Floating-point addition is not associative. `(a + b) + c` and `a + (b + c)` can differ in the last bit, and summing four lanes separately before adding the lanes together is exactly that regrouping. The compiler will not change the result your program computes, even in the last bit, so it leaves the loop alone. C compilers offer a flag that lets them do it anyway; Rust has no stable equivalent, and the way to get the lanes is to write the regrouping yourself and own the rounding difference.

That is the real division of labour here. The compiler vectorizes what it can prove is the same answer. Everything else is yours.

## What the build already assumes

A target has a baseline set of features that every binary for it may use:

```console runnable
$ rustc --print cfg | grep target_feature
target_feature="neon"
```

One line: NEON, the 128-bit vector instructions, which every aarch64 processor has. Nothing else is assumed, because a binary built for aarch64 has to run on the oldest aarch64 the target supports.

The flag that moves the baseline up is `-C target-cpu`, and the Reference says the CPU "may be chosen with the -C target-cpu flag":

```console runnable
$ rustc --print cfg -C target-cpu=native | grep target_feature | head -n 10
target_feature="aes"
target_feature="crc"
target_feature="lse"
target_feature="neon"
target_feature="sha2"
target_feature="sha3"
$ rustc --print cfg | grep -c target_feature
1
$ rustc --print cfg -C target-cpu=native | grep -c target_feature
6
```

With `native`, the compiler asks the processor it is running on and enables what it finds — six features here instead of one. That is free speed for a binary that will only ever run on this machine, and a crash on any machine that is older: an instruction the processor does not have is an illegal instruction, and the program dies on it. For anything you ship, the baseline stays and the extra features are reached some other way.

## Writing the lanes by hand

`std::arch` is where the processor's own instructions live, as functions. The module's own description is "SIMD and vendor intrinsics module", and it is blunt about what that means: "this is not a portable module!" — each architecture gets a submodule, and code that names `aarch64` compiles for aarch64 alone.

```console runnable
$ cat src/main.rs
use std::arch::aarch64::{vaddq_f32, vaddvq_f32, vdupq_n_f32, vld1q_f32};

/// The sum of a slice of readings, one at a time.
#[inline(never)]
pub fn total(xs: &[f32]) -> f32 {
    let mut t = 0.0;
    for x in xs {
        t += x;
    }
    t
}

/// The sum of a slice of readings, four at a time.
///
/// # Safety
///
/// The caller must be running on a processor with NEON.
#[target_feature(enable = "neon")]
#[inline(never)]
pub unsafe fn total_neon(xs: &[f32]) -> f32 {
    let (chunks, tail) = xs.as_chunks::<4>();
    let mut acc = vdupq_n_f32(0.0);
    for c in chunks {
        // SAFETY: `c` is four f32 long, which is how many vld1q_f32 reads
        let v = unsafe { vld1q_f32(c.as_ptr()) };
        acc = vaddq_f32(acc, v);
    }
    let mut t = vaddvq_f32(acc);
    for x in tail {
        t += x;
    }
    t
}

fn main() {
    let xs: Vec<f32> = (0..1026).map(|i| i as f32).collect();
    // SAFETY: every aarch64 processor has NEON, and this binary is built for aarch64
    let four_at_a_time = unsafe { total_neon(&xs) };
    println!(
        "{} one at a time, {} four at a time",
        total(&xs),
        four_at_a_time
    );
}
$ cargo run -q --release --offline
525825 one at a time, 525825 four at a time
```

Both sums are 525825, over 1026 readings — 1024 in the lanes and two in the tail.

The pieces:

- `#[target_feature(enable = "neon")]` on `total_neon` tells the compiler it may use NEON instructions in that function, whatever the crate's baseline is. The function is `unsafe fn` as well, because its caller is the one who has to know the processor can run it.
- `vdupq_n_f32(0.0)` makes a register with the same value in all four lanes. `vld1q_f32(p)` loads four consecutive `f32` from a pointer. `vaddq_f32(a, b)` adds two registers lane by lane. `vaddvq_f32(a)` adds the four lanes of one register together and gives back a single `f32`.
- Only the load is in an `unsafe` block. The arithmetic intrinsics are safe to call inside a function that enables their feature, which is what the `#[target_feature]` buys; `vld1q_f32` takes a raw pointer and reads sixteen bytes from it, and nothing in the type system says those sixteen bytes are yours. The comment above it is the argument that they are: `as_chunks::<4>()` yields references to arrays of exactly four `f32`.
- `as_chunks::<4>()` splits the slice in two: the whole four-element chunks, as `&[[f32; 4]]`, and the leftovers. 1026 is not a multiple of 4, so two readings are added one at a time at the end. Every hand-written SIMD routine has this tail, and Clippy will point you at `as_chunks` if you reach for `chunks_exact(4)` instead.

The assembly confirms the shape:

```console runnable
$ cargo rustc -q --release --offline -- --emit asm -C opt-level=3
$ awk "/4simd10total_neon:\$/{f=1} /Lfunc_end/{f=0} f" "$S" | grep -E "fadd|ldr|ret" | head -n 7
	ldr	q1, [x10], #16
	fadd	v0.4s, v0.4s, v1.4s
	faddp	v0.4s, v0.4s, v0.4s
	faddp	s0, v0.2s
	fadd	s0, s0, s1
	fadd	s0, s0, s2
	fadd	s0, s0, s1
```

`ldr q1, [x10], #16` loads sixteen bytes and moves the pointer on, `fadd v0.4s` adds four lanes to the accumulator, the two `faddp` instructions fold four lanes into one, and the scalar `fadd s0, s0, s1` additions are the tail. The lane-by-lane sum is what the compiler would not write for you, and now it is written.

Whether it is faster is a measurement, not a given: four lanes of `f32` is a quarter of the additions, but the tail, the alignment and the memory bandwidth all take their cut, and a short slice spends more time setting up than it saves. This module's benchmarking lesson is where that measurement belongs.

The regrouping, drawn: four lanes carried through the loop and folded at the end.

```diagram simd-lanes
The same sum one at a time and four at a time, and what the build assumes about the processor.
```

## Asking the processor

The baseline is what the compiler may assume. What the processor can actually do is a run-time question, and the standard library answers it with a macro per architecture — the Reference: "Whether a feature is enabled can be checked at runtime using a platform-specific macro from the standard library, for instance is_x86_feature_detected or is_aarch64_feature_detected."

```console runnable
$ cat src/main.rs
use std::arch::is_aarch64_feature_detected as detected;

fn main() {
    println!("neon: {}", detected!("neon"));
    println!("dotprod: {}", detected!("dotprod"));
    println!("fp16: {}", detected!("fp16"));
    println!("i8mm: {}", detected!("i8mm"));
    println!("sve: {}", detected!("sve"));
    println!("aes: {}", detected!("aes"));
    println!("lse: {}", detected!("lse"));
}
$ cargo run -q --offline
neon: true
dotprod: true
fp16: true
i8mm: true
sve: false
aes: true
lse: true
```

This machine has NEON, the dot-product instructions, half-precision floats, the integer matrix instructions, AES and the large-system atomics, and no SVE. A different aarch64 would answer differently, which is the point of asking.

Calling a feature-dependent function without asking is the mistake the compiler can see, so it stops it:

```console runnable
$ cat src/main.rs
/// The product of two vectors of bytes, which the dotprod instructions can do four at a time.
#[target_feature(enable = "dotprod")]
fn dot(a: &[u8; 16], b: &[u8; 16]) -> u32 {
    a.iter().zip(b).map(|(x, y)| *x as u32 * *y as u32).sum()
}

fn main() {
    let a = [2u8; 16];
    let b = [3u8; 16];
    println!("{}", dot(&a, &b));
}
$ cargo build -q --offline
error[E0133]: call to function `dot` with `#[target_feature]` is unsafe and requires unsafe block
  --> src/main.rs:10:20
   |
10 |     println!("{}", dot(&a, &b));
   |                    ^^^^^^^^^^^ call to function with `#[target_feature]`
   |
   = help: in order for the call to be safe, the context requires the following additional target feature: dotprod

For more information about this error, try `rustc --explain E0133`.
error: could not compile `simd` (bin "simd") due to 1 previous error
```

The error names the feature the context is missing, and the help says what would make the call safe. The rule behind it, from the Reference: "It is undefined behavior to call a function that is compiled with a feature that is not supported on the current platform the code is running on" — not a crash you can catch, undefined behavior, because the processor meets an instruction it has never heard of.

So the call goes behind the question, and there is a fallback for the processors that answer no:

```console runnable
$ cat src/main.rs
/// The product of two vectors of bytes, which the dotprod instructions can do four at a time.
#[target_feature(enable = "dotprod")]
fn dot_dotprod(a: &[u8; 16], b: &[u8; 16]) -> u32 {
    a.iter().zip(b).map(|(x, y)| *x as u32 * *y as u32).sum()
}

/// The same product, in instructions every aarch64 has.
fn dot_plain(a: &[u8; 16], b: &[u8; 16]) -> u32 {
    a.iter().zip(b).map(|(x, y)| *x as u32 * *y as u32).sum()
}

fn main() {
    let a = [2u8; 16];
    let b = [3u8; 16];
    let d = if std::arch::is_aarch64_feature_detected!("dotprod") {
        // SAFETY: the branch is only taken when the processor reports dotprod
        unsafe { dot_dotprod(&a, &b) }
    } else {
        dot_plain(&a, &b)
    };
    println!("{d}");
}
$ cargo run -q --offline
96
```

The `unsafe` block is where it is because the branch is the proof: inside that `if`, the processor has just said it has the feature. Written any other way — the detection in one function and the call in another, or a flag remembered from earlier — the `unsafe` would be a promise with nothing behind it.

Two details worth keeping. A `#[target_feature]` function will not be inlined into a function that does not enable the same feature, so the check belongs outside the hot loop and the feature-specific work inside one call. And closures written inside such a function inherit the attribute: the Reference says "Closures defined within a target_feature-annotated function inherit the attribute from the enclosing function", which is what makes an iterator chain inside one of these functions compile to the wide instructions too.

## The portable lanes

Naming `aarch64` in a program means writing it again for x86_64, and again for wasm. `std::simd` is the answer to that, and it is still nightly:

```console runnable
$ cat src/main.rs
#![feature(portable_simd)]
use std::simd::f32x4;
use std::simd::num::SimdFloat;

/// The sum of a slice of readings, four at a time, without naming a processor.
pub fn total(xs: &[f32]) -> f32 {
    let chunks = xs.chunks_exact(4);
    let tail = chunks.remainder();
    let mut acc = f32x4::splat(0.0);
    for c in chunks {
        acc += f32x4::from_slice(c);
    }
    acc.reduce_sum() + tail.iter().sum::<f32>()
}

fn main() {
    let xs: Vec<f32> = (0..1026).map(|i| i as f32).collect();
    println!("{}", total(&xs));
}
$ cargo +nightly run -q --offline
525825
```

`f32x4` is four lanes wherever it is compiled: NEON here, SSE or AVX on x86_64, the SIMD instructions of wasm in a browser, and a plain loop on anything with no vector unit at all. `splat` fills every lane with one value, `from_slice` loads four, `+` adds lane by lane, and `reduce_sum` folds them into a scalar — the same four operations as the NEON version, without the architecture in their names.

`#![feature(portable_simd)]` is the price: the crate only builds on nightly, which rules it out for most libraries. Until it stabilizes, the portable options are the `wide` and `simba` crates, or writing the scalar loop in the shape the optimizer already vectorizes and letting it do the work — which, for integers, is where this lesson started.

## Check yourself

```quiz
id: the-sum-that-will-not-vectorize
question: "The same loop over `i32` compiles to ten vector instructions and over `f32` to none, at `opt-level=3` both times. Why?"
options:
  - text: "Summing four lanes separately and folding them at the end regroups the additions, and floating-point addition is not associative — so the result could differ in the last bit, which the compiler will not do to your program"
    correct: true
  - text: "NEON has no instruction that adds four `f32` at once"
    why: "It has `fadd v0.4s`, which the hand-written version in this lesson gets the compiler to emit."
  - text: "`f32` is 32 bits like `i32`, but a 128-bit register holds only two of them"
    why: "Four lanes either way. The `4s` in `v0.4s` is four 32-bit lanes."
  - text: "The slice of `f32` is not aligned well enough for a vector load"
    why: "A `Vec<f32>` is aligned for `f32`, and the loads in the hand-written version are unaligned-capable anyway."
explain: "That is the division of labour for the rest of the lesson. The compiler vectorizes what it can prove gives the same answer; everything else is yours, including the rounding difference you take on when you regroup the additions yourself."
```

```quiz
id: the-level-the-rewrite-answers-to
question: "The integer loop emits ten `v*.4s` instructions at `-C opt-level=3` and zero at `-C opt-level=1`. What follows for a measurement of hand-written lanes?"
options:
  - text: "It has to be against the optimized scalar loop; benchmarking against an unoptimized one measures nothing"
    correct: true
  - text: "Hand-written intrinsics are the only way to get vector instructions in a debug build"
    why: "True and beside the point: nothing about a debug build's speed predicts the release build you ship."
  - text: "`opt-level=1` disables NEON, so the baseline features depend on the level"
    why: "The baseline is a property of the target, not the level. `rustc --print cfg` reports NEON either way."
  - text: "The vectorizer is unreliable, so a release build may or may not emit the instructions"
    why: "It is an optimization with conditions, not a coin toss: the same code at the same level emits the same instructions."
explain: "Auto-vectorization is an optimization, so it answers to the optimizer's level. A comparison that forgets this is how hand-written SIMD gets credited with a speedup the optimizer would have given for free."
```

```quiz
id: four-chains-at-once
question: "The integer sum's assembly runs four accumulator chains, `v0` to `v3`, and ends with `addv s0, v0.4s`. Why four chains rather than one?"
options:
  - text: "Dependent additions stall on each other, so four independent chains keep the pipeline busy; `addv` folds the four lanes of the last register into one scalar at the end"
    correct: true
  - text: "Each chain handles one lane of the four, and `addv` concatenates them"
    why: "Each chain is already four lanes wide. `addv` adds lanes together, it does not concatenate."
  - text: "Four is the number of vector registers aarch64 has"
    why: "There are 32 of them, `v0` to `v31`, and the loop body here uses eight."
  - text: "The compiler unrolls by four because the slice length is a multiple of four"
    why: "The unrolling is about instruction-level parallelism, not about the length; the loop still needs a tail for lengths that do not divide."
explain: "Sixteen integers per pass through the loop: four chains of four lanes. The same `--emit asm` reading that this module used for bounds checks shows it, which is the only way to know what a loop actually compiled to."
```

```quiz
id: what-the-baseline-assumes
question: "`rustc --print cfg` prints one `target_feature` line, `neon`; with `-C target-cpu=native` it prints six. What does that tell you about shipping a binary?"
options:
  - text: "A binary for aarch64 may only assume NEON, because it has to run on the oldest aarch64 the target supports; `native` trades that away for the machine it was built on"
    correct: true
  - text: "`native` makes the binary detect its features at startup, so it is safe to ship"
    why: "Nothing is detected at run time. The extra instructions are compiled in, and a processor without them meets an illegal instruction."
  - text: "The six features are enabled but unused unless the code names them"
    why: "They move the baseline: the optimizer may emit instructions from any of them anywhere in the crate."
  - text: "The baseline is a Cargo setting, so a dependency can raise it for you"
    why: "It is a compiler flag for the target. A dependency cannot raise the features the final binary assumes."
explain: "That is free speed for a binary that will only ever run on the machine that built it, and a death on anything older. For something you ship, the baseline stays where it is and the extra features are reached through a run-time check."
```

```quiz
id: what-the-attribute-buys
question: "Inside `#[target_feature(enable = \"neon\")] pub unsafe fn total_neon`, only the `vld1q_f32` call sits in an `unsafe` block — `vaddq_f32` and `vaddvq_f32` do not. Why the difference?"
options:
  - text: "The attribute makes the feature's arithmetic intrinsics safe to call in that function; `vld1q_f32` takes a raw pointer and reads sixteen bytes, which nothing in the type system says are yours"
    correct: true
  - text: "The load is the only intrinsic that can fail"
    why: "None of them can fail. The load is the only one that takes an argument the compiler cannot check."
  - text: "`unsafe fn` already covers the body, and the inner block is a formality"
    why: "The body of an `unsafe fn` is not an unsafe block: that changed in the 2024 edition, and the compiler requires the inner block."
  - text: "The arithmetic intrinsics are safe everywhere, with or without the attribute"
    why: "Called from a function that does not enable the feature, they are unsafe — and calling one on a processor without the feature is undefined behavior."
explain: "The comment above the load is the argument that the sixteen bytes are there: `as_chunks::<4>()` yields references to arrays of exactly four `f32`. The remainder it hands back is the tail every hand-written SIMD routine has — 1026 readings is 1024 in the lanes and two added one at a time."
```

```quiz
id: the-call-the-compiler-stops
question: "Calling a `#[target_feature(enable = \"dotprod\")]` function from `main` fails with E0133, help: the context requires the following additional target feature: dotprod. What is the rule behind the error?"
options:
  - text: "Calling a function compiled with a feature the running processor does not support is undefined behavior, so the call has to be made somewhere that has established the feature is there"
    correct: true
  - text: "It would be an illegal-instruction crash, which Rust turns into a compile error"
    why: "A crash would be the kind outcome. The Reference calls it undefined behavior, which is not something you can catch."
  - text: "The function is `unsafe fn` and the attribute is a separate requirement"
    why: "The function in the lesson is not written `unsafe fn` at all; the attribute alone makes the call unsafe."
  - text: "`main` cannot call feature-dependent functions; a worker thread can"
    why: "Which function calls it makes no difference. What matters is whether the context has the feature."
explain: "The error names the missing feature and the help says what would make the call safe. The processor meets an instruction it has never heard of, and what happens then is not defined by anything."
```

```quiz
id: where-the-unsafe-block-goes
question: "The fixed version puts `unsafe { dot_dotprod(&a, &b) }` inside the `if std::arch::is_aarch64_feature_detected!(\"dotprod\")` branch. Why there, and not around a call in a helper that the detection decided to reach?"
options:
  - text: "The branch is the proof: inside it, the processor has just said it has the feature. Detection in one place and the call in another makes the `unsafe` a promise with nothing behind it"
    correct: true
  - text: "The macro only reports correctly when its result is used in the same expression"
    why: "It reads the processor's feature registers once and caches the answer; it is correct wherever it is called."
  - text: "An `unsafe` block cannot appear in a function that has no `#[target_feature]`"
    why: "It can appear anywhere. The question is what justifies it."
  - text: "The fallback has to be in the same `if`, and the `unsafe` block follows it there"
    why: "A fallback could live anywhere; what pins the `unsafe` block is the proof, not the fallback."
explain: "One more detail decides where the check goes: a `#[target_feature]` function will not be inlined into one that does not enable the same feature, so the check belongs outside the hot loop and the feature-specific work inside a single call. Closures written inside such a function inherit the attribute, which is how an iterator chain in there compiles to the wide instructions too."
```

```quiz
id: the-price-of-portable-lanes
question: "`std::simd`'s `f32x4` writes the same four operations as the NEON version without naming a processor. What does it cost today?"
options:
  - text: "`#![feature(portable_simd)]`, so the crate builds on nightly only — which rules it out for most libraries"
    correct: true
  - text: "A plain loop on every architecture, since the portable types are a compatibility shim"
    why: "It compiles to NEON here, SSE or AVX on x86_64, wasm's SIMD in a browser, and only falls back to a loop where there is no vector unit."
  - text: "The lanes are always four, so it cannot use a 256-bit register"
    why: "`f32x4` is four lanes by name; the module has wider types, and the choice of width is yours."
  - text: "It gives up the tail handling, so slices must be a multiple of four"
    why: "The lesson's portable version handles the tail with `chunks_exact` and `remainder`, exactly as the NEON one does with `as_chunks`."
explain: "Until it stabilizes, the portable options are the `wide` and `simba` crates — or writing the scalar loop in the shape the optimizer already vectorizes and letting it do the work, which for integers is where this lesson started."
```

## Practice

```task
id: four-lanes-by-hand
title: Four lanes by hand
goal: |
  `~/lab/lanes` sums a slice of `f32` one reading at a time. At `opt-level=3` the compiler leaves it scalar, because regrouping floating-point additions would change the answer in the last bit.

  Do the regrouping yourself, in safe Rust and without naming an architecture: keep four running totals, one per lane, add them together at the end, and handle a length that is not a multiple of four. `total` must keep its name, its signature and its `#[inline(never)]`, the program must still print 525825, and the function's assembly must contain vector instructions.
hints:
  - "`as_chunks::<4>()` gives back the whole four-element chunks and the leftovers, in one pattern: `let (chunks, tail) = xs.as_chunks::<4>();`."
  - "Four accumulators that never read each other are four independent chains, which is what the optimizer can put in four lanes of one register."
  - "The check builds with `--emit asm` and looks inside `total` for registers written `v0.4s`. Build it the same way yourself to see what it sees."
folder: /home/learner/lab/lanes
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lanes/Cargo.toml ]; then
    pkg /home/learner/lab/lanes
    cat > /home/learner/lab/lanes/src/main.rs <<'RS'
  /// The sum of a slice of readings.
  #[inline(never)]
  pub fn total(xs: &[f32]) -> f32 {
      let mut t = 0.0;
      for x in xs {
          t += x;
      }
      t
  }

  fn main() {
      let xs: Vec<f32> = (0..1026).map(|i| i as f32).collect();
      println!("{}", total(&xs));
  }
  RS
  fi
checks:
  - name: it still prints the same sum
    run: |
      cd /home/learner/lab/lanes || exit 0
      cargo run -q --release --offline 2>/var/tmp/lanes.err
      head -c 200 /var/tmp/lanes.err
    expect: |
      525825
    timeout: 300
  - name: the sum compiled to vector instructions
    run: |
      cd /home/learner/lab/lanes || exit 0
      rm -f target/release/deps/lanes-*.s
      touch src/main.rs
      cargo rustc -q --release --offline -- --emit asm -C opt-level=3 > /var/tmp/lanes.asm.err 2>&1 || { head -c 200 /var/tmp/lanes.asm.err; exit 0; }
      s=$(ls target/release/deps/lanes-*.s | head -n 1)
      n=$(awk '/5lanes5total:$/{f=1} /Lfunc_end/{f=0} f' "$s" | grep -c -E "v[0-9]+\.4s")
      [ "$n" -gt 0 ] && echo "total has vector instructions" || echo "total has none, only scalar instructions"
    timeout: 300
    expect: |
      total has vector instructions
  - name: it is still safe Rust, and still portable
    run: |
      cd /home/learner/lab/lanes || exit 0
      grep -c -E "unsafe|std::arch|aarch64|feature\(" src/main.rs
      grep -c -E '^pub fn total\(xs: &\[f32\]\) -> f32 \{$' src/main.rs
      cargo clippy -q --offline -- -D warnings > /var/tmp/lanes.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/lanes.clippy)"
    expect: |
      0
      1
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/lanes
  python3 - <<'PY'
  p = "src/main.rs"
  t = open(p).read()
  scalar = "    let mut t = 0.0;\n    for x in xs {\n        t += x;\n    }\n    t\n"
  lanes = (
      "    let (chunks, tail) = xs.as_chunks::<4>();\n"
      "    let mut acc = [0.0f32; 4];\n"
      "    for c in chunks {\n"
      "        acc[0] += c[0];\n"
      "        acc[1] += c[1];\n"
      "        acc[2] += c[2];\n"
      "        acc[3] += c[3];\n"
      "    }\n"
      "    let mut t = acc[0] + acc[1] + acc[2] + acc[3];\n"
      "    for x in tail {\n"
      "        t += x;\n"
      "    }\n"
      "    t\n"
  )
  open(p, "w").write(t.replace(scalar, lanes))
  PY
  cargo run -q --release --offline
  cargo clippy -q --offline -- -D warnings
```

```task
id: detect-before-you-call
title: Detect before you call
goal: |
  `~/lab/guarded` has two functions that compute the same dot product: one marked `#[target_feature(enable = "dotprod")]`, and one in instructions every aarch64 has. `main` calls the first one unconditionally, and the crate doesn't build.

  Make `main` ask the processor first and take the plain path when the answer is no. The program must print 96, the call to the feature function must happen only inside the branch where it was detected, and the plain function must be what the other branch calls.
hints:
  - "`std::arch::is_aarch64_feature_detected!` takes the feature name as a string literal and returns a bool."
  - "The error says the call needs an unsafe block as well. Put the block inside the branch, with a comment saying what makes it safe there."
  - "The fallback is already written; it just has no caller yet."
folder: /home/learner/lab/guarded
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/guarded/Cargo.toml ]; then
    pkg /home/learner/lab/guarded
    cat > /home/learner/lab/guarded/src/main.rs <<'RS'
  /// The dot product of two vectors of bytes, on a processor with the dot-product instructions.
  #[target_feature(enable = "dotprod")]
  fn dot_dotprod(a: &[u8; 16], b: &[u8; 16]) -> u32 {
      a.iter().zip(b).map(|(x, y)| *x as u32 * *y as u32).sum()
  }

  /// The same dot product, in instructions every aarch64 processor has.
  fn dot_plain(a: &[u8; 16], b: &[u8; 16]) -> u32 {
      a.iter().zip(b).map(|(x, y)| *x as u32 * *y as u32).sum()
  }

  fn main() {
      let a = [2u8; 16];
      let b = [3u8; 16];
      println!("{}", dot_dotprod(&a, &b));
  }
  RS
  fi
checks:
  - name: it runs and prints the dot product
    run: |
      cd /home/learner/lab/guarded || exit 0
      cargo run -q --offline 2>/var/tmp/guarded.err
      head -c 200 /var/tmp/guarded.err
    expect: |
      96
    timeout: 300
  - name: the processor is asked, and there is a fallback
    run: |
      cd /home/learner/lab/guarded || exit 0
      grep -c -F 'is_aarch64_feature_detected!("dotprod")' src/main.rs
      grep -c -F 'dot_plain(&a, &b)' src/main.rs
      grep -c -F 'dot_dotprod(&a, &b)' src/main.rs
    expect: |
      1
      1
      1
    timeout: 300
  - name: the unsafe call is inside the branch
    run: |
      cd /home/learner/lab/guarded || exit 0
      tr -d '\n' < src/main.rs | grep -c -E 'is_aarch64_feature_detected!\("dotprod"\)[^}]*unsafe'
      cargo clippy -q --offline -- -D warnings > /var/tmp/guarded.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/guarded.clippy)"
    expect: |
      1
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/guarded
  python3 - <<'PY'
  p = "src/main.rs"
  t = open(p).read()
  call = '    println!("{}", dot_dotprod(&a, &b));'
  guarded = (
      '    let d = if std::arch::is_aarch64_feature_detected!("dotprod") {\n'
      "        // SAFETY: this branch is only taken when the processor reports dotprod\n"
      "        unsafe { dot_dotprod(&a, &b) }\n"
      "    } else {\n"
      "        dot_plain(&a, &b)\n"
      "    };\n"
      '    println!("{d}");'
  )
  open(p, "w").write(t.replace(call, guarded))
  PY
  cargo run -q --offline
  cargo clippy -q --offline -- -D warnings
```
