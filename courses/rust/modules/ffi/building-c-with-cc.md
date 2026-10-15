---
id: building-c-with-cc
title: "Building C with cc"
summary: "A package that carries its own C compiles it from `build.rs`, and the cc crate does the work: it finds the platform's C compiler, passes the flags the target and the profile need, archives the objects into a static library in `OUT_DIR`, and tells Cargo to link it. This lesson builds a C hash function that way, reads what the build script printed and the commands cc ran, makes C warnings fail the build, adds a header folder, a second file and a define, and sees which changes run the build script again."
minutes: 45
objectives:
  - "Add cc as a build dependency, and compile C files from `build.rs` with `cc::Build`"
  - "Read a build script's output and `OUT_DIR`, and the compiler commands cc runs"
  - "Use `include`, `define`, `files` and `warnings_into_errors`, and say what each adds to the compiler's command"
  - "Make the build script run again when the C changes, and know the environment variables cc watches"
sources:
  - title: "The Cargo Book, Build script examples: building a native library"
    url: https://doc.rust-lang.org/cargo/reference/build-script-examples.html
  - title: "cc, the crate's documentation"
    url: https://docs.rs/cc/latest/cc/
  - title: "cc::Build"
    url: https://docs.rs/cc/latest/cc/struct.Build.html
resources:
  - title: "The Cargo Book, Build scripts"
    url: https://doc.rust-lang.org/cargo/reference/build-scripts.html
    kind: reference
    note: "Every `cargo::` instruction, change detection with `rerun-if-changed`, and the `links` key and `-sys` packages that crates wrapping a C library use."
  - title: "GCC, Options to request or suppress warnings"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
    kind: reference
    note: "What `-Wall`, `-Wextra` and `-Werror`, the flags cc adds, turn on, `-Wsign-compare` among them."
  - title: "RFC 9923, The FNV Non-Cryptographic Hash Algorithm"
    url: https://www.rfc-editor.org/rfc/rfc9923.html
    kind: reference
    note: "The hash this lesson's C computes: FNV-1a, its offset basis and prime, and the test values the program prints."
---
## Why a crate

The last lesson built a C library with `gcc` and `ar` by hand, and pointed the build script at it. The Cargo Book's example does the same inside a build script, and lists what's wrong with it: "The gcc command itself is not portable across platforms. For example it’s unlikely that Windows platforms have gcc, and not even all Unix platforms may have gcc." And: "These commands do not take cross-compilation into account."

The cc crate does it portably. Its documentation: "A library for Cargo build scripts to compile a set of C/C++/assembly/CUDA files into a static archive for Cargo to link into the crate being built. This crate does not compile code itself; it calls out to the default compiler for the platform."

`~/lab/cbuild` is a binary for this lesson. cc is a build dependency, a crate the build script uses and the program doesn't:

```console runnable
$ cargo add --build cc
    Updating crates.io index
      Adding cc v1.8.0 to build-dependencies
             Features:
             - jobserver
             - parallel
    Updating crates.io index
     Locking 3 packages to highest Rust 1.99.0 compatible versions
$ cat Cargo.toml
[package]
name = "cbuild"
version = "0.1.0"
edition = "2024"

[dependencies]

[build-dependencies]
cc = "1.8.0"
```

- `cargo add --build` adds to `[build-dependencies]`. The Cargo Book: "The build script does not have access to the dependencies listed in the dependencies or dev-dependencies section (they’re not built yet!). Also, build dependencies are not available to the package itself unless also explicitly added in the [dependencies] table."
- `Adding cc v1.8.0`: cargo add picks the newest version on crates.io, so this number moves.
- `jobserver` and `parallel` are optional features, off: with `parallel`, cc compiles several C files at once.

## A first build

The C is FNV-1a, a small 64-bit hash: start from a fixed number, then for each byte, XOR the byte in and multiply by a fixed prime. `build.rs` compiles it with cc:

```console runnable
$ cat csrc/fnv.c
#include <stddef.h>
#include <stdint.h>

/* The 64-bit FNV-1a hash of the len bytes at data. */
uint64_t fnv1a(const unsigned char *data, size_t len)
{
    uint64_t hash = 0xcbf29ce484222325;
    for (size_t i = 0; i < len; i++) {
        hash ^= data[i];
        hash *= 0x100000001b3;
    }
    return hash;
}
$ cat build.rs
fn main() {
    cc::Build::new().file("csrc/fnv.c").compile("fnv");
    println!("cargo::rerun-if-changed=csrc/fnv.c");
}
```

- `cc::Build::new()` starts a builder, `.file(…)` adds a C file, and `.compile("fnv")` compiles it into `libfnv.a` and tells Cargo to link that. On the name: "The Rust compiler will create an assembly named “lib”+output+“.a”."
- `cargo::rerun-if-changed=csrc/fnv.c` runs the build script again when the C file changes, and not for changes anywhere else in the package. A script that prints no `rerun-if` line runs again for any change in the package. One that prints any, and cc prints some of its own, runs again only for those: "If these are emitted, then Cargo will only re-run the script if the given value has changed." Without this line, a change to `fnv.c` would never reach the program.

The Rust side declares `fnv1a` in a block with no `#[link]`. The Cargo Book's example says why: "We’re delegating the responsibility of selecting what to link over to the build script rather than hard-coding it in the source file."

```console runnable
$ cat src/main.rs
unsafe extern "C" {
    fn fnv1a(data: *const u8, len: usize) -> u64;
}

/// The 64-bit FNV-1a hash of data.
fn fnv(data: &[u8]) -> u64 {
    // SAFETY: data.as_ptr() points to data.len() readable bytes
    unsafe { fnv1a(data.as_ptr(), data.len()) }
}

fn main() {
    for word in ["", "a", "foobar"] {
        println!("{word:?} {:016x}", fnv(word.as_bytes()));
    }
}
$ cargo build
   Compiling find-msvc-tools v0.1.14
   Compiling shlex v2.0.1
   Compiling cc v1.8.0
   Compiling cbuild v0.1.0 (/home/learner/lab/cbuild)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.69s
$ cargo run -q
"" cbf29ce484222325
"a" af63dc4c8601ec8c
"foobar" 85944171f73967e8
```

- Cargo compiles cc and the two crates it depends on, `find-msvc-tools` and `shlex`, for the build script, then the build script, then runs it, then compiles `cbuild`.
- `fnv("")` is the starting number, `cbf29ce484222325`, FNV-1a's offset basis: no bytes, nothing mixed in. `"a"` and `"foobar"` give the values in the test table of RFC 9923, FNV's specification.
- `fnv1a` takes `const unsigned char *` and `size_t`, which are `*const u8` and `usize` here. The safe `fnv` passes a slice's pointer and length, which always go together.

## What the build script did

Cargo keeps a build script's work in `target/debug/build`:

```console runnable
$ ls target/debug/build/
cbuild-87a01fb2edcafe4a
cbuild-edff02a08bd38628
$ ls target/debug/build/cbuild-*/
target/debug/build/cbuild-87a01fb2edcafe4a/:
invoked.timestamp
out
output
root-output
stderr

target/debug/build/cbuild-edff02a08bd38628/:
build-script-build
build_script_build-edff02a08bd38628
build_script_build-edff02a08bd38628.d
$ cat target/debug/build/cbuild-*/output
cargo:rerun-if-env-changed=CC_FORCE_DISABLE
CC_FORCE_DISABLE = None
cargo:rerun-if-env-changed=CC_aarch64-unknown-linux-gnu
CC_aarch64-unknown-linux-gnu = None
…
cargo:rustc-link-lib=static=fnv
cargo:rustc-link-search=native=/home/learner/lab/cbuild/target/debug/build/cbuild-87a01fb2edcafe4a/out
cargo::rerun-if-changed=csrc/fnv.c
$ ls target/debug/build/cbuild-*/out
faea18488176a15d-fnv.o
flag_check
flag_check.c
libfnv.a
```

- Two folders per package with a build script. The one with `build-script-build` is the compiled script. The other is from running it: `output` is what it printed, `stderr` what it printed to standard error, and `out` is its `OUT_DIR`.
- `output` starts with cc's checks of the environment: for each variable it reads, a `cargo:rerun-if-env-changed=…` line for Cargo, and the value it found, `None` for unset. The full list is near the end of this lesson.
- The last three lines link the library. `cargo:rustc-link-lib=static=fnv` is `-l static=fnv`, and `cargo:rustc-link-search=native=…/out` puts `OUT_DIR` on the search path. cc prints the old `cargo:` form, with one colon, which Cargo still reads. Its own line, `cargo::rerun-if-changed`, is last.
- `out` has the object file, `faea18488176a15d-fnv.o`, named with a hash of its source path, and the archive, `libfnv.a`. `flag_check` and `flag_check.c` are from cc testing whether the compiler accepts a flag. The Cargo Book: "Build scripts may save any output files or intermediate artifacts in the directory specified in the OUT_DIR environment variable. Scripts should not modify any files outside of that directory."

`CC_ENABLE_DEBUG_OUTPUT` makes cc print each command it runs. `cargo build -vv` shows what build scripts print, each line marked with the package. `touch` makes the build script run again:

```console runnable
$ CC_ENABLE_DEBUG_OUTPUT=1 cargo build -vv 2>&1 | grep -E '^\[cbuild [^]]*\] (running|cargo:rustc-link)'
[cbuild 0.1.0] running: "cc" "-E" "…/out/8616129174765238313detect_compiler_family.c"
[cbuild 0.1.0] running: "cc" "-?"
[cbuild 0.1.0] running: "cc" "-O0" "-ffunction-sections" "-fdata-sections" "-fPIC" "-Wall" "-Wextra" "-mno-omit-leaf-frame-pointer" "-o" "…/out/flag_check" "-c" "…/out/flag_check.c"
[cbuild 0.1.0] running: "cc" "-O0" "-ffunction-sections" "-fdata-sections" "-fPIC" "-g" "-gdwarf-4" "-fno-omit-frame-pointer" "-mno-omit-leaf-frame-pointer" "-Wall" "-Wextra" "-o" "…/out/faea18488176a15d-fnv.o" "-c" "csrc/fnv.c"
[cbuild 0.1.0] running: "ar" "cqD" "…/out/libfnv.a" "…/out/faea18488176a15d-fnv.o"
[cbuild 0.1.0] running: "ar" "sD" "…/out/libfnv.a"
[cbuild 0.1.0] cargo:rustc-link-lib=static=fnv
[cbuild 0.1.0] cargo:rustc-link-search=native=/home/learner/lab/cbuild/target/debug/build/cbuild-87a01fb2edcafe4a/out
```

- The first two commands are cc finding out what kind of compiler `cc` is. The third is the flag check, which tries `-mno-omit-leaf-frame-pointer`.
- The fourth compiles `fnv.c`. cc picked every flag: `-O0` because a debug build has `opt-level = 0`, and `-g -gdwarf-4` because it has debug info. `-fPIC` because the code may end up in a shared library. `-ffunction-sections -fdata-sections` give each function its own section, so the linker can drop the unused ones. `-fno-omit-frame-pointer` keeps frame pointers for profilers and debuggers. And `-Wall -Wextra` turn on warnings, cc's default.
- `ar cqD` makes the archive, and `ar sD` writes its index. `D` makes the archive deterministic: no timestamps, owners or permissions in it.
- The Cargo Book's list of what cc takes care of: "It takes the TARGET variable into account by passing appropriate flags to the compiler being used." and "Other environment variables, such as OPT_LEVEL, DEBUG, etc., are all handled automatically."

## Warnings

A C warning shows up in Cargo's output. `int i` compared with a `size_t`:

```console runnable
$ grep -n 'for (' csrc/fnv.c
8:    for (int i = 0; i < len; i++) {
$ cargo build
   Compiling cbuild v0.1.0 (/home/learner/lab/cbuild)
warning: cbuild@0.1.0: csrc/fnv.c: In function 'fnv1a':
warning: cbuild@0.1.0: csrc/fnv.c:8:23: warning: comparison of integer expressions of different signedness: 'int' and 'size_t' {aka 'long unsigned int'} [-Wsign-compare]
warning: cbuild@0.1.0:     8 |     for (int i = 0; i < len; i++) {
warning: cbuild@0.1.0:       |                       ^
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
```

- cc prints the compiler's messages with `cargo:warning=`, and Cargo shows each as a warning from the package, `cbuild@0.1.0`.
- `-Wsign-compare`, from `-Wextra`: `i < len` compares a signed `int` with an unsigned `size_t`. The `int` is converted, and an `int` that counts past 2147483647 overflows, which is undefined behavior in C, so a longer buffer breaks the loop. The build carries on: a warning isn't an error.

`.warnings_into_errors(true)` adds `-Werror`, and a warning fails the build:

```console runnable
$ cat build.rs
fn main() {
    cc::Build::new()
        .file("csrc/fnv.c")
        .warnings_into_errors(true)
        .compile("fnv");
    println!("cargo::rerun-if-changed=csrc/fnv.c");
}
$ cargo build
   Compiling cbuild v0.1.0 (/home/learner/lab/cbuild)
warning: cbuild@0.1.0: csrc/fnv.c: In function 'fnv1a':
warning: cbuild@0.1.0: csrc/fnv.c:8:23: error: comparison of integer expressions of different signedness: 'int' and 'size_t' {aka 'long unsigned int'} [-Werror=sign-compare]
warning: cbuild@0.1.0:     8 |     for (int i = 0; i < len; i++) {
warning: cbuild@0.1.0:       |                       ^
warning: cbuild@0.1.0: cc1: all warnings being treated as errors
error: failed to run custom build command for `cbuild v0.1.0 (/home/learner/lab/cbuild)`

Caused by:
  process didn't exit successfully: `/home/learner/lab/cbuild/target/debug/build/cbuild-edff02a08bd38628/build-script-build` (exit status: 1)
  --- stdout
  …
  cargo:warning=csrc/fnv.c: In function 'fnv1a':
  cargo:warning=csrc/fnv.c:8:23: error: comparison of integer expressions of different signedness: 'int' and 'size_t' {aka 'long unsigned int'} [-Werror=sign-compare]
  cargo:warning=    8 |     for (int i = 0; i < len; i++) {
  cargo:warning=      |                       ^
  cargo:warning=cc1: all warnings being treated as errors

  --- stderr


  error occurred in cc-rs: command did not execute successfully (status code exit status: 1): "cc" "-O0" "-ffunction-sections" "-fdata-sections" "-fPIC" "-g" "-gdwarf-4" "-fno-omit-frame-pointer" "-mno-omit-leaf-frame-pointer" "-Werror" "-Wall" "-Wextra" "-o" "…/out/faea18488176a15d-fnv.o" "-c" "csrc/fnv.c"


$ cargo build -q && cargo run -q
"" cbf29ce484222325
"a" af63dc4c8601ec8c
"foobar" 85944171f73967e8
```

- `cc1: all warnings being treated as errors`. cc1 is GCC's C compiler proper, the program `cc` runs.
- `failed to run custom build command`: the build script panicked, because `.compile` panics when a command fails, and Cargo prints what it printed. The `…` stands for cc's environment lines. The last line, under `--- stderr`, is cc's panic message, with the full command that failed.
- With `size_t i` back, it builds. cc's documentation warns about leaving `-Werror` on in a published crate: "Some warnings only appear on some architecture or specific version of the compiler. Any user of this crate, or any other crate depending on it, could fail during compile time." It's for the crate's own development.

## Headers, more files, defines

Real C code has headers and more than one file. `fnv.h` declares both functions and sets `FNV_OFFSET` unless the build sets it, `fnv.c` includes it, and `hex.c` formats a hash as hex:

```console runnable
$ cat csrc/include/fnv.h
#ifndef FNV_H
#define FNV_H

#include <stddef.h>
#include <stdint.h>

/* Where the hash starts. FNV-1a's offset basis, unless the build defines another. */
#ifndef FNV_OFFSET
#define FNV_OFFSET 0xcbf29ce484222325
#endif

uint64_t fnv1a(const unsigned char *data, size_t len);

/* Writes hash as 16 hex digits and a NUL into out, which has room for 17 bytes. */
void fnv_hex(uint64_t hash, char *out);

#endif
$ cat csrc/fnv.c
#include "fnv.h"

uint64_t fnv1a(const unsigned char *data, size_t len)
{
    uint64_t hash = FNV_OFFSET;
    for (size_t i = 0; i < len; i++) {
        hash ^= data[i];
        hash *= 0x100000001b3;
    }
    return hash;
}
$ cat csrc/hex.c
#include <stdio.h>

#include "fnv.h"

void fnv_hex(uint64_t hash, char *out)
{
    snprintf(out, 17, "%016llx", (unsigned long long)hash);
}
$ cat build.rs
fn main() {
    cc::Build::new()
        .files(["csrc/fnv.c", "csrc/hex.c"])
        .warnings_into_errors(true)
        .compile("fnv");
    println!("cargo::rerun-if-changed=csrc");
}
$ cargo build
   Compiling cbuild v0.1.0 (/home/learner/lab/cbuild)
warning: cbuild@0.1.0: csrc/fnv.c:1:10: fatal error: fnv.h: No such file or directory
warning: cbuild@0.1.0:     1 | #include "fnv.h"
warning: cbuild@0.1.0:       |          ^~~~~~~
warning: cbuild@0.1.0: compilation terminated.
error: failed to run custom build command for `cbuild v0.1.0 (/home/learner/lab/cbuild)`

Caused by:
  process didn't exit successfully: `/home/learner/lab/cbuild/target/debug/build/cbuild-edff02a08bd38628/build-script-build` (exit status: 1)
  --- stdout
  …
  cargo:warning=csrc/fnv.c:1:10: fatal error: fnv.h: No such file or directory
  cargo:warning=    1 | #include "fnv.h"
  cargo:warning=      |          ^~~~~~~
  cargo:warning=compilation terminated.

  --- stderr


  error occurred in cc-rs: command did not execute successfully (status code exit status: 1): "cc" "-O0" "-ffunction-sections" "-fdata-sections" "-fPIC" "-g" "-gdwarf-4" "-fno-omit-frame-pointer" "-mno-omit-leaf-frame-pointer" "-Werror" "-Wall" "-Wextra" "-o" "…/out/faea18488176a15d-fnv.o" "-c" "csrc/fnv.c"
```

- `.files([…])` adds several files at once, and `rerun-if-changed=csrc` watches the whole folder, headers included. The Cargo Book: "If the path points to a directory, it will scan the entire directory for any modifications."
- `#include "fnv.h"` looks next to `fnv.c` first, then on the include path, and `fnv.h` is in `csrc/include`, on neither.

`.include` adds a folder to the include path:

```console runnable
$ cat build.rs
fn main() {
    cc::Build::new()
        .files(["csrc/fnv.c", "csrc/hex.c"])
        .include("csrc/include")
        .warnings_into_errors(true)
        .compile("fnv");
    println!("cargo::rerun-if-changed=csrc");
}
$ cat src/main.rs
use std::ffi::{CStr, c_char};

unsafe extern "C" {
    fn fnv1a(data: *const u8, len: usize) -> u64;
    fn fnv_hex(hash: u64, out: *mut c_char);
}

/// The 64-bit FNV-1a hash of data.
fn fnv(data: &[u8]) -> u64 {
    // SAFETY: data.as_ptr() points to data.len() readable bytes
    unsafe { fnv1a(data.as_ptr(), data.len()) }
}

/// hash as 16 hex digits, written by C.
fn hex(hash: u64) -> String {
    let mut buf = [0u8; 17];
    // SAFETY: buf has the 17 bytes fnv_hex writes
    unsafe { fnv_hex(hash, buf.as_mut_ptr().cast()) };
    let s = CStr::from_bytes_until_nul(&buf).expect("fnv_hex writes a NUL");
    s.to_str().expect("hex digits are ASCII").to_owned()
}

fn main() {
    for word in ["", "a", "foobar"] {
        println!("{word:?} {}", hex(fnv(word.as_bytes())));
    }
}
$ cargo run -q
"" cbf29ce484222325
"a" af63dc4c8601ec8c
"foobar" 85944171f73967e8
$ ls target/debug/build/cbuild-*/out
faea18488176a15d-fnv.o
faea18488176a15d-hex.o
flag_check
flag_check.c
libfnv.a
$ ar t target/debug/build/cbuild-*/out/libfnv.a
faea18488176a15d-fnv.o
faea18488176a15d-hex.o
```

- `fnv_hex` writes 16 hex digits and a NUL into a buffer the caller owns. `hex` passes a 17-byte array, `CStr::from_bytes_until_nul` finds the NUL, and `to_str` checks it's UTF-8, which hex digits are.
- `libfnv.a` now has two object files, one for each C file.

`.define` passes a `-D`: a macro, defined for every file in the build. On a `Build`: "Specify a -D variable with an optional value."

```console runnable
$ cat build.rs
fn main() {
    cc::Build::new()
        .files(["csrc/fnv.c", "csrc/hex.c"])
        .include("csrc/include")
        .define("FNV_OFFSET", "0")
        .warnings_into_errors(true)
        .compile("fnv");
    println!("cargo::rerun-if-changed=csrc");
}
$ cargo run -q
"" 0000000000000000
"a" 000061000000a4d3
"foobar" 765104e111a7551d
```

- `.define("FNV_OFFSET", "0")` is `-DFNV_OFFSET=0`, so the header's `#ifndef FNV_OFFSET` skips its own value, and every hash changes. With 0 as the start, `""` hashes to 0, and `"a"` to a number that's mostly zeros. RFC 9923: "In the general case, almost any offset_basis would serve as long as it is non-zero. However, FNV hashes calculated with different offset_basis values will not interoperate."
- `.define("NAME", None)` defines a macro with no value, like `#define NAME`.

## What runs the build script again

cc printed a `rerun-if-env-changed` for every variable it read:

```console runnable
$ grep rerun-if-env-changed target/debug/build/cbuild-*/output | sort -u
cargo:rerun-if-env-changed=AR
cargo:rerun-if-env-changed=ARFLAGS
cargo:rerun-if-env-changed=ARFLAGS_aarch64-unknown-linux-gnu
cargo:rerun-if-env-changed=ARFLAGS_aarch64_unknown_linux_gnu
cargo:rerun-if-env-changed=AR_aarch64-unknown-linux-gnu
cargo:rerun-if-env-changed=AR_aarch64_unknown_linux_gnu
cargo:rerun-if-env-changed=CC
cargo:rerun-if-env-changed=CC_ENABLE_DEBUG_OUTPUT
cargo:rerun-if-env-changed=CC_FORCE_DISABLE
cargo:rerun-if-env-changed=CC_aarch64-unknown-linux-gnu
cargo:rerun-if-env-changed=CC_aarch64_unknown_linux_gnu
cargo:rerun-if-env-changed=CFLAGS
cargo:rerun-if-env-changed=CFLAGS_aarch64-unknown-linux-gnu
cargo:rerun-if-env-changed=CFLAGS_aarch64_unknown_linux_gnu
cargo:rerun-if-env-changed=CRATE_CC_NO_DEFAULTS
cargo:rerun-if-env-changed=HOST_AR
cargo:rerun-if-env-changed=HOST_ARFLAGS
cargo:rerun-if-env-changed=HOST_CC
cargo:rerun-if-env-changed=HOST_CFLAGS
$ CFLAGS=-DNDEBUG cargo build -v 2>&1 | grep -E 'Dirty|Running .*build-script-build'
       Dirty cbuild v0.1.0 (/home/learner/lab/cbuild): the env variable CFLAGS changed
     Running `/home/learner/lab/cbuild/target/debug/build/cbuild-edff02a08bd38628/build-script-build`
$ CFLAGS=-DNDEBUG cargo build -v 2>&1 | grep -E 'Fresh cbuild|Dirty|Running .*build-script-build'
       Fresh cbuild v0.1.0 (/home/learner/lab/cbuild)
```

- The list, sorted and without repeats, is every name cc looks under. The compiler, the archiver and their flags each have four, which cc tries in order: for the compiler, `CC_aarch64-unknown-linux-gnu`, `CC_aarch64_unknown_linux_gnu`, `HOST_CC`, then plain `CC`. The target's name in a variable lets one build use different compilers for different targets.
- Setting `CFLAGS` changes one of them, and Cargo says so: `the env variable CFLAGS changed`, and runs the build script, which compiles the C with `-DNDEBUG` added. The same command again finds nothing changed: `Fresh`.
- On variables like these: "CFLAGS - a series of space separated flags passed to compilers." `CC` picks the compiler: `CC=clang cargo build` would build the C with Clang, where it's installed.

A release build sets `OPT_LEVEL` to 3 and `DEBUG` to false, and cc follows:

```console runnable
$ CC_ENABLE_DEBUG_OUTPUT=1 cargo build -vv --release 2>&1 | grep -E 'running: "cc".*fnv\.c'
[cbuild 0.1.0] running: "cc" "-O3" "-ffunction-sections" "-fdata-sections" "-fPIC" "-I" "csrc/include" "-Werror" "-Wall" "-Wextra" "-DFNV_OFFSET=0" "-o" "…/out/faea18488176a15d-fnv.o" "-c" "csrc/fnv.c"
```

- `-O3` where the debug build had `-O0`, and no `-g`. The flags from `build.rs` are there too: `-I csrc/include`, `-Werror`, and `-DFNV_OFFSET=0`.
- Release and debug builds have their own `target` folders, so each has its own `OUT_DIR` and its own `libfnv.a`.

## Crates that wrap C

A crate that builds or links a C library usually sets `links` in `Cargo.toml`. The Cargo Book: "The package.links key may be set in the Cargo.toml manifest to declare that the package links with the given native library." Cargo allows "at most one package per links value", so two versions of a C library can't end up in one program. By convention such a crate is named `foo-sys`, after `libfoo`, and holds only the declarations, and a crate without `-sys` wraps them in a safe API: "For example, the git2 crate provides a high-level interface to the libgit2-sys crate."

## Check yourself

```quiz
id: links-key
question: "Two crates in one build both set `links = \"z\"` in their `Cargo.toml`. What does Cargo do?"
options:
  - text: "Stops with an error: it allows at most one package per `links` value, so one C library isn't linked in twice"
    correct: true
  - text: "Links libz once, and both crates share it"
    why: "Cargo can't know the two crates want the same libz. It allows \"at most one package per links value\"."
  - text: "Nothing: `links` is only documentation"
    why: "Cargo checks it when it picks the dependencies, before anything is compiled."
explain: "That's why a C library gets one `-sys` crate, which holds the declarations, and every crate that needs the library depends on it."
```

```quiz
id: compile-name
question: "`build.rs` ends with `.compile(\"fnv\")`. What does that do?"
options:
  - text: "Compiles the files, archives them into `libfnv.a` in `OUT_DIR`, and prints the lines that make Cargo link it"
    correct: true
  - text: "Compiles the files into a program called `fnv`"
    why: "cc makes a static library for the crate to link, and the name is the library's: `fnv` becomes `libfnv.a`."
  - text: "Only compiles: the extern block still needs `#[link(name = \"fnv\")]`"
    why: "`.compile` prints `cargo:rustc-link-lib=static=fnv` and the search path itself. The extern block names no library."
explain: "The last lines of the build script's `output` file are the two link lines, then the script's own `rerun-if-changed`."
```

```quiz
id: no-rerun-line
question: "A `build.rs` compiles `csrc/fnv.c` with cc and prints no `rerun-if-changed` line. You edit `fnv.c` and run `cargo build`. What happens?"
options:
  - text: "The build script doesn't run, and the old `libfnv.a` is linked: cc printed `rerun-if-env-changed` lines, so Cargo watches only those variables"
    correct: true
  - text: "The build script runs: with no `rerun-if-changed`, any change in the package runs it"
    why: "That's the default for a script that prints no `rerun-if` line at all. cc prints `rerun-if-env-changed` for every variable it reads, and \"If these are emitted, then Cargo will only re-run the script if the given value has changed.\""
  - text: "cc notices the file changed and compiles it again"
    why: "cc runs only when the build script runs, and Cargo decides when that is."
explain: "`cargo::rerun-if-changed=csrc` fixes it, and watches the headers too."
```

```quiz
id: c-warning
question: "GCC warns about `i < len` while cc compiles `fnv.c`. What does `cargo build` do?"
options:
  - text: "Shows the warning as one from the package, `cbuild@0.1.0`, and finishes the build"
    correct: true
  - text: "Stops: a warning from C fails the build"
    why: "Only with `-Werror`, which `.warnings_into_errors(true)` adds. Without it, the library is built and linked."
  - text: "Shows nothing: what a build script prints is hidden without `-vv`"
    why: "Except for the lines Cargo reads. cc prints the compiler's messages as `cargo:warning=` lines, and Cargo shows each one."
explain: "`-Wsign-compare` came from `-Wextra`, which cc passes, with `-Wall`, unless it's told not to."
```

```quiz
id: werror-published
question: "Why does cc's documentation warn against `.warnings_into_errors(true)` in a crate published for others to use?"
options:
  - text: "Another compiler, version or architecture can warn where yours didn't, and the crate then fails to build for its users"
    correct: true
  - text: "It makes the C code slower"
    why: "`-Werror` changes nothing in the compiled code. It only turns warnings into errors."
  - text: "crates.io rejects crates that use it"
    why: "Nothing checks for it. The trouble comes later, on someone else's machine."
explain: "\"Some warnings only appear on some architecture or specific version of the compiler.\" It's useful while developing the crate."
```

```quiz
id: define-flag
question: "What does `.define(\"FNV_OFFSET\", \"0\")` add to the compiler's command?"
options:
  - text: "`-DFNV_OFFSET=0`, which defines the macro for every C file in the build, so the header's `#ifndef FNV_OFFSET` skips its own value"
    correct: true
  - text: "A `#define` line at the top of `fnv.c`"
    why: "cc never edits the sources. The macro is defined on the command line, for each file it compiles."
  - text: "An environment variable `FNV_OFFSET` for the build script"
    why: "That would be `std::env::var`. `.define` is a `-D` flag: \"Specify a -D variable with an optional value.\""
explain: "`.define(\"NAME\", None)` is `-DNAME`, a macro with no value."
```

```quiz
id: cflags-rerun
question: "After a build, `CFLAGS=-DNDEBUG cargo build` runs the build script again. Why?"
options:
  - text: "cc printed `cargo:rerun-if-env-changed=CFLAGS`, and `CFLAGS` changed"
    correct: true
  - text: "Cargo runs build scripts again whenever any variable changes"
    why: "Only the ones a script asks it to watch. Cargo said which: \"the env variable CFLAGS changed\"."
  - text: "`CFLAGS` is Cargo's own variable for C flags"
    why: "Cargo doesn't read it. cc does, and adds its flags to every compile."
explain: "Running the same command again found nothing changed, and the package was `Fresh`."
```

```quiz
id: release-flags
question: "`cargo build --release` compiles the C with `-O3` and no `-g`. Where does cc get that from?"
options:
  - text: "From the variables Cargo gives the build script, `OPT_LEVEL` and `DEBUG`, which follow the release profile"
    correct: true
  - text: "From `-O3` in `build.rs`"
    why: "`build.rs` sets no optimization. \"Other environment variables, such as OPT_LEVEL, DEBUG, etc., are all handled automatically.\""
  - text: "From `CFLAGS`"
    why: "`CFLAGS` was unset in that build. cc adds its own flags from the profile, and any in `CFLAGS` too."
explain: "The debug build had `-O0` and `-g -gdwarf-4`, from the dev profile's `opt-level = 0` and its debug info."
```

```command
id: cc-commands
question: "Build `~/lab/cbuild` with cc printing every command it runs, and show what the build script prints."
accept: [CC_ENABLE_DEBUG_OUTPUT=1 cargo build -vv]
pattern: '^CC_ENABLE_DEBUG_OUTPUT=1 cargo build (-vv|-v -v|--verbose --verbose)$'
placeholder: CC_ENABLE_DEBUG_OUTPUT=1 cargo …
```

## Practice

```task
id: adler
title: A build script for Adler-32
goal: |
  `~/lab/adler` is a library whose `checksum(data)` returns the Adler-32 checksum of `data`, computed by a C function in `csrc/adler32.c`. `src/lib.rs` declares it in an `unsafe extern "C"` block with no `#[link]`. Don't change either file.

  Nothing compiles the C yet, so anything that links the library, like its tests, fails: the linker can't find `adler32_update`. Make cc compile it:

  - add cc to the package as a build dependency, and write `build.rs`, which compiles `csrc/adler32.c` with `cc::Build`;
  - make the build script run again when anything in `csrc` changes, and not when `src/lib.rs` does.
hints:
  - "`cargo add --build cc` adds it under `[build-dependencies]`, where `build.rs` can use it."
  - "`cc::Build::new().file(\"csrc/adler32.c\").compile(\"adler32\")` compiles it into `libadler32.a` and tells Cargo to link it."
  - "cc prints `rerun-if-env-changed` lines, so without a `rerun-if-changed` of your own, Cargo watches nothing but variables. Print `cargo::rerun-if-changed=csrc`."
folder: /home/learner/lab/adler
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/adler/Cargo.toml ]; then
    pkg /home/learner/lab/adler
    mkdir -p /home/learner/lab/adler/csrc
    cat > /home/learner/lab/adler/csrc/adler32.c <<'C'
  #include <stddef.h>
  #include <stdint.h>

  #define MOD_ADLER 65521

  /* Adds the len bytes at buf to the Adler-32 checksum adler. A checksum starts at 1. */
  uint32_t adler32_update(uint32_t adler, const unsigned char *buf, size_t len)
  {
      uint32_t a = adler & 0xffff;
      uint32_t b = adler >> 16;
      for (size_t i = 0; i < len; i++) {
          a = (a + buf[i]) % MOD_ADLER;
          b = (b + a) % MOD_ADLER;
      }
      return (b << 16) | a;
  }
  C
    cat > /home/learner/lab/adler/src/lib.rs <<'RS'
  //! The Adler-32 checksum, computed by C in csrc/adler32.c.

  unsafe extern "C" {
      fn adler32_update(adler: u32, buf: *const u8, len: usize) -> u32;
  }

  /// The Adler-32 checksum of data.
  pub fn checksum(data: &[u8]) -> u32 {
      // SAFETY: data.as_ptr() points to data.len() readable bytes
      unsafe { adler32_update(1, data.as_ptr(), data.len()) }
  }
  RS
  fi
checks:
  - name: checksum gives Adler-32
    run: |
      sy-test /home/learner/lab/adler <<'RS'
      use adler::checksum;

      /// Adler-32 the slow way, from its definition.
      fn reference(data: &[u8]) -> u32 {
          let (mut a, mut b) = (1u32, 0u32);
          for &byte in data {
              a = (a + u32::from(byte)) % 65521;
              b = (b + a) % 65521;
          }
          (b << 16) | a
      }

      #[test]
      fn known_values() {
          assert_eq!(checksum(b""), 1);
          assert_eq!(checksum(b"abc"), 0x024d_0127);
          assert_eq!(checksum(b"Wikipedia"), 0x11e6_0398);
          assert_eq!(checksum(&[0; 100_000]), 0x86af_0001);
      }

      #[test]
      fn matches_the_definition() {
          let data: Vec<u8> = (0..5000u32).map(|i| (i * 31 % 251) as u8).collect();
          for len in [1, 2, 100, 4999, 5000] {
              assert_eq!(checksum(&data[..len]), reference(&data[..len]), "{len}");
          }
      }
      RS
    expect: ok
    timeout: 180
  - name: build.rs compiles the C with cc
    run: grep -q 'cc::Build::new()' /home/learner/lab/adler/build.rs && echo yes
    expect: "yes"
  - name: The build script runs again for csrc, and not for src/lib.rs
    run: |
      cd /home/learner/lab/adler && cargo build -q 2>/dev/null
      touch src/lib.rs
      a=$(cargo build -v 2>&1 | grep -c 'Running .*build-script-build')
      touch csrc/adler32.c
      b=$(cargo build -v 2>&1 | grep -c 'Running .*build-script-build')
      echo "lib.rs=$a adler32.c=$b"
    expect: "lib.rs=0 adler32.c=1"
    timeout: 180
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/adler
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/adler
  printf '\n[build-dependencies]\ncc = "1"\n' >> Cargo.toml
  cat > build.rs <<'RS'
  fn main() {
      cc::Build::new().file("csrc/adler32.c").compile("adler32");
      println!("cargo::rerun-if-changed=csrc");
  }
  RS
  cargo build
```

```task
id: crc8
title: Headers, a define and -Werror
goal: |
  `~/lab/crc8` is a library whose `checksum(data)` returns a CRC-8 computed by C in `csrc/crc8.c`, and its `build.rs` compiles that file with cc. It doesn't build: `crc8.c` includes `crc8.h`, which is in `csrc/include`, and the header stops the build with an `#error` unless `CRC8_POLY`, the polynomial, is defined.

  Change `build.rs` so that it builds, with cc:

  - add `csrc/include` to the include path;
  - define `CRC8_POLY` as `0x07` for the C, from `build.rs`, and not with a `#define` in the C files;
  - make C warnings fail the build, and then fix the one warning in `crc8.c`, without turning any warnings off.
hints:
  - "`.include(\"csrc/include\")` is `-I csrc/include`, and `.define(\"CRC8_POLY\", \"0x07\")` is `-DCRC8_POLY=0x07`."
  - "`.warnings_into_errors(true)` adds `-Werror`. The warning is `-Wsign-compare`: `i` is an `int`, and `len` a `size_t`."
  - "With the polynomial 0x07 and a start of 0, `\"123456789\"` gives 0xF4."
folder: /home/learner/lab/crc8
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/crc8/Cargo.toml ]; then
    pkg /home/learner/lab/crc8
    printf '\n[build-dependencies]\ncc = "1"\n' >> /home/learner/lab/crc8/Cargo.toml
    mkdir -p /home/learner/lab/crc8/csrc/include
    cat > /home/learner/lab/crc8/csrc/include/crc8.h <<'C'
  #ifndef CRC8_H
  #define CRC8_H

  #include <stddef.h>
  #include <stdint.h>

  /* The polynomial, without its top bit. The build defines it. */
  #ifndef CRC8_POLY
  #error "CRC8_POLY is not defined: the build sets it"
  #endif

  /* The CRC-8 of the len bytes at data, starting from 0. */
  uint8_t crc8(const unsigned char *data, size_t len);

  #endif
  C
    cat > /home/learner/lab/crc8/csrc/crc8.c <<'C'
  #include "crc8.h"

  uint8_t crc8(const unsigned char *data, size_t len)
  {
      uint8_t crc = 0;
      for (int i = 0; i < len; i++) {
          crc ^= data[i];
          for (int bit = 0; bit < 8; bit++) {
              if (crc & 0x80) {
                  crc = (uint8_t)((crc << 1) ^ CRC8_POLY);
              } else {
                  crc = (uint8_t)(crc << 1);
              }
          }
      }
      return crc;
  }
  C
    cat > /home/learner/lab/crc8/build.rs <<'RS'
  fn main() {
      cc::Build::new().file("csrc/crc8.c").compile("crc8");
      println!("cargo::rerun-if-changed=csrc");
  }
  RS
    cat > /home/learner/lab/crc8/src/lib.rs <<'RS'
  //! CRC-8, computed by C in csrc/crc8.c.

  unsafe extern "C" {
      fn crc8(data: *const u8, len: usize) -> u8;
  }

  /// The CRC-8 of data, with the polynomial 0x07 and a start of 0.
  pub fn checksum(data: &[u8]) -> u8 {
      // SAFETY: data.as_ptr() points to data.len() readable bytes
      unsafe { crc8(data.as_ptr(), data.len()) }
  }
  RS
  fi
checks:
  - name: checksum gives CRC-8 with the polynomial 0x07
    run: |
      sy-test /home/learner/lab/crc8 <<'RS'
      use crc8::checksum;

      /// CRC-8 the slow way: the polynomial 0x07, a start of 0, a bit at a time.
      fn reference(data: &[u8]) -> u8 {
          let mut crc = 0u8;
          for &byte in data {
              crc ^= byte;
              for _ in 0..8 {
                  crc = if crc & 0x80 != 0 { (crc << 1) ^ 0x07 } else { crc << 1 };
              }
          }
          crc
      }

      #[test]
      fn known_values() {
          assert_eq!(checksum(b""), 0);
          assert_eq!(checksum(b"123456789"), 0xf4);
      }

      #[test]
      fn matches_the_definition() {
          let data: Vec<u8> = (0..3000u32).map(|i| (i * 37 % 256) as u8).collect();
          for len in [1, 2, 9, 255, 2999, 3000] {
              assert_eq!(checksum(&data[..len]), reference(&data[..len]), "{len}");
          }
      }
      RS
    expect: ok
    timeout: 180
  - name: build.rs turns C warnings into errors
    run: grep -c 'warnings_into_errors(true)' /home/learner/lab/crc8/build.rs
    expect: "1"
  - name: build.rs defines CRC8_POLY
    run: grep -c -E 'define\("CRC8_POLY"' /home/learner/lab/crc8/build.rs
    expect: "1"
  - name: No C file defines CRC8_POLY, and crc8.c still uses it
    run: |
      cd /home/learner/lab/crc8
      echo "defines=$(cat csrc/include/crc8.h csrc/crc8.c | grep -c '#define CRC8_POLY') uses=$(grep -c 'CRC8_POLY' csrc/crc8.c)"
    expect: "defines=0 uses=1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crc8
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/crc8
  cat > build.rs <<'RS'
  fn main() {
      cc::Build::new()
          .file("csrc/crc8.c")
          .include("csrc/include")
          .define("CRC8_POLY", "0x07")
          .warnings_into_errors(true)
          .compile("crc8");
      println!("cargo::rerun-if-changed=csrc");
  }
  RS
  sed -i 's/for (int i = 0; i < len; i++)/for (size_t i = 0; i < len; i++)/' csrc/crc8.c
  cargo build
```
