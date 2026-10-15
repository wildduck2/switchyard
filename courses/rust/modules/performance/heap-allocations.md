---
id: heap-allocations
title: "Heap allocations"
summary: "Every `String`, `Vec` and `HashMap` gets its memory from the global allocator, and each call costs time. This lesson counts the allocations of a log reader with a global allocator of its own, swaps in a bump allocator to see what the allocator itself costs, then removes three of every four allocations per line with a reused `String`, `with_capacity`, an iterator instead of a `Vec`, and `Cow`, with a test that keeps them out."
minutes: 45
objectives:
  - "Write a global allocator that counts allocations and passes them on to another allocator, and register it with `#[global_allocator]`"
  - "Swap the global allocator behind a Cargo feature, and measure what the swap changes: instructions, time, peak memory and page faults"
  - "Read lines into one reused `String` with `read_line` and `clear` instead of `lines()`"
  - "Size a `Vec` up front with `with_capacity`, and replace a `Vec` that only holds a few fields with an iterator"
  - "Return `Cow<str>` from a function that only sometimes needs a new `String`, and look up a `HashMap` with a borrowed key before inserting an owned one"
  - "Write a test that fails when code that shouldn't allocate does"
sources:
  - title: "The Rust Performance Book: Heap Allocations"
    url: https://nnethercote.github.io/perf-book/heap-allocations.html
  - title: "std::alloc module documentation"
    url: https://doc.rust-lang.org/std/alloc/index.html
  - title: "std::alloc::GlobalAlloc documentation"
    url: https://doc.rust-lang.org/std/alloc/trait.GlobalAlloc.html
  - title: "std::borrow::Cow documentation"
    url: https://doc.rust-lang.org/std/borrow/enum.Cow.html
  - title: "std::io::BufRead documentation"
    url: https://doc.rust-lang.org/std/io/trait.BufRead.html
  - title: "std::vec::Vec documentation"
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
resources:
  - title: "The Rust Performance Book: Alternative Allocators"
    url: https://nnethercote.github.io/perf-book/build-configuration.html#alternative-allocators
    kind: article
    note: "jemalloc and mimalloc as global allocators, with the crates and the Cargo lines to use them."
  - title: "Rust Language Cheat Sheet: Data Layout"
    url: https://cheats.rs/#data-layout
    kind: reference
    note: "Diagrams of where `String`, `Vec`, `Box`, `Rc` and the other std types keep their data, the stack or the heap."
  - title: "bumpalo"
    url: https://docs.rs/bumpalo/latest/bumpalo/
    kind: reference
    note: "A bump allocator as an arena you allocate into on purpose, not as the global allocator, and free all at once when the arena is dropped."
---
## What an allocation costs

A `String`, a `Vec`, a `Box` or a `HashMap` keeps its contents on the heap, and gets that memory from an allocator. The Rust Performance Book: "Heap allocations are moderately expensive. The exact details depend on which allocator is in use, but each allocation (and deallocation) typically involves acquiring a global lock, doing some non-trivial data structure manipulation, and possibly executing a system call. Small allocations are not necessarily cheaper than large allocations."

The book's advice for when that cost matters: "If a general-purpose profiler shows malloc, free, and related functions as hot, then it is likely worth trying to reduce the allocation rate and/or using an alternative allocator." This lesson does both to one program, a log reader, and measures each step:

- It counts the program's allocations with a global allocator of its own, which passes every request on to the real one.
- It swaps the real allocator for a much simpler one, to see what the allocator itself costs.
- It removes allocations from the loop that reads the log, one kind at a time, until the code that handles a line allocates nothing for a line like the ones before it.

## A global allocator that counts

The `std::alloc` documentation: "In a given program, the standard library has one “global” memory allocator that is used for example by `Box<T>` and `Vec<T>`." The `#[global_allocator]` attribute replaces it with a value of your own type. The type implements the `GlobalAlloc` trait, and every allocation that `Box`, `Vec`, `String` and the rest make goes through its methods.

`~/lab/logread` starts with that allocator, in its own module:

```console runnable
$ cargo new logread
    Creating binary (application) `logread` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/counting.rs
//! A global allocator that counts allocations, and passes each one on to another allocator.

use std::alloc::{GlobalAlloc, Layout};
use std::cell::Cell;
use std::sync::atomic::{AtomicUsize, Ordering::Relaxed};

/// Counts the allocations made through it, and has `A` do the work.
pub struct Counting<A>(pub A);

static ALLOCATIONS: AtomicUsize = AtomicUsize::new(0);
static BYTES: AtomicUsize = AtomicUsize::new(0);

thread_local! {
    static THREAD_ALLOCATIONS: Cell<usize> = const { Cell::new(0) };
}

fn count(size: usize) {
    ALLOCATIONS.fetch_add(1, Relaxed);
    BYTES.fetch_add(size, Relaxed);
    let _ = THREAD_ALLOCATIONS.try_with(|n| n.set(n.get() + 1));
}

unsafe impl<A: GlobalAlloc> GlobalAlloc for Counting<A> {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        count(layout.size());
        unsafe { self.0.alloc(layout) }
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        count(layout.size());
        unsafe { self.0.alloc_zeroed(layout) }
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        unsafe { self.0.dealloc(ptr, layout) }
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        count(new_size);
        unsafe { self.0.realloc(ptr, layout, new_size) }
    }
}

/// Allocations so far in the whole process, with each `realloc` counted as one more, as DHAT
/// counts them, and the bytes they asked for.
pub fn counts() -> (usize, usize) {
    (ALLOCATIONS.load(Relaxed), BYTES.load(Relaxed))
}

/// Allocations so far on the calling thread, which the tests use: other tests run on other threads.
#[cfg(test)]
pub fn thread_allocations() -> usize {
    THREAD_ALLOCATIONS.try_with(Cell::get).unwrap_or(0)
}
```

- `Counting<A>` is a tuple struct around another allocator, `A`. It counts each request and passes it on to `A`, so the program gets the same memory it would have got without it.
- `ALLOCATIONS` and `BYTES` are `AtomicUsize` statics: every thread allocates, and atomics are how threads add to one number safely. `fetch_add(1, Relaxed)` adds 1 in one step. `Relaxed` is enough because nothing else in memory depends on the counters. [[concurrency]] covered atomics and their orderings.
- `THREAD_ALLOCATIONS` is a per-thread count, a `Cell<usize>` in a `thread_local!`. `const { Cell::new(0) }` sets it up without running any code on first use. It's for the tests: `cargo test` runs tests on several threads at once, so the global count would also count the allocations of tests running next to yours.
- `count` adds to all three. It uses `try_with` rather than `with`: `with` panics when the thread's locals are already gone, which can happen while a thread shuts down, and `try_with` returns an error instead, which `let _ =` ignores.
- `unsafe impl<A: GlobalAlloc> GlobalAlloc for Counting<A>`: the trait is `unsafe` to implement, because the compiler can't check what the docs require of an allocator. [[unsafe-rust]] covered unsafe traits. Two of the requirements matter here:
  - "It is undefined behavior for the allocator to read, write, or deallocate any memory that is *currently allocated*." `Counting` never touches the memory at all.
  - "It's undefined behavior if global allocators unwind." Nothing in `count` can panic.
- `alloc(layout)` hands out a block. A `Layout` is a size and an alignment: the address has to be a multiple of the alignment. `dealloc(ptr, layout)` gives a block back. These two are the trait's required methods.
- `alloc_zeroed` and `realloc` have default implementations, written in terms of `alloc` and `dealloc`: the default `realloc` allocates a new block, copies the old contents into it, and frees the old one. `Counting` passes both on to `A`, so `A`'s own versions run. `System`'s `realloc` calls the C library's `realloc`, which can often grow a block where it is, without a copy.
- `realloc` counts as one more allocation, and its whole new size as more bytes. DHAT counts the same way, as the last lesson's quiz showed. A `Vec` that grows from 4 slots to 8 is two allocations.
- `counts()` returns both process-wide numbers as a tuple.
- `thread_allocations()` has `#[cfg(test)]`, so it's compiled only for tests. A normal build doesn't have it, and doesn't warn that it's unused.

The `GlobalAlloc` docs also warn about re-entrance: "many constructs in the Rust standard library may allocate in their implementation", and an allocator that allocates calls itself until the stack runs out. "A few features from `std` are guaranteed to not use `#[global_allocator]` to allocate", and the first in the list is `std::thread_local`. Atomics and `Cell` come from `core`, and never allocate.

## The log reader

`src/main.rs` makes up an access log, and computes three statistics from it: requests per path, the number of distinct clients, and requests per status code:

```console runnable
$ cat src/main.rs
//! Statistics from an access log file: requests per path, distinct clients and status codes.
//! `logread gen N FILE` writes a log of N lines, and `logread stats FILE` reads one.

mod counting;

use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::{self, File};
use std::io::{self, BufRead, BufReader, BufWriter, Write};
use std::time::Instant;

#[global_allocator]
static GLOBAL: counting::Counting<std::alloc::System> = counting::Counting(std::alloc::System);

const PATHS: [&str; 8] = [
    "/",
    "/login",
    "/api/items",
    "/api/items/",
    "/API/items",
    "/api/items/search",
    "/static/app.js",
    "/health",
];
const STATUSES: [u16; 4] = [200, 200, 304, 404];

/// Writes `n` log lines, `CLIENT METHOD PATH STATUS BYTES`, from a xorshift sequence.
fn generate(n: usize, file: &str) -> io::Result<()> {
    let mut out = BufWriter::new(File::create(file)?);
    let mut x: u64 = 0x2545_f491_4f6c_dd1d;
    for _ in 0..n {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        let client = format!("10.0.{}.{}", x % 16, (x >> 8) % 64);
        let path = PATHS[(x >> 16) as usize % PATHS.len()];
        let status = STATUSES[(x >> 24) as usize % STATUSES.len()];
        writeln!(out, "{client} GET {path} {status} {}", (x >> 32) % 4096)?;
    }
    out.flush()
}

/// A path in its usual form: lowercase, and with no `/` at the end, except for `/` itself.
fn normalize(path: &str) -> String {
    let path = if path.len() > 1 {
        path.trim_end_matches('/')
    } else {
        path
    };
    path.to_ascii_lowercase()
}

struct Stats {
    per_path: HashMap<String, usize>,
    clients: HashSet<String>,
    per_status: HashMap<u16, usize>,
}

impl Stats {
    fn new() -> Stats {
        Stats {
            per_path: HashMap::new(),
            clients: HashSet::new(),
            per_status: HashMap::new(),
        }
    }
}

/// Counts one log line.
fn record(stats: &mut Stats, line: &str) {
    let fields: Vec<&str> = line.split(' ').collect();
    let (client, path, status) = (fields[0], fields[2], fields[3]);
    *stats.per_path.entry(normalize(path)).or_insert(0) += 1;
    if !stats.clients.contains(client) {
        stats.clients.insert(client.to_string());
    }
    let status: u16 = status.parse().expect("the status is a number");
    *stats.per_status.entry(status).or_insert(0) += 1;
}

fn stats(file: &str) -> io::Result<Stats> {
    let reader = BufReader::new(File::open(file)?);
    let mut stats = Stats::new();
    for line in reader.lines() {
        record(&mut stats, &line?);
    }
    Ok(stats)
}

/// The most memory the process has held at once, and how many times it touched a page of memory
/// for the first time, from Linux's `/proc/self` files.
fn memory() -> String {
    let status = fs::read_to_string("/proc/self/status").unwrap_or_default();
    let peak = status
        .lines()
        .find_map(|l| l.strip_prefix("VmHWM:"))
        .unwrap_or("unknown")
        .trim();
    let stat = fs::read_to_string("/proc/self/stat").unwrap_or_default();
    // minflt, the 10th field: the 8th after the program's name, which ends with `)`
    let faults = stat
        .rsplit_once(')')
        .and_then(|(_, rest)| rest.split_whitespace().nth(7));
    format!(
        "peak memory {peak}, {} page faults",
        faults.unwrap_or("unknown")
    )
}

fn main() -> io::Result<()> {
    let args: Vec<String> = env::args().collect();
    match (args.get(1).map(String::as_str), args.len()) {
        (Some("gen"), 4) => {
            let n = args[2].parse().expect("the line count must be a number");
            generate(n, &args[3])?;
        }
        (Some("stats"), 3) => {
            let before = counting::counts();
            let start = Instant::now();
            let stats = stats(&args[2])?;
            let took = start.elapsed();
            let after = counting::counts();
            let (allocations, bytes) = (after.0 - before.0, after.1 - before.1);
            let mut paths: Vec<_> = stats.per_path.into_iter().collect();
            paths.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
            let mut statuses: Vec<_> = stats.per_status.into_iter().collect();
            statuses.sort();
            println!("{} clients", stats.clients.len());
            for (path, count) in &paths {
                println!("{path} {count}");
            }
            for (status, count) in statuses {
                println!("status {status}: {count}");
            }
            eprintln!(
                "stats: {allocations} allocations, {bytes} bytes, took {:.1} ms, {}",
                took.as_secs_f64() * 1000.0,
                memory()
            );
        }
        _ => {
            eprintln!("usage: logread gen N FILE | logread stats FILE");
            std::process::exit(2);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_lowercases_and_drops_the_last_slash() {
        assert_eq!(normalize("/API/items/"), "/api/items");
        assert_eq!(normalize("/health"), "/health");
        assert_eq!(normalize("/"), "/");
    }

    #[test]
    fn a_line_seen_before_allocates_nothing() {
        let mut stats = Stats::new();
        let line = "10.0.3.17 GET /api/items 200 1834";
        record(&mut stats, line);
        let before = counting::thread_allocations();
        record(&mut stats, line);
        assert_eq!(counting::thread_allocations() - before, 0);
        assert_eq!(stats.per_path["/api/items"], 2);
    }
}
```

- `mod counting;` and the `static GLOBAL` with `#[global_allocator]` put the counter in front of `std::alloc::System`. The docs on `System`: "The default memory allocator provided by the operating system. This is based on `malloc` on Unix platforms and `HeapAlloc` on Windows". On Linux, that's the C library's `malloc`. The `std::alloc` docs say "Currently the default global allocator is unspecified", so naming `System` here makes sure the program runs on `malloc` either way.
- `generate(n, file)` writes `n` lines in the format `CLIENT METHOD PATH STATUS BYTES` through a `BufWriter`, from the same xorshift sequence as the last lesson, so every run gets the same log. `PATHS` has 8 entries, and three of them are spellings of one path: `/api/items`, `/api/items/` and `/API/items`.
- `normalize(path)` puts a path in one form: it trims the `/` at the end, unless the path is `/` itself, and lowercases the rest with `to_ascii_lowercase`, which returns a new `String`. `rustfmt` laid the `if` out over five lines: on one line it would be over 50 characters, the most `rustfmt` allows for an `if` with an `else` on one line.
- `Stats` holds the three results: a `HashMap<String, usize>` from path to count, a `HashSet<String>` of clients, and a `HashMap<u16, usize>` from status to count.
- `record(stats, line)` counts one line:
  - `line.split(' ').collect()` splits it into a `Vec<&str>` of its five fields. `fields[0]`, `fields[2]` and `fields[3]` are the client, the path and the status.
  - `entry(normalize(path)).or_insert(0)` adds 1 to the path's count. [[collections]] covered `entry`.
  - The client goes into the set only when `contains` says it isn't there yet. `contains` takes a `&str`, so checking costs no allocation, and `to_string` makes the `String` only for a new client.
  - The status becomes a `u16`, and its count goes up in a map whose keys are numbers, which needs no allocation.
- `stats(file)` opens the file in a `BufReader` and calls `record` for each line of `reader.lines()`.
- `memory()` reads two of Linux's files about the running process:
  - `VmHWM` in `/proc/self/status` is the high-water mark of the process's resident memory: the most physical memory it has held at once, in kB.
  - Field 10 of `/proc/self/stat` is the number of minor page faults. A page fault is the kernel stepping in when the process touches a page of memory that isn't mapped yet. A minor one needs no disk: the kernel maps a page of physical memory and lets the process carry on. Fresh memory from the allocator takes one fault per 4 KiB page, on the first touch. The second field of that line is the program's name in parentheses, which could contain spaces, so `rsplit_once(')')` starts counting after it.
- `main` handles two commands. `gen N FILE` writes a log. `stats FILE` takes `counts()` before and after `stats`, times it with `Instant`, prints the results sorted so the order doesn't depend on the `HashMap`, and prints the allocations, the bytes, the time and `memory()` to stderr.
- Two tests. `normalize_lowercases_and_drops_the_last_slash` checks `normalize`. `a_line_seen_before_allocates_nothing` records a line, then records it again, and asserts that the second time made no allocations on the test's thread. That's the goal of this lesson: a line like the ones before it should cost no memory from the allocator.

## A first run

```console runnable
$ printf '\n[profile.profiling]\ninherits = "release"\ndebug = "line-tables-only"\n' >> Cargo.toml && cargo build -q --profile profiling
$ target/profiling/logread gen 100000 access.log && head -n 3 access.log && wc -lc access.log
10.0.7.35 GET / 304 2059
10.0.0.43 GET /login 200 2439
10.0.7.32 GET / 200 2625
 100000 3345365 access.log
$ target/profiling/logread stats access.log
1024 clients
/api/items 37810
/ 12588
/health 12567
/static/app.js 12476
/api/items/search 12426
/login 12133
status 200: 50225
status 304: 24876
status 404: 24899
stats: 401423 allocations, 23613055 bytes, took 14.2 ms, peak memory 3844 kB, 73 page faults
```

- The `printf` adds the `profiling` profile from the last two lessons: release optimizations plus line tables, so profiles name files and lines.
- `gen 100000 access.log` writes 100,000 lines, 3,345,365 bytes. `head` shows the format, and `wc -lc` the line and byte counts.
- The results: 1,024 clients, and `/api/items` with 37,810 requests, about three times any other path, because three of the eight spellings normalize to it. Half the requests have status 200, which is in `STATUSES` twice.
- The stderr line: 401,423 allocations for 100,000 lines, 4 per line, asking for 23,613,055 bytes in all. Peak memory is a few MB, because each allocation is freed soon after: the program's memory is in use, freed, and reused, line after line.
- Peak memory and page faults move a little between runs. VmHWM also counts the pages of the program's own code it has loaded.

## A repeatable measurement

The time one run prints depends on what else the machine is doing. `measure.sh` reports the fastest of five runs, and the number of instructions, which hardly varies:

```console runnable
$ cat measure.sh
# measure.sh BINARY: the fastest of five runs of `BINARY stats access.log`, and its instruction count
for i in 1 2 3 4 5; do
  "$@" stats access.log 2>&1 >/dev/null | sed 's/.*took \([0-9.]*\) ms.*/\1/'
done | sort -n | head -n 1 | sed 's/$/ ms, the fastest of 5/'
valgrind --tool=cachegrind --cachegrind-out-file=/dev/null "$@" stats access.log 2>&1 >/dev/null |
  awk '/I refs/ { print $NF, "instructions" }'
$ sh measure.sh target/profiling/logread
13.8 ms, the fastest of 5
278,172,718 instructions
```

- The `for` loop runs the program five times. `2>&1 >/dev/null` sends stderr into the pipe and throws stdout away, in that order, and `sed` keeps only the number after `took`.
- `sort -n | head -n 1` keeps the smallest, and the last `sed` labels it.
- Cachegrind runs the program once more, with `--cachegrind-out-file=/dev/null` because only its summary is needed. `awk` keeps the last word of the `I refs` line, the instruction count.
- 13.8 ms and 278,172,718 instructions: the numbers to beat.

## Where the instructions go

The full cachegrind report, kept in `cg.out` for a comparison later, ranks the source files by instruction count:

```console runnable
$ valgrind --tool=cachegrind --cachegrind-out-file=cg.out target/profiling/logread stats access.log > /dev/null 2>&1 && cg_annotate cg.out > cg.txt && grep '^< ' cg.txt | head -n 5
< 82,397,578 (29.6%, 29.6%)  ./malloc/./malloc/malloc.c:
< 28,418,556 (10.2%, 39.8%)  /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/slice/memchr.rs:
< 27,210,521  (9.8%, 49.6%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/hash/sip.rs:
< 12,662,180  (4.6%, 54.2%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:
<  9,710,425  (3.5%, 57.7%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/num/uint_macros.rs:
```

- `malloc.c` is first with 29.6%: the C library's allocator, `malloc`, `free` and `realloc`, is close to a third of the program.
- `memchr.rs`, 10.2%: the standard library's search for a byte, which `read_line` uses to find each `\n`, and `split(' ')` to find each space.
- `sip.rs`, 9.8%: SipHash, the hash function `HashMap` and `HashSet` use by default. The lesson after next comes back to it.
- `raw_vec/mod.rs`, 4.6%: the code that allocates and grows a `Vec`'s buffer.

That's the Performance Book's case: `malloc` and `free` are hot. Before changing anything, a test can pin down what the code should do.

## A test that counts

```console runnable
$ cargo test -q 2>&1 | grep -v '^$'
running 2 tests
tests::a_line_seen_before_allocates_nothing --- FAILED
.
failures:
---- tests::a_line_seen_before_allocates_nothing stdout ----
thread 'tests::a_line_seen_before_allocates_nothing' (58113) panicked at src/main.rs:167:9:
assertion `left == right` failed
  left: 3
 right: 0
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
failures:
    tests::a_line_seen_before_allocates_nothing
test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
error: test failed, to rerun pass `--bin logread`
```

- `normalize_lowercases_and_drops_the_last_slash` passes.
- `a_line_seen_before_allocates_nothing` fails with `left: 3`: recording a line the program has already seen still makes 3 allocations. They are:
  1. `collect` into a `Vec<&str>`. The Performance Book: "The growth strategy is not specified, but at the time of writing it uses a quasi-doubling strategy resulting in the following capacities: 0, 4, 8, 16, 32, 64, and so on." `split` can't tell how many fields are coming, so the `Vec` starts with room for 4.
  2. The fifth field doesn't fit, so the `Vec` grows to 8 with a `realloc`.
  3. `normalize` returns a new `String`, even for a path that's already lowercase.
- The test calls `record` with a `&str`. In the program, the fourth allocation per line comes before `record`: `lines()` returns each line as a new `String`.
- The test runs in a dev build. The `GlobalAlloc` docs warn that the compiler may remove an allocation it can prove isn't needed: "You may generally not rely on global allocations happening if they can be removed without changing program behavior." A count can only go down that way, so a test that asserts zero holds in either build.

The Performance Book's chapter ends with the same idea: tests that check that particular code "allocate the expected amount of heap memory", so a change that adds allocations fails a test instead of slowing the program down unnoticed.

## Swapping the allocator

The Performance Book: "It is also possible to improve heap allocation performance without changing your code, simply by using a different allocator." `Counting<A>` can wrap any allocator, so a second one can go in behind it. The simplest allocator there is: a bump allocator.

```console runnable
$ cat src/bump.rs
//! A bump allocator: it hands out memory from one big block by moving an offset forward, and
//! never frees anything. An allocation costs a few instructions, and memory only ever grows.

use std::alloc::{GlobalAlloc, Layout, System};
use std::ptr;
use std::sync::atomic::{
    AtomicPtr, AtomicUsize,
    Ordering::{AcqRel, Acquire, Relaxed},
};

/// The block: 256 MiB of address space, aligned to a page. Linux only gives it memory as it's used.
const BLOCK: Layout = match Layout::from_size_align(256 << 20, 4096) {
    Ok(layout) => layout,
    Err(_) => panic!("not a valid layout"),
};

pub struct Bump {
    base: AtomicPtr<u8>,
    next: AtomicUsize,
}

impl Bump {
    pub const fn new() -> Bump {
        Bump {
            base: AtomicPtr::new(ptr::null_mut()),
            next: AtomicUsize::new(0),
        }
    }

    /// The block, taken from the system allocator on the first call.
    fn base(&self) -> *mut u8 {
        let base = self.base.load(Acquire);
        if !base.is_null() {
            return base;
        }
        let new = unsafe { System.alloc(BLOCK) };
        match self
            .base
            .compare_exchange(ptr::null_mut(), new, AcqRel, Acquire)
        {
            Ok(_) => new,
            Err(theirs) => {
                // Another thread got there first: give this block back, and use theirs.
                unsafe { System.dealloc(new, BLOCK) };
                theirs
            }
        }
    }
}

unsafe impl GlobalAlloc for Bump {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let base = self.base();
        if base.is_null() || layout.align() > BLOCK.align() {
            return ptr::null_mut();
        }
        let mut start = 0;
        let moved = self.next.try_update(Relaxed, Relaxed, |next| {
            start = next.next_multiple_of(layout.align());
            let end = start.checked_add(layout.size())?;
            (end <= BLOCK.size()).then_some(end)
        });
        match moved {
            Ok(_) => unsafe { base.add(start) },
            Err(_) => ptr::null_mut(),
        }
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}
}
```

- A bump allocator takes one big block of memory, and hands out pieces of it in order. All it keeps is an offset, `next`, where the next piece starts. An allocation moves `next` forward, and nothing is ever freed.
- `BLOCK` is the layout of the block: 256 MiB, aligned to 4096, the size of a page. `Layout::from_size_align` returns a `Result`, because some sizes and alignments are invalid. The `match` turns it into a `Layout` while the constant is evaluated, at compile time: a `panic!` there would be a compile error, not a crash.
- 256 MiB sounds like a lot, but Linux gives a program address space first and physical memory later: the C library gets a block that size from the kernel with `mmap`, and each 4 KiB page becomes real memory, with a page fault, the first time the program touches it.
- `Bump` has two atomics: `base`, the start of the block, null until the first allocation, and `next`. `const fn new` lets a `static` hold one.
- `base()` returns the block, taking it from `System` on the first call. Two threads could both see null and both allocate a block, so `compare_exchange` stores one only if `base` is still null. The thread that loses gives its block back and uses the winner's. [[concurrency]] covered `compare_exchange`.
- `alloc` returns null when there's no block, or when the alignment asked for is larger than the block's. Returning null is how a `GlobalAlloc` says it failed, and the standard library then stops the program with an allocation error.
- `try_update` moves `next` forward. It loads the current value, calls the closure with it, and stores what the closure returns, retrying if another thread changed `next` in between, so two threads never get the same bytes. If the closure returns `None`, it stores nothing and returns `Err`. Rust 1.99 deprecates the older name for the same method, `fetch_update`.
- The closure: `next_multiple_of(layout.align())` rounds `next` up to the alignment the layout asks for. `checked_add` returns `None` on overflow, and `then_some(end)` returns `None` when the piece would go past the end of the block. `start` is written by the closure, so after a success it holds where the piece starts, and `alloc` returns `base.add(start)`.
- `dealloc` does nothing. `Bump` doesn't write `realloc`, so the trait's default runs: a new piece, a copy, and a `dealloc` that does nothing.

Selecting it takes a Cargo feature, so one source builds either way:

```console runnable
$ sed -n '/^#\[cfg(.*bump/,/^static\|^mod counting/p' src/main.rs
#[cfg(feature = "bump")]
mod bump;
mod counting;
#[cfg(not(feature = "bump"))]
#[global_allocator]
static GLOBAL: counting::Counting<std::alloc::System> = counting::Counting(std::alloc::System);
#[cfg(feature = "bump")]
#[global_allocator]
static GLOBAL: counting::Counting<bump::Bump> = counting::Counting(bump::Bump::new());
$ printf '\n[features]\nbump = []\n' >> Cargo.toml && cp target/profiling/logread system && cargo build -q --profile profiling --features bump && cp target/profiling/logread bump
```

- `#[cfg(feature = "bump")]` compiles `mod bump;` and the second `static GLOBAL` only when the feature is on, and `#[cfg(not(feature = "bump"))]` compiles the first one only when it's off. There's exactly one `#[global_allocator]` in either build, as the docs require: it "can only be used once in a crate or its recursive dependencies."
- The `printf` adds a `[features]` table with `bump = []`, a feature that turns on no other features or dependencies. [[cargo-in-depth]] covered features.
- `cp` keeps the build with `System` as `./system`, and the second build, with `--features bump`, becomes `./bump`.

## What the swap changed

```console runnable
$ ./bump stats access.log > bump.txt && ./system stats access.log > system.txt && cmp bump.txt system.txt && echo same output
stats: 401423 allocations, 23613055 bytes, took 14.2 ms, peak memory 25216 kB, 3368 page faults
stats: 401423 allocations, 23613055 bytes, took 13.9 ms, peak memory 1928 kB, 101 page faults
same output
$ sh measure.sh ./system && sh measure.sh ./bump
13.3 ms, the fastest of 5
278,163,332 instructions
13.1 ms, the fastest of 5
209,569,287 instructions
$ valgrind --tool=cachegrind --cachegrind-out-file=cg-bump.out ./bump stats access.log > /dev/null 2>&1 && cg_annotate cg-bump.out > cg-bump.txt && grep '^< ' cg-bump.txt | head -n 5
< 29,112,638 (13.9%, 13.9%)  /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/slice/memchr.rs:
< 27,210,521 (13.0%, 26.9%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/hash/sip.rs:
< 13,138,267  (6.3%, 33.1%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/raw_vec/mod.rs:
< 11,814,375  (5.6%, 38.8%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/num/uint_macros.rs:
<  9,700,597  (4.6%, 43.4%)  /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/str/validations.rs:core::str::converts::from_utf8
```

- `cmp` finds no difference between the two outputs, and `same output` prints. The counts are the same too: the same code makes the same 401,423 requests, whichever allocator serves them.
- Peak memory: 25,216 kB against 1,928 kB. Nothing is ever freed, so all 23.6 MB the program asked for stay in memory. And 3,368 page faults against 101: one for each fresh page the bump allocator handed out.
- Instructions: 209,569,287 against 278,163,332, a quarter fewer. In the bump build's report, `malloc.c` is gone from the top of the list.
- Time: 13.1 ms against 13.3 ms. A quarter fewer instructions, and the run is no faster.

The instructions cachegrind counts are the program's own. The page faults are the kernel's work, which cachegrind doesn't see: each one is a trip into the kernel to find a page of physical memory, zero it, and map it. There's also the cache: `malloc` hands the program the same few freed blocks line after line, and they are still in the CPU's cache, while every piece the bump allocator hands out is memory nobody has touched yet.

A bump allocator as the global allocator only fits programs that run briefly and allocate little in all. Allocators built to replace `malloc`, such as jemalloc and mimalloc in the resources, free and reuse memory as `malloc` does, and do it faster for some programs. The point of the swap stands for them too: measure time and memory, not instructions alone.

## Reuse one String for every line

The other way is fewer allocations. The Performance Book on `BufRead::lines`: "the iterator it produces returns `io::Result<String>`, which means it allocates for every line in the file." Its alternative is one `String` used for every line, filled with `read_line`:

```console runnable
$ sed -n '/^fn stats/,/^}/p' src/main.rs
fn stats(file: &str) -> io::Result<Stats> {
    let mut reader = BufReader::new(File::open(file)?);
    let mut stats = Stats::new();
    let mut line = String::new();
    while reader.read_line(&mut line)? != 0 {
        record(&mut stats, line.trim_end());
        line.clear();
    }
    Ok(stats)
}
$ cargo build -q --profile profiling && target/profiling/logread stats access.log 2>&1 | tail -n 1
stats: 301040 allocations, 20257936 bytes, took 13.7 ms, peak memory 1916 kB, 131 page faults
```

- `read_line(&mut line)` appends the next line to `line`, including its `\n`, and returns the number of bytes it read: 0 at the end of the file.
- `trim_end()` drops the `\n`, as `lines()` did, and returns a `&str` borrowed from `line`.
- `line.clear()` empties the `String` but keeps its buffer, so the next line goes into the same memory. The book: "This reduces the number of allocations to at most a handful, and possibly just one."
- `reader` is now `mut`, because `read_line` takes `&mut self`. `lines()` took `reader` by value.
- 301,040 allocations: 100,383 fewer, about one per line. The time a single run prints moves around: `measure.sh` at the end compares the builds properly.

## Size the Vec, then drop it

The next allocations are the `Vec` of fields: one to create it with room for 4, and a `realloc` to 8 for the fifth field. The program knows how many fields a line has:

```console runnable
$ sed -n '/^fn record/,/^    let (client/p' src/main.rs
fn record(stats: &mut Stats, line: &str) {
    let mut fields = Vec::with_capacity(5);
    fields.extend(line.split(' '));
    let (client, path, status) = (fields[0], fields[2], fields[3]);
$ cargo build -q --profile profiling && target/profiling/logread stats access.log 2>&1 | tail -n 1
stats: 201040 allocations, 9057936 bytes, took 10.5 ms, peak memory 1924 kB, 132 page faults
```

- `Vec::with_capacity(5)` allocates room for 5 at once. The `Vec` docs promise that `Vec::with_capacity(n)` produces "a Vec that requests an allocation of the exact size needed for precisely n elements from the allocator".
- `extend` pushes every field from the iterator. The type of `fields` comes from what `extend` puts in it: `&str`.
- 201,040 allocations: one fewer per line. The bytes drop from 20,257,936 to 9,057,936, by exactly 112 per line: a `&str` is 16 bytes, a pointer and a length, so the 4 and 8 slots asked for 64 and 128 bytes, and the 5 slots ask for 80.

The `Vec` only exists so the code can index the fields. `split` is already an iterator, and the code needs three fields in order:

```console runnable
$ sed -n '/^fn record/,/^    let status = /p' src/main.rs
fn record(stats: &mut Stats, line: &str) {
    let mut fields = line.split(' ');
    let client = fields.next().expect("a client");
    let path = fields.nth(1).expect("a path");
    let status = fields.next().expect("a status");
$ cargo build -q --profile profiling && target/profiling/logread stats access.log 2>&1 | tail -n 1
stats: 101040 allocations, 1057936 bytes, took 8.2 ms, peak memory 1924 kB, 132 page faults
```

- `fields.next()` returns the first field, the client.
- `fields.nth(1)` skips one field, the method, and returns the next, the path. `nth(n)` counts from 0, and consumes the fields before the one it returns.
- `fields.next()` then returns the status.
- Each `expect` names the field a malformed line would be missing. The indexing before would have panicked with an index out of bounds instead.
- 101,040 allocations, one per line, and the bytes drop by another 80 per line, to 1,057,936. What's left per line is `normalize`.

## Cow: allocate only when needed

`normalize` always returns a new `String`, but most paths in the log are already in normal form. Trimming the `/` returns a slice of the input. Only lowercasing needs new memory, and only when the path has uppercase letters. The Performance Book: "Sometimes code deals with a mixture of borrowed and owned data", and for that there's `Cow`, from `std::borrow`. The docs: it "can enclose and provide immutable access to borrowed data, and clone the data lazily when mutation or ownership is required." [[smart-pointers]] covered it.

```console runnable
$ sed -n '/^fn normalize/,/^}/p;/^    \*stats$/,/+= 1;/p' src/main.rs
fn normalize(path: &str) -> Cow<'_, str> {
    let path = if path.len() > 1 {
        path.trim_end_matches('/')
    } else {
        path
    };
    if path.bytes().any(|b| b.is_ascii_uppercase()) {
        Cow::Owned(path.to_ascii_lowercase())
    } else {
        Cow::Borrowed(path)
    }
}
    *stats
        .per_path
        .entry(normalize(path).into_owned())
        .or_insert(0) += 1;
$ cargo build -q --profile profiling && target/profiling/logread stats access.log 2>&1 | tail -n 1
stats: 101040 allocations, 1057936 bytes, took 8.4 ms, peak memory 1920 kB, 130 page faults
```

- `normalize` returns `Cow<'_, str>`: either `Cow::Borrowed(&str)` or `Cow::Owned(String)`. `'_` is the lifetime of `path`: a borrowed result points into the caller's string.
- `path.bytes().any(|b| b.is_ascii_uppercase())` checks for an uppercase letter without allocating. Only then does `to_ascii_lowercase` make a `String`.
- `entry` needs the key as a `String`, because the map keeps the key when the entry is new. `into_owned()` "Clones the data if it is not already owned": a borrowed path becomes a new `String` there.
- 101,040 allocations, the same as before. The allocation moved from `normalize` to `into_owned`, and `entry` asks for an owned key on every line, even when the path is already in the map.

## Look up before you insert

The map only needs a new `String` when the path is new. So look it up with the borrowed path first:

```console runnable
$ sed -n '/^fn record/,/^}/p' src/main.rs
fn record(stats: &mut Stats, line: &str) {
    let mut fields = line.split(' ');
    let client = fields.next().expect("a client");
    let path = fields.nth(1).expect("a path");
    let status = fields.next().expect("a status");
    let path = normalize(path);
    match stats.per_path.get_mut(&*path) {
        Some(count) => *count += 1,
        None => {
            stats.per_path.insert(path.into_owned(), 1);
        }
    }
    if !stats.clients.contains(client) {
        stats.clients.insert(client.to_string());
    }
    let status: u16 = status.parse().expect("the status is a number");
    *stats.per_status.entry(status).or_insert(0) += 1;
}
```

- `stats.per_path.get_mut(&*path)` looks the path up. `*path` is the `str` inside the `Cow`, through its `Deref`, and `&` borrows it. A `HashMap<String, usize>` accepts a `&str` as a key to look up because `String` implements `Borrow<str>`, which [[collections]] covered.
- `Some(count)` is a mutable reference to the count, and `*count += 1` updates it in place.
- `None` means the path is new: `into_owned()` makes its `String` and `insert` stores it with a count of 1. That happens 6 times in the whole run, once per distinct path.
- It's the same pattern the clients already used: `contains` with a borrowed key, and `to_string` only for a new one.
- A new path costs two lookups, `get_mut` and then `insert`, where `entry` needed one. A path seen before costs one lookup and no allocation, and that's almost every line.

## The result

```console runnable
$ cargo build -q --profile profiling && target/profiling/logread stats access.log
1024 clients
/api/items 37810
/ 12588
/health 12567
/static/app.js 12476
/api/items/search 12426
/login 12133
status 200: 50225
status 304: 24876
status 404: 24899
stats: 13699 allocations, 247160 bytes, took 7.8 ms, peak memory 1920 kB, 99 page faults
$ grep -c ' /API/items ' access.log
12653
$ cargo test -q 2>&1 | grep -v '^$'
running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- The output is the same as the first run's.
- 13,699 allocations instead of 401,423, and 247,160 bytes instead of 23,613,055.
- `grep -c` counts 12,653 lines with `/API/items`. Each of those still allocates in `normalize`: it has uppercase letters, so it needs a lowercase copy. The other 1,046 are the 1,024 client addresses, the 6 paths, and a few for the line buffer and the tables of the maps and the set as they grow.
- The test passes: a line seen before allocates nothing.

```console runnable
$ cp target/profiling/logread system && cargo build -q --profile profiling --features bump && cp target/profiling/logread bump && sh measure.sh ./system && sh measure.sh ./bump
7.5 ms, the fastest of 5
135,131,296 instructions
7.7 ms, the fastest of 5
139,550,072 instructions
$ valgrind --tool=cachegrind --cachegrind-out-file=cg2.out ./system stats access.log > /dev/null 2>&1 && cg_annotate --diff cg.out cg2.out > diff.txt && grep -m 1 'PROGRAM TOTALS' diff.txt && grep '^< .*malloc.c' diff.txt
-143,082,764 (100.0%)  PROGRAM TOTALS
< -80,861,917 (56.5%,  56.5%)  ./malloc/./malloc/malloc.c:
$ valgrind --tool=cachegrind --cachegrind-out-file=cg2-bump.out ./bump stats access.log > /dev/null 2>&1 && cg_annotate --diff cg2.out cg2-bump.out > diff-bump.txt && grep -m 1 'PROGRAM TOTALS' diff-bump.txt && grep '^< ' diff-bump.txt | head -n 3 && grep '^< .*bump.rs' diff-bump.txt
4,435,598 (100.0%)  PROGRAM TOTALS
<  3,556,217  (80.2%,  80.2%)  /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/str/validations.rs:core::str::converts::from_utf8
<  2,338,164  (52.7%, 132.9%)  /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/slice/memchr.rs:
< -1,532,403 (-34.5%,  98.3%)  ./malloc/./malloc/malloc.c:
<     27,550   (0.6%,  98.6%)  /home/learner/lab/logread/src/bump.rs:
```

- The `System` build: 7.5 ms and 135,131,296 instructions, from 13.8 ms and 278,172,718. Half the time and half the instructions.
- `cg_annotate --diff cg.out cg2.out` subtracts the first profile from the second: 143,082,764 fewer instructions, and 80,861,917 of them, 56.5%, in `malloc.c`. The rest is the work around each allocation: growing the `Vec`, copying each line into a new `String`, lowercasing every path.
- The bump build: 7.7 ms and 139,550,072 instructions, 4.4 million more than the `System` build of the same code.
- The diff of the two final builds says where those instructions went. `malloc.c` has 1,532,403 fewer, and `bump.rs` itself only 27,550 more, with its atomics and arithmetic counted under their own files in `core`. The growth is in `from_utf8`, 3,556,217, and `memchr`, 2,338,164.

Both of those read bytes eight at a time, a word, but only from addresses that are a multiple of 8. The comment in the standard library's `memchr` splits the text into three parts: the "unaligned initial part, before the first word aligned address in text", the "body, scan by 2 words at a time", and what's left at the end. The first part goes a byte at a time. Both run on `line`'s buffer: `read_line` checks the bytes it added with `from_utf8`, and `split(' ')` looks for each space with `memchr`.

A `String` asks for alignment 1, and the bump allocator gives exactly what's asked for, so `line`'s buffer can start at any address. glibc's `malloc` returns addresses that are multiples of 16 on 64-bit systems, whatever the layout asks for. Rounding every bump allocation up to 16 tests that:

```console runnable
$ grep -n 'max(16)' src/bump.rs && cargo build -q --profile profiling --features bump && sh measure.sh target/profiling/logread
59:            start = next.next_multiple_of(layout.align().max(16));
7.5 ms, the fastest of 5
132,391,446 instructions
```

- `layout.align().max(16)` rounds every piece up to a multiple of 16, as `malloc` does.
- 132,391,446 instructions: now fewer than the `System` build's 135,131,296, and 7 million fewer than the unaligned bump build. The time is the same as `System`'s, 7.5 ms.
- An allocator can be correct and still slow down the code that uses its memory. Swapping allocators changes where every block lands, and that changes how fast the rest of the program runs.

With 13,699 allocations left, the allocator was no longer where the time went, so swapping it couldn't win much. Removing allocations from the loop did more than any allocator could: the program itself asks for less.
## Check yourself

```quiz
id: forward-realloc
question: "`GlobalAlloc` has a default `realloc`. Why does `Counting<A>` write its own, which passes the call on to `A`?"
options:
  - text: "So `A`'s own `realloc` runs: `System`'s calls the C library's `realloc`, which can often grow a block in place, where the default always allocates a new block, copies, and frees the old one"
    correct: true
  - text: "Because `realloc` is a required method of `GlobalAlloc`"
    why: "Only `alloc` and `dealloc` are required. `alloc_zeroed` and `realloc` have defaults written in terms of those two."
  - text: "Because the default `realloc` doesn't copy the old contents"
    why: "It does: the default allocates a new block, copies the old contents into it, then calls `dealloc`. It's correct, just never in place."
explain: "A wrapper that only forwards `alloc` and `dealloc` still works, but every growing `Vec` or `String` would pay for a copy that `malloc`'s `realloc` could have avoided."
```

```quiz
id: allocator-panic
question: "A counting allocator's `alloc` updates a `HashMap` of sizes, and calls `expect` on a lookup. What's wrong with that?"
options:
  - text: "Both: the `HashMap` allocates, so `alloc` calls itself, and a panic in a global allocator is undefined behavior"
    correct: true
  - text: "Only the speed: a `HashMap` lookup on every allocation is slow"
    why: "It's worse than slow. The `GlobalAlloc` docs: \"It's undefined behavior if global allocators unwind\", and an allocator that allocates is re-entrant."
  - text: "Nothing, as long as the `HashMap` is in a `thread_local!`"
    why: "`thread_local!` itself doesn't allocate, but a `HashMap` inside one still allocates when it grows, through the same global allocator."
explain: "The docs suggest sticking to `core` in a global allocator. `Counting` uses atomics and a `Cell` in a `thread_local!`, and `try_with`, which returns an error where `with` would panic."
```

```quiz
id: thread-count
question: "Why does the test `a_line_seen_before_allocates_nothing` use `thread_allocations()` rather than the process-wide `counts()`?"
options:
  - text: "`cargo test` runs tests on several threads at once, so the process-wide count includes allocations of other tests running at the same time"
    correct: true
  - text: "`counts()` doesn't count allocations made in a dev build"
    why: "The allocator counts in every build. The problem is whose allocations get counted."
  - text: "Atomics can't be read from a test"
    why: "They can. Their values just include every thread's allocations."
explain: "A per-thread count only sees the allocations of the code the test runs. With the process-wide count, the test would fail now and then, depending on what ran next to it."
```

```quiz
id: bump-time
question: "With the bump allocator, the first build ran a quarter fewer instructions than with `System`, and was no faster. Which explains it?"
options:
  - text: "Nothing is freed, so every allocation is fresh memory: 3,368 page faults instead of 101, kernel work that cachegrind doesn't count, and memory that isn't in the CPU's cache yet"
    correct: true
  - text: "The bump allocator's atomics are slower than `malloc`'s locks"
    why: "The bump allocator's own code was a small part of the profile. The cost was in the memory it handed out, not in handing it out."
  - text: "The two builds ran different code, because the feature changes the program"
    why: "The output and the allocation counts were identical: the same code made the same requests."
explain: "`malloc` reuses the blocks the program just freed, still in the cache. Peak memory said the same: 25,216 kB with the bump allocator, 1,928 kB with `System`."
```

```quiz
id: read-line
question: "What does `reader.read_line(&mut line)` followed by `line.clear()` save, compared with `for line in reader.lines()`?"
options:
  - text: "One allocation per line: `lines()` returns each line as a new `String`, while `clear` empties `line` but keeps its buffer for the next one"
    correct: true
  - text: "Nothing: `read_line` also returns a new `String`"
    why: "`read_line` appends to the `String` you pass it and returns the number of bytes read."
  - text: "The `\\n`, which `read_line` doesn't copy"
    why: "`read_line` keeps the `\\n`. The loop drops it with `trim_end()`, which borrows and doesn't allocate."
explain: "The count went from 401,423 to 301,040. The Performance Book: this \"reduces the number of allocations to at most a handful, and possibly just one.\""
```

```quiz
id: collect-capacity
question: "`line.split(' ').collect::<Vec<&str>>()` on a line with five fields makes two allocations. Why two?"
options:
  - text: "`split` can't say how many fields are coming, so the `Vec` starts with room for 4, and the fifth field makes it grow to 8"
    correct: true
  - text: "One for the `Vec` and one for the `&str`s"
    why: "A `&str` borrows from the line. Only the `Vec`'s buffer is allocated: once at 4 slots, then again at 8."
  - text: "`collect` always allocates twice"
    why: "With `Vec::with_capacity(5)` and `extend`, the same five fields took one allocation."
explain: "The growth goes 0, 4, 8, 16. `with_capacity(5)` asks for exactly 5 slots, and the iterator with `next` and `nth` needs no `Vec` at all."
```

```quiz
id: cow-entry
question: "`normalize` returned `Cow<str>`, borrowed for paths already in normal form, and the count stayed at 101,040. Why?"
options:
  - text: "`entry` needs an owned `String` key, so `into_owned()` cloned every borrowed path: the allocation moved from `normalize` to the call site"
    correct: true
  - text: "`Cow` always allocates when it's created"
    why: "`Cow::Borrowed` holds a `&str` and allocates nothing. The allocation was in `into_owned`."
  - text: "The compiler turned the `Cow` back into a `String`"
    why: "The code itself asked for a `String`: `into_owned` \"Clones the data if it is not already owned.\""
explain: "Looking the path up with `get_mut(&*path)` first, and calling `into_owned` only in the `None` arm, made the count drop to 13,699."
```

```quiz
id: alignment
question: "The final bump build ran 4.4 million more instructions than the `System` build, mostly in `from_utf8` and `memchr`. What showed the cause?"
options:
  - text: "Rounding every bump allocation up to 16, as `malloc` does: the count dropped to 132 million, below `System`'s, because `line`'s buffer then started at an address those word-at-a-time loops could start on"
    correct: true
  - text: "Nothing: instruction counts vary from run to run"
    why: "Cachegrind's counts hardly vary. The diff named the same two functions every time."
  - text: "Turning off the counting allocator"
    why: "Both builds count the same way. The difference was where the bump allocator put each block."
explain: "A `String` asks for alignment 1, and the bump allocator gave exactly that. glibc's `malloc` returns multiples of 16 whatever is asked, which is what `memchr`'s and `from_utf8`'s fast paths need."
```
## Practice

```task
id: allocations
title: Cut a word counter's allocations from 24 a line to almost none
goal: |
  `~/lab/wordfreq` counts the words in `words.txt`, 40,000 lines of text, ignoring case and the punctuation around each word. It prints how many distinct words there are and the ten most common. It allocates 951,526 blocks doing it, about 24 per line. Bring that down:

  - The output has to stay exactly the same.
  - The release build, run on `words.txt` under valgrind's DHAT, has to allocate fewer than 50,000 blocks in all.
  - `normalize` has to return a `Cow<str>`, borrowed from its argument when the word needs no lowercasing.
hints:
  - "Count first: `cargo build --release`, then `valgrind --tool=dhat --dhat-out-file=/dev/null target/release/wordfreq words.txt`. The `Total:` line on stderr has the blocks."
  - "Per line, `lines()` allocates a `String`, and `collect` a `Vec<String>` that grows as words go in. `read_line` into one `String` that you `clear` after each line, and a `for` loop straight over `line.split_whitespace().map(normalize)`, remove both."
  - "Per word, `normalize` returns a new `String`, and `entry(word.clone())` makes another. `trim_matches` returns a slice of the word, so `normalize` can return `Cow::Borrowed` of it, and `Cow::Owned(word.to_lowercase())` only when `word.chars().any(char::is_uppercase)`."
  - "`entry` needs an owned key for every word. Look the word up with `counts.get_mut(&*word)` first, and `insert(word.into_owned(), 1)` only when that returns `None`."
folder: /home/learner/lab/wordfreq
setup: |
  if [ ! -e /home/learner/lab/wordfreq/Cargo.toml ]; then
    mkdir -p /home/learner/lab/wordfreq/src
    cd /home/learner/lab/wordfreq
    printf '[package]\nname = "wordfreq"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    python3 - <<'PY'
  words = ("the of and to in is it that was for on are with as his they be at one have this from or had by not "
           "word but what some we can out other were all there when up use your how said an each she which do "
           "their time if will way about many then them write would like so these her long make thing see him "
           "two has look more day could go come did number sound no most people my over know water than call "
           "first who may down side been now find").split()
  x = 2463534242
  def rnd():
      global x
      x ^= (x << 13) & 0xFFFFFFFF
      x ^= x >> 17
      x ^= (x << 5) & 0xFFFFFFFF
      return x
  with open('words.txt', 'w') as f:
      for i in range(40000):
          ws = []
          for j in range(8 + rnd() % 5):
              w = words[rnd() % len(words)]
              if rnd() % 10 == 0:
                  w += ','
              ws.append(w)
          ws[0] = ws[0].capitalize()
          ws[-1] += '.'
          f.write(' '.join(ws) + '\n')
  PY
    cat > src/main.rs <<'RS'
  //! Word frequencies: the most common words in a text file, ignoring case and punctuation.

  use std::collections::HashMap;
  use std::env;
  use std::fs::File;
  use std::io::{self, BufRead, BufReader};

  /// A word in its usual form: without the punctuation around it, and lowercase.
  fn normalize(word: &str) -> String {
      word.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase()
  }

  fn main() -> io::Result<()> {
      let file = env::args().nth(1).expect("usage: wordfreq FILE");
      let reader = BufReader::new(File::open(file)?);
      let mut counts: HashMap<String, usize> = HashMap::new();
      for line in reader.lines() {
          let line = line?;
          let words: Vec<String> = line.split_whitespace().map(normalize).collect();
          for word in words {
              if !word.is_empty() {
                  *counts.entry(word.clone()).or_insert(0) += 1;
              }
          }
      }
      let mut top: Vec<(&String, &usize)> = counts.iter().collect();
      top.sort_by(|a, b| b.1.cmp(a.1).then(a.0.cmp(b.0)));
      println!("{} distinct words", counts.len());
      for (word, count) in top.iter().take(10) {
          println!("{count} {word}");
      }
      Ok(())
  }
  RS
  fi
checks:
  - name: The output is the same, with fewer than 50,000 blocks allocated
    run: |
      rm -rf /var/tmp/wordfreq-probe && mkdir -p /var/tmp/wordfreq-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/wordfreq/ /var/tmp/wordfreq-probe/
      cd /var/tmp/wordfreq-probe
      log=$(cargo build --offline -q --release --target-dir /var/tmp/wordfreq-target 2>&1) || { echo "wordfreq doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      [ -f words.txt ] || { echo "there is no words.txt"; exit 0; }
      expected=$(printf '%s\n' '96 distinct words' '4298 were' '4281 or' '4272 word' '4270 has' '4269 have' '4268 sound' '4266 will' '4255 down' '4248 water' '4247 make')
      out=$(/var/tmp/wordfreq-target/release/wordfreq words.txt 2>/dev/null)
      if [ "$out" = "$expected" ]; then same=same; else same=different; fi
      blocks=$(valgrind --tool=dhat --dhat-out-file=/dev/null /var/tmp/wordfreq-target/release/wordfreq words.txt 2>&1 >/dev/null | sed -n 's/.*Total:.* in \([0-9,]*\) blocks.*/\1/p' | tr -d ,)
      if [ "${blocks:-0}" -gt 0 ] && [ "$blocks" -lt 50000 ]; then few=yes; else few="no, ${blocks:-no count}"; fi
      echo "output: $same; fewer than 50,000 blocks: $few"
    expect: "output: same; fewer than 50,000 blocks: yes"
    timeout: 300
  - name: normalize returns a Cow<str>
    run: |
      python3 - <<'PY'
      import re
      try:
          s = open('/home/learner/lab/wordfreq/src/main.rs').read()
      except OSError:
          print('there is no src/main.rs')
          raise SystemExit
      m = re.search(r"fn\s+normalize\s*(?:<[^>]*>)?\s*\(([^)]*)\)\s*->\s*([^{]+?)\s*(?:where[^{]*)?\{", s)
      if m is None:
          print('there is no fn normalize')
      else:
          ret = re.sub(r'\s+', '', m.group(2))
          if re.fullmatch(r"(?:std::borrow::)?Cow<(?:'\w+,)?str>", ret):
              print('normalize returns Cow<str>')
          else:
              print(f'normalize returns {ret}')
      PY
    expect: "normalize returns Cow<str>"
solution: |
  cd /home/learner/lab/wordfreq
  python3 - <<'PY'
  p = 'src/main.rs'
  s = open(p).read()
  for a, b in [
      ('use std::collections::HashMap;', 'use std::borrow::Cow;\nuse std::collections::HashMap;'),
      ('''fn normalize(word: &str) -> String {
      word.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase()
  }''', '''fn normalize(word: &str) -> Cow<'_, str> {
      let word = word.trim_matches(|c: char| !c.is_alphanumeric());
      if word.chars().any(char::is_uppercase) {
          Cow::Owned(word.to_lowercase())
      } else {
          Cow::Borrowed(word)
      }
  }'''),
      ('    let reader = BufReader::new(File::open(file)?);', '    let mut reader = BufReader::new(File::open(file)?);'),
      ('''    for line in reader.lines() {
          let line = line?;
          let words: Vec<String> = line.split_whitespace().map(normalize).collect();
          for word in words {
              if !word.is_empty() {
                  *counts.entry(word.clone()).or_insert(0) += 1;
              }
          }
      }''', '''    let mut line = String::new();
      while reader.read_line(&mut line)? != 0 {
          for word in line.split_whitespace().map(normalize) {
              if word.is_empty() {
                  continue;
              }
              match counts.get_mut(&*word) {
                  Some(count) => *count += 1,
                  None => {
                      counts.insert(word.into_owned(), 1);
                  }
              }
          }
          line.clear();
      }'''),
  ]:
      s = s.replace(a, b, 1)
  open(p, 'w').write(s)
  PY
  cargo build --release
  valgrind --tool=dhat --dhat-out-file=/dev/null target/release/wordfreq words.txt
```

```task
id: counting
title: Write a global allocator that tracks live and peak memory
goal: |
  `~/lab/allocstats` builds a list of 10,000 names and reports what it cost, with a global allocator from `src/counting.rs`. That allocator passes every request on to `System`, but counts nothing: its three functions return 0. Make them right, in `src/counting.rs` only:

  - `allocations()`: how many times `alloc`, `alloc_zeroed` and `realloc` have succeeded, a `realloc` counting as one.
  - `live_bytes()`: the bytes allocated and not freed yet. `alloc` and `alloc_zeroed` add the layout's size, `dealloc` takes it away, and a `realloc` changes it from the old size to the new one in one step.
  - `peak_bytes()`: the highest value `live_bytes()` has had.
  - Implement `realloc` and `alloc_zeroed` by passing them on to `System`, rather than leaving the trait's defaults.
  - The counts have to stay right when several threads allocate at once, and the allocator must never allocate or panic.

  Keep the names: the unit struct `Counting` and the three functions. The checks compile `src/counting.rs` into a program of their own, and allocate known sizes through it.
hints:
  - "One `static` `AtomicUsize` per number, updated with `fetch_add` and `fetch_sub`, and read with `load`. A `Relaxed` ordering is enough for counters. Plain `static mut` numbers lose updates when two threads add at once."
  - "Count only when the pointer that comes back isn't null: a null pointer means the request failed and nothing was allocated."
  - "For `realloc`, add `new_size - layout.size()` when it grows, and subtract `layout.size() - new_size` when it shrinks. Adding the new size and then subtracting the old one would make the peak count both blocks at once."
  - "`fetch_add` returns the value before the addition, so the new live total is that plus what you added. `PEAK.fetch_max(total, Relaxed)` raises the peak only if the total is higher."
folder: /home/learner/lab/allocstats
setup: |
  if [ ! -e /home/learner/lab/allocstats/Cargo.toml ]; then
    mkdir -p /home/learner/lab/allocstats/src
    cd /home/learner/lab/allocstats
    printf '[package]\nname = "allocstats"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! What a list of 10,000 names costs on the heap, by the numbers of a counting allocator.

  mod counting;

  #[global_allocator]
  static GLOBAL: counting::Counting = counting::Counting;

  fn main() {
      let (allocations, live) = (counting::allocations(), counting::live_bytes());
      let names: Vec<String> = (0..10_000).map(|i| format!("name-{i}")).collect();
      let built = (counting::allocations() - allocations, counting::live_bytes() as i64 - live as i64);
      drop(names);
      // Measured before printing: the first println! allocates the buffer stdout writes through.
      let left = counting::live_bytes() as i64 - live as i64;
      println!("building the list: {} allocations, {} bytes live", built.0, built.1);
      println!("after dropping it: {left} bytes live");
      println!("peak: {} bytes", counting::peak_bytes());
  }
  RS
    cat > src/counting.rs <<'RS'
  //! A global allocator that counts. It passes every request on to the system allocator, but
  //! doesn't count anything yet.

  use std::alloc::{GlobalAlloc, Layout, System};

  pub struct Counting;

  unsafe impl GlobalAlloc for Counting {
      unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
          unsafe { System.alloc(layout) }
      }

      unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
          unsafe { System.dealloc(ptr, layout) }
      }
  }

  /// How many times `alloc`, `alloc_zeroed` and `realloc` have succeeded.
  pub fn allocations() -> usize {
      0
  }

  /// The bytes allocated and not freed yet.
  pub fn live_bytes() -> usize {
      0
  }

  /// The highest value `live_bytes` has had.
  pub fn peak_bytes() -> usize {
      0
  }
  RS
  fi
checks:
  - name: alloc, alloc_zeroed and realloc each count as one allocation
    run: |
      P=/var/tmp/allocstats-probe; rm -rf $P; mkdir -p $P
      [ -f /home/learner/lab/allocstats/src/counting.rs ] || { echo "there is no src/counting.rs"; exit 0; }
      cat > $P/probe.rs <<'RS'
      #[path = "/home/learner/lab/allocstats/src/counting.rs"]
      mod counting;

      use std::hint::black_box;

      #[global_allocator]
      static GLOBAL: counting::Counting = counting::Counting;

      fn d(a: usize, b: usize) -> i64 {
          a as i64 - b as i64
      }

      fn main() {
          let (a0, l0) = (counting::allocations(), counting::live_bytes());
          let mut v: Vec<u8> = Vec::with_capacity(1 << 20);
          black_box(&mut v);
          let (a1, l1) = (counting::allocations(), counting::live_bytes());
          v.reserve_exact(3 << 20);
          black_box(&mut v);
          let (a2, l2) = (counting::allocations(), counting::live_bytes());
          drop(v);
          let (a3, l3, p3) = (counting::allocations(), counting::live_bytes(), counting::peak_bytes());
          let z = vec![0u8; 5000];
          black_box(&z);
          let (a4, l4) = (counting::allocations(), counting::live_bytes());
          drop(z);
          let l5 = counting::live_bytes();
          println!("alloc: {} allocations, {} bytes", d(a1, a0), d(l1, l0));
          println!("realloc: {} allocations, {} bytes", d(a2, a0), d(l2, l0));
          println!("dealloc: {} allocations, {} bytes", d(a3, a0), d(l3, l0));
          println!("peak: {} bytes over the start", d(p3, l0));
          println!("alloc_zeroed: {} allocations, {} bytes, then {} bytes", d(a4, a3), d(l4, l3), d(l5, l3));
          let (a6, l6) = (counting::allocations(), counting::live_bytes());
          let threads: Vec<_> = (0..4)
              .map(|_| std::thread::spawn(|| for i in 0..20_000u64 { black_box(Box::new(black_box(i))); }))
              .collect();
          for t in threads {
              t.join().unwrap();
          }
          let (a7, l7) = (counting::allocations(), counting::live_bytes());
          let n = d(a7, a6);
          let n = if n >= 80_000 { "at least 80,000".to_string() } else { n.to_string() };
          println!("threads: {n} allocations, {} bytes", d(l7, l6));
      }
      RS
      log=$(rustc --edition 2024 -o $P/probe $P/probe.rs 2>&1) || { echo "src/counting.rs doesn't compile into the probe: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      out=$($P/probe 2>&1); st=$?
      a=$(printf '%s\n' "$out" | sed -n 's/^alloc: \([-0-9]*\) allocations.*/\1/p')
      r=$(printf '%s\n' "$out" | sed -n 's/^realloc: \([-0-9]*\) allocations.*/\1/p')
      z=$(printf '%s\n' "$out" | sed -n 's/^alloc_zeroed: \([-0-9]*\) allocations.*/\1/p')
      echo "alloc counts ${a:-?}, then realloc ${r:-?} in all, alloc_zeroed ${z:-?}"
    expect: "alloc counts 1, then realloc 2 in all, alloc_zeroed 1"
    timeout: 120
  - name: live_bytes follows alloc, realloc, dealloc and alloc_zeroed
    run: |
      P=/var/tmp/allocstats-probe; rm -rf $P; mkdir -p $P
      [ -f /home/learner/lab/allocstats/src/counting.rs ] || { echo "there is no src/counting.rs"; exit 0; }
      cat > $P/probe.rs <<'RS'
      #[path = "/home/learner/lab/allocstats/src/counting.rs"]
      mod counting;

      use std::hint::black_box;

      #[global_allocator]
      static GLOBAL: counting::Counting = counting::Counting;

      fn d(a: usize, b: usize) -> i64 {
          a as i64 - b as i64
      }

      fn main() {
          let (a0, l0) = (counting::allocations(), counting::live_bytes());
          let mut v: Vec<u8> = Vec::with_capacity(1 << 20);
          black_box(&mut v);
          let (a1, l1) = (counting::allocations(), counting::live_bytes());
          v.reserve_exact(3 << 20);
          black_box(&mut v);
          let (a2, l2) = (counting::allocations(), counting::live_bytes());
          drop(v);
          let (a3, l3, p3) = (counting::allocations(), counting::live_bytes(), counting::peak_bytes());
          let z = vec![0u8; 5000];
          black_box(&z);
          let (a4, l4) = (counting::allocations(), counting::live_bytes());
          drop(z);
          let l5 = counting::live_bytes();
          println!("alloc: {} allocations, {} bytes", d(a1, a0), d(l1, l0));
          println!("realloc: {} allocations, {} bytes", d(a2, a0), d(l2, l0));
          println!("dealloc: {} allocations, {} bytes", d(a3, a0), d(l3, l0));
          println!("peak: {} bytes over the start", d(p3, l0));
          println!("alloc_zeroed: {} allocations, {} bytes, then {} bytes", d(a4, a3), d(l4, l3), d(l5, l3));
          let (a6, l6) = (counting::allocations(), counting::live_bytes());
          let threads: Vec<_> = (0..4)
              .map(|_| std::thread::spawn(|| for i in 0..20_000u64 { black_box(Box::new(black_box(i))); }))
              .collect();
          for t in threads {
              t.join().unwrap();
          }
          let (a7, l7) = (counting::allocations(), counting::live_bytes());
          let n = d(a7, a6);
          let n = if n >= 80_000 { "at least 80,000".to_string() } else { n.to_string() };
          println!("threads: {n} allocations, {} bytes", d(l7, l6));
      }
      RS
      log=$(rustc --edition 2024 -o $P/probe $P/probe.rs 2>&1) || { echo "src/counting.rs doesn't compile into the probe: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      out=$($P/probe 2>&1); st=$?
      a=$(printf '%s\n' "$out" | sed -n 's/^alloc: .*, \([-0-9]*\) bytes$/\1/p')
      r=$(printf '%s\n' "$out" | sed -n 's/^realloc: .*, \([-0-9]*\) bytes$/\1/p')
      d=$(printf '%s\n' "$out" | sed -n 's/^dealloc: .*, \([-0-9]*\) bytes$/\1/p')
      z=$(printf '%s\n' "$out" | sed -n 's/^alloc_zeroed: .*, \([-0-9]*\) bytes, then \([-0-9]*\) bytes$/\1, then \2/p')
      echo "live bytes: 1 MiB block ${a:-?}, grown to ${r:-?}, freed ${d:-?}; zeroed ${z:-?}"
    expect: "live bytes: 1 MiB block 1048576, grown to 3145728, freed 0; zeroed 5000, then 0"
    timeout: 120
  - name: peak_bytes is the most live bytes there have been
    run: |
      P=/var/tmp/allocstats-probe; rm -rf $P; mkdir -p $P
      [ -f /home/learner/lab/allocstats/src/counting.rs ] || { echo "there is no src/counting.rs"; exit 0; }
      cat > $P/probe.rs <<'RS'
      #[path = "/home/learner/lab/allocstats/src/counting.rs"]
      mod counting;

      use std::hint::black_box;

      #[global_allocator]
      static GLOBAL: counting::Counting = counting::Counting;

      fn d(a: usize, b: usize) -> i64 {
          a as i64 - b as i64
      }

      fn main() {
          let (a0, l0) = (counting::allocations(), counting::live_bytes());
          let mut v: Vec<u8> = Vec::with_capacity(1 << 20);
          black_box(&mut v);
          let (a1, l1) = (counting::allocations(), counting::live_bytes());
          v.reserve_exact(3 << 20);
          black_box(&mut v);
          let (a2, l2) = (counting::allocations(), counting::live_bytes());
          drop(v);
          let (a3, l3, p3) = (counting::allocations(), counting::live_bytes(), counting::peak_bytes());
          let z = vec![0u8; 5000];
          black_box(&z);
          let (a4, l4) = (counting::allocations(), counting::live_bytes());
          drop(z);
          let l5 = counting::live_bytes();
          println!("alloc: {} allocations, {} bytes", d(a1, a0), d(l1, l0));
          println!("realloc: {} allocations, {} bytes", d(a2, a0), d(l2, l0));
          println!("dealloc: {} allocations, {} bytes", d(a3, a0), d(l3, l0));
          println!("peak: {} bytes over the start", d(p3, l0));
          println!("alloc_zeroed: {} allocations, {} bytes, then {} bytes", d(a4, a3), d(l4, l3), d(l5, l3));
          let (a6, l6) = (counting::allocations(), counting::live_bytes());
          let threads: Vec<_> = (0..4)
              .map(|_| std::thread::spawn(|| for i in 0..20_000u64 { black_box(Box::new(black_box(i))); }))
              .collect();
          for t in threads {
              t.join().unwrap();
          }
          let (a7, l7) = (counting::allocations(), counting::live_bytes());
          let n = d(a7, a6);
          let n = if n >= 80_000 { "at least 80,000".to_string() } else { n.to_string() };
          println!("threads: {n} allocations, {} bytes", d(l7, l6));
      }
      RS
      log=$(rustc --edition 2024 -o $P/probe $P/probe.rs 2>&1) || { echo "src/counting.rs doesn't compile into the probe: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      out=$($P/probe 2>&1); st=$?
      p=$(printf '%s\n' "$out" | sed -n 's/^peak: \([-0-9]*\) bytes.*/\1/p')
      echo "peak over the start: ${p:-?}"
    expect: "peak over the start: 3145728"
    timeout: 120
  - name: The counts stay right with four threads allocating at once
    run: |
      P=/var/tmp/allocstats-probe; rm -rf $P; mkdir -p $P
      [ -f /home/learner/lab/allocstats/src/counting.rs ] || { echo "there is no src/counting.rs"; exit 0; }
      cat > $P/probe.rs <<'RS'
      #[path = "/home/learner/lab/allocstats/src/counting.rs"]
      mod counting;

      use std::hint::black_box;

      #[global_allocator]
      static GLOBAL: counting::Counting = counting::Counting;

      fn d(a: usize, b: usize) -> i64 {
          a as i64 - b as i64
      }

      fn main() {
          let (a0, l0) = (counting::allocations(), counting::live_bytes());
          let mut v: Vec<u8> = Vec::with_capacity(1 << 20);
          black_box(&mut v);
          let (a1, l1) = (counting::allocations(), counting::live_bytes());
          v.reserve_exact(3 << 20);
          black_box(&mut v);
          let (a2, l2) = (counting::allocations(), counting::live_bytes());
          drop(v);
          let (a3, l3, p3) = (counting::allocations(), counting::live_bytes(), counting::peak_bytes());
          let z = vec![0u8; 5000];
          black_box(&z);
          let (a4, l4) = (counting::allocations(), counting::live_bytes());
          drop(z);
          let l5 = counting::live_bytes();
          println!("alloc: {} allocations, {} bytes", d(a1, a0), d(l1, l0));
          println!("realloc: {} allocations, {} bytes", d(a2, a0), d(l2, l0));
          println!("dealloc: {} allocations, {} bytes", d(a3, a0), d(l3, l0));
          println!("peak: {} bytes over the start", d(p3, l0));
          println!("alloc_zeroed: {} allocations, {} bytes, then {} bytes", d(a4, a3), d(l4, l3), d(l5, l3));
          let (a6, l6) = (counting::allocations(), counting::live_bytes());
          let threads: Vec<_> = (0..4)
              .map(|_| std::thread::spawn(|| for i in 0..20_000u64 { black_box(Box::new(black_box(i))); }))
              .collect();
          for t in threads {
              t.join().unwrap();
          }
          let (a7, l7) = (counting::allocations(), counting::live_bytes());
          let n = d(a7, a6);
          let n = if n >= 80_000 { "at least 80,000".to_string() } else { n.to_string() };
          println!("threads: {n} allocations, {} bytes", d(l7, l6));
      }
      RS
      log=$(rustc --edition 2024 -o $P/probe $P/probe.rs 2>&1) || { echo "src/counting.rs doesn't compile into the probe: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      out=$($P/probe 2>&1); st=$?
      printf '%s\n' "$out" | grep '^threads:' || echo "the probe stopped before the threads were done: $(printf '%s\n' "$out" | grep -m 1 -E 'panicked|error' || echo "exit status $st")"
    expect: "threads: at least 80,000 allocations, 0 bytes"
    timeout: 120
  - name: allocstats builds, and dropping the list frees all of it
    run: |
      cd /home/learner/lab/allocstats
      log=$(cargo build --offline -q 2>&1) || { echo "allocstats doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      target/debug/allocstats 2>&1 | grep '^after dropping it' || echo "allocstats printed no 'after dropping it' line"
    expect: "after dropping it: 0 bytes live"
    timeout: 120
solution: |
  cd /home/learner/lab/allocstats
  cat > src/counting.rs <<'RS'
  //! A global allocator that counts allocations, the bytes they hold, and the most bytes held at once.
  //! Every request goes on to the system allocator.

  use std::alloc::{GlobalAlloc, Layout, System};
  use std::sync::atomic::{AtomicUsize, Ordering::Relaxed};

  pub struct Counting;

  static ALLOCATIONS: AtomicUsize = AtomicUsize::new(0);
  static LIVE: AtomicUsize = AtomicUsize::new(0);
  static PEAK: AtomicUsize = AtomicUsize::new(0);

  /// Adds `by` to the live bytes, and raises the peak if the new total is higher.
  fn grow(by: usize) {
      let live = LIVE.fetch_add(by, Relaxed) + by;
      PEAK.fetch_max(live, Relaxed);
  }

  unsafe impl GlobalAlloc for Counting {
      unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
          let ptr = unsafe { System.alloc(layout) };
          if !ptr.is_null() {
              ALLOCATIONS.fetch_add(1, Relaxed);
              grow(layout.size());
          }
          ptr
      }

      unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
          let ptr = unsafe { System.alloc_zeroed(layout) };
          if !ptr.is_null() {
              ALLOCATIONS.fetch_add(1, Relaxed);
              grow(layout.size());
          }
          ptr
      }

      unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
          unsafe { System.dealloc(ptr, layout) };
          LIVE.fetch_sub(layout.size(), Relaxed);
      }

      unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
          let new = unsafe { System.realloc(ptr, layout, new_size) };
          if !new.is_null() {
              ALLOCATIONS.fetch_add(1, Relaxed);
              if new_size > layout.size() {
                  grow(new_size - layout.size());
              } else {
                  LIVE.fetch_sub(layout.size() - new_size, Relaxed);
              }
          }
          new
      }
  }

  /// How many times `alloc`, `alloc_zeroed` and `realloc` have succeeded.
  pub fn allocations() -> usize {
      ALLOCATIONS.load(Relaxed)
  }

  /// The bytes allocated and not freed yet.
  pub fn live_bytes() -> usize {
      LIVE.load(Relaxed)
  }

  /// The highest value `live_bytes` has had.
  pub fn peak_bytes() -> usize {
      PEAK.load(Relaxed)
  }
  RS
  cargo run
```
