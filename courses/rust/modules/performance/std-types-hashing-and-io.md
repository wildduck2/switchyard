---
id: std-types-hashing-and-io
title: "std types, hashing and I/O"
summary: "Much of a program's time can go to the standard library's defaults rather than to its own code: an error message built for every line that never fails, a hasher made to resist attacks hashing plain integers, a `println!` that makes a system call per line, and a `String` checked for UTF-8 that was only ever ASCII. This lesson takes one log report through each of those, measuring the instructions, allocations, write calls and time at every step, then times the `Vec` and `VecDeque` methods that do the same job at very different costs."
minutes: 45
objectives:
  - "Spot an eager argument such as `ok_or(format!(...))` in a profile, and make it lazy with `ok_or_else`"
  - "Explain why `HashMap`'s default hasher is slow for small keys, and when a faster one such as `FxHashMap` is safe to use"
  - "Switch a program to `FxHashMap` with `cargo add rustc-hash`, and keep the default types out with Clippy's `disallowed-types`"
  - "Count a program's write system calls, and cut them with `stdout().lock()` and a `BufWriter`, flushed explicitly"
  - "Read input as bytes with `BufRead::read_until`, and parse numbers from them without a `String`"
  - "Pick `vec![0; n]`, `swap_remove` or a `VecDeque` over the slower ways to do the same job"
sources:
  - title: "The Rust Performance Book: Hashing"
    url: https://nnethercote.github.io/perf-book/hashing.html
  - title: "The Rust Performance Book: Standard Library Types"
    url: https://nnethercote.github.io/perf-book/standard-library-types.html
  - title: "The Rust Performance Book: I/O"
    url: https://nnethercote.github.io/perf-book/io.html
  - title: "std::collections::HashMap"
    url: https://doc.rust-lang.org/std/collections/struct.HashMap.html
  - title: "std::hash::RandomState"
    url: https://doc.rust-lang.org/std/hash/struct.RandomState.html
  - title: "rustc-hash"
    url: https://docs.rs/rustc-hash/latest/rustc_hash/
  - title: "std::io::Stdout"
    url: https://doc.rust-lang.org/std/io/struct.Stdout.html
  - title: "std::io::BufWriter"
    url: https://doc.rust-lang.org/std/io/struct.BufWriter.html
  - title: "std::io::BufRead"
    url: https://doc.rust-lang.org/std/io/trait.BufRead.html
  - title: "std::option::Option"
    url: https://doc.rust-lang.org/std/option/enum.Option.html
  - title: "std::collections::VecDeque"
    url: https://doc.rust-lang.org/std/collections/struct.VecDeque.html
resources:
  - title: "ahash"
    url: https://docs.rs/ahash/latest/ahash/
    kind: docs
    note: "A fast hasher that is still keyed at random, using the CPU's AES instructions where it has them. Its documentation compares hash functions and explains which attacks each one resists."
  - title: "Clippy lints: disallowed_types"
    url: https://rust-lang.github.io/rust-clippy/master/index.html#disallowed_types
    kind: reference
    note: "The lint behind `disallowed-types` in `clippy.toml`, and its sibling `disallowed_methods`, for keeping a project off types and functions it has replaced."
  - title: "std::io::LineWriter"
    url: https://doc.rust-lang.org/std/io/struct.LineWriter.html
    kind: reference
    note: "The writer `Stdout` wraps: it flushes at each newline. Wrap a file in one when you want a line to reach the file as soon as it's written, as in a log."
  - title: "parking_lot"
    url: https://docs.rs/parking_lot/latest/parking_lot/
    kind: docs
    note: "Alternatives to std's `Mutex`, `RwLock`, `Condvar` and `Once`. The Performance Book's advice is to measure before switching, since std's own have improved on most platforms."
---
## The cost of defaults

The earlier lessons found the hot spots in a program's own code. This one is about the standard library's defaults, which a program pays for without its source ever saying so:

- `ok_or(format!(...))` builds its error message every time, even when nothing goes wrong.
- `HashMap` hashes every key with an algorithm chosen to stand up to attackers, which costs more than a plain integer key needs.
- `println!` makes one system call per line.
- `lines()` checks every line for valid UTF-8 and copies it into a new `String`, even when the input is plain ASCII digits.

None of them is wrong. Each is a safe default, and the Rust Performance Book's chapters on Standard Library Types, Hashing and I/O describe when to change it. This lesson changes them one at a time in one program, and measures what each change is worth.

## A visit log

`~/lab/visits` reads a web server's visit log and reports, for each user, how many visits they made and how long a visit took on average:

```console runnable
$ cargo new -q visits
$ cat src/main.rs
//! Visits: per-user totals from a web server's visit log.

use std::collections::HashMap;
use std::env;
use std::error::Error;
use std::fs::{self, File};
use std::io::{self, BufRead, BufReader, BufWriter, Write};
use std::time::Instant;

/// One user's totals.
#[derive(Default)]
struct Totals {
    visits: u32,
    millis: u64,
}

/// Writes `n` lines of `USER PAGE MILLIS`, from a fixed xorshift sequence.
fn generate(n: usize, file: &str) -> io::Result<()> {
    let mut out = BufWriter::new(File::create(file)?);
    let mut x: u64 = 0x2545_F491_4F6C_DD1D;
    let mut next = || {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        x
    };
    for _ in 0..n {
        let user = 1_000_000_000 + next() % 50_000 * 7919;
        let page = next() % 40;
        let millis = 5 + next() % 2000;
        writeln!(out, "{user} /page/{page} {millis}")?;
    }
    out.flush()
}

/// Parses one line, the `n`th, into a user id and a duration in milliseconds.
fn parse(line: &str, n: usize) -> Result<(u64, u64), String> {
    let mut fields = line.split(' ');
    let user = fields.next().ok_or(format!("line {n}: no user"))?;
    let _page = fields.next().ok_or(format!("line {n}: no page"))?;
    let millis = fields.next().ok_or(format!("line {n}: no time"))?;
    let user = user
        .parse()
        .map_err(|e| format!("line {n}: bad user: {e}"))?;
    let millis = millis
        .parse()
        .map_err(|e| format!("line {n}: bad time: {e}"))?;
    Ok((user, millis))
}

/// Prints each user's number of visits and mean visit time, in order of user id.
fn report(file: &str) -> Result<(), Box<dyn Error>> {
    let reader = BufReader::new(File::open(file)?);
    let mut totals: HashMap<u64, Totals> = HashMap::new();
    for (i, line) in reader.lines().enumerate() {
        let (user, millis) = parse(&line?, i + 1)?;
        let t = totals.entry(user).or_default();
        t.visits += 1;
        t.millis += millis;
    }
    let mut users: Vec<(u64, Totals)> = totals.into_iter().collect();
    users.sort_unstable_by_key(|&(user, _)| user);
    for (user, t) in &users {
        println!("{user} {} {}", t.visits, t.millis / t.visits as u64);
    }
    Ok(())
}

/// The number of write system calls this process has made so far.
fn write_calls() -> u64 {
    let io = fs::read_to_string("/proc/self/io").unwrap_or_default();
    io.lines()
        .find_map(|l| l.strip_prefix("syscw: "))
        .and_then(|v| v.parse().ok())
        .unwrap_or(0)
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<String> = env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("gen") => generate(args[2].parse()?, &args[3])?,
        Some("report") => {
            let start = Instant::now();
            report(&args[2])?;
            let took = start.elapsed();
            eprintln!(
                "took {:.1} ms, {} write calls",
                took.as_secs_f64() * 1000.0,
                write_calls()
            );
        }
        _ => return Err("usage: visits gen N FILE | visits report FILE".into()),
    }
    Ok(())
}
```

- `Totals` holds one user's counts: `visits`, and `millis`, the total time of those visits in milliseconds. `#[derive(Default)]` lets `or_default()` make a new one with both at zero.
- `generate` writes the test log: `n` lines of `USER PAGE MILLIS`. A xorshift generator, three shifts and XORs on a `u64`, gives the same numbers on every run, so every run in this lesson reads the same file. User ids are 1,000,000,000 plus a multiple of 7,919, from 50,000 possibilities, so each user is a 10-digit number.
- `parse` splits one line at spaces, and turns the first and third fields into numbers. Each `?` returns early with a message that names the line, `n`.
  - `fields.next()` returns an `Option<&str>`, and `ok_or(...)` turns it into a `Result`: `Ok` with the field, or `Err` with the message if the line ran out of fields.
  - `user.parse()` returns a `Result` too, and `map_err` turns its error into a message. `rustfmt` split those two chains over three lines each.
- `report` reads the file line by line with `BufReader` and `lines()`, adds each line to its user's `Totals` in a `HashMap<u64, Totals>`, then sorts the users by id and prints one line per user with `println!`.
- `write_calls` reads `/proc/self/io`, where Linux keeps a few I/O counters for each process. `syscw` is the number of write system calls the process has made. The program reads it at the end, so `report` can say how many it made.
- `main` runs `gen N FILE` or `report FILE`. `report` times itself with `Instant`, and prints the time and the write calls to stderr with `eprintln!`, so they don't mix with the report on stdout.

[[collections]] covered `HashMap` and its `entry` API, and [[error-handling]] covered `?`, `ok_or` and `map_err`.

## A first run

```console runnable
$ printf '\n[profile.profiling]\ninherits = "release"\ndebug = "line-tables-only"\n' >> Cargo.toml
$ cargo build -q --profile profiling && target/profiling/visits gen 500000 visits.log && head -n 3 visits.log && wc -lc visits.log
1292614969 /page/8 140
1139168506 /page/30 1862
1083751344 /page/37 180
  500000 12101555 visits.log
$ target/profiling/visits report visits.log > report.txt; head -n 3 report.txt; wc -l report.txt
took 72.7 ms, 49999 write calls
1000000000 8 945
1000007919 8 1080
1000015838 10 894
49999 report.txt
```

- The `printf` adds the `profiling` profile from the Profiling lesson to `Cargo.toml`: everything from `release`, plus `debug = "line-tables-only"`, so valgrind's tools can name the source line of each instruction.
- `visits gen 500000 visits.log` writes half a million lines. `head` shows the first three: a user, a page, a time. `wc -lc` counts 500,000 lines and 12,101,555 bytes.
- `visits report visits.log > report.txt` sends the report to a file, and the stderr line comes through: about 70 milliseconds, and 49,999 write calls.
- The report has 49,999 lines, one per user who appears in the log (one of the 50,000 possible users never came up). Each line is the user, their visits and their mean visit time: the first user visited 8 times, for 945 ms on average.
- 49,999 write calls for 49,999 lines: `println!` made one system call for each line it printed, even with stdout going to a file.

## Measuring each step

Each step in this lesson changes the program, rebuilds it and runs `measure.sh`:

```console runnable
$ cat measure.sh
# measure.sh: a checksum of the report, the fastest of five runs with its write calls, and from
# one run each under valgrind, the instructions and the heap blocks
B=target/profiling/visits
echo "output: $($B report visits.log 2>/dev/null | md5sum | cut -c1-8)"
for i in 1 2 3 4 5; do $B report visits.log 2>&1 >/dev/null; done | sort -n -k2 | head -n 1
valgrind --tool=cachegrind --cachegrind-out-file=/dev/null $B report visits.log 2>&1 >/dev/null | awk '/I *refs/ {print "instructions:", $NF}'
valgrind --tool=dhat --dhat-out-file=/dev/null $B report visits.log 2>&1 >/dev/null | sed -n 's/.*Total:.* in \([0-9,]*\) blocks.*/heap blocks: \1/p'
$ sh measure.sh
output: 316c6871
took 67.4 ms, 49999 write calls
instructions: 1,378,138,944
heap blocks: 2,001,451
```

- `output:` is the first 8 hex digits of the report's MD5 checksum. Every step has to print the same report, so this has to stay `316c6871`.
- The `for` loop runs the report five times, keeps only the stderr line of each (`2>&1 >/dev/null` sends stderr to the pipe and stdout to `/dev/null`), and `sort -n -k2 | head -n 1` keeps the fastest. Taking the fastest of five makes the time steadier from run to run.
- `instructions:` comes from cachegrind, the instruction counter from the Profiling lesson. `awk` picks the `I refs` line out of its summary on stderr. The count barely changes between runs, which makes it the measure to compare steps by. `--cachegrind-out-file=/dev/null` throws away the per-function detail.
- `heap blocks:` comes from DHAT, valgrind's heap profiler from the Heap Allocations lesson. Its `Total:` line says how many bytes the program allocated in how many blocks, and `sed` keeps the blocks.

The starting point: 67 ms, 49,999 write calls, 1,378 million instructions and 2,001,451 heap blocks. That's 4 blocks for each of the 500,000 lines.

## Where the instructions go

```console runnable
$ valgrind --tool=cachegrind --cachegrind-out-file=cg.out target/profiling/visits report visits.log > /dev/null 2>&1 && cg_annotate cg.out > cg.txt && grep '^> ' cg.txt | head -n 8
> 183,388,607 (13.3%, 13.3%)  visits::main:
> 124,500,000  (9.0%, 22.3%)  alloc::fmt::format::format_inner:
> 110,849,996  (8.0%, 30.4%)  core::fmt::write:
> 103,592,746  (7.5%, 37.9%)  <u64 as core::fmt::Display>::fmt:
> 103,500,000  (7.5%, 45.4%)  <alloc::string::String as core::fmt::Write>::write_str:
>  96,620,686  (7.0%, 52.4%)  core::slice::memchr::memchr_aligned:
>  96,004,917  (7.0%, 59.4%)  free:
>  84,047,867  (6.1%, 65.5%)  __GI_memcpy:./string/../sysdeps/aarch64/multiarch/../memcpy.S
```

- `cg_annotate` prints the functions that ran the most instructions, and `grep '^> '` keeps their lines. Each one shows the function's instructions, its share of the total, and the running total of the shares.
- `visits::main` is first: `parse`, `report` and the loop have all been inlined into it.
- The next four are all formatting: `alloc::fmt::format::format_inner` is what `format!` calls, `core::fmt::write` runs a format string, `<u64 as core::fmt::Display>::fmt` turns a number into digits, and `String`'s `write_str` appends the pieces. Together they are 442 million instructions, a third of the program.
- `free` gives heap blocks back, and `memcpy` copies bytes: both mostly follow from building `String`s.

But the program prints only 49,999 lines, with no `format!` among them. The formatting is in `parse`: every line runs `ok_or(format!("line {n}: no user"))` and two more like it. `format!` is an ordinary argument to `ok_or`, so it runs, and allocates its `String`, before `ok_or` is even called, and whether or not the field is there. Here it never is missing, so all 1.5 million messages are built and thrown away. The `Option` documentation warns about exactly this: "Arguments passed to ok_or are eagerly evaluated; if you are passing the result of a function call, it is recommended to use ok_or_else, which is lazily evaluated."

## Lazy errors

`ok_or_else` takes a closure instead, and only calls it when the `Option` is `None`:

```console runnable
$ sed -n '/^fn parse/,/^}/p' src/main.rs
fn parse(line: &str, n: usize) -> Result<(u64, u64), String> {
    let mut fields = line.split(' ');
    let user = fields.next().ok_or_else(|| format!("line {n}: no user"))?;
    let _page = fields.next().ok_or_else(|| format!("line {n}: no page"))?;
    let millis = fields.next().ok_or_else(|| format!("line {n}: no time"))?;
    let user = user
        .parse()
        .map_err(|e| format!("line {n}: bad user: {e}"))?;
    let millis = millis
        .parse()
        .map_err(|e| format!("line {n}: bad time: {e}"))?;
    Ok((user, millis))
}
$ cargo build -q --profile profiling && sh measure.sh
output: 316c6871
took 36.8 ms, 49999 write calls
instructions: 590,271,349
heap blocks: 501,451
```

- `sed -n '/^fn parse/,/^}/p'` prints `parse` after the change, from its `fn` line to its closing brace. Only `ok_or` became `ok_or_else`, and `format!(...)` became `|| format!(...)`, a closure with no arguments.
- `map_err` already took a closure, so it only ever formatted a message for a line that failed.
- The output checksum is the same, and the time went from 67 to 37 ms.
- Instructions fell from 1,378 to 590 million: 57% of the program's work was building error messages it never used.
- Heap blocks fell from 2,001,451 to 501,451, exactly 1,500,000 fewer: three per line.

The Performance Book: "There are similar alternatives for Option::map_or, Option::unwrap_or, Result::or, Result::map_or, and Result::unwrap_or." The same goes for `unwrap_or(String::new())`, `or(Some(compute()))` and the rest: an argument that is a function call or a `format!` costs its full price on every call.

## The default hasher

With the formatting gone, the profile shows what's left:

```console runnable
$ valgrind --tool=cachegrind --cachegrind-out-file=cg-lazy.out target/profiling/visits report visits.log > /dev/null 2>&1 && cg_annotate cg-lazy.out > cg-lazy.txt && grep '^> ' cg-lazy.txt | head -n 5
> 165,856,249 (28.1%, 28.1%)  visits::main:
>  96,620,686 (16.4%, 44.5%)  core::slice::memchr::memchr_aligned:
>  38,500,000  (6.5%, 51.0%)  <std::hash::random::RandomState as core::hash::BuildHasher>::hash_one::<&u64>:
>  36,126,836  (6.1%, 57.1%)  alloc::io::buf_read::default_read_until::<alloc::io::buffered::bufreader::BufReader<std::fs::File>>:
>  36,008,067  (6.1%, 63.2%)  core::str::converts::from_utf8:
$ grep -E '^< .*hash/sip.rs' cg-lazy.txt
< 24,376,160  (4.1%, 57.3%)  /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/hash/sip.rs:
```

- `memchr_aligned` searches for the newline at the end of each line, for `lines()`.
- `<std::hash::random::RandomState as core::hash::BuildHasher>::hash_one::<&u64>` hashes the user id for each `entry` call: 38,500,000 instructions, 77 for each of the 500,000 lines.
- `default_read_until` is the loop inside `lines()` that copies each line out of the `BufReader`'s buffer, and `from_utf8` checks that the bytes are valid UTF-8, since a `String` must be. More on both later.
- The second `grep` looks for `< ` lines: cg_annotate's per-file totals. `hash/sip.rs` in the standard library's source ran 24,376,160 instructions. That file is SipHash.

The `HashMap` documentation says why it uses SipHash: "By default, HashMap uses a hashing algorithm selected to provide resistance against HashDoS attacks. The algorithm is randomly seeded". A HashDoS attack sends a program keys chosen to land in the same bucket of its hash table, so that every lookup has to compare against all of them, and a few thousand requests can tie up a server. With a random seed, an attacker can't know which keys collide.

The documentation goes on: "The default hashing algorithm is currently SipHash 1-3, though this is subject to change at any point in the future. While its performance is very competitive for medium sized keys, other hashing algorithms will outperform it for small keys such as integers as well as large keys such as long strings, though those algorithms will typically not protect against attacks such as HashDoS."

The seed is the difference. `~/lab/seeds` hashes the number 42 with two `RandomState`s, std's default, and two `FxBuildHasher`s from the `rustc-hash` crate:

```console runnable
$ cargo new -q seeds && cd seeds && cargo add -q rustc-hash && grep -A 1 dependencies Cargo.toml
[dependencies]
rustc-hash = "2.1.3"
$ cat src/main.rs
//! Seeds: the hash of one key from two `RandomState`s, and from two `FxBuildHasher`s.

use rustc_hash::FxBuildHasher;
use std::hash::{BuildHasher, RandomState};

fn main() {
    let (a, b) = (RandomState::new(), RandomState::new());
    println!("RandomState:   {} {}", a.hash_one(42u64), b.hash_one(42u64));
    let (c, d) = (FxBuildHasher, FxBuildHasher);
    println!("FxBuildHasher: {} {}", c.hash_one(42u64), d.hash_one(42u64));
}
$ cargo build -q && target/debug/seeds && target/debug/seeds
RandomState:   7184642975292296085 63661499526258214
FxBuildHasher: 12569757018929961129 12569757018929961129
RandomState:   14660008457652126071 9605058264274735179
FxBuildHasher: 12569757018929961129 12569757018929961129
```

- `cargo add -q rustc-hash` adds the crate to `[dependencies]`, at the newest version the registry has, 2.1.3. `-q` keeps it quiet.
- `BuildHasher` is the trait that makes hashers: a `HashMap` holds one, and asks it for a new hasher for each key. `hash_one(42u64)` makes a hasher, feeds it the value, and returns the 64-bit hash.
- `RandomState::new()` picks a new random seed, so `a` and `b` give 42 different hashes, and a second run of the program gives two more. The `RandomState` documentation: "the hashers created by two different RandomState instances are unlikely to produce the same result for the same values."
- `FxBuildHasher` has no seed: it's a unit struct, with nothing in it. 42 hashes to 12569757018929961129 every time, in every program that uses this version of the crate. Anyone can work out which keys collide.

So the rule is the Performance Book's: "If profiling shows that hashing is hot, and HashDoS attacks are not a concern for your application, the use of hash tables with faster hash algorithms can provide large speed wins." A report over a log file you generated yourself is safe. A server that puts keys from its requests in a table is the case SipHash exists for.

## A faster hasher

The `rustc-hash` documentation describes its hasher: "A speedy, non-cryptographic hashing algorithm used by rustc." The Performance Book: "Its hashing algorithm is low-quality but very fast, especially for integer keys, and has been found to out-perform all other hash algorithms within rustc." Other crates make other trade-offs: `fnv` is a little slower and higher in quality, and `ahash` keeps a random seed but uses the CPU's AES instructions to hash faster.

Once a project switches, a plain `HashMap` that comes back in later code gets SipHash again, with nothing to say so. Clippy can say so. Its `disallowed_types` lint reports every use of a type you list in `clippy.toml`:

```console runnable
$ cat clippy.toml
disallowed-types = [
    { path = "std::collections::HashMap", reason = "use rustc_hash::FxHashMap" },
    { path = "std::collections::HashSet", reason = "use rustc_hash::FxHashSet" },
]
$ cargo clippy -q 2>&1 | grep -E '^(warning|error)|-->|= note: use'
warning: use of a disallowed type `std::collections::HashMap`
 --> src/main.rs:3:1
  = note: use rustc_hash::FxHashMap
warning: use of a disallowed type `std::collections::HashMap`
  --> src/main.rs:54:44
   = note: use rustc_hash::FxHashMap
warning: use of a disallowed type `std::collections::HashMap`
  --> src/main.rs:54:21
   = note: use rustc_hash::FxHashMap
```

- `clippy.toml`, next to `Cargo.toml`, sets options for Clippy's lints. `disallowed-types` is a list of types, each with the `path` to it and a `reason` that Clippy repeats in the warning.
- `cargo clippy -q 2>&1 | grep ...` keeps the warning lines, their locations and the notes. The lint is on by default, so the list is all it needs.
- There are three warnings: line 3, the `use std::collections::HashMap;`, and line 54 twice, for the `HashMap` in the type, column 21, and in `HashMap::new()`, column 44.
- `HashSet` isn't used yet, but listing it means a new one gets a warning too.

Now the switch itself:

```console runnable
$ cargo add -q rustc-hash && grep -A 1 dependencies Cargo.toml
[dependencies]
rustc-hash = "2.1.3"
$ grep -n 'FxHashMap' src/main.rs
3:use rustc_hash::FxHashMap;
54:    let mut totals: FxHashMap<u64, Totals> = FxHashMap::default();
$ cargo clippy -q && echo 'no warnings'
no warnings
$ cargo build -q --profile profiling && sh measure.sh
output: 316c6871
took 33.6 ms, 49999 write calls
instructions: 545,861,468
heap blocks: 501,451
$ valgrind --tool=cachegrind --cachegrind-out-file=cg-fx.out target/profiling/visits report visits.log > /dev/null 2>&1 && cg_annotate cg-fx.out > cg-fx.txt && grep -c 'hash/sip.rs' cg-fx.txt
0
```

- `cargo add -q rustc-hash` adds the dependency to `visits`.
- `FxHashMap<K, V>` is a type alias: `HashMap<K, V, FxBuildHasher>`, std's own `HashMap` with a different third type parameter, the `BuildHasher`. Everything else about the map stays the same.
- `HashMap::new()` only exists for the default `RandomState`, so the map is made with `FxHashMap::default()` instead.
- `cargo clippy -q` prints nothing now, so `echo` runs: Clippy doesn't object to `FxHashMap`, because it isn't the type it was told to refuse.
- Instructions fell from 590 to 546 million, and the time from 37 to 34 ms.
- `grep -c 'hash/sip.rs'` counts the lines of cg_annotate's report that mention SipHash's source file: none are left. The hashing still happens, but as a few arithmetic instructions inlined into the loop.

The Performance Book reports what this was worth in the compiler itself: "An attempt to switch from fxhash back to the default hasher resulted in slowdowns ranging from 4-84%!" The gain depends on how much of the work is hashing, so measure it in your own program.

## One write per line

The report still makes 49,999 write calls, wherever stdout goes:

```console runnable
$ target/profiling/visits report visits.log > /dev/null
took 35.0 ms, 49999 write calls
$ target/profiling/visits report visits.log | tail -n 1
took 52.0 ms, 49999 write calls
1395942081 14 1016
$ sed -n '/^fn report/,/^}/p' src/main.rs
fn report(file: &str) -> Result<(), Box<dyn Error>> {
    let reader = BufReader::new(File::open(file)?);
    let mut totals: FxHashMap<u64, Totals> = FxHashMap::default();
    for (i, line) in reader.lines().enumerate() {
        let (user, millis) = parse(&line?, i + 1)?;
        let t = totals.entry(user).or_default();
        t.visits += 1;
        t.millis += millis;
    }
    let mut users: Vec<(u64, Totals)> = totals.into_iter().collect();
    users.sort_unstable_by_key(|&(user, _)| user);
    let mut out = BufWriter::new(io::stdout().lock());
    for (user, t) in &users {
        writeln!(out, "{user} {} {}", t.visits, t.millis / t.visits as u64)?;
    }
    out.flush()?;
    Ok(())
}
$ cargo build -q --profile profiling && sh measure.sh
output: 316c6871
took 25.7 ms, 169 write calls
instructions: 508,692,447
heap blocks: 501,452
```

- To `/dev/null`: 49,999 write calls. To a pipe into `tail`: 49,999 write calls, and the last line of the report.
- The `Stdout` documentation says: "By default, the handle is line-buffered when connected to a terminal, meaning it flushes automatically when a newline (\n) is encountered." The measurement shows it does the same when stdout is a file or a pipe: each `println!` flushes at its newline, so each line is one `write` system call.
- A system call switches from the program into the kernel and back, and costs far more than the few dozen bytes it writes here.

The Performance Book's chapter on I/O gives two fixes. "Rust's print! and println! macros lock stdout on every call. If you have repeated calls to these macros it may be better to lock stdout manually." And for the system calls: "Finally, note that buffering also works with stdout, so you might want to combine manual locking and buffering when making many writes to stdout."

- `io::stdout().lock()` locks stdout once, and returns a `StdoutLock` that holds the lock until it's dropped. `println!` locks and unlocks it for every line, so that lines from different threads don't interleave.
- `BufWriter::new(...)` wraps the lock in a buffer, 8 KiB by default. `writeln!` writes into the buffer, and `BufWriter` only writes to the lock when the buffer is full. The `BufWriter` documentation: "A BufWriter<W> keeps an in-memory buffer of data and writes it to an underlying writer in large, infrequent batches."
- `writeln!(out, ...)` takes the same format string as `println!`, and returns a `Result`, so it gets a `?`. `println!` panics if it can't write.
- `out.flush()?` writes whatever is still in the buffer at the end.
- The write calls fell from 49,999 to 169. The report is 902,461 bytes, about 110 buffers of 8 KiB, and the few dozen more come from `Stdout`'s own line buffering, which is still there under the `BufWriter`.
- The time fell from 34 to 26 ms, and the instructions from 546 to 509 million: no more locking and unlocking per line. There is one more heap block, the buffer.

## Flush, and its error

Dropping a `BufWriter` flushes it too, so why call `flush`? The `BufWriter` documentation: "It is critical to call flush before BufWriter<W> is dropped. Though dropping will attempt to flush the contents of the buffer, any errors that happen in the process of dropping will be ignored." `/dev/full` is a device that fails every write with "No space left on device", the same error a full disk gives:

```console runnable
$ head -n 3 visits.log > small.log && target/profiling/visits report small.log > /dev/full; echo "exit $?"
Error: Os { code: 28, kind: StorageFull, message: "No space left on device" }
exit 1
$ cp src/main.rs /var/tmp/main.rs.keep && sed -i '/out.flush()?;/d' src/main.rs && grep -n 'flush' src/main.rs
33:    out.flush()
$ cargo build -q --profile profiling && target/profiling/visits report small.log > /dev/full; echo "exit $?"
took 0.0 ms, 1 write calls
exit 0
$ cp /var/tmp/main.rs.keep src/main.rs && grep -n 'flush' src/main.rs && cargo build -q --profile profiling
33:    out.flush()
67:    out.flush()?;
```

- `small.log` is the first 3 lines of the log, so its report is 3 short lines that fit in the buffer. Nothing is written until the flush at the end.
- With `out.flush()?`, the flush fails, `?` returns the error, and `main` returning `Err` prints `Error: Os { code: 28, kind: StorageFull, ... }` and exits with status 1. The report is lost, and the program says so.
- `sed -i '/out.flush()?;/d'` deletes the line, and `grep -n flush` shows that only `generate`'s flush is left.
- Without it, the `BufWriter` is dropped at the end of `report`, tries its write, the 1 write call, and swallows the error. The program prints its time and exits with status 0, and nothing tells you the report was never written.
- `cp` puts the flush back.

The Performance Book says the same: "The explicit call to flush is not strictly necessary, as flushing will happen automatically when out is dropped. However, in that case any error that occurs on flushing will be ignored, whereas an explicit flush will make that error explicit."

## Bytes, not strings

The input side still makes a `String` per line. `lines()` allocates a new `String` for each line, copies the line into it, and checks it with `from_utf8`, since a `String` must be valid UTF-8. The Performance Book: "If you just want to process input bytes without worrying about UTF-8 (for example if you handle ASCII text), you can use BufRead::read_until." A log of digits, spaces and slashes is ASCII:

```console runnable
$ sed -n '/^fn parse/,/^}/p;/^fn number/,/^}/p' src/main.rs
fn parse(line: &[u8], n: usize) -> Result<(u64, u64), String> {
    let mut fields = line.split(|&b| b == b' ');
    let user = fields.next().ok_or_else(|| format!("line {n}: no user"))?;
    let _page = fields.next().ok_or_else(|| format!("line {n}: no page"))?;
    let millis = fields.next().ok_or_else(|| format!("line {n}: no time"))?;
    let user = number(user).ok_or_else(|| format!("line {n}: bad user"))?;
    let millis = number(millis).ok_or_else(|| format!("line {n}: bad time"))?;
    Ok((user, millis))
}
fn number(digits: &[u8]) -> Option<u64> {
    if digits.is_empty() {
        return None;
    }
    digits.iter().try_fold(0u64, |value, &d| {
        if !d.is_ascii_digit() {
            return None;
        }
        value.checked_mul(10)?.checked_add(u64::from(d - b'0'))
    })
}
$ sed -n '/^fn report/,/^    let mut users/p' src/main.rs
fn report(file: &str) -> Result<(), Box<dyn Error>> {
    let mut reader = BufReader::new(File::open(file)?);
    let mut totals: FxHashMap<u64, Totals> = FxHashMap::default();
    let mut line = Vec::new();
    let mut n = 0;
    while reader.read_until(b'\n', &mut line)? != 0 {
        n += 1;
        let (user, millis) = parse(line.strip_suffix(b"\n").unwrap_or(&line), n)?;
        let t = totals.entry(user).or_default();
        t.visits += 1;
        t.millis += millis;
        line.clear();
    }
    let mut users: Vec<(u64, Totals)> = totals.into_iter().collect();
$ cargo build -q --profile profiling && sh measure.sh
output: 316c6871
took 19.8 ms, 169 write calls
instructions: 390,370,132
heap blocks: 39
$ printf '1 /p\n' > bad.log && target/profiling/visits report bad.log; printf '1 /p 2x\n' > bad.log && target/profiling/visits report bad.log
Error: "line 1: no time"
Error: "line 1: bad time"
```

- `parse` takes `&[u8]` now, a slice of bytes, and `split(|&b| b == b' ')` splits it at each space byte. `b' '` is the byte 32, a `u8`.
- `str::parse` only works on `&str`, so the digits are turned into numbers by `number`:
  - An empty field returns `None`.
  - `try_fold` runs a closure over the bytes with an accumulator, starting at `0u64`, and stops at the first `None` the closure returns.
  - A byte that isn't an ASCII digit returns `None`. Otherwise `checked_mul(10)` and `checked_add` shift in the digit, `d - b'0'` being its value, and return `None` if the number overflows a `u64`.
- `report` reads with `reader.read_until(b'\n', &mut line)`, which appends the bytes up to and including the next newline to `line`, a `Vec<u8>`, and returns how many it read: 0 at the end of the file. The `BufRead` documentation: "Reads all bytes into buf until the delimiter byte or EOF is reached."
- `strip_suffix(b"\n")` cuts off the newline, if there is one: the last line of a file may not have one. `n` counts the lines itself now, since there's no `enumerate`.
- `line.clear()` at the end of each pass empties the `Vec` but keeps its memory, so the same buffer serves every line.
- The output is the same. Instructions fell from 509 to 390 million, and the time from 26 to 20 ms.
- Heap blocks fell from 501,452 to 39: there's no allocation per line any more.
- The error messages are a little poorer: `bad time` no longer says why, where `str::parse` said "invalid digit found in string".

(The standard library has `u64::from_ascii` for parsing a number straight from bytes, but it isn't stable yet in Rust 1.99, so `number` does it by hand.)

## The whole way

| Step | Time | Write calls | Instructions | Heap blocks |
|---|---|---|---|---|
| Start | 67 ms | 49,999 | 1,378 million | 2,001,451 |
| `ok_or_else` | 37 ms | 49,999 | 590 million | 501,451 |
| `FxHashMap` | 34 ms | 49,999 | 546 million | 501,451 |
| Locked, buffered stdout | 26 ms | 169 | 509 million | 501,452 |
| Bytes with `read_until` | 20 ms | 169 | 390 million | 39 |

The same report in under a third of the time, with a profile at every step to say where the next saving was.

## Vec and VecDeque

The Performance Book's Standard Library Types chapter also covers `Vec`. `~/lab/vecs` times some ways to do the same job, and counts the page faults each causes:

```console runnable
$ cargo new -q vecs
$ cat src/main.rs
//! Vecs: times a few ways to do one job with a `Vec` or a `VecDeque`, and counts the page faults.

use std::collections::VecDeque;
use std::env;
use std::fs;
use std::hint::black_box;
use std::time::Instant;

/// The minor page faults of this process so far: field 10 of /proc/self/stat.
fn page_faults() -> u64 {
    let stat = fs::read_to_string("/proc/self/stat").unwrap_or_default();
    let after_name = stat.rsplit_once(')').map_or("", |(_, rest)| rest);
    after_name
        .split_whitespace()
        .nth(7)
        .and_then(|f| f.parse().ok())
        .unwrap_or(0)
}

fn main() {
    let what = env::args().nth(1).unwrap_or_default();
    let faults = page_faults();
    let start = Instant::now();
    match what.as_str() {
        "zeroed" => {
            let v = vec![0u8; 64 << 20];
            black_box(&v);
        }
        "resized" => {
            let mut v = Vec::new();
            v.resize(64 << 20, 0u8);
            black_box(&v);
        }
        "remove" => {
            let mut v: Vec<u32> = (0..100_000).collect();
            while !v.is_empty() {
                black_box(v.remove(0));
            }
        }
        "swap-remove" => {
            let mut v: Vec<u32> = (0..100_000).collect();
            while !v.is_empty() {
                black_box(v.swap_remove(0));
            }
        }
        "deque" => {
            let mut d: VecDeque<u32> = (0..100_000).collect();
            while let Some(x) = d.pop_front() {
                black_box(x);
            }
        }
        _ => {
            eprintln!("usage: vecs zeroed|resized|remove|swap-remove|deque");
            return;
        }
    }
    let ms = start.elapsed().as_secs_f64() * 1000.0;
    println!("{what}: {ms:.2} ms, {} page faults", page_faults() - faults);
}
$ cargo build -q --release && for w in zeroed resized remove swap-remove deque; do target/release/vecs $w; done
zeroed: 0.01 ms, 3 page faults
resized: 11.67 ms, 12810 page faults
remove: 413.77 ms, 100 page faults
swap-remove: 0.08 ms, 100 page faults
deque: 0.18 ms, 100 page faults
```

- `page_faults` reads `/proc/self/stat`, where field 10 is `minflt`: how many times so far the process touched a page of memory the kernel hadn't given it yet. `rsplit_once(')')` skips the process name, which is in parentheses and could contain spaces, and field 10 is the 8th after it.
- `black_box`, from the Benchmarking lesson, keeps the compiler from deleting the vectors as unused.
- `zeroed` makes 64 MiB of zeros with `vec![0u8; 64 << 20]`, and `resized` makes the same with `Vec::new()` and `resize`. The Performance Book: "The best way to create a zero-filled Vec of length n is with vec![0; n]. This is simple and probably as fast or faster than alternatives, such as using resize, extend, or anything involving unsafe, because it can use OS assistance."
  - `zeroed` took 0.01 ms and 3 page faults. `vec![0; n]` asks the allocator for memory that is already zeroed, and fresh memory from the kernel always is, so nothing is written. The kernel supplies each page when the program first touches it, and this program never does.
  - `resized` took about 12 ms and 12,810 page faults: `resize` writes a zero to every byte, so every page has to be supplied up front.
- `remove`, `swap-remove` and `deque` each take 100,000 numbers off the front, one at a time. The 100 page faults are the 400,000 bytes of the numbers themselves.
  - `remove(0)` took 414 ms. The Performance Book: "Vec::remove removes an element at a particular index and shifts all subsequent elements one to the left, which makes it O(n)." Every call moves all the rest, about 5 billion moves in all.
  - `swap_remove(0)` took 0.08 ms: "Vec::swap_remove replaces an element at a particular index with the final element, which does not preserve ordering, but is O(1)."
  - `pop_front` on a `VecDeque` took 0.18 ms, and keeps the order. A `VecDeque` is "A double-ended queue implemented with a growable ring buffer": it remembers where its front is, so taking from the front just moves that position.

So, to take items in order from the front of a list, use a `VecDeque`. If the order doesn't matter, `swap_remove` is fastest. `retain`, which the book also mentions, removes every item that fails a test in one pass, instead of one `remove` per item. [[collections]] introduced `VecDeque`.

## Summary

- An argument to `ok_or`, `unwrap_or`, `map_or` or `or` runs on every call. When it allocates or formats, use the `_else` form with a closure. A profile full of `format_inner` on a path that doesn't fail is the sign.
- `HashMap` and `HashSet` use SipHash 1-3 with a random seed, to resist HashDoS. For integer and other small keys that no attacker controls, `FxHashMap` and `FxHashSet` from `rustc-hash` are much faster. Make them with `default()`, and list std's types under `disallowed-types` in `clippy.toml` so they don't come back.
- `println!` locks stdout and makes a write system call for every line, to a terminal, a file or a pipe. Lock it once and wrap it in a `BufWriter` for many lines, and call `flush` yourself, since the flush on drop ignores errors.
- `lines()` allocates and checks a `String` per line. `read_until` into one reused `Vec<u8>` does neither, when the input is ASCII.
- `vec![0; n]` is the fast way to get zeros. `Vec::remove` near the front is O(n): use `swap_remove` when order doesn't matter, and `VecDeque` when it does.
- Measure every step. In this lesson the biggest saving came from the error messages, not from hashing or I/O.
## Check yourself

```quiz
id: eager-error
question: "`parse` used `fields.next().ok_or(format!(\"line {n}: no user\"))?`, and no line in the log was missing a field. Why did the messages still cost 57% of the program's instructions?"
options:
  - text: "`format!` is an ordinary argument, so it runs, and allocates its `String`, before `ok_or` is called, on every line"
    correct: true
  - text: "`ok_or` copies the message into the `Result` even when the `Option` is `Some`"
    why: "With `Some`, `ok_or` returns `Ok` and drops the message. The cost is in building it, which happened before `ok_or` ran."
  - text: "The `?` formats the error to check whether it's empty"
    why: "`?` only looks at whether it has `Ok` or `Err`. The profile's `format_inner` calls came from the three `format!`s per line."
explain: "`ok_or_else(|| format!(...))` passes a closure, which runs only for `None`. Heap blocks fell by exactly 1,500,000, three per line, and instructions from 1,378 to 590 million."
```

```quiz
id: why-siphash
question: "Why does std's `HashMap` hash with SipHash 1-3 and a random seed, when faster hashers exist?"
options:
  - text: "So that nobody can choose keys that collide, which would make every lookup slow: a HashDoS attack"
    correct: true
  - text: "Because faster hashers give wrong results for some keys"
    why: "Any hasher gives correct lookups; a poor one only gives more collisions, which cost time. `FxHashMap` produced the same report."
  - text: "Because SipHash is the fastest hasher for integer keys"
    why: "The `HashMap` documentation says other algorithms \"will outperform it for small keys such as integers\". `FxHashMap` took 44 million instructions off the report."
explain: "The seed is the defence: two `RandomState`s gave 42 two different hashes, and a new run gave two more, while `FxBuildHasher` gave 12569757018929961129 every time. Use a fixed-seed hasher only where no attacker chooses the keys."
```

```quiz
id: fx-default
question: "After `use rustc_hash::FxHashMap;`, `let m: FxHashMap<u64, Totals> = FxHashMap::new();` doesn't compile. What's the fix?"
options:
  - text: "`FxHashMap::default()`: `new()` is only defined for a `HashMap` whose hasher is `RandomState`"
    correct: true
  - text: "`FxHashMap::with_seed(0)`"
    why: "`FxBuildHasher` has no seed to set. `FxHashMap` is std's `HashMap` with `FxBuildHasher` as its third type parameter."
  - text: "Add `#[derive(Default)]` to `Totals`"
    why: "`Totals` already derives `Default`, for `or_default()`. The map's constructor is the problem, not the value type."
explain: "`FxHashMap<K, V>` is a type alias for `HashMap<K, V, FxBuildHasher>`, so it has all of `HashMap`'s methods except the ones tied to `RandomState`. `with_capacity_and_hasher(n, FxBuildHasher)` works too."
```

```quiz
id: clippy-types
question: "What does `disallowed-types` in `clippy.toml` do for a project that has switched to `FxHashMap`?"
options:
  - text: "`cargo clippy` warns at every use of a listed type, such as `std::collections::HashMap`, with the reason given in the file"
    correct: true
  - text: "The compiler refuses to build code that uses a listed type"
    why: "Only Clippy reads `clippy.toml`, and the lint is a warning. `cargo build` is unaffected."
  - text: "It replaces each `HashMap` with `FxHashMap` when Clippy runs"
    why: "Clippy reports, it doesn't rewrite. The warnings named lines 3 and 54, and the code was changed by hand."
explain: "`FxHashMap` is the same `HashMap` type with another hasher, but Clippy only matches the exact type path you list, so the switched code had no warnings."
```

```quiz
id: write-calls
question: "With stdout redirected to `/dev/null`, `report` still made 49,999 write calls for 49,999 lines. What cut that to 169?"
options:
  - text: "Writing with `writeln!` to a `BufWriter` around `io::stdout().lock()`, flushed at the end"
    correct: true
  - text: "Nothing needs to: stdout is only line-buffered when it's a terminal"
    why: "That's what the documentation describes, but the measurement shows one write per line to `/dev/null` and to a pipe as well."
  - text: "Calling `io::stdout().lock()` once, and `writeln!` to the lock"
    why: "The lock alone saves the locking per line, but `Stdout` still flushes at each newline. The `BufWriter` is what gathers lines into 8 KiB batches."
explain: "Time fell from 34 to 26 ms. The Performance Book: \"you might want to combine manual locking and buffering when making many writes to stdout.\""
```

```quiz
id: flush-error
question: "A `BufWriter` flushes itself when it's dropped. Why did the lesson call `out.flush()?` anyway?"
options:
  - text: "A flush on drop ignores errors, so a failed final write would go unreported; the explicit flush returns the error"
    correct: true
  - text: "Without it, the buffered lines are never written"
    why: "Drop does attempt the write: the run without the flush made 1 write call to `/dev/full`. It just threw away the error."
  - text: "`flush` makes the writes faster"
    why: "It writes the same bytes the drop would. The difference is only what happens when the write fails."
explain: "To `/dev/full`, the version with `flush()?` printed `StorageFull` and exited 1, and the version without it exited 0 having written nothing."
```

```quiz
id: read-until
question: "Reading with `read_until(b'\\n', &mut line)` into one `Vec<u8>`, cleared after each line, took heap blocks from 501,452 to 39. What did `lines()` do per line that this doesn't?"
options:
  - text: "Allocate a new `String` for the line, and check that its bytes are valid UTF-8"
    correct: true
  - text: "Read the line from the file with its own system call"
    why: "Both read through the `BufReader`'s buffer, which fills in large reads. The difference is the copy into a new `String` each time."
  - text: "Sort the bytes of the line"
    why: "Nothing sorts lines. The profile showed `from_utf8` and the copying in `default_read_until`."
explain: "`line.clear()` empties the `Vec` but keeps its memory, so one buffer serves all 500,000 lines. The input is ASCII, so the UTF-8 check bought nothing."
```

```quiz
id: vec-front
question: "A program takes 100,000 jobs off the front of a list, in order. Which is fastest while keeping the order?"
options:
  - text: "`pop_front` on a `VecDeque`"
    correct: true
  - text: "`remove(0)` on a `Vec`"
    why: "Each `remove(0)` shifts every remaining element left: 414 ms here, against 0.18 ms for `pop_front`."
  - text: "`swap_remove(0)` on a `Vec`"
    why: "Fast, 0.08 ms, but it moves the last job to the front, so the order is lost."
explain: "A `VecDeque` is a ring buffer that remembers where its front is, so taking from the front only moves that position."
```
## Practice

```task
id: hasher
title: Take SipHash out of an address counter
goal: |
  `~/lab/ipcount` reads `access.log`, 300,000 requests to a web server, and counts the requests from each IPv4 address in a `HashMap<u32, u32>`, and the addresses that got an error back in a `HashSet<u32>`. Both hash every address with SipHash, std's default. The log is the server's own, so no attacker chooses the keys. Give both tables a faster hasher:

  - The output stays exactly the same.
  - In a release build with line tables, run under cachegrind, no instructions come from SipHash's source, `hash/sip.rs`.
  - It still counts with hash tables: no `BTreeMap` or `BTreeSet`.
  - A `clippy.toml` in `~/lab/ipcount` disallows `std::collections::HashMap` and `std::collections::HashSet`, and `cargo clippy` finds neither.
hints:
  - "Look first: `CARGO_PROFILE_RELEASE_DEBUG=line-tables-only cargo build --release`, then `valgrind --tool=cachegrind --cachegrind-out-file=cg.out target/release/ipcount access.log` and `cg_annotate cg.out | grep sip.rs`. The environment variable sets `debug` in the `release` profile for this one build."
  - "`cargo add rustc-hash`, then `use rustc_hash::{FxHashMap, FxHashSet};`. They are std's types with `FxBuildHasher`, and `new()` only exists for the default hasher, so make them with `default()`."
  - "The `clippy.toml` from the lesson, with a `{ path = ..., reason = ... }` entry for each of the two types under `disallowed-types`."
folder: /home/learner/lab/ipcount
setup: |
  if [ ! -e /home/learner/lab/ipcount/Cargo.toml ]; then
    mkdir -p /home/learner/lab/ipcount/src
    cd /home/learner/lab/ipcount
    printf '[package]\nname = "ipcount"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    python3 - <<'PY'
  x = 88172645463325252
  def rnd():
      global x
      x ^= (x << 13) & 0xFFFFFFFFFFFFFFFF
      x ^= x >> 7
      x ^= (x << 17) & 0xFFFFFFFFFFFFFFFF
      return x
  pool = []
  for i in range(20000):
      r = rnd()
      pool.append('%d.%d.%d.%d' % (10 + r % 200, (r >> 8) % 256, (r >> 16) % 256, 1 + (r >> 24) % 254))
  paths = ['/', '/login', '/cart', '/search', '/api/items', '/api/orders', '/static/app.js', '/favicon.ico']
  with open('access.log', 'w') as f:
      for i in range(300000):
          r = rnd()
          a = pool[r % 40] if r % 7 == 0 else pool[(r >> 8) % len(pool)]
          s = (r >> 40) % 100
          status = 500 if s == 0 else 404 if s < 6 else 200
          f.write('%s %s %s %d\n' % (a, 'POST' if (r >> 30) % 5 == 0 else 'GET', paths[(r >> 33) % len(paths)], status))
  PY
    cat > src/main.rs <<'RS'
  //! IP counts: how many requests each address sent a web server, from its access log, and how many
  //! addresses got an error back.

  use std::cmp::Reverse;
  use std::collections::{HashMap, HashSet};
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::net::Ipv4Addr;

  fn main() -> Result<(), Box<dyn Error>> {
      let file = env::args().nth(1).ok_or("usage: ipcount FILE")?;
      let log = fs::read_to_string(file)?;
      let mut requests: HashMap<u32, u32> = HashMap::new();
      let mut errors: HashSet<u32> = HashSet::new();
      for (i, line) in log.lines().enumerate() {
          let (addr, rest) = line
              .split_once(' ')
              .ok_or_else(|| format!("line {}: no address", i + 1))?;
          let ip = u32::from(addr.parse::<Ipv4Addr>()?);
          *requests.entry(ip).or_default() += 1;
          if rest.ends_with(" 404") || rest.ends_with(" 500") {
              errors.insert(ip);
          }
      }
      let mut busiest: Vec<(u32, u32)> = requests.into_iter().collect();
      busiest.sort_unstable_by_key(|&(ip, n)| (Reverse(n), ip));
      println!(
          "{} addresses, {} of them got errors",
          busiest.len(),
          errors.len()
      );
      for &(ip, n) in busiest.iter().take(5) {
          println!("{:>15} {n}", Ipv4Addr::from(ip));
      }
      Ok(())
  }
  RS
  fi
checks:
  - name: The output is the same
    run: |
      rm -rf /var/tmp/ipcount-probe && mkdir -p /var/tmp/ipcount-probe
      rsync -a --exclude target --exclude .git --exclude access.log /home/learner/lab/ipcount /var/tmp/ipcount-probe/
      cd /var/tmp/ipcount-probe/ipcount
      log=$(cargo build --offline -q --release --target-dir /var/tmp/ipcount-target 2>&1) || { echo "ipcount doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      sum=$(/var/tmp/ipcount-target/release/ipcount /home/learner/lab/ipcount/access.log 2>&1 | md5sum | cut -d ' ' -f 1)
      if [ "$sum" = "34c2baea7388b970794dd1e1a0784318" ]; then echo "output: same"; else echo "output: different: $(/var/tmp/ipcount-target/release/ipcount /home/learner/lab/ipcount/access.log 2>&1 | head -n 2 | tr '\n' ' ' | cut -c1-120)"; fi
    expect: "output: same"
    timeout: 300
  - name: No instructions come from hash/sip.rs
    run: |
      rm -rf /var/tmp/ipcount-probe && mkdir -p /var/tmp/ipcount-probe
      rsync -a --exclude target --exclude .git --exclude access.log /home/learner/lab/ipcount /var/tmp/ipcount-probe/
      cd /var/tmp/ipcount-probe/ipcount
      log=$(CARGO_PROFILE_RELEASE_DEBUG=line-tables-only cargo build --offline -q --release --target-dir /var/tmp/ipcount-lines 2>&1) || { echo "ipcount doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      valgrind --tool=cachegrind --cachegrind-out-file=/var/tmp/ipcount-cg.out /var/tmp/ipcount-lines/release/ipcount /home/learner/lab/ipcount/access.log > /dev/null 2>&1
      cg_annotate /var/tmp/ipcount-cg.out > /var/tmp/ipcount-cg.txt 2>&1
      if ! grep -q 'PROGRAM TOTALS' /var/tmp/ipcount-cg.txt; then
        echo "cachegrind didn't produce a profile"
      else
        n=$(grep -c 'hash/sip.rs' /var/tmp/ipcount-cg.txt)
        if [ "$n" -eq 0 ]; then echo "no SipHash"; else echo "SipHash still runs: $(grep -m 1 -E '^< .*hash/sip.rs' /var/tmp/ipcount-cg.txt | awk '{print $2}') instructions in hash/sip.rs"; fi
      fi
    expect: "no SipHash"
    timeout: 300
  - name: It still counts with hash tables
    run: |
      f=/home/learner/lab/ipcount/src/main.rs
      tree=$(grep -c -E 'BTree(Map|Set)' "$f" 2>/dev/null)
      hash=$(grep -c -E 'Hash(Map|Set)' "$f" 2>/dev/null)
      if [ "${tree:-0}" -eq 0 ] && [ "${hash:-0}" -ge 1 ]; then echo "hash tables: yes"; else echo "lines with BTreeMap or BTreeSet: ${tree:-0}; lines with a hash table: ${hash:-0}"; fi
    expect: "hash tables: yes"
  - name: clippy.toml disallows std's HashMap and HashSet, and clippy finds neither
    run: |
      conf=/home/learner/lab/ipcount/clippy.toml
      [ -e "$conf" ] || conf=/home/learner/lab/ipcount/.clippy.toml
      if ! grep -q 'std::collections::HashMap' "$conf" 2>/dev/null || ! grep -q 'std::collections::HashSet' "$conf" 2>/dev/null; then
        echo "clippy.toml doesn't list both std::collections::HashMap and std::collections::HashSet"; exit 0
      fi
      rm -rf /var/tmp/ipcount-probe && mkdir -p /var/tmp/ipcount-probe
      rsync -a --exclude target --exclude .git --exclude access.log /home/learner/lab/ipcount /var/tmp/ipcount-probe/
      cd /var/tmp/ipcount-probe/ipcount
      out=$(cargo clippy --offline -q --target-dir /var/tmp/ipcount-target 2>&1) || { echo "cargo clippy fails: $(printf '%s\n' "$out" | grep -m 1 -E '^error')"; exit 0; }
      n=$(printf '%s\n' "$out" | grep -c 'disallowed type')
      if [ "$n" -eq 0 ]; then echo "clippy: no disallowed types"; else echo "clippy: $n uses of a disallowed type"; fi
    expect: "clippy: no disallowed types"
    timeout: 300
solution: |
  cd /home/learner/lab/ipcount
  cargo add rustc-hash
  cat > clippy.toml <<'TOML'
  disallowed-types = [
      { path = "std::collections::HashMap", reason = "use rustc_hash::FxHashMap" },
      { path = "std::collections::HashSet", reason = "use rustc_hash::FxHashSet" },
  ]
  TOML
  cat > src/main.rs <<'RS'
  //! IP counts: how many requests each address sent a web server, from its access log, and how many
  //! addresses got an error back.

  use rustc_hash::{FxHashMap, FxHashSet};
  use std::cmp::Reverse;
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::net::Ipv4Addr;

  fn main() -> Result<(), Box<dyn Error>> {
      let file = env::args().nth(1).ok_or("usage: ipcount FILE")?;
      let log = fs::read_to_string(file)?;
      let mut requests: FxHashMap<u32, u32> = FxHashMap::default();
      let mut errors: FxHashSet<u32> = FxHashSet::default();
      for (i, line) in log.lines().enumerate() {
          let (addr, rest) = line
              .split_once(' ')
              .ok_or_else(|| format!("line {}: no address", i + 1))?;
          let ip = u32::from(addr.parse::<Ipv4Addr>()?);
          *requests.entry(ip).or_default() += 1;
          if rest.ends_with(" 404") || rest.ends_with(" 500") {
              errors.insert(ip);
          }
      }
      let mut busiest: Vec<(u32, u32)> = requests.into_iter().collect();
      busiest.sort_unstable_by_key(|&(ip, n)| (Reverse(n), ip));
      println!(
          "{} addresses, {} of them got errors",
          busiest.len(),
          errors.len()
      );
      for &(ip, n) in busiest.iter().take(5) {
          println!("{:>15} {n}", Ipv4Addr::from(ip));
      }
      Ok(())
  }
  RS
  cargo build --release && target/release/ipcount access.log
  cargo clippy
```

```task
id: export
title: Buffer a CSV export, and keep its write errors
goal: |
  `~/lab/export` writes a day's orders to a CSV file: `export ROWS FILE`. It writes straight to the `File`, so every `writeln!` makes several write system calls: 200,001 of them for 20,000 rows. Buffer it:

  - `export 20000 FILE` writes exactly the same file as before.
  - It makes fewer than 1,000 write calls doing it.
  - A write that fails is still an error: `export 10 /dev/full` exits with a non-zero status, even though 10 rows fit in a buffer.
hints:
  - "Count the write calls from outside: Linux adds a child's I/O counters to its parent's when the parent reaps it. In Python: read `syscw` from `/proc/self/io`, `subprocess.run` the program, and read it again."
  - "`File` writes each piece of a format string with its own call: the row number, the comma, the customer, and so on. A `BufWriter` around the `File` gathers them into 8 KiB batches."
  - "10 rows never fill the buffer, so their only write happens at the end. Make it an explicit `out.flush()?`, so its error comes back; the flush when a `BufWriter` is dropped ignores errors."
folder: /home/learner/lab/export
setup: |
  if [ ! -e /home/learner/lab/export/Cargo.toml ]; then
    mkdir -p /home/learner/lab/export/src
    cd /home/learner/lab/export
    printf '[package]\nname = "export"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! Export: writes a day's orders to a CSV file, one row per order.

  use std::env;
  use std::error::Error;
  use std::fs::File;
  use std::io::Write;

  /// The items on sale.
  const ITEMS: [&str; 6] = ["kettle", "toaster", "blender", "mixer", "grinder", "scale"];

  fn main() -> Result<(), Box<dyn Error>> {
      let args: Vec<String> = env::args().collect();
      let [_, rows, path] = &args[..] else {
          return Err("usage: export ROWS FILE".into());
      };
      let rows: u32 = rows.parse()?;
      let mut out = File::create(path)?;
      writeln!(out, "order,customer,item,quantity,cents")?;
      let mut x: u64 = 0x9E37_79B9_7F4A_7C15;
      for order in 1..=rows {
          x ^= x << 13;
          x ^= x >> 7;
          x ^= x << 17;
          let customer = 10_000 + x % 9_000;
          let item = ITEMS[(x >> 20) as usize % ITEMS.len()];
          let quantity = 1 + (x >> 32) % 9;
          let cents = 199 + (x >> 40) % 20_000;
          writeln!(out, "{order},{customer},{item},{quantity},{cents}")?;
      }
      Ok(())
  }
  RS
  fi
checks:
  - name: The CSV is the same
    run: |
      rm -rf /var/tmp/export-probe && mkdir -p /var/tmp/export-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/export /var/tmp/export-probe/
      cd /var/tmp/export-probe/export
      log=$(cargo build --offline -q --release --target-dir /var/tmp/export-target 2>&1) || { echo "export doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      rm -f /var/tmp/export-check.csv
      /var/tmp/export-target/release/export 20000 /var/tmp/export-check.csv > /dev/null 2>&1
      sum=$(md5sum < /var/tmp/export-check.csv 2>/dev/null | cut -d ' ' -f 1)
      if [ "$sum" = "65c6dce700fe22168d604a478970937b" ]; then echo "csv: same"; else echo "csv: different: $(head -n 2 /var/tmp/export-check.csv 2>&1 | tr '\n' ' ' | cut -c1-120)"; fi
    expect: "csv: same"
    timeout: 300
  - name: Fewer than 1,000 write calls for 20,000 rows
    run: |
      rm -rf /var/tmp/export-probe && mkdir -p /var/tmp/export-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/export /var/tmp/export-probe/
      cd /var/tmp/export-probe/export
      log=$(cargo build --offline -q --release --target-dir /var/tmp/export-target 2>&1) || { echo "export doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      python3 - <<'PY'
      import subprocess
      def syscw():
          for line in open('/proc/self/io'):
              if line.startswith('syscw:'):
                  return int(line.split()[1])
      before = syscw()
      subprocess.run(['/var/tmp/export-target/release/export', '20000', '/var/tmp/export-check.csv'],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
      n = syscw() - before
      print('fewer than 1,000 write calls' if n < 1000 else '%d write calls' % n)
      PY
    expect: "fewer than 1,000 write calls"
    timeout: 300
  - name: A failed write is an error
    run: |
      rm -rf /var/tmp/export-probe && mkdir -p /var/tmp/export-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/export /var/tmp/export-probe/
      cd /var/tmp/export-probe/export
      log=$(cargo build --offline -q --release --target-dir /var/tmp/export-target 2>&1) || { echo "export doesn't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      if /var/tmp/export-target/release/export 10 /dev/full > /dev/null 2>&1; then echo "export 10 /dev/full exits 0: the write error was lost"; else echo "a full disk is an error"; fi
    expect: "a full disk is an error"
    timeout: 300
solution: |
  cd /home/learner/lab/export
  cat > src/main.rs <<'RS'
  //! Export: writes a day's orders to a CSV file, one row per order.

  use std::env;
  use std::error::Error;
  use std::fs::File;
  use std::io::{BufWriter, Write};

  /// The items on sale.
  const ITEMS: [&str; 6] = ["kettle", "toaster", "blender", "mixer", "grinder", "scale"];

  fn main() -> Result<(), Box<dyn Error>> {
      let args: Vec<String> = env::args().collect();
      let [_, rows, path] = &args[..] else {
          return Err("usage: export ROWS FILE".into());
      };
      let rows: u32 = rows.parse()?;
      let mut out = BufWriter::new(File::create(path)?);
      writeln!(out, "order,customer,item,quantity,cents")?;
      let mut x: u64 = 0x9E37_79B9_7F4A_7C15;
      for order in 1..=rows {
          x ^= x << 13;
          x ^= x >> 7;
          x ^= x << 17;
          let customer = 10_000 + x % 9_000;
          let item = ITEMS[(x >> 20) as usize % ITEMS.len()];
          let quantity = 1 + (x >> 32) % 9;
          let cents = 199 + (x >> 40) % 20_000;
          writeln!(out, "{order},{customer},{item},{quantity},{cents}")?;
      }
      out.flush()?;
      Ok(())
  }
  RS
  cargo build --release && target/release/export 20000 orders.csv
  target/release/export 10 /dev/full; echo "exit $?"
```
