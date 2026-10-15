---
id: profiling
title: "Profiling"
summary: "A profiler says where a program spends its time and its memory, so you change the code that matters. This lesson profiles one log analyzer: cachegrind counts every instruction by function and by source line, `cg_annotate` reads the counts and compares two runs, callgrind adds who called whom, valgrind's DHAT and the `dhat` crate find the code that allocates, and a profile with line tables but full optimization makes all of it point at your source."
minutes: 45
objectives:
  - "Build a profiling profile with optimization and line tables, and explain why profiles come from optimized builds"
  - "Count instructions with cachegrind, read `cg_annotate`'s file:function, function:file and line-by-line sections, and follow inlined code to its own source lines"
  - "Compare two cachegrind runs with `cg_annotate --diff`, to measure a fix"
  - "Find callers and call counts with callgrind and `callgrind_annotate --tree=caller`, and recognize inclusive costs that can't be right"
  - "Find the code that allocates with valgrind's DHAT and with the `dhat` crate behind a Cargo feature, and read its JSON output"
sources:
  - title: "The Rust Performance Book: Profiling"
    url: https://nnethercote.github.io/perf-book/profiling.html
  - title: "Valgrind User Manual: Cachegrind"
    url: https://valgrind.org/docs/manual/cg-manual.html
  - title: "Valgrind User Manual: Callgrind"
    url: https://valgrind.org/docs/manual/cl-manual.html
  - title: "Valgrind User Manual: DHAT"
    url: https://valgrind.org/docs/manual/dh-manual.html
  - title: "The dhat crate documentation"
    url: https://docs.rs/dhat/latest/dhat/
resources:
  - title: "samply"
    url: https://github.com/mstange/samply
    kind: tool
    note: "A sampling profiler for macOS, Linux and Windows that opens its results in the Firefox Profiler: real time instead of counted instructions."
  - title: "KCachegrind"
    url: https://kcachegrind.github.io/html/Home.html
    kind: tool
    note: "A graphical viewer for callgrind and cachegrind files: call graphs, callers and callees, and costs per source line."
  - title: "DHAT's online viewer"
    url: https://nnethercote.github.io/dh_view/dh_view.html
    kind: tool
    note: "The DHAT viewer as a web page: load a `dhat-heap.json` or `dhat.out` file and browse its program points as a tree."
---
## Find the hot code first

The Rust Performance Book: "When optimizing a program, you also need a way to determine which parts of the program are “hot” (executed frequently enough to affect runtime) and worth modifying. This is best done via profiling." A benchmark says how long something takes. A profiler says where that time goes: which functions, which lines, which allocations. Without one, it's easy to speed up code that was never slow.

The book lists many profilers. This lesson uses three tools from Valgrind, which the sandbox has, and one crate:

- Cachegrind and Callgrind "give global, per-function, and per-source-line instruction counts". Cachegrind counts instructions per function and per line, and Callgrind adds which function called which, and how many times.
- DHAT "is good for finding which parts of the code are causing a lot of allocations, and for giving insight into peak memory usage."
- The `dhat` crate does the same job from inside the program: "a little less powerful and requires minor changes to your Rust program, but works on all platforms."

The Valgrind tools run the program on a simulated CPU, so they need no changes to the program and give the same counts on every run, but they make it many times slower. Sampling profilers such as perf and samply, in the resources, measure real time instead, with little slowdown.

## A log analyzer to profile

`~/lab/logstats` makes up an access log and computes three statistics from it: requests per path, the number of distinct clients, and requests per status code:

```console runnable
$ cargo new logstats
    Creating binary (application) `logstats` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
//! Statistics from an access log: requests per path, distinct clients and status codes.

use std::collections::HashMap;
use std::env;

const PATHS: [&str; 6] = [
    "/",
    "/login",
    "/api/items",
    "/api/items/search",
    "/static/app.js",
    "/health",
];
const STATUSES: [u16; 4] = [200, 200, 304, 404];

/// `n` log lines, `CLIENT METHOD PATH STATUS BYTES`, from a xorshift sequence: the same every run.
fn log_lines(n: usize) -> Vec<String> {
    let mut x: u64 = 0x2545_f491_4f6c_dd1d;
    let mut lines = Vec::new();
    for _ in 0..n {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        let client = format!("10.0.{}.{}", x % 16, (x >> 8) % 64);
        let path = PATHS[(x >> 16) as usize % PATHS.len()];
        let status = STATUSES[(x >> 24) as usize % STATUSES.len()];
        lines.push(format!("{client} GET {path} {status} {}", (x >> 32) % 4096));
    }
    lines
}

struct Stats {
    per_path: HashMap<String, usize>,
    clients: Vec<String>,
    per_status: HashMap<u16, usize>,
}

fn analyze(lines: &[String]) -> Stats {
    let mut stats = Stats {
        per_path: HashMap::new(),
        clients: Vec::new(),
        per_status: HashMap::new(),
    };
    for line in lines {
        let fields: Vec<&str> = line.split(' ').collect();
        let (client, path, status) = (fields[0], fields[2], fields[3]);
        *stats.per_path.entry(path.to_string()).or_insert(0) += 1;
        if !stats.clients.contains(&client.to_string()) {
            stats.clients.push(client.to_string());
        }
        let status: u16 = status.parse().expect("the status is a number");
        *stats.per_status.entry(status).or_insert(0) += 1;
    }
    stats
}

fn main() {
    let n = env::args()
        .nth(1)
        .map(|a| a.parse().expect("the line count must be a number"))
        .unwrap_or(100_000);
    let lines = log_lines(n);
    let stats = analyze(&lines);
    let mut paths: Vec<_> = stats.per_path.into_iter().collect();
    paths.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
    let mut statuses: Vec<_> = stats.per_status.into_iter().collect();
    statuses.sort();
    println!("{} lines, {} clients", lines.len(), stats.clients.len());
    for (path, count) in paths.iter().take(3) {
        println!("{path} {count}");
    }
    for (status, count) in statuses {
        println!("status {status}: {count}");
    }
}
$ printf '\n[profile.profiling]\ninherits = "release"\ndebug = "line-tables-only"\n' >> Cargo.toml && tail -n 4 Cargo.toml

[profile.profiling]
inherits = "release"
debug = "line-tables-only"
$ cargo build -q --profile profiling && ./target/profiling/logstats
100000 lines, 1024 clients
/static/app.js 16927
/ 16797
/health 16693
status 200: 50225
status 304: 24876
status 404: 24899
```

- `log_lines(n)` builds `n` lines in the format `CLIENT METHOD PATH STATUS BYTES`, such as `10.0.3.17 GET /health 200 1834`. It uses xorshift, the pseudo-random sequence from the last lesson, so every run sees the same log.
  - `client` is one of 1,024 addresses: `x % 16` gives 16 values for the third number, `(x >> 8) % 64` gives 64 for the fourth.
  - `path` comes from 6 paths, and `status` from 4 entries, where 200 is in twice, so it comes up half the time.
- `analyze` goes through the lines once:
  - `line.split(' ').collect()` splits each line into a `Vec<&str>` of its five fields. `fields[0]`, `fields[2]` and `fields[3]` are the client, the path and the status.
  - `per_path.entry(path.to_string()).or_insert(0) += 1` counts the path. [[collections]] covered `entry`.
  - `clients` is a `Vec<String>`. `contains` checks whether the client is in it already, and `push` adds it if not, so the `Vec` ends up holding each client once.
  - The status becomes a `u16` with `parse`, and is counted in a `HashMap<u16, usize>`.
- `main` takes the line count from the first argument, 100,000 when there's none. It sorts the paths by count, highest first, and by name when counts are equal, and the statuses by code, so the output doesn't depend on the order of the `HashMap`s.
- The `printf` appends a profile named `profiling` to `Cargo.toml`. The last lesson built the same profile: `inherits = "release"` gives it every optimization of a release build, and `debug = "line-tables-only"` adds line tables, the part of the debug info that maps each machine instruction back to a file and a line, including the lines of functions inlined into others. It doesn't add the information about variables and types that a debugger uses.
- The run: 100,000 lines, 1,024 clients, `/static/app.js` requested 16,927 times, and `status 200` 50,225 times, about half.

Why profile an optimized build, and why line tables? The Cachegrind manual: "you probably do want to turn optimisation on, since you should profile your program as it will be normally run." A dev build spends its time in other places, such as the overflow checks and unoptimized iterators the last lesson measured, so its profile would point at the wrong code. And without line tables, a profiler only has the function names from the symbol table, with no file or line. The Performance Book suggests `debug = "line-tables-only"` in `[profile.release]` itself. A separate profile does the same without changing the binaries you ship.

## Cachegrind: every instruction, counted

`valgrind --tool=cachegrind` runs a program and counts the instructions it executes:

```console runnable
$ valgrind --tool=cachegrind --cachegrind-out-file=cg.out target/profiling/logstats
==41625== Cachegrind, a high-precision tracing profiler
==41625== Copyright (C) 2002-2024, and GNU GPL'd, by Nicholas Nethercote et al.
==41625== Using Valgrind-3.26.0 and LibVEX; rerun with -h for copyright info
==41625== Command: target/profiling/logstats
==41625== 
100000 lines, 1024 clients
/static/app.js 16927
/ 16797
/health 16693
status 200: 50225
status 304: 24876
status 404: 24899
==41625== 
==41625== I refs:        1,415,667,290
```

- `--cachegrind-out-file=cg.out` names the output file. The default is `cachegrind.out.<pid>`, a new name on every run.
- The `==41625==` prefix is the process ID. Valgrind writes its own lines to stderr, so they don't mix with the program's output on stdout.
- The program's output is the same as before: Cachegrind changes the speed, not the result.
- `I refs: 1,415,667,290` is the total. `I refs` is short for instruction cache references, which, the manual says, "is equivalent to" instructions executed. 1.4 billion instructions for 100,000 lines is 14,000 per line, which is a lot for splitting a line into five fields and counting three of them.
- In Valgrind 3.26, Cachegrind simulates no caches unless asked: `--cache-sim=yes` adds cache misses and `--branch-sim=yes` mispredicted branches. Instruction counts alone are enough to find this program's problem.

## cg_annotate: the summary

`cg.out` is a text file meant for `cg_annotate`, which turns it into a report. The report is long, so it goes to a file first:

```console runnable
$ cg_annotate cg.out > cg.txt && head -n 60 cg.txt
--------------------------------------------------------------------------------
-- Metadata
--------------------------------------------------------------------------------
Invocation:       /usr/bin/cg_annotate cg.out
Command:          target/profiling/logstats
Events recorded:  Ir
Events shown:     Ir
Event sort order: Ir
Threshold:        0.1%
Annotation:       on

--------------------------------------------------------------------------------
-- Summary
--------------------------------------------------------------------------------
Ir____________________ 

1,415,667,290 (100.0%)  PROGRAM TOTALS

--------------------------------------------------------------------------------
-- File:function summary
--------------------------------------------------------------------------------
  Ir________________________  file:function

< 464,185,441 (32.8%, 32.8%)  ./string/../sysdeps/aarch64/memcmp.S:bcmp

< 172,506,626 (12.2%, 45.0%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/cmp.rs:
  172,506,556 (12.2%)           logstats::main

< 162,908,040 (11.5%, 56.5%)  ./malloc/./malloc/malloc.c:
   28,611,367  (2.0%)           _int_malloc
   24,049,925  (1.7%)           free
   20,605,819  (1.5%)           realloc
   18,850,744  (1.3%)           malloc
   14,516,194  (1.0%)           _int_realloc
   13,847,913  (1.0%)           _int_free_merge_chunk
   11,699,417  (0.8%)           _int_free_create_chunk
    9,192,761  (0.6%)           _int_free_maybe_trim
    8,561,876  (0.6%)           _int_free_chunk
    7,358,255  (0.5%)           unlink_chunk.isra.0
    3,912,245  (0.3%)           __libc_malloc2
    1,602,641  (0.1%)           systrim.constprop.0

< 148,397,460 (10.5%, 67.0%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/iter/macros.rs:logstats::main

< 105,179,357  (7.4%, 74.4%)  ???:
  103,351,618  (7.3%)           ???

< 101,878,133  (7.2%, 81.6%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/non_null.rs:logstats::main

<  57,501,176  (4.1%, 85.7%)  /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/fmt/mod.rs:
   17,600,484  (1.2%)           <core::fmt::Formatter>::pad_integral
   14,600,444  (1.0%)           core::fmt::write
   14,100,000  (1.0%)           alloc::fmt::format::format_inner
    6,400,176  (0.5%)           <core::fmt::Formatter>::pad_integral::write_prefix
    3,800,057  (0.3%)           <core::fmt::Formatter>::pad

<  24,626,666  (1.7%, 87.4%)  ./string/../sysdeps/aarch64/multiarch/../memcpy.S:
   24,626,113  (1.7%)           __GI_memcpy

<  16,532,072  (1.2%, 88.6%)  /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/alloc/src/raw_vec/mod.rs:
```

- **Metadata:** the command that ran, `Events recorded: Ir`, which is instructions, and `Threshold: 0.1%`: entries smaller than 0.1% of the total are left out.
- **Summary:** `PROGRAM TOTALS`, the same 1,415,667,290.
- **File:function summary:** instructions grouped by source file, then by function inside each file. Each entry starts with `<`. Two percentages: the entry's share of the total, then the running total of all entries so far. When a file has one function, the two are on one line, `file:function`.
  - First, at 32.8%, `bcmp` in glibc's `memcmp.S`: the C library's function for checking whether two blocks of memory are equal. Something compares bytes a lot.
  - Second, at 12.2%, `core/src/slice/cmp.rs`, in the function `logstats::main`. That file is the standard library's code for comparing slices. Its path is the copy of the standard library's source in `~/.rustup`, which the toolchain installs as the `rust-src` component.
  - `malloc.c`, at 11.5%: the C library's allocator, under every `String` and `Vec` in the program. `_int_malloc`, `free`, `realloc` and `malloc` are its functions.
  - `slice/iter/macros.rs` at 10.5% and `ptr/non_null.rs` at 7.2%, again inside `logstats::main`: slice iterators and pointer arithmetic.
  - `???` at 7.3%: instructions with no file and no function. The manual: "The name ??? is used if the file name and/or function name could not be determined from debugging information." A later section finds what they are.
  - `fmt/mod.rs` at 4.1%, with `pad_integral` and `format_inner`: the formatting behind `format!`. This path starts with `/rustc/b940084d…`, the folder on the machine that built the standard library. Code that comes precompiled in the standard library carries those paths, and code compiled into your crate, such as generic and inlined functions, carries the `~/.rustup` ones. `/rustc` doesn't exist in the sandbox, so `cg_annotate` can't show the lines of the precompiled code: further down the report, those files say "Unannotated because one or more of these original files are unreadable".

Where's `analyze`, and where's `log_lines`? Neither appears. The optimizer inlined both into `main`: their code is part of `main`'s machine code, so it's counted under `main`.

## function:file: one function, many files

The next section of the report groups the other way, by function first:

```console runnable
$ sed -n '/^-- Function:file summary/,/^> .*bcmp/p' cg.txt
-- Function:file summary
--------------------------------------------------------------------------------
  Ir________________________  function:file

> 468,374,503 (33.1%, 33.1%)  logstats::main:
  172,506,556 (12.2%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/cmp.rs
  148,397,460 (10.5%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/iter/macros.rs
  101,878,133  (7.2%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/non_null.rs
    8,760,768  (0.6%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/memchr.rs
    5,100,126  (0.4%)           /home/learner/lab/logstats/src/main.rs
    3,600,000  (0.3%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/str/pattern.rs
    3,400,004  (0.2%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/num/mod.rs
    3,107,259  (0.2%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs
    2,908,230  (0.2%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs
    2,905,132  (0.2%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/alloc.rs
    2,407,282  (0.2%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/mod.rs
    1,700,034  (0.1%)           /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/num/uint_macros.rs

> 464,185,441 (32.8%, 65.9%)  bcmp:./string/../sysdeps/aarch64/memcmp.S
```

- The entries start with `>`. `logstats::main` is 468,374,503 instructions, 33.1% of the run, and they come from 12 files.
- Only 5,100,126 of them, 0.4%, come from `main.rs` itself. The rest is standard library code inlined into `main`: 172 million from `cmp.rs`, 148 million from `macros.rs`, 101 million from `non_null.rs`.
- The manual explains why this section exists: "The answer is inlining." A Rust function compiled with optimizations is mostly other functions' code: iterators, comparisons, `Vec` methods, each inlined from its own file. Grouped by file, `main`'s cost is spread across a dozen entries. Grouped by function, it's one entry, and the files under it say what kind of code it was.
- Together with `bcmp`, the next entry, two thirds of the program is comparing things.

## Line by line

After the summaries, `cg_annotate` prints each source file it can read, with a count on every line. This is `analyze`, from the annotated `main.rs`:

```console runnable
$ sed -n '/Annotated source file: .*src\/main.rs/,$p' cg.txt | grep -A 17 'fn analyze'
        .         fn analyze(lines: &[String]) -> Stats {
  300,018 (0.0%)      let mut stats = Stats {
        .                 per_path: HashMap::new(),
        .                 clients: Vec::new(),
        .                 per_status: HashMap::new(),
        .             };
        .             for line in lines {
        .                 let fields: Vec<&str> = line.split(' ').collect();
  200,000 (0.0%)          let (client, path, status) = (fields[0], fields[2], fields[3]);
  600,000 (0.0%)          *stats.per_path.entry(path.to_string()).or_insert(0) += 1;
        .                 if !stats.clients.contains(&client.to_string()) {
        .                     stats.clients.push(client.to_string());
        .                 }
        .                 let status: u16 = status.parse().expect("the status is a number");
  300,000 (0.0%)          *stats.per_status.entry(status).or_insert(0) += 1;
        .             }
       10 (0.0%)      stats
        .         }
$ cg_annotate --context=0 cg.out > cg0.txt && sed -n '/Annotated source file: .*core\/src\/slice\/cmp.rs/,/^-- Annotated source file: .*core\/src\/slice\/iter/p' cg0.txt
-- Annotated source file: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/cmp.rs
--------------------------------------------------------------------------------
Ir________________ 

-- line 21 ----------------------------------------
102,176,067 (7.2%)          if len == other.len() {
-- line 21 ----------------------------------------
-- line 157 ----------------------------------------
 70,030,492 (4.9%)              compare_bytes(lhs as _, rhs as _, size) == 0
-- line 157 ----------------------------------------
-- line 331 ----------------------------------------
         20 (0.0%)          let len = if left.len() < right.len() { left.len() } else { right.len() };
-- line 331 ----------------------------------------
-- line 339 ----------------------------------------
         30 (0.0%)          let mut order = unsafe { compare_bytes(left, right, len) as isize };
-- line 339 ----------------------------------------
-- line 340 ----------------------------------------
         20 (0.0%)          if order == 0 {
-- line 340 ----------------------------------------
-- line 390 ----------------------------------------
    299,997 (0.0%)          x.iter().any(|y| *y == *self)
-- line 390 ----------------------------------------

--------------------------------------------------------------------------------
-- Annotated source file: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/iter/macros.rs
$ sed -n '/Annotated source file: .*core\/src\/slice\/iter\/macros.rs/,/^-- Annotated source file/p' cg0.txt
-- Annotated source file: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/iter/macros.rs
--------------------------------------------------------------------------------
Ir_______________ 

   100,008 (0.0%)  <unknown (line 0)>

-- line 180 ----------------------------------------
51,139,072 (3.6%)                          if ptr == crate::intrinsics::transmute::<$ptr, NonNull<T>>(end_or_len) {
-- line 180 ----------------------------------------
-- line 327 ----------------------------------------
97,158,380 (6.9%)                      if f(x) {
-- line 327 ----------------------------------------

--------------------------------------------------------------------------------
-- Annotated source file: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/memchr.rs
```

- In `main.rs`, `fn analyze` and the closing `}` have no count, just a `.`. The manual: if a function "is inlined, it will not have event counts on those lines". `analyze` was inlined, as the summaries showed.
- The `contains` line has no count either, nor does the `split` and `collect` line. The manual: "If a function f is always inlined, in the file:function and function:file sections counts will be attributed to the functions it is inlined into, rather than itself. However, if you look at the line-by-line annotations for f you'll see the counts that belong to f." So the cost of `contains` is on the lines of the code that `contains` is made of, in the standard library's files.
- `--context=0` prints only the lines that have counts. The default, 8, prints 8 lines around each, which makes a long report for big files.
- `cmp.rs`, the slice comparison:
  - Line 390, `x.iter().any(|y| *y == *self)`, is the body of `contains` for a slice: go through the elements, and stop at the first that's equal. Its count, 299,997, is small: it runs once per call.
  - Line 21, `if len == other.len()`, is the start of `==` for slices, and `String`'s `==` compares its bytes as slices: two slices of different lengths aren't equal, with no need to look at the bytes. 102,176,067 instructions.
  - Line 157, `compare_bytes(lhs as _, rhs as _, size) == 0`, runs when the lengths are equal, and calls the C library to compare the bytes. That's the call to `bcmp`, at the top of the summary.
- `macros.rs`, the slice iterator:
  - Line 327, `if f(x)`, is inside `any`: it calls the closure, the `==`, for each element. 97,158,380.
  - Line 180 checks whether the iterator reached the end of the slice, once per element: 51,139,072.

The picture: for each line, `contains` walks through `clients` from the start and compares the client with every address in it. Once all 1,024 addresses are in, finding one takes 512 comparisons on average, and 100,000 lines times about 500 is about 50 million, close to the count at line 180, the end check. Addresses are 8 to 10 characters long, `10.0.3.17` or `10.0.12.40`, so many of the pairs have the same length, and each of those calls `bcmp`. The code looked like one line, `if !stats.clients.contains(…)`, and it's two thirds of the work: a linear search, inside a loop over every line.

## The `???` entry

7.3% of the instructions had no file and no function. `objdump -d` disassembles the binary, and the `bcmp` entry in it explains them:

```console runnable
$ objdump -d target/profiling/logstats | grep -A 4 '<bcmp@plt>:'
00000000000045c0 <bcmp@plt>:
    45c0:	f0000350 	adrp	x16, 6f000 <anon.24303640ffcd184e3fc3933fa606eaf5.2.llvm.5810182860857992191+0x13a8>
    45c4:	f946f211 	ldr	x17, [x16, #3552]
    45c8:	91378210 	add	x16, x16, #0xde0
    45cc:	d61f0220 	br	x17
```

- `bcmp@plt` is in `logstats` itself, at address `0x45c0`, and it's 4 instructions long. `bcmp` lives in the C library, `libc.so.6`, which is loaded when the program starts, at an address nobody knows when the binary is linked. So every call to it goes through a stub in the program's PLT, the procedure linkage table:
  - `adrp` and `ldr` load the address of the real `bcmp` from the GOT, the global offset table, where the dynamic loader wrote it when it loaded the library.
  - `add` computes the table entry's address into `x16`, and `br x17` jumps to `bcmp`.
- Every call from the program into the C library goes through a stub like this one: `malloc`, `free` and `memcpy` too. The stubs have no line in any source file and no symbol in the symbol table, so cachegrind reports their instructions as `???`.
- 103 million instructions in `???`, at 4 per call, is about 25 million calls through stubs. The fix below removes 93 million of them, at the same time as it removes the calls to `bcmp`: most of those calls were `bcmp`'s.

## Callgrind: who calls whom, and how often

Cachegrind's counts are flat: each instruction is counted in the function it's in. Callgrind counts the same instructions, and also records every call: from which function, to which, how many times. It's much slower than cachegrind on this program, and slower the longer the program runs: 5,000 lines took about 5 seconds, and 10,000 about half a minute. So it gets 5,000 lines:

```console runnable
$ valgrind --tool=callgrind --separate-recs=1 --callgrind-out-file=cl.out target/profiling/logstats 5000 2>&1 | tail -n 1
==41649== I   refs:      67,047,069
$ callgrind_annotate cl.out > cl.txt && sed -n '/^Ir  *file:function/,$p' cl.txt | head -n 8
Ir                   file:function
--------------------------------------------------------------------------------
23,049,179 (34.38%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/cmp.rs:logstats::main
20,756,015 (30.96%)  ./string/../sysdeps/aarch64/memcmp.S:bcmp [/usr/lib/aarch64-linux-gnu/libc.so.6]
 2,181,079 ( 3.25%)  ./malloc/./malloc/malloc.c:_int_malloc [/usr/lib/aarch64-linux-gnu/libc.so.6]
 1,564,448 ( 2.33%)  ./malloc/./malloc/malloc.c:free [/usr/lib/aarch64-linux-gnu/libc.so.6]
 1,282,955 ( 1.91%)  ./string/../sysdeps/aarch64/multiarch/../memcpy.S:__GI_memcpy [/usr/lib/aarch64-linux-gnu/libc.so.6]
 1,075,048 ( 1.60%)  ./malloc/./malloc/malloc.c:_int_free_merge_chunk [/usr/lib/aarch64-linux-gnu/libc.so.6]
$ callgrind_annotate --tree=caller cl.out > cl-callers.txt && grep -B 3 '\* .*:bcmp ' cl-callers.txt
20,755,848 (30.96%)  < /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/cmp.rs:logstats::main (1,037,851x)
 9,325,629 (13.91%)  < ./string/../sysdeps/aarch64/memcmp.S:bcmp (1,036,181x) [/usr/lib/aarch64-linux-gnu/libc.so.6]
       167 ( 0.00%)  < /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/cmp.rs:core::slice::sort::shared::smallsort::insertion_sort_shift_left::<(alloc::string::String, usize), <[(alloc::string::String, usize)]>::sort_by<logstats::main::{closure#1}>::{closure#0}> (9x)
20,756,015 (30.96%)  *  ./string/../sysdeps/aarch64/memcmp.S:bcmp [/usr/lib/aarch64-linux-gnu/libc.so.6]
```

- `--callgrind-out-file` names the output, as with cachegrind. `--separate-recs=1` is explained below.
- `tail -n 1` keeps the last line: `I refs: 67,047,069` for 5,000 lines.
- `callgrind_annotate` without options gives the same flat list as cachegrind: the slice comparison in `main` first, 34.38%, then `bcmp`, 30.96%.
- `--tree=caller` adds, above each function, the functions that called it, marked `<`, with the instructions spent in those calls and the number of calls. The function itself is the line marked `*`. `grep -B 3` prints the 3 lines before the `bcmp` line:
  - `cmp.rs:logstats::main (1,037,851x)`: `main` called `bcmp` 1,037,851 times. For 5,000 lines, each compared with up to 1,024 addresses, and only the pairs of equal length get to `bcmp`, a million is believable. Inside `main`, the call came from code in `cmp.rs`: callgrind names a caller by its function and by the file of the instruction that made the call.
  - `bcmp (1,036,181x)` says `bcmp` called itself a million times. That can't be right: `bcmp` is a short routine written in assembly, `memcmp.S`, and it calls nothing. On this machine, callgrind loses track of some returns and records calls that never happened.
- Without `--separate-recs=1`, the report splits functions into entries such as `bcmp'2`. The manual explains the names: callgrind can count each level of recursion separately, and then "you will see the recursion levels" of a function `func` "as the different functions with names" `func`, `func'2`, `func'3` and so on. Its default is 2 levels. This program has no recursion, but the made-up self-calls look like recursion, so the option keeps each function in one entry.

## Inclusive costs that can't be right

Callgrind's manual on inclusive costs: "the cost of each function includes the costs of all functions it called, directly or indirectly", and "the inclusive cost of main should be almost 100 percent of the total program cost". `--inclusive=yes` sorts by inclusive cost:

```console runnable
$ callgrind_annotate --inclusive=yes cl.out > cl-inclusive.txt && sed -n '/^Ir  *file:function/,$p' cl-inclusive.txt | head -n 6
Ir                        file:function
--------------------------------------------------------------------------------
606,946,880,066 (905254.9%)  /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/alloc/src/fmt.rs:alloc::fmt::format::format_inner [/home/learner/lab/logstats/target/profiling/logstats]
303,475,112,663 (452629.9%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/fmt.rs:logstats::main
303,471,812,403 (452625.0%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/fmt.rs:alloc::fmt::format::format_inner
303,462,927,024 (452611.8%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cmp.rs:logstats::main [/home/learner/lab/logstats/target/profiling/logstats]
```

- `format_inner` at 905254.9% and `main` at 452629.9%: thousands of times the whole program. These numbers are nonsense.
- The manual warns about this: "callgrind_annotate does not do any cycle detection at all. For program executions with function recursion, it e.g. can print nonsense inclusive costs way above 100%." The call graph callgrind recorded has cycles, such as `bcmp` calling itself, and `callgrind_annotate` adds the costs around them over and over.
- What still holds: the flat costs, which match cachegrind's, and the call counts, which match what the program does. A profile is a measurement, and measurements get checked against what you know: `main` can't cost more than the whole program, and `bcmp` can't call itself.

The lesson for using callgrind: read the call counts and the callers, and check the inclusive costs against 100% before believing them. KCachegrind, in the resources, does detect cycles.

## The fix, measured

`HashSet` from [[collections]] answers whether a client is in the set without going through every element: it hashes the client and looks in one place. Four changes to `main.rs`:

```console runnable
$ grep -n 'HashSet\|clients' src/main.rs
1://! Statistics from an access log: requests per path, distinct clients and status codes.
3:use std::collections::{HashMap, HashSet};
34:    clients: HashSet<String>,
41:        clients: HashSet::new(),
48:        if !stats.clients.contains(client) {
49:            stats.clients.insert(client.to_string());
68:    println!("{} lines, {} clients", lines.len(), stats.clients.len());
$ cargo build -q --profile profiling && valgrind --tool=cachegrind --cachegrind-out-file=cg2.out target/profiling/logstats
==41704== Cachegrind, a high-precision tracing profiler
==41704== Copyright (C) 2002-2024, and GNU GPL'd, by Nicholas Nethercote et al.
==41704== Using Valgrind-3.26.0 and LibVEX; rerun with -h for copyright info
==41704== Command: target/profiling/logstats
==41704== 
100000 lines, 1024 clients
/static/app.js 16927
/ 16797
/health 16693
status 200: 50225
status 304: 24876
status 404: 24899
==41704== 
==41704== I refs:        446,334,477
$ cg_annotate --diff cg.out cg2.out > diff.txt && sed -n '/^-- Summary/,/^< .*hash\/sip.rs/p' diff.txt
-- Summary
--------------------------------------------------------------------------------
Ir___________________ 

-969,332,813 (100.0%)  PROGRAM TOTALS

--------------------------------------------------------------------------------
-- File:function summary
--------------------------------------------------------------------------------
  Ir__________________________  file:function

< -460,221,251 (47.5%,  47.5%)  ./string/../sysdeps/aarch64/memcmp.S:bcmp

< -171,407,858 (17.7%,  65.2%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/cmp.rs:
  -171,407,893 (17.7%)            logstats::main

< -148,197,445 (15.3%,  80.4%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/iter/macros.rs:logstats::main

< -101,678,128 (10.5%,  90.9%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ptr/non_null.rs:logstats::main

<  -93,544,149  (9.7%, 100.6%)  ???:
   -93,244,168  (9.6%)            ???

<   10,480,615 (-1.1%,  99.5%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/hash/sip.rs:
```

- Line 3 imports `HashSet`, line 34 makes `clients` a `HashSet<String>`, and line 41 creates an empty one.
- Line 48, `contains(client)`, takes the `&str` as it is: a `HashSet<String>` can be searched with a `&str`, because `String` implements `Borrow<str>`, and a `String` and the `&str` with the same text hash the same. The old line, `contains(&client.to_string())`, built a new `String` for every line just to search for it.
- Line 49 uses `insert`, the `HashSet` version of `push`.
- The output is the same, and cachegrind counts 446,334,477 instructions, against 1,415,667,290: 68% fewer.
- `cg_annotate --diff cg.out cg2.out` subtracts the first file from the second, function by function. `sed` prints the report from the summary down to the `sip.rs` entry:
  - `PROGRAM TOTALS`: -969,332,813, the instructions saved.
  - `bcmp` -460,221,251, `cmp.rs` -171,407,858, `macros.rs` -148,197,445, `non_null.rs` -101,678,128: the search, gone.
  - `???` -93,544,149: the PLT stubs, gone with the `bcmp` calls.
  - `sip.rs`, +10,480,615: the new cost. SipHash is the hash function of the standard library's `HashMap` and `HashSet`, and the set hashes each client once per line. 10 million new instructions saved almost a billion.

That's the loop profiling is for: measure, change the hot code, and measure again with the same tool and the same input. The diff shows what the change removed and what it added. The remaining 446 million are mostly allocation and formatting, and the next tool looks at those.

## DHAT: where the heap goes

`valgrind --tool=dhat` runs the program and records every heap allocation: where it was made, how big it was, how long it lived, how much of it was read and written. On the fixed program:

```console runnable
$ valgrind --tool=dhat --dhat-out-file=dh.out target/profiling/logstats
==41711== DHAT, a dynamic heap analysis tool
==41711== Copyright (C) 2010-2024, and GNU GPL'd, by Mozilla Foundation et al.
==41711== Using Valgrind-3.26.0 and LibVEX; rerun with -h for copyright info
==41711== Command: target/profiling/logstats
==41711== 
100000 lines, 1024 clients
/static/app.js 16927
/ 16797
/health 16693
status 200: 50225
status 304: 24876
status 404: 24899
==41711== 
==41711== Total:     35,940,774 bytes in 725,444 blocks
==41711== At t-gmax: 7,801,611 bytes in 100,911 blocks
==41711== At t-end:  548 bytes in 2 blocks
==41711== Reads:     42,416,393 bytes
==41711== Writes:    30,339,853 bytes
==41711== 
==41711== To view the resulting profile, open
==41711==   file:///usr/libexec/valgrind/dh_view.html
==41711== in a web browser, click on "Load...", and then select the file
==41711==   /home/learner/lab/logstats/dh.out
==41711== The text at the bottom explains the abbreviations used in the output.
$ cat dhtop.py
"""dhtop.py FILE [N]: the N program points (default 3) that allocated the most blocks, from a DHAT
JSON file, with each one's frames from this program's own source."""
import json
import sys

data = json.load(open(sys.argv[1]))
top = int(sys.argv[2]) if len(sys.argv) > 2 else 3
frames = data["ftbl"]
points = sorted(data["pps"], key=lambda pp: pp["tbk"], reverse=True)
print(f'{sum(pp["tbk"] for pp in data["pps"]):,} blocks, {sum(pp["tb"] for pp in data["pps"]):,} bytes in all')
for pp in points[:top]:
    print(f'{pp["tbk"]:,} blocks, {pp["tb"]:,} bytes:')
    for f in pp["fs"]:
        if "main.rs:" in frames[f]:
            print("   ", frames[f].split(": ", 1)[-1])
$ python3 dhtop.py dh.out
725,444 blocks, 35,940,774 bytes in all
324,377 blocks, 8,217,160 bytes:
    log_lines (main.rs:27)
    logstats::main (main.rs:62)
200,000 blocks, 19,200,000 bytes:
    analyze (main.rs:45)
    logstats::main (main.rs:63)
100,000 blocks, 1,200,000 bytes:
    log_lines (main.rs:24)
    logstats::main (main.rs:62)
```

- `Total: 35,940,774 bytes in 725,444 blocks`: every allocation of the run. A block is one allocation. 725,444 is more than 7 per log line.
- `At t-gmax: 7,801,611 bytes in 100,911 blocks`. The manual: "the time when the heap size reached its global maximum (as measured in bytes)". That's the peak, here with the 100,000 lines all in memory.
- `At t-end: 548 bytes in 2 blocks`: "how many blocks and bytes were not explicitly freed" when the program ended.
- `Reads` and `Writes`: bytes read from and written to heap blocks.
- The output file, `dh.out` here, is JSON. DHAT's viewer is a web page, `dh_view.html`, that loads it: the message gives its path in the Valgrind install, and the resources have an online copy.

Being JSON, the file can also be read with a short script. `dhtop.py` prints the program points that allocated the most blocks:

- `data["pps"]` is the list of program points: one per distinct backtrace that allocated. `data["ftbl"]` is the frame table: each backtrace, in `fs`, is a list of indexes into it.
- `tbk` is a point's total blocks and `tb` its total bytes. `sorted(…, key=lambda pp: pp["tbk"], reverse=True)` puts the most blocks first.
- For each of the top points, it prints the frames that are in `main.rs`, the program's own source, with the text after `: `, which drops the address.

What it found:

- 324,377 blocks at `log_lines`, `main.rs:27`, the line `lines.push(format!("{client} GET {path} {status} {}", …))`. That's more than 3 per line, for two reasons:
  - This `format!` starts with an empty `String`: the standard library guesses a capacity from the format string's text, and its source says "If the format string starts with a placeholder, don't preallocate anything". As the pieces are written, the `String` grows, with `realloc`, one to three times, depending on the line's length.
  - The DHAT manual on `realloc`: "Imagine a malloc(100) call followed by a realloc(200) call. This combination is considered to add two to the total block count", and both are counted at the first call's program point. The growing `lines` vector counts here too.
- 200,000 blocks, 19,200,000 bytes, at `analyze`, `main.rs:45`, the `collect` into `Vec<&str>`. Two per line, 192 bytes per line: `collect` starts the vector with room for 4 `&str`, 4 times 16 bytes, and the fifth field makes it grow to 8, 128 bytes. 64 plus 128 is 192.
- 100,000 blocks, 1,200,000 bytes at `main.rs:24`, the client's `format!`: one block of 12 bytes per line. That format string starts with text, so the guess is twice the length of its text pieces, `10.0.` and `.`: 12 bytes, enough for any of the addresses, so the `String` never grows.
- The second frame of each, `logstats::main (main.rs:62)` or `63`, is the line in `main` that called `log_lines` or `analyze`. They were inlined, but the line tables keep the record of which code came from which function, and DHAT reads it.

## The dhat crate

The `dhat` crate does this from inside the program, on any platform. Its documentation: "In your Cargo.toml file, as well as specifying dhat as a dependency, you should (a) enable source line debug info, and (b) create a feature or two that lets you easily switch profiling on and off". The profiling profile already has the line tables:

```console runnable
$ cargo add -q dhat && printf '\n[features]\ndhat-heap = []\n' >> Cargo.toml && sed -n '/^\[dependencies\]/,$p' Cargo.toml
[dependencies]
dhat = "0.3.3"

[profile.profiling]
inherits = "release"
debug = "line-tables-only"

[features]
dhat-heap = []
$ sed -n '1,9p;/^fn main/,/^$/p' src/main.rs
//! Statistics from an access log: requests per path, distinct clients and status codes.

use std::collections::{HashMap, HashSet};
use std::env;

#[cfg(feature = "dhat-heap")]
#[global_allocator]
static ALLOC: dhat::Alloc = dhat::Alloc;

fn main() {
    #[cfg(feature = "dhat-heap")]
    let _profiler = dhat::Profiler::new_heap();

$ cargo run -q --profile profiling --features dhat-heap
100000 lines, 1024 clients
/static/app.js 16927
/ 16797
/health 16693
status 200: 50225
status 304: 24876
status 404: 24899
dhat: Total:     35,938,154 bytes in 725,435 blocks
dhat: At t-gmax: 7,801,063 bytes in 100,909 blocks
dhat: At t-end:  1,024 bytes in 1 blocks
dhat: The data has been saved to dhat-heap.json, and is viewable with dhat/dh_view.html
$ python3 dhtop.py dhat-heap.json 4
725,435 blocks, 35,938,154 bytes in all
324,377 blocks, 8,217,160 bytes:
    log_lines (logstats/src/main.rs:31:20)
    main (logstats/src/main.rs:69:17)
200,000 blocks, 19,200,000 bytes:
    analyze (logstats/src/main.rs:49:49)
    main (logstats/src/main.rs:70:17)
100,000 blocks, 1,200,000 bytes:
    log_lines (logstats/src/main.rs:28:22)
    main (logstats/src/main.rs:69:17)
100,000 blocks, 915,997 bytes:
    analyze (logstats/src/main.rs:51:36)
    main (logstats/src/main.rs:70:17)
$ cat -n src/main.rs | sed -n '24,34p;43,56p'
    24	    for _ in 0..n {
    25	        x ^= x << 13;
    26	        x ^= x >> 7;
    27	        x ^= x << 17;
    28	        let client = format!("10.0.{}.{}", x % 16, (x >> 8) % 64);
    29	        let path = PATHS[(x >> 16) as usize % PATHS.len()];
    30	        let status = STATUSES[(x >> 24) as usize % STATUSES.len()];
    31	        lines.push(format!("{client} GET {path} {status} {}", (x >> 32) % 4096));
    32	    }
    33	    lines
    34	}
    43	    let mut stats = Stats {
    44	        per_path: HashMap::new(),
    45	        clients: HashSet::new(),
    46	        per_status: HashMap::new(),
    47	    };
    48	    for line in lines {
    49	        let fields: Vec<&str> = line.split(' ').collect();
    50	        let (client, path, status) = (fields[0], fields[2], fields[3]);
    51	        *stats.per_path.entry(path.to_string()).or_insert(0) += 1;
    52	        if !stats.clients.contains(client) {
    53	            stats.clients.insert(client.to_string());
    54	        }
    55	        let status: u16 = status.parse().expect("the status is a number");
    56	        *stats.per_status.entry(status).or_insert(0) += 1;
$ cargo run -q --profile profiling 2>&1 | tail -n 2 && ls dhat-heap.json
status 304: 24876
status 404: 24899
dhat-heap.json
```

- `cargo add -q dhat` adds `dhat = "0.3.3"` to `[dependencies]`.
- `[features] dhat-heap = []` declares a Cargo feature that turns on nothing else. [[cargo-in-depth]] covered features. Code marked `#[cfg(feature = "dhat-heap")]` is compiled only when the build has `--features dhat-heap`.
- The three lines after the `use`s:
  - `#[global_allocator]` makes a `static` the allocator for the whole program: every `Box`, `Vec` and `String` allocates through it. `dhat::Alloc` records each allocation, then passes it to the system allocator.
  - With the `cfg` on top, the static exists only with the feature. Without it, the program uses the system allocator as usual.
- The first line of `main`, `let _profiler = dhat::Profiler::new_heap();`, starts recording. "When the Profiler is dropped at the end of main, some basic information will be printed to stderr", and the profile is written to a file. The name matters: `_profiler` is a variable, which lives to the end of `main`. `let _ = …` would drop the profiler at once, at the end of that statement, and record nothing.
- `cargo run -q --profile profiling --features dhat-heap` builds with the feature and runs. After the program's output come the `dhat:` lines, in the same format as valgrind's: 35,938,154 bytes in 725,435 blocks.
  - 9 blocks fewer than DHAT counted: the crate's documentation says "this crate only measures what happens within main. It will miss the small number of allocations that occur before or after main, within the Rust runtime."
  - At t-end, 1,024 bytes in 1 block: the size of the buffer `LineWriter::new` gives stdout, which lives until the process ends.
  - The data is in `dhat-heap.json`, the same JSON format as valgrind's, so `dhtop.py` reads it too.
- `dhtop.py dhat-heap.json 4` prints four points. The line numbers are 4 higher than before, with the 4 lines added above, and each frame has a column now:
  - `main.rs:31:20` is the `format!` that builds each log line, column 20 of line 31. `main.rs:28:22` is the client's `format!`.
  - `main.rs:49:49` is `collect`.
  - The fourth point, 100,000 blocks and 915,997 bytes at `main.rs:51:36`, is `path.to_string()`: `entry` needs a `String` key, so every line makes one, even though there are only 6 paths and the key is almost always in the map already.
- `cat -n` numbers the lines, and `sed -n '24,34p;43,56p'` prints the two parts of the file the profile points at.
- The last command runs without the feature: the output, and no `dhat:` lines. `ls` finds `dhat-heap.json` from the run before; this run didn't profile anything.

The crate's documentation warns that it "is experimental" and that it "may work fine for you, or it may crash, hang, or otherwise do the wrong thing." On Linux, valgrind's DHAT needs no code changes. On macOS and Windows, where Valgrind doesn't run, the crate is the way to get the same profile.

The profile says what to fix next: 7 allocations per log line, from `format!` that grows, a `Vec` built just to pick three fields, and a `String` made for every lookup. The next lesson removes them.
## Check yourself

```quiz
id: which-build
question: "Which build should you profile to find what makes a release binary slow?"
options:
  - text: "A build with the release profile's optimizations plus line tables, such as a `profiling` profile with `inherits = \"release\"` and `debug = \"line-tables-only\"`"
    correct: true
  - text: "The dev build, because it has full debug info and every line is still there"
    why: "A dev build spends its time in different places: overflow checks, unoptimized iterators, no inlining. Its profile points at code that isn't slow in the release build."
  - text: "The release build as it is, because any debug info changes the code"
    why: "Line tables don't change the machine code, only describe it. Without them, the profiler has function names but no files or lines."
explain: "The Cachegrind manual: \"you should profile your program as it will be normally run.\" A separate profile adds the line tables without changing the binaries you ship."
```

```quiz
id: inlined-lines
question: "In `cg_annotate`'s annotated `main.rs`, the line `if !stats.clients.contains(&client.to_string()) {` shows `.`, no count. Yet the program spends two thirds of its time in that search. Where are its counts?"
options:
  - text: "On the lines of the standard library code it was made of, such as `cmp.rs` and `slice/iter/macros.rs`, because that code was inlined"
    correct: true
  - text: "Nowhere: cachegrind can't count instructions in inlined code"
    why: "It counts every instruction. The line tables record which source line each instruction came from, including the lines of inlined functions."
  - text: "On the line above, because the optimizer moved the code"
    why: "The counts follow the line tables, and they point at the inlined function's own source lines, not at a neighbor."
explain: "The manual: if you look at the line-by-line annotations for an inlined function, \"you'll see the counts that belong to f.\" Large counts in standard library files are often your code's loops."
```

```quiz
id: function-file
question: "Why does `cg_annotate` print a function:file section, when it already printed file:function?"
options:
  - text: "Because of inlining: one compiled function holds code from many files, and grouping by function first puts its cost in one entry"
    correct: true
  - text: "To sort the same entries by name instead of by count"
    why: "Both sections are sorted by count. They differ in what they group by."
  - text: "Because file:function only covers your own crate"
    why: "file:function covers everything, the C library included. It just splits one function into one entry per file."
explain: "`logstats::main` was 468 million instructions from 12 files, and only 5 million of them from `main.rs`. In file:function, those were 12 entries far apart."
```

```quiz
id: unknown-entry
question: "A cachegrind profile of a Rust program built with line tables has 7% of its instructions under `???:???`. What's a likely cause on Linux?"
options:
  - text: "The PLT stubs the program calls the C library through, which have no source line and no symbol"
    correct: true
  - text: "Code from the standard library, which has no line tables"
    why: "The standard library's code showed up with files and lines, under `~/.rustup` or `/rustc/…` paths."
  - text: "Instructions cachegrind couldn't count"
    why: "The `???` entry has counts. It's the names that are missing, not the numbers."
explain: "`objdump -d` shows the stubs, such as `bcmp@plt`: 4 instructions per call. When the calls to `bcmp` went away, so did 93 million instructions of `???`."
```

```quiz
id: inclusive
question: "`callgrind_annotate --inclusive=yes` says `main` costs 452629.9% of the program. What do you do with that number?"
options:
  - text: "Distrust it: `main`'s inclusive cost can't be over 100%, and `callgrind_annotate` adds costs around cycles in the call graph over and over"
    correct: true
  - text: "Divide by the number of threads, since each thread is counted separately"
    why: "The program has one thread. The number is wrong, not scaled."
  - text: "Read it as `main` running 4,526 times"
    why: "`main` runs once. Inclusive cost is instructions, and the program's own total is the most any function can include."
explain: "The manual warns that `callgrind_annotate` does no cycle detection and \"can print nonsense inclusive costs way above 100%.\" The flat costs and call counts still held up."
```

```quiz
id: diff
question: "`cg_annotate --diff cg.out cg2.out` prints `-969,332,813 (100.0%)  PROGRAM TOTALS`. What does that say?"
options:
  - text: "The run in `cg2.out` executed 969,332,813 fewer instructions than the run in `cg.out`"
    correct: true
  - text: "`cg2.out` is 969 million bytes smaller than `cg.out`"
    why: "The diff compares the counts inside the files, function by function, not the files' sizes."
  - text: "The second run took 100% less time"
    why: "The percentages are shares of the difference: every entry's change as a part of the total change, which is 100% by definition."
explain: "The diff subtracts the first file from the second, so the order matters. Entries that grew, like `sip.rs`, show a positive count."
```

```quiz
id: realloc-blocks
question: "A `String` is allocated with 9 bytes, then grows with `realloc` to 18, then to 36. How many blocks does DHAT count, and where?"
options:
  - text: "Three blocks, 63 bytes, all at the program point of the first allocation"
    correct: true
  - text: "One block of 36 bytes, the final size"
    why: "The DHAT manual counts a `malloc` followed by a `realloc` as two blocks: each call to the allocator costs time."
  - text: "Three blocks, each at the program point of the code that made it grow"
    why: "DHAT keeps the first allocation's program point for every later `realloc` of the same block."
explain: "That's why `log_lines` had 324,377 blocks for 100,000 lines: `format!` started with an empty `String` and grew it, and each growth counted at the same line."
```

```quiz
id: profiler-binding
question: "A program has the `dhat` crate set up, with the global allocator, and starts `main` with `let _ = dhat::Profiler::new_heap();`. What does a run with the feature report?"
options:
  - text: "Almost nothing: `let _ =` drops the profiler at the end of that statement, so it prints its summary before the program allocates"
    correct: true
  - text: "The full profile, because `_` keeps the value alive to the end of `main`"
    why: "`_` isn't a variable: nothing holds the value, so it's dropped at once. `_profiler` is a variable, and lives to the end of the scope."
  - text: "A compile error, because the profiler's value isn't used"
    why: "`let _ =` compiles without a warning. The bug only shows in the numbers."
explain: "The profiler records while it exists and reports when it's dropped. The crate's examples name it `_profiler`, so it covers all of `main`."
```
## Practice

```task
id: queue
title: Profile a slow scheduler, fix it, and measure the fix
goal: |
  `~/lab/jobs` runs 20,000 jobs in the order they arrive. Some jobs queue a follow-up job, so 28,889 run in all, and the program prints how many ran, a checksum of the order they ran in, and the five jobs with the longest names. It executes about a billion and a half instructions. Find out where they go, and fix it:

  - Add a profile named `profiling` to `Cargo.toml` that inherits `release` and has `debug = "line-tables-only"`.
  - Before changing any code, profile `target/profiling/jobs` with cachegrind, with no arguments, and keep the output as `cg-before.out` in the project folder.
  - Fix the hot spot. The output has to stay exactly the same, and the fixed program has to execute fewer than 100 million instructions.
  - Profile the fixed build the same way, as `cg-after.out`, and save `cg_annotate`'s diff from the first profile to the second as `diff.txt`.
hints:
  - "`valgrind --tool=cachegrind --cachegrind-out-file=cg-before.out target/profiling/jobs`, then `cg_annotate cg-before.out > cg.txt` and read the summary at the top of `cg.txt`."
  - "One C library function has almost all the instructions, and nothing in `main.rs` calls it by name. Callgrind on a smaller run, `valgrind --tool=callgrind --callgrind-out-file=cl.out target/profiling/jobs 2000`, then `callgrind_annotate --tree=caller cl.out`, shows who calls it, how many times, and from which file."
  - "`Vec::remove(0)` shifts every element after it one place to the left, so emptying a queue of n jobs that way copies about n²/2 jobs. `VecDeque` from `std::collections` has `push_back` and `pop_front`, which move nothing."
  - "`cg_annotate --diff cg-before.out cg-after.out > diff.txt`: the order of the files is the direction of the difference."
folder: /home/learner/lab/jobs
setup: |
  if [ ! -e /home/learner/lab/jobs/Cargo.toml ]; then
    mkdir -p /home/learner/lab/jobs/src
    cd /home/learner/lab/jobs
    printf '[package]\nname = "jobs"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! A job scheduler: jobs run in the order they arrive, and some of them queue follow-up jobs.
  //! Prints how many jobs ran, the five with the longest names, and a checksum of the order.

  use std::env;

  struct Job {
      id: u64,
      depth: u32,
      name: String,
  }

  fn main() {
      let n: u64 = env::args()
          .nth(1)
          .map(|a| a.parse().expect("the job count must be a number"))
          .unwrap_or(20_000);
      let mut queue: Vec<Job> = (0..n)
          .map(|id| Job {
              id,
              depth: 0,
              name: format!("job-{id}"),
          })
          .collect();
      let mut next_id = n;
      let mut done: Vec<Job> = Vec::new();
      let mut checksum: u64 = 0;
      while !queue.is_empty() {
          let job = queue.remove(0);
          checksum = checksum.wrapping_mul(31).wrapping_add(job.id);
          if job.depth < 2 && job.id % 3 == 0 {
              queue.push(Job {
                  id: next_id,
                  depth: job.depth + 1,
                  name: format!("{}/retry-{}", job.name, job.depth + 1),
              });
              next_id += 1;
          }
          done.push(job);
      }
      done.sort_by(|a, b| b.name.len().cmp(&a.name.len()).then(a.id.cmp(&b.id)));
      println!("{} jobs, checksum {checksum}", done.len());
      for job in done.iter().take(5) {
          println!("{} {}", job.id, job.name);
      }
  }
  RS
  fi
checks:
  - name: The profiling profile inherits release and adds line tables
    run: |
      python3 - <<'PY'
      import tomllib
      try:
          t = tomllib.load(open('/home/learner/lab/jobs/Cargo.toml', 'rb'))
      except Exception:
          print('Cargo.toml does not parse')
          raise SystemExit
      p = t.get('profile', {}).get('profiling')
      if p is None:
          print('there is no [profile.profiling]')
      else:
          print(f"profiling: inherits {p.get('inherits', 'nothing')}, debug {p.get('debug', 'not set')}")
      PY
    expect: "profiling: inherits release, debug line-tables-only"
  - name: cg-before.out profiles the slow build, with no arguments and with line tables
    run: |
      python3 - <<'PY'
      import re
      try:
          lines = open('/home/learner/lab/jobs/cg-before.out').read().splitlines()
      except OSError:
          print('there is no cg-before.out')
          raise SystemExit
      cmd = next((l[5:].strip() for l in lines if l.startswith('cmd: ')), '')
      events = next((l.split()[1] for l in lines if l.startswith('events: ') and len(l.split()) > 1), 'none')
      summary = next((int(l.split()[1]) for l in lines if l.startswith('summary: ')), 0)
      main_rs = any(l.startswith('fl=') and l.endswith('/src/main.rs') for l in lines)
      run = 'target/profiling/jobs with no arguments' if re.fullmatch(r'\S*target/profiling/jobs', cmd) else f'the command {cmd!r}'
      print(f"cg-before.out: {run}; events {events}; main.rs lines: {'yes' if main_rs else 'no'}; over a billion: {'yes' if summary > 1_000_000_000 else 'no'}")
      PY
    expect: "cg-before.out: target/profiling/jobs with no arguments; events Ir; main.rs lines: yes; over a billion: yes"
  - name: The fixed program prints the same, with fewer than 100 million instructions
    run: |
      rm -rf /var/tmp/jobs-probe && mkdir -p /var/tmp/jobs-probe
      rsync -a --exclude target --exclude .git --exclude '*.out' /home/learner/lab/jobs/ /var/tmp/jobs-probe/
      cd /var/tmp/jobs-probe
      log=$(cargo build --offline -q --release --target-dir /var/tmp/jobs-target 2>&1) || { echo "jobs doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      expected=$(printf '%s\n' '28889 jobs, checksum 8639931300052073964' '27778 job-10002/retry-1/retry-2' '27779 job-10011/retry-1/retry-2' '27780 job-10020/retry-1/retry-2' '27781 job-10029/retry-1/retry-2' '27782 job-10038/retry-1/retry-2')
      out=$(/var/tmp/jobs-target/release/jobs 2>/dev/null)
      if [ "$out" = "$expected" ]; then same=same; else same=different; fi
      ir=$(valgrind --tool=cachegrind --cachegrind-out-file=/dev/null /var/tmp/jobs-target/release/jobs 2>&1 >/dev/null | awk '/I refs/ { gsub(",", "", $NF); print $NF }')
      if [ "${ir:-0}" -gt 0 ] && [ "$ir" -lt 100000000 ]; then fast=yes; else fast="no, ${ir:-no count}"; fi
      echo "output: $same; under 100 million instructions: $fast"
    expect: "output: same; under 100 million instructions: yes"
    timeout: 300
  - name: cg-after.out profiles the fixed build the same way
    run: |
      python3 - <<'PY'
      import re
      try:
          lines = open('/home/learner/lab/jobs/cg-after.out').read().splitlines()
      except OSError:
          print('there is no cg-after.out')
          raise SystemExit
      cmd = next((l[5:].strip() for l in lines if l.startswith('cmd: ')), '')
      events = next((l.split()[1] for l in lines if l.startswith('events: ') and len(l.split()) > 1), 'none')
      summary = next((int(l.split()[1]) for l in lines if l.startswith('summary: ')), 0)
      main_rs = any(l.startswith('fl=') and l.endswith('/src/main.rs') for l in lines)
      run = 'target/profiling/jobs with no arguments' if re.fullmatch(r'\S*target/profiling/jobs', cmd) else f'the command {cmd!r}'
      print(f"cg-after.out: {run}; events {events}; main.rs lines: {'yes' if main_rs else 'no'}; under 100 million: {'yes' if 0 < summary < 100_000_000 else 'no'}")
      PY
    expect: "cg-after.out: target/profiling/jobs with no arguments; events Ir; main.rs lines: yes; under 100 million: yes"
  - name: diff.txt is the difference from cg-before.out to cg-after.out
    run: |
      python3 - <<'PY'
      import re
      d = '/home/learner/lab/jobs/'
      def summary(name):
          try:
              for l in open(d + name):
                  if l.startswith('summary: '):
                      return int(l.split()[1])
          except OSError:
              return None
      before, after = summary('cg-before.out'), summary('cg-after.out')
      try:
          text = open(d + 'diff.txt').read()
      except OSError:
          print('there is no diff.txt')
          raise SystemExit
      m = re.search(r'^\s*(-?[\d,]+) \([^)]*\)\s+PROGRAM TOTALS', text, re.M)
      if m is None or before is None or after is None:
          print('diff.txt has no PROGRAM TOTALS line, or a profile is missing')
          raise SystemExit
      total = int(m.group(1).replace(',', ''))
      if total == after - before:
          print('diff.txt: after minus before')
      elif total == before - after:
          print('diff.txt: before minus after')
      else:
          print(f'diff.txt: {total:,}, but after minus before is {after - before:,}')
      PY
    expect: "diff.txt: after minus before"
solution: |
  cd /home/learner/lab/jobs
  printf '\n[profile.profiling]\ninherits = "release"\ndebug = "line-tables-only"\n' >> Cargo.toml
  cargo build --profile profiling
  valgrind --tool=cachegrind --cachegrind-out-file=cg-before.out target/profiling/jobs
  cg_annotate cg-before.out > cg.txt
  python3 - <<'PY'
  p = 'src/main.rs'
  s = open(p).read()
  for a, b in [
      ('use std::env;', 'use std::collections::VecDeque;\nuse std::env;'),
      ('let mut queue: Vec<Job> = (0..n)', 'let mut queue: VecDeque<Job> = (0..n)'),
      ('let job = queue.remove(0);', 'let job = queue.pop_front().expect("the queue is not empty");'),
      ('queue.push(Job {', 'queue.push_back(Job {'),
  ]:
      s = s.replace(a, b, 1)
  open(p, 'w').write(s)
  PY
  cargo build --profile profiling
  valgrind --tool=cachegrind --cachegrind-out-file=cg-after.out target/profiling/jobs
  cg_annotate --diff cg-before.out cg-after.out > diff.txt
```

```task
id: heap-profile
title: Find the allocations with the dhat crate
goal: |
  `~/lab/sales` totals a generated CSV of 100,000 sales by region, and allocates 600,025 times doing it. Find where with the `dhat` crate, and cut it down:

  - Add `dhat` as a dependency, and a feature named `dhat-heap`. With `--features dhat-heap`, the program profiles its heap with `dhat` for all of `main`: it prints dhat's summary after its own output and writes `dhat-heap.json`. Without the feature, the build has no dhat code in it at all, and the program prints only the totals.
  - Before changing anything else, run it once with the feature, the `profiling` profile and no arguments, and rename the `dhat-heap.json` it writes to `dhat-before.json`.
  - In `hot.txt`, write the line number in `src/main.rs` of the program point in `dhat-before.json` that allocated the most blocks: the line of the first `main.rs` frame in its backtrace. Just the number.
  - Then change that code so that a run allocates fewer than 300,000 blocks in all, with exactly the same output. Leave `csv` as it is.
hints:
  - "The `dhat` documentation's setup: `[features]` with `dhat-heap = []`, a `#[cfg(feature = \"dhat-heap\")]` `#[global_allocator] static ALLOC: dhat::Alloc = dhat::Alloc;`, and `#[cfg(feature = \"dhat-heap\")] let _profiler = dhat::Profiler::new_heap();` as the first line of `main`."
  - "`cargo run --profile profiling --features dhat-heap`, then `mv dhat-heap.json dhat-before.json`."
  - "The JSON has `pps`, the program points, each with `tbk`, its total blocks, and `fs`, indexes into `ftbl`, the frame table. The lesson's `dhtop.py` prints the top points with their `main.rs` frames."
  - "`split(',')` gives `&str` slices that borrow from the line. Collecting them into a `Vec<&str>` instead of making a `String` of each field removes four allocations per line."
folder: /home/learner/lab/sales
setup: |
  if [ ! -e /home/learner/lab/sales/Cargo.toml ]; then
    mkdir -p /home/learner/lab/sales/src
    cd /home/learner/lab/sales
    printf '[package]\nname = "sales"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n\n[profile.profiling]\ninherits = "release"\ndebug = "line-tables-only"\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! Sales totals per region, from a generated CSV: `region,product,quantity,price` on every line.

  use std::collections::HashMap;
  use std::env;
  use std::fmt::Write;

  const REGIONS: [&str; 4] = ["north", "south", "east", "west"];
  const PRODUCTS: [&str; 5] = ["bolt", "nut", "washer", "screw", "rivet"];

  /// `n` CSV lines from a xorshift sequence: the same every run.
  fn csv(n: usize) -> String {
      let mut x: u64 = 0x9e37_79b9_7f4a_7c15;
      let mut text = String::new();
      for _ in 0..n {
          x ^= x << 13;
          x ^= x >> 7;
          x ^= x << 17;
          let region = REGIONS[(x % 4) as usize];
          let product = PRODUCTS[(x >> 8) as usize % PRODUCTS.len()];
          writeln!(
              text,
              "{region},{product},{},{}",
              (x >> 16) % 20 + 1,
              (x >> 32) % 500 + 25
          )
          .unwrap();
      }
      text
  }

  fn main() {
      let n = env::args()
          .nth(1)
          .map(|a| a.parse().expect("the line count must be a number"))
          .unwrap_or(100_000);
      let text = csv(n);
      let mut totals: HashMap<String, u64> = HashMap::new();
      for line in text.lines() {
          let fields: Vec<String> = line.split(',').map(|f| f.to_string()).collect();
          let quantity: u64 = fields[2].parse().expect("the quantity is a number");
          let price: u64 = fields[3].parse().expect("the price is a number");
          *totals.entry(fields[0].clone()).or_insert(0) += quantity * price;
      }
      let mut regions: Vec<_> = totals.into_iter().collect();
      regions.sort();
      for (region, total) in regions {
          println!("{region}: {total}");
      }
  }
  RS
  fi
checks:
  - name: dhat is a dependency, and dhat-heap is a feature
    run: |
      python3 - <<'PY'
      import tomllib
      try:
          t = tomllib.load(open('/home/learner/lab/sales/Cargo.toml', 'rb'))
      except Exception:
          print('Cargo.toml does not parse')
          raise SystemExit
      dep = 'yes' if 'dhat' in t.get('dependencies', {}) else 'no'
      feature = 'yes' if 'dhat-heap' in t.get('features', {}) else 'no'
      print(f'dhat: {dep}; dhat-heap feature: {feature}')
      PY
    expect: "dhat: yes; dhat-heap feature: yes"
  - name: With the feature, the output is the same, and dhat profiles all of main
    run: |
      rm -rf /var/tmp/sales-probe /var/tmp/sales-run && mkdir -p /var/tmp/sales-probe /var/tmp/sales-run
      rsync -a --exclude target --exclude .git --exclude '*.json' /home/learner/lab/sales/ /var/tmp/sales-probe/
      cd /var/tmp/sales-probe
      log=$(cargo build --offline -q --release --features dhat-heap --target-dir /var/tmp/sales-target 2>&1) || { echo "the build with dhat-heap fails: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      cd /var/tmp/sales-run
      /var/tmp/sales-target/release/sales > out.txt 2> err.txt
      expected=$(printf '%s\n' 'east: 71330888' 'north: 72527188' 'south: 72250270' 'west: 71343644')
      if [ "$(cat out.txt)" = "$expected" ]; then same=same; else same=different; fi
      if grep -q '^dhat: Total:' err.txt; then summary=yes; else summary=no; fi
      if [ -f dhat-heap.json ]; then json=yes; else json=no; fi
      gmax=$(sed -n 's/^dhat: At t-gmax: *\([0-9,]*\) bytes.*/\1/p' err.txt | tr -d ,)
      if [ "${gmax:-0}" -gt 1000000 ]; then whole=yes; else whole="no, ${gmax:-no} bytes"; fi
      echo "output: $same; dhat summary: $summary; dhat-heap.json: $json; t-gmax over 1 MB: $whole"
    expect: "output: same; dhat summary: yes; dhat-heap.json: yes; t-gmax over 1 MB: yes"
    timeout: 300
  - name: Without the feature, the build has no dhat code, and prints only the totals
    run: |
      rm -rf /var/tmp/sales-probe /var/tmp/sales-run && mkdir -p /var/tmp/sales-probe /var/tmp/sales-run
      rsync -a --exclude target --exclude .git --exclude '*.json' /home/learner/lab/sales/ /var/tmp/sales-probe/
      cd /var/tmp/sales-probe
      log=$(cargo build --offline -q --release --target-dir /var/tmp/sales-target 2>&1) || { echo "the build fails: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      n=$(nm -C /var/tmp/sales-target/release/sales | grep -c -i dhat)
      cd /var/tmp/sales-run
      /var/tmp/sales-target/release/sales > out.txt 2> err.txt
      expected=$(printf '%s\n' 'east: 71330888' 'north: 72527188' 'south: 72250270' 'west: 71343644')
      if [ "$(cat out.txt)" = "$expected" ]; then same=same; else same=different; fi
      if [ -s err.txt ]; then err="not empty"; else err=empty; fi
      if [ -f dhat-heap.json ]; then json=yes; else json=no; fi
      echo "dhat symbols: $n; stderr: $err; dhat-heap.json: $json; output: $same"
    expect: "dhat symbols: 0; stderr: empty; dhat-heap.json: no; output: same"
    timeout: 300
  - name: dhat-before.json is a dhat heap profile from before the fix
    run: |
      python3 - <<'PY'
      import json
      try:
          d = json.load(open('/home/learner/lab/sales/dhat-before.json'))
      except (OSError, ValueError):
          print('there is no dhat-before.json, or it is not JSON')
          raise SystemExit
      blocks = sum(pp.get('tbk', 0) for pp in d.get('pps', []))
      print(f"mode: {d.get('mode')}; over 500,000 blocks: {'yes' if blocks > 500_000 else 'no'}")
      PY
    expect: "mode: rust-heap; over 500,000 blocks: yes"
  - name: hot.txt names the line of the point with the most blocks
    run: |
      python3 - <<'PY'
      import json
      import re
      try:
          d = json.load(open('/home/learner/lab/sales/dhat-before.json'))
      except (OSError, ValueError):
          print('there is no dhat-before.json, or it is not JSON')
          raise SystemExit
      top = max(d['pps'], key=lambda pp: pp['tbk'])
      frames = [re.search(r'main\.rs:(\d+)', d['ftbl'][f]) for f in top['fs']]
      line = next((m.group(1) for m in frames if m), None)
      try:
          hot = open('/home/learner/lab/sales/hot.txt').read().strip()
      except OSError:
          hot = None
      if line is None:
          print('the top program point has no main.rs frame: profile a build with line tables')
      elif hot is None:
          print('there is no hot.txt')
      elif hot == line:
          print('hot.txt: matches the profile')
      else:
          print(f'hot.txt says {hot!r}, but the top point is at line {line}')
      PY
    expect: "hot.txt: matches the profile"
  - name: The fixed program allocates fewer than 300,000 blocks
    run: |
      rm -rf /var/tmp/sales-probe /var/tmp/sales-run && mkdir -p /var/tmp/sales-probe /var/tmp/sales-run
      rsync -a --exclude target --exclude .git --exclude '*.json' /home/learner/lab/sales/ /var/tmp/sales-probe/
      cd /var/tmp/sales-probe
      log=$(cargo build --offline -q --release --features dhat-heap --target-dir /var/tmp/sales-target 2>&1) || { echo "the build with dhat-heap fails: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      cd /var/tmp/sales-run
      blocks=$(/var/tmp/sales-target/release/sales 2>&1 >/dev/null | sed -n 's/^dhat: Total: .* in \([0-9,]*\) blocks$/\1/p' | tr -d ,)
      if [ -z "$blocks" ]; then echo "no dhat summary"; elif [ "$blocks" -lt 300000 ]; then echo "under 300,000 blocks: yes"; else echo "under 300,000 blocks: no, $blocks"; fi
    expect: "under 300,000 blocks: yes"
    timeout: 300
solution: |
  cd /home/learner/lab/sales
  cargo add dhat
  printf '\n[features]\ndhat-heap = []\n' >> Cargo.toml
  python3 - <<'PY'
  p = 'src/main.rs'
  s = open(p).read()
  s = s.replace('use std::fmt::Write;\n', 'use std::fmt::Write;\n\n#[cfg(feature = "dhat-heap")]\n#[global_allocator]\nstatic ALLOC: dhat::Alloc = dhat::Alloc;\n', 1)
  s = s.replace('fn main() {\n', 'fn main() {\n    #[cfg(feature = "dhat-heap")]\n    let _profiler = dhat::Profiler::new_heap();\n\n', 1)
  open(p, 'w').write(s)
  PY
  cargo run --profile profiling --features dhat-heap
  mv dhat-heap.json dhat-before.json
  python3 - <<'PY'
  import json
  import re
  d = json.load(open('dhat-before.json'))
  top = max(d['pps'], key=lambda pp: pp['tbk'])
  for f in top['fs']:
      m = re.search(r'main\.rs:(\d+)', d['ftbl'][f])
      if m:
          print(d['ftbl'][f])
          open('hot.txt', 'w').write(m.group(1) + '\n')
          break
  PY
  python3 - <<'PY'
  p = 'src/main.rs'
  s = open(p).read()
  s = s.replace("let fields: Vec<String> = line.split(',').map(|f| f.to_string()).collect();", "let fields: Vec<&str> = line.split(',').collect();", 1)
  s = s.replace('totals.entry(fields[0].clone())', 'totals.entry(fields[0].to_string())', 1)
  open(p, 'w').write(s)
  PY
  cargo run --profile profiling --features dhat-heap
```
